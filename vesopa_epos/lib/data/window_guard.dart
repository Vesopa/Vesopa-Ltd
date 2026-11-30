import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'activity_log.dart';

/// Keeps the till's own window usable while it waits on the idle screen.
///
/// Pontardawe RFC, 2026-11-30 (Vesopa Technical Support): "we can't touch the
/// screen, it gives a windows beep noise. If I remote in using Team Viewer
/// there is no issue ... it's the pinpad that is stuck behind the idle screen
/// not allowing staff to login so they turn the till on and off." Only on the
/// lounge till, only after a few quiet minutes.
///
/// Two things put a till in that state, and this answers both, every five
/// seconds while the idle screen is up (nobody is using the till then, so
/// nothing is taken away from anyone):
///
///  1. **Another program's window over the till.** The lounge's customer
///     display runs on the same PC; when its monitor sleeps Windows moves its
///     full-screen advert onto the till's screen. The display now steps aside
///     by itself (vesopa_epos_display, keepOnItsScreen), and the till also
///     brings itself back in front of any other program's window that covers
///     most of its screen for two checks running.
///  2. **A dialog of the till's own, hidden behind it.** A Windows dialog (a
///     print dialog, say) disables its owner until it is answered; touches on
///     the disabled till only beep. The dialog is brought to the front so it
///     can be answered.
class WindowGuard {
  WindowGuard._();

  static Timer? _timer;
  static int _coveredChecks = 0;
  static bool Function()? _idle;
  static _User32? _u;

  /// Start watching. [idle] says whether the idle screen is up right now.
  static void start(bool Function() idle) {
    if (!Platform.isWindows) return;
    _idle = idle;
    try {
      _u ??= _User32();
    } catch (_) {
      return;
    }
    _timer ??= Timer.periodic(const Duration(seconds: 5), (_) => _check());
  }

  static void _check() {
    final u = _u;
    if (u == null) return;
    try {
      if (_idle?.call() != true) {
        _coveredChecks = 0;
        return;
      }
      final me = _ownWindow(u);
      if (me == 0) return;

      // 2. Disabled by a dialog of our own that cannot be seen.
      if (u.isWindowEnabled(me) == 0) {
        final popup = u.getWindow(me, _gwEnabledPopup);
        if (popup != 0 && popup != me) {
          _toFront(u, popup);
          ActivityLog.instance.record('window_guard', detail: 'hidden dialog brought to the front');
        }
        return;
      }

      // 1. Another program's window covering the till's screen.
      final fg = u.getForegroundWindow();
      if (fg == 0 || fg == me || _pidOf(u, fg) == u.getCurrentProcessId()) {
        _coveredChecks = 0;
        return;
      }
      if (!_covers(u, fg, me)) {
        _coveredChecks = 0;
        return;
      }
      _coveredChecks++;
      if (_coveredChecks < 2) return;
      _coveredChecks = 0;
      _toFront(u, me);
      ActivityLog.instance.record('window_guard', detail: 'another program covered the idle till: till brought back');
    } catch (_) {
      // A guard must never be the thing that breaks the till.
    }
  }

  static const _gwEnabledPopup = 6;
  static const _monitorDefaultToNull = 0;

  /// This process's top-level Flutter window.
  static int _ownWindow(_User32 u) {
    final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
    try {
      final pid = u.getCurrentProcessId();
      var hwnd = 0;
      for (var i = 0; i < 32; i++) {
        hwnd = u.findWindowEx(0, hwnd, cls, nullptr);
        if (hwnd == 0) return 0;
        if (_pidOf(u, hwnd) == pid && u.isWindowVisible(hwnd) != 0) return hwnd;
      }
      return 0;
    } finally {
      calloc.free(cls);
    }
  }

  static int _pidOf(_User32 u, int hwnd) {
    final pid = calloc<Uint32>();
    try {
      u.getWindowThreadProcessId(hwnd, pid);
      return pid.value;
    } finally {
      calloc.free(pid);
    }
  }

  /// Whether [other] is on the till's monitor and covers most of it.
  static bool _covers(_User32 u, int other, int me) {
    if (u.isWindowVisible(other) == 0 || u.isIconic(other) != 0) return false;
    if (u.monitorFromWindow(other, _monitorDefaultToNull) !=
        u.monitorFromWindow(me, _monitorDefaultToNull)) {
      return false;
    }
    final a = calloc<Int32>(4);
    final b = calloc<Int32>(4);
    try {
      if (u.getWindowRect(other, a) == 0 || u.getWindowRect(me, b) == 0) return false;
      // left, top, right, bottom
      final w = (a[2] < b[2] ? a[2] : b[2]) - (a[0] > b[0] ? a[0] : b[0]);
      final h = (a[3] < b[3] ? a[3] : b[3]) - (a[1] > b[1] ? a[1] : b[1]);
      if (w <= 0 || h <= 0) return false;
      final mine = (b[2] - b[0]) * (b[3] - b[1]);
      return mine > 0 && w * h >= mine * 0.8;
    } finally {
      calloc.free(a);
      calloc.free(b);
    }
  }

  /// To the front without Windows' focus-stealing rules getting in the way:
  /// topmost for a moment, then back to an ordinary window, then focused.
  static void _toFront(_User32 u, int hwnd) {
    const swpNoSize = 0x0001, swpNoMove = 0x0002, swpShowWindow = 0x0040;
    const flags = swpNoMove | swpNoSize | swpShowWindow;
    u.setWindowPos(hwnd, -1 /* HWND_TOPMOST */, 0, 0, 0, 0, flags);
    u.setWindowPos(hwnd, -2 /* HWND_NOTOPMOST */, 0, 0, 0, 0, flags);
    u.setForegroundWindow(hwnd);
  }
}

/// The few user32 calls the guard needs, bound by hand so they never depend on
/// a wrapper package's handle types.
class _User32 {
  _User32()
      : _user32 = DynamicLibrary.open('user32.dll'),
        _kernel32 = DynamicLibrary.open('kernel32.dll');

  final DynamicLibrary _user32;
  final DynamicLibrary _kernel32;

  late final findWindowEx = _user32.lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Pointer<Utf16>, Pointer<Utf16>),
      int Function(int, int, Pointer<Utf16>, Pointer<Utf16>)>('FindWindowExW');
  late final getWindowThreadProcessId = _user32.lookupFunction<
      Uint32 Function(IntPtr, Pointer<Uint32>),
      int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
  late final getForegroundWindow =
      _user32.lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
  late final isWindowEnabled =
      _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsWindowEnabled');
  late final isWindowVisible =
      _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsWindowVisible');
  late final isIconic =
      _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsIconic');
  late final getWindow =
      _user32.lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>('GetWindow');
  late final getWindowRect = _user32.lookupFunction<
      Int32 Function(IntPtr, Pointer<Int32>), int Function(int, Pointer<Int32>)>('GetWindowRect');
  late final monitorFromWindow = _user32
      .lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>('MonitorFromWindow');
  late final setWindowPos = _user32.lookupFunction<
      Int32 Function(IntPtr, IntPtr, Int32, Int32, Int32, Int32, Uint32),
      int Function(int, int, int, int, int, int, int)>('SetWindowPos');
  late final setForegroundWindow =
      _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('SetForegroundWindow');
  late final getCurrentProcessId =
      _kernel32.lookupFunction<Uint32 Function(), int Function()>('GetCurrentProcessId');
}
