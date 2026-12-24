/// The reading page: one page for every card Go reads.
///
/// What it opens on is what the device can do (owner, 2026-12-23: "in non NFC
/// devices it shows only the QR directly first"):
///
///   * no NFC (every iPad, many tablets): the camera, already on. Tapping is
///     never mentioned: a device that cannot do it has no reason to say so.
///   * Android with NFC: tapping and the camera together, both live. NFC there
///     but switched off: the camera, and one line that switches it on.
///   * iPhone: the camera, and "Tap a card". Apple draws its own sheet for NFC
///     and wants a person to have asked for it.
///   * no camera (a TV, a box): the box for the number.
///
/// Everywhere: this device's Vesopa Reader listens too and is named, and a
/// reader that types what it reads (USB, Bluetooth) is heard.
///
/// A staff card is only ever tapped, never photographed: its number is as good
/// as the card. A device that cannot read one says what to do instead.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../data/session.dart' show apiProvider, tapProvider;
import '../reader/vesopa_reader.dart';
import '../ui/device_prefs.dart';
import '../ui/pages/card_names.dart';
import '../ui/theme.dart';
import '../ui/tv.dart';
import 'code_camera.dart';
import 'smart_tap.dart';
import 'staff_card.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// What a typing reader sent, trimmed, if it looks like a card: at least four
/// characters, no spaces inside.
@visibleForTesting
String? readerCode(String typed) {
  final t = typed.trim();
  return t.length >= 4 && !t.contains(RegExp(r'\s')) ? t : null;
}

/// This device's own NFC as the page uses it, so that a test can stand in.
class CardNfc {
  CardNfc._();
  static Future<NfcState> Function() state = nfcState;
  static Future<String?> Function() read = _read;
  static Future<void> Function() cancel = StaffCardReader.cancel;

  // Long enough to find the card in a pocket; the page's own close stops it.
  static Future<String?> _read() => StaffCardReader.readOnce(timeout: const Duration(minutes: 2));

  @visibleForTesting
  static void debugReset() {
    state = nfcState;
    read = _read;
    cancel = StaffCardReader.cancel;
  }
}

/// Reads one card. Answers with its id (NFC), its code (camera) or what was
/// typed; null when the clerk closed the page.
///
/// [camera] false is for a staff card: NFC and the reader only.
/// [title] is shown on a device that can be tapped; one that cannot shows
/// [scanTitle], or "Whose card is it?", so nothing there talks about tapping.
/// [hint] says where to hold the card, [cameraHint] what to show the camera.
/// [typing] offers a box for the number; by default wherever the camera is
/// offered. [numberLabel] names that number.
/// [names] offers "Find by name", and answers with the number of the customer
/// chosen: only where the caller looks a member up.
/// [join] shows the venue's own code for joining, on a tablet, when it has one.
Future<String?> readCard(
  BuildContext context, {
  required String title,
  String? hint,
  bool camera = true,
  bool? typing,
  String? cameraHint,
  String? scanTitle,
  String? numberLabel,
  bool names = false,
  bool? join,
}) =>
    Navigator.of(context).push<String>(MaterialPageRoute<String>(
      fullscreenDialog: true,
      builder: (page) => CardReadView(
        title: title,
        scanTitle: scanTitle,
        hint: hint,
        about: cameraHint ?? tr('Point the camera at the code on the card'),
        camera: camera,
        typing: typing ?? camera,
        numberLabel: numberLabel,
        names: names,
        join: join ?? camera,
        onRead: (code) => Navigator.pop(page, code),
        onClose: () => Navigator.pop(page),
      ),
    ));

/// What the page is told about a tap on the Vesopa Reader: words to show, and
/// whether the reader goes on listening.
typedef ReaderNote = ({String? words, bool again});

/// The reading page's own widget, for a page that goes on to say whose card it
/// was (member_sheet.dart). Taken off the screen, it lets the camera, the NFC
/// and the reader go.
class CardReadView extends StatefulWidget {
  const CardReadView({
    super.key,
    required this.title,
    required this.onRead,
    required this.onClose,
    this.scanTitle,
    this.hint,
    this.about,
    this.camera = true,
    this.typing = true,
    this.startTyping = false,
    this.numberLabel,
    this.names = false,
    this.join = false,
    this.note,
    this.identify,
    this.onIdentified,
  });

  final String title;
  final String? scanTitle;
  final String? hint;

  /// One quiet sentence beside the camera, on a wide screen.
  final String? about;
  final bool camera;
  final bool typing;

  /// Open on the box for the number ("Type the number" on a card not known).
  final bool startTyping;
  final String? numberLabel;
  final bool names;
  final bool join;

  /// What the last try came to ("This card is not linked to a member yet").
  final String? note;

  /// Ask the reader whose card it is, not only its id: the purpose of an
  /// identify job ('member'), answered to [onIdentified].
  final String? identify;
  final Future<ReaderNote> Function(ReaderResult)? onIdentified;

  final ValueChanged<String> onRead;
  final VoidCallback onClose;

  @override
  State<CardReadView> createState() => _CardReadViewState();
}

/// This device's own NFC: [ask] is an iPhone waiting for "Tap a card".
enum _Tap { none, off, ask, listening }

class _CardReadViewState extends State<CardReadView> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
  final _typed = TextEditingController();
  final _typedFocus = FocusNode();
  ModalRoute<Object?>? _route;

  // A phone that has NFC opens on both, before it has said it is switched on.
  late _Tap _tap = !GoDevice.hasNfc ? _Tap.none : (_apple ? (widget.camera ? _Tap.ask : _Tap.listening) : _Tap.listening);
  late bool _noCamera = !widget.camera || !GoDevice.hasCamera;
  late bool _typing = widget.startTyping && widget.typing;
  bool _read = false;
  bool _closed = false;

  /// "Find by name" is open over this page: the camera is let go meanwhile.
  bool _away = false;

  bool get _apple => defaultTargetPlatform == TargetPlatform.iOS;
  bool get _staff => !widget.camera;
  bool get _numberBox => widget.typing && (_typing || _noCamera);

  // A reader that types what it reads, over USB or Bluetooth, as a barcode
  // scanner does: Google Wallet Smart Tap and Apple Wallet NFC readers hand
  // the till the pass's card number this way (owner, 2026-11-19: "hold near
  // reader" for the club's Wallet cards). A quick burst of characters ending
  // in Enter is a card.
  final _burst = StringBuffer();
  DateTime _lastKey = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_readerKey);
    if (GoDevice.hasNfc) unawaited(_checkTap());
    unawaited(_listenVesopaReader());
    // The box is what this page opened on: ready to type in, on a TV too.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _numberBox) _typedFocus.requestFocus();
    });
  }

  // ---- This device's own NFC ---------------------------------------------------

  Future<void> _checkTap() async {
    final nfc = await CardNfc.state();
    if (!mounted || _closed) return;
    switch (nfc) {
      case NfcState.on:
        // An iPhone's own sheet comes up over the camera, so it waits to be
        // asked. For a staff card the person has just asked.
        if (_apple && !_staff) {
          setState(() => _tap = _Tap.ask);
        } else {
          unawaited(_listen());
        }
      case NfcState.off:
        setState(() => _tap = _Tap.off);
      case NfcState.none || NfcState.unknown:
        setState(() => _tap = _Tap.none);
    }
  }

  /// Waits for a tap for as long as the page is open. On an iPhone, once: its
  /// sheet has its own Cancel, and comes back only when asked for again.
  Future<void> _listen() async {
    setState(() => _tap = _Tap.listening);
    while (mounted && !_closed) {
      final from = DateTime.now();
      final id = await CardNfc.read();
      if (!mounted || _closed) return;
      if (id != null) return _tapped(id);
      if (_apple) return setState(() => _tap = _Tap.ask);
      // Nothing for two minutes: listen again. Refused at once: do not spin.
      if (DateTime.now().difference(from) < const Duration(seconds: 1)) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
  }

  /// A tap was read: a tick long enough to be seen, then the answer.
  Future<void> _tapped(String id) async {
    setState(() => _read = true);
    unawaited(HapticFeedback.mediumImpact());
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (mounted && !_closed) _finish(id);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the phone's NFC settings: switched on there, it works at once.
    if (state == AppLifecycleState.resumed && _tap == _Tap.off) unawaited(_checkTap());
  }

  // ---- This device's Vesopa Reader ---------------------------------------------

  // ESP32 + PN532 (lib/reader/vesopa_reader.dart), when it has one: a card
  // tapped on it is read here as well.
  final _readerStop = Completer<void>();
  String? _readerName;
  String? _readerWords;
  bool _readerOn = false;

  Future<void> _listenVesopaReader() async {
    final ProviderContainer scope;
    // The Google Wallet reader key, refreshed each time the page opens.
    try {
      scope = ProviderScope.containerOf(context, listen: false);
      unawaited(SmartTap.refresh(scope.read(apiProvider)));
    } catch (_) {
      return;
    }
    await VesopaReaders.load();
    final r = VesopaReaders.current;
    if (r == null || !mounted || _closed) return;
    final ask = widget.identify;
    // The demo has nobody to ask whose card it is.
    if (ask != null && scope.read(tapProvider).demo) return;
    setState(() {
      _readerName = r.name;
      _readerWords = null;
      _readerOn = true;
    });
    final until = DateTime.now().add(const Duration(minutes: 2));
    while (mounted && !_closed && DateTime.now().isBefore(until)) {
      final ReaderResult res;
      if (ask == null) {
        res = await VesopaReaders.run(scope.read(apiProvider), r, kind: 'read', cancel: _readerStop.future, limit: until.difference(DateTime.now()));
      } else {
        res = await VesopaReaders.identify(scope.read(apiProvider), r, purpose: ask, prompt: tr('Tap member card'), cancel: _readerStop.future);
      }
      if (!mounted || _closed) return;
      if (res.status == 'read' && ask != null) {
        final note = await widget.onIdentified!(res);
        if (!mounted || _closed) return;
        setState(() => _readerWords = note.words);
        if (note.again) continue;
        break;
      }
      if (res.status == 'read') {
        // A phone's id changes every tap: not a card number, so keep listening.
        if (res.phone) continue;
        if (res.uid != null) return _tapped(res.uid!);
        break;
      }
      // It ran out of time on its own: asked again until the page's own time is up.
      if (res.status == 'timeout') continue;
      setState(() => _readerWords = res.message);
      break;
    }
    if (mounted && !_closed) setState(() => _readerOn = false);
  }

  // ---- A reader that types -----------------------------------------------------

  bool _readerKey(KeyEvent event) {
    if (event is! KeyDownEvent || _closed || _route?.isCurrent == false) return false;
    final now = DateTime.now();
    if (now.difference(_lastKey) > const Duration(milliseconds: 400)) _burst.clear();
    _lastKey = now;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      final code = readerCode(_burst.toString());
      _burst.clear();
      // In the box already, typed by the reader or by hand: the box has all of
      // it, where the burst may be only the end of a number typed in two goes.
      if (code == null || (_typedFocus.hasFocus && _typed.text.trim().isNotEmpty)) return false;
      setState(() => _read = true);
      unawaited(HapticFeedback.mediumImpact());
      _finish(code);
      return true;
    }
    final c = event.character;
    if (c != null && c.length == 1 && c.codeUnitAt(0) >= 0x20) _burst.write(c);
    return false;
  }

  // ---- The answer ----------------------------------------------------------------

  void _finish(String value) {
    final code = value.trim();
    if (_closed || code.isEmpty) return;
    _closed = true;
    // Tapped while looking for the name: that page goes first.
    final route = _route;
    if (route != null && !route.isCurrent) Navigator.of(context).popUntil((r) => r == route);
    widget.onRead(code);
  }

  void _seen(String code) {
    if (_closed) return;
    unawaited(HapticFeedback.mediumImpact());
    _finish(code);
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    widget.onClose();
  }

  Future<void> _byName() async {
    setState(() => _away = true);
    final code = await findByName(context);
    if (!mounted || _closed) return;
    if (code != null) return _finish(code);
    setState(() => _away = false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (ambientMotion(context) && !_pulse.isAnimating) _pulse.repeat();
  }

  @override
  void dispose() {
    _closed = true;
    if (!_readerStop.isCompleted) _readerStop.complete();
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_readerKey);
    if (GoDevice.hasNfc) unawaited(CardNfc.cancel());
    _pulse.dispose();
    _typed.dispose();
    _typedFocus.dispose();
    super.dispose();
  }

  // ---- The page --------------------------------------------------------------------

  // A phone reads cards on a dark page whatever the theme, as the camera and
  // the rings are drawn to be seen on it. Made once: a theme is slow to make.
  static final _dark = <(String?, Color, bool), ThemeData>{};

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final phone = size.shortestSide < 600;
    final page = Builder(
      builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: context.goDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Scaffold(
          body: SafeArea(
            child: Padding(
              padding: phone ? const EdgeInsets.fromLTRB(16, 12, 16, 16) : const EdgeInsets.fromLTRB(30, 26, 30, 26),
              child: size.width > size.height && size.width >= 480 ? _wide(context, phone) : _tall(context, phone),
            ),
          ),
        ),
      ),
    );
    if (!phone || context.goDark) return page;
    final font = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    return Theme(data: _dark[(font, Tp.lime, GoDevice.remote.value)] ??= tvFocusTheme(Tp.theme(Brightness.dark, font: font)), child: page);
  }

  /// The rings: this phone is listening. Not over an iPhone's camera, where
  /// Apple's own sheet says so.
  bool get _rings => _tap == _Tap.listening && (!_apple || _staff);

  Widget _header(BuildContext context, bool phone) {
    final canTap = _tap != _Tap.none || _readerName != null;
    return Row(children: [
      Expanded(
        child: Semantics(
          header: true,
          child: Text(
            canTap ? widget.title : (widget.scanTitle ?? (_staff ? tr('Staff card') : tr('Whose card is it?'))),
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: phone ? 24 : 32, height: 1.15, fontWeight: FontWeight.w700),
          ),
        ),
      ),
      const SizedBox(width: 12),
      IconButton(
        tooltip: tr('Close'),
        onPressed: _close,
        style: _square(context, phone),
        icon: const Icon(Icons.close_rounded, size: 24),
      ),
    ]);
  }

  ButtonStyle _square(BuildContext context, bool phone) => IconButton.styleFrom(
        fixedSize: Size.square(phone ? 48 : 52),
        backgroundColor: phone ? context.goRaised : context.goCard,
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        side: phone || GoDevice.remote.value ? null : BorderSide(color: context.goLine, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius)),
      );

  /// Portrait: the rings, the camera under them, and the other ways at the foot.
  Widget _tall(BuildContext context, bool phone) {
    final k = (MediaQuery.sizeOf(context).height / 852).clamp(0.55, 1.4);
    final camera = !_noCamera && !_numberBox;
    return _Fill(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _header(context, phone),
        SizedBox(height: phone ? 12 : 22),
        ..._said(context),
        if (_staff)
          Expanded(child: _staffBody(context, 226 * k))
        else ...[
          if (!phone && !_rings) ..._about(context),
          if (_rings) ...[
            _ring(236 * k),
            const SizedBox(height: 10),
            _words(context, camera ? tr('or show its code here') : null),
            const SizedBox(height: 14),
          ],
          if (_numberBox)
            _number(context)
          else if (_rings)
            SizedBox(height: math.max(150, 262 * k), child: _cameraView(null))
          else
            // Tight, so the page can be measured without asking the camera.
            Expanded(child: SizedBox(height: math.max(180, 300 * k), child: _cameraView(tr('Show the code to the camera')))),
          ..._ways(context, phone),
          if (_rings || _numberBox) const Spacer(),
          const SizedBox(height: 14),
          _others(context, phone, side: true),
          if (!phone) ..._joinBox(context),
        ],
      ]),
    );
  }

  /// Landscape: the camera on the left, everything else down the right.
  Widget _wide(BuildContext context, bool phone) {
    final side = (MediaQuery.sizeOf(context).width * 0.36).clamp(210.0, 400.0);
    // A TV with only the number to type: in the middle, with nothing beside it.
    final alone = _noCamera && !widget.names && !_rings && _readerName == null && _tap == _Tap.none && phone && widget.note == null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header(context, phone),
      SizedBox(height: phone ? 10 : 22),
      Expanded(
        child: _staff
            ? _Fill(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [..._said(context), Expanded(child: _staffBody(context, phone ? 120 : 226))]))
            : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(
                  child: _numberBox
                      ? _Fill(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: _number(context))))
                      : _cameraView(tr('Show the code to the camera')),
                ),
                if (!alone) SizedBox(width: phone ? 16 : 28),
                if (!alone) SizedBox(
                  width: side,
                  child: _Fill(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      ..._said(context),
                      if (_rings) ...[
                        _ring(phone ? 110 : 200),
                        const SizedBox(height: 8),
                        _words(context, _numberBox ? null : tr('or show its code to the camera')),
                        const SizedBox(height: 14),
                      ] else if (!phone)
                        ..._about(context),
                      _others(context, phone, side: false),
                      ..._ways(context, phone),
                      const Spacer(),
                      ..._joinBox(context),
                    ]),
                  ),
                ),
              ]),
      ),
    ]);
  }

  List<Widget> _about(BuildContext context) => [
        if (widget.about != null) ...[
          Text(widget.about!, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 18, fontWeight: FontWeight.w400, color: context.goMuted, height: 1.35)),
          const SizedBox(height: 14),
        ],
      ];

  /// What the last try came to, above everything else.
  List<Widget> _said(BuildContext context) => [
        if (widget.note != null) ...[
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: context.goRaised, borderRadius: BorderRadius.circular(Tp.radius)),
              child: Text(widget.note!, style: Theme.of(context).textTheme.bodyLarge),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ];

  Widget _cameraView(String? caption) => _away
      ? const SizedBox.expand()
      : CodeCameraView(
          caption: caption,
          read: _read,
          onCode: _seen,
          onNone: () => setState(() => _noCamera = true),
        );

  Widget _ring(double size) => Semantics(
        liveRegion: true,
        label: _read ? tr('Card read') : tr('Ready to read'),
        child: SizedBox(
          height: size,
          child: AnimatedBuilder(
            animation: _pulse,
            builder: (_, _) => CustomPaint(painter: _RingsPainter(progress: _pulse.isAnimating ? _pulse.value : null, read: _read, colour: Tp.lime, on: Tp.onLime)),
          ),
        ),
      );

  Widget _words(BuildContext context, String? then) {
    final t = Theme.of(context).textTheme;
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final where = _apple
        ? tr('Hold the card near the top of the iPhone')
        : widget.hint ?? (tablet ? tr('Hold the card to the back of this screen') : tr('Hold the card to the phone'));
    return Column(children: [
      Text(_read ? tr('Card read') : where, textAlign: TextAlign.center, style: t.titleLarge?.copyWith(fontSize: 22, height: 1.25, fontWeight: FontWeight.w600)),
      if (then != null && !_read)
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(then, textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(letterSpacing: 0, color: context.goMuted)),
        ),
    ]);
  }

  /// A staff card: tapped here or on the reader. Neither: what to do instead,
  /// said plainly, and never the camera.
  Widget _staffBody(BuildContext context, double ring) {
    final t = Theme.of(context).textTheme;
    final nothing = _tap == _Tap.none && _readerName == null;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_rings) ...[
            _ring(ring),
            const SizedBox(height: 14),
            _words(context, null),
          ] else if (nothing) ...[
            Icon(Icons.badge_rounded, size: 56, color: context.goMuted),
            const SizedBox(height: 14),
            Text(tr('This device cannot read a staff card'), textAlign: TextAlign.center, style: t.titleLarge?.copyWith(fontSize: 22, height: 1.25)),
            const SizedBox(height: 6),
            Text(
              tr('Sign in with your PIN here. To read a card, use a phone that takes taps, or add a Vesopa Reader under Cards.'),
              textAlign: TextAlign.center,
              style: t.bodyLarge?.copyWith(letterSpacing: 0, color: context.goMuted),
            ),
          ],
          ..._ways(context, true),
        ]),
      ),
    );
  }

  /// The other ways a card can be tapped here: Apple's sheet, NFC that is
  /// switched off, and the Vesopa Reader by its name.
  List<Widget> _ways(BuildContext context, bool phone) {
    final t = Theme.of(context).textTheme;
    Widget line(IconData icon, String words, {String? press, VoidCallback? onPressed, Key? key}) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(children: [
            Icon(icon, size: 20, color: context.goMuted),
            const SizedBox(width: 10),
            Expanded(child: Text(words, style: t.bodyMedium?.copyWith(letterSpacing: 0, color: context.goMuted))),
            if (press != null)
              TextButton(
                key: key,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: context.goLimeInk, textStyle: t.labelLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
                onPressed: onPressed,
                child: Text(press),
              ),
          ]),
        );
    return [
      if (_tap == _Tap.ask || (_tap == _Tap.listening && !_rings))
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: FilledButton.icon(
            key: const ValueKey('tap-a-card'),
            onPressed: _tap == _Tap.ask ? () => unawaited(_listen()) : null,
            icon: SizedBox.square(dimension: 24, child: CustomPaint(painter: _WavesPainter(Tp.onLime))),
            label: Text(tr('Tap a card')),
          ),
        ),
      if (_tap == _Tap.off)
        line(Icons.nfc_rounded, tr('Tapping is switched off on this device.'), press: tr('Turn it on'), key: const ValueKey('nfc-on'), onPressed: () => unawaited(DevicePrefs.openNfcSettings())),
      if (_readerName != null)
        line(
          Icons.sensors_rounded,
          _readerWords ?? (_readerOn ? tr('Or tap the card on {0}', [_readerName]) : tr('{0} has stopped listening.', [_readerName])),
          press: _readerOn ? null : tr('Try again'),
          key: const ValueKey('reader-again'),
          onPressed: () => unawaited(_listenVesopaReader()),
        ),
    ];
  }

  /// Type the number, find by name.
  Widget _others(BuildContext context, bool phone, {required bool side}) {
    final typed = _numberBox && !_noCamera;
    // The short words only where there are two keys side by side.
    final short = side && phone && widget.names;
    final keys = [
      if (typed)
        _key(context, phone, Icons.qr_code_scanner_rounded, tr('Show the code instead'), () => setState(() => _typing = false), 'show-code')
      else if (widget.typing && !_noCamera)
        _key(context, phone, Icons.keyboard_alt_outlined, short ? tr('Type it') : tr('Type the number'), () => setState(() => _typing = true), 'type-number'),
      if (widget.names) _key(context, phone, Icons.search_rounded, short ? tr('By name') : tr('Find by name'), () => unawaited(_byName()), 'by-name'),
    ];
    if (keys.length < 2) return keys.isEmpty ? const SizedBox() : keys.first;
    // Two across while both still read on one line, else one above the other.
    final room = (MediaQuery.sizeOf(context).width - 42) / 2;
    if (side && room >= (typed ? 230 : 134) * MediaQuery.textScalerOf(context).scale(16) / 16) {
      return Row(children: [Expanded(child: keys[0]), const SizedBox(width: 10), Expanded(child: keys[1])]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [keys[0], SizedBox(height: phone ? 10 : 14), keys[1]]);
  }

  Widget _key(BuildContext context, bool phone, IconData icon, String words, VoidCallback onPressed, String key) => OutlinedButton.icon(
        key: ValueKey(key),
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          minimumSize: Size(56, phone ? 56 : 62),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          backgroundColor: phone ? context.goRaised : context.goCard,
          // A remote's focus ring is the theme's (tv.dart), so it is left alone.
          side: GoDevice.remote.value ? null : (phone ? BorderSide.none : BorderSide(color: context.goLine, width: 1.5)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius)),
        ),
        icon: Icon(icon, size: 22),
        label: Text(words, textAlign: TextAlign.center),
      );

  Widget _number(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('card-number'),
          controller: _typed,
          focusNode: _typedFocus,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          onSubmitted: _finish,
          style: Theme.of(context).textTheme.titleLarge,
          decoration: InputDecoration(labelText: widget.numberLabel ?? tr('Card or member number')),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const ValueKey('use-number'),
          onPressed: () => _finish(_typed.text),
          child: Text(tr('Use this number'), textAlign: TextAlign.center),
        ),
      ]);

  /// "New here?": the customer joins on their own phone. Only when the back
  /// office has said where (its loyalty app's address); no address, no box.
  List<Widget> _joinBox(BuildContext context) {
    if (!widget.join || MediaQuery.sizeOf(context).shortestSide < 600) return const [];
    String url;
    try {
      url = ProviderScope.containerOf(context, listen: false).read(tapProvider).config.joinUrl;
    } catch (_) {
      return const [];
    }
    if (url.isEmpty) return const [];
    final t = Theme.of(context).textTheme;
    return [
      const SizedBox(height: 14),
      Container(
        key: const ValueKey('new-here'),
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(color: context.goCard, borderRadius: BorderRadius.circular(24)),
        child: Row(children: [
          // White under it on every theme, or a phone cannot read it.
          Container(
            width: 132,
            height: 132,
            padding: EdgeInsets.all(context.goDark ? 8 : 0),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(context.goDark ? 10 : 0)),
            child: QrImageView(data: url, padding: EdgeInsets.zero, backgroundColor: Colors.white),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('New here?'), style: t.titleLarge?.copyWith(fontSize: 21, height: 1.2, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(tr('They scan this with their own phone and join.'), style: t.bodyLarge?.copyWith(letterSpacing: 0, color: context.goMuted)),
            ]),
          ),
        ]),
      ),
    ];
  }
}

/// As tall as the room there is, and longer when it has to be (large text, a
/// phone on its side): then it scrolls.
class _Fill extends StatelessWidget {
  const _Fill({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (_, box) => SingleChildScrollView(
          child: ConstrainedBox(constraints: BoxConstraints(minHeight: box.maxHeight), child: IntrinsicHeight(child: child)),
        ),
      );
}

/// Three waves, drawn as the design draws them. Not the payment mark: nothing
/// is paid with here.
void _drawWaves(Canvas canvas, Rect box, Color colour) {
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.2
    ..strokeCap = StrokeCap.round
    ..color = colour;
  canvas
    ..save()
    ..translate(box.left, box.top)
    ..scale(box.width / 24);
  final waves = Path()
    ..moveTo(7, 6)
    ..relativeCubicTo(3, 3.5, 3, 8.5, 0, 12)
    ..moveTo(11, 4)
    ..relativeCubicTo(4, 4.7, 4, 11.3, 0, 16)
    ..moveTo(15, 2)
    ..relativeCubicTo(5, 6, 5, 14, 0, 20);
  canvas
    ..drawPath(waves, paint)
    ..restore();
}

class _WavesPainter extends CustomPainter {
  const _WavesPainter(this.colour);
  final Color colour;
  @override
  void paint(Canvas canvas, Size size) => _drawWaves(canvas, Offset.zero & size, colour);
  @override
  bool shouldRepaint(_WavesPainter old) => old.colour != colour;
}

/// The disc to hold a card to, and two rings round it that breathe while the
/// phone listens ([progress] null: still). A tick once a card is read.
class _RingsPainter extends CustomPainter {
  const _RingsPainter({required this.progress, required this.read, required this.colour, required this.on});
  final double? progress;
  final bool read;
  final Color colour;
  final Color on;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final full = size.shortestSide;
    final p = progress;
    final breath = p == null ? 0.0 : math.sin(p * 2 * math.pi) * 0.14;
    for (final (width, alpha) in [(0.958, 0.25 + breath), (0.729, 0.5 - breath)]) {
      canvas.drawCircle(centre, full * width / 2 - 1.5, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = colour.withValues(alpha: alpha.clamp(0.08, 1.0)));
    }
    final disc = full * 0.4746 / 2;
    canvas.drawCircle(centre, disc, Paint()..color = colour);
    if (read) {
      canvas.drawPath(
        Path()
          ..moveTo(centre.dx - disc * 0.36, centre.dy + disc * 0.02)
          ..lineTo(centre.dx - disc * 0.1, centre.dy + disc * 0.28)
          ..lineTo(centre.dx + disc * 0.4, centre.dy - disc * 0.26),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = disc * 0.16
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = on,
      );
    } else {
      _drawWaves(canvas, Rect.fromCenter(center: centre, width: disc * 0.96, height: disc * 0.96), on);
    }
  }

  @override
  bool shouldRepaint(_RingsPainter old) => old.progress != progress || old.read != read || old.colour != colour || old.on != on;
}
