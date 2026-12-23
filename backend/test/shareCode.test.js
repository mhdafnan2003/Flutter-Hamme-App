const test = require('node:test');
const assert = require('node:assert/strict');
const generateShareCode = require('../src/utils/generateShareCode');
const User = require('../src/models/User');
const authService = require('../src/services/authService');
const shareCodeService = require('../src/services/shareCodeService');
const userService = require('../src/services/userService');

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

test('long link names are shortened once and the old name is kept', async (t) => {
  const updates = [];
  t.mock.method(User, 'find', (filter) => {
    assert.match('govind-39df6e', filter.shareCode);
    assert.doesNotMatch('govind4k7', filter.shareCode);
    return {
      select: () => ({
        lean: async () => [
          { _id: '1', name: 'Govind', shareCode: 'govind-39df6e' },
          { _id: '2', name: 'Asha', shareCode: 'asha-a1b2c3' },
          { _id: '3', name: 'Neha', shareCode: 'neha-ffffff' },
        ],
      }),
    };
  });
  t.mock.method(User, 'exists', async () => null);
  t.mock.method(User, 'updateOne', async (filter, update) => {
    if (filter._id === '2') throw new Error('E11000 duplicate key');
    updates.push([filter, update]);
    return { modifiedCount: 1 };
  });

  // One failure leaves that user alone and the rest go on.
  assert.equal(await shareCodeService.shortenLongShareCodes(), 2);
  assert.deepEqual(updates[0][0], { _id: '1', shareCode: 'govind-39df6e' });
  assert.match(updates[0][1].$set.shareCode, /^govind[a-z0-9]{3}$/);
  assert.deepEqual(updates[0][1].$addToSet, { oldShareCodes: 'govind-39df6e' });
  assert.equal(updates[1][0]._id, '3');
});

test('a link opens by its current or a former name, and former names stay private', async (t) => {
  let filter;
  t.mock.method(User, 'findOne', (value) => {
    filter = value;
    return { select: async () => null };
  });
  await assert.rejects(userService.getPublicProfile('Govind-39df6e'), /not found/i);
  const codes = { $in: ['Govind-39df6e', 'govind-39df6e'] };
  assert.deepEqual(filter.$or, [{ shareCode: codes }, { oldShareCodes: codes }]);
  assert.deepEqual(filter.isBanned, { $ne: true });

  const user = new User({ name: 'Govind', shareCode: 'govind4k7', oldShareCodes: ['govind-39df6e'] });
  assert.equal('oldShareCodes' in user.toJSON(), false);
});
