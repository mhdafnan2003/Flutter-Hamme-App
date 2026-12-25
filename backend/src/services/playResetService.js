const CardSession = require('../models/CardSession');
const User = require('../models/User');
const appConfigService = require('./appConfigService');
const interactionService = require('./interactionService');
const notificationTextService = require('./notificationTextService');
const pushService = require('./pushService');
const { hasProAccess } = require('../utils/proEntitlement');
const logger = require('../utils/logger');

// Tells free users who used up their cards that the wait is over. Runs every
// minute (reminderScheduler).

const MINUTE_MS = 60 * 1000;
// A restart can miss some minutes; older resets are not worth a push any more.
const CATCH_UP_MS = 30 * MINUTE_MS;
const BATCH_SIZE = 500;

async function notifyOne(session) {
  // Wins for exactly one run, and only if no new round has started since.
  const claim = await CardSession.updateOne(
    {
      _id: session._id,
      windowStartedAt: session.windowStartedAt,
      resetNotifiedWindow: { $ne: session.windowStartedAt },
    },
    { $set: { resetNotifiedWindow: session.windowStartedAt } }
  );
  if (claim.modifiedCount !== 1) return false;

  const user = await User.findById(session.userId)
    .select('isBanned isPro adminPro storeProActive proPlatform proExpiryAt')
    .lean();
  if (!user || user.isBanned || hasProAccess(user)) return false;
  // Nothing left to play: "your plays are back" would open an empty screen.
  const waiting = await interactionService.getReceivedInteractions(session.userId);
  if (!waiting.length) return false;

  const text = await notificationTextService.textForPlayReset();
  if (!text) return false;
  return pushService.sendToUser(session.userId, {
    title: text.title,
    body: text.body,
    data: { type: 'play_reset' },
  });
}

async function runPlayResets({ now = new Date() } = {}) {
  const result = { due: 0, sent: 0 };
  if (!pushService.isConfigured()) return result;

  const { freeUserCardLimit, cardCooldownMinutes } = await appConfigService.getConfig();
  const latestStart = now.getTime() - cardCooldownMinutes * MINUTE_MS;
  const filter = {
    count: { $gte: freeUserCardLimit },
    windowStartedAt: { $lte: new Date(latestStart), $gt: new Date(latestStart - CATCH_UP_MS) },
    $expr: { $ne: ['$resetNotifiedWindow', '$windowStartedAt'] },
  };
  for (;;) {
    // Claimed sessions leave the filter, so each read returns the next ones.
    const sessions = await CardSession.find(filter).limit(BATCH_SIZE).lean();
    result.due += sessions.length;
    for (let i = 0; i < sessions.length; i += 10) {
      const sent = await Promise.all(sessions.slice(i, i + 10).map((session) =>
        notifyOne(session).catch((error) => {
          logger.error(`[PlayReset] Push failed: ${error.message}`);
          return false;
        })
      ));
      result.sent += sent.filter(Boolean).length;
    }
    if (sessions.length < BATCH_SIZE) return result;
  }
}

module.exports = { runPlayResets };
