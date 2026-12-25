/// One customer (design of 2026-12-24): their card with its QR, how to reach
/// them, their discount and their last visits. Beside the list on a wide
/// screen, a page of its own on a phone (customers_page.dart).
library;

import 'dart:async';
import 'dart:math';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/api.dart' show TapApiError;
import '../../data/connection.dart';
import '../../data/customer.dart';
import '../clerk_chip.dart' show initialsOf;
import '../product_photo.dart' show photoUrl;
import '../theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The bottom of the glass: under Go's own bar the page is told there is no
/// home indicator to clear, so the window is asked.
double footInset(BuildContext context) {
  final view = View.of(context);
  return max(MediaQuery.paddingOf(context).bottom, view.viewPadding.bottom / view.devicePixelRatio);
}

/// The page's letters set as drawn: Material spaces its body text out, which
/// makes a venue's wide lettering wider still.
class CustomerType extends StatelessWidget {
  const CustomerType({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = theme.textTheme;
    return Theme(
      data: theme.copyWith(textTheme: t.copyWith(bodyMedium: t.bodyMedium?.copyWith(letterSpacing: 0), bodyLarge: t.bodyLarge?.copyWith(letterSpacing: 0))),
      child: child,
    );
  }
}

/// Their photo, else their initials on a soft colour that is always the same
/// for the same name; grey once their membership has ended.
class CustomerFace extends StatelessWidget {
  const CustomerFace({super.key, required this.customer, this.size = 48});
  final GoCustomer customer;
  final double size;

  static const _hues = [71.0, 201.0, 24.0, 268.0, 145.0, 335.0, 46.0, 178.0];

  /// The ground and the letters on it, for [name], in light or dark.
  static (Color, Color) colours(String name, {required bool dark}) {
    final hue = _hues[name.trim().toLowerCase().runes.fold<int>(7, (h, r) => (h * 24677 + r) % 1000003) % _hues.length];
    return dark
        ? (HSLColor.fromAHSL(1, hue, 0.32, 0.24).toColor(), HSLColor.fromAHSL(1, hue, 0.55, 0.84).toColor())
        : (HSLColor.fromAHSL(1, hue, 0.52, 0.83).toColor(), HSLColor.fromAHSL(1, hue, 0.62, 0.19).toColor());
  }

  @override
  Widget build(BuildContext context) {
    final (ground, ink) = customer.expired ? (context.goRaised, context.goMuted) : colours(customer.name, dark: context.goDark);
    final photo = customer.photo;
    // The name is beside it: read out, the initials would only be noise.
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: size / 2,
        backgroundColor: ground,
        foregroundImage: photo == null ? null : CachedNetworkImageProvider(photoUrl(photo)),
        // A photo that will not load leaves the initials.
        onForegroundImageError: photo == null ? null : (_, _) {},
        child: Text(
          initialsOf(customer.name),
          textScaler: TextScaler.noScaling,
          style: TextStyle(fontSize: size * 0.355, fontWeight: FontWeight.w600, color: ink),
        ),
      ),
    );
  }
}

/// "Ended" or "No card", for whoever cannot go on a sale; nothing otherwise.
class CustomerLabel extends StatelessWidget {
  const CustomerLabel({super.key, required this.customer});
  final GoCustomer customer;

  static bool needed(GoCustomer c) => c.expired || !c.hasCard;

  @override
  Widget build(BuildContext context) {
    if (!needed(customer)) return const SizedBox.shrink();
    final ended = customer.expired;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: ended ? Tp.danger.withValues(alpha: context.goDark ? 0.24 : 0.15) : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        ended ? tr('Ended') : tr('No card'),
        maxLines: 1,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          // Red dark enough to read on its own pale ground, and the other way round.
          color: ended ? (context.goDark ? const Color(0xFFFF9EA1) : const Color(0xFFB4262B)) : context.goMuted,
        ),
      ),
    );
  }
}

/// A key in a white box, as Edit, Call and New are drawn.
ButtonStyle softButton(BuildContext context, {double height = 52, double sides = 18}) => OutlinedButton.styleFrom(
      backgroundColor: context.goCard,
      minimumSize: Size(height, height),
      padding: EdgeInsets.symmetric(horizontal: sides, vertical: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      iconSize: 22,
    );

ButtonStyle limeButton({double height = 52, double sides = 18}) => FilledButton.styleFrom(
      minimumSize: Size(height, height),
      padding: EdgeInsets.symmetric(horizontal: sides, vertical: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      iconSize: 22,
    );

/// Everything about one customer, as long as it needs to be: the page around
/// it scrolls.
class CustomerView extends StatelessWidget {
  const CustomerView({
    super.key,
    required this.customer,
    required this.venue,
    required this.visits,
    this.onEdit,
    this.onAdd,
    this.sendCard,
  });
  final GoCustomer customer;
  final String venue;

  /// Emails them their card for their phone; null when it cannot (demo).
  final Future<void> Function()? sendCard;

  /// Asks for their visits; null when there are none to ask for (demo).
  final Future<GoVisits?> Function()? visits;

  /// Edit and Add to sale beside the name, on a wide screen. A phone has them
  /// in its bars, and says how to reach them with buttons.
  final VoidCallback? onEdit;
  final VoidCallback? onAdd;

  /// Opens the phone or the mail app; a test's own under a test.
  @visibleForTesting
  static Future<bool> Function(Uri) launch = launchUrl;

  Future<void> _open(BuildContext context, Uri uri, String otherwise) async {
    final messenger = ScaffoldMessenger.of(context);
    final opened = await launch(uri).catchError((Object _) => false);
    if (!opened) messenger.showSnackBar(SnackBar(content: Text(otherwise)));
  }

  /// Asked first, with the address in the question: it goes to somebody.
  Future<void> _send(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Send their card?')),
        content: Text(tr('It goes to {0}. They open it on their phone and add it to their wallet.', [customer.email])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel'))),
          FilledButton(key: const ValueKey('customer-send-yes'), onPressed: () => Navigator.pop(c, true), child: Text(tr('Send'))),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await sendCard!();
      messenger.showSnackBar(SnackBar(content: Text(tr('Their card is on its way to {0}', [customer.email]))));
    } on TapApiError catch (e) {
      // A back office from before it could (404 with no words of its own).
      messenger.showSnackBar(SnackBar(content: Text(e.status == 404 && !e.message.contains('customer') ? tr('The back office cannot send cards yet.') : e.message)));
    }
  }

  void _call(BuildContext context) =>
      _open(context, Uri(scheme: 'tel', path: customer.phone!.replaceAll(RegExp(r'[^0-9+]'), '')), tr('This device cannot make calls. Their number is {0}.', [customer.phone]));

  void _mail(BuildContext context) =>
      _open(context, Uri(scheme: 'mailto', path: customer.email), tr('No email app here. Their address is {0}.', [customer.email]));

  @override
  Widget build(BuildContext context) {
    final c = customer;
    final beside = onAdd != null;
    return LayoutBuilder(builder: (context, box) {
      final room = box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
      final two = beside && room >= 540;
      final card = c.hasCard ? CustomerCard(customer: c, venue: venue, room: room) : const _NoCard();
      final sends = sendCard != null && c.hasCard && !c.expired && c.email != null;
      final reach = _Reach(customer: c, across: two ? (room >= 860 ? 3 : 2) : 1, onCall: () => _call(context), onMail: () => _mail(context));
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _head(context, room, beside),
        SizedBox(height: beside ? 20 : 16),
        // How to reach them is one low strip, never as tall as the card
        // (owner, 2026-12-25: "why the phone number is having a long height").
        if (beside) ...[reach, const SizedBox(height: 16)],
        card,
        if (!beside && (c.phone != null || c.email != null)) ...[
          const SizedBox(height: 16),
          Row(children: [
            if (c.phone != null)
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('customer-call'),
                  style: softButton(context, sides: 8),
                  onPressed: () => _call(context),
                  icon: const Icon(Icons.call_outlined),
                  label: Text(tr('Call')),
                ),
              ),
            if (c.phone != null && c.email != null) const SizedBox(width: 10),
            if (c.email != null)
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('customer-email'),
                  style: softButton(context, sides: 8),
                  onPressed: () => _mail(context),
                  icon: const Icon(Icons.mail_outline_rounded),
                  label: Text(tr('Email')),
                ),
              ),
            if (sends && room >= 330) ...[
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('customer-send'),
                  style: softButton(context, sides: 8),
                  onPressed: () => _send(context),
                  icon: const Icon(Icons.credit_card_rounded),
                  label: Text(tr('Send')),
                ),
              ),
            ],
          ]),
        ],
        if (visits != null) _Visits(ask: visits!, gap: beside ? 20 : 16),
        // Under the visits, as drawn; on a very narrow phone too, where three
        // keys beside each other would not fit their words.
        if (sends && (beside || room < 330)) ...[
          SizedBox(height: beside ? 20 : 16),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('customer-send'),
              style: softButton(context),
              onPressed: () => _send(context),
              icon: const Icon(Icons.credit_card_rounded),
              label: Text(tr('Send their card to their phone')),
            ),
          ),
        ],
      ]);
    });
  }

  Widget _head(BuildContext context, double room, bool beside) {
    final c = customer;
    // On a phone the number is on the card underneath, so the line says what
    // they get instead.
    final about = [
      if (beside && c.number != null) c.number!,
      if (!beside && c.discount.isNotEmpty) c.discount else if (c.schemeName != null) c.schemeName!,
    ].join(' · ');
    final who = Row(children: [
      CustomerFace(customer: c, size: beside && room >= 420 ? 84 : 68),
      SizedBox(width: beside ? 18 : 14),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(
            header: true,
            child: Text(c.name, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: beside && room >= 420 ? 34 : 27, height: 1.1, fontWeight: FontWeight.w700)),
          ),
          if (about.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: Text(about, style: TextStyle(fontSize: 16, color: context.goMuted))),
          if (CustomerLabel.needed(c)) Padding(padding: const EdgeInsets.only(top: 6), child: CustomerLabel(customer: c)),
        ]),
      ),
    ]);
    if (!beside) return who;
    final edit = OutlinedButton.icon(key: const ValueKey('customer-edit'), style: softButton(context), onPressed: onEdit, icon: const Icon(Icons.edit_outlined), label: Text(tr('Edit')));
    final add = FilledButton.icon(key: const ValueKey('customer-add'), style: limeButton(), onPressed: onAdd, icon: const Icon(Icons.add_rounded), label: Text(tr('Add to sale')));
    if (room >= 660) return Row(children: [Expanded(child: who), const SizedBox(width: 18), edit, const SizedBox(width: 18), add]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      who,
      const SizedBox(height: 16),
      if (room >= 300)
        Row(children: [Expanded(child: edit), const SizedBox(width: 10), Expanded(flex: 2, child: add)])
      else ...[add, const SizedBox(height: 10), edit],
    ]);
  }
}

/// Their loyalty card: the venue, the points, the number and how long it runs,
/// and the QR their Wallet card shows, so another till or a reader can scan it.
class CustomerCard extends StatelessWidget {
  const CustomerCard({super.key, required this.customer, required this.venue, required this.room});
  final GoCustomer customer;
  final String venue;

  /// Its width in letters' own points: large letters leave less.
  final double room;

  @override
  Widget build(BuildContext context) {
    final c = customer;
    final head = Row(children: [
      const CustomPaint(size: Size(30, 21.42), painter: _VPainter()),
      const SizedBox(width: 8),
      Expanded(child: Text(venue, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, height: 1.2, fontWeight: FontWeight.w600))),
    ]);
    // Points mean something only where the venue gives them.
    final points = c.schemeName == null && c.points == 0
        ? null
        : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(tr('Points'), style: const TextStyle(fontSize: 14, color: Color(0xFFC9CDBF))),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(grouped(c.points), style: TextStyle(fontSize: 40, height: 1.1, fontWeight: FontWeight.w700, color: Tp.lime, fontFeatures: Tp.tabular)),
            ),
          ]);
    final until = c.expiry;
    final foot = Text(
      [
        c.number!,
        if (until != null) c.expired ? tr('ended {0}', [monthAndYear(until)]) : tr('to {0}', [monthAndYear(until)]),
      ].join(' · '),
      style: const TextStyle(fontSize: 15, color: Color(0xFFE4E7DA)),
    );
    Widget qr(double size) => Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
          child: SizedBox.square(
            dimension: size,
            child: QrImageView(data: c.code, size: size, padding: EdgeInsets.zero, semanticsLabel: tr('Their member code, to scan')),
          ),
        );
    final Widget inside;
    if (room >= 330) {
      inside = IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              head,
              if (points != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: points),
              foot,
            ]),
          ),
          const SizedBox(width: 10),
          Center(child: qr(104)),
        ]),
      );
    } else {
      // A small phone, or large letters: the venue has the width, and with
      // the largest letters so has the code.
      final side = room >= 230;
      final words = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (points != null) ...[points, const SizedBox(height: 8)],
        foot,
      ]);
      inside = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.center, children: [
        head,
        const SizedBox(height: 14),
        if (side) Row(children: [Expanded(child: words), const SizedBox(width: 12), qr(96)]) else ...[words, const SizedBox(height: 14), Center(child: qr(150))],
      ]);
    }
    return Container(
      constraints: const BoxConstraints(minHeight: 176),
      // The code sits a little nearer the edge, so the venue has its line.
      padding: EdgeInsets.fromLTRB(22, 20, room >= 330 ? 13 : 22, 20),
      decoration: BoxDecoration(
        // The accent's own ink, dark by day and by night, as the card in
        // their Wallet; a hairline keeps it from the dark page.
        color: Tp.onLime,
        borderRadius: BorderRadius.circular(24),
        border: context.goDark ? Border.all(color: context.goLine) : null,
      ),
      child: DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: inside),
    );
  }
}

/// The Vesopa V, in the accent, with its white foot.
class _VPainter extends CustomPainter {
  const _VPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 46.35, size.height / 33.09);
    void shape(List<Offset> p, Color c) => canvas.drawPath(Path()..addPolygon(p, true), Paint()..color = c);
    shape(const [Offset(9.95, 0), Offset(0, 0), Offset(18.01, 33.09), Offset(27.96, 33.09)], Tp.lime);
    shape(const [Offset(27.4, 16.54), Offset(37.35, 16.54), Offset(46.35, 0), Offset(36.4, 0)], Tp.lime);
    shape(const [Offset(27.4, 16.54), Offset(18.39, 33.09), Offset(28.34, 33.09), Offset(37.35, 16.54)], Colors.white);
  }

  @override
  bool shouldRepaint(_VPainter old) => true; // the accent is read as it paints
}

class _Box extends StatelessWidget {
  const _Box({required this.child, this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 8)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
        color: context.goCard,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      );
}

class _NoCard extends StatelessWidget {
  const _NoCard();

  @override
  Widget build(BuildContext context) => _Box(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.credit_card_off_outlined, size: 30, color: context.goMuted),
          const SizedBox(height: 12),
          Text(tr('No card yet'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(tr('They need a loyalty card before they can go on a sale.'), style: TextStyle(fontSize: 15, color: context.goMuted)),
        ]),
      );
}

/// How to reach them, and what they get: their mobile, their email with
/// whether they want offers, and their own discount.
class _Reach extends StatelessWidget {
  const _Reach({required this.customer, required this.onCall, required this.onMail, this.across = 1});
  final GoCustomer customer;

  /// How many stand side by side.
  final int across;
  final VoidCallback onCall;
  final VoidCallback onMail;

  @override
  Widget build(BuildContext context) {
    final c = customer;
    Widget row(IconData icon, String what, String about, {VoidCallback? onTap, String? hint, Key? key}) => Semantics(
          button: onTap != null,
          hint: hint,
          child: InkWell(
            key: key,
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: context.goRaised, borderRadius: BorderRadius.circular(12)),
                  child: Icon(icon, size: 21),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(what, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                    Text(about, style: TextStyle(fontSize: 14, color: context.goMuted)),
                  ]),
                ),
              ]),
            ),
          ),
        );
    final ways = [
      if (c.phone != null) row(Icons.call_outlined, c.phone!, tr('Mobile'), onTap: onCall, hint: tr('Call'), key: const ValueKey('customer-call')),
      if (c.email != null)
        row(
          Icons.mail_outline_rounded,
          c.email!,
          switch (c.marketing) { true => tr('Happy to hear about offers'), false => tr('Not signed up for offers'), null => tr('Email') },
          onTap: onMail,
          hint: tr('Email'),
          key: const ValueKey('customer-email'),
        ),
      if (c.phone == null && c.email == null) row(Icons.contact_phone_outlined, tr('No mobile or email yet'), tr('Add them with Edit')),
      if (c.discount.isNotEmpty) row(Icons.star_border_rounded, c.discount, tr('Their own discount')),
    ];
    return _Box(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: across > 1 ? 2 : 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < ways.length; i += across)
          Row(children: [
            for (var j = i; j < i + across && j < ways.length; j++) ...[
              if (j > i) const SizedBox(width: 16),
              Expanded(child: ways[j]),
            ],
          ]),
      ]),
    );
  }
}

/// Their last visits. Nothing at all from a back office that cannot say, and a
/// way to ask again when it could not be reached.
class _Visits extends ConsumerStatefulWidget {
  const _Visits({required this.ask, required this.gap});
  final Future<GoVisits?> Function() ask;
  final double gap;

  @override
  ConsumerState<_Visits> createState() => _VisitsState();
}

class _VisitsState extends ConsumerState<_Visits> {
  static const _few = 5;
  GoVisits? _visits;
  bool _failed = false;
  bool _all = false;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  Future<void> _ask() async {
    setState(() => _failed = false);
    try {
      final v = await widget.ask();
      if (mounted) setState(() => _visits = v);
    } on TapApiError catch (_) {
      if (mounted) setState(() => _failed = true);
    } catch (_) {
      // An answer Go cannot read is as good as none.
    }
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () {
      if (_failed) _ask();
    });
    final v = _visits;
    if (v == null && !_failed) return const SizedBox.shrink();
    final quiet = TextStyle(fontSize: 15, color: context.goMuted);
    final head = Semantics(header: true, child: Text(tr('Last visits'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)));
    final Widget inside;
    if (v == null) {
      inside = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        head,
        const SizedBox(height: 4),
        Text(tr('Their last visits could not be fetched.'), style: quiet),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero, foregroundColor: context.goLimeInk),
          onPressed: _ask,
          child: Text(tr('Try again')),
        ),
      ]);
    } else {
      final usual = v.usual == null ? null : Text(tr('Usually has {0}', [v.usual]), style: quiet);
      final shown = _all ? v.list : v.list.take(_few).toList();
      inside = LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth / MediaQuery.textScalerOf(context).scale(1) >= 420;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (wide)
            Row(children: [head, const SizedBox(width: 16), if (usual != null) Expanded(child: Align(alignment: Alignment.centerRight, child: usual))])
          else ...[head, if (usual != null) Padding(padding: const EdgeInsets.only(top: 2), child: usual)],
          const SizedBox(height: 10),
          if (v.list.isEmpty)
            Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(tr('None yet. A sale shows here when they are on it.'), style: quiet)),
          for (final visit in shown) _VisitRow(visit: visit),
          if (shown.length < v.list.length)
            Container(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: context.goLine))),
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('customer-all-visits'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero, foregroundColor: context.goLimeInk),
                onPressed: () => setState(() => _all = true),
                child: Text(tr('Show all {0}', [v.list.length])),
              ),
            ),
        ]);
      });
    }
    return Padding(
      padding: EdgeInsets.only(top: widget.gap),
      child: _Box(padding: const EdgeInsets.fromLTRB(20, 16, 20, 6), child: inside),
    );
  }
}

class _VisitRow extends StatelessWidget {
  const _VisitRow({required this.visit});
  final GoVisit visit;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: context.goLine))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(visit.had, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text('${visitDay(visit.at)} · ${visit.where}', style: TextStyle(fontSize: 14, color: context.goMuted)),
              ]),
            ),
            const SizedBox(width: 12),
            Money(visit.totalMinor, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
}
