const test = require('node:test');
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const path = require('node:path');

// Loads every route and controller for real, as the server does on start, so a
// file that cannot be parsed or required fails here and not in production.
test('the server application loads', () => {
  const run = spawnSync(process.execPath, ['-e', "require('./src/app'); process.exit(0)"], {
    cwd: path.join(__dirname, '..'),
    env: {
      ...process.env,
      MONGODB_URI: 'mongodb://127.0.0.1:1/test',
      JWT_SECRET: 'x'.repeat(40),
      JWT_REFRESH_SECRET: 'y'.repeat(40),
    },
    encoding: 'utf8',
    timeout: 60000,
  });
  assert.equal(run.status, 0, run.stderr);
});
