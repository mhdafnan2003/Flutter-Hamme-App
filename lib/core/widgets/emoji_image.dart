import 'package:flutter/material.dart';

/// Apple-style pictures of the emojis in the design. A typed emoji uses the
/// phone's own drawing, which looks different on Android.
const Map<String, String> _emojiAssets = {
  '😍': 'assets/icons/emoji_crush.png',
  '🤝': 'assets/icons/emoji_friend.png',
  '😈': 'assets/icons/emoji_frenemy.png',
  '👀': 'assets/icons/emoji_eyes.png',
  '🥺': 'assets/icons/emoji_pleading.png',
  '😭': 'assets/icons/emoji_crying.png',
  '😳': 'assets/icons/emoji_flushed_face.png',
  '🎉': 'assets/icons/emoji_party.png',
  '👈': 'assets/icons/emoji_pointing_left.png',
  '👆': 'assets/icons/inbox_pointing_up.png',
  '❤️': 'assets/icons/emoji_heart.png',
  '🔗': 'assets/icons/emoji_link.png',
  '⚡': 'assets/images/pro/high_voltage.png',
  '🔓': 'assets/images/pro/unlocked.png',
};

final RegExp _emojiPattern = RegExp(
  _emojiAssets.keys.map(RegExp.escape).join('|'),
);

/// One emoji, drawn the same on iPhone and Android.
class EmojiImage extends StatelessWidget {
  const EmojiImage({required this.emoji, this.size = 24, super.key});

  final String emoji;
  final double size;

  @override
  Widget build(BuildContext context) {
    final asset = _emojiAssets[emoji];
    if (asset == null) {
      return Text(
        emoji,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: size, height: 1),
      );
    }
    return Image.asset(
      asset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
    );
  }
}

/// A [Text] whose emojis look the same on iPhone and Android. Screen readers
/// still get the plain [data].
class EmojiText extends StatelessWidget {
  const EmojiText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final fontSize =
        style?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 14;
    final spans = <InlineSpan>[];
    data.splitMapJoin(
      _emojiPattern,
      onMatch: (match) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            // Apple's emojis are a little larger than the letters.
            child: EmojiImage(emoji: match[0]!, size: fontSize * 1.2),
          ),
        );
        return '';
      },
      onNonMatch: (text) {
        if (text.isNotEmpty) spans.add(TextSpan(text: text));
        return '';
      },
    );
    return Text.rich(
      TextSpan(children: spans),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      semanticsLabel: data,
    );
  }
}
