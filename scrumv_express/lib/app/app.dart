import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/widgets.dart';
import '../customer/ui/menu_page.dart';
import '../restaurant/ui/restaurant_home.dart';
import 'mode.dart';
import 'theme.dart';

class ScrumVExpressApp extends StatelessWidget {
  const ScrumVExpressApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Scrum V Express',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: const ModeGate(),
      );
}

/// The first screen asks who this is; after that the app opens where it was.
class ModeGate extends ConsumerWidget {
  const ModeGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(modeProvider);
    final n = ref.read(modeProvider.notifier);
    return mode.when(
      loading: () => const Scaffold(backgroundColor: Brand.black, body: SizedBox.shrink()),
      error: (_, _) => ModeChooser(onChoose: n.choose),
      data: (m) => switch (m) {
        null => ModeChooser(onChoose: n.choose),
        AppMode.customer => MenuPage(onSwitchMode: () => n.choose(AppMode.restaurant)),
        AppMode.restaurant => RestaurantMode(onSwitchMode: () => n.choose(AppMode.customer)),
      },
    );
  }
}

class ModeChooser extends StatelessWidget {
  const ModeChooser({super.key, required this.onChoose});
  final void Function(AppMode) onChoose;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Brand.black,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(24), children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.asset('assets/brand/cup.webp', height: 180, fit: BoxFit.cover, semanticLabel: 'A Scrum V Café cup'),
                ),
                const SizedBox(height: 20),
                Text('Scrum V Express',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: Brand.cream, fontWeight: FontWeight.w900)),
                const SizedBox(height: 6),
                const Text('Scrum V Café & Bistro, Pontardawe RFC', textAlign: TextAlign.center, style: TextStyle(color: Brand.latte)),
                const SizedBox(height: 28),
                _Choice(
                  icon: Icons.restaurant_menu_rounded,
                  title: 'Order food',
                  text: 'Delivery or collection',
                  onTap: () => onChoose(AppMode.customer),
                ),
                const SizedBox(height: 12),
                _Choice(
                  icon: Icons.storefront_rounded,
                  title: 'Restaurant',
                  text: 'Staff and drivers',
                  onTap: () => onChoose(AppMode.restaurant),
                ),
                const SizedBox(height: 28),
                const PoweredBy(light: true),
              ]),
            ),
          ),
        ),
      );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.icon, required this.title, required this.text, required this.onTap});
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: Brand.cream,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(children: [
              Icon(icon, size: 32, color: Brand.black),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Brand.black)),
                  Text(text, style: const TextStyle(color: Brand.ink)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded, color: Brand.black),
            ]),
          ),
        ),
      );
}
