const crypto = require('crypto');

// No vowels (so the ending never spells a word) and no 0, 1 or l, which are
// easy to misread when a link is typed by hand.
const SUFFIX_CHARS = '23456789bcdfghjkmnpqrstvwxz';
const DEFAULT_SUFFIX_LENGTH = 3;

/** Short poll link name: up to 10 letters of the name plus a random ending, e.g. "govind4k7". */
function generateShareCode(name = 'user', suffixLength = DEFAULT_SUFFIX_LENGTH) {
  const base = name.toLowerCase().replace(/[^a-z0-9]+/g, '').slice(0, 10) || 'user';
  let suffix = '';
  for (let i = 0; i < suffixLength; i += 1) {
    suffix += SUFFIX_CHARS[crypto.randomInt(SUFFIX_CHARS.length)];
  }
  return `${base}${suffix}`;
}

module.exports = generateShareCode;
