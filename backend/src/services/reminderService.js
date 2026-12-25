const AppConfig = require('../models/AppConfig');
const Interaction = require('../models/Interaction');
const User = require('../models/User');
const pushService = require('./pushService');
const { DEFAULT_UTC_OFFSET_MINUTES } = require('./notificationTextService');
const ApiError = require('../utils/ApiError');
const logger = require('../utils/logger');

// "Reminders to post": pushes that nudge users to share their poll link in a
// story. Each message has its own time of day, in the user's local time.
// Settings live in AppConfig.reminders and are edited from the admin panel; the
// scheduler calls runReminders() every 15 minutes.

const MINUTE_MS = 60 * 1000;
const DAY_MS = 24 * 60 * MINUTE_MS;
const DAY_MINUTES = 24 * 60;
// Every real UTC offset is a multiple of 15 minutes, from -12:00 to +14:00, and
// so is every message time: one of the quarter-hourly runs is always on time.
const STEP = 15;
const MIN_OFFSET = -720;
const MAX_OFFSET = 840;
// A run missed during a restart, or cut short, is made up for this long.
const CATCH_UP_MINUTES = 45;

const LIMITS = { messagesMax: 20, titleMax: 60, bodyMax: 180, inactiveDaysMax: 365 };
const TIME_PATTERN = /^([01]\d|2[0-3]):(00|15|30|45)$/;

const DEFAULT_SETTINGS = Object.freeze({
  enabled: true,
  messages: [
    { time: '11:30', title: 'Your story could be hiding a Crush 💌', body: 'Post your link and find out.' },
    { time: '16:30', title: 'Who has a crush on you? 👀', body: 'Post your link and find out.' },
    { time: '19:30', title: "Some people won't DM you 🤫", body: 'They might tap your link' },
    { time: '21:30', title: "It's peak scroll time 📲", body: 'Drop your link on your story' },
  ],
  // Used for users whose app has not sent its UTC offset yet.
  fallbackUtcOffsetMinutes: DEFAULT_UTC_OFFSET_MINUTES,
  // 0 = remind everyone; N = only users with no reaction in the last N days.
  inactiveDays: 0,
});

function clampInt(value, min, max, fallback) {
  const n = Number(value ?? NaN);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(Math.max(Math.round(n), min), max);
}

function cleanMessages(messages) {
  return messages
    .map((m) => ({
      time: String(m?.time ?? ''),
      title: String(m?.title ?? '').trim().slice(0, LIMITS.titleMax),
      body: String(m?.body ?? '').trim().slice(0, LIMITS.bodyMax),
    }))
    .filter((m) => TIME_PATTERN.test(m.time) && m.title && m.body)
    .slice(0, LIMITS.messagesMax)
    .sort((a, b) => a.time.localeCompare(b.time));
}

/**
 * Fills in defaults and clamps every value, so the job can trust it. Settings
 * saved before messages had their own times are replaced by the defaults.
 */
function normalizeSettings(raw) {
  const d = DEFAULT_SETTINGS;
  const s = Array.isArray(raw?.messages) ? raw : d;
  const offset = clampInt(s.fallbackUtcOffsetMinutes, MIN_OFFSET, MAX_OFFSET, d.fallbackUtcOffsetMinutes);
  return {
    enabled: s.enabled === true,
    messages: cleanMessages(s.messages),
    fallbackUtcOffsetMinutes: Math.round(offset / STEP) * STEP,
    inactiveDays: clampInt(s.inactiveDays, 0, LIMITS.inactiveDaysMax, d.inactiveDays),
  };
}

/**
 * Which message each time zone is due at `now`: Map of UTC offset (minutes) →
 * { message, dueAt }. Someone reminded at or after `dueAt` already got it.
 */
function dueByOffset(now, settings) {
  const slot = Math.floor(now.getTime() / (STEP * MINUTE_MS)) * STEP; // minutes since 1970
  const due = new Map();
  for (let offset = MIN_OFFSET; offset <= MAX_OFFSET; offset += STEP) {
    const local = (((slot + offset) % DAY_MINUTES) + DAY_MINUTES) % DAY_MINUTES;
    let best = null;
    for (const message of settings.messages) {
      const [hour, minute] = message.time.split(':').map(Number);
      const late = (local - (hour * 60 + minute) + DAY_MINUTES) % DAY_MINUTES;
      if (late <= CATCH_UP_MINUTES && (!best || late < best.late)) best = { message, late };
    }
    if (best) due.set(offset, { message: best.message, dueAt: new Date((slot - best.late) * MINUTE_MS) });
  }
  return due;
}

function notRemindedSince(dueAt) {
  return { $or: [{ lastReminderAt: null }, { lastReminderAt: { $lt: dueAt } }] };
}

/** The MongoDB filter for users due a reminder, given dueByOffset()'s result. */
function buildDueUserFilter(now, settings, due) {
  // Time zones due since the same moment share one clause.
  const groups = new Map();
  for (const [offset, { dueAt }] of due) {
    const key = dueAt.getTime();
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(offset);
    if (offset === settings.fallbackUtcOffsetMinutes) groups.get(key).push(null);
  }
  const filter = {
    isBanned: { $ne: true },
    'notificationPrefs.reminders': { $ne: false },
    'deviceTokens.0': { $exists: true },
    $or: [...groups].map(([dueAt, offsets]) => ({
      $and: [{ reminderUtcOffsetMinutes: { $in: offsets } }, notRemindedSince(new Date(dueAt))],
    })),
  };
  if (settings.inactiveDays > 0) {
    // Accounts younger than the targeting period haven't been quiet that long.
    filter.createdAt = { $lte: new Date(now.getTime() - settings.inactiveDays * DAY_MS) };
  }
  return filter;
}

/** Drops users who received a reaction in the last `inactiveDays` days. */
async function filterInactive(models, users, now, settings) {
  if (!settings.inactiveDays || !users.length) return users;
  const since = new Date(now.getTime() - settings.inactiveDays * DAY_MS);
  const active = await models.Interaction.distinct('toUser', {
    toUser: { $in: users.map((u) => u._id) },
    createdAt: { $gt: since },
  });
  const activeSet = new Set(active.map(String));
  return users.filter((u) => !activeSet.has(String(u._id)));
}

async function mapLimit(items, limit, fn) {
  let next = 0;
  const workers = Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (next < items.length) {
      const item = items[next++];
      await fn(item);
    }
  });
  await Promise.all(workers);
}

// ── Settings storage ─────────────────────────────────────────────────────────

async function getSettings(models = defaultModels()) {
  const doc = await models.AppConfig.findOne({}).select('reminders remindersLastRun').lean();
  return {
    settings: normalizeSettings(doc?.reminders),
    lastRun: doc?.remindersLastRun || null,
  };
}

async function updateSettings(input, models = defaultModels()) {
  const { settings: current } = await getSettings(models);
  const merged = { ...current };
  for (const key of Object.keys(DEFAULT_SETTINGS)) {
    if (input[key] !== undefined) merged[key] = input[key];
  }
  const settings = normalizeSettings(merged);
  if (settings.enabled && !settings.messages.length) {
    throw new ApiError(400, 'Add at least one message before turning reminders on.');
  }
  await models.AppConfig.findOneAndUpdate(
    {},
    { $set: { reminders: settings } },
    { upsert: true, new: true, setDefaultsOnInsert: true }
  );
  return { before: current, settings };
}

// ── The job ──────────────────────────────────────────────────────────────────

/**
 * Sends every user the message whose local time has just come. Safe to run
 * twice or concurrently: each user is claimed with an atomic update of
 * `lastReminderAt` before the push goes out, so a second run finds nobody.
 */
async function runReminders(options = {}) {
  const {
    now = new Date(),
    batchSize = 500,
    timeBudgetMs = 45000,
    concurrency = 20,
    models = defaultModels(),
    push = pushService,
    trigger = 'schedule',
  } = options;
  const startedAt = Date.now();
  const result = { trigger, at: now, considered: 0, skippedActive: 0, claimed: 0, sent: 0, stoppedEarly: false, skipped: null };

  const { settings } = await getSettings(models);
  const due = dueByOffset(now, settings);
  if (!settings.enabled) result.skipped = 'disabled';
  else if (!settings.messages.length) result.skipped = 'no_messages';
  else if (push.isConfigured && !push.isConfigured()) result.skipped = 'push_not_configured';
  else if (!due.size) result.skipped = 'nothing_due';

  if (!result.skipped) {
    const filter = buildDueUserFilter(now, settings, due);
    let lastId = null;
    for (;;) {
      if (Date.now() - startedAt > timeBudgetMs) {
        result.stoppedEarly = true;
        break;
      }
      const page = await models.User.find(lastId ? { ...filter, _id: { $gt: lastId } } : filter)
        .sort({ _id: 1 })
        .limit(batchSize)
        .select('_id reminderUtcOffsetMinutes')
        .lean();
      if (!page.length) break;
      lastId = page[page.length - 1]._id;
      result.considered += page.length;

      const users = await filterInactive(models, page, now, settings);
      result.skippedActive += page.length - users.length;

      await mapLimit(users, concurrency, async (user) => {
        const { message, dueAt } = due.get(user.reminderUtcOffsetMinutes ?? settings.fallbackUtcOffsetMinutes);
        // The claim re-checks the conditions that may have changed since the
        // page was read, and wins for exactly one concurrent run.
        const claim = await models.User.updateOne(
          {
            _id: user._id,
            isBanned: { $ne: true },
            'notificationPrefs.reminders': { $ne: false },
            ...notRemindedSince(dueAt),
          },
          { $set: { lastReminderAt: now } }
        );
        if (claim.modifiedCount !== 1) return;
        result.claimed += 1;
        const sent = await push.sendToUser(user._id, {
          title: message.title,
          body: message.body,
          data: { type: 'reminder' },
        });
        if (sent) result.sent += 1;
      });
      if (page.length < batchSize) break;
    }
  }

  result.durationMs = Date.now() - startedAt;
  // Most quarter-hourly runs have nobody to remind; keep the last useful one.
  if (trigger !== 'schedule' || result.claimed || (result.skipped && result.skipped !== 'nothing_due')) {
    await models.AppConfig.updateOne(
      {},
      { $set: { remindersLastRun: { ...result, at: now } } },
      { upsert: true }
    ).catch((error) => logger.error('[Reminders] Could not record the run', { message: error.message }));
  }
  logger.info('[Reminders] Run finished', result);
  return result;
}

function defaultModels() {
  return { AppConfig, Interaction, User };
}

module.exports = {
  DEFAULT_SETTINGS,
  LIMITS,
  TIME_PATTERN,
  normalizeSettings,
  dueByOffset,
  getSettings,
  updateSettings,
  runReminders,
};
