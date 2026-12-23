import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/core/utils/social_launcher.dart';

import 'social_launcher_fake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('prefers Instagram and falls back to Snapchat', () {
    expect(
      SocialAccounts(instagram: 'ava', snapchat: 'ava_snap').preferred,
      SocialPlatform.instagram,
    );
    expect(
      SocialAccounts(instagram: ' @ ', snapchat: '@ava_snap').preferred,
      SocialPlatform.snapchat,
    );
    expect(SocialAccounts(instagram: '', snapchat: null).preferred, isNull);
    expect(SocialAccounts(instagram: 'ava').hasBoth, isFalse);
    expect(SocialAccounts(instagram: 'a', snapchat: 'b').hasBoth, isTrue);
  });

  test('opens the app when installed, otherwise the website', () async {
    final opened = recordOpenedLinks(appInstalled: true);
    final accounts = SocialAccounts(instagram: '@ava', snapchat: 'ava_snap');
    await accounts.open(SocialPlatform.instagram);
    await accounts.open(SocialPlatform.snapchat);
    expect(opened, [
      'instagram://user?username=ava',
      'snapchat://add/ava_snap',
    ]);

    final web = recordOpenedLinks(appInstalled: false);
    await accounts.open(SocialPlatform.instagram);
    await accounts.open(SocialPlatform.snapchat);
    expect(web, [
      'https://www.instagram.com/ava/',
      'https://www.snapchat.com/add/ava_snap',
    ]);
  });

  test('opens the website when the installed app refuses the link', () async {
    final opened = recordOpenedLinks(appInstalled: true, appRefuses: true);
    final accounts = SocialAccounts(instagram: 'ava', snapchat: 'ava_snap');
    expect(await accounts.open(SocialPlatform.instagram), isTrue);
    expect(await accounts.open(SocialPlatform.snapchat), isTrue);
    expect(opened, [
      'https://www.instagram.com/ava/',
      'https://www.snapchat.com/add/ava_snap',
    ]);
  });

  testWidgets('says so when nothing could be opened', (tester) async {
    recordOpenedLinks(appInstalled: true, error: PlatformException(code: 'x'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder:
                (context) => TextButton(
                  onPressed:
                      () => SocialAccounts(
                        instagram: 'ava',
                      ).openOrExplain(context, SocialPlatform.instagram),
                  child: const Text('Open'),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Could not open Instagram.'), findsOneWidget);
  });

  test('a missing account or a failing link does not throw', () async {
    final opened = recordOpenedLinks(appInstalled: true);
    await SocialAccounts().open(SocialPlatform.instagram);
    expect(opened, isEmpty);

    recordOpenedLinks(appInstalled: true, error: PlatformException(code: 'x'));
    await SocialAccounts(instagram: 'ava').open(SocialPlatform.instagram);
  });
}
