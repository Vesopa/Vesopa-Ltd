import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/theme.dart';
import 'data/push.dart';
import 'ui/order_page.dart';
import 'ui/shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
  runApp(const ProviderScope(child: VesopaDropApp()));
}

class VesopaDropApp extends ConsumerStatefulWidget {
  const VesopaDropApp({super.key});

  @override
  ConsumerState<VesopaDropApp> createState() => _VesopaDropAppState();
}

class _VesopaDropAppState extends ConsumerState<VesopaDropApp> {
  final _navigator = GlobalKey<NavigatorState>();
  StreamSubscription<String>? _taps;

  @override
  void initState() {
    super.initState();
    // After the first frame: there has to be a page to open an order over.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _taps = ref.read(pushProvider.notifier).taps.listen(_open);
    });
  }

  @override
  void dispose() {
    _taps?.cancel();
    super.dispose();
  }

  /// A notification or live card was tapped: that order, never twice in the
  /// stack.
  void _open(String id) {
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    var inFront = false;
    final underneath = <Route<Object?>>[];
    void look(Element e) {
      final page = e.widget;
      if (page is! OrderPage) return e.visitChildren(look);
      final route = ModalRoute.of(e);
      if (page.publicId != id || route == null) return;
      // The Orders pane keeps its order while it is hidden: another tab, or a
      // window with no room for it.
      if (route.isCurrent && Visibility.of(e)) {
        inFront = true;
      } else if (!page.embedded && route.isActive) {
        underneath.add(route);
      }
    }

    navigator.context.visitChildElements(look);
    if (inFront) return;
    // Brought to the front, and whatever is open over it stays open.
    underneath.forEach(navigator.removeRoute);
    navigator.push(MaterialPageRoute<void>(builder: (_) => OrderPage(publicId: id)));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Vesopa Drop',
    debugShowCheckedModeBanner: false,
    theme: dropTheme(),
    navigatorKey: _navigator,
    home: const Shell(),
  );
}
