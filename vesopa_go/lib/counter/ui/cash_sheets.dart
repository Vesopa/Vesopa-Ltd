/// The sheets of Cash & stock: money in, money out and the float on a pad of
/// large keys, wastage by product, and a manager's PIN for the figures.
///
/// Beside the list on an iPad they are a box in the middle; on a phone they
/// come up from the bottom. Each files what it asks for itself: it closes once
/// that is done, and stays with the reason when it was not, so nothing says
/// "Paid out" that was not.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/l10n/tr.dart';
import 'package:vesopa_go/ui/product_photo.dart';
import 'package:vesopa_go/ui/theme.dart';

import '../data/drawer.dart';
import '../data/receipts.dart' show moneyLong;
import 'receipt_bits.dart';

/// Whether there is room for two columns, as the Receipts page decides it.
bool _wide(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width >= 700 && size.height >= 440;
}

Future<bool> _open(BuildContext context, {required double width, required Widget child}) async {
  final done = _wide(context)
      ? await showDialog<bool>(
          context: context,
          builder: (c) => Dialog(
            backgroundColor: c.goCard,
            clipBehavior: Clip.antiAlias,
            insetPadding: const EdgeInsets.all(24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: c.goLine)),
            child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child),
          ),
        )
      : await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          // A slip of the hand on the pad must not lose what was typed, and a
          // drag would put the sheet away while it files.
          enableDrag: false,
          backgroundColor: context.goCard,
          clipBehavior: Clip.antiAlias,
          builder: (c) => Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom), child: child),
        );
  return done == true;
}

/// Asks for [kind] (money in, money out or the float) and files it with
/// [file], which answers what went wrong or null. True once it is filed.
Future<bool> askMoney(BuildContext context, DrawerKind kind, {required Future<String?> Function(int minor, String reason) file}) =>
    _open(context, width: kind == DrawerKind.float ? 420 : 780, child: MoneySheet(kind: kind, file: file));

/// Asks what stock was wasted, how many and why, and files it with [file].
Future<bool> askWastage(BuildContext context, {required Future<String?> Function(Product product, int quantity, String reason) file}) =>
    _open(context, width: 880, child: WastageSheet(file: file));

/// The manager whose PIN shows what should be in the drawer. The same box as
/// every other approval (askManager), but the server wants to know who it is.
Future<Clerk?> askDrawerReader(BuildContext context, WidgetRef ref) async {
  final pin = await showDialog<String>(
    context: context,
    builder: (c) {
      var typed = '';
      return AlertDialog(
        title: Text(tr('In the drawer')),
        content: TextField(
          key: const ValueKey('drawer-pin'),
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 8,
          onChanged: (v) => typed = v.trim(),
          onSubmitted: (v) => Navigator.pop(c, v.trim()),
          decoration: InputDecoration(labelText: tr('A manager\'s PIN'), counterText: ''),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
          FilledButton(key: const ValueKey('drawer-pin-ok'), onPressed: () => Navigator.pop(c, typed), child: Text(tr('OK'))),
        ],
      );
    },
  );
  if (pin == null) return null;
  final manager = ref.read(tapProvider.notifier).managerByPin(pin, TillPermission.xReport);
  if (manager == null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('That PIN cannot {0}', [TillPermission.xReport.verb]))));
  }
  return manager;
}

class _Head extends StatelessWidget {
  const _Head(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: Text(title, style: receiptHeading(context))),
        // On a ground of its own, so its edge lines up with what is under it.
        IconButton(
          tooltip: tr('Close'),
          style: IconButton.styleFrom(backgroundColor: context.goRaised, fixedSize: const Size.square(48)),
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).maybePop(false),
        ),
      ]);
}

class _Label extends StatelessWidget {
  const _Label(this.words);
  final String words;

  @override
  Widget build(BuildContext context) =>
      Text(words, style: receiptLetters(context).bodyMedium?.copyWith(fontSize: 14, fontWeight: FontWeight.w600, color: context.goMuted));
}

/// What went wrong, above the key that will try again.
class _Trouble extends StatelessWidget {
  const _Trouble(this.words);
  final String? words;

  @override
  Widget build(BuildContext context) => words == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.error_outline_rounded, size: 20, color: refundInk(context)),
            const SizedBox(width: 8),
            Expanded(child: Text(tr('Not filed. {0}', [words]), style: receiptLetters(context).bodyMedium?.copyWith(color: refundInk(context)))),
          ]),
        );
}

/// The one lime key, with a wheel in it while it files.
class _FileKey extends StatelessWidget {
  const _FileKey({super.key, required this.label, required this.busy, required this.onTap});
  final String label;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(Tp.target),
          disabledBackgroundColor: context.goDisabledFill,
          disabledForegroundColor: context.goDisabledInk,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius)),
        ),
        onPressed: busy ? null : onTap,
        child: busy
            ? SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: context.goMuted))
            : Text(label, textAlign: TextAlign.center),
      );
}

/// One reason as a wide key, for a column of them.
class _ReasonKey extends StatelessWidget {
  const _ReasonKey({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? chosenTint(context) : context.goRaised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Tp.radius),
            side: BorderSide(color: selected ? context.goLimeInk : Colors.transparent, width: 1.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(children: [
                  Expanded(child: Text(label, style: receiptLetters(context).bodyLarge?.copyWith(fontWeight: FontWeight.w600))),
                  if (selected) Icon(Icons.check_rounded, size: 20, color: context.goLimeInk),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Paid out, Paid in or Float: the amount on large keys, and why.
class MoneySheet extends StatefulWidget {
  const MoneySheet({super.key, required this.kind, required this.file});
  final DrawerKind kind;
  final Future<String?> Function(int minor, String reason) file;

  @override
  State<MoneySheet> createState() => _MoneySheetState();
}

class _MoneySheetState extends State<MoneySheet> {
  final _words = TextEditingController();
  final _pad = FocusNode();
  int _minor = 0;
  String? _reason;
  bool _other = false;
  bool _busy = false;
  String? _trouble;

  bool get _float => widget.kind == DrawerKind.float;

  @override
  void dispose() {
    _words.dispose();
    _pad.dispose();
    super.dispose();
  }

  /// Ready choices, then anything in words. £30 with no reason tells whoever
  /// counts the drawer nothing.
  List<String> get _ready => widget.kind == DrawerKind.paidOut
      ? [tr('Milk'), tr('Window cleaner'), tr('Taxi')]
      : [tr('Change from the bank'), tr('Float top-up')];

  List<int> get _quick => _float ? const [5000, 10000, 15000, 20000] : const [500, 1000, 2000, 5000];

  String get _why => _other ? _words.text.trim() : (_reason ?? '');
  bool get _canFile => _minor > 0 && (_float || _why.length >= 2);

  void _press(String k) {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() {
      // As the Quick sale pad types: from the pence up, to 99,999.99.
      final next = switch (k) { '⌫' => _minor ~/ 10, '00' => _minor * 100, _ => _minor * 10 + int.parse(k) };
      if (next < 10000000) _minor = next;
    });
  }

  /// A keyboard on the iPad's case types the amount too, while no words are
  /// being typed.
  KeyEventResult _typed(FocusNode node, KeyEvent e) {
    if (!node.hasPrimaryFocus || e is KeyUpEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.backspace) {
      _press('⌫');
      return KeyEventResult.handled;
    }
    final c = e.character;
    if (c == null || !RegExp(r'^\d$').hasMatch(c)) return KeyEventResult.ignored;
    _press(c);
    return KeyEventResult.handled;
  }

  Future<void> _file() async {
    if (_busy || !_canFile) return;
    setState(() {
      _busy = true;
      _trouble = null;
    });
    final trouble = await widget.file(_minor, _float ? '' : _why);
    if (!mounted) return;
    if (trouble == null) return Navigator.of(context).pop(true);
    setState(() {
      _busy = false;
      _trouble = trouble;
    });
  }

  Widget _keys(BuildContext context) {
    Widget key(String k) => Expanded(
          child: Material(
            color: context.goRaised,
            borderRadius: BorderRadius.circular(Tp.radius),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('pad-$k'),
              onTap: _busy ? null : () => _press(k),
              child: SizedBox(
                height: 60,
                child: Center(
                  child: k == '⌫'
                      ? Icon(Icons.backspace_outlined, size: 24, semanticLabel: tr('Delete'))
                      : FittedBox(child: Text(k, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, fontFeatures: Tp.tabular))),
                ),
              ),
            ),
          ),
        );
    return Column(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
      for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9'], ['00', '0', '⌫']]) Row(spacing: 8, children: [for (final k in row) key(k)]),
    ]);
  }

  Widget _amount(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Container(
          height: 84,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: context.goDeep, borderRadius: BorderRadius.circular(Tp.radius), border: Border.all(color: context.goLine)),
          child: FittedBox(
            child: Text(
              moneyLong(_minor),
              key: const ValueKey('cash-amount'),
              style: TextStyle(fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: -1, color: _minor == 0 ? context.goMuted : null, fontFeatures: Tp.tabular),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(spacing: 8, children: [
          for (final q in _quick)
            Expanded(
              child: OutlinedButton(
                key: ValueKey('quick-${q ~/ 100}'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  backgroundColor: _minor == q ? chosenTint(context) : null,
                  side: BorderSide(color: _minor == q ? context.goLimeInk : context.goLine, width: 1.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius)),
                ),
                onPressed: _busy ? null : () => setState(() => _minor = q),
                child: FittedBox(fit: BoxFit.scaleDown, child: Text('$moneySymbol${q ~/ 100}')),
              ),
            ),
        ]),
        const SizedBox(height: 10),
        _keys(context),
      ]);

  void _choose(String? ready) {
    if (_busy) return;
    setState(() {
      _reason = ready;
      _other = ready == null;
    });
    if (ready != null) _pad.requestFocus();
  }

  Widget _wordsField(BuildContext context) => TextField(
        key: const ValueKey('reason-words'),
        controller: _words,
        autofocus: true,
        enabled: !_busy,
        maxLength: 120,
        textCapitalization: TextCapitalization.sentences,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _file(),
        decoration: InputDecoration(hintText: tr('In a few words'), hintStyle: TextStyle(color: context.goMuted), counterText: ''),
      );

  @override
  Widget build(BuildContext context) {
    final wide = _wide(context);
    final title = switch (widget.kind) {
      DrawerKind.paidOut => tr('Paid out of the drawer'),
      DrawerKind.paidIn => tr('Paid into the drawer'),
      _ => tr('Float'),
    };
    final why = widget.kind == DrawerKind.paidOut ? tr('What for') : tr('What it is');
    final file = _FileKey(key: const ValueKey('cash-file'), label: _float ? tr('Set float') : tr('File it'), busy: _busy, onTap: _canFile ? _file : null);

    final Widget body;
    if (_float) {
      body = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('What goes in the drawer to start the day. It replaces today\'s float.'), style: receiptLetters(context).bodyMedium?.copyWith(color: context.goMuted)),
        const SizedBox(height: 14),
        _amount(context),
        const SizedBox(height: 16),
        _Trouble(_trouble),
        file,
      ]);
    } else if (wide) {
      body = IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 24, children: [
          Expanded(child: _amount(context)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Label(why),
              const SizedBox(height: 8),
              for (final r in _ready) ...[
                _ReasonKey(key: ValueKey('reason-$r'), label: r, selected: !_other && _reason == r, onTap: () => _choose(r)),
                const SizedBox(height: 8),
              ],
              _ReasonKey(key: const ValueKey('reason-other'), label: tr('Other'), selected: _other, onTap: () => _choose(null)),
              if (_other) ...[const SizedBox(height: 8), _wordsField(context)],
              const Spacer(),
              const SizedBox(height: 16),
              _Trouble(_trouble),
              file,
            ]),
          ),
        ]),
      );
    } else {
      body = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _amount(context),
        const SizedBox(height: 16),
        _Label(why),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in _ready) ChoicePill(key: ValueKey('reason-$r'), label: r, selected: !_other && _reason == r, onTap: () => _choose(r)),
          ChoicePill(key: const ValueKey('reason-other'), label: tr('Other'), selected: _other, onTap: () => _choose(null)),
        ]),
        if (_other) ...[const SizedBox(height: 10), _wordsField(context)],
        const SizedBox(height: 16),
        _Trouble(_trouble),
        file,
      ]);
    }
    // It stays until the answer is in: put away while it files, nobody would
    // be told that it was not.
    return PopScope(
      canPop: !_busy,
      child: Focus(
        focusNode: _pad,
        autofocus: true,
        onKeyEvent: _typed,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(wide ? 24 : 16, 12, wide ? 24 : 16, wide ? 24 : 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [_Head(title), const SizedBox(height: 8), body]),
        ),
      ),
    );
  }
}

/// Wastage: the product by name, how many, and why.
class WastageSheet extends ConsumerStatefulWidget {
  const WastageSheet({super.key, required this.file});
  final Future<String?> Function(Product product, int quantity, String reason) file;

  @override
  ConsumerState<WastageSheet> createState() => _WastageSheetState();
}

class _WastageSheetState extends ConsumerState<WastageSheet> {
  final _search = TextEditingController();
  Product? _product;
  int _qty = 1;
  String? _reason;
  bool _busy = false;
  String? _trouble;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _canFile => _product != null && _reason != null;

  void _choose(String reason) {
    if (!_busy) setState(() => _reason = reason);
  }

  Future<void> _file() async {
    if (_busy || !_canFile) return;
    setState(() {
      _busy = true;
      _trouble = null;
    });
    final trouble = await widget.file(_product!, _qty, _reason!);
    if (!mounted) return;
    if (trouble == null) return Navigator.of(context).pop(true);
    setState(() {
      _busy = false;
      _trouble = trouble;
    });
  }

  List<Product> _found(TapState s) {
    final q = _search.text.trim().toLowerCase();
    // Without its number in the back office there is no stock to take it from.
    return [
      for (final p in s.products)
        if ((p.plu != null || s.demo) && p.name.toLowerCase().contains(q)) p,
    ];
  }

  /// The product's photo, or its category's colour with its first letter.
  Widget _picture(BuildContext context, TapState s, Product p) {
    final tint = Color(s.categories.where((c) => c.id == p.category).firstOrNull?.colour ?? 0xFF7D8570);
    if (p.imageUrl.isNotEmpty && s.config.go.productImages) {
      return SizedBox(width: 44, child: ProductPhoto(product: p, tint: tint, height: 44, radius: 12));
    }
    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      // Solid, so it is the same colour on a chosen line.
      decoration: BoxDecoration(color: Color.alphaBlend(tint.withValues(alpha: context.goDark ? 0.3 : 0.22), context.goCard), borderRadius: BorderRadius.circular(12)),
      child: Text(p.name.isEmpty ? '' : p.name.characters.first.toUpperCase(), textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    );
  }

  Widget _line(BuildContext context, TapState s, Product p, {VoidCallback? onTap, Widget? end, bool chosen = false}) {
    final t = receiptLetters(context);
    final category = s.categories.where((c) => c.id == p.category).firstOrNull?.name ?? '';
    return Material(
      color: chosen ? chosenTint(context) : Colors.transparent,
      borderRadius: BorderRadius.circular(Tp.radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: onTap == null ? null : ValueKey('waste-${p.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(children: [
            _picture(context, s, p),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
                if (category.isNotEmpty) Text(category, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(color: context.goMuted)),
              ]),
            ),
            ?end,
          ]),
        ),
      ),
    );
  }

  Widget _searchField(BuildContext context) => TextField(
        key: const ValueKey('waste-search'),
        controller: _search,
        onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: tr('Find a product'),
          hintStyle: TextStyle(color: context.goMuted),
          prefixIcon: const Icon(Icons.search_rounded),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          suffixIcon: _search.text.isEmpty ? null : IconButton(tooltip: tr('Clear'), icon: const Icon(Icons.close_rounded), onPressed: () => setState(_search.clear)),
        ),
      );

  Widget _list(BuildContext context, TapState s) {
    final found = _found(s);
    if (found.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(tr('No product like that'), textAlign: TextAlign.center, style: receiptLetters(context).bodyLarge?.copyWith(color: context.goMuted)),
      );
    }
    return ListView.builder(
      key: const ValueKey('waste-list'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: found.length,
      itemBuilder: (context, i) => _line(
        context,
        s,
        found[i],
        chosen: found[i].id == _product?.id,
        onTap: _busy ? null : () => setState(() => _product = found[i]),
      ),
    );
  }

  Widget _howMany(BuildContext context) {
    Widget step(IconData icon, String words, VoidCallback? onTap, String key) => IconButton.filled(
          key: ValueKey(key),
          tooltip: words,
          style: IconButton.styleFrom(
            backgroundColor: context.goRaised,
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            disabledBackgroundColor: context.goDisabledFill,
            disabledForegroundColor: context.goDisabledInk,
            minimumSize: const Size(56, 52),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Tp.radius)),
          ),
          onPressed: _busy ? null : onTap,
          icon: Icon(icon),
        );
    return Row(children: [
      Expanded(child: _Label(tr('How many'))),
      step(Icons.remove_rounded, tr('One fewer'), _qty > 1 ? () => setState(() => _qty--) : null, 'waste-fewer'),
      SizedBox(
        width: 64,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('$_qty', key: const ValueKey('waste-qty'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, fontFeatures: Tp.tabular)),
        ),
      ),
      step(Icons.add_rounded, tr('One more'), _qty < 999 ? () => setState(() => _qty++) : null, 'waste-more'),
    ]);
  }

  static List<String> get _reasons => [tr('Spilled'), tr('Dropped'), tr('Sent back'), tr('Out of date'), tr('Staff drink'), tr('Other')];

  @override
  Widget build(BuildContext context) => PopScope(canPop: !_busy, child: _sheet(context));

  Widget _sheet(BuildContext context) {
    final s = ref.watch(tapProvider);
    final wide = _wide(context);
    final p = _product;
    final file = _FileKey(key: const ValueKey('waste-file'), label: tr('Write it off'), busy: _busy, onTap: _canFile ? _file : null);
    final nothing = Container(
      constraints: const BoxConstraints(minHeight: 72),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(Tp.radius), border: Border.all(color: context.goLine)),
      child: Text(tr('Choose what was wasted'), style: receiptLetters(context).bodyLarge?.copyWith(color: context.goMuted)),
    );
    Widget chosen({Widget? end}) => p == null
        ? nothing
        : Container(
            constraints: const BoxConstraints(minHeight: 72),
            alignment: Alignment.center,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(Tp.radius), border: Border.all(color: context.goLine)),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: _line(context, s, p, end: end),
          );

    if (wide) {
      final reasons = _reasons;
      Widget reason(String r) => Expanded(
            child: _ReasonKey(key: ValueKey('reason-$r'), label: r, selected: _reason == r, onTap: () => _choose(r)),
          );
      return SizedBox(
        height: 600,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _Head(tr('Wastage')),
            const SizedBox(height: 8),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 24, children: [
                Expanded(child: Column(children: [_searchField(context), const SizedBox(height: 8), Expanded(child: _list(context, s))])),
                Expanded(
                  child: LayoutBuilder(
                    // As tall as the list beside it, and scrolling when the
                    // keyboard is up or the letters are large.
                    builder: (context, box) => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: box.maxHeight),
                        child: IntrinsicHeight(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            chosen(),
                            const SizedBox(height: 20),
                            _howMany(context),
                            const SizedBox(height: 20),
                            _Label(tr('Why')),
                            const SizedBox(height: 8),
                            for (var i = 0; i < reasons.length; i += 2) ...[
                              Row(spacing: 8, children: [reason(reasons[i]), reason(reasons[i + 1])]),
                              const SizedBox(height: 8),
                            ],
                            const Spacer(),
                            const SizedBox(height: 8),
                            _Trouble(_trouble),
                            file,
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      );
    }

    const side = EdgeInsets.fromLTRB(16, 12, 16, 16);
    if (p == null) {
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.86,
        child: Padding(
          padding: side.copyWith(bottom: 0),
          child: LayoutBuilder(
            // A phone on its side with the keyboard up has room for the search
            // and the list alone.
            builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (box.maxHeight > 240) ...[_Head(tr('Wastage')), const SizedBox(height: 8)],
              _searchField(context),
              const SizedBox(height: 8),
              Expanded(child: _list(context, s)),
            ]),
          ),
        ),
      );
    }
    return SingleChildScrollView(
      padding: side,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Head(tr('Wastage')),
        const SizedBox(height: 8),
        chosen(
          end: TextButton(
            style: TextButton.styleFrom(foregroundColor: context.goLimeInk, minimumSize: const Size(48, 48)),
            onPressed: _busy ? null : () => setState(() => _product = null),
            child: Text(tr('Change')),
          ),
        ),
        const SizedBox(height: 16),
        _howMany(context),
        const SizedBox(height: 16),
        _Label(tr('Why')),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in _reasons) ChoicePill(key: ValueKey('reason-$r'), label: r, selected: _reason == r, onTap: () => _choose(r)),
        ]),
        const SizedBox(height: 16),
        _Trouble(_trouble),
        file,
      ]),
    );
  }
}
