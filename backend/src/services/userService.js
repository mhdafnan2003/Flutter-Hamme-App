const User = require('../models/User');
const Interaction = require('../models/Interaction');
const Match = require('../models/Match');
const PendingInteraction = require('../models/PendingInteraction');
const CardSession = require('../models/CardSession');
const UserReport = require('../models/UserReport');
const ApiError = require('../utils/ApiError');
const buildDefaultAvatarUrl = require('../utils/defaultAvatar');
const { assertCleanFields } = require('../utils/contentFilter');
const logger = require('../utils/logger');
const { forgetAccountStatus } = require('./accountStatusService');
const { v2: cloudinary } = require('cloudinary');
const env = require('../config/env');

// Replaces a deleted account's details in the moderation reports it appears in.
const DELETED_ACCOUNT_SNAPSHOT = {
  name: 'Deleted account',
  username: '',
  email: '',
  shareCode: '',
  avatarUrl: null,
};

const cloudinaryEnabled =
  Boolean(env.cloudinaryCloudName) &&
  Boolean(env.cloudinaryApiKey) &&
  Boolean(env.cloudinaryApiSecret);

if (cloudinaryEnabled) {
  cloudinary.config({
    cloud_name: env.cloudinaryCloudName,
    api_key: env.cloudinaryApiKey,
    api_secret: env.cloudinaryApiSecret,
  });
}

function cloudinaryPublicId(imageUrl) {
  if (!imageUrl || !imageUrl.includes('res.cloudinary.com')) return null;
  const match = imageUrl.match(/\/image\/upload\/(?:v\d+\/)?(.+?)(?:\.[a-z0-9]+)?(?:\?.*)?$/i);
  return match ? decodeURIComponent(match[1]) : null;
}

async function deleteProfileImage(imageUrl, userId) {
  const publicId = cloudinaryPublicId(imageUrl);
  if (!cloudinaryEnabled || !publicId) return;
  try {
    await cloudinary.uploader.destroy(publicId, { resource_type: 'image' });
  } catch (error) {
    // Account deletion or moderation must never fail because an already-public
    // image has disappeared. Keep a server-side audit trail for retry.
    logger.error('Could not delete profile image from Cloudinary', {
      userId: userId.toString(),
      message: error.message,
    });
  }
}

async function getMe(userId) {
  const user = await User.findById(userId);
  if (!user) {
    throw new ApiError(404, 'User not found.');
  }

  return user;
}

async function updateMe(userId, updates) {
  const normalizedUsername =
    typeof updates.username === 'string'
      ? updates.username.trim().toLowerCase().replace(/^@+/, '')
      : undefined;
  if (
    normalizedUsername !== undefined &&
    normalizedUsername.length > 0 &&
    !/^[a-z0-9._]+$/.test(normalizedUsername)
  ) {
    throw new ApiError(
      400,
      'Username can only contain lowercase letters, numbers, dot and underscore.'
    );
  }
  assertCleanFields({
    name: updates.name,
    username: normalizedUsername,
    instagramId: updates.instagramId,
    snapchatId: updates.snapchatId,
  });

  const allowedUpdates = {
    name: updates.name,
    instagramId: updates.instagramId,
    snapchatId: updates.snapchatId,
    profileImageUrl: updates.avatarUrl ?? updates.profileImageUrl,
    username: normalizedUsername || updates.username,
  };

  // Drop undefined keys so we never overwrite existing values with `undefined`.
  Object.keys(allowedUpdates).forEach((key) => {
    if (allowedUpdates[key] === undefined) delete allowedUpdates[key];
  });

  const user = await User.findByIdAndUpdate(userId, allowedUpdates, {
    new: true,
    runValidators: true,
  });

  if (!user) {
    throw new ApiError(404, 'User not found.');
  }

  return user;
}

/** Records that the user agreed to the given Terms of Use version. */
async function acceptTerms(userId, version) {
  const user = await User.findByIdAndUpdate(
    userId,
    // $max: an older app build can't lower an already accepted version.
    { $set: { termsAcceptedAt: new Date() }, $max: { termsVersion: version } },
    { new: true }
  );
  if (!user) {
    throw new ApiError(404, 'User not found.');
  }
  return user;
}

/** Permanently removes a user and all app data that references that user. */
async function deleteMe(userId) {
  const user = await User.findById(userId).select('+profileImageUrl');
  if (!user) {
    throw new ApiError(404, 'Account not found.');
  }

  await Promise.all([
    Interaction.deleteMany({ $or: [{ fromUser: user._id }, { toUser: user._id }] }),
    Match.deleteMany({ $or: [{ userA: user._id }, { userB: user._id }, { triggeredBy: user._id }] }),
    PendingInteraction.deleteMany({ targetUserId: user._id }),
    CardSession.deleteMany({ userId: user._id }),
    User.updateMany(
      { blockedUsers: user._id },
      { $pull: { blockedUsers: user._id } }
    ),
    // Reports stay as moderation records (one filed by this user can still get
    // an abuser banned) but lose this account's personal details. Open reports
    // against this account have nothing left to act on.
    UserReport.updateMany(
      { reporter: user._id },
      { $set: { reporterSnapshot: DELETED_ACCOUNT_SNAPSHOT } }
    ),
    UserReport.updateMany(
      { reportedUser: user._id },
      { $set: { reportedUserSnapshot: DELETED_ACCOUNT_SNAPSHOT } }
    ),
    UserReport.updateMany(
      { reportedUser: user._id, status: 'open' },
      { $set: { status: 'actioned', resolution: 'account_deleted', resolvedAt: new Date() } }
    ),
  ]);
  await User.deleteOne({ _id: user._id });
  forgetAccountStatus(user._id);
  await deleteProfileImage(user.profileImageUrl, user._id);
}

async function getPublicProfile(identifier) {  const rawValue = (identifier || '').trim();
  const normalizedValue = rawValue.toLowerCase();
  if (!rawValue) {
    throw new ApiError(404, 'Profile not found.');
  }

  // Only load the fields the public page shows, not the whole user document.
  // A banned user's profile and web poll page are gone.
  const codes = { $in: [rawValue, normalizedValue] };
  const user = await User.findOne({
    $or: [{ shareCode: codes }, { oldShareCodes: codes }],
    isBanned: { $ne: true },
  })
    .select('name username instagramId profileImageUrl shareCode linkPaused');
  if (user) {
    if (!user.profileImageUrl) {
      user.profileImageUrl = buildDefaultAvatarUrl(user.name);
      await User.updateOne({ _id: user._id }, { $set: { profileImageUrl: user.profileImageUrl } });
    }
    return { user, matchedBy: 'shareCode' };
  }

  throw new ApiError(404, 'Profile not found.');
}

async function listUsers({ search = '', page = 1, limit = 25 } = {}) {
  const safeLimit = Math.min(Math.max(Number(limit) || 25, 1), 100);
  const safePage = Math.max(Number(page) || 1, 1);
  const skip = (safePage - 1) * safeLimit;

  const filter = {};
  const term = (search || '').trim();
  if (term) {
    const escaped = term.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const regex = new RegExp(escaped, 'i');
    filter.$or = [
      { name: regex },
      { username: regex },
      { email: regex },
      { shareCode: regex },
      { oldShareCodes: regex },
    ];
  }

  const [users, total] = await Promise.all([
    User.find(filter).sort({ createdAt: -1 }).skip(skip).limit(safeLimit),
    User.countDocuments(filter),
  ]);

  return {
    users: users.map((user) => user.toJSON()),
    total,
    page: safePage,
    limit: safeLimit,
    pages: Math.ceil(total / safeLimit) || 1,
  };
}

/** Registers (or refreshes) a push token for this user, moving it off any other account first. */
async function registerDeviceToken(userId, { token, platform, utcOffsetMinutes }) {
  // The device's UTC offset (sent by newer apps) times "Reminders to post".
  const offset = Number.isFinite(utcOffsetMinutes)
    ? Math.min(Math.max(Math.round(utcOffsetMinutes / 15) * 15, -720), 840)
    : null;
  const offsetUpdate = offset === null ? {} : { reminderUtcOffsetMinutes: offset };

  // The app re-registers on launch; when this user already has the token
  // there is nothing to move, so just mark it as current.
  const refreshed = await User.updateOne(
    { _id: userId, 'deviceTokens.token': token },
    {
      $set: {
        'deviceTokens.$.platform': platform,
        'deviceTokens.$.updatedAt': new Date(),
        ...offsetUpdate,
      },
    }
  );
  if (refreshed.matchedCount > 0) return;

  await User.updateMany(
    { _id: { $ne: userId }, 'deviceTokens.token': token },
    { $pull: { deviceTokens: { token } } }
  );

  await User.updateOne(
    { _id: userId },
    {
      $push: { deviceTokens: { token, platform, updatedAt: new Date() } },
      ...(offset === null ? {} : { $set: offsetUpdate }),
    }
  );
}

const NOTIFICATION_PREF_KEYS = ['matches', 'messages', 'reminders'];

// Every setting defaults to on, including for accounts created before they
// existed.
function toNotificationPrefs(prefs) {
  return Object.fromEntries(
    NOTIFICATION_PREF_KEYS.map((key) => [key, prefs?.[key] !== false])
  );
}

async function getNotificationPrefs(userId) {
  const user = await User.findById(userId).select('notificationPrefs').lean();
  if (!user) throw new ApiError(404, 'User not found.');
  return toNotificationPrefs(user.notificationPrefs);
}

/** Updates only the settings present in `updates`. */
async function updateNotificationPrefs(userId, updates) {
  const $set = {};
  for (const key of NOTIFICATION_PREF_KEYS) {
    if (typeof updates[key] === 'boolean') {
      $set[`notificationPrefs.${key}`] = updates[key];
    }
  }
  const user = Object.keys($set).length
    ? await User.findByIdAndUpdate(userId, { $set }, { new: true })
        .select('notificationPrefs')
        .lean()
    : await User.findById(userId).select('notificationPrefs').lean();
  if (!user) throw new ApiError(404, 'User not found.');
  return toNotificationPrefs(user.notificationPrefs);
}

/** Pauses or resumes the user's web poll link. Returns the updated user. */
async function setLinkPaused(userId, paused) {
  const user = await User.findByIdAndUpdate(
    userId,
    { $set: { linkPaused: paused === true } },
    { new: true }
  );
  if (!user) throw new ApiError(404, 'User not found.');
  return user;
}

/** Removes a push token, e.g. on logout, so a signed-out device stops receiving pushes. */
async function unregisterDeviceToken(userId, token) {
  await User.updateOne(
    { _id: userId },
    { $pull: { deviceTokens: { token } } }
  );
}

async function setProStatus(userId, isPro) {
  const user = await User.findById(userId);
  if (!user) {
    throw new ApiError(404, 'User not found.');
  }

  user.adminPro = Boolean(isPro);
  // Preserve a paid subscription when an admin grant is removed.
  user.isPro = user.adminPro || user.storeProActive;
  user.proUpdatedAt = new Date();
  await user.save();

  return user;
}

module.exports = {
  getMe,
  updateMe,
  acceptTerms,
  deleteMe,
  deleteProfileImage,
  getPublicProfile,
  listUsers,
  setProStatus,
  registerDeviceToken,
  unregisterDeviceToken,
  getNotificationPrefs,
  updateNotificationPrefs,
  setLinkPaused,
};
