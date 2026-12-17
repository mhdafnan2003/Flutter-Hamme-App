const test = require('node:test');
const assert = require('node:assert/strict');

const reminderService = require('../src/services/reminderService');

const DAY = 24 * 60 * 60 * 1000;
// 18:05 UTC: inside a 17–21 window for UTC users, outside it for UTC+5:30.
const NOW = new Date('2026-12-17T18:05:00Z');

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
  let config = { reminders: { enabled: true, ...reminders } };
  const User = {
    docs: users,
    find: (filter) => query(({ limit }) =>
      users
        .filter((u) => matches(u, filter))
        .sort((a, b) => String(a._id).localeCompare(String(b._id)))
        .slice(0, limit)
        .map((u) => ({ _id: u._id }))),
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
  return reminderService.runReminders({ now: NOW, models, push, random: () => 0, ...extra });
}

// ── Due-user selection ──────────────────────────────────────────────────────

test('only users who are due get a reminder', async () => {
  const models = fakeModels({
    users: [
      user('a-due'),
      user('b-pref-off', { notificationPrefs: { reminders: false } }),
      user('c-banned', { isBanned: true }),
      user('d-no-token', { deviceTokens: [] }),
      user('e-recent', { lastReminderAt: new Date(NOW.getTime() - 1 * DAY) }),
      user('f-old-reminder', { lastReminderAt: new Date(NOW.getTime() - 4 * DAY) }),
      user('g-night-there', { reminderUtcOffsetMinutes: 330 }), // 23:35 local
      user('h-prefs-missing', { notificationPrefs: undefined }), // defaults to on
    ],
    reminders: { frequencyDays: 3, windowStartHour: 17, windowEndHour: 21 },
  });
  const push = fakePush();
  const result = await run(models, push);

  assert.deepEqual(push.sent.map((m) => m.userId).sort(), ['a-due', 'f-old-reminder', 'h-prefs-missing']);
  assert.equal(result.sent, 3);
  for (const message of push.sent) assert.equal(message.data.type, 'reminder');
  assert.equal(models.User.docs.find((u) => u._id === 'a-due').lastReminderAt, NOW);
  assert.equal(models.User.docs.find((u) => u._id === 'b-pref-off').lastReminderAt, null);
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

test('users without a stored offset use the fallback time zone', async () => {
  const users = [user('unknown', { reminderUtcOffsetMinutes: null })];
  const inWindow = fakePush();
  await run(fakeModels({ users, reminders: { fallbackUtcOffsetMinutes: 0 } }), inWindow);
  assert.equal(inWindow.sent.length, 1);

  const outside = fakePush();
  const users2 = [user('unknown', { reminderUtcOffsetMinutes: null })];
  await run(fakeModels({ users: users2, reminders: { fallbackUtcOffsetMinutes: 330 } }), outside);
  assert.equal(outside.sent.length, 0);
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

test('picks a message variant at random', async () => {
  const variants = [{ title: 'One', body: '1' }, { title: 'Two', body: '2' }];
  const push = fakePush();
  await run(fakeModels({ users: [user('a')], reminders: { variants } }), push, { random: () => 0.99 });
  assert.equal(push.sent[0].title, 'Two');
});

// ── Pure helpers ────────────────────────────────────────────────────────────

test('send window, including windows that wrap past midnight', () => {
  const evening = { windowStartHour: 17, windowEndHour: 21 };
  assert.equal(reminderService.isInWindow(17 * 60, evening), true);
  assert.equal(reminderService.isInWindow(21 * 60, evening), false);
  const late = { windowStartHour: 22, windowEndHour: 2 };
  assert.equal(reminderService.isInWindow(23 * 60, late), true);
  assert.equal(reminderService.isInWindow(60, late), true);
  assert.equal(reminderService.isInWindow(12 * 60, late), false);
});

test('buildDueUserFilter picks the time zones inside the window and requires the pref', () => {
  // At 18:05 UTC a 03:00–04:00 window is reached only by offsets around +9:00.
  const filter = reminderService.buildDueUserFilter(NOW, {
    enabled: true,
    windowStartHour: 3,
    windowEndHour: 4,
  });
  const offsets = filter.$and[1].$or[0].reminderUtcOffsetMinutes.$in;
  assert.ok(offsets.includes(540));
  assert.ok(!offsets.includes(0));
  assert.equal(filter.$and[1].$or.length, 1); // the UTC fallback is outside the window
  assert.equal(filter['notificationPrefs.reminders'].$ne, false);
});

test('normalizeSettings clamps values and keeps defaults', () => {
  const s = reminderService.normalizeSettings({
    frequencyDays: 999,
    windowStartHour: 5,
    windowEndHour: 5,
    variants: [{ title: ' Hi ', body: ' there ' }, { title: '', body: 'x' }],
  });
  assert.equal(s.frequencyDays, 60);
  assert.equal(s.windowStartHour, reminderService.DEFAULT_SETTINGS.windowStartHour);
  assert.deepEqual(s.variants, [{ title: 'Hi', body: 'there' }]);
  assert.equal(s.enabled, false);
  assert.equal(reminderService.normalizeSettings(undefined).variants.length, 3);
});

test('updateSettings refuses to turn reminders on without a message', async () => {
  const models = fakeModels();
  await assert.rejects(
    reminderService.updateSettings({ enabled: true, variants: [] }, models),
    /at least one message/
  );
});
