const HANDLE = /^[a-z0-9._]{1,30}$/i;
// Instagram pages that are not a profile, e.g. a pasted link to one post.
const NOT_A_PROFILE = new Set(['p', 'reel', 'reels', 'stories', 'explore', 'accounts', 'direct', 'tv']);

/**
 * Turns "hamme.app", "@hamme.app" or any instagram.com profile link into
 * "https://www.instagram.com/hamme.app/". Returns '' for an empty value and
 * null for anything that is not an Instagram profile.
 */
function normalizeInstagramLink(input) {
  const text = String(input ?? '').trim();
  if (!text) return '';
  let handle = text.replace(/^@/, '');
  if (handle.includes('/')) {
    let url;
    try {
      url = new URL(/^https?:\/\//i.test(handle) ? handle : `https://${handle}`);
    } catch {
      return null;
    }
    if (!/^(www\.|m\.)?instagram\.com$/i.test(url.hostname)) return null;
    handle = url.pathname.split('/').filter(Boolean)[0] || '';
  }
  if (!HANDLE.test(handle) || NOT_A_PROFILE.has(handle.toLowerCase())) return null;
  if (/^(www\.|m\.)?instagram\.com$/i.test(handle)) return null;
  return `https://www.instagram.com/${handle}/`;
}

module.exports = { normalizeInstagramLink };
