const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');
const ApiError = require('../src/utils/ApiError');

const SOURCE = fs.readFileSync(path.join(__dirname, '../src/services/senderHintsService.js'), 'utf8');

function load({ interaction = null, user = null, env = {} } = {}) {
  const calls = { interactionFilter: null };
  const query = (value) => {
    const q = { select: () => q, lean: () => q, then: (resolve, reject) => Promise.resolve(value).then(resolve, reject) };
    return q;
  };
  const sandbox = {
    module: { exports: {} },
    process: { env },
    console: { error: () => {} },
    Date, Intl, Number, Math, String, Object, Boolean, decodeURIComponent,
    require: (name) => {
      if (name === '../models/Interaction') {
        return { findOne: (filter) => { calls.interactionFilter = filter; return query(interaction); } };
      }
      if (name === '../models/User') return { findById: () => query(user) };
      if (name === '../utils/ApiError') return ApiError;
      if (name === '../utils/proEntitlement') return require('../src/utils/proEntitlement');
      return require(name);
    },
  };
  vm.runInNewContext(SOURCE, sandbox);
  return { service: sandbox.module.exports, calls };
}

const IPHONE_UA = 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4.1 Mobile/15E148 Safari/604.1';
const SAFARI_26_UA = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.1 Mobile/15E148 Safari/604.1';
const REDUCED_ANDROID_UA = 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
const FULL_ANDROID_UA = 'Mozilla/5.0 (Linux; Android 13; SM-S918B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/112.0.0.0 Mobile Safari/537.36';

test('reads phone type, OS version and browser from an iPhone user agent', () => {
  const { service } = load();
  const device = service.deviceFromUserAgent(IPHONE_UA);
  assert.equal(device.phoneType, 'iPhone');
  assert.equal(device.osName, 'iOS');
  assert.equal(device.osVersion, '17.4.1');
  assert.equal(device.browser, 'Mobile Safari');
});

test('uses Safari 26 own version instead of the frozen iOS 18.6', () => {
  const { service } = load();
  assert.equal(service.deviceFromUserAgent(SAFARI_26_UA).osVersion, '26.1');
});

test('hides the frozen "Android 10; K" values unless client hints give real ones', () => {
  const { service } = load();
  const bare = service.deviceFromUserAgent(REDUCED_ANDROID_UA);
  assert.equal(bare.osName, 'Android');
  assert.equal(bare.osVersion, null);
  assert.equal(bare.phoneType, null);

  const hinted = service.deviceFromUserAgent(REDUCED_ANDROID_UA, { model: 'Pixel 8', platformVersion: '14.0.0' });
  assert.equal(hinted.osVersion, '14');
  assert.equal(hinted.phoneType, 'Pixel 8');

  const junk = service.deviceFromUserAgent(REDUCED_ANDROID_UA, { model: '<script>', platformVersion: 'latest' });
  assert.equal(junk.osVersion, null);
  assert.equal(junk.phoneType, null);
});

test('client hints never override a full user agent', () => {
  const { service } = load();
  const device = service.deviceFromUserAgent(FULL_ANDROID_UA, { model: 'Fake', platformVersion: '99' });
  assert.equal(device.osVersion, '13');
  assert.equal(device.phoneType, 'Samsung SM-S918B');
});

test('rounds coordinates to 0.05 degrees and rejects nonsense', () => {
  const { service } = load();
  assert.equal(service.roundCoordinate('11.5874', 90), 11.6);
  assert.equal(service.roundCoordinate('75.7804', 180), 75.8);
  assert.equal(service.roundCoordinate('-33.8688', 90), -33.85);
  assert.equal(service.roundCoordinate('abc', 90), null);
  assert.equal(service.roundCoordinate('200', 180), null);
});

test('geo headers are ignored unless the API runs on Vercel', () => {
  const headers = {
    'x-vercel-ip-city': 'S%C3%A3o%20Paulo',
    'x-vercel-ip-country': 'BR',
    'x-vercel-ip-country-region': 'SP',
    'x-vercel-ip-latitude': '-23.5475',
    'x-vercel-ip-longitude': '-46.6361',
  };
  assert.equal(load().service.locationFromHeaders(headers), null);

  const location = load({ env: { VERCEL: '1' } }).service.locationFromHeaders(headers);
  assert.equal(location.city, 'São Paulo');
  assert.equal(location.regionCode, 'SP');
  assert.equal(location.countryCode, 'BR');
  assert.equal(location.countryName, 'Brazil');
  assert.equal(location.latitude, -23.55);
  assert.equal(location.longitude, -46.65);
});

test('buildSenderHints stores no IP address', async () => {
  const { service } = load({ env: { VERCEL: '1' } });
  const req = {
    ip: '203.0.113.7',
    headers: { 'x-vercel-ip-city': 'Perambra', 'x-vercel-ip-country': 'IN', 'user-agent': IPHONE_UA },
    get: (name) => (name === 'user-agent' ? IPHONE_UA : undefined),
  };
  const hints = await service.buildSenderHints(req, {});
  assert.equal(hints.location.city, 'Perambra');
  assert.equal(hints.carrier, null, 'no MaxMind database configured');
  assert.ok(!JSON.stringify(hints).includes('203.0.113.7'));
});

const MATCH_ID = 'anonymous:65f1c0ffee00000000000001';
const PRO_USER = { isPro: true, storeProActive: true, proExpiryAt: new Date(Date.now() + 86400000) };

test('only the owner of the match can read its hints', async () => {
  const { service, calls } = load({ interaction: null, user: PRO_USER });
  await assert.rejects(
    service.getSenderHintsForMatch({ userId: 'someone-else', matchId: MATCH_ID }),
    (error) => error.statusCode === 404,
  );
  assert.equal(calls.interactionFilter.toUser, 'someone-else');
  assert.equal(calls.interactionFilter.fromUser, null);
  assert.equal(calls.interactionFilter['metadata.anonymousMatched'], true);
});

test('named matches never have hints', async () => {
  const { service, calls } = load({ user: PRO_USER });
  await assert.rejects(
    service.getSenderHintsForMatch({ userId: 'me', matchId: '65f1c0ffee00000000000001' }),
    (error) => error.statusCode === 404,
  );
  assert.equal(calls.interactionFilter, null);
});

test('a non-Pro owner gets a distinct PRO_REQUIRED error', async () => {
  const interaction = { createdAt: new Date(), senderHints: { device: { phoneType: 'iPhone' } } };
  const expired = { isPro: true, storeProActive: true, proExpiryAt: new Date(Date.now() - 1000) };
  const { service } = load({ interaction, user: expired });
  await assert.rejects(
    service.getSenderHintsForMatch({ userId: 'me', matchId: MATCH_ID }),
    (error) => error.statusCode === 403 && error.details.code === 'PRO_REQUIRED',
  );
});

test('a Pro owner gets the stored hints, and older votes say none are available', async () => {
  const createdAt = new Date('2026-12-12T10:44:00Z');
  const interaction = {
    createdAt,
    senderHints: {
      device: { phoneType: 'iPhone', osName: 'iOS', osVersion: '18.7', browser: 'Mobile Safari' },
      location: { city: 'Perambra', countryName: 'India', latitude: 11.6, longitude: 75.75 },
      carrier: null,
    },
  };
  const hints = await load({ interaction, user: PRO_USER }).service
    .getSenderHintsForMatch({ userId: 'me', matchId: MATCH_ID });
  assert.equal(hints.available, true);
  assert.equal(hints.phone.phoneType, 'iPhone');
  assert.equal(hints.phone.carrier, null);
  assert.equal(hints.phone.sentAt, createdAt);
  assert.equal(hints.location.city, 'Perambra');
  assert.equal(hints.location.radiusMeters, 4000);

  const old = await load({ interaction: { createdAt }, user: PRO_USER }).service
    .getSenderHintsForMatch({ userId: 'me', matchId: MATCH_ID });
  assert.equal(old.available, false);
  assert.equal(old.code, 'NO_SENDER_HINTS');
});
