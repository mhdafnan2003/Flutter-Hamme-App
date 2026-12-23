import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import 'api_providers.dart';

/// Hamme's Instagram page as set in the admin panel, or [kHammeInstagramUrl]
/// when nothing is set or the server can't be reached.
final hammeInstagramUrlProvider = FutureProvider.autoDispose<String>((
  ref,
) async {
  try {
    final response = await ref.watch(apiServiceProvider).get('/app-links');
    return instagramUrlFrom(response) ?? kHammeInstagramUrl;
  } catch (_) {
    return kHammeInstagramUrl;
  }
});

/// The Instagram address in the server's answer; null for anything else.
String? instagramUrlFrom(Object? response) {
  final value = response is Map ? response['instagramUrl'] : null;
  final url = value is String ? Uri.tryParse(value) : null;
  final trusted = url?.scheme == 'https' && url?.host == 'www.instagram.com';
  return trusted ? url.toString() : null;
}
