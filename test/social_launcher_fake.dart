import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records the links the app opens, instead of opening them.
List<String> recordOpenedLinks({
  required bool appInstalled,
  PlatformException? error,
}) {
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  final opened = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'canLaunch') return appInstalled;
    if (error != null) throw error;
    if (call.method == 'launch') {
      opened.add((call.arguments as Map)['url'] as String);
    }
    return true;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return opened;
}
