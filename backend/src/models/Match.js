const mongoose = require('mongoose');

const matchSchema = new mongoose.Schema(
  {
    userA: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      required: true,
    },
    userB: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      required: true,
    },
    type: {
      type: String,
      enum: ['crush', 'friend', 'frenemy'],
      required: true,
    },
    triggeredBy: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      required: true,
    },
    lastMatchedAt: {
      type: Date,
      required: true,
      default: Date.now,
      index: true,
    },
    // Whoever removed this match from their own list. The other person still
    // sees it and is never told. Emptied when the two match again.
    hiddenBy: {
      type: [{ type: mongoose.Schema.Types.ObjectId, ref: 'User' }],
      default: undefined,
    },
  },
  {
    timestamps: { createdAt: true, updatedAt: false },
    toJSON: {
      versionKey: false,
      transform: (_, ret) => {
        ret.id = ret._id.toString();
        delete ret._id;
        delete ret.hiddenBy;
        return ret;
      },
    },
  }
);

matchSchema.index({ userA: 1, userB: 1, type: 1 }, { unique: true });
// getMatchesForUser queries { $or: [{ userA }, { userB }] }; the unique index
// above only serves the userA branch, so userB needs its own.
matchSchema.index({ userB: 1 });

module.exports = mongoose.model('Match', matchSchema);
