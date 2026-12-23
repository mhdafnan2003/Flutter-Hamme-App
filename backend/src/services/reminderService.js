const AppConfig = require('../models/AppConfig');
const Interaction = require('../models/Interaction');
const User = require('../models/User');
const pushService = require('./pushService');
const ApiError = require('../utils/ApiError');
const logger = require('../utils/logger');

// "Reminders to post": occasional pushes nudging users to share their poll
// link again. Settings live in AppConfig.reminders and are edited from the
// admin panel; the scheduled job (api/reminders.js) calls runReminders()
// every hour.

const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;
// A run lands a few minutes after the hour (and Vercel adds jitter), so the
// frequency check allows this much slack: "every day" must not slip to every
// other day because today's run was two minutes earlier than yesterday's.
const FREQUENCY_SLACK_MS = HOUR_MS;
// Every real UTC offset is a multiple of 15 minutes, from -12:00 to +14:00.
const MIN_OFFSET = -720;
const MAX_OFFSET = 840;
const OFFSET_STEP = 15;

const LIMITS = {
  variantsMax: 20,
  titleMax: 60,
  bodyMax: 180,
  frequencyDaysMax: 60,
  inactiveDaysMax: 365,
};

const DEFAULT_SETTINGS = Object.freeze({
  enabled: false,
  variants: [
    { title: "Nobody's reacted in a while… 👀", body: 'Share your link again and see who has something to say.' },
    { title: 'Crush, friend or frenemy? 🤔', body: 'Find out what people really think. Post your Hamme link again.' },
    { title: 'Your poll is getting quiet', body: 'Add your link to your story to get new anonymous reactions.' },
  ],
  frequencyDays: 3,
  // Local time window, start inclusive and end exclusive, in whole hours.
  // A start later than the end wraps past midnight (e.g. 20 → 2).
  windowStartHour: 17,
  windowEndHour: 21,
  // Used for users whose app has not sent its UTC offset yet.
  fallbackUtcOffsetMinutes: 0,
  // 0 = remind everyone; N = only users with no reaction in the last N days.
  inactiveDays: 0,
});

function clampInt(value, min, max, fallback) {
  const n = Number(value);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(Math.max(Math.round(n), min), max);
}

function roundOffset(minutes) {
  const n = Number(minutes);
  if (!Number.isFinite(n)) return null;
  const rounded = Math.round(n / OFFSET_STEP) * OFFSET_STEP;
  return Math.min(Math.max(rounded, MIN_OFFSET), MAX_OFFSET);
}

function cleanVariants(variants) {
  if (!Array.isArray(variants)) return [];
  return variants
    .map((v) => ({
      title: String(v?.title ?? '').trim().slice(0, LIMITS.titleMax),
      body: String(v?.body ?? '').trim().slice(0, LIMITS.bodyMax),
    }))
    .filter((v) => v.title && v.body)
    .slice(0, LIMITS.variantsMax);
}

/** Fills in defaults and clamps every value, so the job can trust it. */
function normalizeSettings(raw) {
  const s = raw || {};
  const d = DEFAULT_SETTINGS;
  const variants = s.variants === undefined ? d.variants : cleanVariants(s.variants);
  let start = clampInt(s.windowStartHour, 0, 23, d.windowStartHour);
  let end = clampInt(s.windowEndHour, 1, 24, d.windowEndHour);
  if (start === end % 24) {
    start = d.windowStartHour;
    end = d.windowEndHour;
  }
  return {
    enabled: s.enabled === true,
    variants: variants.map((v) => ({ ...v })),
    frequencyDays: clampInt(s.frequencyDays, 1, LIMITS.frequencyDaysMax, d.frequencyDays),
    windowStartHour: start,
    windowEndHour: end,
    fallbackUtcOffsetMinutes: roundOffset(s.fallbackUtcOffsetMinutes) ?? d.fallbackUtcOffsetMinutes,
    inactiveDays: clampInt(s.inactiveDays, 0, LIMITS.inactiveDaysMax, d.inactiveDays),
  };
}

/** Whether a local minute-of-day (0–1439) falls inside the send window. */
function isInWindow(localMinute, { windowStartHour, windowEndHour }) {
  const start = windowStartHour * 60;
  const end = windowEndHour * 60;
  if (start < end) return localMinute >= start && localMinute < end;
  return localMinute >= start || localMinute < end; // wraps past midnight
}

/** The UTC offsets (minutes) whose local time is inside the window at `now`. */
function offsetsInWindow(now, settings) {
  const utcMinute = now.getUTCHours() * 60 + now.getUTCMinutes();
  const offsets = [];
  for (let offset = MIN_OFFSET; offset <= MAX_OFFSET; offset += OFFSET_STEP) {
    const local = (((utcMinute + offset) % 1440) + 1440) % 1440;
    if (isInWindow(local, settings)) offsets.push(offset);
  }
  return offsets;
}

function reminderCutoff(now, settings) {
  return new Date(now.getTime() - settings.frequencyDays * DAY_MS + FREQUENCY_SLACK_MS);
}

/** Matches users whose last reminder (if any) is older than the frequency. */
function notRemindedSince(cutoff) {
  return { $or: [{ lastReminderAt: null }, { lastReminderAt: { $lte: cutoff } }] };
}

/**
 * The MongoDB filter for users due a reminder at `now`, or null when nobody
 * can be (no time zone is inside the window). Reaction-based targeting is
 * applied separately (see filterInactive) because it needs another
 * collection.
 */
function buildDueUserFilter(now, rawSettings) {
  const settings = normalizeSettings(rawSettings);
  const offsets = offsetsInWindow(now, settings);
  const offsetClauses = [];
  if (offsets.length) offsetClauses.push({ reminderUtcOffsetMinutes: { $in: offsets } });
  if (offsets.includes(settings.fallbackUtcOffsetMinutes)) {
    offsetClauses.push({ reminderUtcOffsetMinutes: null });
  }
  if (!offsetClauses.length) return null;

  const filter = {
    isBanned: { $ne: true },
    'notificationPrefs.reminders': { $ne: false },
    'deviceTokens.0': { $exists: true },
    $and: [notRemindedSince(reminderCutoff(now, settings)), { $or: offsetClauses }],
  };
  if (settings.inactiveDays > 0) {
    // Accounts younger than the targeting period haven't been quiet that long.
    filter.createdAt = { $lte: new Date(now.getTime() - settings.inactiveDays * DAY_MS) };
  }
  return filter;
}

/** Drops users who received a reaction in the last `inactiveDays` days. */
async function filterInactive(models, userIds, now, settings) {
  if (!settings.inactiveDays || !userIds.length) return userIds;
  const since = new Date(now.getTime() - settings.inactiveDays * DAY_MS);
  const active = await models.Interaction.distinct('toUser', {
    toUser: { $in: userIds },
    createdAt: { $gt: since },
  });
  const activeSet = new Set(active.map(String));
  return userIds.filter((id) => !activeSet.has(String(id)));
}

function pickVariant(variants, random = Math.random) {
  return variants[Math.floor(random() * variants.length) % variants.length];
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
  if (settings.enabled && !settings.variants.length) {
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
 * Sends one reminder to every user due one right now. Safe to run twice or
 * concurrently: each user is claimed with an atomic update of
 * `lastReminderAt` before the push goes out, so a second run finds nobody.
 */
async function runReminders(options = {}) {
  const {
    now = new Date(),
    batchSize = 200,
    maxUsers = 2000,
    timeBudgetMs = 45000,
    concurrency = 10,
    random = Math.random,
    models = defaultModels(),
    push = pushService,
    trigger = 'schedule',
  } = options;
  const startedAt = Date.now();
  const result = { trigger, at: now, considered: 0, skippedActive: 0, claimed: 0, sent: 0, stoppedEarly: false, skipped: null };

  const { settings } = await getSettings(models);
  if (!settings.enabled) result.skipped = 'disabled';
  else if (!settings.variants.length) result.skipped = 'no_messages';
  else if (push.isConfigured && !push.isConfigured()) result.skipped = 'push_not_configured';

  const filter = result.skipped ? null : buildDueUserFilter(now, settings);
  if (!result.skipped && !filter) result.skipped = 'outside_window';

  if (filter) {
    const cutoff = reminderCutoff(now, settings);
    let lastId = null;
    while (result.claimed < maxUsers) {
      if (Date.now() - startedAt > timeBudgetMs) {
        result.stoppedEarly = true;
        break;
      }
      const page = await models.User.find(lastId ? { ...filter, _id: { $gt: lastId } } : filter)
        .sort({ _id: 1 })
        .limit(batchSize)
        .select('_id')
        .lean();
      if (!page.length) break;
      lastId = page[page.length - 1]._id;
      result.considered += page.length;

      const ids = page.map((u) => u._id);
      const due = await filterInactive(models, ids, now, settings);
      result.skippedActive += ids.length - due.length;

      await mapLimit(due.slice(0, maxUsers - result.claimed), concurrency, async (userId) => {
        // The claim re-checks the conditions that may have changed since the
        // page was read, and wins for exactly one concurrent run.
        const claim = await models.User.updateOne(
          {
            _id: userId,
            isBanned: { $ne: true },
            'notificationPrefs.reminders': { $ne: false },
            ...notRemindedSince(cutoff),
          },
          { $set: { lastReminderAt: now } }
        );
        if (claim.modifiedCount !== 1) return;
        result.claimed += 1;
        const variant = pickVariant(settings.variants, random);
        const sent = await push.sendToUser(userId, {
          title: variant.title,
          body: variant.body,
          data: { type: 'reminder' },
        });
        if (sent) result.sent += 1;
      });
      if (page.length < batchSize) break;
    }
  }

  result.durationMs = Date.now() - startedAt;
  await models.AppConfig.updateOne(
    {},
    { $set: { remindersLastRun: { ...result, at: now } } },
    { upsert: true }
  ).catch((error) => logger.error('[Reminders] Could not record the run', { message: error.message }));
  logger.info('[Reminders] Run finished', result);
  return result;
}

function defaultModels() {
  return { AppConfig, Interaction, User };
}

module.exports = {
  DEFAULT_SETTINGS,
  LIMITS,
  normalizeSettings,
  roundOffset,
  isInWindow,
  offsetsInWindow,
  buildDueUserFilter,
  getSettings,
  updateSettings,
  runReminders,
};
