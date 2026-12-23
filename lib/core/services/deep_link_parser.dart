import '../../models/interaction_type.dart';
import '../constants/app_constants.dart';

/// What an incoming Hamme link asks the app to do.
class DeepLinkPayload {
  const DeepLinkPayload({this.token, this.shareCode, this.type});

  /// One-time reveal token, finalized once the user is signed in.
  final String? token;
  final String? shareCode;
  final InteractionType? type;

  bool get isEmpty => token == null && shareCode == null && type == null;
}

/// Reads `hamme://reveal/<token>`, `hamme://open?token=&code=&type=` and
/// `https://<app host>/u/<code>`. Returns null for any other link.
DeepLinkPayload? parseDeepLink(Uri uri) {
  if (uri.scheme == 'hamme') {
    if (uri.host == 'reveal') {
      final token = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
      return DeepLinkPayload(token: _nonEmpty(token));
    }
    if (uri.host == 'open') {
      return DeepLinkPayload(
        token: _nonEmpty(uri.queryParameters['token']),
        shareCode: _nonEmpty(uri.queryParameters['code']),
        type: parseInteractionType(uri.queryParameters['type']),
      );
    }
    return null;
  }

  if (uri.scheme == 'https' && AppConstants.isAppHost(uri.host)) {
    final segments = uri.pathSegments;
    if (segments.length >= 2 && segments[0] == 'u') {
      return DeepLinkPayload(shareCode: _nonEmpty(segments[1]));
    }
  }
  return null;
}

InteractionType? parseInteractionType(String? value) {
  if (value == null || value.isEmpty) return null;
  switch (value.toLowerCase()) {
    case 'crush':
      return InteractionType.crush;
    case 'friend':
      return InteractionType.friend;
    case 'frenemy':
    case 'ameny':
      return InteractionType.frenemy;
    default:
      return null;
  }
}

String? _nonEmpty(String? value) =>
    value == null || value.isEmpty ? null : value;
