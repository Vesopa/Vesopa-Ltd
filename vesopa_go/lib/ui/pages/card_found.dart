/// Whose card it was, or what is on it (owner's design "CardFound",
/// 2026-12-23): the person, their card, what it gives them on this sale, and
/// one button. A gift card's balance is the same page. A membership that has
/// ended, a card nobody has and a line that is down each say so in plain
/// words, with a way on.
library;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../data/models.dart';
import '../../data/session.dart';
import '../clerk_chip.dart' show initialsOf;
import '../go_frame.dart' show VenueMark;
import '../product_photo.dart' show photoUrl;
import '../theme.dart';
import '../tv.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// 1,240, or 12.5 at a venue whose points come in parts.
String pointsText(num points) {
  final whole = points % 1 == 0;
  final s = whole ? points.toInt().toString() : points.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
  final dot = s.indexOf('.');
  final front = dot < 0 ? s : s.substring(0, dot);
  return front.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},') + (dot < 0 ? '' : s.substring(dot));
}

/// One thing to press on the page.
typedef CardAction = ({String words, IconData? icon, VoidCallback onPressed});

/// A member, found: put them on the sale, or read another card.
class MemberFound extends StatelessWidget {
  const MemberFound({super.key, required this.member, required this.earns, required this.onAdd, required this.onNot, this.onLink, this.linkWords, this.note, this.noteGood = false});
  final Member member;

  /// What this sale earns them, by the till's own rule; 0 with nothing on it.
  final int earns;
  final VoidCallback onAdd;
  final VoidCallback onNot;

  /// Give them the card just tapped on the Vesopa Reader, which is nobody's yet.
  final VoidCallback? onLink;
  final String? linkWords;

  /// What that came to: linked ([noteGood]), or why not.
  final String? note;
  final bool noteGood;

  @override
  Widget build(BuildContext context) {
    final m = member;
    final date = m.expiry;
    return _Page(
      face: _Face(name: m.name, photo: m.photo),
      title: m.name,
      badge: date != null ? tr('Membership is fine') : (m.schemeName.isEmpty ? tr('Loyalty member') : m.schemeName),
      card: _VenueCard(
        head: tr('Points'),
        value: pointsText(m.pointsBalance),
        foot: [
          if (m.number.isNotEmpty) m.number,
          if (date != null) tr('to {0}', [MaterialLocalizations.of(context).formatMonthYear(date)]),
        ],
        code: m.code,
      ),
      rows: [
        if (m.discountType == 'percent' && m.discountValue > 0) (tr('Their discount'), tr('{0}% off', [m.discountValue])),
        if (m.discountType == 'amount' && m.discountValue > 0) (tr('Their discount'), tr('{0} off', [money(m.discountValue)])),
        if (earns > 0) (tr('This sale earns'), tr('{0} points', [pointsText(earns)])),
        if (m.balanceWorthMinor > 0) (tr('Their points are worth'), money(m.balanceWorthMinor)),
      ],
      note: note,
      noteGood: noteGood,
      first: (words: tr('Add to sale'), icon: Icons.add_rounded, onPressed: onAdd),
      more: [
        if (onLink != null) (words: linkWords ?? '', icon: Icons.nfc_rounded, onPressed: onLink!),
        (words: tr('Not them'), icon: null, onPressed: onNot),
      ],
    );
  }
}

/// A member whose membership has run out: the till refuses the card, so there
/// is no "Add to sale" here either.
class MembershipEnded extends StatelessWidget {
  const MembershipEnded({super.key, required this.member, required this.ways});
  final Member member;
  final CardWays ways;

  @override
  Widget build(BuildContext context) {
    final m = member;
    final on = MaterialLocalizations.of(context).formatShortDate(m.expiry!);
    return _Page(
      face: _Face(name: m.name, photo: m.photo, quiet: true),
      title: m.name,
      badge: tr('Membership has ended'),
      bad: true,
      words: tr('It ended on {0}. Renew it first, then they can use their card.', [on]),
      first: (words: tr('Try another card'), icon: Icons.qr_code_scanner_rounded, onPressed: ways.again),
      more: ways.others,
    );
  }
}

/// The ways on from a card that came to nothing.
class CardWays {
  const CardWays({required this.again, required this.byName, required this.byNumber});
  final VoidCallback again;
  final VoidCallback? byName;
  final VoidCallback byNumber;

  List<CardAction> get others => [
        if (byName != null) (words: tr('Find by name'), icon: Icons.search_rounded, onPressed: byName!),
        (words: tr('Type the number'), icon: Icons.keyboard_alt_outlined, onPressed: byNumber),
      ];
}

/// A card nobody here has.
class CardUnknown extends StatelessWidget {
  const CardUnknown({super.key, required this.code, required this.ways, this.gift = false});
  final String code;
  final CardWays ways;
  final bool gift;

  @override
  Widget build(BuildContext context) => _Page(
        face: const _Face(icon: Icons.help_outline_rounded, quiet: true),
        title: tr('We do not know this card'),
        words: gift ? tr('No gift card here has the number {0}.', [_short(code)]) : tr('Nobody here has the card {0}.', [_short(code)]),
        first: (words: tr('Try again'), icon: Icons.refresh_rounded, onPressed: ways.again),
        more: ways.others,
      );

  /// A QR can hold a whole web address: enough of it to recognise.
  static String _short(String s) => s.length <= 28 ? s : '${s.substring(0, 27)}…';
}

/// The back office could not be asked: the same card again, or another way.
class CardNotAsked extends StatelessWidget {
  const CardNotAsked({super.key, required this.why, required this.onRetry, required this.onAnother});
  final String why;
  final VoidCallback onRetry;
  final VoidCallback onAnother;

  @override
  Widget build(BuildContext context) => _Page(
        face: const _Face(icon: Icons.cloud_off_rounded, quiet: true),
        title: tr('The card could not be looked up'),
        words: why,
        first: (words: tr('Try again'), icon: Icons.refresh_rounded, onPressed: onRetry),
        more: [(words: tr('Read another card'), icon: null, onPressed: onAnother)],
      );
}

/// A gift card, as `/gift-cards/lookup` answers it.
class GiftCardFound extends StatelessWidget {
  const GiftCardFound({super.key, required this.card, required this.onDone, required this.onAnother});
  final Map<String, dynamic> card;
  final VoidCallback onDone;
  final VoidCallback onAnother;

  static int _minor(Object? v) => v is num ? v.toInt() : num.tryParse('${v ?? ''}')?.toInt() ?? 0;

  @override
  Widget build(BuildContext context) {
    final balance = _minor(card['balance_minor']);
    final available = card['available_minor'] == null ? balance : _minor(card['available_minor']);
    final code = '${card['code'] ?? ''}';
    final name = '${card['recipient_name'] ?? ''}'.trim();
    final why = '${card['reason'] ?? ''}'.trim();
    final until = DateTime.tryParse('${card['expires_on'] ?? ''}')?.toLocal();
    final expired = card['expired'] == true;
    final usable = !expired && card['redeemable'] != false && available > 0;
    return _Page(
      face: const _Face(icon: Icons.card_giftcard_rounded),
      title: tr('Gift card'),
      badge: usable ? tr('Ready to use') : (expired ? tr('Expired') : (available <= 0 && why.isEmpty ? tr('Nothing left on it') : tr('Cannot be used'))),
      bad: !usable,
      card: _VenueCard(
        head: tr('On the card'),
        value: money(available),
        foot: [
          if (code.isNotEmpty) code,
          if (until != null) tr('to {0}', [MaterialLocalizations.of(context).formatMonthYear(until)]),
        ],
        code: code,
      ),
      rows: [
        if (name.isNotEmpty) (tr('Name on it'), name),
        if (balance > available) (tr('Held by another bill'), money(balance - available)),
      ],
      words: why.isNotEmpty ? why : (usable ? tr('To spend it, choose Gift card when you take the payment.') : null),
      first: (words: tr('Done'), icon: Icons.check_rounded, onPressed: onDone),
      more: [(words: tr('Check another card'), icon: null, onPressed: onAnother)],
    );
  }
}

/// While the back office is asked. The camera is already let go.
class CardLooking extends StatelessWidget {
  const CardLooking({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox.square(dimension: 40, child: CircularProgressIndicator(color: context.goLimeInk)),
            const SizedBox(height: 16),
            Text(tr('Looking…'), style: Theme.of(context).textTheme.titleMedium),
          ]),
        ),
      );
}

// ---- The page all of them are drawn on ---------------------------------------------

class _Page extends StatelessWidget {
  const _Page({required this.face, required this.title, required this.first, this.badge, this.bad = false, this.card, this.rows = const [], this.words, this.note, this.noteGood = false, this.more = const []});
  final Widget face;
  final String title;
  final String? badge;
  final bool bad;
  final Widget? card;
  final List<(String, String)> rows;
  final String? words;

  /// What a button here came to: a card linked ([noteGood]), or why it was not.
  final String? note;
  final bool noteGood;
  final CardAction first;
  final List<CardAction> more;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    // A phone on its side: who on the left, what to do on the right.
    final beside = size.width > size.height && size.height < 560;
    final who = Column(mainAxisSize: MainAxisSize.min, children: [
      face,
      const SizedBox(height: 12),
      Semantics(
        header: true,
        liveRegion: true,
        child: Text(title, textAlign: TextAlign.center, style: t.headlineMedium?.copyWith(fontSize: size.shortestSide < 360 ? 26 : 32, height: 1.12, fontWeight: FontWeight.w700, letterSpacing: 0)),
      ),
      if (badge != null) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: (bad ? Tp.danger : Tp.lime).withValues(alpha: bad ? 0.14 : 0.24), borderRadius: BorderRadius.circular(20)),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              badge!,
              style: t.titleSmall?.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: bad ? (context.goDark ? const Color(0xFFFF8A8D) : const Color(0xFFB3272C)) : _onTint(context)),
            ),
          ),
        ),
      ],
    ]);
    final what = <Widget>[
      if (card != null) ...[card!, const SizedBox(height: 20)],
      if (rows.isNotEmpty) ...[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
          decoration: BoxDecoration(color: context.goCard, borderRadius: BorderRadius.circular(20)),
          child: Column(children: [
            for (final (i, (name, value)) in rows.indexed)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: i == 0 ? null : BoxDecoration(border: Border(top: BorderSide(color: context.goLine))),
                child: Row(children: [
                  Expanded(flex: 3, child: Text(name, style: t.bodyLarge?.copyWith(letterSpacing: 0))),
                  const SizedBox(width: 12),
                  Expanded(flex: 2, child: Text(value, textAlign: TextAlign.end, style: t.bodyLarge?.copyWith(letterSpacing: 0, fontWeight: FontWeight.w600, fontFeatures: Tp.tabular))),
                ]),
              ),
          ]),
        ),
        const SizedBox(height: 20),
      ],
      if (words != null) ...[
        Text(words!, textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(fontSize: 17, height: 1.4, letterSpacing: 0, color: context.goMuted)),
        const SizedBox(height: 20),
      ],
      if (note != null) ...[
        Semantics(
          liveRegion: true,
          child: Text(note!, textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600, color: noteGood ? context.goLimeInk : (context.goDark ? const Color(0xFFFF8A8D) : const Color(0xFFB3272C)))),
        ),
        const SizedBox(height: 16),
      ],
    ];
    final press = <Widget>[
      _first(context),
      for (final a in more) ...[
        const SizedBox(height: 10),
        if (a.icon == null)
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(64, 48), foregroundColor: Theme.of(context).colorScheme.onSurface, textStyle: t.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w600)),
            onPressed: a.onPressed,
            child: Text(a.words, textAlign: TextAlign.center),
          )
        else
          OutlinedButton.icon(onPressed: a.onPressed, icon: Icon(a.icon, size: 22), label: Text(a.words, textAlign: TextAlign.center)),
      ],
    ];
    return Scaffold(
      body: SafeArea(
        child: beside
            ? Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: _Middle(child: who)),
                  const SizedBox(width: 20),
                  Expanded(flex: 2, child: _Middle(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [...what, ...press]))),
                ]),
              )
            : LayoutBuilder(
                builder: (_, box) => SingleChildScrollView(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: box.maxHeight, maxWidth: 512),
                      child: IntrinsicHeight(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, (box.maxHeight * 0.047).clamp(16.0, 40.0), 16, 22),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [who, const SizedBox(height: 20), ...what, const Spacer(), ...press]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _first(BuildContext context) {
    final style = FilledButton.styleFrom(minimumSize: const Size(64, 60));
    final words = Text(first.words, textAlign: TextAlign.center);
    return FilledButton.icon(
      key: const ValueKey('card-first'),
      style: style,
      autofocus: GoDevice.remote.value,
      onPressed: first.onPressed,
      icon: first.icon == null ? null : Icon(first.icon, size: 24),
      label: words,
    );
  }
}

/// Words on the accent's own pale tint: the deep accent by day, the accent by night.
Color _onTint(BuildContext context) => context.goDark ? Tp.lime : Color.lerp(Tp.limeDeep, Colors.black, 0.35)!;

/// In the middle of what room there is, and scrolling when there is not enough.
class _Middle extends StatelessWidget {
  const _Middle({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Center(child: SingleChildScrollView(child: child));
}

/// Their photo, else their initials; an icon where there is nobody.
class _Face extends StatelessWidget {
  const _Face({this.name = '', this.photo = '', this.icon, this.quiet = false});
  final String name;
  final String photo;
  final IconData? icon;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final ink = quiet ? context.goMuted : _onTint(context);
    final letters = icon != null
        ? Icon(icon, size: 42, color: ink)
        : Text(initialsOf(name), textScaler: TextScaler.noScaling, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 33, fontWeight: FontWeight.w600, letterSpacing: 0, color: ink));
    return ExcludeSemantics(
      child: Container(
        width: 92,
        height: 92,
        alignment: Alignment.center,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(shape: BoxShape.circle, color: quiet ? context.goRaised : Color.alphaBlend(Tp.lime.withValues(alpha: 0.34), context.goCard)),
        child: photo.isEmpty
            ? letters
            : CachedNetworkImage(imageUrl: photoUrl(photo), width: 92, height: 92, fit: BoxFit.cover, placeholder: (_, _) => Center(child: letters), errorWidget: (_, _, _) => Center(child: letters)),
      ),
    );
  }
}

/// The card itself, dark on every theme, as the customer's own card is.
class _VenueCard extends ConsumerWidget {
  const _VenueCard({required this.head, required this.value, required this.foot, required this.code});
  final String head;
  final String value;
  final List<String> foot;
  final String code;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final venue = ref.watch(tapProvider.select((s) => s.venue?.name ?? ''));
    final logo = ref.watch(tapProvider.select((s) => s.config.markUrl != null));
    const pale = Color(0xFFC9CDBF);
    final small = MediaQuery.sizeOf(context).shortestSide < 380;
    final qr = small ? 84.0 : 104.0;
    return Container(
        key: const ValueKey('venue-card'),
        constraints: const BoxConstraints(minHeight: 176),
        padding: EdgeInsets.symmetric(horizontal: small ? 16 : 22, vertical: 20),
        decoration: BoxDecoration(color: context.goDark ? Tp.inkRaised : Tp.ink, borderRadius: BorderRadius.circular(24)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                // Their own logo; Vesopa's mark for a venue with none.
                if (logo) const VenueMark(height: 28, maxWidth: 40) else const SizedBox(width: 30, height: 21.5, child: CustomPaint(painter: _VPainter())),
                const SizedBox(width: 10),
                Expanded(child: Text(venue, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontSize: 15, height: 1.15, fontWeight: FontWeight.w600, color: Colors.white))),
              ]),
              const SizedBox(height: 14),
              Text(head, style: t.bodyMedium?.copyWith(letterSpacing: 0, color: pale)),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value, maxLines: 1, style: t.headlineLarge?.copyWith(fontSize: 40, height: 1.05, fontWeight: FontWeight.w700, color: Tp.lime, fontFeatures: Tp.tabular)),
              ),
              if (foot.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(foot.join(' · '), style: t.bodyMedium?.copyWith(fontSize: 15, letterSpacing: 0, color: const Color(0xFFE4E7DA))),
              ],
            ]),
          ),
          if (code.isNotEmpty) ...[
            const SizedBox(width: 14),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(Tp.radius)),
              child: SizedBox.square(dimension: qr, child: QrImageView(data: code, padding: EdgeInsets.zero, backgroundColor: Colors.white)),
            ),
          ],
        ]),
      );
  }
}

/// Vesopa's V, from the brand's own drawing, for a venue with no logo.
class _VPainter extends CustomPainter {
  const _VPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 46.35);
    void part(List<Offset> points, Color colour) => canvas.drawPath(Path()..addPolygon(points, true), Paint()..color = colour);
    part(const [Offset(9.95, 0), Offset(0, 0), Offset(18.01, 33.09), Offset(27.96, 33.09)], Tp.brandLime);
    part(const [Offset(27.4, 16.54), Offset(37.35, 16.54), Offset(46.35, 0), Offset(36.4, 0)], Tp.brandLime);
    part(const [Offset(27.4, 16.54), Offset(18.39, 33.09), Offset(28.34, 33.09), Offset(37.35, 16.54)], Colors.white);
  }

  @override
  bool shouldRepaint(_VPainter old) => false;
}
