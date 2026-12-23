/// Vesopa Reader Connect (owner, 2026-12-07): add a Vesopa Reader (ESP32 +
/// PN532) over Bluetooth, see whether it is reachable on the Wi-Fi or through
/// Vesopa, take a TEST payment on it and read a card with it. One reader per
/// Go device. Payments here are tests: no money moves (lib/reader/vesopa_reader.dart).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../../reader/reader_ble.dart';
import '../../reader/vesopa_reader.dart';
import '../theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

class VesopaReaderPage extends ConsumerStatefulWidget {
  const VesopaReaderPage({super.key});
  @override
  ConsumerState<VesopaReaderPage> createState() => _VesopaReaderPageState();
}

class _VesopaReaderPageState extends ConsumerState<VesopaReaderPage> {
  Map<String, dynamic>? _ping;
  Map<String, dynamic>? _cloud;
  bool _checking = false;
  bool _asking = false;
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
    if (_ping != null && _ping!['keyed'] == true) return tr('Ready on this Wi-Fi');
    if (_cloud?['online'] == true) return tr('Ready through Vesopa');
    if (_ping != null) return tr('On this Wi-Fi, but paired to another device');
    return tr('Not reachable: is it plugged in and on the Wi-Fi?');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Vesopa Reader Connect'))),
      body: ValueListenableBuilder<List<PairedReader>>(
        valueListenable: VesopaReaders.paired,
        builder: (context, paired, _) {
          final r = paired.isEmpty ? null : paired.first;
          return ListView(padding: const EdgeInsets.all(16), children: [
            Card(
              color: Theme.of(context).colorScheme.tertiaryContainer,
              child: Padding(
                padding: EdgeInsets.all(14),
                child: Text(tr('Test mode. Payments on a Vesopa Reader are tests: the reader reads the card or phone and shows its type and last four digits, and no money is taken.')),
              ),
            ),
            const SizedBox(height: 12),
            if (r == null) ...[
              Text(tr('No reader yet'), style: t.titleMedium),
              const SizedBox(height: 6),
              Text(tr('Plug the Vesopa Reader in, keep it near this device and add it. You need the venue\'s Wi-Fi name and password.'), style: t.bodyMedium?.copyWith(color: context.goMuted)),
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
                    ListTile(
                      leading: Icon(Icons.warning_amber_rounded),
                      title: Text(tr('The reader\'s NFC board is not answering')),
                      subtitle: Text(tr('Check its wiring: DIP switch 1 ON 2 OFF, SDA to D22, SCL to D21, then unplug and plug it in again.')),
                    ),
                  if (_ping == null && _cloud?['online'] != true)
                    ListTile(
                      leading: const Icon(Icons.bluetooth_searching_rounded),
                      title: Text(tr('Reconnect over Bluetooth')),
                      subtitle: Text(tr('Off its Wi-Fi for a minute and a half, the reader turns Bluetooth on: give it the Wi-Fi again, no reset needed.')),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AddReaderPage(rejoin: r)));
                        unawaited(VesopaReaders.rediscover());
                        unawaited(_check());
                      },
                    ),
                  if (_update case final u?) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: Icon(u.busy ? Icons.downloading_rounded : u.available ? Icons.system_update_rounded : Icons.verified_rounded),
                      title: Text(u.busy ? tr('Updating the reader') : u.available ? tr('Reader update') : tr('Reader up to date')),
                      subtitle: Text(u.text),
                      trailing: u.canStart ? FilledButton(onPressed: _cloud?['online'] == true && !_asking ? () => _startUpdate(r) : null, child: Text(tr('Update'))) : null,
                    ),
                    SwitchListTile(
                      secondary: const Icon(Icons.autorenew_rounded),
                      title: Text(tr('Update automatically')),
                      subtitle: Text(tr('By itself, when the reader has not been used for ten minutes')),
                      value: u.auto,
                      onChanged: _asking ? null : (on) => _ask(() => ref.read(apiProvider).readerAutoUpdate(r.id, on)),
                    ),
                  ],
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.payments_rounded),
                    title: Text(tr('Take a test payment')),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _testPayment(r),
                  ),
                  ListTile(
                    leading: const Icon(Icons.badge_rounded),
                    title: Text(tr('Read a card or tag')),
                    subtitle: Text(tr('Member cards, staff fobs and gift cards')),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _read(r),
                  ),
                  ListTile(
                    leading: const Icon(Icons.link_off_rounded),
                    title: Text(tr('Forget this reader')),
                    subtitle: Text(tr('To use it with another device, also hold its BOOT button for 5 seconds.')),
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
              label: Text(r == null ? tr('Add new reader') : tr('Add a different reader')),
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

  ReaderUpdate? get _update => ReaderUpdate.fromJson(_cloud?['update']);

  Future<void> _startUpdate(PairedReader r) => _ask(() => ref.read(apiProvider).updateReader(r.id));

  /// Asks the server for a change to the reader's update and shows what it says now.
  Future<void> _ask(Future<Object?> Function() call) async {
    setState(() => _asking = true);
    try {
      final update = await call();
      if (mounted) setState(() => _cloud = {...?_cloud, 'update': update});
    } on TapApiError catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _asking = false);
    }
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
        title: Text(tr('Training payment')),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: InputDecoration(prefixText: '£ ', labelText: tr('Amount'), helperText: tr('A test: no money is taken')),
          onSubmitted: (_) => Navigator.pop(c, pence()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, pence()), child: Text(tr('Start'))),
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
  String _prompt = tr('Starting the reader…');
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
          if (pay) Text(tr('Training payment {0}', [money(widget.amountMinor)]), style: t.titleLarge, textAlign: TextAlign.center),
          if (!pay) Text(tr('Read a card'), style: t.titleLarge, textAlign: TextAlign.center),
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
            Text(tr('on {0}{1}', [widget.reader.name, _via == 'wifi' ? tr(' (Wi-Fi)') : _via == 'vesopa' ? tr(' (through Vesopa)') : '']),
                style: t.bodySmall?.copyWith(color: context.goMuted), textAlign: TextAlign.center),
            const SizedBox(height: 20),
            OutlinedButton(
              onPressed: () {
                if (!_cancel.isCompleted) _cancel.complete();
                setState(() => _prompt = 'Cancelling…');
              },
              child: Text(tr('Cancel')),
            ),
          ] else ...[
            Text(
              r.approved
                  ? tr('Approved (test)')
                  : r.status == 'read'
                      ? tr('Card read')
                      : r.status == 'cancelled'
                          ? tr('Cancelled')
                          : r.status == 'timeout'
                              ? tr('No card was tapped')
                              : tr('Not done'),
              style: t.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            if (r.approved) Text(r.cardText, textAlign: TextAlign.center),
            if (r.status == 'read' && r.phone)
              Text(tr('A phone or watch: its ID changes every tap, so it is not a card number. Use Take a test payment for Apple Pay or Google Pay.'),
                  textAlign: TextAlign.center),
            if (r.status == 'read' && r.uid != null && !r.phone) SelectableText(tr('Card {0}', [r.uid]), textAlign: TextAlign.center),
            if (!ok && r.message != null) Text(r.message!, textAlign: TextAlign.center),
            if (pay && r.approved)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(tr('No money was taken: this was a test.'), style: t.bodySmall?.copyWith(color: context.goMuted), textAlign: TextAlign.center),
              ),
            if (pay && r.approved && _stripe != null) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    Text(
                      switch (_stripe!.state) {
                        'pending' => tr('Stripe test mode: sending…'),
                        'succeeded' => tr('Stripe test mode: payment succeeded'),
                        'refunded' => tr('Stripe test mode: refunded'),
                        'error' => tr('Stripe test mode: {0}', [_stripe!.message ?? 'failed']),
                        'none' => tr('Stripe test mode: not run'),
                        _ => tr('Stripe test mode: {0}', [_stripe!.state]),
                      },
                      style: t.titleSmall,
                      textAlign: TextAlign.center,
                    ),
                    if (_stripe!.id != null) SelectableText(_stripe!.id!, style: t.bodySmall, textAlign: TextAlign.center),
                    Text(tr('In the Stripe Dashboard with Test mode on (Stripe\'s test card, not the card tapped).'),
                        style: t.bodySmall?.copyWith(color: context.goMuted), textAlign: TextAlign.center),
                    if (_stripe!.state == 'succeeded')
                      TextButton(onPressed: _refunding ? null : _refund, child: Text(_refunding ? tr('Refunding…') : tr('Refund in Stripe test mode'))),
                  ]),
                ),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(onPressed: () => Navigator.pop(context, r), child: Text(tr('Done'))),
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
      onError: (Object e) => _fail(tr('Could not look for readers: {0}', [e])),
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
        debugPrint(tr('go.reader: {0} has no NFC board answering', [info.id]));
      }
      try {
        // Firmware 0.5.0+: the Wi-Fi password and the pairing key go encrypted.
        await ble.secure();
      } catch (e) {
        _fail(tr('Could not set up encryption with the reader. Move closer and try again. ({0})', [e]));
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
      _fail(tr('Could not connect to the reader over Bluetooth. Keep it close and try again. ({0})', [e]));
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
        if (mounted) setState(() => _wifiError(tr('The reader could not join {0}. Check the password.', [ssid])));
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
      if (mounted) setState(() => _wifiError(tr('The reader did not get on {0} in time. Check the name and password.', [ssid])));
    } catch (e) {
      _fail(tr('Lost the reader while setting it up. ({0})', [e]));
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
      _fail(tr('Vesopa could not pair the reader: {0}', [e.message]));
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
          Text(tr('Looking for Vesopa Readers nearby'), style: t.titleMedium),
          const SizedBox(height: 6),
          Text(
              widget.rejoin != null
                  ? tr('Looking for {0}. Off its Wi-Fi for a minute and a half, it turns Bluetooth on by itself.', [widget.rejoin!.name])
                  : tr('Plug the reader in and keep it next to this device. A reader paired to another device shows only after its BOOT button is held for 5 seconds.'),
              style: t.bodyMedium?.copyWith(color: context.goMuted)),
          const SizedBox(height: 12),
          for (final r in _found.values)
            Card(
              child: ListTile(
                leading: const Icon(Icons.contactless_rounded),
                title: Text(r.name),
                subtitle: Text(r.rssi == null ? tr('Nearby') : (r.rssi! > -60 ? tr('Very close') : tr('Nearby'))),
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
                    ? tr('Connecting to the reader…')
                    : _step == _Step.joining
                        ? tr('The reader is joining {0}…', [_ssid.text.trim()])
                        : tr('Pairing it to this device…'),
                style: t.titleMedium),
          ]),
        );
      case _Step.wifi:
        body = ListView(padding: const EdgeInsets.all(16), children: [
          Text(tr('Which Wi-Fi should {0} use?', [_info?.name ?? 'the reader']), style: t.titleMedium),
          const SizedBox(height: 6),
          Text(tr('The same Wi-Fi as this device is best: then they talk directly, and through Vesopa when they cannot.'),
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
                tooltip: _showPass ? tr('Hide') : tr('Show'),
                icon: Icon(_showPass ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                onPressed: () => setState(() => _showPass = !_showPass),
              ),
            ),
            onSubmitted: (_) => _join(),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _join, child: Text(tr('Connect the reader'))),
        ]);
      case _Step.done:
        body = ListView(padding: const EdgeInsets.all(24), children: [
          const Icon(Icons.check_circle_rounded, size: 72, color: Colors.green),
          const SizedBox(height: 12),
          Text(tr('{0} is ready', [_info?.name ?? 'The reader']), style: t.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(tr('On {0}{1}. Try a test payment from Vesopa Reader Connect.', [_info?.ssid ?? 'the Wi-Fi', _info?.ip == null ? '' : ' at ${_info!.ip}']),
              textAlign: TextAlign.center),
          const SizedBox(height: 20),
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Done'))),
        ]);
      case _Step.failed:
        body = ListView(padding: const EdgeInsets.all(24), children: [
          Icon(Icons.error_rounded, size: 64, color: Theme.of(context).colorScheme.error),
          const SizedBox(height: 12),
          Text(_error ?? tr('Something went wrong.'), textAlign: TextAlign.center),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () async {
              await _ble?.close();
              _ble = null;
              await _look();
            },
            child: Text(tr('Try again')),
          ),
        ]);
    }
    return Scaffold(appBar: AppBar(title: Text(widget.rejoin != null ? tr('Reconnect reader') : tr('Add new reader'))), body: body);
  }
}
