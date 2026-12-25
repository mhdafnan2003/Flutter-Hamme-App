// In-process notification jobs for long-running servers (Railway):
//  - "Reminders to post", every 15 minutes (:00, :15, :30, :45);
//  - "your plays are back", every minute.
// On Vercel the schedule in vercel.json (api/reminders.js) runs the reminders
// instead, so this stays off there. Both jobs claim each user atomically, so
// overlapping runs or several replicas never send twice.
//
// REMINDERS_SCHEDULER=off turns both off.

const playResetService = require('./playResetService');
const reminderService = require('./reminderService');
const logger = require('../utils/logger');

const MINUTE_MS = 60 * 1000;
const REMINDERS_EVERY_MS = 15 * MINUTE_MS;
const REMINDERS_TIME_BUDGET_MS = 12 * MINUTE_MS;

/** Milliseconds from `now` until the next whole multiple of `everyMs` (> 0). */
function msUntilNextRun(everyMs, now = new Date()) {
  return everyMs - (now.getTime() % everyMs);
}

function schedulerEnabled(env = process.env) {
  if (env.VERCEL) return false;
  if (String(env.REMINDERS_SCHEDULER || '').toLowerCase() === 'off') return false;
  if (env.NODE_ENV === 'test' || env.NODE_TEST_CONTEXT) return false;
  return true;
}

/**
 * Runs `run` at every multiple of `everyMs`, skipping a turn while the previous
 * one is still going. Timers are unref'd so they never keep the process alive.
 */
function startJob({ name, everyMs, run, setTimer = setTimeout, clearTimer = clearTimeout }) {
  let timer = null;
  let running = false;
  let stopped = false;

  async function tick() {
    if (running) return;
    running = true;
    try {
      await run();
    } catch (error) {
      logger.error(`[${name}] Scheduled run failed: ${error?.message || error}`);
    } finally {
      running = false;
    }
  }

  function scheduleNext() {
    if (stopped) return;
    timer = setTimer(() => {
      scheduleNext();
      tick();
    }, msUntilNextRun(everyMs));
    timer?.unref?.();
  }

  scheduleNext();
  return {
    stop() {
      stopped = true;
      if (timer) clearTimer(timer);
    },
    tick,
  };
}

/** Starts both jobs. Returns a handle with stop(), or null when disabled. */
function startReminderScheduler({
  env = process.env,
  runReminders = () => reminderService.runReminders({ timeBudgetMs: REMINDERS_TIME_BUDGET_MS }),
  runPlayResets = () => playResetService.runPlayResets(),
  ...timers
} = {}) {
  if (!schedulerEnabled(env)) return null;
  const jobs = [
    startJob({ name: 'Reminders', everyMs: REMINDERS_EVERY_MS, run: runReminders, ...timers }),
    startJob({ name: 'PlayReset', everyMs: MINUTE_MS, run: runPlayResets, ...timers }),
  ];
  logger.info('[Reminders] Notification jobs started.');
  return { stop: () => jobs.forEach((job) => job.stop()) };
}

module.exports = { msUntilNextRun, schedulerEnabled, startJob, startReminderScheduler };
