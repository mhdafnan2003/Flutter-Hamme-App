// The IP database lookups behind sender hints. Fake readers only: these tests
// never open a file or touch the network.
process.env.NODE_ENV = 'test';

const test = require('node:test');
const assert = require('node:assert/strict');

const geoIp = require('../src/services/geoIpService');

function fakeReader(record) {
  const seen = [];
  return { seen, get: (ip) => { seen.push(ip); return record; } };
}

test('normalizes IPv4-mapped addresses and rejects non-IPs', () => {
  assert.equal(geoIp.normalizeIp('::ffff:49.36.0.1'), '49.36.0.1');
  assert.equal(geoIp.normalizeIp('2001:4860:4860::8888'), '2001:4860:4860::8888');
  assert.equal(geoIp.normalizeIp('not-an-ip'), null);
  assert.equal(geoIp.normalizeIp(undefined), null);
});

test('private, loopback and link-local addresses count as private', () => {
  for (const ip of ['10.1.2.3', '127.0.0.1', '172.16.0.1', '172.31.255.255', '192.168.1.1',
    '169.254.1.1', '100.64.0.1', '0.0.0.0', '::1', '::', 'fd00::1', 'fe80::1']) {
    assert.equal(geoIp.isPrivateIp(ip), true, ip);
  }
  for (const ip of ['49.36.0.1', '8.8.8.8', '172.32.0.1', '100.128.0.1', '2001:4860:4860::8888']) {
    assert.equal(geoIp.isPrivateIp(ip), false, ip);
  }
});

test('looks up public IPs (without the ::ffff: prefix) in both databases', async () => {
  const city = fakeReader({ city: { names: { en: 'Mangaluru' } } });
  const asn = fakeReader({ autonomous_system_organization: 'Reliance Jio Infocomm Limited' });
  geoIp.setReadersForTest({ city, asn });
  const records = await geoIp.lookup('::ffff:49.36.0.1');
  assert.equal(records.city.city.names.en, 'Mangaluru');
  assert.equal(records.asn.autonomous_system_organization, 'Reliance Jio Infocomm Limited');
  assert.deepEqual(city.seen, ['49.36.0.1']);
  assert.deepEqual(asn.seen, ['49.36.0.1']);
});

test('private IPs are never looked up', async () => {
  const city = fakeReader({ city: { names: { en: 'Nowhere' } } });
  geoIp.setReadersForTest({ city, asn: city });
  for (const ip of ['::ffff:10.0.0.4', '127.0.0.1', '::1', 'garbage', undefined]) {
    assert.deepEqual(await geoIp.lookup(ip), { city: null, asn: null });
  }
  assert.deepEqual(city.seen, []);
});

test('SENDER_HINTS_GEOIP=off disables lookups', async () => {
  const city = fakeReader({ city: { names: { en: 'Mangaluru' } } });
  geoIp.setReadersForTest({ city, asn: null });
  process.env.SENDER_HINTS_GEOIP = 'off';
  try {
    assert.deepEqual(await geoIp.lookup('49.36.0.1'), { city: null, asn: null });
    assert.deepEqual(city.seen, []);
  } finally {
    delete process.env.SENDER_HINTS_GEOIP;
  }
});

test('with no database loaded (and downloads off in tests) lookups return nothing', async () => {
  geoIp.setReadersForTest({});
  assert.deepEqual(await geoIp.lookup('49.36.0.1'), { city: null, asn: null });
});

test('a reader that throws never breaks the lookup', async () => {
  geoIp.setReadersForTest({ city: { get: () => { throw new Error('corrupt'); } }, asn: null });
  assert.deepEqual(await geoIp.lookup('49.36.0.1'), { city: null, asn: null });
});

test('download URLs use the UTC month, with the previous month as fallback', () => {
  const now = new Date('2026-01-01T03:00:00Z');
  assert.equal(geoIp.monthStamp(now), '2026-01');
  assert.equal(geoIp.monthStamp(now, 1), '2025-12');
  assert.equal(
    geoIp.downloadUrl('city', '2026-01'),
    'https://download.db-ip.com/free/dbip-city-lite-2026-01.mmdb.gz',
  );
  assert.equal(
    geoIp.downloadUrl('asn', '2025-12'),
    'https://download.db-ip.com/free/dbip-asn-lite-2025-12.mmdb.gz',
  );
});
