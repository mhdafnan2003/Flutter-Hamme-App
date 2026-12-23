import '../../../../core/services/api_service.dart';
import '../../../../models/app_user.dart';

class ProfileRemoteDataSource {
  ProfileRemoteDataSource(this._apiService);

  final ApiService _apiService;

  Future<AppUser> getMe() async {
    final response =
        await _apiService.get('/profiles/me', authenticated: true)
            as Map<String, dynamic>;
    return AppUser.fromJson(response['user'] as Map<String, dynamic>);
  }

  Future<AppUser> getPublicProfile(String shareCode) async {
    final response =
        await _apiService.get('/profiles/public/$shareCode')
            as Map<String, dynamic>;
    return AppUser.fromJson(response['user'] as Map<String, dynamic>);
  }

  Future<AppUser> updateMe({
    String? name,
    String? instagramId,
    String? snapchatId,
    String? username,
    String? avatarUrl,
  }) async {
    final body = <String, dynamic>{};
    if (name != null && name.isNotEmpty) body['name'] = name;
    if (instagramId != null && instagramId.isNotEmpty) {
      body['instagramId'] = instagramId;
    }
    if (snapchatId != null && snapchatId.isNotEmpty) {
      body['snapchatId'] = snapchatId;
    }
    if (username != null && username.isNotEmpty) body['username'] = username;
    if (avatarUrl != null && avatarUrl.isNotEmpty) {
      body['avatarUrl'] = avatarUrl;
    }

    final response =
        await _apiService.patch('/profiles/me', body: body, authenticated: true)
            as Map<String, dynamic>;
    return AppUser.fromJson(response['user'] as Map<String, dynamic>);
  }

  /// Whether the signed-in user's poll link is paused (it then takes no new
  /// reactions). A response without the field means not paused.
  Future<bool> getLinkPaused() async {
    final response = await _apiService.get('/profiles/me', authenticated: true);
    return linkPausedFrom(response);
  }

  /// Pauses or resumes the signed-in user's poll link. Returns the state the
  /// server saved.
  Future<bool> setLinkPaused(bool paused) async {
    final response = await _apiService.patch(
      '/profiles/me/link-pause',
      body: {'paused': paused},
      authenticated: true,
    );
    return linkPausedFrom(response);
  }

  /// Reads `linkPaused` from a profile response, on its `user` object or at
  /// the top level. Missing or not a bool means false.
  static bool linkPausedFrom(Object? response) {
    if (response is! Map) return false;
    final user = response['user'];
    if (user is Map && user['linkPaused'] is bool) {
      return user['linkPaused'] as bool;
    }
    return response['linkPaused'] == true;
  }

  /// Records that the signed-in user agreed to Terms of Use / Community
  /// Guidelines [version]. Returns the updated user.
  Future<AppUser> acceptTerms({required int version}) async {
    final response =
        await _apiService.post(
              '/profiles/me/terms',
              body: {'version': version},
              authenticated: true,
            )
            as Map<String, dynamic>;
    return AppUser.fromJson(response['user'] as Map<String, dynamic>);
  }

  /// The signed-in user's notification settings as stored on the server
  /// (`matches`, `messages`, `reminders`).
  Future<Map<String, bool>> getNotificationSettings() async {
    final response =
        await _apiService.get('/profiles/me/notifications', authenticated: true)
            as Map<String, dynamic>;
    return _notificationSettingsFrom(response);
  }

  /// Saves the given notification settings; the server only sends the pushes
  /// that are on. Returns all settings after the change.
  Future<Map<String, bool>> updateNotificationSettings(
    Map<String, bool> changes,
  ) async {
    final response =
        await _apiService.patch(
              '/profiles/me/notifications',
              body: changes,
              authenticated: true,
            )
            as Map<String, dynamic>;
    return _notificationSettingsFrom(response);
  }

  static Map<String, bool> _notificationSettingsFrom(
    Map<String, dynamic> response,
  ) {
    final settings = response['notifications'];
    if (settings is! Map) return const {};
    return {
      for (final entry in settings.entries)
        if (entry.value is bool) entry.key.toString(): entry.value as bool,
    };
  }

  /// Permanently deletes the signed-in user's Hamme profile and its data.
  Future<void> deleteMe() async {
    await _apiService.delete('/profiles/me', authenticated: true);
  }

  /// Registers (or refreshes) this device's push token for the signed-in user.
  /// [utcOffsetMinutes] (the device's offset from UTC) lets the server send
  /// "Reminders to post" at a sensible local time.
  Future<void> registerDeviceToken({
    required String token,
    required String platform,
    int? utcOffsetMinutes,
  }) async {
    await _apiService.put(
      '/profiles/device-token',
      body: {
        'token': token,
        'platform': platform,
        if (utcOffsetMinutes != null) 'utcOffsetMinutes': utcOffsetMinutes,
      },
      authenticated: true,
    );
  }

  /// Removes a push token, e.g. on logout, so a signed-out device stops
  /// receiving another account's notifications.
  Future<void> unregisterDeviceToken(String token) async {
    await _apiService.delete(
      '/profiles/device-token',
      body: {'token': token},
      authenticated: true,
    );
  }
}
