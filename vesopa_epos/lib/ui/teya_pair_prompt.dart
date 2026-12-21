import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../payments/teya_provider.dart';
import '../payments/teya_sdk.dart';
import '../payments/teya_sdk_provider.dart';
import 'theme.dart';

import 'package:vesopa_epos/i18n/i18n.dart';
/// Asked once per till when the back office sets it to Teya and it has no
/// card machine paired yet (the owner, 2026-12-11: "prompt once, staff can
/// skip"). Skipped, it is not asked again; pairing is then in Settings, Card
/// payments, Teya, or from the back office's "Pair on till".
bool _asking = false;

Future<void> maybeAskToPairTeya(BuildContext context, WidgetRef ref, TeyaConfig? config) async {
  if (_asking || config == null || !config.useSdk || !(config.sdk?.pairing ?? false)) return;
  if ((config.sdkLink?.paired ?? false) || TeyaSdk.instance.terminal != null) return;
  final key = 'teya_pair_prompted_${config.deviceId ?? 'till'}';
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(key) == true || !context.mounted) return;
  _asking = true;
  try {
    await prefs.setBool(key, true);
    final pair = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Pair your Teya card machine'),
        content: const Text(
          'This till takes cards with Teya. Pair it with its card machine once:\n\n'
          '1. Press Pair now. A pairing code appears.\n'
          '2. On the Teya card machine: Menu → POS integrations → turn on Integrated mode → Enter pairing code.\n'
          '3. Type the code. The card machine says "Successfully authorised".\n\n'
          'You can also do this later in Settings, Card payments, Teya.',
          style: TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Later')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Pair now')),
        ],
      ),
    );
    if (pair != true || !context.mounted) return;
    final card = ref.read(teyaProvider);
    if (card is! TeyaSdkProvider) return;
    final status = ValueNotifier<String>('Starting Teya…');
    final job = card.ready(onStatus: (s) => status.value = s);
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) {
        unawaited(job.then((_) {
          if (c.mounted) Navigator.pop(c);
        }, onError: (Object _) {
          if (c.mounted) Navigator.pop(c);
        }));
        return AlertDialog(
          title: const Text('Pairing with Teya'),
          content: ValueListenableBuilder<String>(
            valueListenable: status,
            builder: (_, s, _) => Row(children: [
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 12),
              Expanded(child: Text(s)),
            ]),
          ),
        );
      },
    ));
    try {
      await job;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Paired. This till is ready for Teya card payments.'),
          backgroundColor: Pos.green,
        ));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  } finally {
    _asking = false;
  }
}
