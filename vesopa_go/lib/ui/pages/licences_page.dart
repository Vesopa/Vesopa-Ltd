/// Settings, Licences (owner, 2026-12-17: "in the settings create licenses
/// tab with all proper licenses and mentioning"): four tabs.
///
///   Open source      every package in the app with its licence text
///                    (Flutter's LicenseRegistry), and the payment SDKs built
///                    into the app, which come under their makers' own terms
///   This device      the venue's Vesopa Go licence (GET /api/go/licence):
///                    status, renewal, seats, the key's prefix, this seat
///   Certifications   who certified Vesopa's payment integrations, and the ids
///                    a payment provider asks for
///   Terms & privacy  Vesopa's terms, privacy and support, and the payment
///                    providers' own terms
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/constants.dart' show goAppVersion;
import '../../data/api.dart';
import '../../data/connection.dart';
import '../../data/session.dart';
import '../theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The payment SDKs built into the app that are not open source: listed so
/// the Open source tab is complete about what the app contains.
@immutable
class NativeSdk {
  const NativeSdk(this.name, this.maker, this.version, this.terms, this.url);
  final String name;
  final String maker;
  final String version;
  final String terms;
  final String url;
}

const nativeSdks = [
  NativeSdk('Teya Unified ePOS SDK (POSLink)', 'Teya', '1.10.0', 'Teya\'s developer terms', 'https://www.teya.com/legal'),
  NativeSdk('Stripe Terminal SDK (Tap to Pay)', 'Stripe', '', 'Stripe Services Agreement', 'https://stripe.com/legal/ssa'),
];

/// A payment certification, as the Certifications tab shows it.
@immutable
class Certification {
  const Certification(this.provider, this.what, this.status, {this.detail = ''});
  final String provider;
  final String what;
  final String status;
  final String detail;
}

/// Teya certified Vesopa's POSLink SDK integration on 16 December 2026
/// (Certificate of Integration: sale, refund, void; renewal 16 December 2027),
/// for the Windows till. Teya certifies each platform on its own.
const teyaCertifications = [
  Certification('Teya', 'POSLink SDK on the Vesopa EPOS Windows till', 'Certified 16 Dec 2026',
      detail: 'Sale, refund and void. Renewal due 16 Dec 2027.'),
  Certification('Teya', 'POSLink SDK on Vesopa Go for Android and iPhone/iPad', 'In certification',
      detail: 'Until Teya certifies it, pairing on phones and tablets runs in Teya\'s test environment.'),
];

const legalLinks = [
  ('Vesopa Go terms', 'https://go.vesopa.com/terms/'),
  ('Vesopa Go privacy', 'https://go.vesopa.com/privacy/'),
  ('Support', 'https://go.vesopa.com/support/'),
  ('About Vesopa Go (Vesopa Software Ltd)', 'https://vesopasoftware.com/apps/vesopa-go'),
  ('Teya legal', 'https://www.teya.com/legal'),
  ('Stripe Services Agreement', 'https://stripe.com/legal/ssa'),
  ('Dojo', 'https://dojo.tech/'),
];

Future<void> _open(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

class LicencesPage extends StatelessWidget {
  const LicencesPage({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: Text(tr('Licences')),
            bottom: TabBar(isScrollable: true, tabs: [
              Tab(text: tr('Open source')),
              Tab(text: tr('This device')),
              Tab(text: tr('Certifications')),
              Tab(text: tr('Terms & privacy')),
            ]),
          ),
          body: const TabBarView(children: [_OpenSource(), _ThisDevice(), _Certifications(), _Terms()]),
        ),
      );
}

/// Flutter's licence registry, one row per package, its text on tap.
Future<Map<String, List<String>>> collectLicences() async {
  final byPackage = <String, List<String>>{};
  await for (final entry in LicenseRegistry.licenses) {
    final text = entry.paragraphs.map((p) => p.text).join('\n\n');
    for (final pkg in entry.packages) {
      byPackage.putIfAbsent(pkg, () => []).add(text);
    }
  }
  return Map.fromEntries(byPackage.entries.toList()..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase())));
}

class _OpenSource extends StatefulWidget {
  const _OpenSource();
  @override
  State<_OpenSource> createState() => _OpenSourceState();
}

class _OpenSourceState extends State<_OpenSource> with AutomaticKeepAliveClientMixin {
  late final Future<Map<String, List<String>>> _all = collectLicences();
  String _filter = '';

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final t = Theme.of(context).textTheme;
    return FutureBuilder<Map<String, List<String>>>(
      future: _all,
      builder: (context, snap) {
        final all = snap.data ?? const {};
        final shown = all.entries.where((e) => _filter.isEmpty || e.key.toLowerCase().contains(_filter)).toList();
        return ListView(padding: const EdgeInsets.all(16), children: [
          Text('Vesopa Go $goAppVersion is made by Vesopa Software Ltd and uses the open-source packages below, '
              'each under its own licence.', style: t.bodyMedium),
          const SizedBox(height: 12),
          TextField(
            decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Find a package')),
            onChanged: (v) => setState(() => _filter = v.trim().toLowerCase()),
          ),
          const SizedBox(height: 12),
          Text(tr('Payment software built in'), style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          for (final s in nativeSdks)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.lock_outline_rounded),
              title: Text(s.version.isEmpty ? s.name : '${s.name} ${s.version}'),
              subtitle: Text(tr('By {0}. Not open source: used under {1}.', [s.maker, s.terms])),
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _open(s.url),
            ),
          const Divider(height: 24),
          Text(snap.hasData ? tr('{0} open-source packages', [all.length]) : tr('Reading the licences…'),
              style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          if (!snap.hasData) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          for (final e in shown)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(e.key),
              subtitle: Text(e.value.length == 1 ? tr('1 licence') : tr('{0} licences', [e.value.length])),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: Text(e.key)),
                  body: ListView(padding: const EdgeInsets.all(16), children: [
                    for (final text in e.value) ...[SelectableText(text, style: t.bodySmall), const Divider(height: 32)],
                  ]),
                ),
              )),
            ),
        ]);
      },
    );
  }
}

class _ThisDevice extends ConsumerStatefulWidget {
  const _ThisDevice();
  @override
  ConsumerState<_ThisDevice> createState() => _ThisDeviceState();
}

class _ThisDeviceState extends ConsumerState<_ThisDevice> {
  Map<String, dynamic>? _lic;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (ref.read(tapProvider).demo) {
      setState(() => _error = 'The demo has no licence.');
      return;
    }
    try {
      final j = await ref.read(apiProvider).goLicence();
      if (mounted) {
        setState(() {
          _lic = j;
          _error = null;
        });
      }
    } on TapApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  static String _date(Object? v) {
    final d = DateTime.tryParse('${v ?? ''}');
    if (d == null) return '–';
    final l = d.toLocal();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${l.day} ${months[l.month - 1]} ${l.year}';
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () {
      if (_error != null) _load();
    });
    final t = Theme.of(context).textTheme;
    final s = ref.watch(tapProvider);
    final lic = _lic;
    final seats = lic?['seats'] is Map ? lic!['seats'] as Map : const {};
    final seat = lic?['seat'] is Map ? lic!['seat'] as Map : const {};
    final status = '${lic?['status'] ?? ''}';
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: t.bodyMedium?.copyWith(color: Tp.danger))),
        if (lic == null && _error == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        _Row(tr('Venue'), '${lic?['venue'] ?? s.venue?.name ?? ''}'),
        _Row(tr('Product'), '${lic?['product'] ?? 'Vesopa Go'}'),
        _Row(tr('Plan'), '${lic?['plan'] ?? '–'}'),
        _Row(tr('Status'), switch (status) {
          'active' => 'Active',
          'trialing' || 'trial' => 'Trial',
          '' => lic == null ? '' : 'Included with the venue',
          _ => status[0].toUpperCase() + status.substring(1),
        }),
        if (lic?['ends_at'] != null) _Row(status == 'active' ? tr('Renews') : tr('Ends'), _date(lic!['ends_at'])),
        if (lic?['renew_by'] != null) _Row(tr('Renew by'), _date(lic!['renew_by'])),
        _Row(tr('Devices in use'), seats['in_use'] == null ? '–' : '${seats['in_use']}${seats['limit'] == null ? '' : ' of ${seats['limit']}'}'),
        if (lic?['key_prefix'] != null) _Row(tr('Licence key'), '${lic!['key_prefix']}… (the full key is never shown on a device)'),
        const Divider(height: 28),
        Text(tr('This device'), style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        _Row(tr('Name'), seat['device_name'] == null ? ref.read(tapProvider.notifier).terminalLabel : ref.read(tapProvider.notifier).labelOf('${seat['device_name']}')),
        _Row(tr('Device id'), '${lic?['device_id'] ?? ref.read(tapProvider.notifier).deviceId}'),
        if (seat['signed_in_at'] != null) _Row(tr('Signed in'), '${_date(seat['signed_in_at'])}${seat['signed_in_by'] == null ? '' : ' by ${seat['signed_in_by']}'}'),
        _Row(tr('App version'), goAppVersion),
        const SizedBox(height: 12),
        Text(tr('Licences are managed in the back office (Devices, Apps & licences). Signing this device out gives its licence back.'),
            style: t.bodySmall),
      ]),
    );
  }
}

class _Certifications extends ConsumerWidget {
  const _Certifications();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final config = ref.watch(tapProvider.select((s) => s.config));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(tr('Vesopa Software Ltd integrates with these payment providers. A payment provider may ask for these details.'),
          style: t.bodyMedium),
      const SizedBox(height: 12),
      for (final c in teyaCertifications) _CertCard(c),
      _CertCard(Certification('Dojo', tr('Card machines (Dojo Connect)'), 'Software House partner',
          detail: [
            if (config.softwareHouseId.isNotEmpty) 'Software House ID ${config.softwareHouseId}' else 'Software House ID SL942X04',
            if (config.resellerId.isNotEmpty) 'Reseller ID ${config.resellerId}',
          ].join(' · '))),
      _CertCard(Certification('Stripe', tr('Stripe Terminal and Tap to Pay (Vesopa Pay)'), 'Stripe Connect platform',
          detail: tr('Card payments are processed by Stripe under the Stripe Services Agreement.'))),
      const SizedBox(height: 12),
      Text(tr('Card data never passes through Vesopa: the card machine or the provider\'s own software reads the card and talks to the bank.'),
          style: t.bodySmall),
    ]);
  }
}

class _CertCard extends StatelessWidget {
  const _CertCard(this.c);
  final Certification c;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final ok = c.status.startsWith('Certified') || c.status.contains('partner') || c.status.contains('platform');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(c.provider, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
            Chip(
              label: Text(c.status),
              backgroundColor: (ok ? Tp.green : Tp.amber).withValues(alpha: 0.25),
            ),
          ]),
          Text(c.what, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          if (c.detail.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: SelectableText(c.detail, style: t.bodySmall)),
        ]),
      ),
    );
  }
}

class _Terms extends StatelessWidget {
  const _Terms();
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(tr('Vesopa Go is made by Vesopa Software Ltd.'), style: t.bodyMedium),
      const SizedBox(height: 8),
      for (final (label, url) in legalLinks)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.description_outlined),
          title: Text(label),
          subtitle: Text(url.replaceFirst('https://', '')),
          trailing: const Icon(Icons.open_in_new_rounded, size: 18),
          onTap: () => _open(url),
        ),
    ]);
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 140, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
          Expanded(child: SelectableText(value.isEmpty ? '–' : value, style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
      );
}
