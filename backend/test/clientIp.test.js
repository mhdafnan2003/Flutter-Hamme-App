const test = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');
const http = require('http');

const { clientIp, realIpHeaderName, headerIp } = require('../src/middleware/clientIp');

test('uses X-Real-IP on Railway', () => {
  assert.equal(realIpHeaderName({ RAILWAY_ENVIRONMENT_NAME: 'production' }), 'x-real-ip');
  assert.equal(realIpHeaderName({ RAILWAY_PROJECT_ID: 'p' }), 'x-real-ip');
  assert.equal(realIpHeaderName({}), null);
  assert.equal(realIpHeaderName({ RAILWAY_PROJECT_ID: 'p', REAL_IP_HEADER: 'off' }), null);
  assert.equal(realIpHeaderName({ REAL_IP_HEADER: 'CF-Connecting-IP' }), 'cf-connecting-ip');
});

test('headerIp accepts only valid IPs', () => {
  assert.equal(headerIp({ headers: { 'x-real-ip': '49.36.0.1' } }, 'x-real-ip'), '49.36.0.1');
  assert.equal(headerIp({ headers: { 'x-real-ip': '2401:4900::1' } }, 'x-real-ip'), '2401:4900::1');
  assert.equal(headerIp({ headers: { 'x-real-ip': '49.36.0.1, 10.0.0.1' } }, 'x-real-ip'), '49.36.0.1');
  assert.equal(headerIp({ headers: { 'x-real-ip': 'nonsense' } }, 'x-real-ip'), null);
  assert.equal(headerIp({ headers: {} }, 'x-real-ip'), null);
});

function ipSeenBy(environment, headers) {
  const app = express();
  app.set('trust proxy', 1);
  app.use(clientIp(environment));
  app.get('/', (req, res) => res.send(req.ip));
  return new Promise((resolve, reject) => {
    const server = app.listen(0, () => {
      http
        .get({ port: server.address().port, path: '/', headers }, (res) => {
          let body = '';
          res.on('data', (c) => (body += c));
          res.on('end', () => server.close(() => resolve(body)));
        })
        .on('error', reject);
    });
  });
}

test('req.ip becomes the visitor behind Railway edge hops', async () => {
  const ip = await ipSeenBy(
    { RAILWAY_ENVIRONMENT_NAME: 'production' },
    { 'x-real-ip': '49.36.0.1', 'x-forwarded-for': '49.36.0.1, 103.1.2.3' }
  );
  assert.equal(ip, '49.36.0.1');
});

test('req.ip keeps trust-proxy behaviour off Railway', async () => {
  const ip = await ipSeenBy({}, { 'x-real-ip': '49.36.0.1', 'x-forwarded-for': '49.36.0.1, 103.1.2.3' });
  assert.equal(ip, '103.1.2.3');
});
