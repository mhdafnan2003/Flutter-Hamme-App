const test = require('node:test');
const assert = require('node:assert/strict');

const reminderService = require('../src/services/reminderService');

const DAY = 24 * 60 * 60 * 1000;
// 11:30 in UTC (first story message).
const NOW = new Date('2026-12-17T11:30:02Z');
const at = (iso) => new Date(iso);

// ── A tiny in-memory stand-in for the Mongo queries the job makes ───────────

function get(doc, path) {
  return path.split('.').reduce((value, key) => (value == null ? undefined : value[key]), doc);
}

function same(a, b) {
  if (a instanceof Date || b instanceof Date) return a?.getTime?.() === b?.getTime?.();
  return String(a) === String(b);
}

function matchesValue(actual, cond) {
  if (cond === null) return actual == null;
  if (cond instanceof Date || typeof cond !== 'object') return same(actual, cond);
  return Object.entries(cond).every(([op, expected]) => {
    switch (op) {
      case '$ne': return expected === null ? actual != null : !same(actual, expected);
      case '$exists': return (actual !== undefined) === expected;
      case '$in': return expected.some((e) => (e === null ? actual == null : same(actual, e)));
      case '$lte': return actual != null && actual <= expected;
      case '$lt': return actual != null && actual < expected;
      case '$gt': return actual != null && actual > expected;
      default: throw new Error(`Unsupported operator ${op}`);
    }
  });
}

function matches(doc, filter) {
  return Object.entries(filter).every(([key, cond]) => {
    if (key === '$and') return cond.every((f) => matches(doc, f));
    if (key === '$or') return cond.some((f) => matches(doc, f));
    return matchesValue(get(doc, key), cond);
  });
}

function query(run) {
  const state = { limit: Infinity };
  const q = {
    sort: () => q,
    select: () => q,
    lean: () => q,
    limit: (n) => { state.limit = n; return q; },
    then: (resolve, reject) => Promise.resolve().then(() => run(state)).then(resolve, reject),
  };
  return q;
}

function fakeModels({ users = [], interactions = [], reminders = {} } = {}) {
  let config = {
    reminders: { ...reminderService.DEFAULT_SETTINGS, fallbackUtcOffsetMinutes: 0, ...reminders },
  };
  const User = {
    docs: users,
    find: (filter) => query(({ limit }) =>
      users
        .filter((u) => matches(u, filter))
        .sort((a, b) => String(a._id).localeCompare(String(b._id)))
        .slice(0, limit)
        .map((u) => ({ _id: u._id, reminderUtcOffsetMinutes: u.reminderUtcOffsetMinutes }))),
    updateOne: async (filter, update) => {
      const doc = users.find((u) => matches(u, filter));
      if (!doc) return { matchedCount: 0, modifiedCount: 0 };
      Object.assign(doc, update.$set);
      return { matchedCount: 1, modifiedCount: 1 };
    },
  };
  const Interaction = {
    distinct: async (field, filter) =>
      [...new Set(interactions.filter((i) => matches(i, filter)).map((i) => i[field]))],
  };
  const AppConfig = {
    findOne: () => query(() => config),
    findOneAndUpdate: async (_, update) => { config = { ...config, ...update.$set }; return config; },
    updateOne: async (_, update) => { config = { ...config, ...update.$set }; return {}; },
    get current() { return config; },
  };
  return { User, Interaction, AppConfig };
}

function user(id, overrides = {}) {
  return {
    _id: id,
    isBanned: false,
    notificationPrefs: { matches: true, messages: true, reminders: true },
    deviceTokens: [{ token: `t-${id}`, platform: 'ios' }],
    reminderUtcOffsetMinutes: 0,
    lastReminderAt: null,
    createdAt: new Date(NOW.getTime() - 60 * DAY),
    ...overrides,
  };
}

function fakePush() {
  const sent = [];
  return {
    sent,
    isConfigured: () => true,
    sendToUser: async (userId, message) => { sent.push({ userId, ...message }); return true; },
  };
}

async function run(models, push, extra = {}) {
  return reminderService.runReminders({ now: NOW, models, push, ...extra });
}

// ── Due-user selection ──────────────────────────────────────────────────────

test('everyone gets each of the four messages once a day, at its local time', async () => {
  const zones = { utc: 0, india: 330, newYork: -300, nepal: 345, unknown: null };
  const models = fakeModels({
    users: Object.entries(zones).map(([id, reminderUtcOffsetMinutes]) => user(id, { reminderUtcOffsetMinutes })),
    reminders: { fallbackUtcOffsetMinutes: 330 },
  });
  const push = fakePush();
  const got = {};
  // Two days of quarter-hourly runs, each a moment after the quarter.
  const start = at('2026-12-17T00:00:02Z').getTime();
  for (let i = 0; i < 2 * 96; i += 1) {
    const now = new Date(start + i * 15 * 60 * 1000);
    push.sent.length = 0;
    await run(models, push, { now });
    for (const { userId, title, data } of push.sent) {
      assert.equal(data.type, 'reminder');
      const local = new Date(now.getTime() + (zones[userId] ?? 330) * 60 * 1000);
      (got[userId] ||= []).push(local.toISOString().slice(11, 16) + ' ' + title);
    }
  }
  const expected = reminderService.DEFAULT_SETTINGS.messages.map((m) => m.time + ' ' + m.title);
  for (const id of Object.keys(zones)) {
    assert.equal(got[id].length, 8, id);
    for (const line of expected) assert.equal(got[id].filter((x) => x === line).length, 2, id + ' ' + line);
  }
});

test('skips people who turned reminders off, are banned or have no phone', async () => {
  const models = fakeModels({
    users: [
      user('a-due'),
      user('b-pref-off', { notificationPrefs: { reminders: false } }),
      user('c-banned', { isBanned: true }),
      user('d-no-token', { deviceTokens: [] }),
      user('e-already', { lastReminderAt: at('2026-12-17T11:30:01Z') }),
      user('f-yesterday', { lastReminderAt: at('2026-12-16T21:30:01Z') }),
      user('g-other-zone', { reminderUtcOffsetMinutes: 60 }),
      user('h-prefs-missing', { notificationPrefs: undefined }),
    ],
  });
  const push = fakePush();
  await run(models, push);
  assert.deepEqual(push.sent.map((m) => m.userId).sort(), ['a-due', 'f-yesterday', 'h-prefs-missing']);
});

test('a run missed during a restart is made up, but not hours later', async () => {
  const push = fakePush();
  await run(fakeModels({ users: [user('a')] }), push, { now: at('2026-12-17T12:10:00Z') });
  assert.equal(push.sent.length, 1);
  await run(fakeModels({ users: [user('a')] }), push, { now: at('2026-12-17T13:00:00Z') });
  assert.equal(push.sent.length, 1);
});

test('respects the reminders pref even if it is turned off after the page was read', async () => {
  const models = fakeModels({ users: [user('a'), user('b')] });
  const realFind = models.User.find;
  models.User.find = (filter) => {
    const q = realFind(filter);
    // The user turns reminders off between the read and the claim.
    models.User.docs.find((u) => u._id === 'b').notificationPrefs.reminders = false;
    return q;
  };
  const push = fakePush();
  await run(models, push);
  assert.deepEqual(push.sent.map((m) => m.userId), ['a']);
});

test('running twice sends each reminder once', async () => {
  const models = fakeModels({ users: [user('a'), user('b')] });
  const push = fakePush();
  await Promise.all([run(models, push), run(models, push)]);
  await run(models, push);
  assert.deepEqual(push.sent.map((m) => m.userId).sort(), ['a', 'b']);
});

test('targeting skips users who got a reaction recently and brand-new accounts', async () => {
  const models = fakeModels({
    users: [
      user('quiet'),
      user('active'),
      user('new', { createdAt: new Date(NOW.getTime() - 2 * DAY) }),
    ],
    interactions: [{ toUser: 'active', createdAt: new Date(NOW.getTime() - 3 * DAY) }],
    reminders: { inactiveDays: 7 },
  });
  const push = fakePush();
  const result = await run(models, push);
  assert.deepEqual(push.sent.map((m) => m.userId), ['quiet']);
  assert.equal(result.skippedActive, 1);
});

test('sends nothing, and claims nobody, when disabled or push is not configured', async () => {
  const disabled = fakeModels({ users: [user('a')], reminders: { enabled: false } });
  const push = fakePush();
  assert.equal((await run(disabled, push)).skipped, 'disabled');

  const noPush = fakeModels({ users: [user('a')] });
  const result = await run(noPush, { ...push, isConfigured: () => false });
  assert.equal(result.skipped, 'push_not_configured');
  assert.equal(noPush.User.docs[0].lastReminderAt, null);
  assert.equal(push.sent.length, 0);
});

test('processes users in batches', async () => {
  const users = Array.from({ length: 25 }, (_, i) => user(`u${String(i).padStart(2, '0')}`));
  const push = fakePush();
  const result = await run(fakeModels({ users }), push, { batchSize: 10 });
  assert.equal(result.sent, 25);
  assert.equal(result.considered, 25);
});

test('more than 2,000 people are reached in one run', async () => {
  const users = Array.from({ length: 2300 }, (_, i) => user('u' + String(i).padStart(4, '0')));
  assert.equal((await run(fakeModels({ users }), fakePush())).sent, 2300);
});

test('settings from before messages had times are replaced by the new messages, turned on', () => {
  const s = reminderService.normalizeSettings({ enabled: false, variants: [{ title: 'Old', body: 'x' }], frequencyDays: 3 });
  assert.equal(s.enabled, true);
  assert.deepEqual(s.messages.map((m) => m.time), ['11:30', '16:30', '19:30', '21:30']);
  assert.equal(s.fallbackUtcOffsetMinutes, 330);
});

test('normalizeSettings drops incomplete messages and off-quarter times', () => {
  const s = reminderService.normalizeSettings({
    messages: [
      { time: '20:15', title: ' Hi ', body: ' there ' },
      { time: '20:20', title: 'a', body: 'b' },
      { time: '09:00', title: '', body: 'b' },
    ],
  });
  assert.deepEqual(s.messages, [{ time: '20:15', title: 'Hi', body: 'there' }]);
  assert.equal(s.enabled, false);
});

test('updateSettings refuses to turn reminders on without a message', async () => {
  await assert.rejects(
    reminderService.updateSettings({ enabled: true, messages: [] }, fakeModels()),
    /at least one message/
  );
});
