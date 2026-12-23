const test = require('node:test');
const assert = require('node:assert/strict');
const generateShareCode = require('../src/utils/generateShareCode');
const User = require('../src/models/User');
const authService = require('../src/services/authService');

test('a new link name is the name plus three characters, without a dash', () => {
  for (let i = 0; i < 500; i += 1) {
    assert.match(generateShareCode('Govind'), /^govind[2-9b-df-hjkmnp-tv-xz]{3}$/);
  }
});

test('long, spaced and non-Latin names still give a valid link name', () => {
  assert.match(generateShareCode('Maria Fernanda Lopez'), /^mariaferna[a-z0-9]{3}$/);
  assert.match(generateShareCode('ഗോവിന്ദ്'), /^user[a-z0-9]{3}$/);
});

test('sign-up tries a longer ending each time a link name is taken', async (t) => {
  const tried = [];
  t.mock.method(User, 'findOne', async () => null);
  t.mock.method(User, 'exists', async ({ $or }) => {
    tried.push($or[0].shareCode);
    return tried.length < 3 ? { _id: 'taken' } : null;
  });
  let created;
  t.mock.method(User, 'create', async (doc) => {
    created = doc;
    throw new Error('stop after create');
  });
  await assert.rejects(
    authService.signup({ name: 'Govind', email: 'a@example.test', password: 'password-1' }),
    /stop after create/
  );
  assert.deepEqual(tried.map((code) => code.length), [9, 10, 11]);
  assert.equal(created.shareCode, tried[2]);
});
