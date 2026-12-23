const appConfigService = require('../services/appConfigService');
const userService = require('../services/userService');
const interactionService = require('../services/interactionService');
const senderHintsService = require('../services/senderHintsService');
const { LINK_PAUSED_CODE } = require('../utils/safety');

function toPublicProfile(user) {
  return {
    id: user.id,
    name: user.name,
    username: user.username || null,
    instagramId: user.instagramId || '',
    profileImageUrl: user.profileImageUrl || null,
    shareCode: user.shareCode,
  };
}

async function getPublicProfile(req, res) {
  const { user, matchedBy } = await userService.getPublicProfile(req.params.identifier);
  // A paused link ("Pause my link") shows the web page's expired screen; the
  // profile itself is not sent.
  if (user.linkPaused === true) {
    return res.status(200).json({
      user: null,
      matchedBy,
      shareCode: user.shareCode,
      expiresAt: null,
      isExpired: true,
      linkPaused: true,
      code: LINK_PAUSED_CODE,
    });
  }
  const expiresAt = new Date(Date.now() + 60 * 1000);
  return res.status(200).json({
    user: toPublicProfile(user),
    matchedBy,
    shareCode: user.shareCode,
    expiresAt,
    isExpired: false,
    linkPaused: false,
  });
}

async function createAnonymousResponse(req, res) {
  // Anonymous voters only: a signed-in voter's vote is attributed to them.
  // Built lazily, so a vote on a paused link is refused before any hints work.
  const senderHints = req.auth?.userId
    ? null
    : () => senderHintsService.buildSenderHints(req, req.body.clientHints);
  const result = await interactionService.createAnonymousResponse({
    identifier: req.body.identifier,
    shareCode: req.body.shareCode,
    type: req.body.type,
    source: req.body.source || 'web',
    timestamp: req.body.timestamp,
    sessionId: req.body.sessionId,
    pendingToken: req.body.pendingToken,
    fromUserId: req.auth?.userId || null,
    senderHints,
  });
  return res.status(201).json(result);
}

async function getAppLinks(req, res) {
  const { instagramUrl } = await appConfigService.getConfig();
  res.set('Cache-Control', 'public, max-age=60');
  return res.status(200).json({ instagramUrl: instagramUrl || null });
}

module.exports = {
  getAppLinks,
  getPublicProfile,
  createAnonymousResponse,
};

