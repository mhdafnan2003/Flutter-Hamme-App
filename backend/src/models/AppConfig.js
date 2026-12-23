const mongoose = require('mongoose');
const DEFAULTS = require('../config/cardLimitDefaults');

// "Reminders to post" push settings, edited from the admin panel's Reminders
// section. reminderService.normalizeSettings fills in defaults, so a missing
// or partial subdocument is fine.
const reminderVariantSchema = new mongoose.Schema(
  {
    title: { type: String, trim: true, maxlength: 60 },
    body: { type: String, trim: true, maxlength: 180 },
  },
  { _id: false }
);

const appConfigSchema = new mongoose.Schema(
  {
    freeUserCardLimit: {
      type: Number,
      default: DEFAULTS.freeUserCardLimit,
      min: 1,
      max: 1000,
    },
    cardCooldownMinutes: {
      type: Number,
      default: DEFAULTS.cardCooldownMinutes,
      min: 1,
      max: 1440,
    },
    // Opened by "Follow us on instagram" in the app. Empty: the app's own link.
    instagramUrl: { type: String, trim: true, maxlength: 100 },
    reminders: {
      type: new mongoose.Schema(
        {
          enabled: { type: Boolean, default: false },
          variants: { type: [reminderVariantSchema], default: undefined },
          frequencyDays: { type: Number, min: 1, max: 60 },
          windowStartHour: { type: Number, min: 0, max: 23 },
          windowEndHour: { type: Number, min: 1, max: 24 },
          fallbackUtcOffsetMinutes: { type: Number, min: -720, max: 840 },
          inactiveDays: { type: Number, min: 0, max: 365 },
        },
        { _id: false }
      ),
      default: undefined,
    },
    // Summary of the last scheduled (or manual) reminder run, shown in the
    // admin panel.
    remindersLastRun: { type: mongoose.Schema.Types.Mixed, default: null },
  },
  { timestamps: true }
);

module.exports = mongoose.model('AppConfig', appConfigSchema);
