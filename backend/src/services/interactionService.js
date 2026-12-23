const Interaction = require('../models/Interaction');
const Match = require('../models/Match');
const User = require('../models/User');
const PendingInteraction = require('../models/PendingInteraction');
const ApiError = require('../utils/ApiError');
const { voteBlockedError, linkPausedError } = require('../utils/safety');
const crypto = require('crypto');
const appConfigService = require('./appConfigService');
const blockService = require('./blockService');
const pushService = require('./pushService');
const env = require('../config/env');
const { hasProAccess, comparePriorityVotes } = require('../utils/proEntitlement');

const allowedTypes = new Set(['friend', 'crush', 'frenemy']);
const pendingTtlSecondsRaw = Number(process.env.PENDING_TTL_SECONDS || 180);
const pendingTtlSeconds = Number.isFinite(pendingTtlSecondsRaw)
  ? Math.max(30, pendingTtlSecondsRaw)
  : 60;
const PENDING_TTL_MS = pendingTtlSeconds * 1000;
// After the voter taps Reveal: time to install the app and create an account.
const REVEAL_EXTEND_MS = 24 * 60 * 60 * 1000;
// A web vote shows up at once. Only its push waits a moment, so that a voter who
// already has the app (which opens by itself) is announced by name, once.
const ANONYMOUS_PUSH_DELAY_MS = 8 * 1000;
const VISIBLE_MATCH_WINDOW_MS = 24 * 60 * 60 * 1000;
const INTERACTION_COOLDOWN_MS = 24 * 60 * 60 * 1000;
const MAX_CLIENT_CLOCK_SKEW_MS = 24 * 60 * 60 * 1000;
const PENDING_TOKEN_PATTERN = /^[a-f0-9]{32}$/;
// The web client hands the voter a reveal token before its create request
// finishes, so the app can ask about a token that is still being written.
const PENDING_LOOKUP_WAIT_MS = 6000;
const PENDING_LOOKUP_POLL_MS = 300;

async function assertInteractionCooldownElapsed(fromUserId, targetUserId) {
  const cutoff = new Date(Date.now() - INTERACTION_COOLDOWN_MS);
  const recentInteraction = await Interaction.findOne({
    fromUser: fromUserId,
    toUser: targetUserId,
    createdAt: { $gte: cutoff },
  })
    .sort({ createdAt: -1 })
    .select('createdAt');

  if (!recentInteraction) return;

  const retryAt = new Date(
    recentInteraction.createdAt.getTime() + INTERACTION_COOLDOWN_MS
  );
  throw new ApiError(
    409,
    'You can interact with this user again after 24 hours.',
    { retryAt }
  );
}

// A block works both ways for voting: neither user can vote for, respond to or
// match with the other. `targetUser` must include blockedUsers.
async function assertUsersCanInteract(fromUserId, targetUser) {
  const targetBlockedSender = (targetUser.blockedUsers || []).some(
    (blockedId) => blockedId.toString() === fromUserId.toString()
  );
  const senderBlockedTarget =
    targetBlockedSender ||
    (await User.exists({
      _id: fromUserId,
      blockedUsers: targetUser._id,
    }));
  if (targetBlockedSender || senderBlockedTarget) {
    throw voteBlockedError();
  }
}

function buildCanonicalPair(firstUserId, secondUserId) {
  const [userA, userB] = [firstUserId.toString(), secondUserId.toString()].sort();
  return { userA, userB };
}

// Query conditions for votes their recipient may see: not hidden (or reported)
// by them and not from a web session they blocked. `$nin` keeps votes that
// have no sessionId at all.
function visibleToRecipientFilter(blockedVoterSessions = []) {
  return {
    hiddenByRecipientAt: null,
    ...(blockedVoterSessions.length
      ? { 'metadata.sessionId': { $nin: blockedVoterSessions } }
      : {}),
  };
}

function normalizeType(type) {
  const normalized = (type || '').toString().trim().toLowerCase();
  // Legacy clients may still send 'ameny'; treat it as 'frenemy'.
  const canonical = normalized === 'ameny' ? 'frenemy' : normalized;
  if (!allowedTypes.has(canonical)) {
    throw new ApiError(400, 'Invalid interaction type.');
  }
  return canonical;
}

// Fields of the other person that a match needs (the app card and the push).
const MATCHED_USER_FIELDS = 'name username instagramId snapchatId profileImageUrl shareCode isPro';

// Only what the app renders. Never expose another user's email, device or
// billing fields (the full toJSON() used to be sent).
function serializeMatchedUser(user) {
  return {
    id: user._id.toString(),
    name: user.name,
    username: user.username || null,
    email: '',
    instagramId: user.instagramId || '',
    snapchatId: user.snapchatId || '',
    avatarUrl: user.profileImageUrl || null,
    shareCode: user.shareCode,
    isPro: Boolean(user.isPro),
  };
}

function serializeMatch(match, currentUserId) {
  const isUserA = match.userA._id.toString() === currentUserId.toString();
  const matchedUser = isUserA ? match.userB : match.userA;

  return {
    id: match._id.toString(),
    type: match.type,
    createdAt: match.lastMatchedAt || match.createdAt,
    matchedUser: serializeMatchedUser(matchedUser),
  };
}

// A web voter's reveal token and browser session id are theirs alone, even
// once the vote is attributed to their account. The session id is also what
// anonymous blocks and bans key on, so leaking it would let someone vote
// abusively "as" another person's browser.
function withoutVoterSecrets(metadata) {
  if (!metadata) return null;
  const { pendingToken, sessionId, ...rest } = metadata;
  return rest;
}

function serializeAnonymousInteraction(interaction) {
  const metadata = { ...(interaction.metadata || {}) };
  // Reveal tokens and browser session identifiers belong only to the voter.
  // They must never be exposed to the poll creator through the received feed.
  delete metadata.pendingToken;
  delete metadata.sessionId;

  return {
    id: interaction._id.toString(),
    fromUser: '',
    fromUserName: null,
    fromUserUsername: null,
    fromUserProfileImageUrl: null,
    fromUserShareCode: null,
    fromUserInstagramId: null,
    fromUserSnapchatId: null,
    toUser: interaction.toUser.toString(),
    type: interaction.type,
    metadata: {
      ...metadata,
      anonymous: true,
      anonymousVoteBackEnabled: env.anonymousVoteBackEnabled,
    },
    respondedByCurrentUser: Boolean(interaction.metadata?.creatorResponseType),
    matched: Boolean(interaction.metadata?.anonymousMatched),
    createdAt: interaction.createdAt,
  };
}

function serializeAnonymousMatch(interaction) {
  const respondedAt = interaction.metadata?.creatorRespondedAt;
  return {
    id: `anonymous:${interaction.id}`,
    type: interaction.type,
    anonymous: true,
    createdAt: respondedAt || interaction.createdAt,
    matchedUser: {
      id: `anonymous:${interaction.id}`,
      name: 'Anonymous',
      email: '',
      instagramId: '',
      avatarUrl: null,
      shareCode: '',
      isPro: false,
    },
  };
}

const pendingAnonymousPushTimers = new Map();

/** Pushes to the poll creator (`toUser`) whenever anyone votes. `fromUser` is null for anonymous votes. */
async function notifyVote({ toUserId, fromUser }) {
  try {
    const voterName = fromUser?.username || fromUser?.name || null;
    await pushService.sendToUser(toUserId, {
      title: 'New vote!',
      body: voterName ? `${voterName} voted on your poll` : 'Someone voted on your poll',
      imageUrl: fromUser?.profileImageUrl || null,
      data: { type: 'vote' },
    });
  } catch (error) {
    console.error('[Push] notifyVote failed', error);
  }
}

/**
 * Schedules the "someone voted" push for an anonymous web vote, a few seconds
 * after the vote (ANONYMOUS_PUSH_DELAY_MS). By then the vote may already carry
 * the name of a voter whose installed app opened; the push then says so.
 */
function scheduleAnonymousVoteNotification({ toUserId, pendingToken, delayMs = ANONYMOUS_PUSH_DELAY_MS }) {
  if (!pendingToken) return;

  cancelAnonymousVoteNotification(pendingToken);

  const timer = setTimeout(async () => {
    pendingAnonymousPushTimers.delete(pendingToken);
    try {
      const interaction = await Interaction.findOne({
        toUser: toUserId,
        'metadata.pendingToken': pendingToken,
      });
      if (!interaction) return;
      // No push for a vote the recipient hid or whose voter they blocked
      // in the meantime.
      if (!(await blockService.recipientStillWantsVote(interaction))) return;
      if (interaction.fromUser) {
        const fromUser = await User.findById(interaction.fromUser).select(
          'username name profileImageUrl'
        );
        await notifyVote({ toUserId, fromUser });
      } else {
        await notifyVote({ toUserId, fromUser: null });
      }
    } catch (err) {
      console.error('[Push] Delayed anonymous vote notification failed:', err);
    }
  }, delayMs);

  pendingAnonymousPushTimers.set(pendingToken, timer);
}

function cancelAnonymousVoteNotification(pendingToken) {
  if (pendingToken && pendingAnonymousPushTimers.has(pendingToken)) {
    clearTimeout(pendingAnonymousPushTimers.get(pendingToken));
    pendingAnonymousPushTimers.delete(pendingToken);
  }
}

/**
 * Pushes "it's a match" to both sides of a newly created/updated Match doc
 * (userA/userB populated), except `skipUserId` — the user whose vote created
 * the match already sees the celebration in the app.
 */
async function notifyMatch(match, { skipUserId = null } = {}) {
  if (!match) return;
  try {
    const pairs = [
      [match.userA, match.userB],
      [match.userB, match.userA],
    ].filter(
      ([recipient]) =>
        !skipUserId || recipient.id.toString() !== skipUserId.toString()
    );
    await Promise.all(
      pairs.map(([recipient, other]) =>
        pushService.sendToUser(recipient.id, {
          title: "It's a match! 🎉",
          body: `You and ${other.username || other.name} matched!`,
          imageUrl: other.profileImageUrl || null,
          data: { type: 'match', matchId: match.id },
        })
      )
    );
  } catch (error) {
    console.error('[Push] notifyMatch failed', error);
  }
}

async function createInteraction({ fromUserId, shareCode, type }) {
  const normalizedType = normalizeType(type);
  const targetUser = await User.findOne({
    $or: [{ shareCode }, { oldShareCodes: shareCode }],
  }).select('+blockedUsers');
  if (!targetUser || targetUser.isBanned) {
    throw new ApiError(404, 'Target profile not found.');
  }
  // A vote by share code comes through the poll link, so a paused link
  // refuses it. Play votes (createInteractionByTargetId) are not affected.
  if (targetUser.linkPaused === true) {
    throw linkPausedError();
  }

  if (targetUser.id.toString() === fromUserId.toString()) {
    throw new ApiError(400, 'You cannot interact with your own profile.');
  }
  await assertUsersCanInteract(fromUserId, targetUser);
  await assertInteractionCooldownElapsed(fromUserId, targetUser.id);

  const interaction = await Interaction.create({
    fromUser: fromUserId,
    toUser: targetUser.id,
    type: normalizedType,
  });

  const fromUser = await User.findById(fromUserId).select('username name profileImageUrl');
  await notifyVote({ toUserId: targetUser.id, fromUser });

  const reciprocal = await Interaction.findOne({
    fromUser: targetUser.id,
    toUser: fromUserId,
    type: normalizedType,
    createdAt: {
      $gte: new Date(interaction.createdAt.getTime() - INTERACTION_COOLDOWN_MS),
    },
  });

  let match = null;

  if (reciprocal) {
    const pair = buildCanonicalPair(fromUserId, targetUser.id);
    match = await Match.findOneAndUpdate(
      { userA: pair.userA, userB: pair.userB, type: normalizedType },
      {
        userA: pair.userA,
        userB: pair.userB,
        type: normalizedType,
        triggeredBy: fromUserId,
        lastMatchedAt: new Date(),
        $unset: { hiddenBy: 1 },
      },
      {
        upsert: true,
        new: true,
        setDefaultsOnInsert: true,
      }
    ).populate('userA userB', MATCHED_USER_FIELDS);

    await notifyMatch(match);
  }

  return {
    interaction: interaction.toJSON(),
    matched: Boolean(match),
    match: match ? serializeMatch(match, fromUserId) : null,
    notification: match ? { type: 'match', matchId: match.id } : null,
  };
}

async function getMatchesForUser(userId) {
  const visibleSince = new Date(Date.now() - VISIBLE_MATCH_WINDOW_MS);
  const currentUser = await User.findById(userId)
    .select('blockedUsers blockedVoterSessions')
    .lean();
  const blockedUserIds = currentUser?.blockedUsers || [];
  const blockedVoterSessions = currentUser?.blockedVoterSessions || [];
  // Matches with someone who blocked this user are deleted when the block is
  // made (blockService), so only this user's own block list is needed here.
  const matches = await Match.find({
    $and: [
      {
        $or: [
          { lastMatchedAt: { $gte: visibleSince } },
          { lastMatchedAt: { $exists: false }, createdAt: { $gte: visibleSince } },
        ],
      },
    ],
    $or: [{ userA: userId }, { userB: userId }],
    hiddenBy: { $ne: userId },
    $nor: [
      { userA: { $in: blockedUserIds } },
      { userB: { $in: blockedUserIds } },
    ],
  })
    .sort({ createdAt: -1 })
    .populate('userA userB', MATCHED_USER_FIELDS)
    .lean();

  const serializedMatches = matches
    // A match whose other user no longer exists would crash serialization and
    // fail every request for this user.
    .filter((match) => match.userA && match.userB)
    .map((match) => serializeMatch(match, userId))
    .sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));

  if (!env.anonymousVoteBackEnabled) {
    return serializedMatches;
  }

  const anonymousMatches = await Interaction.find({
    toUser: userId,
    fromUser: null,
    'metadata.anonymous': true,
    'metadata.anonymousMatched': true,
    'metadata.creatorRespondedAt': { $gte: visibleSince },
    matchHiddenAt: null,
    ...visibleToRecipientFilter(blockedVoterSessions),
  }).sort({ 'metadata.creatorRespondedAt': -1 });

  return [...serializedMatches, ...anonymousMatches.map(serializeAnonymousMatch)]
    .sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
}

async function createAnonymousResponse({
  identifier,
  shareCode,
  type,
  source = 'web',
  timestamp,
  sessionId,
  fromUserId = null,
  pendingToken: clientPendingToken = null,
  senderHints = null,
}) {
  const normalizedType = normalizeType(type);
  const rawIdentifier = (shareCode || identifier || '').trim();
  const normalized = rawIdentifier.toLowerCase();
  if (!normalized) {
    throw new ApiError(400, 'Share code is required.');
  }

  if (!timestamp || Number.isNaN(Number(timestamp))) {
    throw new ApiError(400, 'Timestamp is required.');
  }

  // `timestamp` is the voter's device clock at the moment of the tap, not a
  // link-share time, so it can't expire a link. Comparing it to a 3-minute TTL
  // only rejected every vote from devices whose clock runs a few minutes
  // slow; just discard values that are nowhere near real time.
  const now = Date.now();
  const sentAt = Number(timestamp);
  if (Math.abs(now - sentAt) > MAX_CLIENT_CLOCK_SKEW_MS) {
    throw new ApiError(400, 'Invalid timestamp.');
  }

  // shareCode is uniquely indexed; username has no index, so looking it up
  // first scanned the whole users collection on every web vote. Try the
  // indexed field first and only fall back to username when it misses.
  // Banned accounts have no public poll. Block lists are loaded for the checks below.
  const findTarget = (filter) =>
    User.findOne({ ...filter, isBanned: { $ne: true } }).select(
      '+blockedUsers +blockedVoterSessions'
    );
  const codes = { $in: [normalized, rawIdentifier] };
  const targetUser =
    (await findTarget({ $or: [{ shareCode: codes }, { oldShareCodes: codes }] })) ||
    (await findTarget({ username: normalized }));
  if (!targetUser) {
    throw new ApiError(404, 'Target profile not found.');
  }
  // "Pause my link": the web poll link takes no votes, also from a page that
  // was opened before the pause.
  if (targetUser.linkPaused === true) {
    throw linkPausedError();
  }

  // A logged-in voter is subject to account blocks in both directions.
  if (fromUserId) {
    await assertUsersCanInteract(fromUserId, targetUser);
  }

  if (sessionId) {
    // Check anonymous Interactions in the last 24 h (survives the 60 s PendingInteraction TTL).
    // The block check wins over the duplicate check: a blocked voter's earlier
    // vote is usually why they were blocked.
    const [existingInteraction] = await Promise.all([
      Interaction.findOne({
        toUser: targetUser.id,
        fromUser: null,
        'metadata.sessionId': sessionId,
        createdAt: { $gte: new Date(now - INTERACTION_COOLDOWN_MS) },
      }),
      blockService.assertVoterSessionAllowed(targetUser, sessionId),
    ]);
    if (existingInteraction) {
      throw new ApiError(409, 'This interaction has already been sent.');
    }
  }

  // The controller passes sender hints as a function so they are only built
  // once the vote passed the checks above.
  const resolvedSenderHints =
    typeof senderHints === 'function' ? await senderHints() : senderHints;

  // The web client may generate the reveal token itself so its Reveal button
  // works before this request returns; otherwise generate one here. Knowing the
  // token and expiry up front lets both writes below run in parallel.
  const deepLinkToken =
    clientPendingToken && PENDING_TOKEN_PATTERN.test(clientPendingToken)
      ? clientPendingToken
      : crypto.randomBytes(16).toString('hex');
  const expiresAt = new Date(Date.now() + PENDING_TTL_MS);

  const [pendingResult, fromUserResult, interactionResult] = await Promise.allSettled([
    createPendingInteraction({
      targetUserId: targetUser.id,
      type: normalizedType,
      source,
      sessionId,
      shareCode: targetUser.shareCode,
      targetUser,
      deepLinkToken,
      expiresAt,
    }),
    fromUserId
      ? User.findById(fromUserId).select('username name profileImageUrl')
      : Promise.resolve(null),
    // Create an Interaction record so the play card shows and the poll counts.
    // The creator sees it right away; see finalizePendingInteraction for what
    // happens when the voter turns out to have, or later creates, an account.
    Interaction.create({
      fromUser: fromUserId || null,
      toUser: targetUser.id,
      type: normalizedType,
      metadata: {
        anonymous: !fromUserId,
        pendingToken: deepLinkToken,
        source,
        sessionId: sessionId || null,
      },
      // Only anonymous votes carry hints; a signed-in voter is already named.
      ...(!fromUserId && resolvedSenderHints ? { senderHints: resolvedSenderHints } : {}),
    }),
  ]);

  const failed = [pendingResult, fromUserResult, interactionResult].find(
    (result) => result.status === 'rejected'
  );
  if (failed) {
    // Don't leave a vote behind whose reveal token was never stored.
    if (interactionResult.status === 'fulfilled') {
      await Interaction.deleteOne({ _id: interactionResult.value._id }).catch(() => {});
    }
    if (pendingResult.status === 'fulfilled') {
      await PendingInteraction.deleteOne({ deepLinkToken }).catch(() => {});
    }
    if (failed.reason?.code === 11000) {
      throw new ApiError(409, 'This interaction has already been sent.');
    }
    throw failed.reason;
  }
  const pending = pendingResult.value;
  const fromUser = fromUserResult.value;

  if (fromUser) {
    await notifyVote({ toUserId: targetUser.id, fromUser });
  } else {
    scheduleAnonymousVoteNotification({
      toUserId: targetUser.id,
      pendingToken: pending.pendingToken,
    });
  }

  console.info('[AnonymousResponse] pending created', {
    shareCode: targetUser.shareCode,
    type: normalizedType,
    pendingToken: pending.pendingToken,
  });

  return {
    success: true,
    isMatch: false,
    matched: false,
    pendingToken: pending.pendingToken,
    expiresAt: pending.expiresAt,
    shareCode: targetUser.shareCode,
    type: normalizedType,
  };
}

async function createInteractionByTargetId({
  fromUserId,
  targetUserId,
  type,
  enforceCardLimit = true,
  rewindInteraction = null,
}) {
  let limitStatus = null;
  if (enforceCardLimit) {
    limitStatus = await appConfigService.getCardLimitStatus(fromUserId);
    if (limitStatus.limited) {
      throw new ApiError(
        429,
        'Card limit reached. Please wait for the cooldown.',
        { cardLimitStatus: limitStatus }
      );
    }
  }

  const normalizedType = normalizeType(type);
  const targetUser = await User.findById(targetUserId).select('+blockedUsers');
  if (!targetUser || targetUser.isBanned) {
    throw new ApiError(404, 'Target profile not found.');
  }
  if (targetUser.id.toString() === fromUserId.toString()) {
    throw new ApiError(400, 'You cannot interact with your own profile.');
  }
  await assertUsersCanInteract(fromUserId, targetUser);
  if (!rewindInteraction) {
    await assertInteractionCooldownElapsed(fromUserId, targetUser.id);
  }

  const interaction = rewindInteraction
    ? await Interaction.findOneAndUpdate(
      { _id: rewindInteraction.id, fromUser: fromUserId, type: rewindInteraction.type },
      { $set: { type: normalizedType } },
      { new: true }
    )
    : await Interaction.create({
      fromUser: fromUserId,
      toUser: targetUser.id,
      type: normalizedType,
    });
  if (!interaction) throw new ApiError(409, 'This answer changed. Reload the poll and try again.');

  const fromUser = await User.findById(fromUserId).select('username name profileImageUrl');
  if (!rewindInteraction) await notifyVote({ toUserId: targetUser.id, fromUser });

  const reciprocal = await Interaction.findOne({
    fromUser: targetUser.id,
    toUser: fromUserId,
    type: normalizedType,
    createdAt: {
      $gte: new Date(interaction.createdAt.getTime() - INTERACTION_COOLDOWN_MS),
    },
  });

  let match = null;
  if (reciprocal) {
    const pair = buildCanonicalPair(fromUserId, targetUser.id);
    match = await Match.findOneAndUpdate(
      { userA: pair.userA, userB: pair.userB, type: normalizedType },
      {
        userA: pair.userA,
        userB: pair.userB,
        type: normalizedType,
        triggeredBy: fromUserId,
        lastMatchedAt: new Date(),
        $unset: { hiddenBy: 1 },
      },
      {
        upsert: true,
        new: true,
        setDefaultsOnInsert: true,
      }
    ).populate('userA userB', MATCHED_USER_FIELDS);

    await notifyMatch(match, { skipUserId: fromUserId });
  }

  // Must await so the DB write completes before the response is sent.
  // On Vercel serverless, fire-and-forget work is frozen as soon as the
  // response is returned, so a non-awaited increment would never persist.
  const cardLimitStatus = await appConfigService
    .recordCardView(fromUserId, limitStatus)
    .catch((err) => {
      console.error('[CardSession] Failed to record card view:', err);
      return null;
    });

  return {
    interaction: interaction.toJSON(),
    matched: Boolean(match),
    match: match ? serializeMatch(match, fromUserId) : null,
    notification: match ? { type: 'match', matchId: match.id } : null,
    cardLimitStatus,
  };
}

async function rewindInteraction({ currentUserId, interactionId, type }) {
  const status = await appConfigService.getCardLimitStatus(currentUserId);
  if (!status.isPro) throw new ApiError(403, 'Rewind requires an active Pro plan.');
  if (!interactionId) throw new ApiError(400, 'The poll to rewind is required.');
  const candidate = await Interaction.findOne({
    _id: interactionId, toUser: currentUserId, hiddenByRecipientAt: null,
  });
  if (!candidate) throw new ApiError(404, 'This poll is no longer available.');
  if (candidate.metadata?.anonymous === true) {
    return respondToAnonymousInteraction({ currentUserId, interactionId, type, rewind: true });
  }
  const response = await Interaction.findOne({
    fromUser: currentUserId, toUser: candidate.fromUser,
    createdAt: { $gte: candidate.createdAt },
  }).sort({ createdAt: -1 });
  if (!response || response.type === candidate.type) {
    throw new ApiError(409, 'Only an answered poll without a match can be rewound.');
  }
  const pair = buildCanonicalPair(currentUserId, candidate.fromUser);
  if (await Match.exists({ userA: pair.userA, userB: pair.userB })) {
    throw new ApiError(409, 'This poll already has a match.');
  }
  return createInteractionByTargetId({
    fromUserId: currentUserId, targetUserId: candidate.fromUser,
    type, rewindInteraction: response,
  });
}

async function respondToAnonymousInteraction({ currentUserId, interactionId, type, rewind = false }) {
  if (!env.anonymousVoteBackEnabled) {
    throw new ApiError(403, 'Anonymous vote-back is currently disabled.');
  }

  const limitStatus = await appConfigService.getCardLimitStatus(currentUserId);
  if (rewind && !limitStatus.isPro) throw new ApiError(403, 'Rewind requires an active Pro plan.');
  if (limitStatus.limited) {
    throw new ApiError(
      429,
      'Card limit reached. Please wait for the cooldown.',
      { cardLimitStatus: limitStatus }
    );
  }

  const normalizedType = normalizeType(type);
  // A hidden vote (hidden, reported or from a blocked session) can't be answered.
  const candidate = await Interaction.findOne({
    _id: interactionId,
    toUser: currentUserId,
    fromUser: null,
    'metadata.anonymous': true,
    hiddenByRecipientAt: null,
  });
  if (!candidate) {
    throw new ApiError(404, 'Anonymous interaction not found.');
  }
  if (rewind && (!candidate.metadata?.creatorResponseType || candidate.metadata?.anonymousMatched)) {
    throw new ApiError(409, 'Only an answered poll without a match can be rewound.');
  }
  if (!rewind && candidate.metadata?.creatorResponseType) {
    throw new ApiError(409, 'You already responded to this interaction.');
  }

  const respondedAt = new Date();
  const matched = candidate.type === normalizedType;
  const interaction = await Interaction.findOneAndUpdate(
    {
      _id: candidate.id,
      toUser: currentUserId,
      fromUser: null,
      'metadata.anonymous': true,
      'metadata.creatorResponseType': rewind ? candidate.metadata.creatorResponseType : { $exists: false },
      hiddenByRecipientAt: null,
    },
    {
      $set: {
        'metadata.creatorResponseType': normalizedType,
        'metadata.creatorRespondedAt': respondedAt,
        'metadata.anonymousMatched': matched,
      },
    },
    { new: true }
  );
  if (!interaction) {
    throw new ApiError(409, 'You already responded to this interaction.');
  }

  const cardLimitStatus = await appConfigService
    .recordCardView(currentUserId, limitStatus)
    .catch((err) => {
      console.error('[CardSession] Failed to record anonymous card view:', err);
      return null;
    });

  return {
    interaction: serializeAnonymousInteraction(interaction),
    matched,
    match: matched ? serializeAnonymousMatch(interaction) : null,
    notification: null,
    cardLimitStatus,
  };
}

async function createAnonymousInteraction({ targetUserId, type, source = 'web' }) {
  const normalizedType = normalizeType(type);
  const targetUser = await User.findById(targetUserId);
  if (!targetUser || targetUser.isBanned) {
    throw new ApiError(404, 'Target profile not found.');
  }

  const interaction = await Interaction.create({
    fromUser: null,
    toUser: targetUser.id,
    type: normalizedType,
    metadata: { source, anonymous: true },
  });

  await notifyVote({ toUserId: targetUser.id, fromUser: null });

  return {
    interaction: interaction.toJSON(),
    matched: false,
    match: null,
    notification: null,
  };
}

// Votes the Play queue shows: those still waiting for an answer (the app's
// isActionablePlayInteraction), newest first. Play and its tab badge refresh
// this often, so it returns at most this many cards, not the whole history.
const PLAY_QUEUE_LIMIT = 100;
// Named votes checked for an answer, newest first. Only their sender and time
// are read here; the cards returned are loaded in full afterwards.
const PLAY_QUEUE_SCAN_LIMIT = 2000;
// The full list (`scope=all`: Inbox counts and its hide/report/block list).
const RECEIVED_HISTORY_LIMIT = 500;
const RECEIVED_VOTER_FIELDS = 'name username instagramId snapchatId profileImageUrl shareCode';

function serializeRegisteredVote(vote, { respondedByCurrentUser, matched }) {
  const fromUser = vote.fromUser;
  return {
    id: vote._id.toString(),
    fromUser: fromUser._id.toString(),
    fromUserName: fromUser.name || null,
    fromUserUsername: fromUser.username || null,
    fromUserProfileImageUrl: fromUser.profileImageUrl || null,
    fromUserShareCode: fromUser.shareCode || null,
    fromUserInstagramId: fromUser.instagramId || null,
    fromUserSnapchatId: fromUser.snapchatId || null,
    toUser: vote.toUser.toString(),
    type: vote.type,
    metadata: withoutVoterSecrets(vote.metadata),
    respondedByCurrentUser,
    matched,
    createdAt: vote.createdAt,
  };
}

/** When the user last voted on each of `targetIds`, in ms (see isAnswered). */
async function latestVoteTimes(userId, targetIds) {
  if (!targetIds.length) return new Map();
  const outgoing = await Interaction.find({
    fromUser: userId,
    toUser: { $in: targetIds },
  })
    .select('toUser createdAt')
    .lean();
  const latestByUserId = new Map();
  for (const vote of outgoing) {
    const targetId = vote.toUser.toString();
    const votedAt = vote.createdAt.getTime();
    const previous = latestByUserId.get(targetId);
    if (previous === undefined || votedAt > previous) {
      latestByUserId.set(targetId, votedAt);
    }
  }
  return latestByUserId;
}

// A named vote is answered once the user voted on its sender at any time after
// it, or within the 24h before it (that earlier vote already decided the
// match). Answering later than 24h still counts; it just can't match anymore.
function isAnswered(latestByUserId, voterId, voteTime) {
  const answeredAt = latestByUserId.get(voterId);
  return answeredAt !== undefined && answeredAt >= voteTime - INTERACTION_COOLDOWN_MS;
}

/**
 * Votes received by `userId`. By default only the Play queue (unanswered
 * cards, see PLAY_QUEUE_LIMIT); `scope: 'all'` returns the full newest-first
 * list for the Inbox.
 */
async function getReceivedInteractions(userId, { scope = null } = {}) {
  const currentUser = await User.findById(userId)
    .select('blockedUsers blockedVoterSessions')
    .lean();
  const blockedUserIds = currentUser?.blockedUsers || [];
  const visibleVotes = {
    toUser: userId,
    // Votes this user hid, reported or blocked (by account or web session).
    ...visibleToRecipientFilter(currentUser?.blockedVoterSessions),
  };

  return scope === 'all'
    ? getReceivedHistory(userId, visibleVotes, blockedUserIds)
    : getPlayQueue(userId, visibleVotes, blockedUserIds);
}

async function getPlayQueue(userId, visibleVotes, blockedUserIds) {
  const [namedVotes, anonymousVotes] = await Promise.all([
    Interaction.find({
      ...visibleVotes,
      fromUser: { $ne: null, $nin: blockedUserIds },
    })
      .sort({ createdAt: -1 })
      .limit(PLAY_QUEUE_SCAN_LIMIT)
      .select('fromUser createdAt')
      .lean(),
    // Anonymous votes can only be answered when vote-back is enabled; they
    // track their own answer, so keep them until the creator responds.
    env.anonymousVoteBackEnabled
      ? Interaction.find({
          ...visibleVotes,
          fromUser: null,
          'metadata.creatorResponseType': { $exists: false },
        })
          .sort({ createdAt: -1 })
          .limit(PLAY_QUEUE_LIMIT)
          .lean()
      : [],
  ]);

  const voterIds = [...new Set(namedVotes.map((vote) => vote.fromUser.toString()))];
  const [latestByUserId, voters] = await Promise.all([
    latestVoteTimes(userId, voterIds),
    voterIds.length ? User.find({ _id: { $in: voterIds } })
      .select('isPro adminPro storeProActive proPlatform proExpiryAt').lean() : [],
  ]);
  const proVoterIds = new Set(voters.filter(user => hasProAccess(user)).map(user => user._id.toString()));
  const unansweredIds = namedVotes
    .filter(
      (vote) =>
        !isAnswered(latestByUserId, vote.fromUser.toString(), vote.createdAt.getTime())
    )
    .sort((a, b) => comparePriorityVotes(a, b, proVoterIds))
    .slice(0, PLAY_QUEUE_LIMIT)
    .map((vote) => vote._id);
  const unanswered = unansweredIds.length
    ? await Interaction.find({ _id: { $in: unansweredIds } })
        .populate('fromUser', RECEIVED_VOTER_FIELDS)
        .lean()
    : [];

  return [
    ...unanswered
      // Votes whose voter no longer exists can't be answered.
      .filter((vote) => vote.fromUser)
      // A match needs an answer, so an unanswered vote is never matched.
      .map((vote) =>
        serializeRegisteredVote(vote, { respondedByCurrentUser: false, matched: false })
      ),
    ...anonymousVotes.map(serializeAnonymousInteraction),
  ]
    .sort((a, b) => comparePriorityVotes(a, b, proVoterIds))
    .slice(0, PLAY_QUEUE_LIMIT);
}

async function getReceivedHistory(userId, visibleVotes, blockedUserIds) {
  const interactions = await Interaction.find({
    ...visibleVotes,
    fromUser: { $nin: blockedUserIds },
  })
    .sort({ createdAt: -1 })
    .limit(RECEIVED_HISTORY_LIMIT)
    .populate('fromUser', RECEIVED_VOTER_FIELDS)
    .lean();

  const voterIds = [
    ...new Set(
      interactions
        .map((interaction) => interaction.fromUser?._id?.toString())
        .filter(Boolean)
    ),
  ];

  const pairIds = voterIds.map((voterId) => buildCanonicalPair(userId, voterId));
  const [latestByUserId, matches] = await Promise.all([
    latestVoteTimes(userId, voterIds),
    pairIds.length
      ? Match.find({
          $or: pairIds.map((pair) => ({ userA: pair.userA, userB: pair.userB })),
        })
          .select('userA userB type createdAt lastMatchedAt')
          .lean()
      : [],
  ]);

  const matchesByKey = new Map(
    matches.map((match) => {
      const otherUserId =
        match.userA.toString() === userId.toString()
          ? match.userB.toString()
          : match.userA.toString();
      return [`${otherUserId}:${match.type}`, match.lastMatchedAt || match.createdAt];
    })
  );

  return interactions.map((interaction) => {
    const fromUserId = interaction.fromUser?._id?.toString() || null;
    if (!fromUserId) {
      return serializeAnonymousInteraction(interaction);
    }

    const interactionTime = interaction.createdAt.getTime();
    const matchedAt = matchesByKey.get(`${fromUserId}:${interaction.type}`);
    return serializeRegisteredVote(interaction, {
      respondedByCurrentUser: isAnswered(latestByUserId, fromUserId, interactionTime),
      matched:
        Boolean(matchedAt) &&
        Math.abs(matchedAt.getTime() - interactionTime) < INTERACTION_COOLDOWN_MS,
    });
  });
}

async function createPendingInteraction({
  targetUserId,
  type,
  source = 'web',
  sessionId = null,
  shareCode = null,
  targetUser: resolvedTargetUser = null,
  deepLinkToken = crypto.randomBytes(16).toString('hex'),
  expiresAt = new Date(Date.now() + PENDING_TTL_MS),
}) {
  const normalizedType = normalizeType(type);
  // Callers that already loaded the user pass it in to skip a round trip.
  const targetUser = resolvedTargetUser || (await User.findById(targetUserId));
  if (!targetUser || targetUser.isBanned) {
    throw new ApiError(404, 'Target profile not found.');
  }
  // Pending (web) votes are link votes: refused while the link is paused.
  if (targetUser.linkPaused === true) {
    throw linkPausedError();
  }

  const pending = await PendingInteraction.create({
    targetUserId: targetUser.id,
    type: normalizedType,
    source,
    sessionId,
    shareCode,
    deepLinkToken,
    expiresAt,
  });

  // Expiry is handled by the TTL index on `expiresAt` (see PendingInteraction model)
  // and by the expiry checks in finalize/get. No in-process timer is used because
  // serverless functions freeze after responding and would never fire it.

  return {
    pendingToken: pending.deepLinkToken,
    expiresAt: pending.expiresAt,
  };
}

/**
 * Finds a pending interaction by token, briefly waiting for it to appear if it
 * is not there yet (the web client's create request may still be in flight).
 */
async function findPendingByToken(token, populate = null) {
  const deadline = Date.now() + PENDING_LOOKUP_WAIT_MS;
  for (;;) {
    const query = PendingInteraction.findOne({ deepLinkToken: token });
    if (populate) query.populate(...populate);
    const pending = await query;
    if (pending || !PENDING_TOKEN_PATTERN.test(token || '') || Date.now() >= deadline) {
      return pending;
    }
    await new Promise((resolve) => setTimeout(resolve, PENDING_LOOKUP_POLL_MS));
  }
}

async function detectMatchAndBuildResult({ fromUserId, targetUserId, type, replay = false }) {
  const interaction = await Interaction.findOne({
    fromUser: fromUserId,
    toUser: targetUserId,
    type,
  }).sort({ createdAt: -1 });

  const reciprocal = await Interaction.findOne({
    fromUser: targetUserId,
    toUser: fromUserId,
    type,
    ...(interaction && {
      createdAt: {
        $gte: new Date(interaction.createdAt.getTime() - INTERACTION_COOLDOWN_MS),
      },
    }),
  }).sort({ createdAt: -1 });

  let match = null;
  if (reciprocal) {
    const pair = buildCanonicalPair(fromUserId, targetUserId);
    if (replay) {
      // A replayed reveal link (e.g. the Android install referrer on a later
      // launch) only reads the result: bumping lastMatchedAt put the match back
      // into both users' 24h lists and re-sent "It's a match!" every time.
      match = await Match.findOne({ userA: pair.userA, userB: pair.userB, type })
        .populate('userA userB', MATCHED_USER_FIELDS);
      if (match && (!match.userA || !match.userB)) match = null;
    } else {
      match = await Match.findOneAndUpdate(
        { userA: pair.userA, userB: pair.userB, type },
        {
          userA: pair.userA,
          userB: pair.userB,
          type,
          triggeredBy: fromUserId,
          lastMatchedAt: new Date(),
          $unset: { hiddenBy: 1 },
        },
        { upsert: true, new: true, setDefaultsOnInsert: true }
      ).populate('userA userB', MATCHED_USER_FIELDS);

      await notifyMatch(match);
    }
  }

  return {
    interaction: interaction ? interaction.toJSON() : null,
    matched: Boolean(match),
    match: match ? serializeMatch(match, fromUserId) : null,
    notification: match ? { type: 'match', matchId: match.id } : null,
  };
}

/**
 * Sends the voter's own, named poll next to the anonymous one they sent from the
 * web before they had an account. The creator answers it like any other poll.
 */
async function createNamedPollFromAnonymous({ anonymousVote, token, voter }) {
  // They may have voted on this person in the app already.
  const existing = await Interaction.exists({
    fromUser: voter.id,
    toUser: anonymousVote.toUser,
    createdAt: { $gte: new Date(Date.now() - INTERACTION_COOLDOWN_MS) },
  });
  if (existing) return;

  const { source, sessionId } = anonymousVote.metadata || {};
  const namedVote = await Interaction.create({
    fromUser: voter.id,
    toUser: anonymousVote.toUser,
    type: anonymousVote.type,
    metadata: {
      anonymous: false,
      finalizedFromPending: true,
      pendingToken: token,
      source: source || null,
      sessionId: sessionId || null,
    },
    // A creator who hid this voter's anonymous poll doesn't get it again.
    ...(anonymousVote.hiddenByRecipientAt
      ? { hiddenByRecipientAt: anonymousVote.hiddenByRecipientAt }
      : {}),
  });
  if (await blockService.recipientStillWantsVote(namedVote)) {
    await notifyVote({ toUserId: anonymousVote.toUser, fromUser: voter });
  }
}

/**
 * Links a web vote to the signed-in voter, once per token:
 *  - an account that existed before the vote: the poll gets the voter's name;
 *  - an account created after the vote: the anonymous poll stays as it is and a
 *    second, named poll is sent.
 */
async function finalizePendingInteraction({ token, currentUserId }) {
  const pending = await findPendingByToken(token);
  if (!pending) {
    throw new ApiError(404, 'Invalid or expired reveal link.');
  }

  // Checked first, including for a replay of an already-used link: the target
  // may since have been banned or have blocked this voter, by account or by the
  // web session the vote came from.
  const targetUser = await User.findById(pending.targetUserId).select(
    '+blockedUsers +blockedVoterSessions'
  );
  if (!targetUser || targetUser.isBanned) {
    throw new ApiError(404, 'Target profile not found.');
  }
  if (targetUser.id.toString() !== currentUserId.toString()) {
    await assertUsersCanInteract(currentUserId, targetUser);
    await blockService.assertVoterSessionAllowed(targetUser, pending.sessionId);
  }

  if (pending.status === 'finalized') {
    // If the same user re-finalizes (e.g. Android install referrer replays the
    // old token after the user clears app data), return the existing result
    // silently instead of erroring — the interaction was already recorded.
    const alreadyAttributed = await Interaction.findOne({
      toUser: pending.targetUserId,
      type: pending.type,
      fromUser: currentUserId,
      'metadata.pendingToken': token,
    });
    if (alreadyAttributed) {
      return await detectMatchAndBuildResult({
        fromUserId: currentUserId,
        targetUserId: pending.targetUserId,
        type: pending.type,
        replay: true,
      });
    }
    throw new ApiError(400, 'This reveal link has already been used.');
  }

  if (pending.status === 'expired' || Date.now() > pending.expiresAt.getTime()) {
    // If it was somehow not caught yet, reject as expired.
    if (pending.status !== 'expired') {
      pending.status = 'expired';
      await pending.save();
    }
    throw new ApiError(400, 'This reveal link has expired. You missed it!');
  }

  if (pending.targetUserId.toString() === currentUserId.toString()) {
    throw new ApiError(400, 'You cannot reveal an interaction sent to yourself.');
  }

  // Attribute the interaction FIRST and only mark the pending finalized once that
  // succeeds. This prevents a failure (e.g. duplicate key) from permanently
  // stranding the reveal link in a "used" state with no interaction recorded.
  const existingAnonymous = await Interaction.findOne({
    toUser: pending.targetUserId,
    type: pending.type,
    fromUser: null,
    'metadata.pendingToken': token,
  }).sort({ createdAt: -1 });

  const voter = await User.findById(currentUserId).select(
    'username name profileImageUrl createdAt'
  );
  if (!voter) throw new ApiError(401, 'Unauthorized.');

  let result;
  if (existingAnonymous && voter.createdAt > existingAnonymous.createdAt) {
    // Claim the token first: the app may send it twice at the same moment, and
    // only one of them may create the named poll.
    const claimed = await PendingInteraction.findOneAndUpdate(
      { deepLinkToken: token, status: 'pending' },
      { $set: { status: 'finalized' } }
    );
    if (!claimed) throw new ApiError(409, 'This vote is already being sent.');
    try {
      await createNamedPollFromAnonymous({ anonymousVote: existingAnonymous, token, voter });
    } catch (error) {
      await PendingInteraction.updateOne({ deepLinkToken: token }, { $set: { status: 'pending' } });
      throw error;
    }
    return detectMatchAndBuildResult({
      fromUserId: currentUserId,
      targetUserId: pending.targetUserId,
      type: pending.type,
    });
  }

  if (existingAnonymous) {
    // If the creator already answered while this voter was anonymous, preserve
    // that answer as a normal reciprocal interaction during attribution. This
    // upgrades a synthetic anonymous match into an ordinary account-to-account
    // match without asking the creator to vote a second time.
    const creatorResponseType = existingAnonymous.metadata?.creatorResponseType;
    try {
      existingAnonymous.fromUser = currentUserId;
      existingAnonymous.metadata = {
        ...(existingAnonymous.metadata || {}),
        anonymous: false,
        finalizedFromPending: true,
      };
      // The voter is now named, so their device and area hints have no use;
      // drop them instead of keeping data nobody needs.
      existingAnonymous.set('senderHints', undefined);
      await existingAnonymous.save();
    } catch (error) {
      if (error && error.code === 11000) {
        // The current user already has a real interaction of this type to the
        // target. Drop the now-redundant anonymous record and continue with the
        // existing one rather than failing the reveal.
        await Interaction.deleteOne({ _id: existingAnonymous._id });
      } else {
        throw error;
      }
    }

    if (creatorResponseType) {
      await Interaction.updateOne(
        {
          fromUser: pending.targetUserId,
          toUser: currentUserId,
          type: creatorResponseType,
        },
        {
          $setOnInsert: {
            fromUser: pending.targetUserId,
            toUser: currentUserId,
            type: creatorResponseType,
            metadata: {
              source: 'anonymous-vote-back',
              finalizedFromPending: true,
            },
          },
        },
        { upsert: true }
      );
    }

    result = await detectMatchAndBuildResult({
      fromUserId: currentUserId,
      targetUserId: pending.targetUserId,
      type: pending.type,
      enforceCardLimit: false,
    });
    // A push still waiting reads the name when it fires. If it already went out
    // as anonymous, tell the creator who it was.
    if (
      !pendingAnonymousPushTimers.has(token) &&
      (await blockService.recipientStillWantsVote(existingAnonymous))
    ) {
      await notifyVote({ toUserId: pending.targetUserId, fromUser: voter });
    }
  } else {
    // Backward compatibility for records created before pendingToken metadata existed.
    result = await createInteractionByTargetId({
      fromUserId: currentUserId,
      targetUserId: pending.targetUserId,
      type: pending.type,
    });
  }

  pending.status = 'finalized';
  await pending.save();

  return result;
}

async function touchPendingInteraction(token) {
  const pending = await findPendingByToken(token);
  if (!pending) {
    throw new ApiError(404, 'Interaction not found or expired.');
  }
  if (pending.status === 'finalized') {
    // Already done — nothing to extend, treat as success.
    return { expiresAt: pending.expiresAt };
  }
  if (pending.status === 'expired') {
    throw new ApiError(400, 'This reveal link has already expired.');
  }

  const extended = new Date(Date.now() + REVEAL_EXTEND_MS);
  // Only extend if it would push the deadline further out.
  if (extended > pending.expiresAt) {
    pending.expiresAt = extended;
    await pending.save();
  }

  return { expiresAt: pending.expiresAt };
}

async function getPendingInteraction(token) {
  const pending = await findPendingByToken(token, ['targetUserId', 'name profileImageUrl']);
  if (!pending) {
    throw new ApiError(404, 'Interaction not found or expired.');
  }
  if (pending.status === 'finalized') {
    throw new ApiError(400, 'This reveal link has already been used.');
  }
  if (pending.status === 'expired' || Date.now() > pending.expiresAt.getTime()) {
    throw new ApiError(400, 'This reveal link has expired.');
  }
  return pending;
}

module.exports = {
  createInteraction,
  createAnonymousResponse,
  createInteractionByTargetId,
  respondToAnonymousInteraction,
  rewindInteraction,
  createAnonymousInteraction,
  getMatchesForUser,
  getReceivedInteractions,
  createPendingInteraction,
  touchPendingInteraction,
  finalizePendingInteraction,
  getPendingInteraction,
};
