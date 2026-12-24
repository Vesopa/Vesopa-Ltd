import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/theme.dart';
import 'ui/shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
  runApp(const ProviderScope(child: VesopaDropApp()));
}

class VesopaDropApp extends StatelessWidget {
  const VesopaDropApp({super.key});

  @override
  Widget build(BuildContext context) =>
      MaterialApp(title: 'Vesopa Drop', debugShowCheckedModeBanner: false, theme: dropTheme(), home: const Shell());
}
