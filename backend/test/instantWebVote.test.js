// Web votes show at once. A voter with an account gets their name on the poll;
// a voter who signs up later sends a second, named poll next to the anonymous one.
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const ApiError = require('../src/utils/ApiError');

const FILE = path.join(__dirname, '../src/services/interactionService.js');
const TOKEN = 'a'.repeat(32);
const OWNER = 'owner-1';
const VOTER = 'voter-1';
const VOTED_AT = new Date();

const minutesFromVote = (minutes) => new Date(VOTED_AT.getTime() + minutes * 60 * 1000);

// A query that resolves to `value` through any chain of select/sort/lean calls.
function query(value) {
  const chain = {};
  for (const name of ['select', 'sort', 'lean', 'populate', 'limit']) chain[name] = () => chain;
  chain.then = (resolve, reject) => Promise.resolve(value).then(resolve, reject);
  return chain;
}

function setup({ voterCreatedAt, votedInApp = false, hiddenAt } = {}) {
  const pushes = [];
  const timers = [];
  const created = [];
  const saved = [];
  let filter;
  const pending = {
    deepLinkToken: TOKEN,
    status: 'pending',
    targetUserId: OWNER,
    type: 'crush',
    sessionId: 's1',
    expiresAt: minutesFromVote(60),
    async save() {},
  };
  const vote = {
    _id: 'vote-1',
    fromUser: null,
    toUser: OWNER,
    type: 'crush',
    createdAt: VOTED_AT,
    hiddenByRecipientAt: hiddenAt,
    metadata: { anonymous: true, pendingToken: TOKEN, source: 'web', sessionId: 's1' },
    set() {},
    async save() { saved.push(this.fromUser); },
  };
  const owner = { id: OWNER, name: 'Owner', blockedUsers: [], blockedVoterSessions: [] };
  const voter = { id: VOTER, name: 'Voter', blockedUsers: [], createdAt: voterCreatedAt };

  const stubs = {
    '../models/Interaction': {
      create: async (doc) => { created.push(doc); return { id: 'new', createdAt: new Date(), ...doc }; },
      exists: async () => votedInApp,
      find: (conditions) => { filter = conditions; return query([]); },
      findOne: (conditions) =>
        query('metadata.pendingToken' in conditions && conditions.fromUser !== VOTER ? vote : null),
    },
    '../models/Match': { findOne: () => query(null) },
    '../models/User': {
      exists: async () => false,
      findOne: () => query(owner),
      findById: (id) => query(id === OWNER ? owner : voter),
    },
    '../models/PendingInteraction': {
      create: async (doc) => ({ ...doc, pendingToken: doc.deepLinkToken }),
      findOne: () => query(pending),
      findOneAndUpdate: async () => {
        if (pending.status !== 'pending') return null;
        pending.status = 'finalized';
        return pending;
      },
      updateOne: async (_, { $set }) => Object.assign(pending, $set),
    },
    '../utils/ApiError': ApiError,
    '../utils/safety': require('../src/utils/safety'),
    './appConfigService': {},
    './blockService': {
      assertVoterSessionAllowed: async () => {},
      recipientStillWantsVote: async (interaction) => !interaction.hiddenByRecipientAt,
      visibleToRecipientFilter: () => ({ hiddenByRecipientAt: null }),
    },
    './notificationTextService': {
      textForVote: async ({ type }) => ({ title: 'New reaction', body: type }),
      textForMatch: async () => ({ title: 'Mutual', body: 'match' }),
    },
    './pushService': { sendToUser: async (_, message) => pushes.push(message.silent ? 'silent' : message.body) },
    '../config/env': {},
    '../utils/proEntitlement': require('../src/utils/proEntitlement'),
  };
  const sandbox = {
    module: { exports: {} },
    process: { env: {} },
    console: { error() {}, warn() {}, info() {}, log() {} },
    Date, Set, Map, Promise,
    setTimeout: (run, delayMs) => { timers.push({ run, delayMs }); return timers.length; },
    clearTimeout() {},
    require: (name) => (name in stubs ? stubs[name] : require(name)),
  };
  vm.runInNewContext(fs.readFileSync(FILE, 'utf8'), sandbox);
  const service = sandbox.module.exports;
  return {
    pushes, timers, created, saved, pending, service,
    finalize: () => service.finalizePendingInteraction({ token: TOKEN, currentUserId: VOTER }),
    listFilter: async () => { await service.getReceivedInteractions(OWNER); return filter; },
  };
}

test('an anonymous web vote is visible at once and its push follows in seconds', async () => {
  const app = setup();
  await app.service.createAnonymousResponse({
    shareCode: 'owner', type: 'crush', timestamp: Date.now(), sessionId: 's1', pendingToken: TOKEN,
  });
  assert.equal(app.created.length, 1);
  assert.equal(app.created[0].metadata.anonymous, true);
  assert.equal(app.created[0].metadata.pendingRevealUntil, undefined);
  assert.ok(!JSON.stringify(await app.listFilter()).includes('pendingReveal'));
  assert.equal(app.timers.length, 1);
  assert.ok(app.timers[0].delayMs <= 10 * 1000);
  await app.timers[0].run();
  assert.deepEqual(app.pushes, ['crush']);
});

test('an account from before the vote puts its name on the same poll', async () => {
  const app = setup({ voterCreatedAt: minutesFromVote(-60) });
  await app.finalize();
  assert.deepEqual(app.saved, [VOTER]);
  assert.equal(app.created.length, 0);
  assert.deepEqual(app.pushes, ['silent']);
  assert.equal(app.pending.status, 'finalized');
});

test('an account made after the vote sends one second, named poll', async () => {
  const app = setup({ voterCreatedAt: minutesFromVote(5) });
  const results = await Promise.allSettled([app.finalize(), app.finalize()]);
  assert.equal(results.filter((result) => result.status === 'fulfilled').length, 1);
  assert.deepEqual(app.saved, []);
  assert.equal(app.created.length, 1);
  assert.equal(app.created[0].fromUser, VOTER);
  assert.equal(app.created[0].metadata.anonymous, false);
  assert.deepEqual(app.pushes, ['crush']);
});

test('no second poll when the voter already voted in the app', async () => {
  const app = setup({ voterCreatedAt: minutesFromVote(5), votedInApp: true });
  await app.finalize();
  assert.equal(app.created.length, 0);
  assert.deepEqual(app.pushes, []);
});

test('the second poll stays hidden and silent when the creator hid the first', async () => {
  const app = setup({ voterCreatedAt: minutesFromVote(5), hiddenAt: minutesFromVote(1) });
  await app.finalize();
  assert.equal(app.created[0].hiddenByRecipientAt.getTime(), minutesFromVote(1).getTime());
  assert.deepEqual(app.pushes, []);
});
