const userService = require('../services/userService');
const appConfigService = require('../services/appConfigService');
const moderationService = require('../services/moderationService');
const reportService = require('../services/reportService');
const adminAuthService = require('../services/adminAuthService');
const adminStatsService = require('../services/adminStatsService');
const auditService = require('../services/auditService');
const billingService = require('../services/billingService');
const revenueService = require('../services/revenueService');
const reminderService = require('../services/reminderService');
const notificationTextService = require('../services/notificationTextService');
const pushService = require('../services/pushService');
const ApiError = require('../utils/ApiError');
const User = require('../models/User');
const { normalizeInstagramLink } = require('../utils/instagramLink');
const { hasValidAdminKey } = require('../middleware/adminMiddleware');

function whoLabel(user) {
  if (!user) return 'a user';
  if (user.username) return `@${user.username}`;
  return user.name || user.email || user.id;
}

// ── Sign-in ─────────────────────────────────────────────────────────────────

async function authStatus(req, res) {
  return res.status(200).json({ needsBootstrap: await adminAuthService.needsBootstrap() });
}

async function login(req, res) {
  try {
    const session = await adminAuthService.login(req.body.email, req.body.password);
    await auditService.record(req, 'auth.login', { admin: session.admin, summary: 'Signed in' });
    return res.status(200).json(session);
  } catch (error) {
    if (error?.statusCode === 401 || error?.statusCode === 403) {
      await auditService.record(req, 'auth.login_failed', {
        admin: { email: String(req.body.email || '').slice(0, 200) },
        summary: error.message,
      });
    }
    throw error;
  }
}

async function bootstrap(req, res) {
  if (!hasValidAdminKey(req)) {
    throw new ApiError(401, 'Enter the correct ADMIN_API_KEY to create the first owner.');
  }
  const session = await adminAuthService.bootstrap(req.body);
  await auditService.record(req, 'admin.bootstrap', {
    admin: session.admin,
    targetType: 'admin',
    targetId: session.admin.id,
    summary: `Created the first owner account (${session.admin.email})`,
  });
  return res.status(201).json(session);
}

async function me(req, res) {
  return res.status(200).json({ admin: req.admin });
}

async function changePassword(req, res) {
  if (!req.admin.id) throw new ApiError(400, 'The API key has no password to change.');
  const session = await adminAuthService.changeOwnPassword(req.admin.id, req.body.currentPassword, req.body.newPassword);
  await auditService.record(req, 'admin.password_change', {
    targetType: 'admin', targetId: req.admin.id, summary: 'Changed own password',
  });
  return res.status(200).json(session);
}

// ── Overview & users ────────────────────────────────────────────────────────

async function overview(req, res) {
  return res.status(200).json(await adminStatsService.getOverview({ tz: req.query.tz }));
}

async function listUsers(req, res) {
  const result = await userService.listUsers({
    search: req.query.search,
    page: req.query.page,
    limit: req.query.limit,
  });
  result.users = result.users.map(adminStatsService.toAdminUserJson);
  return res.status(200).json(result);
}

async function userDetail(req, res) {
  return res.status(200).json(await adminStatsService.getUserDetail(req.params.id));
}

async function setPlan(req, res) {
  const user = await userService.setProStatus(req.params.id, req.body.isPro);
  await auditService.record(req, req.body.isPro ? 'user.grant_pro' : 'user.revoke_pro', {
    targetType: 'user',
    targetId: user.id,
    summary: `${req.body.isPro ? 'Granted' : 'Removed'} free Pro for ${whoLabel(user)}`,
  });
  return res.status(200).json({ user: adminStatsService.toAdminUserJson(user) });
}

async function banUser(req, res) {
  const user = await moderationService.banUser(req.params.id, { reason: req.body?.reason });
  await auditService.record(req, 'user.ban', {
    targetType: 'user',
    targetId: user.id,
    summary: `Banned ${whoLabel(user)}`,
    details: user.banReason ? { reason: user.banReason } : null,
  });
  return res.status(200).json({ user: adminStatsService.toAdminUserJson(user) });
}

async function unbanUser(req, res) {
  const user = await moderationService.unbanUser(req.params.id);
  await auditService.record(req, 'user.unban', {
    targetType: 'user', targetId: user.id, summary: `Unbanned ${whoLabel(user)}`,
  });
  return res.status(200).json({ user: adminStatsService.toAdminUserJson(user) });
}

async function deleteUser(req, res) {
  const { user } = await adminStatsService.getUserDetail(req.params.id);
  await userService.deleteMe(req.params.id);
  await auditService.record(req, 'user.delete', {
    targetType: 'user',
    targetId: req.params.id,
    summary: `Deleted the account of ${whoLabel(user)}`,
    details: { name: user.name || '', email: user.email || '', username: user.username || '', reason: req.body?.reason || null },
  });
  return res.status(200).json({ deleted: true });
}

// ── Reports ─────────────────────────────────────────────────────────────────

async function listReports(req, res) {
  const result = await reportService.listReports({
    status: req.query.status,
    page: req.query.page,
    limit: req.query.limit,
  });
  return res.status(200).json(result);
}

const REPORT_ACTION_LABELS = {
  remove_content: 'Removed reported content',
  remove_and_ban: 'Removed reported content and banned the offender',
  dismiss: 'Dismissed a report',
};

async function actOnReport(req, res) {
  const report = await moderationService.actOnReport(req.params.id, {
    action: req.body.action,
    note: req.body.note,
  });
  await auditService.record(req, `report.${req.body.action}`, {
    targetType: 'report',
    targetId: req.params.id,
    summary: REPORT_ACTION_LABELS[req.body.action] || req.body.action,
    details: {
      reportedUserId: report?.reportedUserId || null,
      reason: report?.reason || null,
      note: req.body.note || null,
    },
  });
  return res.status(200).json({ report });
}

// ── Settings ────────────────────────────────────────────────────────────────

async function getConfig(req, res) {
  const config = await appConfigService.getConfig();
  return res.status(200).json({ config });
}

async function updateConfig(req, res) {
  const before = await appConfigService.getConfig();
  const { freeUserCardLimit, cardCooldownMinutes } = req.body;
  const instagramUrl = req.body.instagramUrl == null
    ? undefined
    : normalizeInstagramLink(req.body.instagramUrl);
  if (instagramUrl === null) {
    throw new ApiError(422, 'Enter an Instagram name (@name) or an instagram.com profile link.');
  }
  const config = await appConfigService.updateConfig({
    freeUserCardLimit,
    cardCooldownMinutes,
    instagramUrl,
  });
  const instagramChange = (config.instagramUrl || '') === before.instagramUrl
    ? ''
    : `, Instagram link: ${before.instagramUrl || 'default'} → ${config.instagramUrl || 'default'}`;
  await auditService.record(req, 'config.update', {
    targetType: 'config',
    summary: `Changed settings: ${before.freeUserCardLimit} → ${config.freeUserCardLimit} cards, ` +
      `${before.cardCooldownMinutes} → ${config.cardCooldownMinutes} min cooldown${instagramChange}`,
    details: {
      before,
      after: {
        freeUserCardLimit: config.freeUserCardLimit,
        cardCooldownMinutes: config.cardCooldownMinutes,
        instagramUrl: config.instagramUrl || '',
      },
    },
  });
  return res.status(200).json({ config });
}

// ── Reminders to post ───────────────────────────────────────────────────────

async function getReminders(req, res) {
  const { settings, lastRun } = await reminderService.getSettings();
  return res.status(200).json({ settings, lastRun, limits: reminderService.LIMITS });
}

function describeReminderChanges(before, after) {
  const changes = [];
  if (before.enabled !== after.enabled) changes.push(after.enabled ? 'turned on' : 'turned off');
  if (JSON.stringify(before.messages) !== JSON.stringify(after.messages)) {
    changes.push(`messages (${after.messages.map((m) => m.time).join(', ') || 'none'})`);
  }
  if (before.fallbackUtcOffsetMinutes !== after.fallbackUtcOffsetMinutes) {
    changes.push(`fallback UTC offset ${after.fallbackUtcOffsetMinutes} min`);
  }
  if (before.inactiveDays !== after.inactiveDays) {
    changes.push(after.inactiveDays ? `only users quiet for ${after.inactiveDays} days` : 'all users');
  }
  return changes.length ? changes.join(', ') : 'no changes';
}

async function updateReminders(req, res) {
  const { before, settings } = await reminderService.updateSettings(req.body);
  await auditService.record(req, 'reminders.update', {
    targetType: 'config',
    summary: `Changed reminders: ${describeReminderChanges(before, settings)}`,
    details: { before, after: settings },
  });
  const { lastRun } = await reminderService.getSettings();
  return res.status(200).json({ settings, lastRun, limits: reminderService.LIMITS });
}

// ── Vote, match and play-reset notifications ────────────────────────────────

async function getNotificationTexts(req, res) {
  return res.status(200).json({ settings: await notificationTextService.getTexts() });
}

async function updateNotificationTexts(req, res) {
  const { before, settings } = await notificationTextService.updateTexts(req.body);
  const changed = Object.keys(settings.texts).filter(
    (key) => JSON.stringify(before.texts[key]) !== JSON.stringify(settings.texts[key])
  );
  if (before.countEvery !== settings.countEvery) changed.push(`count every ${settings.countEvery}`);
  await auditService.record(req, 'notifications.update', {
    targetType: 'config',
    summary: `Changed notifications: ${changed.join(', ') || 'no changes'}`,
    details: { before, after: settings },
  });
  return res.status(200).json({ settings });
}

// The app opens the screen that belongs to the type, as with a real one.
const PUSH_TYPE_BY_TEXT = { match: 'match', playReset1: 'play_reset', playReset2: 'play_reset' };

async function testMessage(key) {
  if (key.startsWith('story:')) {
    const { settings } = await reminderService.getSettings();
    const message = settings.messages[Number(key.slice('story:'.length))];
    return message && { title: message.title, body: message.body, data: { type: 'reminder' } };
  }
  if (!notificationTextService.TEXT_KEYS.includes(key)) return null;
  const { texts, countEvery } = await notificationTextService.getTexts();
  return {
    ...notificationTextService.fillCount(texts[key], countEvery),
    data: { type: PUSH_TYPE_BY_TEXT[key] || 'vote' },
  };
}

/** Sends one saved text to one account's phones, to see what it looks like. */
async function testNotification(req, res) {
  const message = await testMessage(req.body.key);
  if (!message) throw new ApiError(404, 'Save this message first, then test it.');
  if (!pushService.isConfigured()) {
    throw new ApiError(503, 'Push notifications are not set up on the server.');
  }

  // A username, a poll link (or its last part) or an email address.
  const account = req.body.account.replace(/^@/, '').replace(/[?#].*$/, '').replace(/\/+$/, '').split('/').pop();
  const users = await User.find({
    $or: [
      { shareCode: account },
      { oldShareCodes: account },
      { username: account },
      { username: account.toLowerCase() },
      { email: account.toLowerCase() },
    ],
  }).select('+deviceTokens').limit(2);
  if (!users.length) throw new ApiError(404, 'No account with that username, link or email.');
  if (users.length > 1) throw new ApiError(409, 'More than one account has that name. Use the poll link instead.');

  const [user] = users;
  if (!user.deviceTokens?.length) {
    throw new ApiError(409, 'No phone is registered for this account. Sign in to the app there and allow notifications.');
  }
  if (user.notificationPrefs?.[pushService.PREF_BY_PUSH_TYPE[message.data.type]] === false) {
    throw new ApiError(409, 'This account turned this kind of notification off in the app settings.');
  }
  const sent = await pushService.sendToUser(user.id, message);
  await auditService.record(req, 'notifications.test', {
    targetType: 'user',
    targetId: user.id,
    summary: `Sent a test notification (${req.body.key}) to ${user.username || user.name || 'a user'}`,
  });
  if (!sent) throw new ApiError(502, 'The phone did not accept it. Open the app there once and try again.');
  return res.status(200).json({ sent: true, name: user.username || user.name || '' });
}

async function runReminders(req, res) {
  const result = await reminderService.runReminders({ trigger: 'admin' });
  await auditService.record(req, 'reminders.run', {
    targetType: 'config',
    summary: result.skipped
      ? `Ran reminders now: nothing sent (${result.skipped})`
      : `Ran reminders now: ${result.sent} sent`,
    details: result,
  });
  return res.status(200).json({ result });
}

// ── Money ───────────────────────────────────────────────────────────────────

async function revenue(req, res) {
  const result = await revenueService.getRevenue({
    platform: req.query.platform,
    granularity: req.query.granularity,
    from: req.query.from,
    to: req.query.to,
    currency: req.query.currency,
    includeTest: req.query.includeTest === 'true',
    tz: req.query.tz,
    todayStart: req.query.todayStart,
    monthStart: req.query.monthStart,
    yearStart: req.query.yearStart,
  });
  return res.status(200).json(result);
}

async function syncRevenue(req, res) {
  const result = await billingService.syncRevenueHistory();
  await auditService.record(req, 'revenue.sync', {
    summary: `Synced store payments: ${result.subscriptions} subscriptions, ${result.payments} payments` +
      (result.failed ? `, ${result.failed} failed` : ''),
    details: result,
  });
  return res.status(200).json(result);
}

// ── Audit log & admins ──────────────────────────────────────────────────────

async function listAudit(req, res) {
  return res.status(200).json(await auditService.list({
    page: req.query.page,
    limit: req.query.limit,
    action: req.query.action,
    targetId: req.query.targetId,
  }));
}

async function listAdmins(req, res) {
  return res.status(200).json({ admins: await adminAuthService.listAdmins() });
}

async function createAdmin(req, res) {
  const admin = await adminAuthService.createAdmin(req.body);
  await auditService.record(req, 'admin.create', {
    targetType: 'admin',
    targetId: admin.id,
    summary: `Added ${admin.role} ${admin.email}`,
  });
  return res.status(201).json({ admin: admin.toJSON() });
}

async function updateAdmin(req, res) {
  const { role, isActive, password, name } = req.body;
  const admin = await adminAuthService.updateAdmin(req.admin.id, req.params.id, { role, isActive, password, name });
  const changes = [];
  if (role) changes.push(`role → ${admin.role}`);
  if (typeof isActive === 'boolean') changes.push(isActive ? 'reactivated' : 'deactivated');
  if (password != null) changes.push('password reset');
  if (name) changes.push('renamed');
  await auditService.record(req, 'admin.update', {
    targetType: 'admin',
    targetId: admin.id,
    summary: `Updated ${admin.email}: ${changes.join(', ') || 'no changes'}`,
  });
  return res.status(200).json({ admin: admin.toJSON() });
}

module.exports = {
  authStatus,
  login,
  bootstrap,
  me,
  changePassword,
  overview,
  listUsers,
  userDetail,
  setPlan,
  banUser,
  unbanUser,
  deleteUser,
  listReports,
  actOnReport,
  getConfig,
  updateConfig,
  getReminders,
  updateReminders,
  runReminders,
  getNotificationTexts,
  updateNotificationTexts,
  testNotification,
  revenue,
  syncRevenue,
  listAudit,
  listAdmins,
  createAdmin,
  updateAdmin,
};
