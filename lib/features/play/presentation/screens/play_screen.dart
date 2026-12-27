import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/core/widgets/anonymous_photo.dart';
import 'package:hamme_app/core/utils/app_exception.dart';
import 'package:hamme_app/core/utils/social_launcher.dart';
import 'package:hamme_app/core/widgets/app_close_circle_button.dart';
import 'package:hamme_app/core/widgets/animated_spoiler.dart';
import 'package:hamme_app/core/widgets/emoji_image.dart';
import 'package:hamme_app/models/app_user.dart';
import 'package:hamme_app/models/interaction_record.dart';
import 'package:hamme_app/models/interaction_type.dart';
import 'package:hamme_app/models/interaction_result.dart';
import 'package:hamme_app/models/match_record.dart';
import 'package:hamme_app/models/play_limit_status.dart';
import 'package:hamme_app/features/profile/presentation/utils/profile_icons.dart';
import 'package:hamme_app/providers/auth_providers.dart';
import 'package:hamme_app/providers/billing_providers.dart';
import 'package:hamme_app/providers/interaction_providers.dart';
import 'package:hamme_app/providers/onboarding_providers.dart';
import 'package:hamme_app/providers/play_limit_provider.dart';
import 'package:hamme_app/utils/constants/colors.dart';
import 'package:hamme_app/utils/constants/fonts.dart';
import 'package:hamme_app/utils/constants/image_strings.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../safety/domain/models/safety_filter.dart';
import '../../../safety/domain/models/safety_target.dart';
import '../../../safety/presentation/widgets/safety_actions.dart';
import '../../../safety/presentation/widgets/safety_menu_button.dart';
import '../../../shared/presentation/widgets/attention_effects.dart';
import '../../../shared/presentation/widgets/get_new_reactions_button.dart';
import '../../../shared/presentation/widgets/hamme_top_bar.dart';
import '../widgets/play_empty_state.dart';
import '../widgets/match_share_export_widget.dart';
import '../widgets/match_success_overlay.dart';
import '../widgets/play_cooldown_view.dart';
import '../widgets/poll_match_overlay.dart';
import 'package:hamme_app/utils/popups/app_snack_bar.dart';

class PlayScreen extends ConsumerStatefulWidget {
  const PlayScreen({super.key});

  @override
  ConsumerState<PlayScreen> createState() => _PlayScreenState();
}

class _PlayScreenState extends ConsumerState<PlayScreen>
    with WidgetsBindingObserver {
  // New votes and matches arrive by push (pushDataRefreshProvider), so Play
  // only refreshes when it comes on screen, when the app returns from a real
  // trip away, and after the user's own votes. The poll is a slow fallback
  // for pushes that never arrive.
  static const Duration _fallbackPollInterval = Duration(seconds: 60);
  static const Duration _minRefreshGap = Duration(seconds: 20);
  // Shorter trips away (share and billing sheets, permission prompts,
  // pickers, the notification shade) don't refresh anything on return.
  static const Duration _shortTripThreshold = Duration(seconds: 30);
  static const Duration _refreshUserInterval = Duration(minutes: 15);

  Timer? _fallbackPollTimer;
  Timer? _postVoteRefreshTimer;
  // Play is the tab on screen and no opaque route covers it. Null until the
  // first didChangeDependencies.
  bool? _isVisible;
  bool _appResumed = true;
  DateTime? _leftResumedAt;
  DateTime? _lastUserRefreshAt;
  final Map<ProviderOrFamily, DateTime> _lastRefreshAt = {};

  InteractionResult? _lastResult;
  InteractionRecord? _rewoundItem;
  InteractionRecord? _lastVotedItem;
  // Cards already voted on (resolved locally, see _buildLocalResult, before
  // the server confirms). Hiding by ID here keeps the card out of the queue
  // immediately instead of waiting on pendingPlayInteractionsProvider to
  // refetch and drop it.
  final Set<String> _locallyRespondedIds = {};

  // "<matchedUserId>:<type>" for matches already celebrated from a local
  // result. The server's match ID isn't known until the background save
  // returns, and a matchesProvider refresh can land first, so this stops the
  // poller-side overlay from showing a second "It's a match" screen.
  final Set<String> _locallyShownMatchKeys = {};

  int _votesInFlight = 0;
  final Map<String, Future<void>> _voteWrites = {};
  // Votes cast since the last limit status that already counts them.
  int _votesSinceLimitStatus = 0;
  // The limit status the server returned with the votes of the current burst
  // (the one that counted the most), applied once the burst is saved.
  PlayLimitStatus? _burstLimitStatus;

  static const String _shownMatchIdsPreferenceKey = 'play_shown_match_ids_v1';

  // Tracks match IDs already surfaced as overlays. The IDs are also saved on
  // this device so reopening the app does not replay the same match.
  final Set<String> _shownMatchIds = {};
  bool _shownMatchIdsLoaded = false;
  Future<void>? _shownMatchIdsLoadFuture;
  Future<void> _shownMatchIdsWriteQueue = Future<void>.value();

  int _visiblePendingCount(AsyncValue<List<InteractionRecord>> pending) {
    final items = pending.value;
    if (items == null) return 0;
    return items
        .where((item) => !_locallyRespondedIds.contains(item.id))
        .length;
  }

  /// Invalidates [provider] unless this screen refreshed it less than [minGap]
  /// ago. Only the server providers are refreshed: the pending and visible*
  /// providers are derived from them and follow on their own.
  void _refresh(ProviderOrFamily provider, {Duration minGap = _minRefreshGap}) {
    if (!mounted) return;
    final now = DateTime.now();
    final last = _lastRefreshAt[provider];
    if (last != null && now.difference(last) < minGap) return;
    _lastRefreshAt[provider] = now;
    ref.invalidate(provider);
  }

  /// Refetches the votes behind the Play queue.
  void _refreshQueue({Duration minGap = _minRefreshGap}) =>
      _refresh(receivedInteractionsProvider, minGap: minGap);

  static const Duration _reciprocalVoteWindow = Duration(hours: 24);

  // The voter's original pick already ships down with the received
  // interaction (InteractionRecord.type), so we can resolve match/no-match
  // instantly instead of waiting on a round trip. Mirrors the server rules:
  // a registered voter's pick only counts within the 24 h reciprocal window.
  InteractionResult _buildLocalResult(
    InteractionRecord effectiveItem,
    InteractionType type, {
    required bool isAnonymous,
  }) {
    final withinWindow =
        isAnonymous ||
        DateTime.now().difference(effectiveItem.createdAt) <
            _reciprocalVoteWindow;
    final matchedLocally = effectiveItem.type == type && withinWindow;
    return InteractionResult(
      interaction: effectiveItem.copyWith(
        respondedByCurrentUser: true,
        matched: matchedLocally,
      ),
      matched: matchedLocally,
      match:
          !matchedLocally
              ? null
              : isAnonymous
              ? MatchRecord(
                id: 'anonymous:${effectiveItem.id}',
                type: type,
                matchedUser: const AppUser(
                  id: 'anonymous',
                  name: 'Anonymous',
                  email: '',
                  instagramId: '',
                  shareCode: '',
                ),
                createdAt: DateTime.now(),
                anonymous: true,
              )
              : MatchRecord(
                id: 'local:${effectiveItem.fromUser}:${type.name}',
                type: type,
                matchedUser: AppUser(
                  id: effectiveItem.fromUser!,
                  name:
                      effectiveItem.fromUserName ??
                      effectiveItem.fromUserUsername ??
                      '',
                  email: '',
                  instagramId: effectiveItem.fromUserInstagramId ?? '',
                  snapchatId: effectiveItem.fromUserSnapchatId ?? '',
                  avatarUrl: effectiveItem.fromUserProfileImageUrl,
                  shareCode: effectiveItem.fromUserShareCode ?? '',
                ),
                createdAt: DateTime.now(),
              ),
    );
  }

  static String _matchKey(String matchedUserId, InteractionType type) =>
      '$matchedUserId:${type.name}';

  void _onDismiss() {
    setState(() {
      _lastResult = null;
    });
  }

  void _triggerRewind() {
    if (_lastVotedItem == null) return;
    setState(() {
      _rewoundItem = _lastVotedItem;
      _lastResult = null;
    });
  }

  Future<void> _loadShownMatchIds() async {
    final preferences = await SharedPreferences.getInstance();
    final savedIds =
        preferences.getStringList(_shownMatchIdsPreferenceKey) ??
        const <String>[];

    if (!mounted) return;
    _shownMatchIds.addAll(savedIds);
    _shownMatchIdsLoaded = true;

    // The initial matches request may have completed while preferences loaded.
    // Re-evaluate its cached result once local seen state is ready.
    ref
        .read(visibleMatchesProvider)
        .whenData(_checkForNewMatchesFromPollerSide);
  }

  Future<void> _markMatchAsShown(String matchId) {
    if (!_shownMatchIds.add(matchId)) return _shownMatchIdsWriteQueue;

    // Serialize writes and wait for the initial read. Without this, a
    // fire-and-forget write can race app shutdown or another write and leave
    // the ID absent from storage on the next launch.
    _shownMatchIdsWriteQueue = _shownMatchIdsWriteQueue.then((_) async {
      try {
        final loadFuture = _shownMatchIdsLoadFuture;
        if (loadFuture != null) await loadFuture;

        final preferences = await SharedPreferences.getInstance();
        // Keep the preference bounded. Matches disappear after 24 hours, so
        // this is substantially more history than the UI can ever need.
        while (_shownMatchIds.length > 500) {
          _shownMatchIds.remove(_shownMatchIds.first);
        }
        await preferences.setStringList(
          _shownMatchIdsPreferenceKey,
          _shownMatchIds.toList(growable: false),
        );
      } catch (error, stackTrace) {
        debugPrint('[Play] could not persist shown match ID: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    });
    return _shownMatchIdsWriteQueue;
  }

  /// Called whenever matchesProvider refreshes — shows overlays for any
  /// recent matches not yet seen this session (covers the poller side).
  void _checkForNewMatchesFromPollerSide(List<MatchRecord> matches) {
    if (!_shownMatchIdsLoaded) return;

    final cutoff = DateTime.now().toUtc().subtract(const Duration(hours: 24));
    for (final match in matches) {
      if (_shownMatchIds.contains(match.id)) continue;
      // Already celebrated from this device's own vote before the server
      // match ID was known — don't show a second overlay for it.
      if (_locallyShownMatchKeys.contains(
        _matchKey(match.matchedUser.id, match.type),
      )) {
        unawaited(_markMatchAsShown(match.id));
        continue;
      }
      // Skip matches older than 24 h — user can see them in the Matches tab.
      if (match.createdAt.toUtc().isBefore(cutoff)) {
        unawaited(_markMatchAsShown(match.id));
        continue;
      }
      // Persist before presenting the overlay so closing the app immediately
      // after the celebration cannot make it replay on the next launch.
      unawaited(_showPollMatchOverlay(match));
    }
  }

  Future<void> _showPollMatchOverlay(MatchRecord match) async {
    await _markMatchAsShown(match.id);
    if (!mounted) return;

    final myImageUrl = ref.read(onboardingDraftProvider).value?.profileImageUrl;
    await Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder(
        opaque: true,
        pageBuilder:
            (ctx, _, __) => PollMatchOverlay(
              match: match,
              currentUserImageUrl: myImageUrl,
              onDismiss: () => Navigator.of(ctx).pop(),
            ),
      ),
    );
  }

  /// Shows the full-screen match celebration on the root navigator so it
  /// covers the persistent bottom navigation bar.
  Future<void> _showMatchOverlay(InteractionResult result) async {
    // Mark as seen so the matchesProvider listener doesn't re-show it.
    final match = result.match;
    if (match != null) {
      if (!match.anonymous) {
        _locallyShownMatchKeys.add(_matchKey(match.matchedUser.id, match.type));
      }
      // A local placeholder ID never comes back from the server, so there is
      // nothing worth persisting for it.
      if (!match.id.startsWith('local:')) {
        await _markMatchAsShown(match.id);
      }
    }
    if (!mounted) return;
    final myImageUrl = ref.read(onboardingDraftProvider).value?.profileImageUrl;
    await Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder(
        opaque: true,
        pageBuilder:
            (overlayContext, _, __) => MatchSuccessOverlay(
              result: result,
              currentUserImageUrl: myImageUrl,
              onDismiss: () => Navigator.of(overlayContext).pop(),
            ),
      ),
    );
  }

  /// Hide / report / block for the card on screen, anonymous or not. The card
  /// leaves the queue as soon as the user confirms (the queue is filtered by
  /// safetyFilterProvider), so the next vote shows right away.
  Future<void> _openSafetyActions(InteractionRecord item) {
    return showSafetyActions(
      context,
      SafetyTarget.vote(item),
      offerHide: false,
      onRemoved: () {
        if (!mounted) return;
        setState(() {
          if (_rewoundItem?.id == item.id) _rewoundItem = null;
          if (_lastVotedItem?.id == item.id) _lastVotedItem = null;
        });
      },
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    _appResumed =
        lifecycleState == null || lifecycleState == AppLifecycleState.resumed;
    _shownMatchIdsLoadFuture = _loadShownMatchIds();
    unawaited(_shownMatchIdsLoadFuture!);
    // build() creates, and so fetches, the matches and limit status. Only the
    // received votes can be stale here: MainShell keeps them from launch.
    final now = DateTime.now();
    _lastRefreshAt[matchesProvider] = now;
    _lastRefreshAt[playLimitStatusProvider] = now;
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshQueue());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Tickers are off while another tab is shown (the shell's IndexedStack
    // disables them for inactive branches) or an opaque route covers the
    // shell (pushed screens, match overlays).
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _isVisible) return;
    final isFirstCall = _isVisible == null;
    _isVisible = visible;
    _syncFallbackPoll();
    if (!visible || isFirstCall) return;
    // Providers can't be invalidated while the tree is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshQueue();
      _refresh(matchesProvider, minGap: const Duration(seconds: 60));
      _refresh(playLimitStatusProvider, minGap: const Duration(minutes: 2));
    });
  }

  /// Polls the queue only while Play is on screen and the app is in front,
  /// as a fallback for vote pushes that never arrive.
  void _syncFallbackPoll() {
    if (_isVisible != true || !_appResumed) {
      _fallbackPollTimer?.cancel();
      _fallbackPollTimer = null;
      return;
    }
    _fallbackPollTimer ??= Timer.periodic(_fallbackPollInterval, (_) {
      // Nothing to vote on during the result countdown or the cooldown wall;
      // the cooldown view refreshes when it ends.
      if (!mounted || _lastResult != null) return;
      final status = ref.read(playLimitStatusProvider).valueOrNull;
      if (status != null && _isLimitReached(status)) return;
      _refreshQueue(minGap: _fallbackPollInterval - const Duration(seconds: 5));
    });
  }

  @override
  void dispose() {
    _fallbackPollTimer?.cancel();
    _postVoteRefreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _appResumed = false;
      _leftResumedAt ??= DateTime.now();
      _syncFallbackPoll();
      return;
    }
    final leftAt = _leftResumedAt;
    _leftResumedAt = null;
    _appResumed = true;
    _syncFallbackPoll();
    if (leftAt == null ||
        DateTime.now().difference(leftAt) < _shortTripThreshold) {
      return;
    }
    // Keeps the Play tab badge current even when another tab is on screen.
    _refreshQueue();
    if (_isVisible == true) {
      _refresh(matchesProvider);
      _refresh(playLimitStatusProvider, minGap: const Duration(minutes: 2));
    }
    final lastUserRefresh = _lastUserRefreshAt;
    if (lastUserRefresh == null ||
        DateTime.now().difference(lastUserRefresh) >= _refreshUserInterval) {
      _lastUserRefreshAt = DateTime.now();
      unawaited(ref.read(authControllerProvider.notifier).refreshUser());
    }
  }

  bool _isLimitError(Object error) =>
      error is AppException &&
      (error.statusCode == 429 ||
          error.message.toLowerCase().contains('limit'));

  // The server's limit status lags behind votes that are still being saved,
  // so without this the next card stays votable after the last free vote and
  // that vote gets rejected. Count local votes against viewsLeft instead.
  bool _isLimitReached(PlayLimitStatus status) {
    if (ref.read(isProProvider) || status.isPro) return false;
    if (status.limited) return true;
    final viewsLeft = status.viewsLeft;
    return viewsLeft != null && viewsLeft - _votesSinceLimitStatus <= 0;
  }

  void _onVoteStarted() {
    _votesInFlight++;
    _votesSinceLimitStatus++;
  }

  void _onVoteFinished({
    required bool counted,
    bool limitReached = false,
    PlayLimitStatus? serverStatus,
  }) {
    _votesInFlight--;
    if (!counted) _votesSinceLimitStatus--;
    if (serverStatus != null) {
      _burstLimitStatus = _laterLimitStatus(_burstLimitStatus, serverStatus);
    }
    // Update the status once per burst of votes, after the last one is saved,
    // so it includes all of them. Each vote's response carries the status
    // after it was counted, so no request is needed; fetch only when a
    // response had none. A card-limit rejection applies at once so the
    // cooldown view shows.
    if (limitReached || _votesInFlight == 0) {
      final status = _burstLimitStatus;
      if (status != null) {
        ref.read(playLimitStatusProvider.notifier).apply(status);
      } else {
        _refresh(playLimitStatusProvider, minGap: Duration.zero);
      }
    }
    if (_votesInFlight > 0) return;
    _burstLimitStatus = null;
    _postVoteRefreshTimer?.cancel();
    _postVoteRefreshTimer = Timer(const Duration(seconds: 2), () {
      if (_votesInFlight == 0) _refreshQueue(minGap: Duration.zero);
    });
  }

  /// Of two statuses returned during one burst, the one that counted more
  /// votes. Responses can arrive in a different order than the server
  /// counted them.
  static PlayLimitStatus _laterLimitStatus(
    PlayLimitStatus? current,
    PlayLimitStatus next,
  ) {
    if (current == null) return next;
    if (current.limited != next.limited) return next.limited ? next : current;
    final currentLeft = current.viewsLeft;
    final nextLeft = next.viewsLeft;
    if (currentLeft == null || nextLeft == null) return next;
    return nextLeft < currentLeft ? next : current;
  }

  /// The status in a 429 card-limit error's details, if the server sent one.
  static PlayLimitStatus? _limitStatusIn(Object error) {
    final details = error is AppException ? error.details : null;
    final json = details is Map ? details['cardLimitStatus'] : null;
    return json is Map<String, dynamic> ? PlayLimitStatus.fromJson(json) : null;
  }

  void _onCooldownEnd() {
    _refresh(playLimitStatusProvider, minGap: Duration.zero);
    // The cooldown view keeps retrying while the server still reports the limit;
    // the queue only needs a refresh now and then for that.
    _refreshQueue(minGap: const Duration(seconds: 60));
  }

  // Persists the response server-side without blocking the UI, which has
  // already shown the locally-computed match/no-match result. The server
  // stays the source of truth for history, notifications and rematch guards.
  // Goes through the repository rather than the controller so the controller's
  // loading state doesn't disable the vote buttons on the next card.
  void _persistResponseInBackground({
    required InteractionRecord effectiveItem,
    required InteractionType type,
    required bool isAnonymous,
    required InteractionResult localResult,
    required ScaffoldMessengerState messenger,
    required bool rewind,
  }) {
    final repository = ref.read(interactionRepositoryProvider);
    final previousWrite = _voteWrites[effectiveItem.id] ?? Future<void>.value();
    final request = previousWrite.then(
      (_) =>
          isAnonymous || rewind
              ? repository.respondToInteraction(
                interactionId: effectiveItem.id,
                type: type,
                rewind: rewind,
              )
              : repository.respondToInteraction(
                targetUserId: effectiveItem.fromUser,
                type: type,
              ),
    );
    // Rewind can be tapped before the first answer reaches the server.
    _voteWrites[effectiveItem.id] = request.then<void>(
      (_) {},
      onError: (Object _) {},
    );
    unawaited(
      request
          .then((response) {
            if (!mounted) return;
            _onVoteFinished(
              counted: true,
              serverStatus: response.cardLimitStatus,
            );
            _reconcileServerResult(
              effectiveItem: effectiveItem,
              localResult: localResult,
              serverResult: response.result,
            );
          })
          .catchError((Object error) {
            if (!mounted) return;
            // A normal duplicate answer stays answered. A failed rewind must
            // be reported instead of silently pretending it was saved.
            final alreadyAnswered =
                !rewind && error is AppException && error.statusCode == 409;
            // 403 VOTE_BLOCKED: one of the two blocked the other after this
            // card loaded, so the vote can never be saved. Keep the card out
            // of Play for good instead of putting it back.
            final voteBlocked =
                error is AppException &&
                error.code == AppErrorCodes.voteBlocked;
            final limitReached =
                !alreadyAnswered && !voteBlocked && _isLimitError(error);
            _onVoteFinished(
              counted: false,
              limitReached: limitReached,
              serverStatus: limitReached ? _limitStatusIn(error) : null,
            );
            if (alreadyAnswered) return;
            if (voteBlocked) {
              ref
                  .read(safetyFilterProvider.notifier)
                  .hideInteraction(effectiveItem.id);
              AppSnackBar.showOn(
                messenger,
                "This vote isn't available anymore.",
              );
              return;
            }
            // Put the card back so the vote isn't lost; it can be cast again
            // once the cooldown ends.
            setState(() {
              _locallyRespondedIds.remove(effectiveItem.id);
              if (rewind) {
                _rewoundItem = effectiveItem;
                _lastResult = null;
              }
            });
            if (limitReached) {
              // The server applied the free limit, so a local Pro flag is
              // stale and would hide the cooldown. Reloading the user lets
              // billing drop it.
              if (ref.read(isProProvider)) {
                unawaited(
                  ref.read(authControllerProvider.notifier).refreshUser(),
                );
              }
              return;
            }
            AppSnackBar.showOn(
              messenger,
              'Could not save response: $error',
              type: AppSnackBarType.error,
            );
          }),
    );
  }

  void _reconcileServerResult({
    required InteractionRecord effectiveItem,
    required InteractionResult localResult,
    required InteractionResult serverResult,
  }) {
    final serverMatch = serverResult.match;
    if (serverMatch == null) {
      if (localResult.matched) {
        debugPrint(
          '[Play] local match for ${effectiveItem.id} not confirmed by server',
        );
      }
      return;
    }
    if (localResult.matched) {
      // Already celebrated locally; just remember the real ID so the
      // poller-side listener never replays it.
      unawaited(_markMatchAsShown(serverMatch.id));
      return;
    }
    // Rare: the server found a match the local check missed. Show the same
    // share-enabled celebration rather than the poller-side overlay.
    unawaited(
      _showMatchOverlay(_withCardVoterDetails(serverResult, effectiveItem)),
    );
  }

  InteractionResult _withCardVoterDetails(
    InteractionResult result,
    InteractionRecord effectiveItem,
  ) {
    return result.copyWith(
      interaction: result.interaction.copyWith(
        fromUserName:
            result.interaction.fromUserName ?? effectiveItem.fromUserName,
        fromUserUsername:
            result.interaction.fromUserUsername ??
            effectiveItem.fromUserUsername,
        fromUserProfileImageUrl:
            result.interaction.fromUserProfileImageUrl ??
            effectiveItem.fromUserProfileImageUrl,
        fromUserInstagramId:
            result.interaction.fromUserInstagramId ??
            effectiveItem.fromUserInstagramId,
        fromUserSnapchatId:
            result.interaction.fromUserSnapchatId ??
            effectiveItem.fromUserSnapchatId,
      ),
    );
  }

  Future<void> _onSelect(
    InteractionRecord effectiveItem,
    InteractionType type,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final targetUserId = effectiveItem.fromUser;
    final isAnonymous = effectiveItem.metadata?['anonymous'] == true;
    if (!isAnonymous && (targetUserId == null || targetUserId.isEmpty)) {
      return;
    }
    // Ignore a second tap on a card that was already answered, unless it was
    // brought back with Rewind.
    if (_locallyRespondedIds.contains(effectiveItem.id) &&
        _rewoundItem?.id != effectiveItem.id) {
      return;
    }
    _lastVotedItem = effectiveItem;
    final rewind = _rewoundItem?.id == effectiveItem.id;

    final localResult = _buildLocalResult(
      effectiveItem,
      type,
      isAnonymous: isAnonymous,
    );
    setState(() {
      _rewoundItem = null;
      _locallyRespondedIds.add(effectiveItem.id);
      _onVoteStarted();
    });
    // Start saving before any overlay so the vote isn't held up by it.
    _persistResponseInBackground(
      effectiveItem: effectiveItem,
      type: type,
      isAnonymous: isAnonymous,
      localResult: localResult,
      messenger: messenger,
      rewind: rewind,
    );
    if (localResult.matched) {
      await _showMatchOverlay(localResult);
    } else {
      setState(() => _lastResult = localResult);
    }
  }

  Widget _buildQueue(
    AsyncValue<List<InteractionRecord>> pending,
    SafetyFilter safetyFilter,
  ) {
    return pending.when(
      // Keep the card on screen while a refetch is in flight.
      skipLoadingOnReload: true,
      data: (items) {
        final visibleItems =
            items
                .where((item) => !_locallyRespondedIds.contains(item.id))
                .toList();
        // A rewound card isn't in the pending list, so filter it here too.
        final rewoundItem = _rewoundItem;
        final effectiveItem =
            rewoundItem != null && safetyFilter.allowsInteraction(rewoundItem)
                ? rewoundItem
                : (visibleItems.isEmpty ? null : visibleItems.first);
        if (effectiveItem == null) {
          return const _CompletedQueueView();
        }
        return _PlayQueue(
          item: effectiveItem,
          remainingCount: visibleItems.length,
          onReport: () => _openSafetyActions(effectiveItem),
          onSelect: (type) => _onSelect(effectiveItem, type),
        );
      },
      loading:
          () => const Center(
            child: CircularProgressIndicator(color: TColors.hammePrimary),
          ),
      error:
          (error, _) => Center(
            child: Text(
              'Could not load voters.\n$error',
              textAlign: TextAlign.center,
            ),
          ),
    );
  }

  Widget? _buildNotAMatch(AsyncValue<List<InteractionRecord>> pending) {
    if (_lastResult == null || _lastResult!.matched) return null;
    return _NotAMatchView(
      result: _lastResult!,
      remainingCount: _visiblePendingCount(pending),
      onSeeNext: _onDismiss,
      onRewind: _triggerRewind,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = ref.watch(pendingPlayInteractionsProvider);
    final limitStatus = ref.watch(playLimitStatusProvider);
    final safetyFilter = ref.watch(safetyFilterProvider);
    ref.watch(isProProvider);

    // Listen for new matches that the poller should see (arrived from the
    // other side). Never celebrate a match the user just hid or blocked.
    ref.listen<AsyncValue<List<MatchRecord>>>(visibleMatchesProvider, (
      _,
      next,
    ) {
      next.whenData(_checkForNewMatchesFromPollerSide);
    });

    // A status fetched while no vote is being saved already includes every
    // vote cast so far, so the local count starts over from it.
    ref.listen<AsyncValue<PlayLimitStatus>>(playLimitStatusProvider, (_, next) {
      if (next.hasValue && !next.isLoading && _votesInFlight == 0) {
        _votesSinceLimitStatus = 0;
      }
    });

    return Scaffold(
      backgroundColor: TColors.white,
      body: SafeArea(
        child: Column(
          children: [
            const HammeTopBar(verticalPadding: 2),
            Expanded(
              child: limitStatus.when(
                // Keep the current view while the status is refetched.
                skipLoadingOnReload: true,
                data: (status) {
                  final notAMatch = _buildNotAMatch(pending);
                  if (notAMatch != null) return notAMatch;

                  // Show cooldown wall for free users who hit the limit
                  if (_isLimitReached(status)) {
                    if (!status.limited) {
                      // The last free vote is still being saved; the fresh
                      // status (with the reset time) follows right after.
                      return const Center(
                        child: CircularProgressIndicator(
                          color: TColors.hammePrimary,
                        ),
                      );
                    }
                    return PlayCooldownView(
                      key: ValueKey(status.resetAt),
                      status: status,
                      onCooldownEnd: _onCooldownEnd,
                    );
                  }

                  return _buildQueue(pending, safetyFilter);
                },
                loading:
                    () =>
                        _buildNotAMatch(pending) ??
                        const Center(
                          child: CircularProgressIndicator(
                            color: TColors.hammePrimary,
                          ),
                        ),
                error:
                    (_, __) =>
                        _buildNotAMatch(pending) ??
                        _buildQueue(pending, safetyFilter),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// It's a Match! View — full-screen overlay
// ─────────────────────────────────────────────────────────────────────────────

class _MatchView extends ConsumerStatefulWidget {
  const _MatchView({required this.result, required this.onDismiss});

  final InteractionResult result;
  final VoidCallback onDismiss;

  @override
  ConsumerState<_MatchView> createState() => _MatchViewState();
}

class _MatchViewState extends ConsumerState<_MatchView> {
  String? _selectedPlatform;
  bool _isSharing = false;

  @override
  void initState() {
    super.initState();
    // Default platform priority: Instagram > Snapchat
    final interaction = widget.result.interaction;
    final otherInstagram = widget.result.match?.matchedUser.instagramId ?? '';
    final otherSnap = interaction.fromUserSnapchatId ?? '';

    if (otherInstagram.isNotEmpty) {
      _selectedPlatform = 'instagram';
    } else if (otherSnap.isNotEmpty) {
      _selectedPlatform = 'snapchat';
    }
  }

  Future<Uint8List> _renderImage({
    required InteractionType type,
    required String otherName,
    String? otherImageUrl,
    String? myImageUrl,
  }) async {
    final boundaryKey = GlobalKey();
    late final OverlayEntry entry;

    entry = OverlayEntry(
      builder:
          (_) => Positioned(
            left: -20000,
            top: 0,
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox(
                width: 1080,
                height: 1920,
                child: MatchShareExportWidget(
                  type: type,
                  otherName: otherName,
                  otherImageUrl: otherImageUrl,
                  myImageUrl: myImageUrl,
                ),
              ),
            ),
          ),
    );

    Overlay.of(context, rootOverlay: true).insert(entry);
    try {
      // Small delay to ensure everything (especially network images) is rendered
      await Future.delayed(const Duration(milliseconds: 800));
      final boundary =
          boundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) throw StateError('Boundary not available');

      final image = await boundary.toImage(pixelRatio: 1.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) throw StateError('Failed to convert to PNG');

      return byteData.buffer.asUint8List();
    } finally {
      entry.remove();
    }
  }

  Future<void> _shareMatch() async {
    if (_isSharing) return;
    setState(() => _isSharing = true);

    try {
      final interaction = widget.result.interaction;
      final match = widget.result.match;

      final otherName =
          match?.matchedUser.name.trim() ??
          interaction.fromUserName?.trim() ??
          'Someone';
      final otherImageUrl =
          match?.matchedUser.avatarUrl ?? interaction.fromUserProfileImageUrl;
      final myImageUrl =
          ref.read(onboardingDraftProvider).value?.profileImageUrl;

      final bytes = await _renderImage(
        type: interaction.type,
        otherName: otherName,
        otherImageUrl: otherImageUrl,
        myImageUrl: myImageUrl,
      );

      final tempDir = await getTemporaryDirectory();
      final file =
          await File(
            '${tempDir.path}/hamme_match_${DateTime.now().millisecondsSinceEpoch}.png',
          ).create();
      await file.writeAsBytes(bytes);

      final text =
          interaction.type == InteractionType.crush
              ? "It's a crush match! 😍"
              : interaction.type == InteractionType.friend
              ? "We matched as friends! 🤝"
              : "Frenemy vibes only 😈";

      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], subject: text),
      );
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(
          context,
          'Failed to share: $e',
          type: AppSnackBarType.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSharing = false);
      }
    }
  }

  static _MatchTheme themeForType(InteractionType type) {
    switch (type) {
      case InteractionType.crush:
        return const _MatchTheme(
          gradientStart: Color(0xFFFF2E93),
          gradientEnd: Color(0xFFFF77C0),
          emoji: '😍',
          label: 'Crush',
        );
      case InteractionType.friend:
        return const _MatchTheme(
          gradientStart: Color(0xFF0066FF),
          gradientEnd: Color(0xFF22CFFF),
          emoji: '🤝',
          label: 'Friend',
        );
      case InteractionType.frenemy:
        return const _MatchTheme(
          gradientStart: Color(0xFF7B5EA7),
          gradientEnd: Color(0xFFB59FD8),
          emoji: '😈',
          label: 'Frenemy',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final interaction = widget.result.interaction;
    final match = widget.result.match;
    final type = interaction.type;
    final theme = themeForType(type);

    // Other person details — from match record or interaction
    final otherName =
        match?.matchedUser.name.trim() ??
        interaction.fromUserName?.trim() ??
        interaction.fromUserUsername?.trim() ??
        'Someone';
    final otherImageUrl =
        match?.matchedUser.avatarUrl ?? interaction.fromUserProfileImageUrl;
    final otherInstagram = match?.matchedUser.instagramId ?? '';
    final otherSnap = interaction.fromUserSnapchatId ?? '';

    // My details
    final draftValue = ref.watch(onboardingDraftProvider);
    final myImageUrl = draftValue.value?.profileImageUrl;

    // Determine which social platform to show in the Reply button
    final hasOtherInstagram = otherInstagram.isNotEmpty;
    final hasOtherSnap = otherSnap.isNotEmpty;

    // Toggle logic
    final isInstagramSelected = _selectedPlatform == 'instagram';
    final isSnapchatSelected = _selectedPlatform == 'snapchat';

    final Size screenSize = MediaQuery.of(context).size;

    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [theme.gradientEnd, theme.gradientStart],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // ── Close button ────────────────────────────────────────────
              Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.only(top: 16, right: 20),
                  child: AppCloseCircleButton(onPressed: widget.onDismiss),
                ),
              ),

              const Spacer(),

              // ── Main Card ───────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Overlapping avatars sit above the card
                    SizedBox(
                      height: 90,
                      child: Stack(
                        alignment: Alignment.center,
                        clipBehavior: Clip.none,
                        children: [
                          // Left avatar (other person) — offset left
                          Positioned(
                            left: screenSize.width * 0.5 - 32 - 90,
                            child: _MatchAvatar(
                              imageUrl: otherImageUrl,
                              size: 90,
                            ),
                          ),
                          // Right avatar (me) — offset right
                          Positioned(
                            right: screenSize.width * 0.5 - 32 - 90,
                            child: _MatchAvatar(imageUrl: myImageUrl, size: 90),
                          ),
                          // Centre emoji badge
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.15),
                                  blurRadius: 8,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Center(
                              child: EmojiImage(emoji: theme.emoji, size: 24),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Card body
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(36),
                        border: Border.all(color: Colors.white, width: 2.5),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            "It's a Match!",
                            style: TextStyle(
                              fontFamily: TFonts.nunito,
                              fontWeight: FontWeight.w900,
                              fontSize: 34,
                              color: Colors.white,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '$otherName also chose ${theme.label}.\nYou both want the same thing.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontFamily: TFonts.nunito,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              color: Colors.white,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 40),

              // ── Social platform toggle ───────────────────────────────────
              if (hasOtherInstagram || hasOtherSnap)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(50),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasOtherInstagram)
                          GestureDetector(
                            onTap:
                                () => setState(
                                  () => _selectedPlatform = 'instagram',
                                ),
                            child: _SocialPill(
                              icon: TImages.instagramIcon,
                              selected: isInstagramSelected,
                            ),
                          ),
                        if (hasOtherInstagram && hasOtherSnap)
                          const SizedBox(width: 4),
                        if (hasOtherSnap)
                          GestureDetector(
                            onTap:
                                () => setState(
                                  () => _selectedPlatform = 'snapchat',
                                ),
                            child: _SocialPill(
                              icon: TImages.snapchatIcon,
                              selected: isSnapchatSelected,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

              // ── Reply button ─────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: SizedBox(
                  width: double.infinity,
                  height: 60,
                  child:
                      _isSharing
                          ? const Center(
                            child: CupertinoActivityIndicator(
                              color: Colors.white,
                            ),
                          )
                          : ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.black,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(36),
                              ),
                              elevation: 0,
                            ),
                            icon: Image.asset(
                              isSnapchatSelected
                                  ? TImages.snapchatIcon
                                  : TImages.instagramIcon,
                              width: 24,
                              height: 24,
                              errorBuilder:
                                  (_, __, ___) => Icon(
                                    isSnapchatSelected
                                        ? CupertinoIcons.chat_bubble_fill
                                        : CupertinoIcons.camera_fill,
                                    size: 22,
                                    color: Colors.white,
                                  ),
                            ),
                            label: const Text(
                              'Reply',
                              style: TextStyle(
                                fontFamily: TFonts.nunito,
                                fontWeight: FontWeight.w900,
                                fontSize: 18,
                                color: Colors.white,
                              ),
                            ),
                            onPressed: _shareMatch,
                          ),
                ),
              ),

              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }
}

class _MatchTheme {
  const _MatchTheme({
    required this.gradientStart,
    required this.gradientEnd,
    required this.emoji,
    required this.label,
  });
  final Color gradientStart;
  final Color gradientEnd;
  final String emoji;
  final String label;
}

class _MatchAvatar extends StatelessWidget {
  const _MatchAvatar({this.imageUrl, this.size = 90});
  final String? imageUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final hasValidUrl =
        imageUrl != null &&
        imageUrl!.isNotEmpty &&
        imageUrl!.startsWith('http');
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 3.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipOval(
        child:
            hasValidUrl
                ? Image.network(
                  imageUrl!,
                  fit: BoxFit.cover,
                  width: size,
                  height: size,
                  loadingBuilder: (_, child, progress) {
                    if (progress == null) return child;
                    return Container(
                      color: Colors.white.withValues(alpha: 0.3),
                      child: const Center(
                        child: CupertinoActivityIndicator(color: Colors.white),
                      ),
                    );
                  },
                  errorBuilder: (_, __, ___) => _fallback(),
                )
                : _fallback(),
      ),
    );
  }

  Widget _fallback() => Container(
    color: Colors.white.withValues(alpha: 0.25),
    child: const Icon(
      CupertinoIcons.person_solid,
      color: Colors.white,
      size: 40,
    ),
  );
}

class _SocialPill extends StatelessWidget {
  const _SocialPill({required this.icon, required this.selected});
  final String icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color:
            selected
                ? Colors.white.withValues(alpha: 0.35)
                : Colors.transparent,
        shape: BoxShape.circle,
      ),
      padding: const EdgeInsets.all(8),
      child: Image.asset(
        icon,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Not a Match View
// ─────────────────────────────────────────────────────────────────────────────

class _NotAMatchView extends ConsumerStatefulWidget {
  const _NotAMatchView({
    required this.result,
    required this.remainingCount,
    required this.onSeeNext,
    required this.onRewind,
  });

  final InteractionResult result;
  final int remainingCount;
  final VoidCallback onSeeNext;
  final VoidCallback onRewind;

  @override
  ConsumerState<_NotAMatchView> createState() => _NotAMatchViewState();
}

class _NotAMatchViewState extends ConsumerState<_NotAMatchView>
    with SingleTickerProviderStateMixin {
  static const int _totalSeconds = 10;
  late final AnimationController _animController;
  int _secondsRemaining = _totalSeconds;
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: _totalSeconds),
      value: 0.0, // starts empty
    );

    // Smooth progress bar (fills 0 → 1)
    _animController.animateTo(1.0, curve: Curves.linear);

    // 1-second tick just for the numeric label
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_secondsRemaining > 0) {
        setState(() => _secondsRemaining--);
      } else {
        t.cancel();
        widget.onSeeNext();
      }
    });
  }

  @override
  void dispose() {
    _animController.dispose();
    _tickTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draftValue = ref.watch(onboardingDraftProvider);
    final myImageUrl = draftValue.value?.profileImageUrl;
    final isAnonymous =
        widget.result.interaction.metadata?['anonymous'] == true;
    final otherImageUrl = widget.result.interaction.fromUserProfileImageUrl;
    final otherName =
        widget.result.interaction.fromUserName?.trim() ??
        widget.result.interaction.fromUserUsername?.trim() ??
        'Someone';

    return LayoutBuilder(
      builder: (context, constraints) {
        const contentHeight = 551.0;
        final remainingSpace = (constraints.maxHeight - contentHeight).clamp(
          0.0,
          1000.0,
        );
        final topSpace = remainingSpace * 0.8;
        final bottomSpace = remainingSpace - topSpace;
        final wide = constraints.maxWidth >= 393;

        return SingleChildScrollView(
          // Inside the scroll view, so the pulse is not cut off at its edges.
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: topSpace),

              // ── Result Card ──────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  height: 266,
                  padding: const EdgeInsets.only(top: 52),
                  decoration: BoxDecoration(
                    color: const Color(0x1F9B6AFF),
                    borderRadius: BorderRadius.circular(40),
                    border: Border.all(color: const Color(0xFF9B6AFF)),
                  ),
                  child: Column(
                    children: [
                      BounceEffect(
                        child: SizedBox(
                          width: 156,
                          height: 72,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Positioned(
                                left: 0,
                                child: _PlayAvatar(
                                  imageUrl: otherImageUrl,
                                  size: 72,
                                  plainCircle: isAnonymous,
                                ),
                              ),
                              Positioned(
                                right: 0,
                                child: _PlayAvatar(
                                  imageUrl: myImageUrl,
                                  size: 72,
                                ),
                              ),
                              Container(
                                width: 40,
                                height: 40,
                                decoration: const BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Color(0x40000000),
                                      blurRadius: 6,
                                      spreadRadius: 1,
                                    ),
                                  ],
                                ),
                                alignment: Alignment.center,
                                child: const Text(
                                  '?',
                                  style: TextStyle(
                                    fontFamily: TFonts.nunito,
                                    fontSize: 24,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF9B6AFF),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const SizedBox(
                        height: 44,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Not a Match!',
                            style: TextStyle(
                              fontFamily: TFonts.nunito,
                              fontWeight: FontWeight.w900,
                              fontSize: 32,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 38,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: EmojiText(
                            '$otherName chose something else.\nyou’ll never know 😭',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontFamily: TFonts.nunito,
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                              color: Color(0xFF484848),
                              height: 1.35,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 20),

              // ── Rewind Button ──────────────────────────────────────────────
              PopShimmerEffect(
                borderRadius: BorderRadius.circular(24),
                child: Container(
                  height: 78,
                  decoration: BoxDecoration(
                    color: const Color(0xFFAB82FF),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(24),
                      onTap: () async {
                        if (ref.read(isProProvider)) {
                          widget.onRewind();
                        } else {
                          await context.push('/pro');
                          if (mounted && ref.read(isProProvider)) {
                            widget.onRewind();
                          }
                        }
                      },
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Container(
                          height: 72,
                          decoration: BoxDecoration(
                            color: const Color(0xFF9561FF),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 20, 0),
                            child: Row(
                              children: [
                                // Rewind icon box
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.20),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Center(
                                    child: Image.asset(
                                      'assets/icons/Right Arrow Curving Left.png',
                                      width: 28,
                                      height: 28,
                                      fit: BoxFit.contain,
                                      semanticLabel: 'Rewind',
                                    ),
                                  ),
                                ),
                                SizedBox(width: wide ? 43 : 12),
                                const Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      Text(
                                        'Rewind',
                                        style: TextStyle(
                                          fontFamily: TFonts.nunito,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 18,
                                          color: Colors.white,
                                        ),
                                      ),
                                      SizedBox(height: 4),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          'go back and play again',
                                          style: TextStyle(
                                            fontFamily: TFonts.nunito,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 14,
                                            color: Color(0xFFEEEEEE),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                SizedBox(width: wide ? 33 : 8),
                                // Pro badge
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: const Text(
                                    'pro',
                                    style: TextStyle(
                                      fontFamily: TFonts.nunito,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                      color: Color(0xFFCF25F3),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Thin separator
              const Padding(
                padding: EdgeInsets.only(top: 24),
                child: Divider(
                  height: 1,
                  thickness: 0.5,
                  color: Color(0xFFE5E1EE),
                ),
              ),

              const SizedBox(height: 24),

              // ── Timer Row ─────────────────────────────────────────────────
              SizedBox(
                height:
                    44 +
                    (MediaQuery.textScalerOf(context).scale(12) / 12 - 1).clamp(
                          0.0,
                          2.0,
                        ) *
                        18,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    children: [
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'NEXT PROFILE IN',
                            style: TextStyle(
                              fontFamily: TFonts.nunito,
                              fontWeight: FontWeight.w900,
                              fontSize: 10,
                              color: Color(0xFF9B6AFF),
                              letterSpacing: 0.8,
                            ),
                          ),
                          AnimatedBuilder(
                            animation: _animController,
                            builder:
                                (_, __) => Text(
                                  '${_secondsRemaining}s',
                                  style: TextStyle(
                                    fontFamily: TFonts.nunito,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                    color:
                                        _animController.value > 0.8
                                            ? Colors.red
                                            : const Color(0xFF9B6AFF),
                                  ),
                                ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: AnimatedBuilder(
                          animation: _animController,
                          builder:
                              (_, __) => LinearProgressIndicator(
                                value: _animController.value,
                                backgroundColor: const Color(0xFFE8DFFF),
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  _animController.value > 0.8
                                      ? Colors.red
                                      : const Color(0xFF9B6AFF),
                                ),
                                minHeight: 3,
                              ),
                        ),
                      ),
                      const SizedBox(height: 5),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 4),

              // ── See Next Profile Button ────────────────────────────────────
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 305),
                  child: GestureDetector(
                    onTap: widget.onSeeNext,
                    child: Container(
                      width: double.infinity,
                      height: 56,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF5F0FF),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: const Color(0xFF9B6AFF),
                          width: 1,
                        ),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 40),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Transform.translate(
                                offset: const Offset(12, 0),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'See next profile',
                                      style: TextStyle(
                                        fontFamily: TFonts.nunito,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 16,
                                        color: Colors.black.withValues(
                                          alpha: 0.8,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      widget.remainingCount.toString(),
                                      style: const TextStyle(
                                        fontFamily: TFonts.nunito,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 16,
                                        color: Color(0xFF8F56FD),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 14,
                            child: SvgPicture.asset(
                              ProfileIcons.arrowRight,
                              width: 24,
                              height: 24,
                              colorFilter: const ColorFilter.mode(
                                Color(0xFF222222),
                                BlendMode.srcIn,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(height: bottomSpace),
            ],
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Reusable avatar widget with loading & fallback
// ─────────────────────────────────────────────────────────────────────────────

class _PlayAvatar extends StatelessWidget {
  const _PlayAvatar({this.imageUrl, this.size = 72, this.plainCircle = false});
  final String? imageUrl;
  final double size;
  final bool plainCircle;

  @override
  Widget build(BuildContext context) {
    final bool hasValidUrl =
        imageUrl != null &&
        imageUrl!.isNotEmpty &&
        imageUrl!.startsWith('http');

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipOval(
        child:
            plainCircle
                ? const ColoredBox(color: Colors.white)
                : hasValidUrl
                ? Image.network(
                  imageUrl!,
                  fit: BoxFit.cover,
                  width: size,
                  height: size,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return Container(
                      color: const Color(0xFFE8DFFF),
                      child: const Center(
                        child: CupertinoActivityIndicator(
                          color: Color(0xFFB18DFF),
                          radius: 10,
                        ),
                      ),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) {
                    debugPrint('[PlayAvatar] Error loading image: $error');
                    return _fallback();
                  },
                )
                : _fallback(),
      ),
    );
  }

  Widget _fallback() => Container(
    color: const Color(0xFFE0D8FF),
    child: const Icon(
      CupertinoIcons.person_solid,
      color: Colors.white,
      size: 36,
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Play queue — main card view
// ─────────────────────────────────────────────────────────────────────────────

/// Covers an anonymous voter's name on the play card.
const _anonymousNameColor = Colors.white;

class _PlayQueue extends StatelessWidget {
  const _PlayQueue({
    required this.item,
    required this.remainingCount,
    required this.onReport,
    required this.onSelect,
  });

  final InteractionRecord item;
  final int remainingCount;
  final VoidCallback onReport;
  final ValueChanged<InteractionType> onSelect;

  @override
  Widget build(BuildContext context) {
    final isAnonymous = item.metadata?['anonymous'] == true;
    final avatarUrl = item.fromUserProfileImageUrl;
    final name =
        (item.fromUserName?.trim().isNotEmpty == true
            ? item.fromUserName!.trim()
            : item.fromUserUsername?.trim().isNotEmpty == true
            ? item.fromUserUsername!.trim()
            : 'Someone');

    // Tapping the photo opens this account; never for an anonymous voter.
    final accounts = SocialAccounts(
      instagram: isAnonymous ? null : item.fromUserInstagramId,
      snapchat: isAnonymous ? null : item.fromUserSnapchatId,
    );
    final platform = accounts.preferred;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(height: 32),

            // ── "👀 reacted to you" pill ───────────────────────────────────
            Container(
              height: 26 * (MediaQuery.textScalerOf(context).scale(16) / 16),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFE8E1FF),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/icons/emoji_eyes.png',
                    width: 20,
                    height: 20,
                  ),
                  const SizedBox(width: 2),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text:
                              isAnonymous
                                  ? 'reacted to you'
                                  : 'reacted to you ',
                        ),
                        if (!isAnonymous)
                          TextSpan(
                            text: remainingCount.toString(),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                      ],
                    ),
                    style: const TextStyle(
                      fontFamily: TFonts.nunito,
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                      color: Colors.black,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 46),

            // ── Stacked card (scaled down) ────────────────
            LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final backW = w * (226 / 345);
                final midW = w * (290 / 345);
                final frontW = w;

                final textScale =
                    MediaQuery.textScalerOf(context).scale(20) / 20;
                final purpleHeaderH =
                    134.0 + (textScale - 1).clamp(0.0, 2.0) * 43;
                final frontCardH = purpleHeaderH + 53;
                const avatarRadius = 60.0;
                const backTop = 25.0;
                const midTop = 37.0;
                const frontTop = 53.0;
                const avatarTop = 0.0;

                final stackH = frontTop + frontCardH;

                return SizedBox(
                  height: stackH,
                  width: w,
                  child: Stack(
                    alignment: Alignment.topCenter,
                    clipBehavior: Clip.none,
                    children: [
                      // Layer 1 — back
                      Positioned(
                        top: backTop,
                        child: Container(
                          width: backW,
                          height: frontCardH * 0.8,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF2F2F2),
                            borderRadius: BorderRadius.circular(32),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.02),
                                blurRadius: 8,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Layer 2 — mid
                      Positioned(
                        top: midTop,
                        child: Container(
                          width: midW,
                          height: frontCardH * 0.9,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0F0F0),
                            borderRadius: BorderRadius.circular(28),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.03),
                                blurRadius: 12,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Layer 3 — front card
                      Positioned(
                        top: frontTop,
                        child: Container(
                          key: const Key('play-queue-front-card'),
                          width: frontW,
                          height: frontCardH,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.25),
                                blurRadius: 40,
                                spreadRadius: -8,
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Column(
                              children: [
                                Container(
                                  height: purpleHeaderH,
                                  width: double.infinity,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFA678FF),
                                  ),
                                  child: Stack(
                                    children: [
                                      // Every card, anonymous ones included,
                                      // can be hidden, reported or blocked.
                                      Positioned(
                                        top: -2,
                                        right: 2,
                                        child: SafetyMenuButton(
                                          onPressed: onReport,
                                          iconAsset: 'assets/icons/report.png',
                                          iconSize: 17,
                                          iconColor: Colors.white,
                                          backgroundColor: Colors.transparent,
                                          label:
                                              isAnonymous
                                                  ? 'Report or block this '
                                                      'anonymous voter'
                                                  : 'Report or block $name',
                                        ),
                                      ),
                                      Align(
                                        alignment: Alignment.bottomCenter,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 12,
                                          ),
                                          child:
                                              isAnonymous
                                                  ? AnimatedSpoiler(
                                                    width: 128,
                                                    height: 27,
                                                    particleColor:
                                                        _anonymousNameColor,
                                                  )
                                                  // The photo already has the
                                                  // screen reader's button.
                                                  : GestureDetector(
                                                    key: const Key(
                                                      'play-queue-name',
                                                    ),
                                                    behavior:
                                                        HitTestBehavior.opaque,
                                                    excludeFromSemantics: true,
                                                    onTap:
                                                        platform == null
                                                            ? null
                                                            : () => accounts
                                                                .openOrExplain(
                                                                  context,
                                                                  platform,
                                                                ),
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Text(
                                                          name,
                                                          maxLines: 1,
                                                          overflow:
                                                              TextOverflow
                                                                  .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                                fontFamily:
                                                                    TFonts
                                                                        .nunito,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w800,
                                                                color:
                                                                    Colors
                                                                        .white,
                                                                fontSize: 20,
                                                              ),
                                                        ),
                                                        if (item.fromUserUsername
                                                                ?.trim()
                                                                .isNotEmpty ==
                                                            true)
                                                          Text(
                                                            '@${item.fromUserUsername!.replaceAll('@', '')}',
                                                            style: const TextStyle(
                                                              fontFamily:
                                                                  TFonts.nunito,
                                                              fontSize: 12,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                              color:
                                                                  Colors.white,
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: Center(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        'What do you think of me?',
                                        style: const TextStyle(
                                          fontFamily: TFonts.nunito,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.black,
                                          fontSize: 18,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Floating avatar
                      Positioned(
                        top: avatarTop,
                        child: Semantics(
                          button: platform != null,
                          label:
                              platform == null
                                  ? null
                                  : "Open $name's ${platform.label}",
                          excludeSemantics: platform != null,
                          onTap:
                              platform == null
                                  ? null
                                  : () =>
                                      accounts.openOrExplain(context, platform),
                          child: GestureDetector(
                            onTap:
                                platform == null
                                    ? null
                                    : () => accounts.openOrExplain(
                                      context,
                                      platform,
                                    ),
                            child: Container(
                              key: const Key('play-queue-avatar'),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: [
                                  if (isAnonymous)
                                    const BoxShadow(
                                      color: AnonymousPhoto.backgroundColor,
                                      blurRadius: 14,
                                    )
                                  else
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.08,
                                      ),
                                      blurRadius: 8,
                                      offset: const Offset(0, 3),
                                    ),
                                ],
                              ),
                              child:
                                  isAnonymous
                                      ? const AnonymousPhoto(
                                        size: avatarRadius * 2,
                                      )
                                      : CircleAvatar(
                                        radius: avatarRadius,
                                        backgroundColor: const Color(
                                          0xFFAEE5F2,
                                        ),
                                        backgroundImage:
                                            avatarUrl != null &&
                                                    avatarUrl.isNotEmpty
                                                ? NetworkImage(avatarUrl)
                                                : null,
                                        child:
                                            avatarUrl == null ||
                                                    avatarUrl.isEmpty
                                                ? Text(
                                                  name.characters.first
                                                      .toUpperCase(),
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w900,
                                                    fontSize: 28,
                                                  ),
                                                )
                                                : null,
                                      ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),

            const SizedBox(height: 40),

            // ── Response buttons ──────────────────────────────────────────────
            _ResponseButton(
              label: 'Friend',
              emoji: '🤝',
              colors: const [Color(0xFF00CCFE), Color(0xFF005EFB)],
              onTap: () => onSelect(InteractionType.friend),
            ),
            const SizedBox(height: 12),
            _ResponseButton(
              label: 'Crush',
              emoji: '😍',
              colors: const [Color(0xFFCF59E7), Color(0xFFFF3C9E)],
              onTap: () => onSelect(InteractionType.crush),
            ),
            const SizedBox(height: 12),
            _ResponseButton(
              label: 'Frenemy',
              emoji: '😈',
              colors: const [Color(0xFFBBADED), Color(0xFF50528D)],
              onTap: () => onSelect(InteractionType.frenemy),
            ),

            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Response button — full-width gradient pill
// ─────────────────────────────────────────────────────────────────────────────
class _ResponseButton extends StatelessWidget {
  const _ResponseButton({
    required this.label,
    required this.emoji,
    required this.colors,
    required this.onTap,
  });

  final String label;
  final String emoji;
  final List<Color> colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 277,
      height: 56,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: colors,
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.25),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: TextButton(
          onPressed: () {
            HapticFeedback.mediumImpact();
            onTap();
          },
          style: TextButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Image.asset(
                switch (emoji) {
                  '🤝' => 'assets/icons/emoji_friend.png',
                  '😍' => 'assets/icons/emoji_crush.png',
                  _ => 'assets/icons/emoji_frenemy.png',
                },
                fit: BoxFit.fill,
                width: 28,
                height: emoji == '😈' ? 28 : 24,
              ),
              const SizedBox(width: 2),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: TFonts.nunito,
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Empty queue view
// ─────────────────────────────────────────────────────────────────────────────
class _CompletedQueueView extends StatelessWidget {
  const _CompletedQueueView();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // The design leaves space below the button; short phones give that
          // space to the card, and scroll when even that is not enough.
          final bottomGap = (constraints.maxHeight - 580).clamp(12.0, 60.0);
          return SingleChildScrollView(
            clipBehavior: Clip.none,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Stack(
                alignment: const Alignment(0, 0.142),
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: GetNewReactionsButton.height + bottomGap + 16,
                    ),
                    child: const PlayEmptyState(),
                  ),
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: bottomGap,
                    child: const Center(child: GetNewReactionsButton()),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
