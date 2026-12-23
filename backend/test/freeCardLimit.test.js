// Free users get 20 profiles per window; the 21st is refused by the server
// until 60 minutes after the first one.
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const AppConfigModel = require('../src/models/AppConfig');
const adminPanel = require('../src/views/adminPanel');

const MINUTE = 60 * 1000;

// Runs the real service with in-memory models. `saved` is the settings
// document from the admin panel, or null when none was ever saved.
function loadService({ saved = null, user = {}, clock = { now: Date.now() } } = {}) {
  let session = null;
  class FakeDate extends Date {
    constructor(...args) {
      super(...(args.length ? args : [clock.now]));
    }
    static now() {
      return clock.now;
    }
  }
  const lean = (value) => ({ select: () => lean(value), lean: async () => value });
  const stubs = {
    '../models/AppConfig': { findOne: () => lean(saved) },
    '../models/User': { findById: () => lean(user), updateOne: async () => {} },
    '../models/CardSession': {
      findOne: () => lean(session),
      findOneAndUpdate: async (filter, update) => {
        if (update.$inc) {
          if (!session || session.windowStartedAt <= filter.windowStartedAt.$gt) return null;
          session = { ...session, count: session.count + update.$inc.count };
        } else {
          session = { ...update.$set };
        }
        return session;
      },
    },
    '../config/cardLimitDefaults': require('../src/config/cardLimitDefaults'),
    '../utils/proEntitlement': require('../src/utils/proEntitlement'),
  };
  const sandbox = { module: { exports: {} }, Date: FakeDate, Promise, require: (name) => stubs[name] };
  const file = path.join(__dirname, '../src/services/appConfigService.js');
  vm.runInNewContext(fs.readFileSync(file, 'utf8'), sandbox);
  return sandbox.module.exports;
}

async function viewsUntilLimited(service, max = 50) {
  let views = 0;
  while (views < max && !(await service.getCardLimitStatus('me')).limited) {
    await service.recordCardView('me');
    views += 1;
  }
  return views;
}

test('a free user can see 20 profiles, then has to wait', async () => {
  const service = loadService();
  assert.equal((await service.getCardLimitStatus('me')).viewsLeft, 20);
  assert.equal(await viewsUntilLimited(service), 20);
  const status = await service.getCardLimitStatus('me');
  assert.equal(status.viewsLeft, 0);
  assert.equal(status.maxCards, 20);
  assert.ok(new Date(status.resetAt) > new Date());
});

test('after 60 minutes, and not before, the next 20 profiles open', async () => {
  const clock = { now: Date.now() };
  const start = clock.now;
  const service = loadService({ clock });
  await viewsUntilLimited(service);
  const status = await service.getCardLimitStatus('me');
  assert.equal(status.cooldownMinutes, 60);
  assert.equal(Date.parse(status.resetAt), start + 60 * MINUTE);

  clock.now = start + 60 * MINUTE - 1;
  assert.equal((await service.getCardLimitStatus('me')).limited, true);
  clock.now = start + 60 * MINUTE;
  assert.equal((await service.getCardLimitStatus('me')).limited, false);
  assert.equal(await viewsUntilLimited(service), 20);
});

test('a settings document created without values also gets 20 and 60', () => {
  const settings = new AppConfigModel();
  assert.equal(settings.freeUserCardLimit, 20);
  assert.equal(settings.cardCooldownMinutes, 60);
});

test('the admin panel shows the same defaults', () => {
  assert.match(adminPanel, /id="cardLimit"[^>]*placeholder="20"/);
  assert.match(adminPanel, /id="cooldownMinutes"[^>]*placeholder="60"/);
  assert.match(adminPanel, /cardCooldownMinutes \|\| 60;/);
});

test('values saved in the admin panel still win over the defaults', async () => {
  const service = loadService({ saved: { freeUserCardLimit: 12, cardCooldownMinutes: 5 } });
  assert.equal(await viewsUntilLimited(service), 12);
  assert.equal((await service.getCardLimitStatus('me')).cooldownMinutes, 5);
});

test('Pro users have no limit', async () => {
  const service = loadService({ user: { adminPro: true, isPro: true } });
  assert.equal(await viewsUntilLimited(service, 30), 30);
});
