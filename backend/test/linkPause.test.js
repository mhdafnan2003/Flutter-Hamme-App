// "Pause my link": PATCH /profiles/me/link-pause, the paused web poll page and
// the vote endpoints that must refuse a paused link (while Play still works).
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const express = require('express');
const ApiError = require('../src/utils/ApiError');
const safety = require('../src/utils/safety');
const errorHandler = require('../src/middleware/errorHandler');

const src = (file) => path.join(__dirname, '../src', file);

// Runs a source file with its local requires replaced by `stubs`.
function load(file, stubs) {
  const sandbox = {
    module: { exports: {} },
    process: { env: {} },
    console: { error: () => {}, warn: () => {}, info: () => {}, log: () => {} },
    Date, Set, Map, Promise,
    // Delayed vote pushes are not part of these tests: never fire them.
    setTimeout: () => ({ unref() {} }),
    clearTimeout: () => {},
    require: (name) => (name in stubs ? stubs[name] : require(name)),
  };
  vm.runInNewContext(fs.readFileSync(src(file), 'utf8'), sandbox);
  return sandbox.module.exports;
}

const isLinkPaused = (error) =>
  error instanceof ApiError && error.statusCode === 410 && error.details?.code === 'LINK_PAUSED';

// --- User model ------------------------------------------------------------

test('User.linkPaused defaults to false and is in the profile JSON', () => {
  const User = require('../src/models/User');
  const user = new User({ name: 'Test User', shareCode: 'abc123' });
  assert.equal(user.toJSON().linkPaused, false);
  user.linkPaused = true;
  assert.equal(user.toJSON().linkPaused, true);
});

// --- Route + controller ----------------------------------------------------

async function withProfileRoutes(fn) {
  const saved = [];
  const userService = {
    setLinkPaused: async (userId, paused) => {
      saved.push({ userId, paused });
      return { linkPaused: paused, toJSON: () => ({ id: userId, name: 'Test', linkPaused: paused }) };
    },
  };
  const profileController = load('controllers/profileController.js', {
    '../services/blockService': {},
    '../services/reportService': {},
    '../services/userService': userService,
    '../utils/safety': safety,
  });
  const authMiddleware = (req, res, next) => {
    if (req.headers.authorization !== 'Bearer ok') {
      return next(new ApiError(401, 'Unauthorized.'));
    }
    req.auth = { userId: 'user-1' };
    return next();
  };
  const router = load('routes/profileRoutes.js', {
    '../controllers/profileController': profileController,
    '../middleware/authMiddleware': authMiddleware,
    '../middleware/validateRequest': require('../src/middleware/validateRequest'),
  });
  const app = express();
  app.use(express.json());
  app.use('/profiles', router);
  app.use(errorHandler);
  const server = app.listen(0);
  await new Promise((resolve) => server.once('listening', resolve));
  const base = `http://127.0.0.1:${server.address().port}/profiles`;
  const patch = (body, auth = 'Bearer ok') =>
    fetch(`${base}/me/link-pause`, {
      method: 'PATCH',
      headers: { 'content-type': 'application/json', ...(auth ? { authorization: auth } : {}) },
      body: JSON.stringify(body),
    });
  try {
    await fn({ patch, saved });
  } finally {
    server.close();
  }
}

test('PATCH /profiles/me/link-pause saves the state and returns the profile', async () => {
  await withProfileRoutes(async ({ patch, saved }) => {
    for (const paused of [true, false]) {
      const res = await patch({ paused });
      assert.equal(res.status, 200);
      const body = await res.json();
      // The app reads user.linkPaused, then the top-level linkPaused.
      assert.equal(body.user.linkPaused, paused);
      assert.equal(body.linkPaused, paused);
    }
    assert.deepEqual(saved, [
      { userId: 'user-1', paused: true },
      { userId: 'user-1', paused: false },
    ]);
  });
});

test('PATCH /profiles/me/link-pause needs a JSON boolean and a signed-in user', async () => {
  await withProfileRoutes(async ({ patch, saved }) => {
    for (const body of [{}, { paused: 'true' }, { paused: 1 }, { paused: null }]) {
      assert.equal((await patch(body)).status, 422, JSON.stringify(body));
    }
    assert.equal((await patch({ paused: true }, null)).status, 401);
    assert.equal(saved.length, 0);
  });
});

// --- Public web page endpoint ----------------------------------------------

function publicController({ user, onVote = async () => ({ ok: true }) }) {
  const calls = { hints: 0 };
  const controller = load('controllers/publicController.js', {
    '../services/userService': { getPublicProfile: async () => ({ user, matchedBy: 'shareCode' }) },
    '../services/appConfigService': {},
    '../services/interactionService': { createAnonymousResponse: onVote },
    '../services/senderHintsService': {
      buildSenderHints: async () => { calls.hints += 1; return { device: 'x' }; },
    },
    '../utils/safety': safety,
  });
  return { controller, calls };
}

function fakeRes() {
  const res = { statusCode: null, body: null };
  res.status = (code) => { res.statusCode = code; return res; };
  res.json = (body) => { res.body = body; return res; };
  return res;
}

const profileUser = (linkPaused) => ({
  id: 'u1', name: 'Alex', username: 'alex', instagramId: 'alex.ig',
  profileImageUrl: 'https://img/alex.png', shareCode: 'abc123', linkPaused,
});

test('public profile of a paused link reports it expired and hides the profile', async () => {
  const { controller } = publicController({ user: profileUser(true) });
  const res = fakeRes();
  await controller.getPublicProfile({ params: { identifier: 'abc123' } }, res);
  assert.equal(res.statusCode, 200);
  assert.equal(res.body.user, null);
  assert.equal(res.body.isExpired, true);
  assert.equal(res.body.linkPaused, true);
  assert.equal(res.body.code, 'LINK_PAUSED');
});

test('public profile of an active link is unchanged', async () => {
  const { controller } = publicController({ user: profileUser(false) });
  const res = fakeRes();
  await controller.getPublicProfile({ params: { identifier: 'abc123' } }, res);
  assert.equal(res.body.user.name, 'Alex');
  assert.equal(res.body.isExpired, false);
  assert.equal(res.body.linkPaused, false);
  assert.ok(res.body.expiresAt);
});

test('anonymous web vote passes sender hints lazily and still builds them', async () => {
  let received;
  const { controller, calls } = publicController({
    user: profileUser(false),
    onVote: async (args) => { received = await args.senderHints(); return { ok: true }; },
  });
  const res = fakeRes();
  await controller.createAnonymousResponse(
    { body: { shareCode: 'abc123', type: 'crush', timestamp: Date.now() }, headers: {} },
    res
  );
  assert.equal(res.statusCode, 201);
  assert.equal(calls.hints, 1);
  assert.deepEqual(received, { device: 'x' });
});

// --- Vote endpoints ----------------------------------------------------------

function interactionService(target) {
  const created = [];
  const query = (value) => {
    const q = { select: () => q, sort: () => q, populate: () => q, lean: () => q,
      then: (resolve, reject) => Promise.resolve(value).then(resolve, reject) };
    return q;
  };
  const User = {
    findOne: () => query(target),
    findById: (id) => query(id === target.id ? target : { id, _id: id, name: 'Voter' }),
    exists: async () => false,
  };
  const Interaction = {
    findOne: () => query(null),
    create: async (doc) => {
      created.push(doc);
      return { ...doc, id: 'i1', _id: 'i1', createdAt: new Date(), toJSON: () => ({ ...doc, id: 'i1' }) };
    },
    deleteOne: async () => {},
  };
  const PendingInteraction = {
    create: async (doc) => { created.push({ pending: doc }); return { ...doc, id: 'p1' }; },
    deleteOne: async () => {},
  };
  const service = load('services/interactionService.js', {
    '../models/Interaction': Interaction,
    '../models/Match': { findOneAndUpdate: () => query(null) },
    '../models/User': User,
    '../models/PendingInteraction': PendingInteraction,
    '../utils/ApiError': ApiError,
    '../utils/safety': safety,
    './appConfigService': {
      getCardLimitStatus: async () => ({ limited: false }),
      recordCardView: async () => ({ limited: false }),
    },
    './blockService': { assertVoterSessionAllowed: async () => {} },
    './notificationTextService': {
      textForVote: async ({ type }) => ({ title: 'New reaction', body: type }),
      textForMatch: async () => ({ title: 'Mutual', body: 'match' }),
    },
    './pushService': { sendToUser: async () => true },
    '../config/env': {},
    '../utils/proEntitlement': require('../src/utils/proEntitlement'),
  });
  return { service, created };
}

const target = (linkPaused) => ({
  id: 'owner', _id: 'owner', shareCode: 'abc123', name: 'Owner',
  blockedUsers: [], blockedVoterSessions: [], notificationPrefs: {}, linkPaused,
});

test('web vote on a paused link is refused with LINK_PAUSED before any hints work', async () => {
  const { service, created } = interactionService(target(true));
  let hintsBuilt = false;
  await assert.rejects(
    service.createAnonymousResponse({
      shareCode: 'abc123', type: 'crush', timestamp: Date.now(), sessionId: 's1',
      senderHints: async () => { hintsBuilt = true; return {}; },
    }),
    isLinkPaused
  );
  assert.equal(hintsBuilt, false);
  assert.equal(created.length, 0);
});

test('web vote on an active link stores the lazily built sender hints', async () => {
  const { service, created } = interactionService(target(false));
  await service.createAnonymousResponse({
    shareCode: 'abc123', type: 'crush', timestamp: Date.now(), sessionId: 's1',
    senderHints: async () => ({ device: 'iPhone' }),
  });
  const vote = created.find((doc) => !doc.pending);
  assert.deepEqual(vote.senderHints, { device: 'iPhone' });
});

test('share-code and pending (link) votes are refused on a paused link', async () => {
  const { service, created } = interactionService(target(true));
  await assert.rejects(
    service.createInteraction({ fromUserId: 'voter', shareCode: 'abc123', type: 'friend' }),
    isLinkPaused
  );
  await assert.rejects(
    service.createPendingInteraction({ targetUserId: 'owner', type: 'friend' }),
    isLinkPaused
  );
  assert.equal(created.length, 0);
});

test('in-app Play votes still reach a user whose link is paused', async () => {
  const { service, created } = interactionService(target(true));
  const result = await service.createInteractionByTargetId({
    fromUserId: 'voter', targetUserId: 'owner', type: 'crush',
  });
  assert.equal(result.interaction.toUser, 'owner');
  assert.equal(created.length, 1);
});
