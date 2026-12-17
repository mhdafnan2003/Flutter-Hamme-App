const test = require('node:test');
const assert = require('node:assert/strict');

const {
  msUntilNextRun,
  schedulerEnabled,
  startReminderScheduler,
} = require('../src/services/reminderScheduler');

const MIN = 60 * 1000;

test('next run is at the coming hh:05 UTC', () => {
  assert.equal(msUntilNextRun(new Date('2026-12-17T10:00:00Z')), 5 * MIN);
  assert.equal(msUntilNextRun(new Date('2026-12-17T10:04:59.500Z')), 500);
  // Exactly at :05 the run for this hour is starting: the next is an hour on.
  assert.equal(msUntilNextRun(new Date('2026-12-17T10:05:00Z')), 60 * MIN);
  assert.equal(msUntilNextRun(new Date('2026-12-17T10:30:00Z')), 35 * MIN);
  assert.equal(msUntilNextRun(new Date('2026-12-31T23:59:00Z')), 6 * MIN);
});

test('the scheduler stays off on Vercel, when switched off, and under tests', () => {
  assert.equal(schedulerEnabled({}), true);
  assert.equal(schedulerEnabled({ VERCEL: '1' }), false);
  assert.equal(schedulerEnabled({ REMINDERS_SCHEDULER: 'off' }), false);
  assert.equal(schedulerEnabled({ REMINDERS_SCHEDULER: 'OFF' }), false);
  assert.equal(schedulerEnabled({ NODE_ENV: 'test' }), false);
  assert.equal(schedulerEnabled({ NODE_TEST_CONTEXT: 'child' }), false);
  assert.equal(startReminderScheduler({ env: { VERCEL: '1' } }), null);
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

test('runs hourly, re-arms after each run and survives failures', async () => {
  const fake = fakeTimers();
  const runs = [];
  const handle = startReminderScheduler({
    env: {},
    setTimer: fake.setTimer,
    clearTimer: fake.clearTimer,
    run: async (options) => {
      runs.push(options);
      if (runs.length === 1) throw new Error('db down');
      return { sent: 1 };
    },
  });
  assert.ok(handle);
  assert.equal(fake.timers.length, 1);
  assert.ok(fake.timers[0].unrefed);
  assert.ok(fake.timers[0].ms > 0 && fake.timers[0].ms <= 60 * MIN);

  fake.timers[0].fn();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(fake.timers.length, 2, 'the next hour is scheduled even though the run failed');
  assert.equal(runs[0].trigger, 'schedule');

  fake.timers[1].fn();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(runs.length, 2);

  handle.stop();
  assert.ok(fake.timers[2].cleared);
});

test('an hour that starts while the previous run is still going is skipped', async () => {
  const fake = fakeTimers();
  let finish;
  let runs = 0;
  const handle = startReminderScheduler({
    env: {},
    setTimer: fake.setTimer,
    clearTimer: fake.clearTimer,
    run: () => { runs += 1; return new Promise((resolve) => { finish = resolve; }); },
  });
  const first = handle.tick();
  await handle.tick();
  assert.equal(runs, 1);
  finish({ sent: 0 });
  await first;
  const second = handle.tick();
  assert.equal(runs, 2, 'runs again once the previous run is done');
  finish({ sent: 0 });
  await second;
  handle.stop();
});
