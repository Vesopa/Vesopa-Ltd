import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/widgets.dart';
import '../customer/ui/shell.dart';
import '../restaurant/ui/restaurant_home.dart';
import 'mode.dart';
import 'theme.dart';

class ScrumVExpressApp extends StatelessWidget {
  const ScrumVExpressApp({super.key});

  @override
  Widget build(BuildContext context) =>
      MaterialApp(title: 'Scrum V Express', debugShowCheckedModeBanner: false, theme: buildTheme(), builder: (context, child) => PhoneColumn(child: child!), home: const ModeGate());
}

/// On a wide screen (an iPad) the app is a phone-width column in the middle,
/// as it was designed, rather than stretched edge to edge (owner, 2026-12-17).
/// Every page, sheet and dialog is inside it, and is told the column's size.
class PhoneColumn extends StatelessWidget {
  const PhoneColumn({super.key, required this.child});
  final Widget child;
  static const maxWidth = 600.0;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    if (mq.size.width <= maxWidth + 80) return child;
    return ColoredBox(
      color: Brand.black,
      child: Center(
        child: SizedBox(
          width: maxWidth,
          child: MediaQuery(
            data: mq.copyWith(size: Size(maxWidth, mq.size.height)),
            child: ClipRect(child: child),
          ),
        ),
      ),
    );
  }
}

/// The first screen asks who this is; after that the app opens where it was.
class ModeGate extends ConsumerWidget {
  const ModeGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(modeProvider);
    final n = ref.read(modeProvider.notifier);
    return mode.when(
      loading: () => const Scaffold(backgroundColor: Brand.red, body: SizedBox.shrink()),
      error: (_, _) => ModeChooser(onChoose: n.choose),
      data: (m) => switch (m) {
        null => ModeChooser(onChoose: n.choose),
        AppMode.customer => CustomerShell(onSwitchMode: () => n.choose(AppMode.restaurant)),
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
    backgroundColor: Brand.red,
    body: Stack(
      children: [
        Positioned(left: -60, bottom: -40, child: Icon(Icons.sports_rugby_rounded, size: 300, color: Brand.white.withValues(alpha: 0.07))),
        SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(24),
                children: [
                  Hero(
                    tag: 'scrumv-cup',
                    child: Image.asset('assets/brand/cup.webp', height: 190, fit: BoxFit.contain, semanticLabel: 'A Scrum V Café cup'),
                  ),
                  const SizedBox(height: 14),
                  Semantics(
                    header: true,
                    label: 'Scrum V Café and Bistro',
                    child: ExcludeSemantics(
                      child: Column(
                        children: [
                          const Text(
                            'Scrum V',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontFamily: Brand.script, fontSize: 58, color: Brand.white, height: 1),
                          ),
                          Text(
                            'CAFÉ & BISTRO',
                            textAlign: TextAlign.center,
                            style: displayStyle(22, color: Brand.black, spacing: 4),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Pontardawe RFC clubhouse',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Brand.white.withValues(alpha: 0.9), fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 30),
                  _Choice(
                    icon: Icons.restaurant_menu_rounded,
                    title: 'Order food',
                    text: 'Delivery or collection',
                    primary: true,
                    onTap: () => onChoose(AppMode.customer),
                  ),
                  const SizedBox(height: 12),
                  _Choice(icon: Icons.storefront_rounded, title: 'Restaurant', text: 'Staff and drivers', onTap: () => onChoose(AppMode.restaurant)),
                  const SizedBox(height: 28),
                  const PoweredBy(light: true),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.icon, required this.title, required this.text, required this.onTap, this.primary = false});
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;
  final bool primary;
  @override
  Widget build(BuildContext context) {
    final fg = primary ? Brand.black : Brand.white;
    return Material(
      color: primary ? Brand.white : Brand.black,
      borderRadius: BorderRadius.circular(Brand.radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(Brand.radius),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(color: primary ? Brand.red : Brand.white.withValues(alpha: 0.12), shape: BoxShape.circle),
                child: Icon(icon, size: 26, color: Brand.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: fg),
                    ),
                    Text(text, style: TextStyle(color: primary ? Brand.grey : Brand.white.withValues(alpha: 0.75))),
                  ],
                ),
              ),
              Icon(Icons.arrow_forward_rounded, color: primary ? Brand.red : Brand.white),
            ],
          ),
        ),
      ),
    );
  }
}
