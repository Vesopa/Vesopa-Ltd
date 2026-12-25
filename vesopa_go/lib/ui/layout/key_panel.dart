/// The chosen key, in the library's place: its name, what it does, its
/// colours, its size, and where it goes.
library;

import 'package:flutter/material.dart';

import '../../data/screen_set.dart';
import '../theme.dart';
import 'draft.dart';
import 'key_face.dart';
import 'library.dart' show KindMark;
import '../programmed_grid.dart' show functionIcons;
import 'package:vesopa_go/l10n/tr.dart';

/// The house colours a key can wear, after none.
const layoutSwatches = [0xFFA5C715, 0xFF4BA3F5, 0xFFF5B301, 0xFFA435B0, 0xFF3FBBD6, 0xFF2E9E5B, 0xFFF4633A, 0xFFE8412C, 0xFF6B6B6A];

String hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

class KeyPanel extends StatefulWidget {
  const KeyPanel({super.key, required this.draft, required this.layoutKey, required this.names, required this.hasPhoto, required this.onClose, required this.onChange, required this.onMove, required this.onDuplicate, required this.onRemove, required this.onRefused});

  final LayoutDraft draft;
  final LayoutKey layoutKey;
  final KeyNames names;

  /// The key wears a picture: its own, or its product's.
  final bool hasPhoto;
  final VoidCallback onClose;

  /// Opens the library to choose what the key does instead.
  final VoidCallback onChange;
  final VoidCallback onMove;
  final VoidCallback onDuplicate;
  final VoidCallback onRemove;
  final VoidCallback onRefused;

  @override
  State<KeyPanel> createState() => _KeyPanelState();
}

class _KeyPanelState extends State<KeyPanel> {
  late final _name = TextEditingController(text: widget.layoutKey.button.label ?? '');

  LayoutKey get _k => widget.layoutKey;
  ScreenButton get _b => widget.layoutKey.button;

  @override
  void didUpdateWidget(KeyPanel old) {
    super.didUpdateWidget(old);
    // Undo, or a new job for the key, changed the name from outside.
    final label = _b.label ?? '';
    if (label != _name.text.trim()) _name.text = label;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _set(Map<String, dynamic> fields, {Object? part}) => widget.draft.change(_k.id, fields, part: part);

  void _span(int rows, int cols) {
    if (!widget.draft.resize(_k.id, _k.rowSpan + rows, _k.colSpan + cols)) widget.onRefused();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final blank = _k.isBlank;
    final kind = KeyKind.from(_b.kind);
    final real = widget.names.real(_b);
    final tillOnly = widget.names.tillOnly(_b);
    final wrong = widget.names.wrong(_b);
    final pay = _b.functionKey == 'pay';
    final icon = _b.kind == ScreenButtonKind.function ? functionIcons[_b.functionKey] : null;
    final quiet = t.bodyMedium?.copyWith(letterSpacing: 0, color: context.goMuted);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
        child: Row(children: [
          Expanded(
            child: Text(widget.names.of(_b), maxLines: 1, textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3), overflow: TextOverflow.ellipsis, style: t.titleLarge?.copyWith(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 0)),
          ),
          IconButton(key: const ValueKey('key-close'), tooltip: tr('Close'), onPressed: widget.onClose, icon: const Icon(Icons.close_rounded)),
        ]),
      ),
      Expanded(
        child: ListView(
          key: const ValueKey('key-panel'),
          // Room for the name's own label, which sits on the field's edge.
          padding: EdgeInsets.fromLTRB(16, MediaQuery.textScalerOf(context).scale(10), 16, 20 + MediaQuery.paddingOf(context).bottom),
          children: [
            if (blank) ...[
              Text(tr('A space kept free. Nothing shows here on the sale screen.'), style: quiet),
              const SizedBox(height: 14),
              OutlinedButton(onPressed: widget.onChange, child: Text(tr('Choose what goes here'))),
            ] else ...[
              TextField(
                key: const ValueKey('key-name'),
                controller: _name,
                maxLength: 40,
                textInputAction: TextInputAction.done,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (v) => _set({'label': v.trim().isEmpty ? null : v.trim()}, part: 'name-${_k.id}'),
                onEditingComplete: () {
                  widget.draft.endPart();
                  FocusScope.of(context).unfocus();
                },
                decoration: InputDecoration(
                  labelText: tr('Name on the key'),
                  hintText: real ?? tr('Name'),
                  hintStyle: TextStyle(color: context.goMuted, letterSpacing: 0),
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                  counterText: '',
                  contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                  fillColor: context.goDark ? context.goRaised : context.goDeep,
                ),
              ),
              _head(context, tr('What it does')),
              Row(children: [
                if (kind != null)
                  KindMark(kind: kind, icon: icon)
                else
                  SizedBox.square(dimension: 40, child: Icon(Icons.desktop_windows_rounded, color: context.goMuted)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(real ?? kind?.one ?? widget.names.of(_b), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyLarge?.copyWith(fontSize: 15, height: 1.2, letterSpacing: 0, fontWeight: FontWeight.w600)),
                    Text(wrong ?? (tillOnly ? tr('Till only') : kind!.one),
                        style: quiet?.copyWith(fontSize: 13, color: wrong != null ? (context.goDark ? Tp.amber : const Color(0xFF8A6100)) : null)),
                  ]),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const ValueKey('key-change'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    foregroundColor: Theme.of(context).colorScheme.onSurface,
                    textStyle: t.labelLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 0, decoration: TextDecoration.underline),
                  ),
                  onPressed: widget.onChange,
                  child: Text(tr('Change')),
                ),
              ]),
              if (tillOnly) ...[
                const SizedBox(height: 8),
                Text(tr('The Windows till shows this key. iPads and phones leave it out.'), style: quiet),
              ],
              _head(context, tr('Colour')),
              if (pay) Text(tr('Pay always wears this device\'s own colour.'), style: quiet) else _colours(context),
              if (widget.hasPhoto) ...[
                _head(context, tr('Picture')),
                _choices(context, [
                  (tr('Picture only'), !_b.showLabel, () => _set({'showLabel': null})),
                  (tr('With the name'), _b.showLabel, () => _set({'showLabel': true})),
                ]),
              ] else if (!pay) ...[
                _head(context, tr('Letters')),
                _choices(context, [
                  (tr('Auto'), _b.ink == null, () => _set({'ink': null})),
                  (tr('White'), _b.ink != null && _b.ink!.computeLuminance() > 0.9, () => _set({'ink': '#ffffff'})),
                  (tr('Black'), _b.ink != null && _b.ink!.computeLuminance() < 0.02, () => _set({'ink': '#111111'})),
                ]),
              ],
            ],
            _head(context, tr('Size')),
            Row(children: [
              Expanded(child: _steps(context, tr('{0} wide', [_k.colSpan]), less: (tr('Narrower'), _k.colSpan > 1 ? () => _span(0, -1) : null), more: (tr('Wider'), () => _span(0, 1)))),
              const SizedBox(width: 10),
              Expanded(child: _steps(context, tr('{0} tall', [_k.rowSpan]), less: (tr('Shorter'), _k.rowSpan > 1 ? () => _span(-1, 0) : null), more: (tr('Taller'), () => _span(1, 0)))),
            ]),
            const SizedBox(height: 18),
            Divider(height: 1, color: context.goLine),
            const SizedBox(height: 6),
            _does(context, 'key-move', Icons.open_with_rounded, tr('Move'), widget.onMove),
            if (!blank) _does(context, 'key-duplicate', Icons.copy_rounded, tr('Duplicate'), widget.onDuplicate),
            _does(context, 'key-remove', Icons.delete_outline_rounded, tr('Remove'), widget.onRemove,
                ink: Color.lerp(Tp.danger, context.goDark ? Colors.white : Colors.black, context.goDark ? 0.25 : 0.18)),
          ],
        ),
      ),
    ]);
  }

  Widget _head(BuildContext context, String words) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(words, style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0, color: context.goMuted)),
      );

  Widget _colours(BuildContext context) {
    final house = {for (final c in layoutSwatches) hexOf(Color(c))};
    // The colours this screen already uses, so a new key can match.
    final used = {
      for (final k in widget.draft.keys)
        if (k.button.fill case final f?) hexOf(f),
    }.difference(house);
    final now = _b.fill == null ? null : hexOf(_b.fill!);
    // Pulled out to the panel's edge: each swatch has room around it.
    return LayoutBuilder(builder: (context, box) {
      final across = (box.maxWidth / 48).floor().clamp(4, 12);
      final cell = box.maxWidth / across;
      return Wrap(children: [
        for (final hex in <String?>[null, ...house, ...used])
          Semantics(
            button: true,
            selected: now == hex,
            label: hex == null ? tr('No colour') : tr('Colour {0}', [hex]),
            child: InkResponse(
              key: ValueKey('swatch-${hex ?? 'none'}'),
              radius: 24,
              onTap: () => _set({'fill': hex}),
              child: SizedBox(
                width: cell,
                height: 48,
                child: Center(
                  child: Container(
                    width: 38,
                    height: 38,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: now == hex ? Theme.of(context).colorScheme.onSurface : Colors.transparent, width: 2.5),
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: hex == null ? context.goCard : Color(0xFF000000 | int.parse(hex.substring(1), radix: 16)),
                        border: Border.all(color: context.goDark ? Colors.white24 : Colors.black12),
                      ),
                      child: hex == null ? Icon(Icons.format_color_reset_rounded, size: 16, color: context.goMuted) : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]);
    });
  }

  /// A few choices side by side, the chosen one lifted.
  Widget _choices(BuildContext context, List<(String, bool, VoidCallback)> options) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: context.goDark ? context.goDeep : context.goRaised, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          for (final (words, on, tap) in options)
            Expanded(
              child: Semantics(
                button: true,
                selected: on,
                child: Material(
                  color: on ? (context.goDark ? const Color(0xFF3A3A35) : Colors.white) : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: tap,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      child: Text(words,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: on ? Theme.of(context).colorScheme.onSurface : context.goMuted)),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );

  Widget _steps(BuildContext context, String words, {required (String, VoidCallback?) less, required (String, VoidCallback?) more}) => Container(
        decoration: BoxDecoration(color: context.goDark ? context.goRaised : context.goDeep, borderRadius: BorderRadius.circular(14), border: Border.all(color: context.goLine)),
        child: Row(children: [
          SizedBox(width: 44, height: 48, child: IconButton(padding: EdgeInsets.zero, tooltip: less.$1, onPressed: less.$2, icon: const Icon(Icons.remove_rounded, size: 20))),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(words, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, fontFeatures: Tp.tabular)),
            ),
          ),
          SizedBox(width: 44, height: 48, child: IconButton(padding: EdgeInsets.zero, tooltip: more.$1, onPressed: more.$2, icon: const Icon(Icons.add_rounded, size: 20))),
        ]),
      );

  Widget _does(BuildContext context, String id, IconData icon, String words, VoidCallback onTap, {Color? ink}) => InkWell(
        key: ValueKey(id),
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Row(children: [
              Icon(icon, size: 22, color: ink ?? context.goMuted),
              const SizedBox(width: 14),
              Expanded(child: Text(words, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ink))),
            ]),
          ),
        ),
      );
}
