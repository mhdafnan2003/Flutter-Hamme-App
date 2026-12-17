import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/api_service.dart';
import '../../../providers/api_providers.dart';
import '../domain/sender_hints.dart';

/// Error code the backend sends (403) when the requester has no active Pro.
const String kSenderHintsProRequiredCode = 'PRO_REQUIRED';

class SenderHintsRemoteDataSource {
  SenderHintsRemoteDataSource(this._apiService);

  final ApiService _apiService;

  /// Hints for one of the signed-in user's matches. The backend checks that
  /// the user owns the match and has Pro; throws an AppException otherwise.
  Future<SenderHints> getSenderHints(String matchId) async {
    final response =
        await _apiService.get(
              '/interactions/matches/${Uri.encodeComponent(matchId)}/sender-hints',
              authenticated: true,
            )
            as Map<String, dynamic>;
    final hints = response['hints'];
    if (hints is! Map<String, dynamic>) {
      return const SenderHints(available: false);
    }
    return SenderHints.fromJson(hints);
  }
}

final senderHintsRemoteDataSourceProvider =
    Provider<SenderHintsRemoteDataSource>(
      (ref) => SenderHintsRemoteDataSource(ref.watch(apiServiceProvider)),
    );

/// Hints for the match with this id. Not cached past the screen: they are
/// only fetched when the user opens them.
final senderHintsProvider = FutureProvider.autoDispose
    .family<SenderHints, String>(
      (ref, matchId) => ref
          .watch(senderHintsRemoteDataSourceProvider)
          .getSenderHints(matchId),
    );
