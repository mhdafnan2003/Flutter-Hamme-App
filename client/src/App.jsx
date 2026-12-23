import { useEffect, useRef, useState } from 'react';
import friendEmoji from './assets/icons/emoji_friend.png';
import crushEmoji from './assets/icons/emoji_crush.png';
import frenemyEmoji from './assets/icons/emoji_frenemy.png';
import eyesEmoji from './assets/icons/emoji_eyes.png';
import monkeyEmoji from './assets/icons/emoji_monkey.png';
import revealArrowRight from './assets/icons/icon_line/reveal_arrow_right.svg';

const fallbackProfileImage = 'https://images.unsplash.com/photo-1494790108377-be9c29b29330?auto=format&fit=crop&w=240&q=80';
const apiBaseUrl = import.meta.env.VITE_API_BASE_URL ?? 'http://localhost:3000/api/v1';
const sessionStorageKey = 'hamme_web_session_id';
const votedCodesKey = 'hamme_voted_codes';
const voteCooldownMs = 24 * 60 * 60 * 1000;
const pendingTtlSeconds = Math.max(30, Number(import.meta.env.VITE_PENDING_TTL_SECONDS) || 180);
const pendingTtlMs = pendingTtlSeconds * 1000;
// Seconds the "Sent!" page counts down before Reveal stops. Display only: the
// server keeps the vote longer (pendingTtlSeconds).
const revealCountdownSeconds = 60;
const displayTtlSeconds = Math.min(revealCountdownSeconds, pendingTtlSeconds);
const currentPath = window.location.pathname.replace(/\/+$/, '') || '/';
const isPrivacyPolicyRoute = currentPath === '/privacy-policy';
// Superseded privacy policy, kept at a stable URL for reference.
const isPreviousPrivacyPolicyRoute = currentPath === '/privacy-policy/2026-09-25';
const isTermsOfServiceRoute = currentPath === '/terms-of-service' || currentPath === '/terms';
const isSupportRoute = currentPath === '/support';
const isCommunityGuidelinesRoute = currentPath === '/community-guidelines';
const isDeleteAccountRoute = currentPath === '/delete-account';
const voteBlockedMessage = "You can't vote for this profile.";
const submitErrorMessage = 'Could not submit response. Please try again.';
// The API's code for a link its owner paused ("Pause my link"); votes then get 410.
const linkPausedCode = 'LINK_PAUSED';
const isLinkPausedResponse = (data) =>
  data?.linkPaused === true || data?.code === linkPausedCode;
const rateLimitedMessage = 'Too many votes right now. Please try again in a minute.';
// The API allows 10 votes per minute per IP, so a retry within that window
// can only fail again.
const rateLimitPauseMs = 60 * 1000;
// Shown under the vote buttons. Wording is pending the client's sign-off:
// change it here only. {name} is the poll owner's name.
const senderHintNotice =
  'Your approximate location and device type may be shared with {name} as a hint.';

// Chrome on Android hides the real phone model and Android version from its
// user agent ("Android 10; K"). Ask for them once on load, through User-Agent
// Client Hints, so the poll owner's Sender hints show real values. Browsers
// without the API (Safari, Firefox) send nothing extra.
const clientHintsPromise = (() => {
  try {
    const uaData = navigator.userAgentData;
    if (!uaData?.getHighEntropyValues) return Promise.resolve(null);
    return uaData
      .getHighEntropyValues(['model', 'platformVersion'])
      .then(({ model, platformVersion }) =>
        model || platformVersion
          ? { model: model || undefined, platformVersion: platformVersion || undefined }
          : null,
      )
      .catch(() => null);
  } catch {
    return Promise.resolve(null);
  }
})();

// Never hold a vote up for the hints: give them a moment, then go without.
function readClientHints() {
  return Promise.race([
    clientHintsPromise,
    new Promise((resolve) => setTimeout(() => resolve(null), 300)),
  ]);
}

function hasAlreadyVoted(code) {
  if (!code) return false;
  try {
    const voted = JSON.parse(window.localStorage.getItem(votedCodesKey) || '{}');
    const votedAt = Number(voted[code]);
    if (Number.isFinite(votedAt) && Date.now() - votedAt < voteCooldownMs) {
      return true;
    }

    // Remove expired (and legacy non-timestamp) entries so this browser can
    // vote for the profile again after the 24-hour server cooldown.
    if (Object.hasOwn(voted, code)) {
      delete voted[code];
      window.localStorage.setItem(votedCodesKey, JSON.stringify(voted));
    }
    return false;
  } catch {
    return false;
  }
}

function markAsVoted(code) {
  if (!code) return;
  try {
    const voted = JSON.parse(window.localStorage.getItem(votedCodesKey) || '{}');
    voted[code] = Date.now();
    window.localStorage.setItem(votedCodesKey, JSON.stringify(voted));
  } catch {
    // Voting still succeeds when browser storage is unavailable.
  }
}

function readShareCodeFromPath() {
  const parts = window.location.pathname.split('/').filter(Boolean);
  // New poll links use /poll so installed apps leave them in the browser.
  // Continue accepting /u links when they reach the website for compatibility.
  if (parts.length >= 2 && (parts[0] === 'poll' || parts[0] === 'u')) {
    const rawCode = decodeURIComponent(parts[1]);
    // Share codes are generated lowercase and the API matches them
    // case-insensitively. Lowercasing keeps one "already voted" key per profile
    // even when a link's case was changed (e.g. /u/Name-ab12cd).
    return rawCode.replace(/[.,;:]+$/, '').toLowerCase();
  }
  return null;
}

// Profile photos are stored at original camera resolution (often several MB).
// Ask Cloudinary for a small, auto-format/quality version sized for the avatar.
function optimizeProfileImage(url) {
  if (!url || !url.includes('res.cloudinary.com') || !url.includes('/upload/')) {
    return url;
  }
  return url.replace('/upload/', '/upload/c_fill,g_face,w_240,h_240,f_auto,q_auto/');
}

// Start fetching the profile as soon as the bundle runs instead of waiting for
// React to mount and run effects.
const initialShareCode = readShareCodeFromPath();
const profileRequest =
  initialShareCode &&
  !isPrivacyPolicyRoute &&
  !isPreviousPrivacyPolicyRoute &&
  !isTermsOfServiceRoute &&
  !isSupportRoute &&
  !isCommunityGuidelinesRoute &&
  !isDeleteAccountRoute
    ? fetch(`${apiBaseUrl}/public-profile/${encodeURIComponent(initialShareCode)}`, {
        // Don't leave visitors on "Loading profile..." forever if the API stalls.
        signal: typeof AbortSignal.timeout === 'function' ? AbortSignal.timeout(15000) : undefined,
      }).then(async (response) => {
        if (!response.ok) {
          throw new Error(`Failed with status ${response.status}`);
        }
        const data = await response.json();
        const imageUrl = optimizeProfileImage(data.user?.profileImageUrl);
        if (imageUrl) {
          // Warm the image cache while React renders.
          new Image().src = imageUrl;
        }
        return data;
      })
    : null;
// Avoid an unhandled-rejection warning before the component attaches its handler.
profileRequest?.catch(() => {});

function generateSessionId() {
  if (window.crypto && typeof window.crypto.randomUUID === 'function') {
    return window.crypto.randomUUID();
  }
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
}

// 128-bit hex reveal token, same format the backend generates. Creating it here
// lets the Reveal button work before the vote request finishes.
function generatePendingToken() {
  const bytes = new Uint8Array(16);
  window.crypto.getRandomValues(bytes);
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

function buildDeepLink({ shareCode, type, token }) {
  const params = new URLSearchParams();
  if (shareCode) params.set('code', shareCode);
  if (type) params.set('type', type);
  if (token) params.set('token', token);
  return `hamme://open?${params.toString()}`;
}

function App() {
  if (currentPath === '/') {
    return <LandingPage />;
  }
  if (isPrivacyPolicyRoute) {
    return <PrivacyPolicyPage />;
  }
  if (isPreviousPrivacyPolicyRoute) {
    return <PrivacyPolicyPage previousVersion />;
  }
  if (isTermsOfServiceRoute) {
    return <TermsOfServicePage />;
  }
  if (isSupportRoute) {
    return <SupportPage />;
  }
  if (isCommunityGuidelinesRoute) {
    return <CommunityGuidelinesPage />;
  }
  if (isDeleteAccountRoute) {
    return <DeleteAccountPage />;
  }

  return <ShareFlowApp />;
}

function LandingPage() {
  return (
    <main className="landing-page">
      <section className="landing-hero" aria-labelledby="landing-title">
        <div className="landing-copy">
          <h1 id="landing-title">
            See what your
            <br />
            friends think
            <br />
            of you
          </h1>
          <p>Share a link. Get reactions. Find matches.</p>
        </div>
        <div className="landing-reactions" aria-label="Friend, Crush, and Frenemy reactions">
          <div className="landing-reaction landing-reaction-friend">
            <img src={friendEmoji} alt="" /> Friend
          </div>
          <div className="landing-reaction landing-reaction-crush">
            <img src={crushEmoji} alt="" /> Crush
          </div>
          <div className="landing-reaction landing-reaction-frenemy">
            <img src={frenemyEmoji} alt="" /> Frenemy
          </div>
        </div>
      </section>
    </main>
  );
}

function ShareFlowApp() {
  const shareCode = readShareCodeFromPath();
  const [isSent, setIsSent] = useState(false);
  const [alreadyVoted, setAlreadyVoted] = useState(() => hasAlreadyVoted(shareCode));
  const [secondsLeft, setSecondsLeft] = useState(pendingTtlSeconds);
  const [expiresAt, setExpiresAt] = useState(null);
  const [profile, setProfile] = useState(null);
  const [loadingProfile, setLoadingProfile] = useState(true);
  const [profileError, setProfileError] = useState('');
  const [submittingType, setSubmittingType] = useState('');
  const [selectedType, setSelectedType] = useState('');
  const [submitError, setSubmitError] = useState('');
  const [voteBlocked, setVoteBlocked] = useState(false);
  // True for about a minute after a 429, so the buttons can't invite retries.
  const [votingPaused, setVotingPaused] = useState(false);
  const votePauseTimer = useRef(null);
  const [interactionResult, setInteractionResult] = useState(null);
  const [pendingToken, setPendingToken] = useState(null);
  // The owner paused their link ("Pause my link"): show the expired page.
  const [linkPaused, setLinkPaused] = useState(false);
  const isExpired = secondsLeft === 0;

  useEffect(() => () => clearTimeout(votePauseTimer.current), []);

  useEffect(() => {
    if (!isSent || !expiresAt) {
      return undefined;
    }

    const expiresAtMs = new Date(expiresAt).getTime();
    const timer = setInterval(() => {
      const remaining = Math.max(Math.ceil((expiresAtMs - Date.now()) / 1000), 0);
      setSecondsLeft(remaining);
      if (remaining === 0) clearInterval(timer);
    }, 1000);

    return () => clearInterval(timer);
  }, [isSent, expiresAt]);

  // If the user already has the app installed, try opening it directly as
  // soon as the response is sent. If the app isn't installed, this is a
  // no-op and the user just stays on the reveal screen below.
  // Waits for the server to confirm the vote so opening the app can't
  // background the page while the request is still in flight.
  useEffect(() => {
    if (!isSent || !interactionResult || !pendingToken) {
      return;
    }

    const deepLink = buildDeepLink({
      shareCode,
      type: selectedType,
      token: pendingToken,
    });

    window.location.href = deepLink;
    console.info('[Web] auto app-open attempted', { deepLink });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isSent, interactionResult]);

  useEffect(() => {
    let cancelled = false;

    async function loadProfile() {
      if (!shareCode || !profileRequest) {
        setProfileError('Invalid share link.');
        setLoadingProfile(false);
        return;
      }

      try {
        const data = await profileRequest;
        if (cancelled) return;
        if (isLinkPausedResponse(data)) {
          setLinkPaused(true);
          setProfileError('');
          console.info('[Web] link paused', { shareCode });
          return;
        }
        setProfile(data.user ?? null);
        if (data.expiresAt) {
          const expires = new Date(data.expiresAt);
          setExpiresAt(expires.toISOString());
          const remainingMs = expires.getTime() - Date.now();
          setSecondsLeft(Math.max(Math.ceil(remainingMs / 1000), 0));
        } else {
          const fallbackExpires = new Date(Date.now() + pendingTtlMs);
          setExpiresAt(fallbackExpires.toISOString());
          setSecondsLeft(pendingTtlSeconds);
        }
        setProfileError('');
        console.info('[Web] link opened', { shareCode });
      } catch {
        if (!cancelled) setProfileError('Profile not found.');
      } finally {
        if (!cancelled) setLoadingProfile(false);
      }
    }

    loadProfile();
    return () => {
      cancelled = true;
    };
  }, [shareCode]);

  const handleAnswer = async (type) => {
    if (!shareCode) {
      setSubmitError(submitErrorMessage);
      return;
    }
    if (voteBlocked || votingPaused) {
      return;
    }

    const now = Date.now();
    const token = generatePendingToken();
    setPendingToken(token);
    setSubmittingType(type);
    setSelectedType(type);
    setSubmitError('');
    // Show the "Sent!" screen immediately; the server's token and expiry fill
    // in when the request finishes, and we roll back if it fails.
    setIsSent(true);
    setExpiresAt(new Date(now + pendingTtlMs).toISOString());
    setSecondsLeft(pendingTtlSeconds);
    try {
      // One ID per browser, kept across visits: recipients block anonymous
      // voters (and moderators ban them) by this ID, so never regenerate it
      // per vote. Only create one when none is stored yet.
      const sessionId =
        window.localStorage.getItem(sessionStorageKey) ||
        generateSessionId();
      window.localStorage.setItem(sessionStorageKey, sessionId);

      const clientHints = await readClientHints();
      const voteBody = JSON.stringify({
        shareCode,
        type,
        timestamp: now,
        sessionId,
        pendingToken: token,
        source: 'web_local',
        ...(clientHints ? { clientHints } : {}),
      });
      const sendVote = (headers) =>
        fetch(`${apiBaseUrl}/anonymous-response`, {
          method: 'POST',
          headers,
          // The voter may tap Reveal and leave for the app before this finishes.
          keepalive: true,
          body: voteBody,
        });
      // No Content-Type header on purpose: the string body goes out as
      // text/plain, which keeps this a CORS "simple request", so browsers skip
      // the OPTIONS preflight on every vote. The API parses text/plain bodies
      // on this route as JSON.
      let response = await sendVote(undefined);
      if (response.status === 422) {
        // An API from before text/plain parsing can't read that body. Resend
        // it as JSON once so votes keep working whichever deploys first.
        response = await sendVote({ 'Content-Type': 'application/json' });
      }
      if (!response.ok) {
        const body = await response.json().catch(() => null);
        const error = new Error(`Failed with status ${response.status}`);
        error.status = response.status;
        error.code = body?.details?.code;
        error.serverMessage = typeof body?.message === 'string' ? body.message.trim() : '';
        throw error;
      }
      const data = await response.json();
      setInteractionResult(data);
      if (data.pendingToken) setPendingToken(data.pendingToken);
      markAsVoted(shareCode);
      if (data.expiresAt) {
        const expires = new Date(data.expiresAt);
        setExpiresAt(expires.toISOString());
        const remainingMs = expires.getTime() - Date.now();
        setSecondsLeft(Math.max(Math.ceil(remainingMs / 1000), 0));
      }
      console.info('[Web] option selected', { shareCode, type });
    } catch (error) {
      // Leaving the "Sent!" screen also cancels any app-store redirect that an
      // early Reveal tap scheduled, so a rejected vote isn't sent on to install.
      setIsSent(false);
      setExpiresAt(null);
      setPendingToken(null);
      if (error?.status === 410 || error?.code === linkPausedCode) {
        // The owner paused the link after this page loaded.
        setLinkPaused(true);
        console.info('[Web] vote refused: link paused', { shareCode });
      } else if (error?.status === 403) {
        // VOTE_BLOCKED: the recipient blocked this voter, or this browser or
        // account is banned. Retrying can't succeed, so stop here.
        setVoteBlocked(true);
        setSubmitError(voteBlockedMessage);
        console.info('[Web] vote blocked', { shareCode, code: error.code });
      } else if (error?.status === 404) {
        // The profile was deleted or banned after this page loaded.
        setProfile(null);
        setProfileError('Profile not found.');
      } else if (error?.status === 409) {
        // This browser already voted for this profile in the last 24 hours: an
        // earlier vote was recorded, but this page never saw the response (e.g.
        // the voter left for the app first). Retrying can't succeed, so remember
        // it and show the already-voted screen instead of "try again".
        markAsVoted(shareCode);
        setAlreadyVoted(true);
      } else if (error?.status === 429) {
        // Rate limited: hold the buttons for about a minute instead of
        // inviting retries that can only be rejected again.
        setSubmitError(error.serverMessage || rateLimitedMessage);
        setVotingPaused(true);
        clearTimeout(votePauseTimer.current);
        votePauseTimer.current = setTimeout(() => {
          setVotingPaused(false);
          setSubmitError('');
        }, rateLimitPauseMs);
      } else if (error?.status >= 400 && error?.status < 500) {
        // Other client errors (e.g. voting on your own profile, an invalid
        // request): the server's message says what went wrong.
        setSubmitError(error.serverMessage || submitErrorMessage);
      } else {
        setSubmitError(submitErrorMessage);
      }
    } finally {
      setSubmittingType('');
    }
  };

  if (loadingProfile) {
    return (
      <main className="min-h-screen bg-[linear-gradient(180deg,#9b63f7_0%,#8f48fa_48%,#7c35ff_100%)] text-white">
        <section className="mx-auto flex min-h-screen w-full max-w-[360px] items-center justify-center px-4 text-center">
          <p className="text-lg font-bold">Loading profile...</p>
        </section>
      </main>
    );
  }

  if (linkPaused) {
    return <LinkExpiredScreen />;
  }

  if (profileError || !profile) {
    return (
      <main className="min-h-screen bg-[linear-gradient(180deg,#9b63f7_0%,#8f48fa_48%,#7c35ff_100%)] text-white">
        <section className="mx-auto flex min-h-screen w-full max-w-[360px] flex-col items-center justify-center gap-6 px-4 text-center">
          <p className="text-lg font-bold">{profileError || 'Profile unavailable.'}</p>
          <SiteLinks />
        </section>
      </main>
    );
  }

  const profileName = profile.name ?? 'User';
  const profileImage = optimizeProfileImage(profile.profileImageUrl) || fallbackProfileImage;
  const isQuestion = !isSent && !alreadyVoted;

  return (
    <main
      className={`public-poll-screen min-h-[100dvh] overflow-x-hidden text-white ${alreadyVoted ? 'bg-[linear-gradient(180deg,#9b63f7_0%,#8f48fa_48%,#7c35ff_100%)]' : 'bg-[linear-gradient(180deg,#9e6efe_0%,#7737fd_100%)]'}`}
    >
      <section className={`mx-auto flex min-h-[100dvh] w-full max-w-[360px] flex-col items-center px-4 text-center ${isSent ? 'share-reveal-screen' : alreadyVoted ? 'pb-6 pt-[clamp(24px,8vh,82px)]' : 'share-question-screen'}`}>
        {isSent ? (
          <RevealScreen
            secondsLeft={secondsLeft}
            isExpired={isExpired}
            profileName={profileName}
            profileImage={profileImage}
            isMatch={interactionResult?.isMatch ?? interactionResult?.matched}
            pendingToken={pendingToken}
            shareCode={shareCode}
            selectedType={selectedType}
          />
        ) : alreadyVoted ? (
          <AlreadyVotedScreen profileName={profileName} profileImage={profileImage} />
        ) : (
          <QuestionScreen
            onAnswer={handleAnswer}
            profileImage={profileImage}
            profileName={profileName}
            submittingType={submittingType}
            submitError={submitError}
            voteBlocked={voteBlocked}
            votingPaused={votingPaused}
          />
        )}

        <footer className="mt-auto flex flex-col items-center">
          <h1 className="m-0 leading-none">
            {isSent ? (
              <span className="block text-[24px] font-extrabold leading-[33px]">Hamme</span>
            ) : (
              <img src="/weblogohome.png" alt="Hamme" width={97} height={33} className="h-[33px] w-[97px] object-contain" />
            )}
          </h1>
          <p className="poll-tagline text-[12px] font-extrabold leading-[15px]">play games &amp; meet people</p>
          <SiteLinks className="mt-6" legalOnly={isQuestion} />
          <a
            href={`mailto:${legal.supportEmail}?subject=${encodeURIComponent(`Report profile: ${shareCode}`)}`}
            className="mt-3 text-[11px] font-semibold text-white/55 underline underline-offset-2 transition hover:text-white"
          >
            Report this profile
          </a>
        </footer>
      </section>
    </main>
  );
}

const legal = {
  lastUpdated: 'September 25, 2026',
  privacyLastUpdated: 'November 2, 2026',
  previousPrivacyLastUpdated: 'September 25, 2026',
  supportEmail: 'support@hamme.app',
  // Canonical wording, shown verbatim in the app's terms gate and in-app
  // guidelines too. Keep every copy identical.
  zeroTolerance:
    'Hamme has zero tolerance for objectionable content or abusive users. You may not use Hamme to bully, harass, threaten, impersonate, or sexualize anyone, or to share hateful, violent, sexually explicit, or otherwise objectionable content — including in your name, username, profile photo, or linked social handles. You can report or block any user or anonymous vote from within the app. We review every report within 24 hours; content that breaks these rules is removed and the user responsible is banned from Hamme.',
};

const reportAbuseMailto = `mailto:${legal.supportEmail}?subject=${encodeURIComponent('Report abuse')}`;

// Labels match the in-app report reasons where one exists.
const communityRules = [
  [
    'Bullying or harassment',
    'insulting, humiliating, intimidating, or stalking anyone, or using votes to target, pile on, or upset someone',
  ],
  ['Violence or threats', 'threatening anyone, or promoting or glorifying violence'],
  [
    'Hate speech or symbols',
    'attacking or demeaning people because of their race, ethnicity, nationality, caste, religion, sex, gender identity, sexual orientation, disability, or health, or using hateful symbols',
  ],
  [
    'Nudity or sexual content',
    'nudity, sexually explicit or suggestive content, or sexualizing anyone. Anything that sexualizes or endangers a minor is removed immediately, the account is banned, and we may report it to law enforcement',
  ],
  [
    'Fake account or impersonation',
    'pretending to be someone else, using another person’s name, photo, or social handle, or creating fake or duplicate accounts',
  ],
  ['Self-harm or suicide', 'promoting, encouraging, or glorifying self-harm, suicide, or eating disorders'],
  ['Spam or scam', 'spam, scams, advertising, or fake, bought, or automated votes'],
  [
    'Private information',
    'sharing someone else’s private information, such as their phone number, address, or private photos, without their permission',
  ],
];

const legalPages = [
  { key: 'terms', href: '/terms-of-service', label: 'Terms of Service' },
  { key: 'privacy', href: '/privacy-policy', label: 'Privacy Policy' },
  { key: 'guidelines', href: '/community-guidelines', label: 'Community Guidelines' },
  { key: 'support', href: '/support', label: 'Support Center' },
  { key: 'delete-account', href: '/delete-account', label: 'Delete Account' },
];

const deleteAccountMailto = `mailto:${legal.supportEmail}?subject=${encodeURIComponent('Delete my Hamme account')}`;

function MailLink({ email }) {
  return (
    <a className="legal-link" href={`mailto:${email}`}>
      {email}
    </a>
  );
}

function ZeroToleranceNotice() {
  return (
    <div className="legal-callout" role="note">
      <p>{legal.zeroTolerance}</p>
    </div>
  );
}

function CommunityRulesList() {
  return (
    <ul>
      {communityRules.map(([label, description]) => (
        <li key={label}>
          <strong>{label}</strong> — {description}.
        </li>
      ))}
    </ul>
  );
}

// Footer for the legal pages: every other legal page, then Home.
function LegalFooter({ current }) {
  const links = [
    ...legalPages.filter((page) => page.key !== current),
    { key: 'home', href: '/', label: 'Home' },
  ];
  return (
    <nav className="mt-12 border-t border-white/10 pt-6 flex flex-wrap gap-x-4 gap-y-2 text-sm text-white/60 justify-center">
      {links.map((link, index) => (
        <span key={link.key} className="flex items-center gap-4">
          {/* Separators only where the links fit on one row; on phones they wrap. */}
          {index > 0 ? <span aria-hidden="true" className="hidden sm:inline">•</span> : null}
          <a href={link.href} className="hover:text-white transition">
            {link.label}
          </a>
        </span>
      ))}
    </nav>
  );
}

// Compact links for the poll page footer and its not-found state. legalOnly
// (the vote page) leaves out Guidelines and Support; Guidelines stays linked in
// the terms sentence under the vote buttons.
function SiteLinks({ className = '', legalOnly = false }) {
  return (
    <nav
      className={`flex flex-wrap items-center justify-center gap-x-4 gap-y-2 text-[12px] font-bold text-white/70 ${className}`}
    >
      <a href="/terms-of-service" className="transition hover:text-white">Terms</a>
      <a href="/privacy-policy" className="transition hover:text-white">Privacy</a>
      {legalOnly ? null : (
        <>
          <a href="/community-guidelines" className="transition hover:text-white">Guidelines</a>
          <a href="/support" className="transition hover:text-white">Support</a>
        </>
      )}
    </nav>
  );
}

function LegalTable({ columns, rows }) {
  return (
    <div className="legal-table">
      <table>
        <thead>
          <tr>
            {columns.map((column) => (
              <th key={column} scope="col">{column}</th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr key={row[0]}>
              {row.map((cell, index) => (
                <td key={index}>{cell}</td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function PrivacyPolicyPage({ previousVersion = false }) {
  return (
    <main className="privacy-shell">
      <section className="privacy-card">
        <div className="privacy-eyebrow">Hamme</div>
        <h1>Privacy Policy</h1>
        <p className="privacy-meta">
          Last updated: {previousVersion ? legal.previousPrivacyLastUpdated : legal.privacyLastUpdated}
        </p>
        {previousVersion && (
          <p>
            <strong>This is a previous version of our Privacy Policy.</strong> The current version is at{' '}
            <a className="legal-link" href="/privacy-policy">www.hamme.app/privacy-policy</a>.
          </p>
        )}
        <p>
          This Privacy Policy explains what information Hamme (“we”, “us”) collects when you use the Hamme mobile app,
          the Hamme response pages on the web, and related services (together, the “Service”), and what we do with it.
        </p>
        <p>
          We are the data controller (data fiduciary) for this information. Contact us at <MailLink email={legal.supportEmail} />.
        </p>
        <p>This policy covers two different groups of people:</p>
        <ul>
          <li>
            <strong>Account holders</strong> — people who install the app and create a Hamme account.
          </li>
          <li>
            <strong>Responders</strong> — people who open someone’s Hamme link and choose a reaction on the web without
            installing the app. <a className="legal-link" href="#web-responders">Section 3</a> is written for you.
          </li>
        </ul>

        <h2>1. Information We Collect From Account Holders</h2>
        <h3>Information you give us when you sign up</h3>
        <ul>
          <li>Your name (as you enter it, displayed to other users)</li>
          <li>
            Your date of birth, used to confirm you meet our minimum age and to apply age-appropriate restrictions
          </li>
          <li>Your profile photo, which you upload</li>
          <li>Optionally, your Instagram and/or Snapchat username, if you choose to add it</li>
        </ul>
        <p>
          We do not ask for your email address, phone number, or postal address at signup. If you email our support
          address, we will have your email address from that message.
        </p>

        <h3>Information generated by your use of the Service</h3>
        <ul>
          <li>Your share link or share code</li>
          <li>Reactions you receive, including the reaction chosen and whether the sender has a Hamme account</li>
          <li>Reactions you send to other users</li>
          <li>Matches, meaning cases where you and another user chose the same reaction</li>
          <li>App activity such as screens opened, features used, cards viewed, and session timestamps</li>
        </ul>

        <h3>Information collected automatically</h3>
        <ul>
          <li>Device and app data: device model, operating system version, app version, language, and time zone</li>
          <li>
            IP address and approximate location derived from it (country or region level; we do not collect GPS
            location)
          </li>
          <li>Log and diagnostic data, including crash reports and error traces</li>
          <li>Identifiers used for install attribution and to link a shared link to the resulting install</li>
        </ul>

        <h3>Purchases</h3>
        <p>
          If you buy a paid feature, Apple or Google processes the payment. We receive confirmation that a purchase or
          subscription is active. We never receive your card number or bank details.
        </p>

        <h3>Notifications</h3>
        <p>If you allow notifications, we store a push token so we can tell you when you have new reactions.</p>

        <h2>2. How We Use This Information</h2>
        <LegalTable
          columns={['Purpose', 'Information used']}
          rows={[
            ['Create and run your account', 'Name, date of birth, photo, handle'],
            ['Show your profile on your share page', 'Name, photo'],
            ['Deliver reactions and detect matches', 'Reactions, share code, account IDs'],
            [
              'Confirm you meet the minimum age and apply age restrictions',
              'Date of birth, age signals from app stores',
            ],
            ['Send you notifications you asked for', 'Push token'],
            [
              'Keep the Service safe: detect abuse, spam, fake accounts, and manipulated reactions',
              'Device data, IP address, activity, reports',
            ],
            [
              'Moderate content, including reviewing profile photos and handling reports',
              'Photo, reports, account data',
            ],
            ['Fix bugs and improve the app', 'Diagnostic and activity data'],
            ['Measure which shared links lead to installs', 'Attribution identifiers, device data'],
            ['Comply with law and enforce our Terms', 'Any of the above, as necessary'],
          ]}
        />
        <p>
          Where the law requires a legal basis, we rely on: performance of our contract with you (running your account
          and delivering reactions), our legitimate interests (safety, abuse prevention, improving the Service), your
          consent (optional handle, notifications, optional analytics where required), and legal obligation.
        </p>
        <p>
          We do not use your information for advertising, and we do not sell or share it for cross-context behavioural
          advertising.
        </p>

        <h2 id="web-responders">3. If You Responded to Someone’s Link Without Installing the App</h2>
        <p>If you opened a Hamme link and chose a reaction on the web, here is exactly what happens.</p>
        <p>
          <strong>What we collect from you:</strong>
        </p>
        <ul>
          <li>The reaction you chose and the link it was given through</li>
          <li>Your IP address, device type, browser type, and the time of your response</li>
          <li>
            A cookie or browser identifier, so the same person cannot repeatedly submit reactions to one link, so the
            person you responded to can block further reactions from you and we can act on reports of abuse, and so
            your response can be connected to your account if you later install the app
          </li>
        </ul>
        <p>
          <strong>What we do with it:</strong> we deliver your reaction to the person whose link you used, and we use
          the technical data to prevent abuse and duplicate submissions and to enforce blocks and bans under our{' '}
          <a className="legal-link" href="/community-guidelines">Community Guidelines</a>.
        </p>
        <p>
          <strong>What the recipient sees:</strong> the reaction you chose, shown without your name, because we do not
          know who you are. If you later install the app and create an account, your name and photo become attached to
          the reaction you already sent, and the recipient will then see who it was from. If you do not want to be
          identified, do not install the app after responding.
        </p>
        <p>
          We do not collect your name, photo, email, or social handle on the web. We do not build an advertising
          profile of you.
        </p>
        <p>
          To have your response and associated technical data deleted, email <MailLink email={legal.supportEmail} /> with
          the approximate date and the link you responded to, or delete your account from inside the app (Settings →
          Delete Account).
        </p>

        <h2>4. What Is Visible to Others</h2>
        <ul>
          <li>
            <strong>Your name and profile photo are public.</strong> They appear on your Hamme share page, which anyone
            with your link can open without an account. Do not upload a photo you would not want seen publicly.
          </li>
          <li>Your date of birth is never shown to other users.</li>
          <li>Your social handle is shown only if you added one, and only where the app indicates.</li>
          <li>
            A reaction you send is not revealed to the recipient unless both of you chose the same reaction. We do not
            tell anyone that you chose a reaction they did not also choose.
          </li>
          <li>Reactions you receive are private to you.</li>
        </ul>

        <h2>5. Who We Share Information With</h2>
        <p>We do not sell your personal information. We share it only as follows.</p>
        <LegalTable
          columns={['Recipient', 'What they receive', 'Why']}
          rows={[
            ['Cloud hosting provider (Vercel, MongoDB Atlas, Cloudinary)', 'All stored data', 'Hosting and databases'],
            [
              'Attribution provider (Google Play Install Referrer)',
              'Device and install identifiers, IP address',
              'Linking a shared link to the resulting install',
            ],
            [
              'Analytics and crash reporting (Firebase)',
              'Device data, activity events, crash logs',
              'Diagnostics and product analytics',
            ],
            ['Push provider (Firebase Cloud Messaging)', 'Push token', 'Sending notifications'],
            ['Moderation or image-scanning provider, if used', 'Profile photos', 'Detecting objectionable content'],
            ['Apple, Google', 'Purchase and subscription status', 'Processing payments'],
            ['Law enforcement or regulators', 'Only what is legally required', 'Legal obligation, safety'],
            ['An acquirer', 'Stored data', 'Merger, acquisition, or asset sale, subject to this policy'],
          ]}
        />
        <p>
          Service providers may process data only on our instructions and may not use it for their own purposes.
        </p>
        {previousVersion ? (
          <p>
            If you share your Hamme link on a social platform, that platform’s own privacy policy governs your post
            there. We do not control it.
          </p>
        ) : (
          <>
            <h3>Sharing to Snapchat and Instagram</h3>
            <p>
              When you choose to share to Snapchat or Instagram, the app hands the image you created (and, where
              supported, your Hamme link) to that app on your device, using Snap’s Creative Kit or Instagram’s sharing
              feature. We only do this when you tap share. Along with the image, Snapchat receives our app’s Snap Kit
              client ID and app name so it can show where the content came from. We do not send Snap any other
              personal data, and we do not receive your Snapchat or Instagram account details, friends list, or any
              other data from those apps.
            </p>
            <p>
              Content you share to Snapchat is handled under the{' '}
              <a className="legal-link" href="https://values.snap.com/privacy/privacy-policy">
                Snap Privacy Policy
              </a>
              , which is incorporated into this policy by reference for that sharing. Once you post, that platform’s
              own privacy policy governs your post there. We do not control it.
            </p>
          </>
        )}

        <h2>6. How Long We Keep Information</h2>
        <LegalTable
          columns={['Data', 'Retention']}
          rows={[
            ['Account data (name, date of birth, photo, handle)', 'Until you delete your account'],
            ['Reactions and matches', 'Until you delete your account, or 12 months, whichever is sooner'],
            ['Web responder data (Section 3)', '90 days'],
            ['Diagnostic and crash logs', '90 days'],
            [
              'Abuse, ban, and moderation records',
              '12 months after account deletion, to stop banned users returning',
            ],
            ['Records we must keep by law', 'As long as the law requires'],
          ]}
        />
        <p>
          After an account is deleted, we delete or irreversibly anonymise the data above within 30 days, except where a
          longer period is listed.
        </p>

        <h2>7. Deleting Your Data</h2>
        <p>
          <strong>In the app:</strong> Settings → Delete Account. This removes your account and the data in Section 6.
        </p>
        <p>
          <strong>Without the app installed:</strong> email <MailLink email={legal.supportEmail} /> from a device or
          address we can verify. We will confirm and act within 30 days.
        </p>
        <p>
          You do not need to reinstall the app to request deletion. Step-by-step instructions are on our{' '}
          <a className="legal-link" href="/delete-account">Delete Account</a> page.
        </p>

        <h2>8. Your Rights</h2>
        <p>
          Depending on where you live, you may have the right to access the information we hold about you, correct it,
          delete it, obtain a portable copy, object to or restrict certain processing, withdraw consent, and not be
          discriminated against for exercising these rights.
        </p>
        <ul>
          <li>
            <strong>India (DPDP Act, 2023):</strong> you may access, correct, and erase your data, nominate another
            person to exercise your rights, and raise a grievance. Our Grievance Officer is reachable at{' '}
            <MailLink email={legal.supportEmail} />. If unresolved, you may complain to the Data Protection Board of
            India.
          </li>
          <li>
            <strong>EU/UK (GDPR):</strong> you may also lodge a complaint with your local supervisory authority.
          </li>
          <li>
            <strong>California and other US states:</strong> you may exercise the rights above by contacting us. We do
            not sell personal information or share it for cross-context behavioural advertising, and we do not offer
            financial incentives for data.
          </li>
        </ul>
        <p>
          To exercise any right, email <MailLink email={legal.supportEmail} />. We will verify your request and respond
          within the period the applicable law allows.
        </p>

        <h2>9. Children and Teenagers</h2>
        <p>
          The Service is for users aged 13 and over. We do not knowingly collect personal information from children
          under 13. If we learn that we have, we delete the account and its data.
        </p>
        <p>
          In some jurisdictions, Apple and Google are required to verify a user’s age and obtain verifiable parental or
          guardian consent before a person under 18 downloads the app or makes a purchase. Where we receive an age
          category or consent signal from an app store, we may use it to confirm eligibility, to limit features, or to
          decline service. We use any such signal only for that purpose and delete it once used, where the law
          requires.
        </p>
        <p>
          If you are a parent or guardian and believe your child has provided information to us, contact{' '}
          <MailLink email={legal.supportEmail} /> and we will review and remove it.
        </p>

        <h2>10. Security</h2>
        <p>
          We protect information using encryption in transit (HTTPS/TLS), access controls limiting who on our side can
          reach production data, encrypted storage provided by our database host, hashing of account credentials, and
          rate limiting to prevent abuse. No system is completely secure, so we cannot guarantee absolute security. If
          a breach affects your personal data, we will notify you and the relevant authorities where the law requires.
        </p>

        <h2>11. International Transfers</h2>
        <p>
          We are based in India, and our users include people outside India. Your information may be stored and
          processed in India, the United States, and other countries where our providers operate, where data
          protection laws may differ from those where you live. Where required, we use appropriate safeguards such as
          standard contractual clauses with our providers.
        </p>

        <h2>12. Changes to This Policy</h2>
        <p>
          We may update this policy. If a change materially affects how we handle your information, we will notify you
          in the app or by a notice on our website at least 14 days before it takes effect. The “Last updated” date
          above always reflects the current version. Continued use after a change takes effect means you accept it.
        </p>

        <h2>13. Contact</h2>
        <p>
          Hamme
          <br />
          Privacy enquiries: <MailLink email={legal.supportEmail} />
          <br />
          Grievance Officer (India): <MailLink email={legal.supportEmail} />
        </p>
        <p>We aim to respond to privacy requests within 30 days.</p>

        <LegalFooter current="privacy" />
      </section>
    </main>
  );
}

// Linked from the Google Play Data safety form, which requires a web page where
// people can ask for their account to be deleted without reinstalling the app.
function DeleteAccountPage() {
  return (
    <main className="privacy-shell">
      <section className="privacy-card">
        <div className="privacy-eyebrow">Hamme</div>
        <h1>Delete Your Hamme Account</h1>
        <p className="privacy-meta">Last updated: {legal.lastUpdated}</p>
        <p>
          You can delete your Hamme account and the data linked to it at any time. Hamme accounts have no password, so
          there are two ways to do it, depending on whether you still have the app.
        </p>

        <h2>1. In the app (fastest)</h2>
        <ol>
          <li>Open Hamme on the phone you signed up with.</li>
          <li>
            Go to <strong>Settings</strong> and tap <strong>Delete Account</strong>.
          </li>
          <li>Confirm. You are signed out and your account is deleted straight away.</li>
        </ol>

        <h2>2. Without the app</h2>
        <p>
          If you uninstalled Hamme or no longer have the phone, you do not need to reinstall it. Email{' '}
          <a className="legal-link" href={deleteAccountMailto}>{legal.supportEmail}</a> with the subject “Delete my
          Hamme account” and include:
        </p>
        <ul>
          <li>Your Hamme username and display name</li>
          <li>Your Instagram or Snapchat handle, if you linked one</li>
        </ul>
        <p>
          We use these details to find your account. If we need to confirm it is yours, we may ask you to message us
          from the linked social handle. We confirm by email and delete the account within 30 days.
        </p>
        <div className="mt-4">
          <a
            href={deleteAccountMailto}
            className="inline-flex items-center gap-2 rounded-xl bg-white px-5 py-3 font-extrabold text-black shadow-md hover:bg-white/95 transition active:scale-95"
          >
            Request deletion by email
          </a>
        </div>

        <h2>3. What is deleted and what is kept</h2>
        <LegalTable
          columns={['Data', 'What happens']}
          rows={[
            ['Name, username, age, and profile photo', 'Deleted'],
            ['Linked Instagram or Snapchat handle', 'Deleted'],
            ['Votes, reactions, and matches', 'Deleted'],
            ['Device ID and push notification token', 'Deleted'],
            [
              'Abuse, ban, and moderation records',
              'Kept for 12 months after deletion, to stop banned users returning',
            ],
            ['Purchase records', 'Kept by Apple or Google under their own policies'],
            ['Records we must keep by law', 'Kept as long as the law requires'],
          ]}
        />
        <p>
          Everything marked “Deleted” is deleted or irreversibly anonymised within 30 days. Deleting your account does
          not cancel a Hamme Pro subscription; cancel it in your Google Play or App Store subscriptions.
        </p>
        <p>
          For more detail, see our <a className="legal-link" href="/privacy-policy">Privacy Policy</a>.
        </p>

        <LegalFooter current="delete-account" />
      </section>
    </main>
  );
}

function SupportPage() {
  const [openFaq, setOpenFaq] = useState(null);

  const faqs = [
    {
      q: "What is Hamme?",
      a: "Hamme is a social app that lets you find out what your friends, crushes, and frenemies really think of you anonymously."
    },
    {
      q: "Is it really anonymous?",
      a: "Yes! All responses sent via your profile link are completely anonymous. We do not share your identity, device details, or IP address with the link owner unless you match. Anonymous votes still have to follow our Community Guidelines, and anyone can report or block an anonymous vote from inside the app."
    },
    {
      q: "How does matching work?",
      a: "If you send a 'Crush' or 'Friend' reaction to someone, and they send the same reaction back to you, it's a match! You'll be notified inside the mobile app to reveal each other's identity."
    },
    {
      q: "How do I reveal who voted?",
      a: "You can use the Reveal option in the mobile app to get clues or unlock the identity of your anonymous responses."
    },
    {
      q: "Can I delete my account and data?",
      a: "Yes. In the app, go to Settings and tap Delete Account. If you no longer have the app, email support@hamme.app with your username. See www.hamme.app/delete-account for the full steps and what is deleted."
    },
    {
      q: "I purchased Pro but it's not showing up. What should I do?",
      a: "Please make sure you are signed in with the same Apple ID or Google Play Account used for the purchase. Open the Pro subscription screen in the app and tap 'Restore Purchases'."
    },
    {
      q: "How do I report abusive behavior?",
      a: "Tap the flag icon on any vote or match in the app to report it, hide it, or block the person. This works for anonymous votes too. You can also email support@hamme.app with the subject \"Report abuse\". We review every report within 24 hours; content that breaks our Community Guidelines is removed and the user responsible is banned from Hamme."
    },
    {
      q: "How can I share my link?",
      a: "Copy your unique share link from the app's home screen and paste it into your Instagram bio, Snapchat story (using the link sticker), or send it directly to your friends!"
    }
  ];

  return (
    <main className="privacy-shell">
      <section className="privacy-card">
        <div className="privacy-eyebrow">Hamme</div>
        <h1>Support Center</h1>
        <p className="privacy-meta">How can we help you today?</p>

        <div className="my-8 rounded-2xl border border-white/10 bg-white/5 p-6">
          <h2 className="!mt-0 text-xl font-bold text-pink-300">1. Contact Us</h2>
          <p className="mt-2 text-white/90">
            Have questions, feedback, or need help with your account? Get in touch with our team:
          </p>
          <div className="mt-4">
            <a 
              href="mailto:support@hamme.app" 
              className="inline-flex items-center gap-2 rounded-xl bg-white px-5 py-3 font-extrabold text-black shadow-md hover:bg-white/95 transition active:scale-95"
            >
              <svg className="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth="2" d="M3 8l7.89 5.26a2 2 0 002.22 0L21 8M5 19h14a2 2 0 002-2V7a2 2 0 00-2-2H5a2 2 0 00-2 2v10a2 2 0 002 2z" />
              </svg>
              Email Support: support@hamme.app
            </a>
          </div>
        </div>

        <div id="report-abuse" className="my-8 rounded-2xl border border-pink-300/30 bg-pink-300/[0.06] p-6">
          <h2 className="!mt-0 text-xl font-bold text-pink-300">2. Report Abuse</h2>
          <p className="mt-2">
            Seen a vote, match, or profile that breaks our{' '}
            <a className="legal-link" href="/community-guidelines">Community Guidelines</a>? Report it:
          </p>
          <ul className="mt-3">
            <li>
              <strong>In the app:</strong> tap the flag icon on any vote or match to <strong>report</strong> it,{' '}
              <strong>hide</strong> it, or <strong>block</strong> the person. This works for anonymous votes too.
              Reported and hidden content disappears from your feed straight away, and people you block can no longer
              vote for you or match with you.
            </li>
            <li>
              <strong>By email:</strong> write to{' '}
              <a className="legal-link" href={reportAbuseMailto}>{legal.supportEmail}</a> with the subject “Report
              abuse”. Include the username or Hamme link and tell us what happened.
            </li>
          </ul>
          <div className="mt-4">
            <a
              href={reportAbuseMailto}
              className="inline-flex items-center gap-2 rounded-xl bg-white px-5 py-3 font-extrabold text-black shadow-md hover:bg-white/95 transition active:scale-95"
            >
              <svg className="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden="true">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth="2" d="M3 21V4m0 0h13l-2 4 2 4H3" />
              </svg>
              Report abuse by email
            </a>
          </div>
          <p className="mt-4">
            We review every report within 24 hours. Content that breaks the rules is removed and the user responsible is
            banned from Hamme.
          </p>
          <p>
            <strong>If someone is in immediate danger, contact your local emergency services.</strong>
          </p>
        </div>

        <h2 className="text-xl font-bold text-pink-300">3. Frequently Asked Questions</h2>
        <div className="mt-4 flex flex-col gap-3">
          {faqs.map((faq, index) => {
            const isOpen = openFaq === index;
            return (
              <div 
                key={index} 
                className="overflow-hidden rounded-xl border border-white/10 bg-white/[0.02]"
              >
                <button
                  onClick={() => setOpenFaq(isOpen ? null : index)}
                  className="flex w-full items-center justify-between px-5 py-4 text-left font-bold text-white hover:bg-white/5 transition"
                >
                  <span>{faq.q}</span>
                  <svg 
                    className={`h-5 w-5 text-white/60 transition-transform duration-200 ${isOpen ? 'rotate-180' : ''}`} 
                    fill="none" 
                    stroke="currentColor" 
                    viewBox="0 0 24 24"
                  >
                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth="2" d="M19 9l-7 7-7-7" />
                  </svg>
                </button>
                {isOpen && (
                  <div className="border-t border-white/5 px-5 py-4 text-white/80 leading-relaxed">
                    {faq.a}
                  </div>
                )}
              </div>
            );
          })}
        </div>

        <LegalFooter current="support" />
      </section>
    </main>
  );
}

function TermsOfServicePage() {
  return (
    <main className="privacy-shell">
      <section className="privacy-card">
        <div className="privacy-eyebrow">Hamme</div>
        <h1>Terms of Service</h1>
        <p className="privacy-meta">Last updated: {legal.lastUpdated}</p>
        <p>
          These Terms of Service (“Terms”) are a binding agreement between you and Hamme (“we”, “us”, “our”). They
          govern your use of the Hamme mobile application, the Hamme website and response pages, and all related
          services (together, the “Service”).
        </p>
        <p>
          By downloading the app, creating an account, responding on a Hamme link, or otherwise using the Service, you
          agree to these Terms, including our Community Guidelines at{' '}
          <a className="legal-link" href="/community-guidelines">www.hamme.app/community-guidelines</a>, and to our
          Privacy Policy at <a className="legal-link" href="/privacy-policy">www.hamme.app/privacy-policy</a>. If you do
          not agree, do not use the Service.
        </p>

        <h2>1. What Hamme Is</h2>
        <p>
          Hamme lets you share a link to your social media. People who open that link choose one of a small set of fixed
          reactions describing how they see you. You then see those reactions as cards in the app and choose a fixed
          reaction in return. Where both people choose the same reaction, we tell you both that you matched.
        </p>
        <p>
          The Service does not include free-text messaging. Participants cannot write, send, or transmit custom text,
          images, audio, video, or links to you through the Service. The only input a participant can give is a
          selection from the fixed options we provide.
        </p>
        <p>
          Some reactions appear without a sender name, because the person who sent them responded on the web and has not
          created a Hamme account. A name is attached only when that person creates an account and we can identify them.
          We describe this more fully in our <a className="legal-link" href="/privacy-policy">Privacy Policy</a>.
        </p>

        <h2 id="community-guidelines">2. Community Guidelines and Zero Tolerance</h2>
        <ZeroToleranceNotice />
        <p>
          The following are not allowed anywhere on the Service, whether in the app or on the web, and whether or not
          you have an account:
        </p>
        <CommunityRulesList />
        <p>
          These rules apply to everything you add to the Service, including your name, username, profile photo, and
          linked Instagram or Snapchat handles, and to the votes you send. Anonymous votes are no exception.
        </p>
        <p>
          <strong>Hide, report, and block.</strong> You can hide, report, or block any vote, match, or user from within
          the app, including anonymous votes. Hidden and reported content is removed from your feed immediately, and a
          user or anonymous voter you block can no longer vote for you, respond to you, or match with you. Section 6
          explains how.
        </p>
        <p>
          <strong>Every report is reviewed within 24 hours.</strong> Content that breaks these rules is removed, and the
          user responsible is banned from Hamme.
        </p>
        <p>
          Our <a className="legal-link" href="/community-guidelines">Community Guidelines</a> explain these rules in
          more detail and form part of these Terms.
        </p>

        <h2>3. Eligibility and Age Requirements</h2>
        <p>
          You must be at least 13 years old to use the Service. The Service is not directed to children under 13, and we
          do not knowingly permit them to create accounts or submit reactions.
        </p>
        <p>
          If you are between 13 and 17, you may use the Service only where your parent or legal guardian permits it, and
          only where applicable law allows. In certain jurisdictions, app store operators such as Apple and Google are
          required to verify your age and obtain verifiable parental or guardian consent before you download the app or
          make a purchase. Where we receive an age category or consent signal from an app store, we may rely on it,
          restrict features, or decline to provide the Service to you.
        </p>
        <p>
          By using the Service you represent that you meet the age requirement, that any consent required for your use
          has been given, and that you have the legal capacity to enter into these Terms.
        </p>
        <p>
          We may terminate any account we believe belongs to a person below the minimum age, or to a minor without the
          required consent.
        </p>

        <h2>4. Your Account</h2>
        <p>
          You are responsible for the information you provide, for keeping access to your account secure, and for
          everything that happens under your account. Tell us at <MailLink email={legal.supportEmail} /> immediately if
          you believe your account has been accessed without your permission.
        </p>
        <p>
          You must provide accurate information. You must not create an account impersonating another person, create an
          account on someone else’s behalf without authority, or operate more than one account to evade a suspension or
          ban or to manipulate reactions.
        </p>

        <h2>5. Prohibited Conduct</h2>
        <p>In addition to the Community Guidelines in Section 2, you must not use the Service to:</p>
        <ul>
          <li>harass, bully, abuse, stalk, threaten, intimidate, defame, or degrade any person;</li>
          <li>send votes to bully, harass, or target anyone, or encourage others to do so;</li>
          <li>
            use a name, username, or linked social handle that is sexual, violent, hateful, harassing, or otherwise
            objectionable, or that belongs to someone else;
          </li>
          <li>
            upload a profile photo that is not of you, that shows a person who has not consented, that shows a minor
            inappropriately, or that is sexual, violent, hateful, or otherwise objectionable;
          </li>
          <li>impersonate any person or misrepresent your identity or affiliation;</li>
          <li>promote, encourage, or glorify self-harm or suicide;</li>
          <li>share another person’s private information without their permission;</li>
          <li>
            solicit, share, or attempt to obtain sexual content, or use the Service for any sexual purpose involving a
            minor;
          </li>
          <li>artificially inflate, manipulate, automate, or purchase reactions, matches, or installs;</li>
          <li>
            scrape, crawl, reverse engineer, decompile, or attempt to extract source code or user data from the Service;
          </li>
          <li>interfere with, overload, or attempt to compromise the security or integrity of the Service;</li>
          <li>use the Service for any unlawful purpose or in violation of any applicable law.</li>
        </ul>
        <p>
          We have zero tolerance for objectionable content and abusive users. Content that breaches Section 2 or this
          section is removed, and the user responsible is banned from Hamme without notice and without refund.
        </p>

        <h2>6. Reporting, Blocking, and Moderation</h2>
        <p>
          In the app, tap the flag icon on any vote or match, including an anonymous vote, to hide it, report it, or
          block the person who sent it:
        </p>
        <ul>
          <li>
            <strong>Hide</strong> removes it from your feed immediately.
          </li>
          <li>
            <strong>Report</strong> removes it from your feed immediately and sends it to our moderation team with the
            reason you choose.
          </li>
          <li>
            <strong>Block</strong> stops that user, or that anonymous voter, from voting for you, responding to you, or
            matching with you.
          </li>
        </ul>
        <p>
          If you are voting on a Hamme link on the web, you can report that profile with the “Report this profile” link
          on the page. You can also report abuse at any time by emailing <MailLink email={legal.supportEmail} /> with the
          subject “Report abuse”.
        </p>
        <p>
          We review every report within 24 hours. If the content breaks these Terms or our Community Guidelines, we
          remove it and ban the user responsible; where a vote was sent anonymously from the web, we stop the browser
          that sent it from voting on Hamme again. We may also report the matter to law enforcement.
        </p>
        <p>
          We use automated filters to block objectionable names, usernames, and social handles, and we may use
          automated tools and manual review to detect other prohibited content, including profile photos, before or
          after it is visible to others. We are not obliged to monitor all activity, but where we become aware of
          content or conduct that breaches these Terms, we will take appropriate action.
        </p>

        <h2>7. Your Content and the Licence You Give Us</h2>
        <p>
          “Your Content” means the information you submit to the Service, including your name, date of birth, profile
          photo, social media handle, and the reactions you select.
        </p>
        <p>
          You keep ownership of Your Content. You grant us a worldwide, non-exclusive, royalty-free, sublicensable
          licence to host, store, reproduce, adapt for display, and transmit Your Content solely to operate, provide,
          secure, and improve the Service. This licence ends when you delete the content or your account, except where
          we must retain it under Section 13 or applicable law, and except for copies already shared with other users.
        </p>
        <p>
          You represent that you have the rights necessary to grant this licence, and that Your Content does not infringe
          anyone’s rights or breach any law.
        </p>

        <h2>8. Our Intellectual Property</h2>
        <p>
          The Service, including the Hamme name, logo, app design, interface, features, reaction mechanics, and all
          software, is owned by us or our licensors and protected by intellectual property laws. These Terms grant you a
          limited, personal, non-exclusive, non-transferable, revocable licence to use the Service for your own personal,
          non-commercial use. No other rights are granted.
        </p>

        <h2>9. Intellectual Property Complaints</h2>
        <p>
          If you believe content on the Service infringes your intellectual property rights, contact{' '}
          <MailLink email={legal.supportEmail} /> with a description of the work, the location of the allegedly
          infringing content, your contact details, and a statement that you believe in good faith that the use is
          unauthorised. We will investigate and may remove content and terminate repeat infringers.
        </p>

        <h2>10. Third-Party Services</h2>
        <p>
          The Service works with third parties, including the Apple App Store, Google Play, social platforms such as
          Instagram and Snapchat, and attribution and analytics providers. Sharing a Hamme link to a social platform is
          subject to that platform’s own terms, and we do not control how that platform handles your post or your data.
          We are not responsible for third-party services, and their availability or changes to their APIs may affect
          the Service.
        </p>

        <h2>11. Purchases and Subscriptions</h2>
        <p>
          We may offer paid features. Prices are shown before purchase. Purchases and subscriptions are processed by the
          Apple App Store or Google Play and are governed by that store’s terms and refund policies. Subscriptions renew
          automatically unless cancelled through your store account before the renewal date. We do not process payments
          and cannot issue refunds directly; refund requests must go to Apple or Google. To the extent permitted by law,
          purchased virtual features are licensed, not sold, and have no cash value.
        </p>

        <h2>12. Changes to the Service</h2>
        <p>
          We may add, change, suspend, or discontinue any part of the Service, including removing features or changing
          how reactions and matches work. Where a change materially reduces what you have paid for, we will give
          reasonable notice or a pro-rated refund where required by law.
        </p>

        <h2>13. Deletion, Suspension, and Termination</h2>
        <p>
          You can delete your account at any time from the app’s settings. You can also request deletion, without
          reinstalling the app, by emailing <MailLink email={legal.supportEmail} /> from your registered address.
        </p>
        <p>
          When you delete your account, we delete or anonymise your personal data as described in the{' '}
          <a className="legal-link" href="/privacy-policy">Privacy Policy</a>. We may retain limited records where we
          are required to by law, or where necessary to resolve disputes, enforce these Terms, prevent fraud, or protect
          other users’ safety.
        </p>
        <p>
          We may suspend or terminate your access if you breach these Terms, if we are required to by law, or if we
          reasonably believe your use poses a risk to other users or to us. Where practical and lawful, we will tell you
          why.
        </p>
        <p>
          If you break the Community Guidelines in Section 2, we will remove the content and ban you from Hamme. A banned
          user may not create a new account or otherwise use the Service, and we may block the devices and browsers
          used to break the rules.
        </p>

        <h2>14. Disclaimers</h2>
        <p>
          The Service is provided “as is” and “as available”. To the fullest extent permitted by law, we disclaim all
          warranties, express or implied, including merchantability, fitness for a particular purpose, and
          non-infringement. We do not warrant that the Service will be uninterrupted, error-free, or secure, or that
          reactions you receive are accurate, sincere, or from any particular person.
        </p>
        <p>
          Nothing in these Terms excludes or limits any warranty or right that cannot be excluded or limited under
          applicable law, including consumer protection law.
        </p>

        <h2>15. Limitation of Liability</h2>
        <p>
          To the fullest extent permitted by law, we will not be liable for any indirect, incidental, special,
          consequential, punitive, or exemplary damages, or for loss of profits, goodwill, data, or reputation, arising
          from or relating to your use of the Service.
        </p>
        <p>
          To the fullest extent permitted by law, our total aggregate liability for all claims relating to the Service
          will not exceed the greater of (a) the amount you paid us in the twelve months before the claim arose, or (b)
          INR 5,000.
        </p>
        <p>
          These limits do not apply to liability that cannot be limited under applicable law, including for death or
          personal injury caused by negligence, fraud, or wilful misconduct.
        </p>

        <h2>16. Indemnity</h2>
        <p>
          To the extent permitted by law, you agree to indemnify and hold us harmless from claims, damages, losses, and
          reasonable legal costs arising from Your Content, your breach of these Terms, or your unlawful use of the
          Service.
        </p>

        <h2>17. Governing Law and Disputes</h2>
        <p>
          These Terms are governed by the laws of India, without regard to conflict-of-laws rules. Any dispute will be
          subject to the exclusive jurisdiction of the courts of India.
        </p>
        <p>
          If you are a consumer resident elsewhere, nothing in this section deprives you of the protection of mandatory
          consumer laws of your country of residence, or of the right to bring proceedings in your local courts where
          applicable law gives you that right.
        </p>

        <h2>18. Changes to These Terms</h2>
        <p>
          We may update these Terms. If a change is material, we will give notice in the app or by email at least 14
          days before it takes effect, unless a shorter period is required by law or necessary for security or legal
          reasons. Continued use after a change takes effect means you accept the updated Terms. The “Last updated” date
          above always reflects the current version.
        </p>

        <h2>19. General</h2>
        <p>
          These Terms, together with the Community Guidelines and the Privacy Policy, are the entire agreement between us
          regarding the Service. If
          any provision is found unenforceable, the rest remains in force and the unenforceable part will be limited to
          the minimum extent necessary. Our failure to enforce a provision is not a waiver of it. You may not assign these
          Terms; we may assign them in connection with a merger, acquisition, or sale of assets, on notice to you.
        </p>

        <h2>20. Contact</h2>
        <p>
          Hamme
          <br />
          Email: <MailLink email={legal.supportEmail} />
        </p>
        <p>
          We aim to respond to all enquiries within 5 business days. We review every report of objectionable content or
          abusive users within 24 hours.
        </p>

        <LegalFooter current="terms" />
      </section>
    </main>
  );
}

function CommunityGuidelinesPage() {
  return (
    <main className="privacy-shell">
      <section className="privacy-card">
        <div className="privacy-eyebrow">Hamme</div>
        <h1>Community Guidelines</h1>
        <p className="privacy-meta">Last updated: {legal.lastUpdated}</p>
        <p>
          Hamme is a fun way to find out how people see you, and it only works if everyone feels safe. These guidelines
          apply to everyone who uses Hamme, in the app or on the web, with or without an account. They are part of our{' '}
          <a className="legal-link" href="/terms-of-service">Terms of Service</a>.
        </p>

        <ZeroToleranceNotice />

        <h2>1. What’s Not Allowed</h2>
        <p>The following are not allowed anywhere on Hamme:</p>
        <CommunityRulesList />
        <p>
          These rules cover everything you put on Hamme: your name, username, profile photo, and linked Instagram or
          Snapchat handles, as well as the votes you send. Anonymous votes are no exception.
        </p>

        <h2>2. You Must Be 13 or Older</h2>
        <p>
          Hamme is only for people aged 13 and over. If you think someone on Hamme is under 13, report them in the app
          and choose “User may be under 13”, or email us.
        </p>

        <h2>3. Hide, Report, or Block</h2>
        <p>You decide what you see. In the app, tap the flag icon on any vote or match to:</p>
        <ul>
          <li>
            <strong>Hide</strong> it: it disappears from your feed straight away.
          </li>
          <li>
            <strong>Report</strong> it: it disappears from your feed straight away and goes to our moderation team with
            the reason you choose.
          </li>
          <li>
            <strong>Block</strong> the person: they can no longer vote for you, respond to you, or match with you.
          </li>
        </ul>
        <p>
          This works for anonymous votes too. Blocking an anonymous vote also stops the person who sent it from voting
          for you again.
        </p>
        <p>
          Voting on someone’s Hamme link in your browser? Use “Report this profile” at the bottom of the page. You can
          also report anything by emailing <a className="legal-link" href={reportAbuseMailto}>{legal.supportEmail}</a>{' '}
          with the subject “Report abuse”. Tell us the username or Hamme link and what happened.
        </p>

        <h2>4. What Happens After You Report</h2>
        <ul>
          <li>We review every report within 24 hours.</li>
          <li>
            If the content breaks these guidelines, we remove it and ban the user responsible from Hamme. Banned users
            may not create a new account.
          </li>
          <li>If an anonymous web voter breaks the rules, we stop their browser from voting on Hamme again.</li>
          <li>We never tell the person you reported who reported them.</li>
          <li>Where the law requires it, or someone may be at risk, we may share information with law enforcement.</li>
        </ul>

        <h2>5. If Someone Is in Danger</h2>
        <p>
          <strong>If someone is in immediate danger, contact your local emergency services.</strong> Then report the
          account to us so we can act on it.
        </p>
        <p>
          If you are going through a hard time or thinking about hurting yourself, please talk to someone you trust or
          contact a local crisis helpline.
        </p>

        <h2>6. Contact Us</h2>
        <p>
          Questions about these guidelines, or something to report? Email <MailLink email={legal.supportEmail} />.
        </p>

        <LegalFooter current="guidelines" />
      </section>
    </main>
  );
}

function QuestionScreen({ onAnswer, profileImage, profileName, submittingType, submitError, voteBlocked, votingPaused }) {
  const votingDisabled = !!submittingType || voteBlocked || votingPaused;
  return (
    <>
      <div className="flex w-full flex-col items-center px-6">
        <div className="flex w-full flex-col items-center drop-shadow-[0_4px_4px_rgba(0,0,0,0.25)]">
          <div className="relative z-10 h-[100px] w-[100px] overflow-hidden rounded-full border-[5px] border-white bg-[#d8b09f]">
            <img
              src={profileImage}
              alt="Profile"
              className="h-full w-full object-cover"
            />
          </div>

          {/* Overlaps the avatar's white border so the two whites merge into one shape */}
          <div className="relative -mt-[5px] flex min-h-[36px] w-full items-center justify-center rounded-xl bg-white px-2 text-[18px] font-extrabold leading-[25px] text-black">
            {/* Concave fillets where the avatar meets the bar */}
            <span
              aria-hidden="true"
              className="pointer-events-none absolute -top-[8px] h-[8px] w-[8px] [background:radial-gradient(circle_at_top_left,transparent_8px,#fff_8.5px)]"
              style={{ left: 'calc(50% - 30px)' }}
            />
            <span
              aria-hidden="true"
              className="pointer-events-none absolute -top-[8px] h-[8px] w-[8px] [background:radial-gradient(circle_at_top_right,transparent_8px,#fff_8.5px)]"
              style={{ right: 'calc(50% - 30px)' }}
            />
            What do you think of me?
          </div>
        </div>

        <p className="mt-2 flex h-[19px] items-center justify-center gap-1 text-[14px] font-semibold leading-[19px] text-[#eae7e7]">
          <img src={monkeyEmoji} alt="" className="h-4 w-4 object-contain" /> send anonymously
        </p>

        <div className="mt-2 flex w-[260px] max-w-full flex-col gap-[8px]">
          <button onClick={() => onAnswer('friend')} disabled={votingDisabled} className="flex h-[48px] items-center justify-center gap-0.5 rounded-2xl bg-[linear-gradient(90deg,#00ccfe,#005efa)] text-[18px] font-extrabold shadow-[0_2px_4px_rgba(0,0,0,0.25)] transition active:translate-y-1 disabled:opacity-60">
            <img src={friendEmoji} alt="" className="h-[22px] w-[22px] object-contain" /> Friend
          </button>
          <button onClick={() => onAnswer('crush')} disabled={votingDisabled} className="flex h-[48px] items-center justify-center gap-0.5 rounded-2xl bg-[linear-gradient(90deg,#ce58e6,#fe3b9d)] text-[18px] font-extrabold shadow-[0_2px_4px_rgba(0,0,0,0.25)] transition active:translate-y-1 disabled:opacity-60">
           <img src={crushEmoji} alt="" className="h-[22px] w-[22px] object-contain" /> Crush
          </button>
          <button onClick={() => onAnswer('frenemy')} disabled={votingDisabled} className="flex h-[48px] items-center justify-center gap-0.5 rounded-2xl bg-[linear-gradient(90deg,#bbaded,#50528d)] text-[18px] font-extrabold shadow-[0_2px_4px_rgba(0,0,0,0.25)] transition active:translate-y-1 disabled:opacity-60">
            <img src={frenemyEmoji} alt="" className="h-[22px] w-[22px] object-contain" /> Frenemy
          </button>
          {submitError ? (
            <p
              role="alert"
              className={
                voteBlocked
                  ? 'mt-1 rounded-xl bg-black/20 px-3 py-2 text-[14px] font-bold text-white'
                  : 'text-xs text-red-200'
              }
            >
              {submitError}
            </p>
          ) : null}
          <p className="mt-1 break-words text-[11px] font-semibold leading-[14px] text-white/80">
            {senderHintNotice.replace('{name}', profileName)}
          </p>
        </div>

      </div>
      {/* App Review 1.2: anonymous voters must agree to the terms before posting. */}
      <p className="mt-1 max-w-[320px] text-[11px] font-medium leading-[14px] text-white/75">
        By voting, you agree to our{' '}
        <a href="/terms-of-service" className="font-bold text-white underline underline-offset-2">Terms</a> and{' '}
        <a href="/community-guidelines" className="font-bold text-white underline underline-offset-2">
          Community Guidelines
        </a>
        . We have zero tolerance for objectionable content or abusive users.
      </p>
    </>
  );
}

function RevealScreen({
  secondsLeft,
  isExpired: isLinkExpired,
  profileName,
  profileImage,
  isMatch,
  pendingToken,
  shareCode,
  selectedType,
}) {
  const storeRedirectTimer = useRef(null);
  // The pending token the Reveal "touch" was already sent for (see handleReveal).
  const touchedToken = useRef(null);
  // Reveal can be tapped before the server accepts the vote. If the vote is
  // then rejected (e.g. 403 VOTE_BLOCKED) this screen unmounts; don't carry on
  // to the app store for a vote that was never recorded.
  useEffect(() => () => clearTimeout(storeRedirectTimer.current), []);
  // Display-only countdown: show displayTtlSeconds even though the real TTL
  // (VITE_PENDING_TTL_SECONDS) is longer. When the displayed countdown hits 0 the screen behaves as expired.
  const displaySeconds = Math.max(secondsLeft - (pendingTtlSeconds - displayTtlSeconds), 0);
  const isExpired = isLinkExpired || displaySeconds === 0;

  const handleReveal = async () => {
    if (!pendingToken && !shareCode) return;

    if (pendingToken && touchedToken.current !== pendingToken) {
      // Once per token: a repeat tap (common when the deep link does nothing
      // visible, e.g. iOS without the app) would only extend the same pending
      // vote again. Still sent right away, even while the vote request is in
      // flight: the server waits briefly for a token that is still being written.
      touchedToken.current = pendingToken;
      // Fire-and-forget: waiting for this round trip delayed opening the app.
      // keepalive lets the request finish even as the page navigates away.
      fetch(`${apiBaseUrl}/interactions/pending/${pendingToken}/touch`, {
        method: 'POST',
        keepalive: true,
      }).catch(() => {});
    }

    const userAgent = navigator.userAgent || navigator.vendor || window.opera;
    const isAndroid = /android/i.test(userAgent);
    const isIOS = /iPad|iPhone|iPod/.test(userAgent) && !window.MSStream;

    const deepLink = buildDeepLink({ shareCode, type: selectedType, token: pendingToken });

    const referrerParams = new URLSearchParams();
    if (pendingToken) referrerParams.set('hamme_token', pendingToken);
    if (shareCode) referrerParams.set('hamme_code', shareCode);
    if (selectedType) referrerParams.set('hamme_type', selectedType);

    const playStoreUrl = `https://play.google.com/store/apps/details?id=com.hamme.app&referrer=${encodeURIComponent(referrerParams.toString())}`;
    const appStoreUrl = import.meta.env.VITE_APP_STORE_URL ?? '';

    // On Android, one intent:// URL opens the app if installed, otherwise the
    // Play Store *app* with market_referrer passed on as the install referrer.
    // Navigating to play.google.com from the timer below is no longer a user
    // gesture, so Chrome just loads the store web page instead.
    const androidIntentUrl =
      `intent://${deepLink.slice('hamme://'.length)}` +
      `#Intent;scheme=hamme;package=com.hamme.app;` +
      `S.market_referrer=${encodeURIComponent(referrerParams.toString())};end`;

    window.location.href = isAndroid ? androidIntentUrl : deepLink;

    console.info('[Web] deep link triggered', { deepLink });

    clearTimeout(storeRedirectTimer.current);
    storeRedirectTimer.current = setTimeout(() => {
      if (document.visibilityState === 'visible') {
        if (isAndroid) {
          window.location.href = playStoreUrl;
        } else if (isIOS && appStoreUrl) {
          window.location.href = appStoreUrl;
        }
      }
    }, 2500);
  };

  return (
    <div className="w-full">
      <div className="mx-auto flex h-[24px] w-[94px] items-center justify-center rounded-full border border-white/80 bg-white/10 text-[18px] font-extrabold">
        <span className="relative mr-[7px] h-[19px] w-[19px] shrink-0 overflow-hidden">
          <img
            src="/tic.png"
            alt=""
            className="absolute left-1/2 top-1/2 h-[48px] w-[48px] max-w-none -translate-x-1/2 -translate-y-1/2"
          />
        </span>
        Sent!
      </div>

      {/* Always takes its line, so a match arriving late doesn't move the page. */}
      <div className="mt-[18px] h-[15px] text-[11px] font-medium leading-[15px] text-white/70">
        {isMatch ? "It's a match!" : null}
      </div>
      <div className="mt-[40px] flex h-[40px] items-center justify-center text-[14px] font-semibold leading-[40px] text-[#d7d7d7]">Now the question is -</div>
      <h1 className="mx-auto mt-[-6px] max-w-[296px] text-[32px] font-extrabold leading-[44px]">
        <span className="block">What does</span>
        <span className="flex min-h-[44px] items-center justify-center gap-2">
          <span className="sent-photo inline-flex h-[40px] w-[40px] shrink-0 overflow-hidden rounded-full border-2 border-white bg-[#d8b09f]">
            <img src={profileImage} alt={profileName} className="h-full w-full object-cover" />
          </span>
          <span className="min-w-0 [overflow-wrap:anywhere]">{profileName}</span>
        </span>
        <span className="block">think of you?</span>
      </h1>

      <div className="mt-[31px] px-4">
        <div className="flex h-[44px] items-center justify-between font-extrabold leading-[44px] text-white/60">
          <span className={`text-[10px] ${isExpired ? 'text-[#ff5757]' : ''}`}>{isExpired ? 'LINK EXPIRED' : 'LINK EXPIRES IN'}</span>
          <span className={`text-[12px] ${isExpired ? 'text-[#ff5757]' : displaySeconds <= 20 ? 'text-[#ff4545]' : 'text-white'}`}>{String(displaySeconds).padStart(2, '0')}s</span>
        </div>
        <div className="mt-[-10px] h-[3px] overflow-hidden rounded-full bg-white/35">
          <div
            className={`h-full rounded-full ${displaySeconds <= 20 ? 'bg-[#ff4545]' : 'bg-white'}`}
            style={{ width: `${(displaySeconds / displayTtlSeconds) * 100}%` }}
          />
        </div>
      </div>

      <button
        onClick={handleReveal}
        disabled={isExpired}
        className="reveal-button relative isolate mt-[12px] flex h-[56px] w-full items-center justify-center overflow-visible rounded-[33px] bg-white text-[20px] font-extrabold text-[#be01d1] transition active:translate-y-1 disabled:cursor-not-allowed disabled:opacity-40 disabled:active:translate-y-0"
      >
        <span
          className="pointer-events-none absolute flex -translate-x-1/2 items-center gap-1 whitespace-nowrap"
          style={{ left: 'calc(50% - 10px)' }}
        >
          <img src={eyesEmoji} alt="" className="h-5 w-5 object-contain" />
          <span>Reveal</span>
        </span>
        <img
          src={revealArrowRight}
          alt=""
          aria-hidden="true"
          className="pointer-events-none absolute right-6 h-5 w-5"
        />
      </button>

    </div>
  );
}

// Shown for a paused link: no profile and no vote buttons.
function LinkExpiredScreen() {
  return (
    <main className="public-poll-screen min-h-[100dvh] overflow-x-hidden bg-[linear-gradient(180deg,#9e6efe_0%,#7737fd_100%)] text-white">
      <section className="mx-auto flex min-h-[100dvh] w-full max-w-[360px] flex-col items-center px-4 pb-6 text-center">
        <div className="flex flex-1 flex-col items-center justify-center gap-5">
          <h1 className="m-0 leading-none">
            <img src="/weblogohome.png" alt="Hamme" width={160} height={60} className="h-[60px] w-[160px] object-contain" />
          </h1>
          <div className="flex flex-col items-center gap-2">
            <h2 className="text-[24px] font-black leading-tight">This link has expired</h2>
            <p className="max-w-[260px] text-[15px] font-medium text-white/70">
              It isn&apos;t taking reactions right now. Ask your friend for a new link.
            </p>
          </div>
        </div>
        <footer className="flex flex-col items-center">
          <p className="poll-tagline text-[12px] font-extrabold leading-[15px]">play games &amp; meet people</p>
          <SiteLinks className="mt-6" />
        </footer>
      </section>
    </main>
  );
}

function AlreadyVotedScreen({ profileName, profileImage }) {
  return (
    <div className="w-full">
      <div className="mx-auto flex h-[25px] w-[96px] items-center justify-center rounded-full border border-white/80 bg-white/10 text-[18px] font-extrabold">
        <span className="relative mr-[7px] h-[19px] w-[19px] shrink-0 overflow-hidden">
          <img
            src="/tic.png"
            alt=""
            className="absolute left-1/2 top-1/2 h-[48px] w-[48px] max-w-none -translate-x-1/2 -translate-y-1/2"
          />
        </span>
        Sent!
      </div>
      <div className="mt-[40px] flex flex-col items-center gap-3">
        <div className="relative z-10 h-[80px] w-[80px] overflow-hidden rounded-full border-[4px] border-white bg-[#d8b09f] shadow-[0_7px_14px_rgba(0,0,0,0.22)]">
          <img src={profileImage} alt="Profile" className="h-full w-full object-cover" />
        </div>
        <h2 className="text-[24px] font-black leading-tight">You already voted!</h2>
        <p className="max-w-[260px] text-[15px] font-medium text-white/70">
          You already sent your reaction to <strong>{profileName}</strong>. You can vote for them again after 24 hours.
        </p>
      </div>
    </div>
  );
}

export default App;
