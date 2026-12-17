import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers reveal tokens this install has already finalized (or that the
/// server rejected for good), across launches.
///
/// A reveal token is single use. Without this record the same token came back
/// after the app restarted — Play hands the install referrer back on every
/// cold start, and a link can be redelivered — and each replay re-sent
/// POST /interactions/finalize and showed "This reveal link has already been
/// used".
class ConsumedRevealTokens {
  ConsumedRevealTokens._();

  static const String storageKey = 'consumed_reveal_tokens_v1';

  /// Keep the list small; tokens expire within minutes anyway.
  static const int maxEntries = 50;

  static Future<bool> contains(String token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(storageKey) ?? const []).contains(token);
    } catch (e) {
      debugPrint('[DeepLink] could not read consumed tokens: $e');
      return false;
    }
  }

  static Future<void> add(String token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tokens = List<String>.of(prefs.getStringList(storageKey) ?? const [])
        ..remove(token)
        ..add(token);
      if (tokens.length > maxEntries) {
        tokens.removeRange(0, tokens.length - maxEntries);
      }
      await prefs.setStringList(storageKey, tokens);
    } catch (e) {
      debugPrint('[DeepLink] could not record consumed token: $e');
    }
  }
}
