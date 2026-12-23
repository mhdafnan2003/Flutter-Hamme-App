// The Instagram link an owner sets in the admin panel and the app opens.
const test = require('node:test');
const assert = require('node:assert/strict');
const { normalizeInstagramLink } = require('../src/utils/instagramLink');

test('names and profile links become one clean address', () => {
  for (const value of ['hamme.app', '@hamme.app', 'instagram.com/hamme.app', ' https://www.instagram.com/hamme.app/?hl=en ']) {
    assert.equal(normalizeInstagramLink(value), 'https://www.instagram.com/hamme.app/', value);
  }
  assert.equal(normalizeInstagramLink('  '), '');
});

test('anything that is not an Instagram profile is refused', () => {
  for (const value of ['https://evil.example/hamme.app', 'https://instagram.com.evil.example/a', 'javascript:alert(1)',
    'https://www.instagram.com/', 'instagram.com', 'https://www.instagram.com/p/abc/', 'two words', '@@hamme']) {
    assert.equal(normalizeInstagramLink(value), null, value);
  }
});
