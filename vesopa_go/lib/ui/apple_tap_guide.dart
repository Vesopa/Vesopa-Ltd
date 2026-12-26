/// Apple's own screens that teach Tap to Pay on iPhone (ProximityReaderDiscovery,
/// iOS 18 and later: ios/Runner/TapToPayIntro.swift), and Go's own steps where
/// iOS has none. Apple asks for them straight after its terms (guide 4.2) and
/// always within reach in Settings. The introduction and the set-up themselves
/// are tap_to_pay_intro.dart.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vesopa_go/l10n/tr.dart';

import '../payments/payment_service.dart' show tapToPayOnThisPlatform;
import 'tap_to_pay_mark.dart';
import 'theme.dart';
import 'tv.dart' show GoDevice;

const _channel = MethodChannel('com.vesopa.go/taptopayintro');

/// Whether this very device can take Tap to Pay. Apple's is on an iPhone only,
/// so nothing of it, its reset included, is offered on an iPad (owner,
/// 2026-12-24: "in the iPad, why it's showing tap to pay reset option"), nor on
/// an iPhone that cannot do it. Everything that offers it asks here.
bool tapToPayHere(BuildContext context) => tapToPayOnThisPlatform && !GoDevice.isTv;

bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Comes back once they have been closed. On Android at once: this
/// is Apple's.
Future<void> showAppleTapGuide(BuildContext context) async {
  if (!_ios) return;
  String? answer;
  try {
    answer = await _channel.invokeMethod<String>('show');
  } on PlatformException {
    // Go's own guide, below.
  } on MissingPluginException {
    // An older build.
  }
  if (answer == 'shown' || answer == 'ipad' || !context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => const TapToPayGuide(),
  );
}

class TapToPayGuide extends StatelessWidget {
  const TapToPayGuide({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final steps = [
      tr('Ring up the sale and choose Tap to Pay on iPhone. Show the customer the amount.'),
      tr('The customer holds their card flat on the top of the iPhone, over the contactless symbol. For a phone or a watch, near the top is enough.'),
      tr('Keep it there until the tick and Done.'),
      tr('If the card asks for a PIN, hand the customer the iPhone: only they should see it.'),
      // The UK needs this one, in Apple's own words (Stripe's guide, 5.4.8).
      tr('Some cards are not able to complete contactless transactions using a PIN. If this occurs, simply ask the customer if they have an alternative contactless card or digital wallet and continue the transaction using Tap to Pay on iPhone.'),
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: TapToPayMark(size: 64, color: context.goLimeInk)),
          const SizedBox(height: 14),
          Semantics(header: true, child: Text(tr('How to use Tap to Pay on iPhone'), textAlign: TextAlign.center, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
          const SizedBox(height: 16),
          for (final (i, step) in steps.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 28, child: Text('${i + 1}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: context.goLimeInk))),
                Expanded(child: Text(step, style: t.bodyLarge?.copyWith(height: 1.35))),
              ]),
            ),
          const SizedBox(height: 6),
          FilledButton(key: const ValueKey('ttp-guide-on'), onPressed: () => Navigator.pop(context), child: Text(tr('Continue'))),
        ]),
      ),
    );
  }
}
