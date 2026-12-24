/// Before selling: the first screen on a new device (Continue with Vesopa,
/// register a venue, or the demo) and the clerk's PIN.
///
/// The sign-in is Go's own (PKCE in the system browser, the device
/// commissioned as a till seat); Lite only brings its own face, and always
/// runs as a counter till on its own -- no tables, no shared bills.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import '../../nfc/card_read_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../ui/pages/link_screen_page.dart';
import '../../ui/tv.dart';
import 'package:vesopa_go/config/constants.dart' show apiBase;
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/recent_venues.dart';
import 'package:vesopa_go/data/clerk_auth.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/data/vesopa_sso.dart';
import 'package:vesopa_go/nfc/staff_card.dart';
import 'package:vesopa_go/ui/device_prefs.dart';
import 'package:vesopa_go/ui/go_frame.dart' show IdleScreen, IdleWallpaper, VenueMark;
import 'package:vesopa_go/ui/pages/sign_in_flow.dart';
import 'package:vesopa_go/ui/pages/welcome.dart' show RegisterPage;
import 'package:vesopa_go/ui/theme.dart';

import '../data/lite_demo.dart';
import 'package:vesopa_go/data/demo_venue.dart';
import 'package:vesopa_go/ui/pages/switch_venue.dart';
import 'brand.dart';
import 'intro_tour.dart';
import 'package:vesopa_go/l10n/tr.dart';

class LiteWelcomePage extends ConsumerStatefulWidget {
  const LiteWelcomePage({super.key});
  @override
  ConsumerState<LiteWelcomePage> createState() => _LiteWelcomePageState();
}

class _LiteWelcomePageState extends ConsumerState<LiteWelcomePage> {
  bool _busy = false;
  String? _error;
  List<RecentVenue> _recent = const [];

  @override
  void initState() {
    super.initState();
    RecentVenues.load().then((v) {
      if (mounted) setState(() => _recent = v);
    });
    // From the menu's "Switch venue or account": straight to Vesopa's picker.
    if (RecentVenues.switchOnOpen) {
      RecentVenues.switchOnOpen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _signIn(selectAccount: true);
      });
    } else if (GoDevice.isTv) {
      // A television cannot complete a sign-in page: it shows its code.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _connectWithCode();
      });
    }
  }

  void _connectWithCode() =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LinkScreenPage()));

  Future<void> _signIn({bool selectAccount = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sso = await ref.read(apiProvider).signInClient();
      final idToken = await VesopaSso(issuer: sso.issuer, clientId: sso.clientId).authorize(selectAccount: selectAccount || _recent.isNotEmpty);
      if (!mounted) return;
      await commissionDevice(context, ref, idToken);
    } on SsoFailed catch (e) {
      setState(() => _error = e.message);
    } on TapApiError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final actions = <Widget>[
      if (_error != null) ...[
        Text(_error!, textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: Tp.danger)),
        const SizedBox(height: 12),
      ],
      VesopaSignInButton(onPressed: _busy ? null : () => _signIn(), busy: _busy),
      const SizedBox(height: 12),
      SizedBox(
        height: 52,
        child: OutlinedButton.icon(
          onPressed: _busy ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RegisterPage())),
          icon: const Icon(Icons.storefront_rounded),
          label: Text(tr('Register a new venue')),
        ),
      ),
      const SizedBox(height: 4),
      // A screen, a TV or a spare tablet: let in from a device that is already
      // signed in, with nothing to type (2026-11-16).
      TextButton.icon(
        onPressed: _busy ? null : _connectWithCode,
        icon: const Icon(Icons.qr_code_2_rounded),
        label: Text(tr('Connect with a code')),
      ),
      if (_recent.isNotEmpty) ...[
        const SizedBox(height: 18),
        Text(tr('Signed in here before'), textAlign: TextAlign.center, style: t.labelLarge?.copyWith(color: t.bodySmall?.color)),
        const SizedBox(height: 8),
        Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
          for (final v in _recent)
            ActionChip(
              avatar: const CustomPaint(size: Size(18, 18), painter: VesopaMarkPainter()),
              label: Text(v.name),
              onPressed: _busy ? null : () => _signIn(selectAccount: true),
            ),
        ]),
      ],
    ];
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 900 && box.maxWidth > box.maxHeight;
          final brand = Row(
            mainAxisAlignment: wide ? MainAxisAlignment.start : MainAxisAlignment.center,
            children: const [GoMark(size: 44), SizedBox(width: 12), GoWordmark(size: 28, mark: false)],
          );
          final tagline = Text(tr('A fast till for bars, clubs, pop-ups and beer gardens, on a phone, a tablet or a handheld terminal.'),
              textAlign: wide ? TextAlign.left : TextAlign.center,
              style: t.titleMedium?.copyWith(color: t.bodySmall?.color, height: 1.35));
          if (wide) {
            // iPad on its side, a big tablet or a desktop window: the films on
            // the left as large as the height allows, signing in on the right.
            final scene = math.min(box.maxHeight * 0.56, (box.maxWidth - 520) * 0.82).clamp(260.0, 620.0);
            return Row(children: [
              Expanded(child: Center(child: Padding(padding: const EdgeInsets.all(24), child: IntroTour(sceneSize: scene)))),
              SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 48, 40, 32),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight - 80),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      brand,
                      const SizedBox(height: 14),
                      tagline,
                      const SizedBox(height: 36),
                      ...actions,
                      ..._demo(),
                    ]),
                  ),
                ),
              ),
            ]);
          }
          // Phones and an upright iPad: one centred column; the films sized
          // so the buttons still sit on the first screen.
          final scene = math.min(box.maxWidth - 64, box.maxHeight * 0.36).clamp(180.0, 460.0);
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      brand,
                      SizedBox(height: box.maxHeight < 700 ? 8 : 14),
                      IntroTour(sceneSize: scene, compact: box.maxHeight < 760),
                      SizedBox(height: box.maxHeight < 700 ? 14 : 24),
                      ...actions,
                      ..._demo(),
                    ]),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  List<Widget> _demo() => [
                // The demo is gone from the store builds (owner, 2026-10-28):
                // reviewers sign in to The Vesopa Kitchen. It stays in a
                // developer build, where the tests drive it, and in the web
                // showroom (GO_DEMO_ONLY).
                if (kDebugMode) const SizedBox(height: 4),
                if (kDebugMode) TextButton(
                  key: const ValueKey('demo'),
                  onPressed: _busy
                      ? null
                      : () => ref.read(tapProvider.notifier).startDemo(
                            venue: liteDemoVenue,
                            staff: liteDemoClerks,
                            categories: liteDemoCategories,
                            products: liteDemoProducts,
                            tables: demoTables,
                          ),
                  child: Text(tr('Try the demo')),
                ),
              ];
}

/// Nobody signed on: the venue's wallpaper behind the staff and the PIN pad,
/// as the till's sign-in. Each way in is the venue's to switch off (back
/// office, Vesopa Go options > Signing in): the PIN, the staff tiles, a staff
/// card, Face ID / fingerprint; signing in can clock the member of staff in.
class LiteLockPage extends ConsumerStatefulWidget {
  const LiteLockPage({super.key});
  @override
  ConsumerState<LiteLockPage> createState() => _LiteLockPageState();
}

class _LiteLockPageState extends ConsumerState<LiteLockPage> with SingleTickerProviderStateMixin {
  final _auth = ClerkAuth();
  String _pin = '';
  String? _error;
  bool _nfc = false;
  bool _bio = false;
  Clerk? _picked;
  bool _idle = false;
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  @override
  void initState() {
    super.initState();
    StaffCardReader.available().then((v) => mounted ? setState(() => _nfc = v) : null);
    _auth.biometricsAvailable().then((v) => mounted ? setState(() => _bio = v) : null);
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  Future<void> _signOn(Clerk clerk) async {
    final s = ref.read(tapProvider);
    ref.read(tapProvider.notifier).signOn(clerk);
    if (s.config.go.loginClockIn && !s.demo) {
      // Clocked in on the first sign-in of the shift; already in stays in.
      ref.read(apiProvider).clockIn(clerk.id).catchError((Object _) => false);
    }
  }

  void _wrong(String why) {
    // Felt as well as seen, and the pad starts again at the first digit.
    HapticFeedback.heavyImpact();
    HapticFeedback.vibrate();
    _shake.forward(from: 0);
    setState(() {
      _pin = '';
      _error = why;
    });
  }

  void _digit(String d) {
    if (_pin.length >= 8) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += d;
      _error = null;
    });
    final picked = _picked;
    final staff = picked == null ? ref.read(tapProvider).staff : [picked];
    final clerk = ClerkAuth.byPin(staff, _pin);
    if (clerk != null && ClerkAuth.hasLonger(staff, _pin)) {
      // Another PIN starts with these digits: wait a moment for another one.
      final typed = _pin;
      Future<void>.delayed(ClerkAuth.pinPause, () {
        if (mounted && _pin == typed) _signOn(clerk);
      });
    } else if (clerk != null) {
      _signOn(clerk);
    } else if (_pin.length >= _pinLength(staff)) {
      // Wrong as soon as it is as long as the venue's PINs (4 digits at most
      // venues), not after six (owner, 2026-10-31).
      _wrong(picked == null ? tr('That PIN is not on this venue\'s staff list') : tr('That is not {0}\'s PIN', [picked.name]));
    }
  }

  /// The longest PIN on the staff list (PINs are 1 to 8 digits): a PIN that
  /// long and matching nobody is wrong. 4 when nobody has one.
  static int _pinLength(List<Clerk> staff) {
    var n = 0;
    for (final c in staff) {
      if (c.pin.length > n) n = c.pin.length;
    }
    return n == 0 ? 4 : n.clamp(1, 8);
  }

  /// Cancel: what was typed goes, and the idle screen comes back when the
  /// venue has one (owner, 2026-10-31).
  void _cancel() {
    setState(() {
      _pin = '';
      _error = null;
      _picked = null;
      _idle = ref.read(tapProvider).config.go.idleEnabled;
    });
  }

  Future<void> _card() async {
    final id = await readCard(context, title: tr('Tap your staff card'), camera: false);
    if (id == null || !mounted) return;
    final clerk = ClerkAuth.byCard(ref.read(tapProvider).staff, id);
    if (clerk != null) {
      _signOn(clerk);
    } else {
      _wrong(tr('That card is not anyone\'s staff card. Set it in the back office under Staff.'));
    }
  }

  Future<void> _face() async {
    final last = ref.read(tapProvider).lastClerk;
    if (last != null && await _auth.unlockWithBiometrics(last)) _signOn(last);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    final go = s.config.go;
    final t = Theme.of(context).textTheme;
    final dim = t.bodySmall?.color ?? Colors.grey;
    final bio = go.loginBiometrics && _bio && s.lastClerk != null;
    final nfc = go.loginNfc && _nfc;
    final url = s.config.idleImageUrl;
    final wallpaper = url == null ? null : (url.startsWith('http') ? url : '$apiBase${url.startsWith('/') ? '' : '/'}$url');
    final picked = _picked;

    final pad = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Text(
            picked == null ? (go.loginPin ? tr('Enter your PIN') : tr('Tap your staff card')) : tr('Hello {0}', [picked.name.split(' ').first]),
            key: ValueKey(picked?.id),
            style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: Colors.white),
          ),
        ),
        const SizedBox(height: 18),
        if (go.loginPin) ...[
          AnimatedBuilder(
            animation: _shake,
            builder: (_, child) => Transform.translate(offset: Offset(12 * math.sin(_shake.value * math.pi * 6) * (1 - _shake.value), 0), child: child),
            // One dot per digit typed, no empty slots: PINs are 1 to 8 digits
            // (owner, 2026-12-17).
            child: _pin.isEmpty
                ? PinHint(style: t.bodySmall?.copyWith(color: dim))
                : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < _pin.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  margin: const EdgeInsets.all(8),
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _pin.length ? Tp.lime : Colors.transparent,
                    border: Border.all(color: i < _pin.length ? Tp.lime : dim, width: 2),
                  ),
                ),
            ]),
          ),
          SizedBox(height: 28, child: _error == null ? null : Text(_error!, textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: Tp.danger))),
          for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']])
            Row(children: [for (final d in row) _Key(label: d, onTap: () => _digit(d))]),
          Row(children: [
            _Key(icon: bio ? Icons.face_rounded : (nfc ? Icons.nfc_rounded : null), onTap: bio ? _face : (nfc ? _card : null)),
            _Key(label: '0', onTap: () => _digit('0')),
            _Key(icon: Icons.backspace_outlined, onTap: _pin.isEmpty ? null : () => setState(() => _pin = _pin.substring(0, _pin.length - 1))),
          ]),
        ] else ...[
          SizedBox(height: 28, child: _error == null ? null : Text(_error!, textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: Tp.danger))),
          if (nfc) FilledButton.icon(onPressed: _card, icon: const Icon(Icons.nfc_rounded), label: Text(tr('Read my staff card'))),
          if (bio) Padding(padding: const EdgeInsets.only(top: 10), child: OutlinedButton.icon(onPressed: _face, icon: const Icon(Icons.face_rounded), label: Text(tr('Face ID')))),
        ],
        const SizedBox(height: 8),
        TextButton(
          onPressed: _cancel,
          style: TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size(160, 48), textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          child: Text(tr('Cancel')),
        ),
        if (s.demo) Text(tr('Demo PINs: 1111 Sam (manager) · 2222 Alex · 3333 Priya'), style: t.bodySmall),
        const TestVenueExit(),
      ]),
    );

    if (_idle) return IdleScreen(onWake: () => setState(() => _idle = false));
    return Scaffold(
      backgroundColor: context.goDeep,
      body: Stack(fit: StackFit.expand, children: [
        // The idle picture as this device shows it: whole, or filling the
        // screen when chosen in its settings (iPhone, owner 2026-11-02).
        if (wallpaper != null) IdleWallpaper(url: wallpaper, fill: DevicePrefs.idleFill),
        const ColoredBox(color: Color(0xB3000000)),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(children: [
              Row(children: [
                // The venue's own logo, as on the idle screen.
                const VenueMark(height: 36),
                const SizedBox(width: 12),
                Expanded(child: Text(s.venue?.name ?? '', style: t.titleMedium?.copyWith(color: Colors.white), overflow: TextOverflow.ellipsis)),
                if (s.demo) Chip(label: Text(tr('Demo'))),
                if (!s.online) const Icon(Icons.cloud_off_rounded, color: Tp.amber),
                if (!s.demo) const _SyncMark(),
              ]),
              Expanded(
                child: Center(child: SingleChildScrollView(child: pad)),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({this.label, this.icon, this.onTap});
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: SizedBox(
            height: 64,
            child: label == null && icon == null
                ? null
                : Material(
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      key: label == null ? null : ValueKey('pin-$label'),
                      borderRadius: BorderRadius.circular(18),
                      onTap: onTap,
                      child: Center(
                        child: label != null
                            ? Text(label!, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, fontFeatures: Tp.tabular))
                            : Icon(icon, size: 26),
                      ),
                    ),
                  ),
          ),
        ),
      );
}

/// The venue's menu, staff and settings: turning while they are being
/// fetched, a tick once they are in. A tap fetches them again (owner,
/// 2026-10-31: "a sync icon here if new stuff is added").
class _SyncMark extends ConsumerWidget {
  const _SyncMark();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.read(tapProvider.notifier);
    return ValueListenableBuilder<bool>(
      valueListenable: session.syncing,
      builder: (context, busy, _) => IconButton(
        tooltip: busy ? tr('Fetching the menu and staff') : tr('Menu and staff are up to date. Tap to fetch again.'),
        onPressed: busy ? null : session.refresh,
        icon: busy
            ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
            : const Icon(Icons.cloud_done_rounded, color: Colors.white),
      ),
    );
  }
}
