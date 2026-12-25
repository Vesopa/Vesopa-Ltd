// Pictures of Go's pages at a device's own size, for looking at a design:
// real letters and icons, every overflow a failure.
//
//   FLUTTER_ROOT=<sdk> flutter test store_shots/<name>_shots_test.dart
//
// Writes store_shots/out/<name>.png (not kept in git).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// An iPad on its side, upright, and a phone: logical sizes.
const ipad = Size(1080, 810);
const ipadUp = Size(810, 1080);
const phone = Size(390, 844);

String get _sdk {
  final env = Platform.environment['FLUTTER_ROOT'];
  if (env != null && env.isNotEmpty) return env;
  // flutter_tester lives in <sdk>/bin/cache/artifacts/engine/<platform>/.
  final exe = Platform.resolvedExecutable;
  final at = exe.indexOf('/bin/cache/');
  return at < 0 ? '' : exe.substring(0, at);
}

/// Roboto and Material's icons from the SDK, under every name a page asks for.
Future<void> loadShotFonts() async {
  final dir = Directory('$_sdk/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) throw StateError('Set FLUTTER_ROOT to the Flutter SDK');
  final roboto = [
    for (final f in dir.listSync().whereType<File>())
      if (RegExp(r'/Roboto-(Light|Regular|Medium|Bold|Black)\.ttf$', caseSensitive: false).hasMatch(f.path)) ByteData.sublistView(f.readAsBytesSync()),
  ];
  for (final name in ['Roboto', 'Ahem', 'FlutterTest', 'CupertinoSystemText', 'CupertinoSystemDisplay', '.SF UI Text', '.SF UI Display', '.SF Pro Text', '.AppleSystemUIFont']) {
    final l = FontLoader(name);
    for (final b in roboto) {
      l.addFont(Future.value(b));
    }
    await l.load();
  }
  final icons = File('${dir.path}/MaterialIcons-Regular.otf');
  await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
  final mono = File('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf');
  if (mono.existsSync()) {
    await (FontLoader('Menlo')..addFont(Future.value(ByteData.sublistView(mono.readAsBytesSync())))).load();
  }
}

/// The window at [size], [dpr] pixels to a point.
void shotSize(WidgetTester tester, Size size, {double dpr = 2}) {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = size * dpr;
  addTearDown(tester.view.reset);
}

/// What is on the screen now, to store_shots/out/[name].png. The page must be
/// under a RepaintBoundary (MaterialApp's own will do).
Future<void> shot(WidgetTester tester, String name) async {
  debugDisableShadows = false;
  try {
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: tester.view.devicePixelRatio);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('store_shots/out/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  } finally {
    debugDisableShadows = true;
  }
}
