const test = require('node:test');
const assert = require('node:assert/strict');

const {
  msUntilNextRun,
  schedulerEnabled,
  startJob,
  startReminderScheduler,
} = require('../src/services/reminderScheduler');

const MIN = 60 * 1000;
const QUARTER = 15 * MIN;

test('runs land on whole quarter hours', () => {
  assert.equal(msUntilNextRun(QUARTER, new Date('2026-12-17T10:01:00Z')), 14 * MIN);
  assert.equal(msUntilNextRun(QUARTER, new Date('2026-12-17T10:14:59.500Z')), 500);
  // Exactly on time the run is starting: the next is a quarter hour on.
  assert.equal(msUntilNextRun(QUARTER, new Date('2026-12-17T10:15:00Z')), QUARTER);
});

test('the scheduler stays off on Vercel, when switched off, and under tests', () => {
  assert.equal(schedulerEnabled({}), true);
  assert.equal(schedulerEnabled({ VERCEL: '1' }), false);
  assert.equal(schedulerEnabled({ REMINDERS_SCHEDULER: 'OFF' }), false);
  assert.equal(schedulerEnabled({ NODE_ENV: 'test' }), false);
  assert.equal(schedulerEnabled({ NODE_TEST_CONTEXT: 'child' }), false);
  assert.equal(startReminderScheduler({ env: { REMINDERS_SCHEDULER: 'off' } }), null);
});

function fakeTimers() {
  const timers = [];
  return {
    timers,
    setTimer: (fn, ms) => {
      const timer = { fn, ms, unrefed: false, unref() { this.unrefed = true; } };
      timers.push(timer);
      return timer;
    },
    clearTimer: (timer) => { timer.cleared = true; },
  };
}

test('starts the reminder and play-reset jobs, and stops both', () => {
  const { timers, ...fake } = fakeTimers();
  const handle = startReminderScheduler({ env: {}, ...fake });
  assert.equal(timers.length, 2);
  assert.ok(timers[1].ms <= MIN);
  handle.stop();
  assert.ok(timers.every((timer) => timer.cleared && timer.unrefed));
});

test('a job re-arms after each run and survives failures', async () => {
  const { timers, ...fake } = fakeTimers();
  let runs = 0;
  const job = startJob({
    name: 'x', everyMs: QUARTER, ...fake,
    run: async () => { runs += 1; if (runs === 1) throw new Error('db down'); },
  });
  timers[0].fn();
  await new Promise((resolve) => setImmediate(resolve));
  timers[1].fn();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(runs, 2);
  assert.equal(timers.length, 3);
  job.stop();
  assert.ok(timers[2].cleared);
});

test('a turn is skipped while the previous run is still going', async () => {
  const { timers, ...fake } = fakeTimers();
  let finish;
  let runs = 0;
  const job = startJob({
    name: 'x', everyMs: MIN, ...fake,
    run: () => { runs += 1; return new Promise((resolve) => { finish = resolve; }); },
  });
  const first = job.tick();
  await job.tick();
  assert.equal(runs, 1);
  finish();
  await first;
  const second = job.tick();
  assert.equal(runs, 2);
  finish();
  await second;
  job.stop();
});
