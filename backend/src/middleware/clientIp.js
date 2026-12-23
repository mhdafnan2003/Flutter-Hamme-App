const net = require('net');

// Railway's edge reaches the app through more than one proxy hop, so with
// `trust proxy` = 1 Express's `req.ip` is a Railway edge server (for example
// a Singapore datacenter), not the visitor. Railway documents `X-Real-IP` as
// the header carrying the client's remote IP, so on Railway that wins.
// REAL_IP_HEADER=<header name> forces a header elsewhere; REAL_IP_HEADER=off
// turns this off and leaves `req.ip` to `trust proxy`.
function realIpHeaderName(environment = process.env) {
  const configured = String(environment.REAL_IP_HEADER || '').trim().toLowerCase();
  if (configured === 'off' || configured === 'false') return null;
  if (configured) return configured;
  const onRailway = Boolean(
    environment.RAILWAY_ENVIRONMENT_NAME ||
      environment.RAILWAY_ENVIRONMENT ||
      environment.RAILWAY_PROJECT_ID
  );
  return onRailway ? 'x-real-ip' : null;
}

function headerIp(req, headerName) {
  if (!headerName) return null;
  const raw = req.headers?.[headerName];
  const value = String(Array.isArray(raw) ? raw[0] : raw || '')
    .split(',')[0]
    .trim();
  return net.isIP(value) ? value : null;
}

/**
 * Makes `req.ip` the visitor's IP everywhere (rate limits, sender hints).
 * Falls back to Express's own `req.ip` when the header is missing or invalid.
 */
function clientIp(environment = process.env) {
  const headerName = realIpHeaderName(environment);
  return (req, _res, next) => {
    const ip = headerIp(req, headerName);
    if (ip) Object.defineProperty(req, 'ip', { value: ip, configurable: true, enumerable: true });
    next();
  };
}

module.exports = { clientIp, realIpHeaderName, headerIp };
