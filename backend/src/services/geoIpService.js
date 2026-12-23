// IP database lookups for sender hints (city-level location and network
// operator) when the API does not run behind Vercel's geo headers, e.g. on
// Railway.
//
// IP geolocation by DB-IP (https://db-ip.com), licensed under CC BY 4.0. The
// free "Lite" databases are MaxMind-compatible .mmdb files, so the `maxmind`
// reader opens them directly. The attribution must also appear in the
// Privacy Policy.
//
// - GEOIP_CITY_DB_PATH / GEOIP_ASN_DB_PATH (or MAXMIND_ASN_DB_PATH): use a
//   local .mmdb file instead of downloading.
// - MAXMIND_ACCOUNT_ID + MAXMIND_LICENSE_KEY (free MaxMind account): the city
//   database is MaxMind's GeoLite2 City instead, which places Indian mobile
//   networks in the right state far more often. DB-IP is used if it fails.
// - Otherwise the current month's DB-IP Lite file is downloaded once, gunzipped
//   into GEOIP_DATA_DIR (default: the OS temp dir) and refreshed at most every
//   30 days. Downloads never happen on Vercel (it has geo headers and a
//   read-only, short-lived file system) or under tests.
// - SENDER_HINTS_GEOIP=off turns every lookup off.
//
// A lookup never waits for a download and never throws: until a database is
// ready the hints just lack location / carrier. The IP is only used in memory
// and is never logged.

const fs = require('fs');
const https = require('https');
const net = require('net');
const os = require('os');
const path = require('path');
const { Transform } = require('stream');
const zlib = require('zlib');

const logger = require('../utils/logger');

const DOWNLOAD_BASE = 'https://download.db-ip.com/free';
const MAXMIND_CITY_URL =
  'https://download.maxmind.com/geoip/databases/GeoLite2-City/download?suffix=tar.gz';
const REFRESH_MS = 30 * 24 * 60 * 60 * 1000;
const RETRY_AFTER_FAILURE_MS = 6 * 60 * 60 * 1000;
const DOWNLOAD_TIMEOUT_MS = 2 * 60 * 1000;
const MAX_REDIRECTS = 3;

const KINDS = {
  city: { file: 'city', envPaths: ['GEOIP_CITY_DB_PATH'] },
  asn: { file: 'asn', envPaths: ['GEOIP_ASN_DB_PATH', 'MAXMIND_ASN_DB_PATH'] },
};

function freshState() {
  return { reader: null, loading: null, loadedAt: 0, retryAt: 0 };
}

const state = { city: freshState(), asn: freshState() };

function geoIpDisabled() {
  return String(process.env.SENDER_HINTS_GEOIP || '').toLowerCase() === 'off';
}

function underTest() {
  return process.env.NODE_ENV === 'test' || Boolean(process.env.NODE_TEST_CONTEXT);
}

function localPath(kind) {
  for (const name of KINDS[kind].envPaths) {
    if (process.env[name]) return process.env[name];
  }
  return null;
}

function downloadsAllowed() {
  return !process.env.VERCEL && !underTest();
}

/** "2026-12" for the given date's UTC month, `monthsBack` months earlier. */
function monthStamp(date, monthsBack = 0) {
  const d = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth() - monthsBack, 1));
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`;
}

function downloadUrl(kind, stamp) {
  return `${DOWNLOAD_BASE}/dbip-${KINDS[kind].file}-lite-${stamp}.mmdb.gz`;
}

/** Strips the IPv4-mapped prefix; returns null for anything that is not an IP. */
function normalizeIp(ip) {
  if (typeof ip !== 'string') return null;
  const value = ip.trim().replace(/^::ffff:/i, '');
  return net.isIP(value) ? value : null;
}

/** Private, loopback, link-local and other non-routable addresses. */
function isPrivateIp(ip) {
  const version = net.isIP(ip);
  if (version === 4) {
    const [a, b] = ip.split('.').map(Number);
    return a === 0 || a === 10 || a === 127 || a >= 224
      || (a === 100 && b >= 64 && b <= 127)
      || (a === 169 && b === 254)
      || (a === 172 && b >= 16 && b <= 31)
      || (a === 192 && b === 168);
  }
  if (version === 6) {
    const lower = ip.toLowerCase();
    return lower === '::' || lower === '::1'
      || /^f[cd]/.test(lower) // fc00::/7 unique local
      || /^fe[89ab]/.test(lower) // fe80::/10 link local
      || /^ff/.test(lower); // multicast
  }
  return true;
}

const TAR_BLOCK = 512;

/** Passes on only the .mmdb file inside a tar archive. */
function mmdbFromTar() {
  let pending = Buffer.alloc(0);
  let remaining = 0; // bytes left of the current entry, padding included
  let wanted = 0; // bytes left of the current entry to pass on
  let found = false;
  return new Transform({
    transform(chunk, _encoding, callback) {
      pending = pending.length ? Buffer.concat([pending, chunk]) : chunk;
      while (pending.length) {
        if (remaining > 0) {
          const part = pending.subarray(0, remaining);
          if (wanted > 0) this.push(part.subarray(0, wanted));
          wanted = Math.max(0, wanted - part.length);
          remaining -= part.length;
          pending = pending.subarray(part.length);
          continue;
        }
        if (pending.length < TAR_BLOCK) break;
        const header = pending.subarray(0, TAR_BLOCK);
        pending = pending.subarray(TAR_BLOCK);
        const name = header.toString('utf8', 0, 100).replace(/\0.*$/s, '');
        const size = Number.parseInt(header.toString('ascii', 124, 136), 8) || 0;
        remaining = Math.ceil(size / TAR_BLOCK) * TAR_BLOCK;
        wanted = 0;
        if (!found && name.endsWith('.mmdb')) {
          found = true;
          wanted = size;
        }
      }
      callback();
    },
    flush(callback) {
      callback(found && wanted === 0 ? null : new Error('No complete .mmdb file in the archive'));
    },
  });
}

function maxmindAuth() {
  const { MAXMIND_ACCOUNT_ID: id, MAXMIND_LICENSE_KEY: key } = process.env;
  return id && key ? `${id.trim()}:${key.trim()}` : null;
}

// Resolves to 'missing' on 404 so the caller can try the previous month.
// `auth` goes to the first address only, never to where it redirects.
function downloadGz(url, destination, { redirects = 0, auth, extract } = {}) {
  return new Promise((resolve, reject) => {
    const request = https.get(url, { timeout: DOWNLOAD_TIMEOUT_MS, ...(auth && { auth }) }, (response) => {
      const { statusCode, headers } = response;
      if (statusCode >= 300 && statusCode < 400 && headers.location && redirects < MAX_REDIRECTS) {
        response.resume();
        resolve(downloadGz(new URL(headers.location, url).toString(), destination, {
          redirects: redirects + 1,
          extract,
        }));
        return;
      }
      if (statusCode === 404) {
        response.resume();
        resolve('missing');
        return;
      }
      if (statusCode !== 200) {
        response.resume();
        reject(new Error(`HTTP ${statusCode}`));
        return;
      }
      const temp = `${destination}.${process.pid}.tmp`;
      const output = fs.createWriteStream(temp);
      const fail = (error) => {
        output.destroy();
        fs.promises.rm(temp, { force: true }).finally(() => reject(error));
      };
      response.on('error', fail);
      const unzipped = response.pipe(zlib.createGunzip()).on('error', fail);
      (extract ? unzipped.pipe(extract()).on('error', fail) : unzipped)
        .pipe(output)
        .on('error', fail)
        .on('finish', () => {
          fs.promises.rename(temp, destination).then(() => resolve('ok'), fail);
        });
    });
    request.on('timeout', () => request.destroy(new Error('Download timed out')));
    request.on('error', reject);
  });
}

async function downloadLatest(kind) {
  const dir = process.env.GEOIP_DATA_DIR || os.tmpdir();
  await fs.promises.mkdir(dir, { recursive: true });
  const now = new Date();
  const auth = kind === 'city' ? maxmindAuth() : null;
  if (auth) {
    const destination = path.join(dir, `geolite2-city-${monthStamp(now)}.mmdb`);
    const existing = await fs.promises.stat(destination).catch(() => null);
    if (existing && existing.size > 0) return destination;
    try {
      const result = await downloadGz(MAXMIND_CITY_URL, destination, { auth, extract: mmdbFromTar });
      if (result === 'ok') return destination;
      throw new Error('HTTP 404');
    } catch (error) {
      logger.error(`[GeoIP] MaxMind download failed, using DB-IP: ${error.message}`);
    }
  }
  // A month's file is published early in that month; until then use the last.
  for (const monthsBack of [0, 1]) {
    const stamp = monthStamp(now, monthsBack);
    const destination = path.join(dir, `dbip-${KINDS[kind].file}-lite-${stamp}.mmdb`);
    const existing = await fs.promises.stat(destination).catch(() => null);
    if (existing && existing.size > 0) return destination;
    const result = await downloadGz(downloadUrl(kind, stamp), destination);
    if (result === 'ok') return destination;
  }
  throw new Error('No DB-IP database published for this or last month');
}

async function openReader(kind) {
  const file = localPath(kind) || await downloadLatest(kind);
  return require('maxmind').open(file);
}

function canLoad(kind) {
  if (geoIpDisabled()) return false;
  return Boolean(localPath(kind)) || downloadsAllowed();
}

/**
 * Starts (or refreshes) loading a database in the background; concurrent
 * callers share one load. Returns the load promise, or null when nothing runs.
 */
function ensureLoaded(kind) {
  const s = state[kind];
  if (!canLoad(kind)) return null;
  if (s.loading) return s.loading;
  const now = Date.now();
  if (now < s.retryAt) return null;
  // A local file is opened once; a downloaded one is refreshed monthly.
  if (s.reader && (localPath(kind) || now - s.loadedAt < REFRESH_MS)) return null;

  s.loading = openReader(kind)
    .then((reader) => {
      s.reader = reader;
      s.loadedAt = Date.now();
      return reader;
    })
    .catch((error) => {
      // Keep any older reader; try again later rather than on every vote.
      s.retryAt = Date.now() + (localPath(kind) ? REFRESH_MS : RETRY_AFTER_FAILURE_MS);
      logger.error(`[GeoIP] Could not load the ${kind} database: ${error.message}`);
      return s.reader;
    })
    .finally(() => {
      s.loading = null;
    });
  return s.loading;
}

/** Kicks off both loads at server start without waiting for them. */
function warmUp() {
  ensureLoaded('city');
  ensureLoaded('asn');
}

async function readerFor(kind) {
  const loading = ensureLoaded(kind);
  // Opening a local file is quick, so the first vote may wait for it; a
  // download is never waited for.
  if (loading && !state[kind].reader && localPath(kind)) {
    return loading;
  }
  return state[kind].reader;
}

/**
 * Looks up one IP in both databases. Resolves to `{ city, asn }` raw records
 * (either may be null); never throws.
 */
async function lookup(rawIp) {
  const empty = { city: null, asn: null };
  if (geoIpDisabled()) return empty;
  const ip = normalizeIp(rawIp);
  if (!ip || isPrivateIp(ip)) return empty;
  try {
    const [cityReader, asnReader] = await Promise.all([readerFor('city'), readerFor('asn')]);
    return {
      city: cityReader?.get(ip) || null,
      asn: asnReader?.get(ip) || null,
    };
  } catch {
    return empty;
  }
}

// Tests swap in fake readers; never used by the app.
function setReadersForTest({ city = null, asn = null } = {}) {
  state.city = { ...freshState(), reader: city, loadedAt: city ? Date.now() : 0 };
  state.asn = { ...freshState(), reader: asn, loadedAt: asn ? Date.now() : 0 };
}

module.exports = {
  lookup,
  warmUp,
  normalizeIp,
  isPrivateIp,
  monthStamp,
  downloadUrl,
  mmdbFromTar,
  setReadersForTest,
};
