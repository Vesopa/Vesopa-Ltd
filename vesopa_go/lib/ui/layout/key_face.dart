/// What a key on a programmed screen is called and looks like in the editor:
/// drawn by the sale screen's own drawing (programmed_grid.dart), so what a
/// manager arranges is what a clerk sees. A key that needs attention says so
/// instead: a product no longer on the menu, a page that has gone, a function
/// only the Windows till has.
library;

import 'package:flutter/material.dart';

import '../../data/models.dart';
import '../../data/screen_set.dart';
import '../../data/venue_data.dart' show VenueMenu;
import '../fit_text.dart';
import '../programmed_grid.dart';
import '../theme.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The four things a key can be, each with its own small mark.
enum KeyKind {
  product(ScreenButtonKind.product, Icons.local_offer_rounded, Color(0xFF2BB673), Color(0xFF17794A)),
  function(ScreenButtonKind.function, Icons.bolt_rounded, Color(0xFFF5B301), Color(0xFF8A6100)),
  page(ScreenButtonKind.page, Icons.grid_view_rounded, Color(0xFF5B9DF5), Color(0xFF1F63C4)),
  question(ScreenButtonKind.modifier, Icons.help_outline_rounded, Color(0xFFCB85E6), Color(0xFF8B3BAA));

  const KeyKind(this.of, this.icon, this._night, this._day);
  final ScreenButtonKind of;
  final IconData icon;
  final Color _night;
  final Color _day;

  Color ink(BuildContext context) => context.goDark ? _night : _day;

  String get many => switch (this) {
        product => tr('Products'),
        function => tr('Functions'),
        page => tr('Pages'),
        question => tr('Questions'),
      };

  String get one => switch (this) {
        product => tr('Product'),
        function => tr('Function'),
        page => tr('Page'),
        question => tr('Question'),
      };

  static KeyKind? from(ScreenButtonKind kind) => values.where((k) => k.of == kind).firstOrNull;
}

/// The Windows till's functions Go does not have, in the back office's words
/// (vesopa_server/public/screens.js), so a key left unnamed still says what
/// the till does with it.
const tillFunctions = <String, String>{
  'qty': 'Quantity',
  'print_bill': 'Print bill',
  'price_check': 'Price check',
  'product_search': 'Product search',
  'price_override': 'Price override',
  'split': 'Split the bill',
  'transfer': 'Transfer',
  'staff_drink': 'Staff drink',
  'go_products': 'Products',
  'go_functions': 'Functions',
};

/// The functions a Windows till allows on a sale page
/// (vesopa_server/src/screens.js, FUNCTION_KEYS). It keeps Pay, Void and the
/// way to other sections on its bars, where a slip costs less.
const tillPageFunctions = {
  'qty', 'note', 'covers', 'customer', 'open_drawer', 'print_bill', 'sign_on',
  'clock_in_out', 'display_lock', 'price_check', 'product_search', 'price_override',
};

/// What a key points at, found by name.
class KeyNames {
  const KeyNames({required this.screens, required this.byPlu});
  final ScreenSet screens;
  final Map<int, Product> byPlu;

  /// The name without the venue's own wording; null when it points at nothing.
  String? real(ScreenButton b) => switch (b.kind) {
        ScreenButtonKind.product => byPlu[b.pluId]?.name,
        ScreenButtonKind.page => screens.byId(b.targetScreenId)?.name,
        ScreenButtonKind.function => switch (goFunctions[b.functionKey] ?? tillFunctions[b.functionKey]) { null => null, final n => tr(n) },
        ScreenButtonKind.modifier => VenueMenu.current['${b.modifierGroupId}']?.name,
        _ => null,
      };

  /// What is wrong with it, in a word or two; null for a key that works here.
  String? wrong(ScreenButton b) => switch (b.kind) {
        ScreenButtonKind.product => byPlu.containsKey(b.pluId) ? null : tr('Not on the menu'),
        ScreenButtonKind.page => screens.byId(b.targetScreenId) == null ? tr('Page not found') : null,
        ScreenButtonKind.modifier => VenueMenu.current.containsKey('${b.modifierGroupId}') ? null : tr('Question not found'),
        ScreenButtonKind.function => (b.functionKey ?? '').isEmpty ? tr('Does nothing yet') : null,
        _ => null,
      };

  /// Kept for the Windows till: Go leaves it off its own sale screen.
  bool tillOnly(ScreenButton b) =>
      b.kind == ScreenButtonKind.unknown ||
      (b.kind == ScreenButtonKind.function && (b.functionKey ?? '').isNotEmpty && !goFunctions.containsKey(b.functionKey));

  /// What to call it, always something: never the word for its kind alone.
  String of(ScreenButton b) {
    final own = b.label ?? '';
    if (own.isNotEmpty) return own;
    if (b.kind == ScreenButtonKind.blank) return tr('Kept free');
    return real(b) ?? wrong(b) ?? tr('A key for the till');
  }
}

/// One key as the sale screen draws it, with nothing to press.
class KeyFace extends StatelessWidget {
  const KeyFace({super.key, required this.button, required this.names, this.showPrices = true});
  final ScreenButton button;
  final KeyNames names;
  final bool showPrices;

  static void _nothing(Object _) {}

  @override
  Widget build(BuildContext context) {
    if (button.kind == ScreenButtonKind.blank) return const _KeptFree();
    final wrong = names.wrong(button);
    if (wrong != null || names.tillOnly(button)) {
      return _Flagged(button: button, title: names.of(button), note: wrong ?? tr('Till only'), warn: wrong != null);
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: KeyActions(
          screens: names.screens,
          productsByPlu: names.byPlu,
          onProduct: _nothing,
          onPage: _nothing,
          onFunction: _nothing,
          showPrices: showPrices,
        ).key(button),
      ),
    );
  }
}

/// The sale screen's key with a mark on it: a warning, or the till's own.
class _Flagged extends StatelessWidget {
  const _Flagged({required this.button, required this.title, required this.note, required this.warn});
  final ScreenButton button;
  final String title;
  final String note;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final fill = button.fill ?? context.goCard;
    final ink = button.ink ?? (button.fill == null ? context.goText : (fill.computeLuminance() > 0.5 ? Tp.onLime : Colors.white));
    final amber = button.fill == null && !context.goDark ? const Color(0xFF8A6100) : Tp.amber;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: warn ? Tp.amber : context.goLine, width: warn ? 1.5 : 1),
      ),
      child: LayoutBuilder(builder: (context, box) {
        final short = box.maxHeight < 80;
        final mark = Icon(warn ? Icons.warning_amber_rounded : Icons.desktop_windows_rounded,
            size: short ? 13 : 15, color: warn && button.fill == null ? amber : ink.withValues(alpha: 0.85));
        final note = title == this.note ? '' : this.note;
        return Padding(
          padding: short ? const EdgeInsets.fromLTRB(9, 5, 9, 5) : const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: FitText(
                [if ((button.emoji ?? '').isNotEmpty) button.emoji, title].join(' '),
                maxLines: short ? 1 : 3,
                minSize: 9.5,
                style: TextStyle(fontSize: (button.fontSize ?? 15).toDouble().clamp(10, 28), height: 1.12, fontWeight: FontWeight.w700, color: ink.withValues(alpha: 0.75)),
              ),
            ),
            Row(children: [
              mark,
              if (note.isNotEmpty) ...[
                const SizedBox(width: 4),
                Expanded(
                  child: FitText(note, maxLines: 1, minSize: 8.5, style: TextStyle(fontSize: short ? 11 : 12.5, height: 1.1, color: ink.withValues(alpha: 0.85))),
                ),
              ],
            ]),
          ]),
        );
      }),
    );
  }
}

/// A space the venue set aside: nothing on the sale screen, an outline here.
class _KeptFree extends StatelessWidget {
  const _KeptFree();

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: context.goRaised.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: context.goMuted.withValues(alpha: 0.6)),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: FitText(tr('Kept free'), maxLines: 2, minSize: 9, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.goMuted)),
          ),
        ),
      );
}
