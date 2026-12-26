// Which notifications a device gets (lib/data/go_notify.dart): by what it runs
// as, with a switch for each, kept on the device.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/data/go_notify.dart';
import 'package:vesopa_go/modes/device_mode.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GoNotify.load();
  });

  List<String> told(DeviceMode? mode) => [for (final k in GoNotify.kinds) if (GoNotify.wanted(k, mode)) k];

  test('everything is on but the kitchen, which waits for its switch', () {
    expect(GoNotify.choices.value, {'sales': true, 'refunds': true, 'orders': true, 'offline': true, 'daily': true, 'kitchen': false, 'tv': true});
  });

  test('each mode is told its own, and a TV\'s box belongs to any', () async {
    await GoNotify.set('kitchen', true);
    expect(told(DeviceMode.epos), ['sales', 'refunds', 'orders', 'offline', 'daily', 'tv']);
    expect(told(DeviceMode.kitchen), ['kitchen', 'tv']);
    expect(told(DeviceMode.display), ['tv']);
    expect(told(DeviceMode.terminal), ['tv']);
    expect(told(null), isEmpty, reason: 'not known yet: nothing in front of a customer');
    // A kind from a newer server.
    expect([for (final m in DeviceMode.values) if (GoNotify.wanted('stock', m)) m], [DeviceMode.epos]);
  });

  test('a choice is kept, and read again by an isolate that was here before it', () async {
    await GoNotify.set('sales', false);
    await GoNotify.set('kitchen', true);
    expect([GoNotify.wanted('sales', DeviceMode.epos), GoNotify.wanted('kitchen', DeviceMode.kitchen)], [false, true]);
    await GoNotify.load();
    expect([GoNotify.on('sales'), GoNotify.on('kitchen'), GoNotify.on('refunds')], [false, true, true]);
    var changed = 0;
    void hear() => changed++;
    GoNotify.choices.addListener(hear);
    addTearDown(() => GoNotify.choices.removeListener(hear));
    await GoNotify.load();
    expect(changed, 0, reason: 'the same choices are no news');
    SharedPreferences.setMockInitialValues({'go_notify_tv': false});
    await GoNotify.load();
    expect([GoNotify.on('tv'), GoNotify.on('sales'), changed], [false, true, 1]);
  });
}
