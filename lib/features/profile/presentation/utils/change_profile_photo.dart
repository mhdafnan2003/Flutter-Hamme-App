import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../providers/api_providers.dart';
import '../../../../providers/auth_providers.dart';
import '../../../../providers/onboarding_providers.dart';
import '../../../../providers/profile_providers.dart';
import '../../../../utils/popups/app_snack_bar.dart';
import '../../data/datasources/profile_remote_data_source.dart';
import '../../data/datasources/upload_remote_data_source.dart';

/// True while a profile photo change (picker or upload) is running, so every
/// place that shows the photo can show progress and ignore further taps.
final profilePhotoChangeInProgressProvider = StateProvider<bool>((_) => false);

const int _maxImageBytes = 10 * 1024 * 1024;
const Set<String> _allowedExtensions = {'jpeg', 'jpg', 'png', 'webp'};

/// Lets the signed-in user replace their profile photo: opens the system
/// photo picker, uploads the pick and updates the profile everywhere.
///
/// App Review 5.1.1(iv): the picker opens DIRECTLY. Never put a custom
/// permission prompt, dialog or explanation in front of it; explain only
/// after a failure.
///
/// Returns true when the photo was changed.
Future<bool> changeProfilePhoto(BuildContext context, WidgetRef ref) async {
  final inProgress = ref.read(profilePhotoChangeInProgressProvider.notifier);
  // A second picker while one is open throws.
  if (inProgress.state) return false;
  inProgress.state = true;

  // Read before any await so the result still lands if the page closes.
  final apiService = ref.read(apiServiceProvider);
  final draftNotifier = ref.read(onboardingDraftProvider.notifier);
  final authController = ref.read(authControllerProvider.notifier);
  final container = ProviderScope.containerOf(context, listen: false);

  void show(String message, AppSnackBarType type) {
    if (context.mounted) AppSnackBar.show(context, message, type: type);
  }

  try {
    final XFile? image;
    try {
      // The server stores at most 1024 px (JPEG, quality 80), so a larger
      // image only costs upload time.
      image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 80,
        maxWidth: 1024,
        maxHeight: 1024,
        requestFullMetadata: false,
      );
    } on PlatformException {
      show(
        'Could not open your photos. Check photo access for Hamme in your '
        'device settings and try again.',
        AppSnackBarType.error,
      );
      return false;
    }
    // Cancelled: changing the photo is optional, so nothing to explain.
    if (image == null) return false;

    final fileName = image.name.isNotEmpty ? image.name : 'profile.jpg';
    final extension =
        fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
    if (!_allowedExtensions.contains(extension)) {
      show(
        'Please upload a JPG, JPEG, PNG, or WEBP image.',
        AppSnackBarType.error,
      );
      return false;
    }

    final bytes = await image.readAsBytes();
    if (bytes.length > _maxImageBytes) {
      show('Image size must be less than 10 MB.', AppSnackBarType.error);
      return false;
    }

    final imageUrl = await UploadRemoteDataSource(
      apiService,
    ).uploadProfileImageBytes(bytes: bytes, filename: fileName);
    // PATCH /profiles/me returns the updated user, so no refetch is needed.
    final updatedUser = await ProfileRemoteDataSource(
      apiService,
    ).updateMe(avatarUrl: imageUrl);
    // The home card reads the draft, the Profile page the session.
    await draftNotifier.setProfileImageUrl(imageUrl);
    authController.setUser(updatedUser);
    container.invalidate(currentProfileProvider);
    show('Profile photo updated!', AppSnackBarType.success);
    return true;
  } catch (_) {
    show(
      'Could not update your profile photo. Please try again.',
      AppSnackBarType.error,
    );
    return false;
  } finally {
    inProgress.state = false;
  }
}
