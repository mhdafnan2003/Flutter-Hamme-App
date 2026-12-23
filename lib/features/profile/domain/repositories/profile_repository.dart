import '../../../../models/app_user.dart';

abstract interface class ProfileRepository {
  Future<AppUser> getMe();

  Future<AppUser> getPublicProfile(String shareCode);

  /// Whether the signed-in user's poll link is paused.
  Future<bool> getLinkPaused();

  /// Pauses or resumes the signed-in user's poll link; returns the saved
  /// state.
  Future<bool> setLinkPaused(bool paused);
}
