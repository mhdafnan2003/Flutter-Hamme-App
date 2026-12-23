// Free users get 20 profiles per window; the 21st is refused by the server.
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const AppConfigModel = require('../src/models/AppConfig');

// Runs the real service with in-memory models. `saved` is the settings
// document from the admin panel, or null when none was ever saved.
function loadService({ saved = null, user = {} } = {}) {
  let session = null;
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
    '../utils/proEntitlement': require('../src/utils/proEntitlement'),
  };
  const sandbox = { module: { exports: {} }, Date, Promise, require: (name) => stubs[name] };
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

test('a settings document created without a limit also gets 20', () => {
  assert.equal(new AppConfigModel().freeUserCardLimit, 20);
});

test('a limit saved in the admin panel still wins over the default', async () => {
  const service = loadService({ saved: { freeUserCardLimit: 12, cardCooldownMinutes: 60 } });
  assert.equal(await viewsUntilLimited(service), 12);
});

test('Pro users have no limit', async () => {
  const service = loadService({ user: { adminPro: true, isPro: true } });
  assert.equal(await viewsUntilLimited(service, 30), 30);
});
