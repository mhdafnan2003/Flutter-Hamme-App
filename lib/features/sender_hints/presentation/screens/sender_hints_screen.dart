import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../core/utils/app_exception.dart';
import '../../../../models/match_record.dart';
import '../../../../utils/constants/fonts.dart';
import '../../../safety/domain/models/safety_target.dart';
import '../../../safety/presentation/widgets/safety_actions.dart';
import '../../data/sender_hints_remote_data_source.dart';
import '../../domain/sender_hints.dart';
import '../widgets/sender_hints_map.dart';
import '../widgets/sender_hints_pro_badge.dart';

const Color _sectionLabel = Color(0xFF868B94);
const Color _cardFill = Color(0xFFF6F7F9);
const Color _iconCircle = Color(0xFFE7EBEE);
const Color _valueText = Color(0xFF53565B);
const Color _blockRed = Color(0xFFFF0000);

const String _iconDir = 'assets/icons/sender_hints';

/// Pro "Sender hints" for an anonymous web-vote match (design "iPhone 16 -
/// 204"). Opened only for Pro users; the backend checks Pro again and this
/// screen hands over to the Pro page if it says no.
///
/// Pops with `true` when the user reported or blocked the voter, so the match
/// screen underneath can close too.
class SenderHintsScreen extends ConsumerWidget {
  const SenderHintsScreen({super.key, required this.match});

  final MatchRecord match;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hints = ref.watch(senderHintsProvider(match.id));

    ref.listen(senderHintsProvider(match.id), (_, next) {
      final error = next.error;
      if (error is AppException &&
          error.statusCode == 403 &&
          error.code == kSenderHintsProRequiredCode) {
        // The plan ended or was never active on the server: offer Pro.
        context.pushReplacement('/pro');
      }
    });

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const _Header(),
            Expanded(
              child: hints.when(
                loading:
                    () => const Center(child: CupertinoActivityIndicator()),
                error:
                    (error, _) => _Body(
                      match: match,
                      message: _ErrorMessage(
                        onRetry:
                            () => ref.invalidate(senderHintsProvider(match.id)),
                      ),
                    ),
                data:
                    (value) =>
                        value.available
                            ? _Body(match: match, hints: value)
                            : _Body(
                              match: match,
                              message: const _NoHintsMessage(),
                            ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 63,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 12,
            child: Semantics(
              button: true,
              label: 'Back',
              child: GestureDetector(
                key: const Key('sender-hints-back'),
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: SvgPicture.asset(
                      'assets/icons/icon_line/profile_chevron_left.svg',
                      width: 24,
                      height: 24,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const Text(
            'Sender hints',
            style: TextStyle(
              fontFamily: TFonts.nunito,
              fontSize: 20,
              height: 27 / 20,
              fontWeight: FontWeight.w800,
              color: Colors.black,
            ),
          ),
          const Positioned(right: 18, child: SenderHintsProBadge()),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.match, this.hints, this.message});

  final MatchRecord match;
  final SenderHints? hints;
  final Widget? message;

  @override
  Widget build(BuildContext context) {
    final phone = hints?.phone;
    final location = hints?.location;
    final phoneRows = <Widget>[
      if (phone?.phoneType != null)
        _HintRow(icon: 'phone', label: 'Phone type', value: phone!.phoneType!),
      if (phone?.version != null)
        _HintRow(icon: 'version', label: 'Version', value: phone!.version!),
      if (phone?.carrier != null)
        _HintRow(icon: 'carrier', label: 'Carrier/isp', value: phone!.carrier!),
      if (phone?.sentFrom == 'web')
        const _HintRow(icon: 'globe', label: 'Sent from', value: 'Web Browser'),
      if (phone?.sentAt != null)
        _HintRow(
          icon: 'clock',
          label: 'Sent at',
          value: _formatSentAt(phone!.sentAt!),
        ),
    ];
    final showMap = SenderHintsMap.canShow(location);
    final locationLabel = location?.label;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        if (message != null) ...[message!, const SizedBox(height: 24)],
        if (phoneRows.isNotEmpty) ...[
          const _SectionLabel('Phone'),
          _Card(children: phoneRows),
          const SizedBox(height: 24),
        ],
        if (location != null && (showMap || locationLabel != null)) ...[
          const _SectionLabel('Location'),
          _LocationCard(location: location, showMap: showMap),
          const SizedBox(height: 24),
        ],
        const _SectionLabel('Safety'),
        _Card(
          children: [
            _HintRow(
              key: const Key('sender-hints-report'),
              icon: 'report',
              label: 'Report user',
              onTap: () => _report(context),
            ),
            _HintRow(
              key: const Key('sender-hints-block'),
              icon: 'block',
              label: 'Block user',
              labelColor: _blockRed,
              onTap: () => _block(context),
            ),
          ],
        ),
      ],
    );
  }

  // The same report and block flows as everywhere else (App Review 1.2): the
  // anonymous voter is acted on through the vote, never by identity.
  void _report(BuildContext context) => reportSafetyTarget(
    context,
    SafetyTarget.match(match),
    onRemoved: () => _leave(context),
  );

  void _block(BuildContext context) => blockSafetyTarget(
    context,
    SafetyTarget.match(match),
    onRemoved: () => _leave(context),
  );

  void _leave(BuildContext context) {
    if (!context.mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isCurrent) Navigator.of(context).pop(true);
  }
}

String _formatSentAt(DateTime sentAt) =>
    '${DateFormat.yMd().format(sentAt)}, ${DateFormat('h:mma').format(sentAt)}';

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 20, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontFamily: TFonts.nunito,
          fontSize: 16,
          height: 22 / 16,
          fontWeight: FontWeight.w700,
          color: _sectionLabel,
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _cardFill,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(children: children),
    );
  }
}

class _IconCircle extends StatelessWidget {
  const _IconCircle({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: const BoxDecoration(
        color: _iconCircle,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: child,
    );
  }
}

class _HintRow extends StatelessWidget {
  const _HintRow({
    super.key,
    required this.icon,
    required this.label,
    this.value,
    this.labelColor = Colors.black,
    this.onTap,
  });

  final String icon;
  final String label;
  final String? value;
  final Color labelColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 15),
        child: Row(
          children: [
            _IconCircle(
              child: SvgPicture.asset(
                '$_iconDir/$icon.svg',
                width: 20,
                height: 20,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: TextStyle(
                fontFamily: TFonts.nunito,
                fontSize: 16,
                height: 22 / 16,
                fontWeight: FontWeight.w700,
                color: labelColor,
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  value!,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: TFonts.nunito,
                    fontSize: 16,
                    height: 22 / 16,
                    fontWeight: FontWeight.w700,
                    color: _valueText,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return Semantics(button: true, child: InkWell(onTap: onTap, child: row));
  }
}

class _LocationCard extends StatelessWidget {
  const _LocationCard({required this.location, required this.showMap});

  final SenderLocationHints location;
  final bool showMap;

  @override
  Widget build(BuildContext context) {
    final label = location.label;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: ColoredBox(
        color: _cardFill,
        child: Column(
          children: [
            if (showMap)
              SizedBox(
                key: const Key('sender-hints-map'),
                height: 160,
                width: double.infinity,
                child: SenderHintsMap(location: location),
              ),
            if (label != null)
              SizedBox(
                height: 61,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      _IconCircle(
                        child: Image.asset(
                          '$_iconDir/pushpin.png',
                          width: 23,
                          height: 23,
                          filterQuality: FilterQuality.high,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          label,
                          key: const Key('sender-hints-place'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: TFonts.nunito,
                            fontSize: 16,
                            height: 22 / 16,
                            fontWeight: FontWeight.w700,
                            color: Colors.black,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NoHintsMessage extends StatelessWidget {
  const _NoHintsMessage();

  @override
  Widget build(BuildContext context) {
    return const _Message(
      title: 'No hints for this match',
      body:
          'Hints are only collected for votes sent from the web page after '
          'hints were added.',
    );
  }
}

class _ErrorMessage extends StatelessWidget {
  const _ErrorMessage({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return _Message(
      title: "Couldn't load hints",
      body: 'Check your connection and try again.',
      action: CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: onRetry,
        child: const Text(
          'Try again',
          style: TextStyle(
            fontFamily: TFonts.nunito,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.title, required this.body, this.action});

  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardFill,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontFamily: TFonts.nunito,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Colors.black,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: const TextStyle(
              fontFamily: TFonts.nunito,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: _valueText,
            ),
          ),
          if (action != null) action!,
        ],
      ),
    );
  }
}
