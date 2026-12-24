/// The live camera that reads a code: the picture, the frame to aim at, the
/// light, and plain words with a way on when the camera may not be used.
///
/// One camera for every page that scans (the card page and the scan sheet).
/// It is on while the page shows it and let go the moment the page closes, or
/// the app goes to the back.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import '../ui/theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// Where the camera has got to: [refused] by the person (or by the device's
/// rules), [failed] for another reason, [none] on a device without one.
enum CameraIs { starting, live, refused, failed, none }

/// What a page needs of a camera, so that a test can stand in for one.
abstract class CodeCamera {
  /// This device's camera, or a test's. Under a widget test nobody set up, a
  /// still picture: a page with a camera on it must not hold a test up.
  static CodeCamera open() {
    final own = debugOpen;
    if (own != null) return own();
    return WidgetsBinding.instance.runtimeType.toString().contains('Test') ? _StillCamera() : _DeviceCamera();
  }

  @visibleForTesting
  static CodeCamera Function()? debugOpen;

  /// Vesopa Go's own page in the device's settings, where the camera is allowed.
  static Future<void> Function() openSettings = () async {
    try {
      await openAppSettings();
    } catch (_) {}
  };

  ValueListenable<CameraIs> get state;

  /// The light: on, off, or null on a device that has none.
  ValueListenable<bool?> get light;

  Widget picture(ValueChanged<String> onCode);
  Future<void> start();
  Future<void> stop();
  Future<void> toggleLight();
  void dispose();
}

class _StillCamera implements CodeCamera {
  @override
  final state = ValueNotifier(CameraIs.live);
  @override
  final light = ValueNotifier<bool?>(null);
  @override
  Widget picture(ValueChanged<String> onCode) => const SizedBox.expand();
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> toggleLight() async {}
  @override
  void dispose() {}
}

class _DeviceCamera implements CodeCamera {
  _DeviceCamera() {
    _c.addListener(_follow);
  }

  final _c = MobileScannerController(autoStart: false);
  bool _gone = false;

  @override
  final ValueNotifier<CameraIs> state = ValueNotifier(CameraIs.starting);
  @override
  final ValueNotifier<bool?> light = ValueNotifier(null);

  void _follow() {
    if (_gone) return;
    final v = _c.value;
    light.value = v.torchState == TorchState.unavailable ? null : v.torchState == TorchState.on;
    state.value = switch (v.error?.errorCode) {
      null => v.isRunning ? CameraIs.live : CameraIs.starting,
      MobileScannerErrorCode.permissionDenied => CameraIs.refused,
      MobileScannerErrorCode.unsupported => CameraIs.none,
      _ => CameraIs.failed,
    };
  }

  @override
  Widget picture(ValueChanged<String> onCode) => MobileScanner(
        controller: _c,
        onDetect: (capture) {
          final raw = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
          if (raw != null) onCode(raw);
        },
        // Said by the page itself, in words the person can act on.
        errorBuilder: (_, _) => const SizedBox.expand(),
        placeholderBuilder: (_) => const SizedBox.expand(),
      );

  @override
  Future<void> start() async {
    if (_gone) return;
    try {
      await _c.start();
    } on MobileScannerException catch (e) {
      // Already starting, or closed while it was: neither is a failure.
      if (_gone || e.errorCode == MobileScannerErrorCode.controllerInitializing || e.errorCode == MobileScannerErrorCode.controllerDisposed) return;
      state.value = CameraIs.failed;
    } catch (_) {
      if (!_gone) state.value = CameraIs.failed;
    }
  }

  @override
  Future<void> stop() async {
    if (_gone) return;
    try {
      await _c.stop();
    } catch (_) {}
  }

  @override
  Future<void> toggleLight() async {
    if (_gone) return;
    try {
      await _c.toggleTorch();
    } catch (_) {}
  }

  @override
  void dispose() {
    _gone = true;
    unawaited(_c.dispose().catchError((Object _) {}));
  }
}

/// The camera on a page: rounded, with the frame, [caption] under it and the
/// light at the top right.
class CodeCameraView extends StatefulWidget {
  const CodeCameraView({super.key, required this.onCode, this.caption, this.onNone, this.read = false, this.radius = 26});

  /// Each code it sees. The page takes the first and closes.
  final ValueChanged<String> onCode;
  final String? caption;

  /// This device turned out to have no camera: the page offers typing instead.
  final VoidCallback? onNone;

  /// A tick in the frame: the card has been read, by the camera or by a tap.
  final bool read;
  final double radius;

  @override
  State<CodeCameraView> createState() => _CodeCameraViewState();
}

class _CodeCameraViewState extends State<CodeCameraView> with WidgetsBindingObserver {
  final _camera = CodeCamera.open();

  /// The person has gone to the settings to allow the camera: asked again when
  /// they are back. Only then, or Android's own question would come up each
  /// time the app came to the front, and bring the app to the front again.
  bool _toSettings = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _camera.state.addListener(_heard);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_camera.start());
    });
  }

  void _heard() {
    if (mounted && _camera.state.value == CameraIs.none) widget.onNone?.call();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_camera.state.value == CameraIs.refused && !_toSettings) return;
      _toSettings = false;
      unawaited(_camera.start());
    } else if (state == AppLifecycleState.inactive && _camera.state.value == CameraIs.live) {
      // Another app, a call, or Apple's own card sheet: the camera is let go.
      unawaited(_camera.stop());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera.state.removeListener(_heard);
    _camera.dispose();
    super.dispose();
  }

  Widget _frame(double side) => SizedBox.square(
        dimension: side,
        child: CustomPaint(
          painter: _FramePainter(Tp.lime),
          child: widget.read ? Icon(Icons.check_circle_rounded, size: side * 0.42, color: Tp.lime) : null,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return ClipRRect(
      key: const ValueKey('card-camera'),
      borderRadius: BorderRadius.circular(widget.radius),
      child: ColoredBox(
        // Dark on every theme: it is the camera's own ground, and what shows
        // while the camera opens.
        color: Tp.inkRaised,
        child: LayoutBuilder(builder: (context, box) {
          final side = math.min(math.min(box.maxWidth, box.maxHeight) * 0.72, 400.0);
          final roomy = widget.caption == null || box.maxHeight / MediaQuery.textScalerOf(context).scale(1) >= 330;
          final caption = widget.caption == null
              ? null
              : DecoratedBox(
                  // Readable over whatever the camera is looking at.
                  decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0x66000000)])),
                  child: Padding(
                    padding: roomy ? EdgeInsets.fromLTRB(16, 18, 16, box.maxHeight > 420 ? 26 : 14) : const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    child: SizedBox(
                      width: double.infinity,
                      child: Text(widget.caption!, textAlign: TextAlign.center, style: t.titleMedium?.copyWith(color: Colors.white, fontSize: box.maxHeight > 420 ? 19 : (roomy ? 16 : 14), fontWeight: FontWeight.w500)),
                    ),
                  ),
                );
          return ListenableBuilder(
            listenable: Listenable.merge([_camera.state, _camera.light]),
            builder: (context, _) {
              final is_ = _camera.state.value;
              final light = _camera.light.value;
              final trouble = is_ == CameraIs.refused || is_ == CameraIs.failed;
              return Stack(fit: StackFit.expand, children: [
                // Kept, so it can start again, but not drawn behind the words.
                Offstage(offstage: trouble, child: _camera.picture(widget.onCode)),
                if (trouble)
                  _Trouble(
                    refused: is_ == CameraIs.refused,
                    onPressed: () {
                      if (is_ == CameraIs.refused) {
                        _toSettings = true;
                        unawaited(CodeCamera.openSettings());
                      } else {
                        unawaited(_camera.start());
                      }
                    },
                  )
                else ...[
                  if (roomy) ...[
                    Center(child: _frame(side)),
                    if (caption != null) Positioned(left: 0, right: 0, bottom: 0, child: caption),
                  ] else
                    // Little room (a phone on its side, large text): the words
                    // go under the frame, never over it.
                    Column(children: [
                      Expanded(
                        child: LayoutBuilder(builder: (_, left) => Center(child: _frame(math.min(left.maxWidth * 0.72, math.max(48, left.maxHeight - 24))))),
                      ),
                      ?caption,
                    ]),
                  if (light != null)
                    Positioned(
                      right: box.maxHeight > 420 ? 18 : 10,
                      top: box.maxHeight > 420 ? 18 : 10,
                      child: IconButton(
                        tooltip: light ? tr('Light off') : tr('Light on'),
                        onPressed: () => unawaited(_camera.toggleLight()),
                        style: IconButton.styleFrom(
                          fixedSize: const Size(52, 52),
                          backgroundColor: light ? Tp.lime : const Color(0xCC3A3E31),
                          foregroundColor: light ? Tp.onLime : Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius)),
                        ),
                        icon: Icon(light ? Icons.flashlight_off_rounded : Icons.flashlight_on_rounded, size: 22),
                      ),
                    ),
                ],
              ]);
            },
          );
        }),
      ),
    );
  }
}

/// The camera may not be used, or would not open: why, and the one button that
/// puts it right. Typing the number is always on the page beside it.
class _Trouble extends StatelessWidget {
  const _Trouble({required this.refused, required this.onPressed});
  final bool refused;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(refused ? Icons.no_photography_rounded : Icons.videocam_off_rounded, color: Colors.white, size: 36),
            const SizedBox(height: 10),
            Text(
              refused ? tr('Vesopa Go may not use the camera on this device.') : tr('The camera did not open.'),
              textAlign: TextAlign.center,
              style: t.titleMedium?.copyWith(color: Colors.white),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('camera-fix'),
              style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
              onPressed: onPressed,
              child: Text(refused ? tr('Open Settings') : tr('Try again'), textAlign: TextAlign.center),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Four corners to aim between.
class _FramePainter extends CustomPainter {
  const _FramePainter(this.colour);
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final arm = math.min(44.0, size.width * 0.23);
    final bend = math.min(16.0, arm * 0.4);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..color = colour;
    final corner = Path()
      ..moveTo(2.5, arm)
      ..lineTo(2.5, bend)
      ..quadraticBezierTo(2.5, 2.5, bend, 2.5)
      ..lineTo(arm, 2.5);
    for (final (x, y) in const [(1.0, 1.0), (-1.0, 1.0), (1.0, -1.0), (-1.0, -1.0)]) {
      canvas
        ..save()
        ..translate(x < 0 ? size.width : 0, y < 0 ? size.height : 0)
        ..scale(x, y)
        ..drawPath(corner, paint)
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.colour != colour;
}
