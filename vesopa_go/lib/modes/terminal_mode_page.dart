/// Card terminal: this device takes card payments for the venue's tills.
///
/// The owner, 2026-11-16: "I want another different system in Go to use as
/// only Terminal, can be connected from other till, like in iPad another
/// Android can be that terminal." In this mode Go sells nothing. It sits ready,
/// a till in the venue (a Windows till, or another Go device) sends it an
/// amount, and it takes the card with its own Tap to Pay and tells the till
/// how it went. The wire is vesopa_server src/go_terminal.js.
///
/// An amount from a till (the Windows till's "Vesopa Reader", or another Go
/// device) is taken by Vesopa Tap to Pay (Stripe) on this device only: the
/// owner, 2026-12-17, "Stripe Tap to Pay only". Live or test follows the
/// venue's Stripe account, as every other Tap to Pay in Go. The terminal's own
/// keypad (standalone) keeps the venue's card setting (Dojo, Teya or Stripe).
/// The till that asked records the tender.
///
/// A Windows till pairs with this device by a six-digit code it shows here
/// (src/till_reader.js, src/go_terminal.js: the hello's `pairing`).
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../counter/ui/brand.dart';
import '../counter/ui/card_pay_screen.dart';
import '../counter/ui/quick_sale_page.dart';
import '../counter/ui/sales_page.dart';
import '../data/api.dart';
import '../data/connection.dart';
import '../data/lan/lan_service.dart';
import '../data/session.dart';
import '../payments/payment_service.dart';
import '../payments/stripe_tap.dart';
import '../ui/apple_tap_guide.dart';
import '../ui/connection_bar.dart';
import '../ui/tap_to_pay_intro.dart';
import '../ui/theme.dart';
import 'mode_settings.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// One payment a till has sent.
@immutable
class TerminalAsk {
  const TerminalAsk({
    required this.id,
    required this.amountMinor,
    this.reference,
    this.from,
    this.clerk,
    this.cancel = false,
    this.status = 'waiting',
    this.lan = false,
  });
  final String id;
  final int amountMinor;
  final String? reference;
  final String? from;
  final String? clerk;
  final bool cancel;
  final String status;

  /// Sent by a till over the venue's local link (2026-12-15), not the server.
  final bool lan;

  /// What the server is told so it holds this payment too.
  Map<String, Object?> get registration => {
        'create': true,
        'amount_minor': amountMinor,
        'reference': ?reference,
        'from': ?from,
        'clerk': ?clerk,
      };

  static TerminalAsk? fromJson(Object? j, {bool lan = false}) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}';
    final amount = (j['amount_minor'] as num?)?.toInt() ?? 0;
    if (id.isEmpty || amount <= 0) return null;
    return TerminalAsk(
      id: id,
      amountMinor: amount,
      reference: j['reference'] as String?,
      from: j['from'] as String?,
      clerk: j['clerk'] as String?,
      cancel: j['cancel'] == true,
      status: '${j['status'] ?? 'waiting'}',
      lan: lan,
    );
  }
}

/// What the terminal tells the till about a finished payment.
({String status, bool uncertain}) terminalVerdict(PaymentOutcome o) => switch (o.result) {
      PayResult.paid => (status: 'paid', uncertain: false),
      PayResult.declined => (status: 'declined', uncertain: false),
      PayResult.cancelled => (status: 'cancelled', uncertain: false),
      // Nobody knows whether the card was charged: the till must say so.
      PayResult.uncertain => (status: 'failed', uncertain: true),
      PayResult.unavailable => (status: 'failed', uncertain: false),
    };

/// What the back office set for this terminal (src/go_terminal.js links), as
/// the hello answers it: integrated (amounts from tills), standalone (its own
/// keypad) or both; and whether a standalone payment asks for a tip.
@immutable
class TerminalConfig {
  const TerminalConfig({this.mode = 'integrated', this.tips = false});
  final String mode;
  final bool tips;

  bool get takesTills => mode != 'standalone';
  bool get keypad => mode != 'integrated';

  static TerminalConfig fromJson(Object? j) {
    if (j is! Map) return const TerminalConfig();
    final mode = '${j['mode'] ?? 'integrated'}';
    return TerminalConfig(
      mode: const ['integrated', 'standalone', 'both'].contains(mode) ? mode : 'integrated',
      tips: j['tips'] == true,
    );
  }
}

/// A Windows till asking to pair with this terminal as its Vesopa Reader
/// (2026-12-17): the code the clerk types on that till, as the hello answers
/// it (`pairing`: null, or code, till and expires_in seconds).
@immutable
class TerminalPairing {
  const TerminalPairing({required this.code, required this.till, required this.expiresIn});
  final String code;
  final String till;
  final int expiresIn;

  /// Read in two groups: "123 456".
  String get grouped => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

  static TerminalPairing? fromJson(Object? j) {
    if (j is! Map) return null;
    final code = '${j['code'] ?? ''}'.trim();
    if (!RegExp(r'^\d{4,8}$').hasMatch(code)) return null;
    final till = '${j['till'] ?? ''}'.trim();
    final left = (j['expires_in'] as num?)?.toInt() ?? 0;
    if (left <= 0) return null;
    return TerminalPairing(code: code, till: till.isEmpty ? 'the till' : till, expiresIn: left);
  }
}

/// What takes an amount a till sends: Vesopa Tap to Pay (Stripe) on this
/// device, never the venue's Dojo or Teya machine (owner, 2026-12-17). Live or
/// test is the venue's Stripe account's, as everywhere in Go.
PaymentService tillPayments(TapApi api) => StripeTapToPay(api);

/// What the till is told while this device cannot take its amounts by Tap to Pay.
String tillRefusal(String why) =>
    why.toLowerCase().contains('tap to pay') ? why : tr('Vesopa Tap to Pay is not ready on this device: {0}', [why]);

class TerminalModePage extends ConsumerStatefulWidget {
  const TerminalModePage({super.key});

  @override
  ConsumerState<TerminalModePage> createState() => _TerminalModePageState();
}

class _TerminalModePageState extends ConsumerState<TerminalModePage> {
  Timer? _beat;
  bool _calling = false;

  /// The back office has answered this page once; and why it turns it away now.
  bool _heard = false;
  String? _refused;

  /// Why the terminal's own keypad cannot take a card (the venue's setting).
  String? _why;

  /// Why amounts from tills cannot be taken: Vesopa Tap to Pay not ready here.
  String? _tillWhy = tr('Checking Vesopa Tap to Pay on this device.');
  DateTime _checkedAt = DateTime.now();
  bool _checking = false;

  /// A till asking to pair, while the server holds its code.
  TerminalPairing? _pairing;
  DateTime? _pairingUntil;
  Timer? _pairingTick;

  late final PaymentService _tillPay = tillPayments(ref.read(apiProvider));
  late final TapSession _session;

  /// Held on to like [_session]: a payment that ends when this page is gone
  /// still has a till waiting for its answer.
  late final TapApi _api;

  TerminalAsk? _ask;
  PayStep? _step;
  PaymentOutcome? _result;
  PayControl? _control;
  bool _cancelling = false;

  TerminalConfig _config = const TerminalConfig();

  /// A standalone payment is open on this device: tills are told it is busy.
  bool _ownSale = false;

  /// The last payments' verdicts, by id: a till asking again (the local link,
  /// then the server, with the same id) hears the answer, never a second charge.
  final Map<String, Map<String, Object?>> _done = {};

  @override
  void initState() {
    super.initState();
    // The venue's live connection: a till asking to pair, or a new amount,
    // heard at once instead of at the next hello.
    _session = ref.read(tapProvider.notifier)..terminalNudge = _nudged;
    _api = ref.read(apiProvider);
    WakelockPlus.enable().catchError((Object _) {});
    unawaited(_ready());
    _listenLocally();
    _beat = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(_hello()));
    unawaited(_hello());
  }

  void _nudged(Map<String, dynamic> msg) {
    if (!mounted) return;
    if ('${msg['device_id'] ?? ''}' != _session.deviceId) return;
    unawaited(_hello());
  }

  @override
  void dispose() {
    _beat?.cancel();
    _pairingTick?.cancel();
    if (_session.terminalNudge == _nudged) _session.terminalNudge = null;
    _stopListeningLocally();
    WakelockPlus.disable().catchError((Object _) {});
    super.dispose();
  }

  // ---- the local link: a till's amount in milliseconds (2026-12-15) ----------
  //
  // The till calls this device by its link id (go-<device id>) through the
  // main till: term.pay, term.status, term.cancel. Same payment, same screens,
  // same verdict as through the server; the server is told too.

  void _listenLocally() {
    final lan = LanService.instance;
    lan.onCall('term.pay', (data, from) => _lanPay(data));
    lan.onCall('term.status', (data, from) => _lanStatus(data));
    lan.onCall('term.cancel', (data, from) => _lanCancel(data));
  }

  void _stopListeningLocally() {
    final lan = LanService.instance;
    Object? gone(Object? data, String from) => {'error': tr('This device is no longer a card terminal.'), 'gone': true};
    lan.onCall('term.pay', gone);
    lan.onCall('term.status', gone);
    lan.onCall('term.cancel', gone);
  }

  /// Why a till's amount is refused now, or null when it can be taken.
  String? get _refusal => !_config.takesTills
      ? tr('Set to standalone: it takes no amounts from tills.')
      : (_tillWhy != null ? tillRefusal(_tillWhy!) : (_ownSale ? tr('Taking a payment on the terminal.') : null));

  Map<String, Object?> _stateOf(String id) {
    final done = _done[id];
    if (done != null) return done;
    if (_ask?.id == id) {
      return {'id': id, 'status': 'started', 'step': _step?.name, 'cancel': _cancelling};
    }
    return {'id': id, 'status': 'unknown'};
  }

  Object? _lanPay(Object? data) {
    if (!mounted) return {'error': tr('This device is no longer a card terminal.'), 'gone': true};
    final ask = TerminalAsk.fromJson(data, lan: true);
    if (ask == null) return {'error': tr('That is not an amount a card can pay.')};
    // Heard already (a retry, or the server's copy came first): one payment.
    if (_done.containsKey(ask.id) || _ask?.id == ask.id) return _stateOf(ask.id);
    final no = _refusal;
    if (no != null) return {'error': no, 'busy': _ownSale};
    if (_ask != null) return {'error': tr('{0} is taking another payment.', [ref.read(tapProvider.notifier).terminalLabel]), 'busy': true};
    unawaited(_take(ask));
    return {'id': ask.id, 'status': 'started', 'step': PayStep.preparing.name};
  }

  Object? _lanStatus(Object? data) {
    final id = data is Map ? '${data['id'] ?? ''}' : '';
    return _stateOf(id);
  }

  Object? _lanCancel(Object? data) {
    final id = data is Map ? '${data['id'] ?? ''}' : '';
    if (_ask?.id == id && _result == null && !_cancelling) {
      // Only the reader can say whether it stopped in time.
      _control?.cancel();
      setState(() => _cancelling = true);
    }
    return _stateOf(id);
  }

  bool _resetting = false;

  /// Reset Tap to Pay (owner, 2026-12-17): let go of Stripe's reader and its
  /// cached sign-in, set it up again, then check the device as on start.
  Future<void> _resetTap() async {
    final pay = _tillPay;
    if (pay is! StripeTapToPay || _resetting) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      await showTapToPayIntro(context, reset: true);
      if (mounted) await _ready();
      return;
    }
    setState(() => _resetting = true);
    final why = await pay.reset();
    if (!mounted) return;
    setState(() => _resetting = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(why ?? tr('Tap to Pay is set up again and ready.')),
    ));
    await _ready();
  }

  /// Whether this device can take a card at all: its own keypad (the venue's
  /// card setting) and tills' amounts (Vesopa Tap to Pay). Said at the start,
  /// on Check again, and every half minute while tills cannot pay here.
  Future<void> _ready() async {
    if (_checking) return;
    _checking = true;
    _checkedAt = DateTime.now();
    String? why;
    String? tillWhy;
    try {
      why = await ref.read(paymentsProvider).whyUnavailable();
    } catch (_) {
      why = null;
    }
    try {
      tillWhy = await _tillPay.whyUnavailable();
    } catch (e) {
      tillWhy = tr('Vesopa Tap to Pay could not be checked ({0}).', [e]);
    }
    _checking = false;
    if (!mounted) return;
    setState(() {
      _why = why;
      _tillWhy = tillWhy;
    });
    // Ready Tap to Pay now (Apple's guide: prepare early; the first time on an
    // iPhone, Apple's terms), so the first amount from a till is not kept waiting.
    final pay = _tillPay;
    if (tillWhy == null && _config.takesTills && pay is StripeTapToPay) unawaited(pay.prepare());
    if (mounted) unawaited(_hello());
  }

  void _showPairing(TerminalPairing? p) {
    if (p == null) {
      if (_pairing == null) return;
      _pairingTick?.cancel();
      _pairingTick = null;
      setState(() {
        _pairing = null;
        _pairingUntil = null;
      });
      return;
    }
    final until = DateTime.now().add(Duration(seconds: p.expiresIn));
    final same = _pairing?.code == p.code && _pairing?.till == p.till;
    if (same && _pairingUntil != null && (until.difference(_pairingUntil!).inSeconds).abs() < 3) return;
    _pairingTick ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final end = _pairingUntil;
      if (end != null && DateTime.now().isAfter(end)) {
        _showPairing(null);
      } else {
        setState(() {});
      }
    });
    setState(() {
      _pairing = p;
      _pairingUntil = until;
    });
  }

  Future<void> _hello() async {
    if (_calling || !mounted) return;
    _calling = true;
    try {
      final session = ref.read(tapProvider.notifier);
      // Standalone only, or busy with its own payment: tills are refused.
      final refuse = _refusal;
      final r = await ref.read(apiProvider).terminalHello(
            deviceId: session.deviceId,
            name: session.terminalLabel,
            // Tills' amounts go through Vesopa Tap to Pay; a standalone
            // terminal's own keypad through the venue's card setting.
            gateway: _config.takesTills ? 'stripe' : ref.read(tapProvider).config.tapProvider,
            ready: refuse == null,
            why: refuse,
          );
      if (!mounted) return;
      if (!_heard || _refused != null) {
        setState(() {
          _heard = true;
          _refused = null;
        });
      }
      final config = TerminalConfig.fromJson(r['config']);
      if (config.mode != _config.mode || config.tips != _config.tips) setState(() => _config = config);
      _showPairing(TerminalPairing.fromJson(r['pairing']));
      // Tap to Pay was not ready: looked at again now and then, so a venue
      // that finishes its account checks needs no Check again here.
      if (_tillWhy != null && DateTime.now().difference(_checkedAt).inSeconds >= 30) unawaited(_ready());
      final ask = TerminalAsk.fromJson(r['request']);
      if (ask == null) return;
      // Picked up already by the server before this device said it was busy.
      if (_ownSale && ask.status == 'waiting') return;
      // The server's copy of a payment this device has already finished (sent
      // over the local link first): tell it the verdict, never take it again.
      final done = _done[ask.id];
      if (done != null) {
        if (ask.status == 'waiting' || ask.status == 'started') unawaited(_retell(ask, done));
        return;
      }
      if (_ask == null && ask.status == 'waiting') {
        unawaited(_take(ask));
      } else if (_ask?.id == ask.id && ask.cancel && !_cancelling) {
        // The till asked to stop. Only the reader can say whether it did.
        _control?.cancel();
        setState(() => _cancelling = true);
      }
    } on TapApiError catch (e) {
      // A lost connection says itself, in the bar at the bottom.
      if (mounted && _refused != e.message && !unreached(e.status)) setState(() => _refused = e.message);
    } finally {
      _calling = false;
    }
  }

  Future<void> _tell(TerminalAsk ask, String status, {PayStep? step, PaymentOutcome? outcome, bool uncertain = false}) async {
    // The verdict matters more than anything else this page sends: tried
    // until it lands, for as long as the page is open.
    for (var attempt = 0; attempt < (outcome == null ? 1 : 30); attempt++) {
      try {
        await _api.terminalUpdate(
              ask.id,
              deviceId: _session.deviceId,
              status: status,
              step: step?.name,
              paymentId: outcome?.paymentId,
              message: outcome?.message,
              uncertain: uncertain,
              // A till's amount is always taken by Vesopa Tap to Pay (Stripe).
              gateway: 'stripe',
              create: ask.lan ? ask.registration : null,
            );
        return;
      } on TapApiError catch (e) {
        if (e.status == 404 || e.status == 403) return;
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted) return;
      }
    }
  }

  /// The server asks about a payment already finished here.
  Future<void> _retell(TerminalAsk ask, Map<String, Object?> done) => _tell(
        ask,
        '${done['status']}',
        outcome: PaymentOutcome(PayResult.values.byName('${done['result']}'), paymentId: done['payment_id'] as String?, message: done['message'] as String?),
        uncertain: done['uncertain'] == true,
      );

  /// The server told that this device has the till's payment, before any card
  /// is asked for: what it says of it now, or null when it cannot be told.
  /// "started" is the only yes. The till may have cancelled it a moment ago, or
  /// been told that nobody picked it up, and heard "nothing was taken"
  /// (2026-12-26: the card was asked for all the same).
  Future<String?> _pickUp(TerminalAsk ask) async {
    for (var tries = 0; tries < 3 && mounted; tries++) {
      try {
        final r = await _api.terminalUpdate(ask.id, deviceId: _session.deviceId, status: 'started', step: PayStep.preparing.name, gateway: 'stripe');
        return '${r['status']}';
      } on TapApiError catch (e) {
        if (!unreached(e.status)) return 'gone';
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    return null;
  }

  Future<void> _take(TerminalAsk ask) async {
    final control = PayControl();
    // The till can look the payment up from here on, should this device go.
    control.onRef = (id, {required known}) async {
      if (!id.startsWith('pi_')) return;
      unawaited(_api
          .terminalUpdate(ask.id, deviceId: _session.deviceId, status: 'started', paymentId: id, gateway: 'stripe')
          .then((_) {}, onError: (Object _) {}));
    };
    setState(() {
      _ask = ask;
      _step = PayStep.preparing;
      _result = null;
      _control = control;
      _cancelling = false;
    });
    unawaited(HapticFeedback.mediumImpact());
    // Over the local link the till is already following here: the server is
    // told without holding up the card.
    PaymentOutcome? not;
    if (ask.lan) {
      unawaited(_tell(ask, 'started', step: PayStep.preparing));
    } else {
      final status = await _pickUp(ask);
      if (status == null) {
        not = PaymentOutcome(PayResult.unavailable, message: tr('The card terminal had no connection, so no card was asked for. Nothing was taken.'));
      } else if (status != 'started') {
        if (mounted) _clear();
        return;
      }
    }
    PaymentOutcome outcome;
    try {
      // Vesopa Tap to Pay only, whatever card machine the venue uses.
      outcome = not ?? await _tillPay.take(
            amountMinor: ask.amountMinor,
            billRef: ask.reference,
            clerk: ask.clerk ?? ask.from,
            onStep: (step) {
              if (!mounted) return;
              setState(() => _step = step);
              unawaited(_tell(ask, 'started', step: step));
            },
            control: control,
          );
    } catch (e) {
      outcome = PaymentOutcome(PayResult.uncertain, message: tr('The payment stopped unexpectedly ({0}). Check it before taking it again.', [e]));
    }
    final verdict = terminalVerdict(outcome);
    _done[ask.id] = {
      'id': ask.id,
      'status': verdict.status,
      'uncertain': verdict.uncertain,
      'payment_id': outcome.paymentId,
      'message': outcome.message,
      'result': outcome.result.name,
    };
    while (_done.length > 20) {
      _done.remove(_done.keys.first);
    }
    if (mounted) {
      setState(() {
        _result = outcome;
        _step = outcome.paid ? PayStep.done : _step;
        _control = null;
        _cancelling = false;
      });
    }
    await _tell(ask, verdict.status, outcome: outcome, uncertain: verdict.uncertain);
    // The customer reads the result, then the screen is ready for the next.
    await Future<void>.delayed(Duration(seconds: outcome.paid ? 4 : 8));
    if (mounted && _ask?.id == ask.id) _clear();
  }

  void _clear() => setState(() {
        _ask = null;
        _step = null;
        _result = null;
      });

  /// Standalone: the keypad, then Tap to Pay, recorded as a Go sale with one
  /// "Card payment" line (receipt, refunds and the Z as any sale).
  Future<void> _newPayment() async {
    if (_ask != null || _ownSale) return;
    setState(() => _ownSale = true);
    unawaited(_hello());
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (c) => Scaffold(
          appBar: AppBar(title: Text(tr('New card payment'))),
          body: QuickSalePage(terminal: true, tips: _config.tips),
        ),
      ));
    } finally {
      if (mounted) setState(() => _ownSale = false);
    }
  }

  /// Recent payments on this device, to reprint or refund (a manager's PIN).
  void _recent() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (c) => Scaffold(appBar: AppBar(title: Text(tr('Recent payments'))), body: const SalesPage()),
      ));

  @override
  Widget build(BuildContext context) {
    final ask = _ask;
    final venue = ref.watch(tapProvider.select((s) => s.venue?.name)) ?? '';
    if (ask != null) {
      final result = _result;
      final at = cardStepOf(_step ?? PayStep.preparing, machine: false);
      return PopScope(
        canPop: false,
        child: Scaffold(
          body: CardPayScreen(
            amountMinor: ask.amountMinor,
            heading: venue.isEmpty ? tr('Pay by card') : venue,
            step: result != null && result.paid ? CardStep.done : at.step,
            detail: _cancelling
                ? tr('Cancelling')
                : (at.step == CardStep.present ? tr('Hold your card or phone flat against the top of this device') : at.detail),
            device: ask.from == null ? null : 'Sent from ${ask.from}',
            result: result != null && !result.paid ? result : null,
            cancelling: _cancelling,
            actions: result != null && !result.paid
                ? [(icon: Icons.check_rounded, label: tr('Done'), onPressed: _clear, primary: true)]
                : const [],
          ),
        ),
      );
    }
    final down = ref.watch(connectionProvider.select((c) => c.down));
    whenBack(ref, () => unawaited(_ready()));
    final online = !down && _refused == null;
    final t = Theme.of(context).textTheme;
    // Tills' amounts need Vesopa Tap to Pay here; the keypad the venue's setting.
    final tillsOk = _config.takesTills && _tillWhy == null;
    final keypadOk = _config.keypad && _why == null;
    final ready = online && (tillsOk || keypadOk);
    final notReady = switch (_config.mode) {
      'standalone' => _why,
      'both' => _tillWhy ?? _why,
      _ => _tillWhy,
    };
    final name = ref.read(tapProvider.notifier).terminalLabel;
    final pairing = _pairing;
    return Scaffold(
      body: SafeArea(
        child: Stack(children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: pairing != null
                  ? _PairingCode(
                      pairing: pairing,
                      secondsLeft: _pairingUntil?.difference(DateTime.now()).inSeconds.clamp(0, 9999),
                    )
                  : down && !_heard
                      ? const ConnectionWait()
                      : Column(mainAxisSize: MainAxisSize.min, children: [
                _ReadyMark(live: ready),
                const SizedBox(height: 28),
                Text(
                  ready ? tr('Ready for a payment') : (down ? tr('Waiting for the connection') : tr('Not ready')),
                  textAlign: TextAlign.center,
                  style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.6),
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Text(
                    ready
                        ? switch (_config.mode) {
                            'standalone' => tr('Tap New payment and type the amount.'),
                            'both' when !tillsOk => tr('Tap New payment here. Tills cannot send amounts yet: {0}', [_tillWhy ?? '']),
                            'both' when !keypadOk => tr('Send the amount from a till. On the till, choose {0} as the Vesopa Reader.', [name]),
                            'both' => tr('Send the amount from a till, or tap New payment here.'),
                            _ => tr('Send the amount from a till. On the till, choose {0} as the Vesopa Reader.', [name]),
                          }
                        : (down ? tr('Card payments carry on when it is back.') : (_refused ?? notReady ?? tr('Checking this device.'))),
                    textAlign: TextAlign.center,
                    style: t.titleMedium?.copyWith(color: context.goMuted, height: 1.35),
                  ),
                ),
                if (online && (!ready || (_config.takesTills && !tillsOk))) ...[
                  const SizedBox(height: 18),
                  OutlinedButton.icon(onPressed: _ready, icon: const Icon(Icons.refresh_rounded), label: Text(tr('Check again'))),
                ],
                // Owner, 2026-12-17: a way to start Tap to Pay again from nothing.
                if (online && _config.takesTills && _tillPay is StripeTapToPay && tapToPayHere(context)) ...[
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: _resetting ? null : _resetTap,
                    icon: const Icon(Icons.restart_alt_rounded),
                    label: Text(_resetting
                        ? tr('Resetting Tap to Pay…')
                        : _tillWhy == tapNeedsManager
                            ? tr('Set up Tap to Pay on iPhone')
                            : tr('Reset Tap to Pay')),
                  ),
                ],
                if (ready && keypadOk) ...[
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    key: const ValueKey('term-new-payment'),
                    onPressed: _newPayment,
                    icon: const Icon(Icons.dialpad_rounded),
                    label: Text(tr('New payment')),
                  ),
                ],
                const SizedBox(height: 10),
                TextButton.icon(onPressed: _recent, icon: const Icon(Icons.receipt_long_rounded), label: Text(tr('Recent payments'))),
              ]),
            ),
          ),
          Positioned(
            left: 20,
            top: 14,
            child: Row(children: [
              const GoMark(size: 26),
              const SizedBox(width: 10),
              Text(venue, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            ]),
          ),
          Positioned(
            right: 8,
            top: 4,
            child: IconButton(
              tooltip: tr('Settings'),
              onPressed: () => showModeSettings(context, ref),
              icon: const Icon(Icons.settings_rounded),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Text(tr('Card terminal · {0}', [name]), textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: context.goMuted)),
          ),
        ]),
      ),
    );
  }
}

/// The code a Windows till is waiting for, while it pairs with this terminal.
class _PairingCode extends StatelessWidget {
  const _PairingCode({required this.pairing, this.secondsLeft});
  final TerminalPairing pairing;
  final int? secondsLeft;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final left = secondsLeft;
    return Column(
      key: const ValueKey('term-pairing'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.link_rounded, size: 56, color: context.goLimeInk),
        const SizedBox(height: 16),
        Text(
          tr('Pair with {0}', [pairing.till]),
          textAlign: TextAlign.center,
          style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.4),
        ),
        const SizedBox(height: 20),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Semantics(
            label: tr('Pairing code {0}', [pairing.code.split('').join(' ')]),
            child: ExcludeSemantics(
              child: Text(
                pairing.grouped,
                style: t.displayLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                  letterSpacing: 6,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Text(
            tr('Type this code on {0} to pair it with this Vesopa Go. Its card payments will then come here.', [pairing.till]),
            textAlign: TextAlign.center,
            style: t.titleMedium?.copyWith(color: context.goMuted, height: 1.35),
          ),
        ),
        if (left != null) ...[
          const SizedBox(height: 14),
          Text(
            tr('The code ends in {0}:{1}', [left ~/ 60, (left % 60).toString().padLeft(2, '0')]),
            style: t.bodyMedium?.copyWith(color: context.goMuted, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ],
      ],
    );
  }
}

/// The contactless mark, breathing while the terminal is listening.
class _ReadyMark extends StatefulWidget {
  const _ReadyMark({required this.live});
  final bool live;

  @override
  State<_ReadyMark> createState() => _ReadyMarkState();
}

class _ReadyMarkState extends State<_ReadyMark> with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_ReadyMark old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final move = widget.live && ambientMotion(context);
    if (move && !_breath.isAnimating) _breath.repeat(reverse: true);
    if (!move && _breath.isAnimating) _breath.stop();
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colour = widget.live ? context.goLimeInk : context.goMuted;
    return AnimatedBuilder(
      animation: _breath,
      builder: (_, _) => Container(
        width: 168,
        height: 168,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colour.withValues(alpha: 0.10 + 0.06 * _breath.value),
          border: Border.all(color: colour.withValues(alpha: 0.35 + 0.35 * _breath.value), width: 3),
        ),
        child: Icon(widget.live ? Icons.contactless_rounded : Icons.contactless_outlined, size: 84, color: colour),
      ),
    );
  }
}
