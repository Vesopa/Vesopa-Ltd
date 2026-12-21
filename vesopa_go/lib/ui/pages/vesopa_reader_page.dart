/// Vesopa Reader Connect (owner, 2026-12-07): add a Vesopa Reader (ESP32 +
/// PN532) over Bluetooth, see whether it is reachable on the Wi-Fi or through
/// Vesopa, take a TEST payment on it and read a card with it. One reader per
/// Go device. Payments here are tests: no money moves (lib/reader/vesopa_reader.dart).
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../../reader/reader_ble.dart';
import '../../reader/vesopa_reader.dart';
import '../theme.dart';

import 'package:vesopa_go/i18n/i18n.dart';
class VesopaReaderPage extends ConsumerStatefulWidget {
  const VesopaReaderPage({super.key});
  @override
  ConsumerState<VesopaReaderPage> createState() => _VesopaReaderPageState();
}

class _VesopaReaderPageState extends ConsumerState<VesopaReaderPage> {
  Map<String, dynamic>? _ping;
  Map<String, dynamic>? _cloud;
  bool _checking = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(VesopaReaders.load().then((_) => _check()));
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    final r = VesopaReaders.current;
    if (r == null || _checking) return;
    _checking = true;
    final ping = await VesopaReaders.ping(r);
    Map<String, dynamic>? cloud;
    try {
      cloud = (await ref.read(apiProvider).readers()).where((x) => x['reader_id'] == r.id).firstOrNull;
    } on TapApiError {
      cloud = null;
    }
    _checking = false;
    if (!mounted) return;
    setState(() {
      _ping = ping;
      _cloud = cloud;
    });
    // Moved on the Wi-Fi: the server knows its new address.
    final local = cloud?['local'];
    if (ping == null && local is Map && local['ip'] is String && local['ip'] != r.host) {
      await VesopaReaders.save(r.copyWith(host: local['ip'] as String, port: (local['port'] as num?)?.toInt() ?? r.port));
    }
  }

  String _status() {
    if (_ping != null && _ping!['keyed'] == true) return 'Ready on this Wi-Fi';
    if (_cloud?['online'] == true) return 'Ready through Vesopa';
    if (_ping != null) return 'On this Wi-Fi, but paired to another device';
    return 'Not reachable: is it plugged in and on the Wi-Fi?';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Vesopa Reader Connect')),
      body: ValueListenableBuilder<List<PairedReader>>(
        valueListenable: VesopaReaders.paired,
        builder: (context, paired, _) {
          final r = paired.isEmpty ? null : paired.first;
          return ListView(padding: const EdgeInsets.all(16), children: [
            Card(
              color: Theme.of(context).colorScheme.tertiaryContainer,
              child: const Padding(
                padding: EdgeInsets.all(14),
                child: Text('Test mode. Payments on a Vesopa Reader are tests: the reader reads the card or phone '
                    'and shows its type and last four digits, and no money is taken.'),
              ),
            ),
            const SizedBox(height: 12),
            if (r == null) ...[
              Text('No reader yet', style: t.titleMedium),
              const SizedBox(height: 6),
              Text('Plug the Vesopa Reader in, keep it near this device and add it. '
                  'You need the venue\'s Wi-Fi name and password.', style: t.bodyMedium?.copyWith(color: context.goMuted)),
            ] else
              Card(
                child: Column(children: [
                  ListTile(
                    leading: const Icon(Icons.contactless_rounded),
                    title: Text(r.name),
                    subtitle: Text('${_status()}\n${r.id}${r.host == null ? '' : ' at ${r.host}'}'
                        '${_ping?['fw'] != null ? ', firmware ${_ping!['fw']}' : ''}'),
                    isThreeLine: true,
                    trailing: IconButton(tooltip: tr('Check again'), icon: const Icon(Icons.refresh_rounded), onPressed: () {
                      unawaited(VesopaReaders.rediscover());
                      unawaited(_check());
                    }),
                  ),
                  if (_ping != null && _ping!['pn532'] == false)
                    const ListTile(
                      leading: Icon(Icons.warning_amber_rounded),
                      title: Text('The reader\'s NFC board is not answering'),
                      subtitle: Text('Check its wiring: DIP switch 1 ON 2 OFF, SDA to D22, SCL to D21, then unplug and plug it in again.'),
                    ),
                  if (_ping == null && _cloud?['online'] != true)
                    ListTile(
                      leading: const Icon(Icons.bluetooth_searching_rounded),
                      title: const Text('Reconnect over Bluetooth'),
                      subtitle: const Text('Off its Wi-Fi for a minute and a half, the reader turns Bluetooth on: '
                          'give it the Wi-Fi again, no reset needed.'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AddReaderPage(rejoin: r)));
                        unawaited(VesopaReaders.rediscover());
                        unawaited(_check());
                      },
                    ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.payments_rounded),
                    title: const Text('Take a test payment'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _testPayment(r),
                  ),
                  ListTile(
                    leading: const Icon(Icons.badge_rounded),
                    title: const Text('Read a card or tag'),
                    subtitle: const Text('Member cards, staff fobs and gift cards'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _read(r),
                  ),
                  ListTile(
                    leading: const Icon(Icons.link_off_rounded),
                    title: const Text('Forget this reader'),
                    subtitle: const Text('To use it with another device, also hold its BOOT button for 5 seconds.'),
                    onTap: () async {
                      await VesopaReaders.forget(r.id);
                      if (mounted) setState(() => _ping = _cloud = null);
                    },
                  ),
                ]),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.add_rounded),
              label: Text(r == null ? 'Add new reader' : 'Add a different reader'),
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AddReaderPage()));
                unawaited(_check());
              },
            ),
          ]);
        },
      ),
    );
  }

  Future<void> _testPayment(PairedReader r) async {
    final pence = await askAmount(context);
    if (pence == null || !mounted) return;
    await showReaderRun(context, ref.read(apiProvider), r, kind: 'pay', amountMinor: pence);
  }

  Future<void> _read(PairedReader r) => showReaderRun(context, ref.read(apiProvider), r, kind: 'read');
}

/// The amount for a test payment, in pence; null when cancelled.
Future<int?> askAmount(BuildContext context) async {
  final ctl = TextEditingController(text: '1.00');
  return showDialog<int>(
    context: context,
    builder: (c) {
      int? pence() {
        final v = double.tryParse(ctl.text.trim().replaceAll('£', ''));
        return v == null || v <= 0 || v > 10000 ? null : (v * 100).round();
      }

      return AlertDialog(
        title: const Text('Training payment'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: InputDecoration(prefixText: '£ ', labelText: tr('Amount'), helperText: tr('A test: no money is taken')),
          onSubmitted: (_) => Navigator.pop(c, pence()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, pence()), child: const Text('Start')),
        ],
      );
    },
  );
}

/// Runs a job on the reader in a sheet: what the reader asks for while it
/// waits, then what the card said.
Future<ReaderResult?> showReaderRun(BuildContext context, TapApi api, PairedReader r, {required String kind, int amountMinor = 0}) =>
    showModalBottomSheet<ReaderResult>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: true,
      builder: (_) => _RunSheet(api: api, reader: r, kind: kind, amountMinor: amountMinor),
    );

class _RunSheet extends StatefulWidget {
  const _RunSheet({required this.api, required this.reader, required this.kind, required this.amountMinor});
  final TapApi api;
  final PairedReader reader;
  final String kind;
  final int amountMinor;
  @override
  State<_RunSheet> createState() => _RunSheetState();
}

class _RunSheetState extends State<_RunSheet> {
  final _cancel = Completer<void>();
  String _prompt = 'Starting the reader…';
  String _via = '';
  ReaderResult? _result;

  /// The approved test payment's run in Stripe's sandbox; null until it starts.
  ReaderStripeTest? _stripe;
  bool _refunding = false;

  Future<void> _stripeTest(ReaderResult r) async {
    setState(() => _stripe = const ReaderStripeTest('pending'));
    final st = await VesopaReaders.stripeTest(widget.api, widget.reader, r, widget.amountMinor);
    if (mounted) setState(() => _stripe = st);
  }

  Future<void> _refund() async {
    final jobId = _result?.jobId;
    if (jobId == null) return;
    setState(() => _refunding = true);
    try {
      final j = (await widget.api.refundReaderJob(widget.reader.id, jobId))['job'];
      final st = ReaderStripeTest.fromJson(j is Map && j['result'] is Map ? (j['result'] as Map)['stripe'] : null);
      if (mounted) setState(() => _stripe = st);
    } on TapApiError catch (e) {
      if (mounted) setState(() => _stripe = ReaderStripeTest('error', id: _stripe?.id, message: e.message));
    } finally {
      if (mounted) setState(() => _refunding = false);
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    final r = await VesopaReaders.run(
      widget.api,
      widget.reader,
      kind: widget.kind,
      amountMinor: widget.amountMinor,
      cancel: _cancel.future,
      onPrompt: (p, via) {
        if (mounted) {
          setState(() {
            _prompt = p;
            _via = via;
          });
        }
      },
    );
    if (!mounted) return;
    unawaited(r.approved || r.status == 'read' ? HapticFeedback.mediumImpact() : HapticFeedback.heavyImpact());
    setState(() => _result = r);
    if (widget.kind == 'pay' && r.approved) unawaited(_stripeTest(r));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final r = _result;
    final pay = widget.kind == 'pay';
    final ok = r != null && (r.approved || r.status == 'read');
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (pay) Text('Training payment ${money(widget.amountMinor)}', style: t.titleLarge, textAlign: TextAlign.center),
          if (!pay) Text('Read a card', style: t.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 20),
          Icon(
            r == null ? Icons.contactless_rounded : (ok ? Icons.check_circle_rounded : Icons.error_rounded),
            size: 72,
            color: r == null ? Theme.of(context).colorScheme.primary : (ok ? Colors.green : Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 12),
          if (r == null) ...[
            Text(_prompt, style: t.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text('on ${widget.reader.name}${_via == 'wifi' ? ' (Wi-Fi)' : _via == 'vesopa' ? ' (through Vesopa)' : ''}',
                style: t.bodySmall?.copyWith(color: context.goMuted), textAlign: TextAlign.center),
            const SizedBox(height: 20),
            OutlinedButton(
              onPressed: () {
                if (!_cancel.isCompleted) _cancel.complete();
                setState(() => _prompt = 'Cancelling…');
              },
              child: const Text('Cancel'),
            ),
          ] else ...[
            Text(
              r.approved
                  ? 'Approved (test)'
                  : r.status == 'read'
                      ? 'Card read'
                      : r.status == 'cancelled'
                          ? 'Cancelled'
                          : r.status == 'timeout'
                              ? 'No card was tapped'
                              : 'Not done',
              style: t.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            if (r.approved) Text(r.cardText, textAlign: TextAlign.center),
            if (r.status == 'read' && r.phone)
              const Text('A phone or watch: its ID changes every tap, so it is not a card number. Use Take a test payment for Apple Pay or Google Pay.',
                  textAlign: TextAlign.center),
            if (r.status == 'read' && r.uid != null && !r.phone) SelectableText('Card ${r.uid}', textAlign: TextAlign.center),
            if (!ok && r.message != null) Text(r.message!, textAlign: TextAlign.center),
            if (pay && r.approved)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('No money was taken: this was a test.', style: t.bodySmall?.copyWith(color: context.goMuted), textAlign: TextAlign.center),
              ),
            if (pay && r.approved && _stripe != null) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    Text(
                      switch (_stripe!.state) {
                        'pending' => 'Stripe test mode: sending…',
                        'succeeded' => 'Stripe test mode: payment succeeded',
                        'refunded' => 'Stripe test mode: refunded',
                        'error' => 'Stripe test mode: ${_stripe!.message ?? 'failed'}',
                        'none' => 'Stripe test mode: not run',
                        _ => 'Stripe test mode: ${_stripe!.state}',
                      },
                      style: t.titleSmall,
                      textAlign: TextAlign.center,
                    ),
                    if (_stripe!.id != null) SelectableText(_stripe!.id!, style: t.bodySmall, textAlign: TextAlign.center),
                    Text('In the Stripe Dashboard with Test mode on (Stripe\'s test card, not the card tapped).',
                        style: t.bodySmall?.copyWith(color: context.goMuted), textAlign: TextAlign.center),
                    if (_stripe!.state == 'succeeded')
                      TextButton(onPressed: _refunding ? null : _refund, child: Text(_refunding ? 'Refunding…' : 'Refund in Stripe test mode')),
                  ]),
                ),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(onPressed: () => Navigator.pop(context, r), child: const Text('Done')),
          ],
        ]),
      ),
    );
  }
}

/// Adding a reader: find it over Bluetooth, give it the Wi-Fi, pair it.
class AddReaderPage extends ConsumerStatefulWidget {
  const AddReaderPage({super.key, this.rejoin});

  /// A reader this device is already paired to, to give a Wi-Fi again over
  /// Bluetooth (firmware 0.6.0): its pairing is kept.
  final PairedReader? rejoin;
  @override
  ConsumerState<AddReaderPage> createState() => _AddReaderPageState();
}

enum _Step { looking, connecting, wifi, joining, pairing, done, failed }

class _AddReaderPageState extends ConsumerState<AddReaderPage> {
  var _step = _Step.looking;
  String? _error;
  final _found = <String, NearbyReader>{};
  StreamSubscription<NearbyReader>? _scan;
  ReaderBle? _ble;
  ReaderInfo? _info;
  List<WifiNetwork> _networks = const [];
  final _ssid = TextEditingController();
  final _pass = TextEditingController();
  bool _showPass = false;

  /// Set when the reader picked is one this device is already paired to.
  PairedReader? _own;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  @override
  void dispose() {
    unawaited(_scan?.cancel());
    unawaited(_ble?.close());
    super.dispose();
  }

  void _fail(String why) {
    if (mounted) {
      setState(() {
        _step = _Step.failed;
        _error = why;
      });
    }
  }

  void _wifiError(String why) {
    _step = _Step.wifi;
    _error = why;
  }

  Future<void> _look() async {
    setState(() {
      _step = _Step.looking;
      _error = null;
    });
    _found.clear();
    final why = await ReaderBle.whyNot();
    if (why != null) {
      _fail(why);
      return;
    }
    await _scan?.cancel();
    _scan = ReaderBle.scan().listen(
      (r) {
        if (!mounted) return;
        setState(() => _found[r.deviceId] = r);
        // Reconnecting a known reader: its Bluetooth name ends with the last 4 of its id.
        final want = widget.rejoin?.id;
        if (want != null && want.length >= 4 && r.name.endsWith(want.substring(want.length - 4)) && _step == _Step.looking) {
          unawaited(_pick(r));
        }
      },
      onError: (Object e) => _fail('Could not look for readers: $e'),
    );
  }

  Future<void> _pick(NearbyReader r) async {
    await _scan?.cancel();
    _scan = null;
    setState(() => _step = _Step.connecting);
    final ble = ReaderBle(r.deviceId);
    _ble = ble;
    try {
      await ble.connect();
      final info = await ble.info();
      _own = VesopaReaders.paired.value.where((p) => p.id == info.id).firstOrNull;
      if (info.paired && _own == null) {
        _fail('${info.name} is paired to another Vesopa Go device. Hold its BOOT button for 5 seconds '
            'until the light flashes slowly, then add it again.');
        return;
      }
      if (!info.nfcBoard) {
        // Carry on: the Wi-Fi and pairing can still be done, and the page says what to check.
        debugPrint('go.reader: ${info.id} has no NFC board answering');
      }
      try {
        // Firmware 0.5.0+: the Wi-Fi password and the pairing key go encrypted.
        await ble.secure();
      } catch (e) {
        _fail('Could not set up encryption with the reader. Move closer and try again. ($e)');
        return;
      }
      List<WifiNetwork> nets = const [];
      try {
        nets = await ble.networks();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _info = info;
        _networks = nets;
        if (_ssid.text.isEmpty && nets.isNotEmpty) _ssid.text = nets.first.ssid;
        _step = _Step.wifi;
      });
    } catch (e) {
      _fail('Could not connect to the reader over Bluetooth. Keep it close and try again. ($e)');
    }
  }

  Future<void> _join() async {
    final ble = _ble;
    final ssid = _ssid.text.trim();
    if (ble == null || ssid.isEmpty) return;
    setState(() => _step = _Step.joining);
    final info0Paired = _info?.paired == true;
    try {
      await ble.sendSecret({'op': 'wifi', 'ssid': ssid, 'pass': _pass.text}, pairingKey: info0Paired ? _own?.key : null);
      final info = await ble.waitFor((i) => i.wifi == 'online' || i.wifi == 'failed', limit: const Duration(seconds: 45));
      if (info.wifi != 'online') {
        if (mounted) setState(() => _wifiError('The reader could not join $ssid. Check the password.'));
        return;
      }
      final own = _own;
      if (info0Paired && own != null) {
        // Already paired to this device: keep the pairing, note where it is now.
        await VesopaReaders.save(own.copyWith(host: info.ip, port: info.port));
        unawaited(VesopaReaders.rediscover());
        await ble.close();
        _ble = null;
        if (mounted) {
          setState(() {
            _info = info;
            _step = _Step.done;
          });
        }
        return;
      }
      if (mounted) {
        setState(() {
          _info = info;
          _step = _Step.pairing;
        });
      }
      await _pair(ble, info);
    } on TimeoutException {
      if (mounted) setState(() => _wifiError('The reader did not get on $ssid in time. Check the name and password.'));
    } catch (e) {
      _fail('Lost the reader while setting it up. ($e)');
    }
  }

  Future<void> _pair(ReaderBle ble, ReaderInfo info) async {
    final api = ref.read(apiProvider);
    final session = ref.read(tapProvider.notifier);
    final name = '${session.terminalName} reader';
    String token;
    try {
      token = await api.pairReader(readerId: info.id, name: name, deviceId: 'go-${session.deviceId}');
    } on TapApiError catch (e) {
      _fail('Vesopa could not pair the reader: ${e.message}');
      return;
    }
    final key = VesopaReaders.newKey();
    await ble.sendSecret({'op': 'pair', 'token': token, 'lkey': key, 'name': name, 'server': api.base});
    final done = await ble.waitFor((i) => i.paired, limit: const Duration(seconds: 20));
    await VesopaReaders.save(PairedReader(id: done.id, name: name, key: key, host: done.ip, port: done.port));
    unawaited(VesopaReaders.rediscover());
    await ble.close();
    _ble = null;
    if (mounted) {
      setState(() {
        _info = done;
        _step = _Step.done;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget body;
    switch (_step) {
      case _Step.looking:
        body = ListView(padding: const EdgeInsets.all(16), children: [
          const LinearProgressIndicator(),
          const SizedBox(height: 16),
          Text('Looking for Vesopa Readers nearby', style: t.titleMedium),
          const SizedBox(height: 6),
          Text(
              widget.rejoin != null
                  ? 'Looking for ${widget.rejoin!.name}. Off its Wi-Fi for a minute and a half, it turns Bluetooth on by itself.'
                  : 'Plug the reader in and keep it next to this device. A reader paired to another device shows only after '
                      'its BOOT button is held for 5 seconds.',
              style: t.bodyMedium?.copyWith(color: context.goMuted)),
          const SizedBox(height: 12),
          for (final r in _found.values)
            Card(
              child: ListTile(
                leading: const Icon(Icons.contactless_rounded),
                title: Text(r.name),
                subtitle: Text(r.rssi == null ? 'Nearby' : (r.rssi! > -60 ? 'Very close' : 'Nearby')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _pick(r),
              ),
            ),
        ]);
      case _Step.connecting || _Step.joining || _Step.pairing:
        body = Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
                _step == _Step.connecting
                    ? 'Connecting to the reader…'
                    : _step == _Step.joining
                        ? 'The reader is joining ${_ssid.text.trim()}…'
                        : 'Pairing it to this device…',
                style: t.titleMedium),
          ]),
        );
      case _Step.wifi:
        body = ListView(padding: const EdgeInsets.all(16), children: [
          Text('Which Wi-Fi should ${_info?.name ?? 'the reader'} use?', style: t.titleMedium),
          const SizedBox(height: 6),
          Text('The same Wi-Fi as this device is best: then they talk directly, and through Vesopa when they cannot.',
              style: t.bodyMedium?.copyWith(color: context.goMuted)),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 12),
          if (_networks.isNotEmpty)
            DropdownButtonFormField<String>(
              initialValue: _networks.any((n) => n.ssid == _ssid.text) ? _ssid.text : null,
              decoration: InputDecoration(labelText: tr('Wi-Fi the reader can see')),
              items: [
                for (final n in _networks)
                  DropdownMenuItem(value: n.ssid, child: Text('${n.ssid}${n.open ? ' (open)' : ''}', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _ssid.text = v ?? ''),
            ),
          const SizedBox(height: 8),
          TextField(controller: _ssid, decoration: InputDecoration(labelText: tr('Wi-Fi name'))),
          const SizedBox(height: 8),
          TextField(
            controller: _pass,
            obscureText: !_showPass,
            decoration: InputDecoration(
              labelText: tr('Wi-Fi password'),
              suffixIcon: IconButton(
                tooltip: _showPass ? 'Hide' : 'Show',
                icon: Icon(_showPass ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                onPressed: () => setState(() => _showPass = !_showPass),
              ),
            ),
            onSubmitted: (_) => _join(),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _join, child: const Text('Connect the reader')),
        ]);
      case _Step.done:
        body = ListView(padding: const EdgeInsets.all(24), children: [
          const Icon(Icons.check_circle_rounded, size: 72, color: Colors.green),
          const SizedBox(height: 12),
          Text('${_info?.name ?? 'The reader'} is ready', style: t.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text('On ${_info?.ssid ?? 'the Wi-Fi'}${_info?.ip == null ? '' : ' at ${_info!.ip}'}. Try a test payment from Vesopa Reader Connect.',
              textAlign: TextAlign.center),
          const SizedBox(height: 20),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
        ]);
      case _Step.failed:
        body = ListView(padding: const EdgeInsets.all(24), children: [
          Icon(Icons.error_rounded, size: 64, color: Theme.of(context).colorScheme.error),
          const SizedBox(height: 12),
          Text(_error ?? 'Something went wrong.', textAlign: TextAlign.center),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () async {
              await _ble?.close();
              _ble = null;
              await _look();
            },
            child: const Text('Try again'),
          ),
        ]);
    }
    return Scaffold(appBar: AppBar(title: Text(widget.rejoin != null ? 'Reconnect reader' : 'Add new reader')), body: body);
  }
}
