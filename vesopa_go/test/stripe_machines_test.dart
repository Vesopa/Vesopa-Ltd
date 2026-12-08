// Which Stripe readers Go can send a payment to (lib/payments/stripe_machines.dart):
// only those Stripe lets a server drive (owner's error, 2026-12-08).
import 'package:flutter_test/flutter_test.dart';
import 'package:vesopa_go/payments/stripe_machines.dart';

void main() {
  test('WisePOS E, S700, S710 and the simulated reader can; an M2 or a phone cannot', () {
    for (final t in ['bbpos_wisepos_e', 'stripe_s700', 'stripe_s710', 'simulated_wisepos_e']) {
      expect(StripeMachines.serverDriven({'device_type': t}), isTrue, reason: t);
    }
    for (final t in ['stripe_m2', 'mobile_phone_reader', 'bbpos_chipper2x', '']) {
      expect(StripeMachines.serverDriven({'device_type': t}), isFalse, reason: t);
    }
    // The server's own word wins.
    expect(StripeMachines.serverDriven({'device_type': 'new_reader', 'server_driven': true}), isTrue);
  });
}
