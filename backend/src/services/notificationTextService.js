const mongoose = require('mongoose');

const AppConfig = require('../models/AppConfig');
const Interaction = require('../models/Interaction');
const User = require('../models/User');
const ApiError = require('../utils/ApiError');

// The texts of the vote, match and play-reset pushes. They live in
// AppConfig.notificationTexts and are edited from the admin panel; whatever is
// not saved there uses the text below. (Story reminders: reminderService.)

const LIMITS = { titleMax: 60, bodyMax: 180, countEveryMin: 2, countEveryMax: 100 };

const DEFAULT_TEXTS = Object.freeze({
  picked: { title: 'Someone just picked you 👀', body: 'Friend, Crush or Frenemy?' },
  frenemy: { title: "You've got a new Frenemy 😬", body: 'Any guesses?' },
  crush: { title: 'Someone hit Crush 💜', body: "Play to find out if it's mutual." },
  count: { title: '{count} people reacted to you today', body: 'One might surprise you.' },
  quick: { title: 'That was quick ⚡', body: 'Your link already got a reaction' },
  match: { title: "It's mutual 👀", body: 'Open to see who.' },
  playReset1: { title: 'Your plays are back ⚡', body: 'Who are you picking this time?' },
  playReset2: { title: 'New round unlocked', body: 'Your match could be in this one.' },
});
const TEXT_KEYS = Object.keys(DEFAULT_TEXTS);
const DEFAULT_COUNT_EVERY = 5;

// "That was quick" is for the first reaction ever, this soon after joining.
const QUICK_WINDOW_MS = 24 * 60 * 60 * 1000;
const MINUTE_MS = 60 * 1000;
const DAY_MS = 24 * 60 * MINUTE_MS;
// India, for phones whose app has not sent its time zone yet.
const DEFAULT_UTC_OFFSET_MINUTES = 330;

/** Fills in defaults and trims every text, so callers can trust the result. */
function normalizeTexts(raw) {
  const texts = {};
  for (const key of TEXT_KEYS) {
    const saved = raw?.texts?.[key] || {};
    texts[key] = {
      enabled: saved.enabled !== false,
      title: String(saved.title ?? '').trim().slice(0, LIMITS.titleMax) || DEFAULT_TEXTS[key].title,
      body: String(saved.body ?? '').trim().slice(0, LIMITS.bodyMax) || DEFAULT_TEXTS[key].body,
    };
  }
  const every = Math.round(Number(raw?.countEvery));
  return {
    texts,
    countEvery: Number.isFinite(every)
      ? Math.min(Math.max(every, LIMITS.countEveryMin), LIMITS.countEveryMax)
      : DEFAULT_COUNT_EVERY,
  };
}

async function getTexts() {
  const doc = await AppConfig.findOne({}).select('notificationTexts').lean();
  return normalizeTexts(doc?.notificationTexts);
}

async function updateTexts(input) {
  const before = await getTexts();
  for (const [key, text] of Object.entries(input.texts || {})) {
    if (!TEXT_KEYS.includes(key)) throw new ApiError(422, 'Unknown notification.');
    if (!String(text?.title ?? '').trim() || !String(text?.body ?? '').trim()) {
      throw new ApiError(422, 'Every message needs a title and a text.');
    }
  }
  const settings = normalizeTexts({
    texts: { ...before.texts, ...input.texts },
    countEvery: input.countEvery ?? before.countEvery,
  });
  await AppConfig.findOneAndUpdate(
    {},
    { $set: { notificationTexts: settings } },
    { upsert: true, new: true, setDefaultsOnInsert: true }
  );
  return { before, settings };
}

function pickOne(items, random = Math.random) {
  return items[Math.floor(random() * items.length) % items.length];
}

function fillCount(text, count) {
  return {
    title: text.title.replaceAll('{count}', String(count)),
    body: text.body.replaceAll('{count}', String(count)),
  };
}

/** When the user's current local day began, as a UTC date. */
function startOfLocalDay(at, utcOffsetMinutes) {
  const offsetMs = (utcOffsetMinutes ?? DEFAULT_UTC_OFFSET_MINUTES) * MINUTE_MS;
  return new Date(Math.floor((at.getTime() + offsetMs) / DAY_MS) * DAY_MS - offsetMs);
}

/** People who reacted since `since`. A web voter's later, named poll is the same person. */
async function countPeople(toUserId, since, until) {
  const rows = await Interaction.aggregate([
    {
      $match: {
        toUser: new mongoose.Types.ObjectId(String(toUserId)),
        createdAt: { $gte: since, $lte: until },
      },
    },
    { $group: { _id: { $ifNull: ['$metadata.pendingToken', '$_id'] } } },
    { $count: 'people' },
  ]);
  return rows[0]?.people || 0;
}

/**
 * The text for a new vote, or null when an admin turned all of them off:
 *  - "quick" for a new account's first reaction;
 *  - "count" for every Nth person of the local day;
 *  - otherwise the text of the vote's type. A friend vote has none of its own
 *    and uses "picked", so crush and frenemy votes use "picked" half of the time
 *    too; else "picked" would always mean friend.
 */
async function textForVote({ toUserId, type, votedAt = new Date(), random = Math.random }) {
  const [{ texts, countEvery }, user] = await Promise.all([
    getTexts(),
    User.findById(toUserId).select('createdAt reminderUtcOffsetMinutes').lean(),
  ]);

  const isNewAccount = user?.createdAt && votedAt - user.createdAt <= QUICK_WINDOW_MS;
  if (texts.quick.enabled && isNewAccount) {
    if ((await countPeople(toUserId, new Date(0), votedAt)) === 1) return texts.quick;
  }
  if (texts.count.enabled) {
    const since = startOfLocalDay(votedAt, user?.reminderUtcOffsetMinutes);
    const people = await countPeople(toUserId, since, votedAt);
    if (people > 0 && people % countEvery === 0) return fillCount(texts.count, people);
  }
  const choices = [texts.picked, type === 'friend' ? null : texts[type]]
    .filter((text) => text?.enabled);
  return choices.length ? pickOne(choices, random) : null;
}

async function textForMatch() {
  const { texts } = await getTexts();
  return texts.match.enabled ? texts.match : null;
}

async function textForPlayReset(random = Math.random) {
  const { texts } = await getTexts();
  const choices = [texts.playReset1, texts.playReset2].filter((text) => text.enabled);
  return choices.length ? pickOne(choices, random) : null;
}

module.exports = {
  LIMITS,
  TEXT_KEYS,
  DEFAULT_TEXTS,
  DEFAULT_UTC_OFFSET_MINUTES,
  normalizeTexts,
  startOfLocalDay,
  fillCount,
  getTexts,
  updateTexts,
  textForVote,
  textForMatch,
  textForPlayReset,
};
