// A small live picture of a venue's screen, drawn from the same words the back
// office sends to the Echos and TVs (GET /till/play/alexa, `screens`): the
// orders in the kitchen, the customer's bill or the numbers to collect, the
// song. Near-black in Day as in Night: it is a picture of a screen.

import 'package:flutter/material.dart';

import '../theme.dart';
import 'play_bits.dart';
import 'package:vesopa_go/l10n/tr.dart';

const _lime = Color(0xFFC6E24A); // Vesopa's lime, as an Echo's screen shows it
const _white = Color(0xFFF5F5F0);
const _grey = Color(0xFFB8B8AE);
const _box = Color(0xFF272723);

Color _colour(Object? hex, Color other) {
  final v = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch('${hex ?? ''}')?.group(1);
  return v == null ? other : Color(0xFF000000 | int.parse(v, radix: 16));
}

/// What a screen shows when it is not one of the venue's three.
const screenOff = 'off', screenOther = 'other', screenNew = 'new';

class ScreenPicture extends StatelessWidget {
  const ScreenPicture({super.key, required this.role, required this.screen, required this.width});

  /// 'kitchen', 'customer', 'nowplaying', or [screenOff], [screenOther] (it
  /// shows Vesopa, put there by another device), [screenNew] (nothing chosen).
  final String role;
  final Map<String, dynamic> screen;
  final double width;

  static const _size = Size(320, 180);

  /// The picture in words, for a screen reader.
  static String words(String role, Map<String, dynamic> s) {
    final bill = s['bill'];
    if (role == 'customer' && bill is Map) return '${tr('${bill['label'] ?? 'Total'}')} ${bill['total'] ?? ''}';
    if (role == 'customer' && (s['ready'] as List? ?? const []).isNotEmpty) return '${tr('Please collect')} ${(s['ready'] as List).join(', ')}';
    if (role == 'kitchen' && s['cards'] is List) return _waiting(s) == 0 ? tr('No orders waiting') : tr('Orders waiting: {0}', [_waiting(s)]);
    return switch (role) {
      'kitchen' || 'nowplaying' => '${s['line1'] ?? ''}',
      _ => '',
    };
  }

  static int _waiting(Map<String, dynamic> s) => (s['waiting'] as num?)?.toInt() ?? (s['cards'] as List? ?? const []).length;

  @override
  Widget build(BuildContext context) {
    final label = words(role, screen);
    return Semantics(
      image: label.isNotEmpty,
      label: label.isEmpty ? null : label,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        height: width * _size.height / _size.width,
        // The hairline keeps its edge on Night's ground.
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: context.goDark ? const Color(0xFF3D3D38) : Colors.transparent)),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ColoredBox(
              color: Tp.ink,
              // A picture: large letters are for the words beside it.
              child: MediaQuery.withNoTextScaling(
                child: FittedBox(
                  child: SizedBox.fromSize(
                    size: _size,
                    child: DefaultTextStyle.merge(style: const TextStyle(color: _white, height: 1.2, fontWeight: FontWeight.w700), child: _body(context)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final look = screen['look'];
    final accent = _colour(look is Map ? look['accent'] : null, _lime);
    final cards = playList(screen['cards']);
    final bill = screen['bill'];
    final ready = [for (final n in screen['ready'] as List? ?? const []) '$n'];
    final making = [for (final n in screen['making'] as List? ?? const []) '$n'];
    if (role == 'kitchen' && cards.isNotEmpty) return _kitchen(cards, accent);
    if (role == 'kitchen' && (screen['cards'] is List || screen.isEmpty)) return _middle(Icons.check_circle_rounded, tr('No orders waiting'), accent);
    if (role == 'customer' && bill is Map) return _bill(bill, accent);
    if (role == 'customer' && (ready.isNotEmpty || making.isNotEmpty)) return _collect(ready, making, accent);
    if (role == 'customer' && (screen['ready'] is List || screen.isEmpty)) return _middle(Icons.storefront_rounded, tr('Welcome'), accent, '${screen['venue'] ?? ''}');
    if (role == 'nowplaying' && '${screen['image'] ?? ''}'.isNotEmpty) return _song(accent);
    return switch (role) {
      screenOff => _middle(Icons.cast_rounded, '', _grey),
      screenNew => _middle(Icons.touch_app_rounded, tr('Choose'), accent),
      screenOther => _middle(Icons.cast_connected_rounded, tr('On now'), accent),
      'nowplaying' when screen.isEmpty => _middle(Icons.music_note_rounded, tr('Nothing playing'), accent),
      _ => _plain(accent),
    };
  }

  Widget _middle(IconData icon, String title, Color accent, [String about = '']) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 52, color: accent),
          if (title.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
          ],
          if (about.isNotEmpty) Text(about, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, color: _grey)),
        ]),
      );

  /// A title and two lines: all an older back office sends.
  Widget _plain(Color accent) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${screen['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17, color: accent)),
          const SizedBox(height: 10),
          Text('${screen['line1'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Expanded(child: Text('${screen['line2'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, color: _grey))),
        ]),
      );

  Widget _kitchen(List<Map<String, dynamic>> cards, Color accent) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Orders · {0} live', [_waiting(screen)]), style: TextStyle(fontSize: 15, color: accent)),
          const SizedBox(height: 9),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, c) in cards.take(3).indexed) ...[
                if (i > 0) const SizedBox(width: 7),
                Expanded(child: _order(c, accent)),
              ],
            ]),
          ),
        ]),
      );

  Widget _order(Map<String, dynamic> c, Color accent) {
    final colour = _colour(c['colour'], accent);
    final items = '${c['items'] ?? ''}'.split(', ').where((x) => x.isNotEmpty).toList();
    final where = '${c['where'] ?? ''}';
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        decoration: BoxDecoration(color: _box, border: Border(top: BorderSide(color: colour, width: 5))),
        padding: const EdgeInsets.fromLTRB(9, 5, 6, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FittedBox(fit: BoxFit.scaleDown, child: Text('${c['badge']}', style: TextStyle(fontSize: 25, color: colour, fontWeight: FontWeight.w800))),
          if (where.isNotEmpty) Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 3),
          for (final l in items.take(where.isEmpty ? 3 : 2)) Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
        ]),
      ),
    );
  }

  Widget _bill(Map<dynamic, dynamic> bill, Color accent) {
    final paid = bill['paid'] == true;
    final lines = playList(bill['lines']).where((l) => l['more'] != true).toList();
    final last = lines.length > 4 ? lines.sublist(lines.length - 4) : lines;
    final change = '${bill['change'] ?? ''}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(paid ? tr('Thank you') : tr('Your order'), style: TextStyle(fontSize: 15, color: accent)),
        Expanded(
          child: Row(children: [
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (final l in last)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      Expanded(child: Text('${l['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16))),
                      const SizedBox(width: 6),
                      Text('${l['price'] ?? ''}', style: const TextStyle(fontSize: 16)),
                    ]),
                  ),
              ]),
            ),
            const SizedBox(width: 16),
            Container(
              width: 112,
              height: 100,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: paid ? accent : _box, borderRadius: BorderRadius.circular(12)),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(tr('${bill['label'] ?? 'Total'}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: paid ? Tp.ink : _grey)),
                FittedBox(fit: BoxFit.scaleDown, child: Text('${bill['total'] ?? ''}', style: TextStyle(fontSize: 28, color: paid ? Tp.ink : accent, fontWeight: FontWeight.w800))),
                if (paid && change.isNotEmpty) FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Change {0}', [change]), style: const TextStyle(fontSize: 13, color: Tp.ink))),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _collect(List<String> ready, List<String> making, Color accent) {
    Widget numbers(List<String> all, double size, Color colour) => Align(
          alignment: Alignment.topLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topLeft,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (var i = 0; i < all.length && i < 6; i += all.length > 2 ? 2 : 1)
                Text(all.skip(i).take(all.length > 2 ? 2 : 1).join('  '), style: TextStyle(fontSize: size, height: 1.12, color: colour, fontWeight: FontWeight.w800)),
            ]),
          ),
        );
    Widget column(String title, List<String> all, double size, Color colour) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: colour)),
          const SizedBox(height: 6),
          Expanded(child: numbers(all, size, colour)),
        ]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 13, 14, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(flex: 9, child: column(tr('Please collect'), ready, 54, accent)),
        const SizedBox(width: 12),
        Expanded(flex: 6, child: column(tr('Being made'), making, 32, _white)),
      ]),
    );
  }

  Widget _song(Color accent) => Padding(
        padding: const EdgeInsets.all(18),
        child: Row(children: [
          playArt('${screen['image']}', 124, corner: 8),
          const SizedBox(width: 16),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(screen['playing'] == false ? tr('Paused') : tr('Now playing'), style: TextStyle(fontSize: 15, color: accent)),
              const SizedBox(height: 6),
              Text('${screen['line1'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, height: 1.1)),
              const SizedBox(height: 4),
              Text('${screen['line2'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, color: _grey)),
            ]),
          ),
        ]),
      );
}
