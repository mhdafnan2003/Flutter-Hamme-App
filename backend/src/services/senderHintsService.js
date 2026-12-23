// "Sender hints": approximate, REAL facts about the device and area an
// anonymous web vote came from, shown to the poll owner as a Pro feature.
//
// Rules (see the FTC's 2024 action against NGL over invented hints):
// - Every value is derived from the voter's own request. Nothing is guessed or
//   filled in: a value we can't read stays null and the app hides its row.
// - The raw IP address is never stored or logged. It is only used, in memory,
//   for the IP database lookups (location when there are no trusted geo
//   headers, and ISP). IP geolocation by DB-IP (see geoIpService.js).
// - Location is city level, with coordinates rounded to about 0.05° (~5 km).

const UAParser = require('ua-parser-js');

const Interaction = require('../models/Interaction');
const User = require('../models/User');
const ApiError = require('../utils/ApiError');
const { hasProAccess } = require('../utils/proEntitlement');
const geoIp = require('./geoIpService');

const ANONYMOUS_MATCH_PREFIX = 'anonymous:';
const COORDINATE_STEP = 0.05;
const MAX_TEXT = 60;

const PRO_REQUIRED_CODE = 'PRO_REQUIRED';
const NO_HINTS_CODE = 'NO_SENDER_HINTS';

function cleanText(value, max = MAX_TEXT, { decode = true } = {}) {
  if (typeof value !== 'string') return null;
  // Header values arrive URL-encoded (Vercel geo headers); a bad escape means
  // we can't trust the value, so drop it rather than show garbage. Database
  // values are plain text and are not decoded.
  let text = value;
  if (decode) {
    try {
      text = decodeURIComponent(value.replace(/\+/g, ' '));
    } catch {
      return null;
    }
  }
  text = text.replace(/[\u0000-\u001f\u007f]/g, '').trim();
  if (!text) return null;
  return text.slice(0, max);
}

function roundCoordinate(value, limit) {
  const number = Number.parseFloat(value);
  if (!Number.isFinite(number) || Math.abs(number) > limit) return null;
  const rounded = Math.round(number / COORDINATE_STEP) * COORDINATE_STEP;
  return Number(rounded.toFixed(2));
}

function countryName(code) {
  if (!code || !/^[A-Z]{2}$/.test(code)) return null;
  try {
    const name = new Intl.DisplayNames(['en'], { type: 'region' }).of(code);
    return name && name !== code ? name : null;
  } catch {
    return null;
  }
}

// Vercel sets the x-vercel-ip-* headers at its edge and overwrites any copy a
// client sends, so they are only trusted when the API really runs on Vercel
// (or when explicitly enabled for local testing).
function geoHeadersTrusted() {
  return Boolean(process.env.VERCEL) || process.env.SENDER_HINTS_TRUST_GEO_HEADERS === 'true';
}

function finishLocation(location) {
  location.countryName = countryName(location.countryCode);
  if (location.latitude === null || location.longitude === null) {
    location.latitude = null;
    location.longitude = null;
  }
  return Object.values(location).some((value) => value !== null) ? location : null;
}

function cleanCountryCode(value) {
  const code = typeof value === 'string' ? value.toUpperCase() : null;
  return code && /^[A-Z]{2}$/.test(code) ? code : null;
}

function locationFromHeaders(headers) {
  if (!geoHeadersTrusted()) return null;
  return finishLocation({
    city: cleanText(headers['x-vercel-ip-city']),
    regionCode: cleanText(headers['x-vercel-ip-country-region'], 10),
    regionName: null,
    countryCode: cleanCountryCode(cleanText(headers['x-vercel-ip-country'], 2)),
    countryName: null,
    latitude: roundCoordinate(headers['x-vercel-ip-latitude'], 90),
    longitude: roundCoordinate(headers['x-vercel-ip-longitude'], 180),
  });
}

// Maps a DB-IP / MaxMind City record to the same shape as the headers. DB-IP
// Lite has no subdivision ISO code, so regionCode is usually null; the app
// shows the region's name.
function locationFromCityRecord(record) {
  if (!record || typeof record !== 'object') return null;
  const plain = (value, max) => cleanText(typeof value === 'string' ? value : '', max, { decode: false });
  const subdivision = Array.isArray(record.subdivisions) ? record.subdivisions[0] : null;
  return finishLocation({
    city: plain(record.city?.names?.en),
    regionCode: plain(subdivision?.iso_code, 10),
    regionName: plain(subdivision?.names?.en),
    countryCode: cleanCountryCode(record.country?.iso_code),
    countryName: null,
    latitude: roundCoordinate(record.location?.latitude, 90),
    longitude: roundCoordinate(record.location?.longitude, 180),
  });
}

const SAFE_MODEL = /^[\w .,()+\-/]{1,40}$/;
const SAFE_VERSION = /^\d{1,3}(\.\d{1,3}){0,2}$/;

// Chrome's reduced user agent on Android always says "Android 10; K": both
// values are frozen placeholders, not the real device. The web page may send
// the real ones from navigator.userAgentData (User-Agent Client Hints).
function isReducedAndroidUa(ua) {
  return /Android 10; K\)/.test(ua);
}

function shortVersion(version) {
  if (!version) return null;
  const parts = String(version).split('.').filter((part) => /^\d+$/.test(part));
  if (!parts.length) return null;
  // "17.4.1" → "17.4.1", "14.0.0" → "14": trailing zeros add nothing.
  while (parts.length > 1 && parts[parts.length - 1] === '0') parts.pop();
  return parts.slice(0, 3).join('.');
}

function deviceFromUserAgent(userAgent, clientHints = {}) {
  const ua = typeof userAgent === 'string' ? userAgent.slice(0, 512) : '';
  if (!ua) return null;
  const parsed = new UAParser(ua).getResult();
  const osName = parsed.os.name || null;
  let osVersion = parsed.os.version || null;
  let model = parsed.device.model || null;
  const vendor = parsed.device.vendor || null;
  const deviceType = parsed.device.type || null; // mobile | tablet | undefined (desktop)

  if (osName === 'Android' && isReducedAndroidUa(ua)) {
    osVersion = null;
    model = null;
    const hintedVersion = typeof clientHints.platformVersion === 'string'
      ? clientHints.platformVersion.trim() : '';
    const hintedModel = typeof clientHints.model === 'string' ? clientHints.model.trim() : '';
    if (SAFE_VERSION.test(hintedVersion)) osVersion = hintedVersion;
    if (SAFE_MODEL.test(hintedModel)) model = hintedModel;
  }

  // Safari 26 freezes the iOS version in its user agent at 18.6, but its own
  // "Version/" token still tracks the OS (Safari ships with iOS). Use it only
  // in that exact case; other iOS browsers keep what they report.
  if (osName === 'iOS' && /^18[._]6/.test(osVersion || '') && parsed.browser.name === 'Mobile Safari') {
    const safariMajor = Number.parseInt(parsed.browser.major, 10);
    if (safariMajor >= 26) osVersion = parsed.browser.version;
  }

  let phoneType = null;
  if (model && model !== 'K') {
    // iPhones report no model number on the web, only "iPhone" / "iPad".
    phoneType = vendor && vendor !== 'Apple' && !model.toLowerCase().startsWith(vendor.toLowerCase())
      ? `${vendor} ${model}`
      : model;
  } else if (vendor) {
    phoneType = vendor;
  }

  const device = {
    phoneType: cleanText(phoneType || '', 40),
    deviceType: deviceType === 'mobile' || deviceType === 'tablet' ? deviceType : 'desktop',
    osName: cleanText(osName || '', 30),
    osVersion: shortVersion(osVersion),
    browser: cleanText(parsed.browser.name || '', 30),
  };
  return device;
}

// Trusted Vercel geo headers win; otherwise the IP databases are used (see
// geoIpService.js: DB-IP Lite, or local files from GEOIP_CITY_DB_PATH /
// GEOIP_ASN_DB_PATH / MAXMIND_ASN_DB_PATH). Without a database the value stays
// empty and the app hides its row.
async function locationAndCarrier(req) {
  const fromHeaders = locationFromHeaders(req.headers || {});
  // `req.ip` honours app.set('trust proxy'); it is used only for this lookup
  // and dropped right after.
  const records = await geoIp.lookup(req.ip);
  return {
    location: fromHeaders || locationFromCityRecord(records.city),
    carrier: cleanText(records.asn?.autonomous_system_organization || '', 60, { decode: false }),
  };
}

/**
 * Derives the hints for one web vote. Never throws: hints are optional and a
 * vote must not fail because of them. The returned object holds no IP address.
 */
async function buildSenderHints(req, clientHints = {}) {
  try {
    const { location, carrier } = await locationAndCarrier(req);
    const hints = {
      version: 1,
      device: deviceFromUserAgent(req.get('user-agent'), clientHints || {}),
      location,
      carrier,
      sentFrom: 'web',
      capturedAt: new Date(),
    };
    if (!hints.device && !hints.location && !hints.carrier) return null;
    return hints;
  } catch (error) {
    console.error('[SenderHints] Could not derive hints:', error.message);
    return null;
  }
}

function serializeHints(interaction) {
  const hints = interaction.senderHints || {};
  const device = hints.device || {};
  const location = hints.location || {};
  return {
    available: true,
    phone: {
      phoneType: device.phoneType || null,
      osName: device.osName || null,
      osVersion: device.osVersion || null,
      carrier: hints.carrier || null,
      sentFrom: 'web',
      browser: device.browser || null,
      sentAt: interaction.createdAt,
    },
    location: location.city || location.countryName || location.latitude != null
      ? {
        city: location.city || null,
        regionCode: location.regionCode || null,
        regionName: location.regionName || null,
        countryCode: location.countryCode || null,
        countryName: location.countryName || null,
        latitude: location.latitude ?? null,
        longitude: location.longitude ?? null,
        // Draw a soft circle this wide; never an exact pin.
        radiusMeters: 4000,
      }
      : null,
  };
}

/**
 * The hints for one of the requester's matches. Only anonymous web-vote
 * matches (`anonymous:<interactionId>`) can have hints; the requester must own
 * the match (be the poll owner) and hold an active Pro entitlement.
 */
async function getSenderHintsForMatch({ userId, matchId }) {
  const id = String(matchId || '');
  const interactionId = id.startsWith(ANONYMOUS_MATCH_PREFIX)
    ? id.slice(ANONYMOUS_MATCH_PREFIX.length)
    : null;

  // Ownership first, so a non-owner learns nothing (not even "Pro needed").
  const interaction = interactionId && /^[a-f0-9]{24}$/i.test(interactionId)
    ? await Interaction.findOne({
      _id: interactionId,
      toUser: userId,
      fromUser: null,
      'metadata.anonymous': true,
      'metadata.anonymousMatched': true,
      hiddenByRecipientAt: null,
    }).select('+senderHints createdAt')
    : null;
  if (!interaction) {
    throw new ApiError(404, 'Match not found.');
  }

  const user = await User.findById(userId)
    .select('isPro adminPro storeProActive proPlatform proExpiryAt')
    .lean();
  if (!hasProAccess(user)) {
    throw new ApiError(403, 'Sender hints need an active Hamme Pro plan.', { code: PRO_REQUIRED_CODE });
  }

  if (!interaction.senderHints) {
    // Votes from before hints shipped, or ones where nothing could be read.
    return { available: false, code: NO_HINTS_CODE, phone: null, location: null };
  }
  return serializeHints(interaction);
}

module.exports = {
  buildSenderHints,
  getSenderHintsForMatch,
  deviceFromUserAgent,
  locationFromHeaders,
  locationFromCityRecord,
  roundCoordinate,
  PRO_REQUIRED_CODE,
  NO_HINTS_CODE,
};
