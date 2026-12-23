import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/core/services/consumed_reveal_tokens.dart';
import 'package:hamme_app/core/services/deep_link_parser.dart';
import 'package:hamme_app/core/utils/app_exception.dart';
import 'package:hamme_app/features/interactions/domain/repositories/interaction_repository.dart';
import 'package:hamme_app/models/interaction_result.dart';
import 'package:hamme_app/models/interaction_type.dart';
import 'package:hamme_app/providers/auth_providers.dart';
import 'package:hamme_app/providers/deferred_interaction_provider.dart';
import 'package:hamme_app/providers/interaction_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingRepository implements InteractionRepository {
  _FailingRepository(this.error);

  final Object error;
  int finalizeCalls = 0;

  @override
  Future<InteractionResult> finalizeInteraction(String token) async {
    finalizeCalls++;
    throw error;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  setUp(() {
    dotenv.loadFromString(envString: 'APP_HOST=app.hamme.link');
  });

  group('parseDeepLink', () {
    test('reads a reveal link', () {
      final payload = parseDeepLink(Uri.parse('hamme://reveal/tok123'))!;
      expect(payload.token, 'tok123');
      expect(payload.shareCode, isNull);
    });

    test('reads an open link', () {
      final payload =
          parseDeepLink(
            Uri.parse('hamme://open?token=t1&code=ABC&type=ameny'),
          )!;
      expect(payload.token, 't1');
      expect(payload.shareCode, 'ABC');
      expect(payload.type, InteractionType.frenemy);
    });

    test('treats empty parameters as missing', () {
      final payload = parseDeepLink(Uri.parse('hamme://open?token=&code='))!;
      expect(payload.isEmpty, isTrue);
    });

    test('reads a web profile link on the app host only', () {
      expect(
        parseDeepLink(Uri.parse('https://app.hamme.link/u/XYZ'))!.shareCode,
        'XYZ',
      );
      expect(parseDeepLink(Uri.parse('https://example.com/u/XYZ')), isNull);
      expect(parseDeepLink(Uri.parse('hamme://other')), isNull);
    });
  });

  group('ConsumedRevealTokens', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('remembers used tokens across reads', () async {
      expect(await ConsumedRevealTokens.contains('a'), isFalse);
      await ConsumedRevealTokens.add('a');
      expect(await ConsumedRevealTokens.contains('a'), isTrue);
    });

    test('keeps only the most recent tokens', () async {
      for (var i = 0; i < ConsumedRevealTokens.maxEntries + 5; i++) {
        await ConsumedRevealTokens.add('t$i');
      }
      expect(await ConsumedRevealTokens.contains('t0'), isFalse);
      expect(
        await ConsumedRevealTokens.contains(
          't${ConsumedRevealTokens.maxEntries + 4}',
        ),
        isTrue,
      );
    });
  });

  group('deferred finalizer', () {
    ProviderContainer makeContainer(_FailingRepository repository) {
      final container = ProviderContainer(
        overrides: [
          authStatusProvider.overrideWithValue(AuthStatus.authenticated),
          interactionRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);
      container.listen(deferredInteractionFinalizerProvider, (_, _) {});
      return container;
    }

    setUp(() {
      SharedPreferences.setMockInitialValues({'onboarding_complete': true});
    });

    test('a replayed, already used token shows no error and is recorded',
        () async {
      final repository = _FailingRepository(
        const AppException(
          'This reveal link has already been used',
          statusCode: 409,
        ),
      );
      final container = makeContainer(repository);
      await _settle();

      container.read(deferredInteractionTokenProvider.notifier).state =
          'used-token';
      container.read(deferredShareCodeProvider.notifier).state = 'ABC';
      await _settle();

      expect(repository.finalizeCalls, 1);
      expect(container.read(deferredInteractionErrorProvider), isNull);
      expect(container.read(deferredInteractionTokenProvider), isNull);
      expect(container.read(deferredShareCodeProvider), isNull);
      expect(await ConsumedRevealTokens.contains('used-token'), isTrue);
    });

    test('other terminal failures still explain what happened', () async {
      final repository = _FailingRepository(
        const AppException('This reveal link has expired', statusCode: 410),
      );
      final container = makeContainer(repository);
      await _settle();

      container.read(deferredInteractionTokenProvider.notifier).state =
          'expired-token';
      await _settle();

      expect(
        container.read(deferredInteractionErrorProvider),
        'This reveal link has expired. Ask for a new one.',
      );
      expect(await ConsumedRevealTokens.contains('expired-token'), isTrue);
    });
  });
}
