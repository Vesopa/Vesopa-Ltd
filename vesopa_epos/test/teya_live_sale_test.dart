@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:vesopa_epos/payments/teya_sdk.dart';
import 'package:vesopa_epos/payments/teya_sdk_provider.dart';

/// A real sandbox sale through the till's own payment code (TeyaSdkProvider)
/// and Teya's Windows SDK app, on the card machine this till is paired with.
/// Someone approves it on the card machine (or Teya's mock app).
///
/// Only when TEYA_LIVE_SALE=1, with TEYA_PAIRING_CLIENT_ID/SECRET (sandbox),
/// TEYA_TILL_DATA (the till's app-support folder, which holds teya_sdk/) and
/// TEYA_EPOS_INSTANCE (the till's eposInstanceId). Close the till first: this
/// starts Teya's app itself. TEYA_SALE_MINOR sets the amount (default 1p).
class _Dirs extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Dirs(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  final env = Platform.environment;
  final id = env['TEYA_PAIRING_CLIENT_ID'] ?? '';
  final secret = env['TEYA_PAIRING_CLIENT_SECRET'] ?? '';
  final data = env['TEYA_TILL_DATA'] ?? '';
  final skip = env['TEYA_LIVE_SALE'] != '1' || id.isEmpty || secret.isEmpty || data.isEmpty;

  test('a sale closes as soon as the card machine approves', () async {
    PathProviderPlatform.instance = _Dirs(data);
    final t0 = DateTime.now();
    String at() => '+${DateTime.now().difference(t0).inMilliseconds / 1000}s';
    final provider = TeyaSdkProvider(
      info: TeyaSdkInfo(
        clientId: id,
        clientSecret: secret,
        production: false,
        version: '1.10.0',
        url: env['TEYA_SDK_ZIP_URL'] ?? '',
        thumbprint: 'E6AB81F92407D2747FE621FD58A5DAF0F904330B',
        mode: 'pairing',
      ),
      appVersion: 'live-test',
      eposInstanceId: env['TEYA_EPOS_INSTANCE'] ?? 'VesopaDeveloper',
    );
    DateTime? approvedSeen;
    provider.onProgress = (p, m) {
      stdout.writeln('${at()} progress: ${p ?? '-'} | $m');
      if (m == 'Approved') approvedSeen ??= DateTime.now();
    };
    final amount = int.tryParse(env['TEYA_SALE_MINOR'] ?? '') ?? 1;
    final r = await provider.take(amount, orderId: 'livetest');
    stdout.writeln('${at()} result: approved=${r.approved} outcome=${r.outcome} '
        'message=${r.message} ref=${r.reference} card=${r.cardType} ${r.cardLast4}');
    final closed = DateTime.now();
    if (approvedSeen != null) {
      stdout.writeln('approval to sale closed: ${closed.difference(approvedSeen!).inMilliseconds} ms');
    }
    await TeyaSdk.instance.stop();
    expect(r.approved, isTrue, reason: r.message);
    expect(approvedSeen, isNotNull, reason: 'the till never saw Teya\'s SUCCESSFUL answer');
    expect(closed.difference(approvedSeen!).inSeconds, lessThan(3));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 6)));
}
