const mongoose = require('mongoose');

const interactionSchema = new mongoose.Schema(
  {
    fromUser: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      required: false,
      default: null,
      index: true,
    },
    toUser: {
      type: mongoose.Schema.Types.ObjectId,
      ref: 'User',
      required: true,
      index: true,
    },
    type: {
      type: String,
      enum: ['crush', 'friend', 'frenemy'],
      required: true,
    },
    metadata: {
      type: mongoose.Schema.Types.Mixed,
      default: null,
    },
    // Set when the recipient hides, reports or blocks this vote. Hidden votes
    // never reach the recipient's feed or matches. Absent (not null) otherwise,
    // so `{ hiddenByRecipientAt: null }` matches every visible vote.
    hiddenByRecipientAt: {
      type: Date,
    },
    // Set when the recipient removes the anonymous match this vote made from
    // their match list. The vote itself stays in their feed.
    matchHiddenAt: {
      type: Date,
    },
    // Approximate device and area of an anonymous web voter, shown to the
    // recipient as Pro "Sender hints" (see senderHintsService). Never holds an
    // IP address. Not selected by default and never serialized: only the
    // sender-hints endpoint reads it, after its owner and Pro checks.
    senderHints: {
      type: mongoose.Schema.Types.Mixed,
      select: false,
    },
  },
  {
    timestamps: { createdAt: true, updatedAt: false },
    toJSON: {
      versionKey: false,
      transform: (_, ret) => {
        ret.id = ret._id.toString();
        ret.fromUser = ret.fromUser ? ret.fromUser.toString() : null;
        ret.toUser = ret.toUser.toString();
        delete ret._id;
        // The voter must not learn that the recipient hid their vote.
        delete ret.hiddenByRecipientAt;
        delete ret.matchHiddenAt;
        delete ret.senderHints;
        return ret;
      },
    },
  }
);

interactionSchema.index(
  { fromUser: 1, toUser: 1, createdAt: -1 },
  { partialFilterExpression: { fromUser: { $type: 'objectId' } } }
);
interactionSchema.index({ toUser: 1, type: 1, createdAt: -1 });
interactionSchema.index({ fromUser: 1, createdAt: -1 });
interactionSchema.index({ 'metadata.sessionId': 1, toUser: 1, createdAt: -1 }, { sparse: true });

module.exports = mongoose.model('Interaction', interactionSchema);
