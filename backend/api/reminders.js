// Quarter-hourly "Reminders to post" job, run by Vercel Schedules (see `schedules` in
// vercel.json). This is a private function target: it has no public URL
// (every path is rewritten to api/index.js) and only Vercel's scheduler can
// invoke it, so it needs no secret.
//
// The scheduler sends a CloudEvent in headers. These checks mirror
// handleSchedule() from @vercel/schedules without adding that dependency.
const connectDatabase = require('../src/config/database');
const reminderService = require('../src/services/reminderService');
const logger = require('../src/utils/logger');

const SCHEDULE_EVENT_TYPE = 'com.vercel.schedule.v1beta';
// After an outage Vercel delivers every missed occurrence. A reminder only
// makes sense near its scheduled time, so stale ones are skipped.
const STALE_AFTER_MS = 30 * 60 * 1000;

function header(req, name) {
  const value = req.headers[name];
  return Array.isArray(value) ? value[0] : value;
}

module.exports = async (req, res) => {
  if (header(req, 'ce-specversion') !== '1.0' || header(req, 'ce-type') !== SCHEDULE_EVENT_TYPE) {
    res.statusCode = 400;
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify({ error: 'Not a schedule dispatch.' }));
    return;
  }

  const scheduledAt = new Date(header(req, 'ce-vssscheduledat'));
  const executionId = header(req, 'ce-id');
  if (!Number.isNaN(scheduledAt.getTime()) && Date.now() - scheduledAt.getTime() > STALE_AFTER_MS) {
    logger.info('[Reminders] Skipped a stale scheduled run', { executionId, scheduledAt });
    res.statusCode = 200;
    res.end();
    return;
  }

  // Errors propagate: Vercel records a failed execution (runs are not retried;
  // the next run picks up anyone this one missed).
  await connectDatabase();
  const result = await reminderService.runReminders({ trigger: 'schedule', timeBudgetMs: 45000 });
  logger.info('[Reminders] Scheduled run', { executionId, sent: result.sent, skipped: result.skipped });
  res.statusCode = 200;
  res.setHeader('Content-Type', 'application/json');
  res.end(JSON.stringify({ sent: result.sent, claimed: result.claimed, skipped: result.skipped }));
};
