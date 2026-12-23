const User = require('../models/User');
const ApiError = require('../utils/ApiError');
const generateShareCode = require('../utils/generateShareCode');
const logger = require('../utils/logger');

// Link names made before they were shortened, e.g. "govind-39df6e". New names
// have no dash, so a renamed user never matches again.
const LONG_SHARE_CODE = /^[a-z0-9]+-[a-f0-9]{6}$/;

async function createUniqueShareCode(name) {
  // Common names can use up the short endings, so each retry adds a character.
  for (let attempt = 0; attempt < 5; attempt += 1) {
    const shareCode = generateShareCode(name, 3 + attempt);
    const conflict = await User.exists({
      $or: [{ shareCode }, { username: shareCode }],
    });
    if (!conflict) {
      return shareCode;
    }
  }

  throw new ApiError(500, 'Unable to allocate a share code.');
}

/** Gives every user with a long link name a short one. The old link keeps working. */
async function shortenLongShareCodes() {
  const users = await User.find({ shareCode: LONG_SHARE_CODE }).select('name shareCode').lean();
  let changed = 0;
  for (const user of users) {
    try {
      const shareCode = await createUniqueShareCode(user.name || undefined);
      // Matching the old name too keeps a second server from renaming twice.
      const result = await User.updateOne(
        { _id: user._id, shareCode: user.shareCode },
        { $set: { shareCode }, $addToSet: { oldShareCodes: user.shareCode } }
      );
      changed += result.modifiedCount;
    } catch (error) {
      // Keeps the long name; the next start tries again.
      logger.error(`Could not shorten the link name of user ${user._id}: ${error.message}`);
    }
  }
  if (users.length) logger.info(`Shortened ${changed} of ${users.length} long link names.`);
  return changed;
}

module.exports = { createUniqueShareCode, shortenLongShareCodes };
