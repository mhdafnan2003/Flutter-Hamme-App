import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/core/widgets/emoji_image.dart';

void main() {
  testWidgets('EmojiText draws every emoji as an image', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Column(
          children: [
            EmojiText('Friend🤝 Crush❤️ Frenemy😈'),
            EmojiText("you'll never know 😭"),
            EmojiText('Mutual👀 back⚡ Unlocked🔓 Pro! 🎉 😳😍🥺👈👆🔗'),
          ],
        ),
      ),
    );

    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images, hasLength(14));
    for (final image in images) {
      final provider = image.image;
      final asset =
          provider is ResizeImage ? provider.imageProvider : provider;
      expect(File((asset as AssetImage).assetName).existsSync(), isTrue);
    }
    for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
      expect(
        text.text.toPlainText(includePlaceholders: false),
        isNot(matches(RegExp(r'[\u2600-\u27BF]|[\uD83C-\uD83E]'))),
      );
    }
  });
}
