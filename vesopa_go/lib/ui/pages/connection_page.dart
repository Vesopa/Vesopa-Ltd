/// Network and hardware, as Go sees it (owner, 2026-11-03: the till controls
/// the hotspot, adapters, Bluetooth and USB; Go shows). iPhone and iPad let no
/// app switch Wi-Fi or Bluetooth, and Android very little, so this page reads
/// and warns; the switches are on the Windows till (Settings > Network and
/// hardware), including the hotspot this device can join.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../payments/payment_service.dart' show tapName;
import '../../config/constants.dart' show apiBase;
import '../../counter/data/lite_state.dart' show cardVia, liteSettingsProvider;
import '../../counter/ui/receipt_print.dart' show receiptPrinter;
import '../../data/lan/lan_service.dart';
import '../../data/session.dart';
import '../../payments/go_terminal.dart' show GoTerminalChoice;
import '../../reader/vesopa_reader.dart';
import '../device_prefs.dart';
import '../gateway_mark.dart' show cardGatewayProvider;
import '../theme.dart';
import '../vesopa_reader_tile.dart';
import 'vesopa_reader_page.dart' show VesopaReaderPage;
import 'package:vesopa_go/l10n/tr.dart';

/// One line on the page: what it is, how it is, and whether that is good.
class ConnRow {
  const ConnRow(this.icon, this.label, this.value, {this.ok = true, this.neutral = false, this.onTap, this.trailing});
  final IconData icon;
  final String label;
  final String value;
  final bool ok;

  /// Information, not a state: no green or amber dot.
  final bool neutral;
  final VoidCallback? onTap;
  final Widget? trailing;
}

/// A titled group of rows, for what a kitchen or a display adds of its own.
class ConnSection {
  const ConnSection(this.title, this.rows, {this.warnings = const []});
  final String title;
  final List<ConnRow> rows;

  /// Shown at the top of the page while they hold.
  final List<String> warnings;
}

/// What the device runs as: the till's rows (card reader, receipt printer,
/// live updates) are a till's only.
enum ConnectionMode { epos, kitchen, display }

class ConnectionPage extends ConsumerStatefulWidget {
  const ConnectionPage({super.key, this.mode = ConnectionMode.epos, this.sections, this.bar = true});

  final ConnectionMode mode;

  /// Its own bar with its name: not beside the list in Settings, which has it.
  final bool bar;

  /// The kitchen's or display's own sections (2026-11-04), read again on
  /// every refresh so they stay live.
  final List<ConnSection> Function(WidgetRef ref)? sections;

  @override
  ConsumerState<ConnectionPage> createState() => _ConnectionPageState();
}

class _Net {
  _Net(this.name, this.kind, this.addresses);
  final String name;

  /// wifi, cellular, vpn or other.
  final String kind;
  final List<String> addresses;
}

class _ConnectionPageState extends ConsumerState<ConnectionPage> {
  Timer? _timer;
  StreamSubscription<void>? _lan;
  List<_Net> _nets = const [];
  final List<int> _pings = [];
  bool? _reachable;
  String _printer = '';

  /// How this device takes a card, by the name of what takes it; null while
  /// it is asked, and for QR Pay, which needs no hardware.
  ({String title, String text, bool ok, Widget? page})? _takes;
  AppLifecycleListener? _life;

  @override
  void initState() {
    super.initState();
    _check();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _check());
    _lan = LanService.instance.changes.listen((_) {
      if (mounted) setState(() {});
    });
    if (widget.mode != ConnectionMode.epos) return;
    _life = AppLifecycleListener(onResume: _hardware);
    WidgetsBinding.instance.addPostFrameCallback((_) => _hardware());
  }

  /// The hardware, asked as the page opens, when the app comes back, on a pull,
  /// and on the way back from a page that may have changed it.
  Future<void> _hardware() async {
    if (!mounted) return;
    final s = ref.read(tapProvider);
    final gateway = ref.read(cardGatewayProvider);
    final via = cardVia(ref.read(liteSettingsProvider), s.config, tablet: MediaQuery.sizeOf(context).shortestSide >= 600);
    final other = GoTerminalChoice.current;
    final payments = ref.read(paymentsProvider);
    final now = gateway != null && via == 'machine' && other == null ? cardMachineNow(ref, gateway) : null;
    final printer = await receiptPrinter();
    ({String title, String text, bool ok, Widget? page})? card;
    if (via == 'qr' || s.config.bangladesh) {
      card = null;
    } else if (other != null) {
      card = (title: tr('Card machine'), text: tr('Card payments go to {0}.', [other.name]), ok: true, page: null);
    } else if (now != null) {
      final m = await now;
      card = (title: cardMachineTitle(gateway!), text: m.text, ok: m.ok ?? true, page: cardMachinePage(gateway));
    } else {
      final why = await payments.whyUnavailable();
      card = (title: via == 'tap' ? tapName() : tr('Card machine'), text: why ?? tr('Ready'), ok: why == null, page: null);
    }
    if (mounted) {
      setState(() {
        _printer = printer;
        _takes = card;
      });
    }
  }

  /// One of the pages Settings opens for the same thing.
  void _open(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)).then((_) => _hardware());

  @override
  void dispose() {
    _timer?.cancel();
    _lan?.cancel();
    _life?.dispose();
    super.dispose();
  }

  static String _kindOf(String name) {
    final n = name.toLowerCase();
    if (n == 'en0' || n.startsWith('wlan') || n.startsWith('wifi')) return 'wifi';
    if (n.startsWith('pdp_ip') || n.startsWith('rmnet') || n.startsWith('ccmni') || n.startsWith('seth')) return 'cellular';
    if (n.startsWith('utun') || n.startsWith('tun') || n.startsWith('ipsec') || n.startsWith('ppp')) return 'vpn';
    return 'other';
  }

  Future<void> _check() async {
    try {
      final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
      _nets = [
        for (final i in list)
          if (i.addresses.isNotEmpty) _Net(i.name, _kindOf(i.name), [for (final a in i.addresses) a.address]),
      ];
    } catch (_) {}
    final watch = Stopwatch()..start();
    try {
      final r = await http.get(Uri.parse('$apiBase/health')).timeout(const Duration(seconds: 5));
      _reachable = r.statusCode == 200;
      if (_reachable!) {
        _pings.add(watch.elapsedMilliseconds);
        if (_pings.length > 20) _pings.removeAt(0);
      }
    } catch (_) {
      _reachable = false;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(tapProvider);
    final notifier = ref.read(tapProvider.notifier);
    final lan = LanService.instance;
    final node = lan.node;
    final wifi = _nets.where((n) => n.kind == 'wifi').toList();
    final cell = _nets.where((n) => n.kind == 'cellular').toList();
    final vpn = _nets.where((n) => n.kind == 'vpn').toList();
    final ping = _pings.isEmpty ? null : _pings.last;
    final avg = _pings.isEmpty ? null : _pings.reduce((a, b) => a + b) ~/ _pings.length;
    final peers = node?.peers.values.toList() ?? const [];
    final myIps = {for (final n in wifi) ...n.addresses};
    String subnet(String ip) => ip.split('.').take(3).join('.');
    final sameNet = peers.where((p) => myIps.any((ip) => subnet(ip) == subnet(p.address.address))).length;
    final epos = widget.mode == ConnectionMode.epos;
    final own = widget.sections?.call(ref) ?? const <ConnSection>[];

    final warnings = <String>[
      if (_reachable == false) tr('The back office cannot be reached. Orders wait on this device and send when it is back.'),
      if (wifi.isEmpty && cell.isNotEmpty) tr('On mobile data, not Wi-Fi: the tills on the venue network cannot see this device. Join the venue Wi-Fi, or the till\'s hotspot.'),
      if (wifi.isEmpty && cell.isEmpty) tr('No network at all. Turn Wi-Fi on in this device\'s Settings.'),
      if (avg != null && avg > 600) tr('The connection is slow ({0}ms on average). Card payments may take longer to confirm.', [avg]),
      if (peers.isNotEmpty && wifi.isNotEmpty && sameNet == 0)
        tr('This device is on a different network ({0}.x) from the tills. Join the same Wi-Fi, or the till\'s hotspot (Settings > Network and hardware on the till).', [subnet(wifi.first.addresses.first)]),
      if (vpn.isNotEmpty) tr('A VPN is on. It can keep this device away from the tills on the venue network.'),
      if (epos && s.pendingSync > 0) tr('{0} waiting to send to the back office.', [s.pendingSync]),
      for (final x in own) ...x.warnings,
    ];

    return Scaffold(
      appBar: widget.bar ? AppBar(title: Text(tr('Network and hardware'))) : null,
      body: RefreshIndicator(
        onRefresh: () => Future.wait([
          _check(),
          if (epos) ...[_hardware(), if (!s.demo) VesopaReaders.check(ref.read(apiProvider))],
        ]),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (warnings.isEmpty)
            _banner(Icons.check_circle_rounded, Tp.lime, tr('All connected'), switch (widget.mode) {
              ConnectionMode.kitchen => tr('Tickets reach this kitchen from the tills and the back office.'),
              ConnectionMode.display => tr('This display hears its till over the venue network and the back office.'),
              ConnectionMode.epos => tr('Back office, live updates and the venue network are working.'),
            })
          else
            for (final w in warnings) _banner(Icons.warning_amber_rounded, const Color(0xFFF0A23B), null, w),
          _title(tr('This device')),
          _card([
            _row(Icons.wifi_rounded, tr('Wi-Fi'), wifi.isEmpty ? tr('Not connected') : wifi.map((n) => n.addresses.join(', ')).join(' · '), wifi.isNotEmpty),
            _row(Icons.signal_cellular_alt_rounded, tr('Mobile data'), cell.isEmpty ? tr('Not in use') : cell.map((n) => n.addresses.join(', ')).join(' · '), cell.isNotEmpty, neutral: true),
            if (vpn.isNotEmpty) _row(Icons.vpn_lock_rounded, tr('VPN'), vpn.map((n) => n.name).join(', '), false),
            _row(Icons.smartphone_rounded, tr('Name'), notifier.terminalLabel, true, neutral: true),
          ]),
          _title(tr('Back office')),
          _card([
            _row(Icons.cloud_done_rounded, tr('Back office'), _reachable == null ? tr('Checking…') : _reachable! ? tr('Reachable') : tr('Cannot be reached'), _reachable ?? false),
            _pingRow(ping, avg),
            if (epos) ...[
              _row(Icons.bolt_rounded, tr('Live updates'), notifier.live
                  ? notifier.liveHeardAt == null
                      ? tr('Connected · {0} heard', [notifier.liveHeard])
                      : tr('Connected · {0} heard, last {1}', [notifier.liveHeard, _ago(notifier.liveHeardAt!)])
                  : tr('Reconnecting'), notifier.live),
              _row(Icons.outbox_rounded, tr('Waiting to send'), s.pendingSync == 0 ? tr('Nothing') : '${s.pendingSync}', s.pendingSync == 0),
            ],
          ]),
          for (final x in own) ...[
            _title(x.title),
            _card([
              for (final r in x.rows)
                _row(r.icon, r.label, r.value, r.ok, neutral: r.neutral, onTap: r.onTap, trailing: r.trailing),
            ]),
          ],
          _title(tr('Venue network')),
          _card([
            _row(Icons.lan_rounded, tr('Local link'), node == null
                ? tr('Not started')
                : lan.isHub
                    ? tr('Leading the tills · {0} connected', [node.clientCount])
                    : lan.linked
                        ? tr('Linked to the main till')
                        : tr('Looking for the main till'), lan.linked),
            for (final p in peers)
              _row(p.claimsHub ? Icons.star_rounded : Icons.point_of_sale_rounded, p.name, '${p.role} · ${p.address.address}', true, neutral: true),
            _row(Icons.settings_ethernet_rounded, tr('How it connects'),
                tr('Found on the Wi-Fi by UDP 47820, then a direct TCP link on 47821 to the main till. The back office carries everything when the venue network cannot.'), true, neutral: true),
          ]),
          if (epos) ...[
            _title(tr('Hardware')),
            ReaderWatch(child: _card([
              if (_takes case final c?)
                _row(Icons.point_of_sale_rounded, c.title, c.text, c.ok, onTap: c.page == null ? null : () => _open(c.page!)),
              // This device's own Vesopa Reader, as its page and Settings have it.
              if (VesopaReaders.current != null && !s.demo)
                ListenableBuilder(
                  listenable: VesopaReaders.link,
                  builder: (context, _) {
                    final link = VesopaReaders.link.value;
                    return _row(Icons.contactless_rounded, tr('Vesopa Reader'), [link.text, ?VesopaReaders.current?.name].join(' · '), link.ready,
                        neutral: link.ok == null, onTap: () => _open(const VesopaReaderPage()));
                  },
                ),
              _row(Icons.print_rounded, tr('Receipt printer'), _printer.isEmpty ? tr('None set') : _printer, _printer.isNotEmpty, neutral: _printer.isEmpty),
            ])),
          ],
          const SizedBox(height: 16),
          // The same words and buttons on Android, iPhone and iPad (owner,
          // 2026-12-20: the same settings on both).
          Text(
            tr('Change Wi-Fi and Bluetooth in this device\'s Settings; the till can share its network as a hotspot for this device.'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.goMuted),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 10, runSpacing: 8, children: [
            OutlinedButton.icon(
              onPressed: () => DevicePrefs.openSystemSettings('wifi'),
              icon: const Icon(Icons.wifi_rounded),
              label: Text(tr('Wi-Fi settings')),
            ),
            OutlinedButton.icon(
              onPressed: () => DevicePrefs.openSystemSettings('bluetooth'),
              icon: const Icon(Icons.bluetooth_rounded),
              label: Text(tr('Bluetooth settings')),
            ),
          ]),
        ]),
      ),
    );
  }

  String _ago(DateTime at) {
    final s = DateTime.now().difference(at).inSeconds;
    return s < 60 ? tr('{0}s ago', [s]) : tr('{0} min ago', [s ~/ 60]);
  }

  Widget _banner(IconData icon, Color colour, String? title, String body) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colour.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colour.withValues(alpha: 0.45)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: colour),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (title != null) Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(body),
            ]),
          ),
        ]),
      );

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8, left: 4),
        child: Text(t.toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.1, color: context.goMuted)),
      );

  Widget _card(List<Widget> rows) => Card(
        margin: EdgeInsets.zero,
        child: Column(children: [
          for (var i = 0; i < rows.length; i++) ...[if (i > 0) const Divider(height: 1), rows[i]],
        ]),
      );

  Widget _row(IconData icon, String label, String value, bool ok,
          {bool neutral = false, VoidCallback? onTap, Widget? trailing}) =>
      ListTile(
        leading: Icon(icon),
        title: Text(label),
        subtitle: Text(value),
        onTap: onTap,
        trailing: trailing ?? (neutral
            ? (onTap == null ? null : const Icon(Icons.chevron_right_rounded))
            : AnimatedContainer(
                duration: const Duration(milliseconds: 400),
                width: 12,
                height: 12,
                decoration: BoxDecoration(shape: BoxShape.circle, color: ok ? Tp.lime : const Color(0xFFF0A23B)),
              )),
      );

  /// The last answer time, with the last twenty as bars.
  Widget _pingRow(int? ping, int? avg) => ListTile(
        leading: const Icon(Icons.speed_rounded),
        title: Text(tr('Response time')),
        subtitle: Text(ping == null ? tr('Measuring…') : tr('{0}ms now · {1}ms average', [ping, avg])),
        trailing: SizedBox(
          width: 110,
          height: 30,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final p in _pings)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    height: 4 + 26 * (p.clamp(0, 800) / 800),
                    decoration: BoxDecoration(
                      color: p < 250 ? Tp.lime : p < 600 ? const Color(0xFFF0A23B) : Tp.danger,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}
