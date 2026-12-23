const express = require('express');
const { body, param } = require('express-validator');

const interactionController = require('../controllers/interactionController');
const authMiddleware = require('../middleware/authMiddleware');
const optionalAuthMiddleware = require('../middleware/optionalAuthMiddleware');
const validateRequest = require('../middleware/validateRequest');

const router = express.Router();

router.post(
  '/respond',
  authMiddleware,
  [
    body('targetUserId').optional({ values: 'falsy' }).trim().isMongoId(),
    body('interactionId').optional({ values: 'falsy' }).trim().isMongoId(),
    body().custom((value) => {
      if (!value.targetUserId && !value.interactionId) {
        throw new Error('targetUserId or interactionId is required.');
      }
      if (value.targetUserId && value.interactionId) {
        throw new Error('Provide only one of targetUserId or interactionId.');
      }
      return true;
    }),
    body('type').isIn(['crush', 'friend', 'frenemy']),
    body('rewind').optional().isBoolean().toBoolean(),
    body('senderUserId').optional({ values: 'falsy' }).trim(),
    body('source').optional({ values: 'falsy' }).trim(),
  ],
  validateRequest,
  interactionController.respondInteraction
);

router.post(
  '/pending',
  optionalAuthMiddleware,
  [
    body('targetUserId').trim().notEmpty(),
    body('type').isIn(['crush', 'friend', 'frenemy']),
  ],
  validateRequest,
  interactionController.createPendingInteraction
);

router.get('/pending/:token', interactionController.getPendingInteraction);
router.post('/pending/:token/touch', interactionController.touchPendingInteraction);

router.use(authMiddleware);

router.post(
  '/',
  [
    body('shareCode').trim().notEmpty(),
    body('type').isIn(['crush', 'friend', 'frenemy']),
  ],
  validateRequest,
  interactionController.createInteraction
);

router.get('/limit-status', interactionController.getLimitStatus);
router.get('/matches', interactionController.getMatches);
router.get(
  '/matches/:matchId/sender-hints',
  [param('matchId').trim().isLength({ min: 1, max: 64 })],
  validateRequest,
  interactionController.getSenderHints
);
router.post(
  '/matches/:matchId/hide',
  [param('matchId').matches(/^(anonymous:)?[0-9a-f]{24}$/i)],
  validateRequest,
  interactionController.hideMatch
);
router.get('/received', interactionController.getReceivedInteractions);
router.post(
  '/:id/report',
  [
    param('id').isMongoId(),
    // All optional: older app builds send no body. An unknown reason is stored
    // as `other` rather than rejected.
    body('reason').optional({ values: 'null' }).isString(),
    body('details').optional({ values: 'null' }).isString(),
    body('block').optional({ values: 'null' }).isBoolean().toBoolean(),
  ],
  validateRequest,
  interactionController.reportInteraction
);
router.post(
  '/:id/hide',
  [param('id').isMongoId()],
  validateRequest,
  interactionController.hideInteraction
);
router.post(
  '/:id/block',
  [param('id').isMongoId()],
  validateRequest,
  interactionController.blockInteractionSender
);
router.post(
  '/finalize',
  [body('token').trim().notEmpty()],
  validateRequest,
  interactionController.finalizePendingInteraction
);

module.exports = router;
