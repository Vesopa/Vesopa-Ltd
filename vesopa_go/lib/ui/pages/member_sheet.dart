/// Whose card is it? Read it (card_read_sheet.dart), say whose it is or what is
/// on it (card_found.dart), and put a member on the sale: their standing
/// discount applies at once and the sale earns them points, by the till's own
/// rules.
///
/// One page for a member on a bill, "Check a member's card" and "Check a gift
/// card's balance": membership, loyalty and gift cards all work in each, so
/// nobody has to know which kind they are holding first.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../counter/data/lite_state.dart' show currentSaleProvider;
import '../../data/api.dart';
import '../../data/connection.dart';
import '../../data/models.dart';
import '../../data/session.dart';
import '../../nfc/card_read_sheet.dart';
import '../../reader/vesopa_reader.dart';
import 'card_found.dart';
import 'card_names.dart';
import 'package:vesopa_go/l10n/tr.dart';

class MemberSheet extends ConsumerStatefulWidget {
  const MemberSheet({super.key, this.billId, this.gift = false});

  /// The bill to put them on; the counter's own sale when null.
  final String? billId;

  /// Opened for a gift card: that is looked for first.
  final bool gift;

  /// Opens the page; true once a member is on the sale.
  static Future<bool?> open(BuildContext context, {String? billId, bool gift = false}) =>
      Navigator.of(context).push<bool>(MaterialPageRoute<bool>(fullscreenDialog: true, builder: (_) => MemberSheet(billId: billId, gift: gift)));

  @override
  ConsumerState<MemberSheet> createState() => _MemberSheetState();
}

enum _At { reading, looking, member, ended, giftCard, unknown, notAsked }

class _MemberSheetState extends ConsumerState<MemberSheet> {
  _At _at = _At.reading;
  bool _typing = false;
  String _code = '';
  String _why = '';
  Member? _member;
  Map<String, dynamic> _card = const {};

  /// What linking a card on the found page came to, and whether it worked.
  /// Said on the page: a message over the foot of it would cover the buttons.
  String? _note;
  bool _linked = false;

  // Vesopa Reader (owner, 2026-12-08: "Vesopa Reader modes"): a tap names the member when the
  // card is linked; an unlinked card can be linked to the member found next.
  String? _unlinkedJob;

  /// What the reader made of a tap: words for the page, and whether it goes
  /// on listening.
  Future<ReaderNote> _identified(ReaderResult res) async {
    if (res.isPhoneTap) {
      return (words: tr('That was a phone: its ID changes on every tap. Scan the code in their app instead.'), again: true);
    }
    if (res.outcome == 'ok' && res.holderKind == 'member' && res.holderId != null) {
      unawaited(_look(res.holderId!));
      return (words: null, again: false);
    }
    if (res.outcome == 'refused') {
      return (words: tr('This card is {0}. Find them by number, name or code.', [res.reason ?? tr('blocked')]), again: true);
    }
    _unlinkedJob = res.jobId;
    return (words: tr('This card is not linked to a member yet. Find them, then link it.'), again: false);
  }

  Future<void> _linkTapped(Member m) async {
    final reader = VesopaReaders.current;
    final job = _unlinkedJob;
    if (reader == null || job == null) return;
    final api = ref.read(apiProvider);
    try {
      await api.linkReaderCard(reader.id, job, holderId: m.id);
    } on TapApiError catch (e) {
      if (e.status != 409 || !mounted) {
        if (mounted) setState(() => _note = e.message);
        return;
      }
      final move = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('Move this card?')),
          content: Text(tr('This card belongs to someone else. Move it to {0}?', [m.name])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('No'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Move it here'))),
          ],
        ),
      );
      if (move != true) return;
      try {
        await api.linkReaderCard(reader.id, job, holderId: m.id, move: true);
      } on TapApiError catch (e2) {
        if (mounted) setState(() => _note = e2.message);
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _unlinkedJob = null;
      _note = tr('Card linked to {0}', [m.name]);
      _linked = true;
    });
  }

  /// Null when the back office answers that there is no such card.
  static Future<T?> _orNone<T>(Future<T> asked) async {
    try {
      return await asked;
    } on TapApiError catch (e) {
      if (e.status == 404 || e.status == 400) return null;
      rethrow;
    }
  }

  Future<Member?> _memberOf(String code) async => ref.read(tapProvider).demo
      ? Member(id: 'demo-9', name: 'Jo Member', number: code, cardNumber: code, pointsBalance: 120, discountType: 'percent', discountValue: 10, earns: true, pointsPerPound: 1)
      : await _orNone(ref.read(apiProvider).member(code));

  Future<Map<String, dynamic>?> _giftOf(String code) async => ref.read(tapProvider).demo
      ? {'code': code, 'balance_minor': 2500, 'available_minor': 2500, 'redeemable': true}
      : await _orNone(ref.read(apiProvider).giftCard(code));

  Future<void> _look(String code) async {
    final n = code.trim();
    if (n.isEmpty) return;
    setState(() {
      _code = n;
      _note = null;
      _linked = false;
      _at = _At.looking;
    });
    try {
      final Member? m;
      Map<String, dynamic>? card;
      if (widget.gift) {
        card = await _giftOf(n);
        m = card == null ? await _memberOf(n) : null;
      } else {
        m = await _memberOf(n);
        card = m == null ? await _giftOf(n) : null;
      }
      if (!mounted) return;
      unawaited(HapticFeedback.mediumImpact());
      setState(() {
        _member = m;
        _card = card ?? const {};
        _at = m != null ? (m.endedOn(DateTime.now()) ? _At.ended : _At.member) : (card != null ? _At.giftCard : _At.unknown);
      });
    } on TapApiError catch (e) {
      if (mounted) {
        setState(() {
          _why = e.message;
          _at = _At.notAsked;
        });
      }
    }
  }

  void _readAgain({bool typing = false}) => setState(() {
        _typing = typing;
        _note = null;
        _at = _At.reading;
      });

  Future<void> _byName() async {
    final code = await findByName(context);
    if (code != null && mounted) await _look(code);
  }

  /// The sale as it would be with them on it: what it earns them, by the
  /// till's own rule (points on what is left after the discount).
  int _earns(Member m) {
    final id = widget.billId ?? ref.read(currentSaleProvider);
    final bill = id == null ? null : ref.read(tapProvider).bills[id];
    if (bill == null) return 0;
    final with_ = bill.copyWith(member: m);
    return m.pointsFor(with_.totalMinor - with_.serviceMinor);
  }

  void _add(Member m) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final id = widget.billId ?? ref.read(currentSaleProvider.notifier).ensure();
    if (!ref.read(tapProvider).bills.containsKey(id)) return Navigator.pop(context);
    ref.read(tapProvider.notifier).setMember(id, m);
    Navigator.pop(context, true);
    messenger?.showSnackBar(SnackBar(content: Text(tr('{0} is on the sale', [m.name]))));
  }

  @override
  Widget build(BuildContext context) {
    whenBack(ref, () {
      if (_at == _At.notAsked) unawaited(_look(_code));
    });
    final ways = CardWays(again: _readAgain, byName: widget.gift ? null : () => unawaited(_byName()), byNumber: () => _readAgain(typing: true));
    final m = _member;
    return switch (_at) {
      _At.reading => CardReadView(
          title: widget.gift ? tr('Which gift card is it?') : tr('Whose card is it?'),
          scanTitle: widget.gift ? tr('Which gift card is it?') : null,
          about: tr('Membership, loyalty and gift cards all work here.'),
          numberLabel: widget.gift ? tr('Gift card number') : null,
          startTyping: _typing,
          names: !widget.gift,
          join: !widget.gift,
          note: _unlinkedJob == null ? null : tr('This card is not linked to a member yet. Find them, then link it.'),
          identify: widget.gift ? null : 'member',
          onIdentified: _identified,
          onRead: (code) => unawaited(_look(code)),
          onClose: () => Navigator.pop(context),
        ),
      _At.looking => const CardLooking(),
      _At.member => MemberFound(
          member: m!,
          earns: _earns(m),
          note: _note,
          noteGood: _linked,
          onAdd: () => _add(m),
          onNot: _readAgain,
          linkWords: tr('Link the tapped card to {0}', [m.name]),
          onLink: _unlinkedJob == null ? null : () => unawaited(_linkTapped(m)),
        ),
      _At.ended => MembershipEnded(member: m!, ways: ways),
      _At.giftCard => GiftCardFound(card: _card, onDone: () => Navigator.pop(context), onAnother: _readAgain),
      _At.unknown => CardUnknown(code: _code, gift: widget.gift, ways: ways),
      _At.notAsked => CardNotAsked(why: _why, onRetry: () => unawaited(_look(_code)), onAnother: _readAgain),
    };
  }
}

/// A voucher code, checked by the back office against this bill.
Future<void> askVoucher(BuildContext context, WidgetRef ref, Bill bill) async {
  final ctl = TextEditingController();
  final code = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('Voucher')),
      content: TextField(controller: ctl, textCapitalization: TextCapitalization.characters, autofocus: true, decoration: InputDecoration(labelText: tr('Voucher code'))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim().toUpperCase()), child: Text(tr('Check'))),
      ],
    ),
  );
  if (code == null || code.isEmpty || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  if (ref.read(tapProvider).demo) {
    ref.read(tapProvider.notifier).setVoucher(bill.id, code, 500);
    messenger.showSnackBar(SnackBar(content: Text(tr('Demo voucher: £5.00 off'))));
    return;
  }
  try {
    final r = await ref.read(apiProvider).checkVoucher(code, bill.subtotalMinor);
    if (r['valid'] != true) {
      final why = (r['reasons'] as List? ?? const []).join(', ');
      messenger.showSnackBar(SnackBar(content: Text(why.isEmpty ? tr('That voucher cannot be used.') : why)));
      return;
    }
    final off = (r['discount_minor'] as num?)?.toInt() ?? 0;
    ref.read(tapProvider.notifier).setVoucher(bill.id, code, off);
    messenger.showSnackBar(SnackBar(content: Text(tr('{0} off with {1}', [money(off), code]))));
  } on TapApiError catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}
