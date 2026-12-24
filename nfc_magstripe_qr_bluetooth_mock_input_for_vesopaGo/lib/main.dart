/// Vesopa Reader Sim: an Android phone that Vesopa Go takes for a Vesopa
/// Reader (ESP32 + PN532), for testing member, gift, gym and staff cards and
/// test payments without the board or the plastic (owner, 2026-12-15).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:ble_peripheral/ble_peripheral.dart';

import 'sim/ble_setup.dart';
import 'sim/cards.dart';
import 'sim/cloud_link.dart';
import 'sim/lan_server.dart';
import 'sim/phone_nfc.dart';
import 'sim/reader.dart';
import 'ui/home_page.dart';

/// Vesopa's colours (vesopasoftware.com): ink, lime, deep lime, paper.
const vesopaInk = Color(0xFF0B0E0A);
const vesopaLime = Color(0xFFA5C715);
const vesopaDeepLime = Color(0xFF5E7A0E);
const vesopaPaper = Color(0xFFF2EFE6);

class Sim {
  Sim._();
  static final reader = SimReader.instance;
  static final ble = BleSetup(reader);
  static final lan = LanServer(reader);
  static final cloud = CloudLink(reader);
  static final nfc = PhoneNfc(reader);

  /// Problems starting a part, shown on the Reader tab.
  static final problems = <String, String>{};

  static Future<void> start() async {
    await reader.load();
    await CardBook.load();
    // Bluetooth (advertise, connect, nearby devices): asked by the plugin itself.
    try {
      // ignore: deprecated_member_use (permission_handler needs Android SDK 37, not installed here)
      await BlePeripheral.askBlePermission();
    } catch (_) {}
    Future<void> part(String name, Future<String?> Function() run) async {
      final why = await run();
      if (why == null) {
        problems.remove(name);
      } else {
        problems[name] = why;
        reader.log(why);
      }
    }

    await part('Bluetooth', ble.start);
    await part('Wi-Fi link', lan.start);
    await part('NFC', nfc.start);
    cloud.start();
    reader.pairingChanged.stream.listen((_) async {
      await lan.announce();
      await cloud.restart();
      if (reader.venue) unawaited(refreshCards());
    });
    if (reader.venue) unawaited(refreshCards());
    reader.touchInfo();
  }

  static Future<String?> refreshCards() async {
    if (!reader.venue) return 'Pair this sim with Vesopa Go first: the Kitchen\'s cards come with the pairing.';
    final why = await CardBook.refresh(reader.server, reader.cloudToken);
    reader.touchInfo();
    return why;
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SimApp());
  unawaited(Sim.start());
}

class SimApp extends StatelessWidget {
  const SimApp({super.key});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) {
      final scheme = ColorScheme.fromSeed(seedColor: vesopaLime, brightness: b, primary: b == Brightness.dark ? vesopaLime : vesopaDeepLime);
      return ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        scaffoldBackgroundColor: b == Brightness.dark ? vesopaInk : vesopaPaper,
        appBarTheme: AppBarTheme(backgroundColor: b == Brightness.dark ? vesopaInk : vesopaPaper),
      );
    }

    return MaterialApp(
      title: 'Vesopa Reader Sim',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: ThemeMode.dark,
      home: const HomePage(),
    );
  }
}
