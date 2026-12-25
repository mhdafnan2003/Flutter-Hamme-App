const { initializeApp, cert } = require('firebase-admin/app');
const { getMessaging } = require('firebase-admin/messaging');

const User = require('../models/User');
const env = require('../config/env');
const logger = require('../utils/logger');

let app = null;
let initAttempted = false;

/** Returns the initialized firebase-admin app, or null if push is not configured. */
function getApp() {
  if (initAttempted) return app;
  initAttempted = true;

  if (!env.firebaseServiceAccountJson) {
    logger.info('[Push] FIREBASE_SERVICE_ACCOUNT_JSON not set — push notifications disabled.');
    return null;
  }

  try {
    const serviceAccount = typeof env.firebaseServiceAccountJson === 'string'
      ? JSON.parse(env.firebaseServiceAccountJson)
      : env.firebaseServiceAccountJson;
    app = initializeApp({
      credential: cert(serviceAccount),
    });
  } catch (error) {
    logger.error('[Push] Failed to initialize firebase-admin', { message: error.message });
    app = null;
  }

  return app;
}

const UNREGISTERED_ERROR_CODES = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
  'messaging/invalid-argument',
]);

async function pruneTokens(userId, tokens) {
  if (!tokens.length) return;
  await User.updateOne(
    { _id: userId },
    { $pull: { deviceTokens: { token: { $in: tokens } } } }
  ).catch((error) => {
    logger.error('[Push] Failed to prune invalid device tokens', {
      userId: userId.toString(),
      message: error.message,
    });
  });
}

// The notification setting (User.notificationPrefs) that gates each push type.
const PREF_BY_PUSH_TYPE = {
  vote: 'messages',
  match: 'matches',
  reminder: 'reminders',
  play_reset: 'reminders',
};

/** Whether push sending is configured (FIREBASE_SERVICE_ACCOUNT_JSON). */
function isConfigured() {
  return Boolean(getApp());
}

/**
 * Sends a push notification to every device registered to a user, unless they
 * turned that kind of notification off. Resolves true when at least one
 * device accepted it.
 * With `silent`, nothing is shown: it only lets an open app refresh its data.
 * Never throws — a push failure must not affect the caller's request.
 */
async function sendToUser(userId, { title, body, data = {}, imageUrl = null, silent = false }) {
  try {
    const firebaseApp = getApp();
    if (!firebaseApp) {
      logger.info('[Push] sendToUser skipped: Firebase app not initialized');
      return false;
    }

    const user = await User.findById(userId).select('+deviceTokens');
    const pref = PREF_BY_PUSH_TYPE[data.type];
    if (pref && user?.notificationPrefs?.[pref] === false) {
      logger.info('[Push] sendToUser skipped: turned off in settings', {
        userId: userId?.toString?.(),
        type: data.type,
      });
      return false;
    }
    const rawTokens = (user?.deviceTokens || []).map((entry) => entry.token).filter(Boolean);
    const tokens = Array.from(new Set(rawTokens));
    if (!tokens.length) {
      logger.info('[Push] sendToUser skipped: No device tokens for user', { userId: userId?.toString?.() });
      return false;
    }

    logger.info('[Push] Sending notification to user', {
      userId: userId?.toString?.(),
      tokensCount: tokens.length,
      title,
    });

    const stringifiedData = Object.fromEntries(
      Object.entries(data).map(([key, value]) => [key, String(value)])
    );

    const message = {
      tokens,
      notification: {
        title,
        body,
        ...(imageUrl ? { imageUrl } : {}),
      },
      data: stringifiedData,
      android: {
        priority: 'high',
        notification: {
          channelId: 'hamme_default',
          priority: 'max',
          defaultSound: true,
          defaultVibrateTimings: true,
        },
      },
      apns: {
        headers: {
          'apns-priority': '10',
        },
        payload: {
          aps: {
            'mutable-content': 1,
            sound: 'default',
          },
        },
        ...(imageUrl ? { fcmOptions: { imageUrl } } : {}),
      },
    };

    if (silent) {
      delete message.notification;
      message.android = { priority: 'normal' };
      message.apns = {
        headers: { 'apns-priority': '5', 'apns-push-type': 'background' },
        payload: { aps: { 'content-available': 1 } },
      };
    }

    const response = await getMessaging(firebaseApp).sendEachForMulticast(message);

    logger.info('[Push] FCM multicast dispatched', {
      successCount: response.successCount,
      failureCount: response.failureCount,
    });

    const staleTokens = [];
    response.responses.forEach((result, index) => {
      if (!result.success) {
        logger.error('[Push] FCM recipient delivery failure', {
          token: tokens[index]?.substring(0, 15) + '...',
          error: result.error?.message,
          code: result.error?.code,
        });
        if (UNREGISTERED_ERROR_CODES.has(result.error?.code)) {
          staleTokens.push(tokens[index]);
        }
      }
    });
    await pruneTokens(userId, staleTokens);
    return response.successCount > 0;
  } catch (error) {
    logger.error('[Push] sendToUser failed', {
      userId: userId?.toString?.(),
      message: error.message,
    });
    return false;
  }
}

module.exports = {
  PREF_BY_PUSH_TYPE,
  isConfigured,
  sendToUser,
};
