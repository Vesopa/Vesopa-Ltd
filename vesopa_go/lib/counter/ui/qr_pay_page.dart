/// QR Pay (owner, 2026-11-02): the customer scans a code and pays the bill on
/// their own phone, by card, Apple Pay or Google Pay, on Dojo's checkout at
/// the venue's menu address (server qr_pay.js). The answer comes over the
/// venue's websocket the moment the server has it, with a poll behind it, and
/// counts only once Dojo says captured.
///
/// The clerk can also send the link: the phone's own share sheet (AirDrop and
/// NameDrop on an iPhone, Nearby Share on Android, messages, mail) or an
/// email straight to the customer, prefilled for a member.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../data/api.dart';
import '../../data/connection.dart';
import '../../display/data/display_feed.dart' show DisplayCard, displayCardProvider;
import '../../data/models.dart';
import '../../data/session.dart';
import '../../payments/payment_check.dart' show qrAskPrefix;
import '../../payments/payment_service.dart' show PayControl, PaymentOutcome, PayResult;
import '../../ui/pay_motion.dart';
import '../../ui/theme.dart';
import '../data/open_cards.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// What came of a QR payment: the Dojo intent when it was paid, else null.
typedef QrPaid = ({String intentId, int amountMinor});

/// QR Pay towards [bill], seen through as a card payment is (open_cards.dart):
/// written down before the customer has a code to scan, so one they paid while
/// this app was closed, or out of signal, is found when the bill is next opened
/// (2026-12-26: it was on no bill). Null when nothing was taken.
Future<CardEnd?> takeQrPay(
  BuildContext context,
  OpenCards cards, {
  required Bill bill,
  required int amountMinor,
  int tipMinor = 0,
  Map<String, int> items = const {},
  String? customerName,
  String? customerEmail,
}) {
  final control = PayControl();
  return cards.follow(
    billId: bill.id,
    amountMinor: amountMinor,
    tipMinor: tipMinor,
    via: 'qr',
    items: items,
    control: control,
    take: () async {
      String? ref;
      var status = '';
      final paid = await showQrPay(
        context,
        bill: bill,
        amountMinor: amountMinor + tipMinor,
        customerName: customerName,
        customerEmail: customerEmail,
        onStatus: (id, now) async {
          if (status.isEmpty || status == 'waiting') status = now;
          if (now == 'waiting' && ref == null) await control.onRef?.call(ref = '$qrAskPrefix$id', known: true);
        },
      );
      if (paid != null) return PaymentOutcome(PayResult.paid, paymentId: 'qr-${paid.intentId}');
      // Left while the customer could still pay: nobody knows yet.
      return ref != null && (status == 'waiting' || status == 'paid') ? PaymentOutcome(PayResult.uncertain, paymentId: ref) : null;
    },
  );
}

/// The QR Pay screen for [amountMinor] of [bill]. Answers when paid. [onStatus]
/// hears where the payment has got to, before the page shows it.
Future<QrPaid?> showQrPay(
  BuildContext context, {
  required Bill bill,
  required int amountMinor,
  String? customerName,
  String? customerEmail,
  Future<void> Function(String id, String status)? onStatus,
}) =>
    Navigator.of(context).push<QrPaid>(MaterialPageRoute(
      fullscreenDialog: true,
      // Dark for the customer, in the venue's own lettering.
      builder: (_) => Theme(
        data: Tp.theme(Brightness.dark, font: Theme.of(context).textTheme.bodyMedium?.fontFamily),
        child: QrPayPage(bill: bill, amountMinor: amountMinor, customerName: customerName, customerEmail: customerEmail, onStatus: onStatus),
      ),
    ));

class QrPayPage extends ConsumerStatefulWidget {
  const QrPayPage({super.key, required this.bill, required this.amountMinor, this.customerName, this.customerEmail, this.onStatus});
  final Bill bill;
  final int amountMinor;
  final String? customerName;
  final String? customerEmail;
  final Future<void> Function(String id, String status)? onStatus;

  @override
  ConsumerState<QrPayPage> createState() => _QrPayPageState();
}

class _QrPayPageState extends ConsumerState<QrPayPage> {
  final String _id = 'qr-${const Uuid().v4().replaceAll('-', '')}';
  Map<String, dynamic>? _payment;
  String? _problem;
  bool _closing = false;
  Timer? _poll;
  WebSocketChannel? _socket;
  StreamSubscription<dynamic>? _socketSub;

  String get _status => '${_payment?['status'] ?? 'starting'}';
  String? get _url => _payment?['url'] as String?;

  /// Held on to for [dispose], where `ref` can no longer be used: asked for
  /// there it threw, and the poll and the socket ran on (2026-12-25).
  late final DisplayCard _card;

  @override
  void initState() {
    super.initState();
    _card = ref.read(displayCardProvider.notifier);
    _start();
  }

  /// The QR on a customer display following this device too, so the
  /// customer can scan it there (display/data/display_feed.dart).
  String? _shown;
  void _mirror() {
    final url = _status == 'waiting' ? _url : null;
    final key = '$url|$_status';
    if (key == _shown) return;
    _shown = key;
    Future.microtask(() => _card.show(url == null
        ? (_status == 'paid'
            ? {'phase': 'result', 'title': tr('Payment approved'), 'outcome': 'approved', 'amount_minor': widget.amountMinor}
            : null)
        : {'phase': 'progress', 'title': tr('Scan to pay'), 'detail': tr('Use your phone\'s camera'), 'qr': url, 'amount_minor': widget.amountMinor, 'heading': tr('QR Pay')},
        clearAfter: _status == 'paid' ? const Duration(seconds: 5) : null));
  }

  @override
  void dispose() {
    Future.microtask(() => _card.show(null));
    _poll?.cancel();
    _socketSub?.cancel();
    _socket?.sink.close();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _problem = null);
    try {
      final p = await ref.read(apiProvider).qrCreate(
            id: _id,
            amountMinor: widget.amountMinor,
            billRef: widget.bill.id,
            billName: widget.bill.name,
            customerName: widget.customerName,
            bill: widget.bill,
          );
      await _now(p);
      if (!mounted) return;
      _listen();
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 3), (_) => _check());
    } on TapApiError catch (e) {
      // 404: the back office has no QR Pay yet (an older server).
      if (mounted) setState(() => _problem = e.status == 404 ? "QR Pay is not on this venue's back office yet. Use Card or Cash for now." : e.message);
    }
  }

  /// Where the payment has got to: told, then shown.
  Future<void> _now(Map<String, dynamic> p) async {
    await widget.onStatus?.call(_id, '${p['status']}');
    if (mounted) setState(() => _payment = p);
  }

  /// The venue's websocket: Dojo's answer arrives here first.
  void _listen() {
    _socketSub?.cancel();
    _socket?.sink.close();
    final api = ref.read(apiProvider);
    final office = api.office;
    if (office == null || office.isEmpty) return;
    try {
      final base = Uri.parse(api.base);
      final ch = WebSocketChannel.connect(base.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws', path: '/ws'));
      _socket = ch;
      ch.sink.add(jsonEncode({'type': 'subscribe', 'office': office}));
      _socketSub = ch.stream.listen((raw) {
        try {
          final m = jsonDecode(raw is String ? raw : utf8.decode(raw as List<int>)) as Map;
          if (m['type'] == 'qrpay.updated' && m['id'] == _id) _check();
        } catch (_) {}
      }, onError: (Object _) {}, cancelOnError: true);
    } catch (_) {
      // The poll carries on without it.
    }
  }

  Future<void> _check() async {
    if (_closing || _payment == null) return;
    try {
      final p = await ref.read(apiProvider).qrStatus(_id);
      await _now(p);
      if (!mounted) return;
      if (p['status'] == 'paid') _paid();
      if (p['status'] != 'waiting' && p['status'] != 'paid') _poll?.cancel();
    } on TapApiError {
      // Asked again on the next tick.
    }
  }

  void _paid() {
    if (_closing) return;
    _closing = true;
    _poll?.cancel();
    HapticFeedback.heavyImpact();
    final intent = '${_payment?['intent_id'] ?? _id}';
    Future<void>.delayed(const Duration(milliseconds: 1400), () {
      if (!mounted) return;
      // The email box may be open on top: closed as it was, this page never
      // answered, and the payment was on no bill.
      final page = ModalRoute.of(context);
      if (page?.isActive != true) return;
      Navigator.of(context)
        ..popUntil((r) => r == page)
        ..pop<QrPaid>((intentId: intent, amountMinor: widget.amountMinor));
    });
  }

  /// The code could not be called off: somebody may be paying it now.
  bool _refused = false;

  Future<void> _cancel() async {
    // Paid: this page closes by itself and takes the payment to the bill.
    if (_closing) return;
    if (_payment == null || _status != 'waiting') {
      Navigator.of(context).pop();
      return;
    }
    try {
      final p = await ref.read(apiProvider).qrCancel(_id);
      await _now(p);
      if (!mounted) return;
      // Paid as the clerk pressed Cancel: that customer has paid.
      if (p['status'] == 'paid') return _paid();
      Navigator.of(context).pop();
    } on TapApiError catch (e) {
      if (!mounted) return;
      // No signal, or refused twice as the customer may be paying: the clerk is
      // not kept here for it. The bill asks what became of it (takeQrPay).
      if ((unreached(e.status) || _refused) && widget.onStatus != null) return Navigator.of(context).pop();
      _refused = e.status == 409;
      setState(() => _problem = e.message);
    }
  }

  Future<void> _share(BuildContext anchor) async {
    final url = _url;
    if (url == null) return;
    final box = anchor.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(ShareParams(
      uri: Uri.parse(url),
      subject: 'Pay your bill: ${money(widget.amountMinor)}',
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
  }

  Future<void> _email() async {
    final controller = TextEditingController(text: widget.customerEmail ?? '');
    final to = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Email the pay link')),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: tr('Customer\'s email')),
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, controller.text.trim()), child: Text(tr('Send'))),
        ],
      ),
    );
    if (to == null || to.isEmpty || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(apiProvider).qrEmail(_id, to);
      messenger.showSnackBar(SnackBar(content: Text(tr('Pay link sent to {0}', [to]))));
    } on TapApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () {
      if (_problem != null && _payment == null) _start();
    });
    _mirror();
    final t = Theme.of(context).textTheme;
    final config = ref.watch(tapProvider.select((s) => s.config));
    final venue = ref.watch(tapProvider.select((s) => s.venue?.name)) ?? '';
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final first = (widget.customerName ?? '').trim().split(' ').first;
    final test = (_payment?['environment'] ?? config.qrPay.environment) == 'sandbox';

    final qr = Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
      child: AspectRatio(
        aspectRatio: 1,
        child: switch (_status) {
          'paid' => const Center(child: ApprovedBurst()),
          _ when _url != null => QrImageView(
              key: const ValueKey('qr-code'),
              data: _url!,
              backgroundColor: Colors.white,
              eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
              dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
            ),
          _ when _problem != null => Center(child: Icon(Icons.qr_code_2_rounded, size: 120, color: Colors.black.withValues(alpha: 0.15))),
          _ => const Center(child: CircularProgressIndicator(color: Colors.black)),
        },
      ),
    );

    final (statusText, statusColour) = switch (_status) {
      'paid' => (tr('Paid, thank you'), Tp.lime),
      'waiting' => (tr('Waiting for the payment…'), context.goMuted),
      'cancelled' => (tr('Cancelled. Nothing was taken.'), Tp.danger),
      'expired' => (tr('The link ran out. Nothing was taken.'), Tp.danger),
      'failed' => (tr('The payment did not go through. Nothing was taken.'), Tp.danger),
      _ when _problem != null => (tr('No code was made. Nothing was taken.'), Tp.danger),
      _ => (tr('Making the code…'), context.goMuted),
    };

    final info = Column(
      crossAxisAlignment: wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (venue.isNotEmpty) Text(venue.toUpperCase(), style: t.labelLarge?.copyWith(letterSpacing: 1.4, color: context.goMuted)),
        const SizedBox(height: 6),
        Text(first.isNotEmpty ? tr('{0}, scan to pay your bill', [first]) : tr('Scan to pay your bill'),
            textAlign: wide ? TextAlign.start : TextAlign.center,
            style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: Colors.white)),
        const SizedBox(height: 6),
        Text(money(widget.amountMinor),
            style: TextStyle(fontSize: wide ? 64 : 52, fontWeight: FontWeight.w900, color: Tp.lime, fontFeatures: Tp.tabular)),
        const SizedBox(height: 10),
        const _PayMarks(),
        if (test) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: const Color(0xFFFFF3CD), borderRadius: BorderRadius.circular(99)),
            child: Text(tr('TEST PAYMENT · no real money'), style: TextStyle(color: Color(0xFF7A5B00), fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        ],
        const SizedBox(height: 18),
        Row(mainAxisSize: MainAxisSize.min, children: [
          if (_status == 'waiting' || (_status == 'starting' && _problem == null)) ...[
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
          ],
          Flexible(child: Text(statusText, key: const ValueKey('qr-status'), style: t.titleMedium?.copyWith(color: statusColour, fontWeight: FontWeight.w700))),
        ]),
        if (_problem != null) ...[
          const SizedBox(height: 10),
          Text(_problem!, style: t.bodyMedium?.copyWith(color: Tp.danger)),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _start, child: Text(tr('Try again'))),
        ],
        const SizedBox(height: 22),
        Wrap(spacing: 10, runSpacing: 10, alignment: wide ? WrapAlignment.start : WrapAlignment.center, children: [
          Builder(
            builder: (anchor) => FilledButton.tonalIcon(
              key: const ValueKey('qr-share'),
              onPressed: _url == null || _status != 'waiting' ? null : () => _share(anchor),
              icon: const Icon(Icons.ios_share_rounded),
              label: Text(tr('Share link')),
            ),
          ),
          if (config.qrPay.emailLink)
            FilledButton.tonalIcon(
              key: const ValueKey('qr-email'),
              onPressed: _url == null || _status != 'waiting' ? null : _email,
              icon: const Icon(Icons.alternate_email_rounded),
              label: Text(tr('Email link')),
            ),
          OutlinedButton.icon(
            key: const ValueKey('qr-cancel'),
            onPressed: _status == 'paid' ? null : _cancel,
            icon: const Icon(Icons.close_rounded),
            label: Text(_status == 'waiting' ? tr('Cancel') : tr('Back')),
          ),
        ]),
      ],
    );

    return PopScope(
      // Not while it may be paid, nor in the moment between paid and the bill:
      // a payment left there was on no bill (2026-12-25).
      canPop: _status != 'waiting' && _status != 'paid',
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Scaffold(
        backgroundColor: context.goDeep,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? 980 : 460),
                child: wide
                    ? Row(children: [
                        SizedBox(width: 400, child: qr),
                        const SizedBox(width: 40),
                        Expanded(child: info),
                      ])
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 320), child: qr),
                        const SizedBox(height: 24),
                        info,
                      ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How the customer can pay: the card schemes' and the wallets' own marks
/// (owner, 2026-11-02: "use real icons" for Apple Pay and Google Pay), each
/// on a white card as they are shown at a checkout.
class _PayMarks extends StatelessWidget {
  const _PayMarks();

  @override
  Widget build(BuildContext context) {
    Widget chip(Widget child, {double width = 58}) => Container(
          width: width,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(7), border: Border.all(color: const Color(0x22000000))),
          child: child,
        );
    Widget mark(String name, {String? label}) => SvgPicture.asset('assets/marks/$name.svg', fit: BoxFit.contain, semanticsLabel: label);
    return Wrap(spacing: 6, runSpacing: 6, children: [
      chip(mark('visa', label: tr('Visa'))),
      chip(Center(
        child: SizedBox(
          width: 30,
          height: 19,
          child: Stack(children: [
            Positioned(left: 0, child: Container(width: 19, height: 19, decoration: const BoxDecoration(color: Color(0xFFEB001B), shape: BoxShape.circle))),
            Positioned(left: 11, child: Container(width: 19, height: 19, decoration: BoxDecoration(color: const Color(0xFFF79E1B).withValues(alpha: 0.9), shape: BoxShape.circle))),
          ]),
        ),
      )),
      chip(mark('americanexpress', label: tr('American Express')), width: 44),
      chip(mark('applepay', label: tr('Apple Pay'))),
      chip(mark('googlepay', label: tr('Google Pay')), width: 64),
    ]);
  }
}

