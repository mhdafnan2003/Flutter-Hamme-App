// In-process hourly "Reminders to post" job for long-running servers (Railway).
// It runs at minute :05 UTC every hour, the same slot as the Vercel schedule in
// vercel.json. On Vercel that schedule (api/reminders.js) runs the job instead,
// so this one stays off there. runReminders() claims each user atomically via
// lastReminderAt, so an overlap with an admin "Run now" is harmless.
//
// REMINDERS_SCHEDULER=off turns it off (e.g. when several replicas run and
// only one should send, though double runs are safe).

const reminderService = require('./reminderService');
const logger = require('../utils/logger');

const RUN_AT_MINUTE = 5;
const HOUR_MS = 60 * 60 * 1000;
const TIME_BUDGET_MS = 10 * 60 * 1000;

/** Milliseconds from `now` until the next hh:05:00 UTC (always > 0). */
function msUntilNextRun(now = new Date()) {
  const next = new Date(now.getTime());
  next.setUTCMinutes(RUN_AT_MINUTE, 0, 0);
  if (next.getTime() <= now.getTime()) next.setTime(next.getTime() + HOUR_MS);
  return next.getTime() - now.getTime();
}

function schedulerEnabled(env = process.env) {
  if (env.VERCEL) return false;
  if (String(env.REMINDERS_SCHEDULER || '').toLowerCase() === 'off') return false;
  if (env.NODE_ENV === 'test' || env.NODE_TEST_CONTEXT) return false;
  return true;
}

/**
 * Starts the hourly timer chain. Returns a handle with stop(), or null when
 * the scheduler is disabled. Timers are unref'd so they never keep the process
 * alive on shutdown.
 */
function startReminderScheduler({
  env = process.env,
  run = (options) => reminderService.runReminders(options),
  setTimer = setTimeout,
  clearTimer = clearTimeout,
} = {}) {
  if (!schedulerEnabled(env)) return null;

  let timer = null;
  let running = false;
  let stopped = false;

  async function tick() {
    if (running) {
      logger.warn('[Reminders] Previous run still in progress; skipping this hour.');
      return;
    }
    running = true;
    try {
      const result = await run({ trigger: 'schedule', timeBudgetMs: TIME_BUDGET_MS });
      logger.info('[Reminders] Scheduled run', {
        sent: result?.sent,
        claimed: result?.claimed,
        skipped: result?.skipped,
      });
    } catch (error) {
      logger.error(`[Reminders] Scheduled run failed: ${error?.message || error}`);
    } finally {
      running = false;
    }
  }

  function scheduleNext() {
    if (stopped) return;
    timer = setTimer(() => {
      scheduleNext();
      tick();
    }, msUntilNextRun());
    timer?.unref?.();
  }

  scheduleNext();
  logger.info('[Reminders] Hourly scheduler started (runs at :05 UTC).');
  return {
    stop() {
      stopped = true;
      if (timer) clearTimer(timer);
    },
    tick,
  };
}

module.exports = { msUntilNextRun, schedulerEnabled, startReminderScheduler };
