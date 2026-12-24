import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/commerce.dart';
import 'widgets/on_screen_keyboard.dart';
import 'widgets/pos_text_field.dart';
import 'widgets/scheme_picker.dart';
import 'package:vesopa_epos/l10n/tr.dart';

String _money(int minor) =>
    NumberFormat.currency(locale: 'en_GB', symbol: '£').format(minor / 100);

/// Who the card is for, and how much of it another open bill is holding.
String? _giftCardSubtitle(GiftCard card, int heldElsewhere) {
  final parts = [
    if ((card.recipientName ?? '').isNotEmpty) card.recipientName!,
    if (heldElsewhere > 0)
      tr('{0} of {1} is on another bill', [_money(heldElsewhere), _money(card.balanceMinor)]),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// What a redemption dialog agreed to take.
class RedemptionResult {
  const RedemptionResult({
    required this.amountMinor,
    required this.reference,
    this.customer,
    this.points = 0,
  });

  final int amountMinor;
  final String reference;
  final LoyaltyCustomer? customer;

  /// Points spent, to five decimals (a fractional redemption clears an exact
  /// price). Zero when the customer was only attached to earn.
  final double points;
}

/// Redeem a gift card.
///
/// The card is looked up before anything is taken, so a clerk finds out the
/// balance is short *before* telling the customer their card covers it. This
/// is a check, not a reservation: pressing Take holds the money on the card
/// (see PaymentPage._takeGiftCard), and the server can still refuse then.
Future<RedemptionResult?> showGiftCardDialog(
  BuildContext context, {
  required CommerceRepository commerce,
  required int outstandingMinor,
  String? initialCode,
}) =>
    showDialog<RedemptionResult>(
      context: context,
      builder: (_) => _GiftCardDialog(
        commerce: commerce,
        outstandingMinor: outstandingMinor,
        initialCode: initialCode,
      ),
    );

/// A gift card scanned on the sale screen, waiting for the bill to be paid
/// (2026-10-26). The Gift Card key opens with it filled in and already looked
/// up, so the clerk only presses Take.
final pendingGiftCode = ValueNotifier<String?>(null);

/// The open Gift Card dialog, waiting for a card to be swiped or scanned.
///
/// The till's card reader is heard by the shell's swipe listener, not by the
/// focused text field, so a gift card swiped into this dialog went to the
/// general card handler instead: it showed the balance ("take the payment and
/// choose Gift Card") and the dialog stayed empty with Take greyed out
/// (Pontardawe, 2026-12-02). While the dialog is open it takes the swipe first,
/// as the manager approval and the staff sheet do.
class GiftCardCapture {
  GiftCardCapture._();

  static void Function(String code)? _sink;

  /// Hand [code] to the open Gift Card dialog. False when none is open.
  static bool offer(String code) {
    final sink = _sink;
    if (sink == null) return false;
    sink(code);
    return true;
  }
}

class _GiftCardDialog extends StatefulWidget {
  const _GiftCardDialog({
    required this.commerce,
    required this.outstandingMinor,
    this.initialCode,
  });

  final CommerceRepository commerce;
  final int outstandingMinor;
  final String? initialCode;

  @override
  State<_GiftCardDialog> createState() => _GiftCardDialogState();
}

class _GiftCardDialogState extends State<_GiftCardDialog> {
  final _code = TextEditingController();
  GiftCard? _card;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    GiftCardCapture._sink = _swiped;
    final given = widget.initialCode?.trim() ?? '';
    if (given.isNotEmpty) {
      _code.text = given;
      WidgetsBinding.instance.addPostFrameCallback((_) => _lookup());
    }
  }

  @override
  void dispose() {
    if (GiftCardCapture._sink == _swiped) GiftCardCapture._sink = null;
    _code.dispose();
    super.dispose();
  }

  /// A card swiped or scanned while this dialog is open: its code, looked up.
  void _swiped(String code) {
    if (!mounted) return;
    _code.text = code.trim();
    _lookup();
  }

  Future<void> _lookup() async {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _card = null;
    });
    try {
      final card = await widget.commerce.giftCard(code);
      if (!mounted) return;
      setState(() {
        _card = card;
        // The server's own reason first: it knows about a voucher bought for
        // a day that has not come yet, and money another till is holding.
        _error = card.redeemable
            ? null
            : (card.reason ??
                (card.expired
                    ? tr('This card has expired')
                    : card.balanceMinor <= 0
                        ? tr('This card has no balance left')
                        : card.spendableMinor <= 0
                            ? tr('Everything on this card is being used on another bill')
                            : tr('This card is {0}', [card.status])));
      });
    } on CommerceException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = tr('Could not reach the server. Check the network.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    // Never take more than the bill needs, nor more than the card has free --
    // what another open bill is holding is not this bill's to take.
    final take = card == null
        ? 0
        : card.spendableMinor < widget.outstandingMinor
            ? card.spendableMinor
            : widget.outstandingMinor;
    final heldElsewhere = card == null ? 0 : card.balanceMinor - card.spendableMinor;

    return AlertDialog(
      title: Text(tr('Gift Card')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PosTextField(
              controller: _code,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: tr('Card code'),
                // Typed with or without dashes, or scanned: the card's QR
                // (a Wallet pass or printed card) is found too.
                hintText: tr('Scan the card, or type its code'),
                suffixIcon: IconButton(
                  icon: _busy
                      ? const SizedBox(
                          width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.search),
                  onPressed: _busy ? null : _lookup,
                ),
              ),
              onSubmitted: (_) => _lookup(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _Banner(message: _error!, isError: true),
            ],
            if (card != null && card.redeemable) ...[
              const SizedBox(height: 14),
              _BalanceCard(
                // A voucher for one thing says what it is for, so the clerk
                // rings up the Sunday lunch rather than guessing.
                title: card.label ?? tr('Balance on card'),
                amountMinor: card.spendableMinor,
                subtitle: _giftCardSubtitle(card, heldElsewhere),
              ),
              const SizedBox(height: 8),
              _Banner(
                message: take < widget.outstandingMinor
                    ? tr('Takes {0} — {1} still to pay', [_money(take), _money(widget.outstandingMinor - take)])
                    : tr('Takes {0} and settles the bill', [_money(take)]),
                isError: false,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: card != null && card.redeemable && take > 0
              ? () => Navigator.pop(
                    context,
                    RedemptionResult(amountMinor: take, reference: card.code),
                  )
              : null,
          child: Text(take > 0 ? tr('Take {0}', [_money(take)]) : tr('Take')),
        ),
      ],
    );
  }
}

/// Apply a voucher. The server decides whether it is valid and what it is
/// worth, so expiry and usage rules cannot be bypassed from the till.
Future<RedemptionResult?> showVoucherDialog(
  BuildContext context, {
  required CommerceRepository commerce,
  required int subtotalMinor,
}) =>
    showDialog<RedemptionResult>(
      context: context,
      builder: (_) => _VoucherDialog(
        commerce: commerce,
        subtotalMinor: subtotalMinor,
      ),
    );

class _VoucherDialog extends StatefulWidget {
  const _VoucherDialog({required this.commerce, required this.subtotalMinor});

  final CommerceRepository commerce;
  final int subtotalMinor;

  @override
  State<_VoucherDialog> createState() => _VoucherDialogState();
}

class _VoucherDialogState extends State<_VoucherDialog> {
  final _code = TextEditingController();
  VoucherCheck? _check;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _validate() async {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _check = null;
    });
    try {
      final check = await widget.commerce.checkVoucher(
        code: code,
        subtotalMinor: widget.subtotalMinor,
      );
      if (!mounted) return;
      setState(() {
        _check = check;
        _error = check.valid ? null : check.problem;
      });
    } on CommerceException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = tr('Could not reach the server.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final check = _check;
    return AlertDialog(
      title: Text(tr('Voucher')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PosTextField(
              controller: _code,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: tr('Voucher code'),
                suffixIcon: IconButton(
                  icon: _busy
                      ? const SizedBox(
                          width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.search),
                  onPressed: _busy ? null : _validate,
                ),
              ),
              onSubmitted: (_) => _validate(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _Banner(message: _error!, isError: true),
            ],
            if (check != null && check.valid) ...[
              const SizedBox(height: 14),
              _BalanceCard(
                title: check.name ?? tr('Voucher'),
                amountMinor: check.discountMinor,
                subtitle: tr('Comes off the bill'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: check != null && check.valid && check.discountMinor > 0
              ? () => Navigator.pop(
                    context,
                    RedemptionResult(
                      amountMinor: check.discountMinor,
                      reference: check.code,
                    ),
                  )
              : null,
          child: Text(tr('Apply')),
        ),
      ],
    );
  }
}

/// Redeem a deposit taken earlier against this bill.
Future<RedemptionResult?> showDepositDialog(
  BuildContext context, {
  required CommerceRepository commerce,
  required int outstandingMinor,
}) =>
    showDialog<RedemptionResult>(
      context: context,
      builder: (_) => _DepositDialog(
        commerce: commerce,
        outstandingMinor: outstandingMinor,
      ),
    );

class _DepositDialog extends StatefulWidget {
  const _DepositDialog({
    required this.commerce,
    required this.outstandingMinor,
  });

  final CommerceRepository commerce;
  final int outstandingMinor;

  @override
  State<_DepositDialog> createState() => _DepositDialogState();
}

class _DepositDialogState extends State<_DepositDialog> {
  final _reference = TextEditingController();
  Deposit? _deposit;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final reference = _reference.text.trim();
    if (reference.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _deposit = null;
    });
    try {
      final deposit = await widget.commerce.deposit(reference);
      if (!mounted) return;
      setState(() {
        _deposit = deposit;
        _error = deposit.redeemable
            ? null
            : tr('This deposit is {0}', [deposit.status]);
      });
    } on CommerceException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = tr('Could not reach the server.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final deposit = _deposit;
    final take = deposit == null
        ? 0
        : deposit.remainingMinor < widget.outstandingMinor
            ? deposit.remainingMinor
            : widget.outstandingMinor;

    return AlertDialog(
      title: Text(tr('Redeem deposit')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PosTextField(
              controller: _reference,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: tr('Deposit reference'),
                hintText: tr('DEP-123456'),
                suffixIcon: IconButton(
                  icon: _busy
                      ? const SizedBox(
                          width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.search),
                  onPressed: _busy ? null : _lookup,
                ),
              ),
              onSubmitted: (_) => _lookup(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _Banner(message: _error!, isError: true),
            ],
            if (deposit != null && deposit.redeemable) ...[
              const SizedBox(height: 14),
              _BalanceCard(
                title: deposit.customerName ?? tr('Deposit'),
                amountMinor: deposit.remainingMinor,
                subtitle: deposit.description,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: deposit != null && deposit.redeemable && take > 0
              ? () => Navigator.pop(
                    context,
                    RedemptionResult(
                      amountMinor: take,
                      reference: deposit.reference,
                    ),
                  )
              : null,
          child: Text(take > 0 ? tr('Redeem {0}', [_money(take)]) : tr('Redeem')),
        ),
      ],
    );
  }
}

/// Find a loyalty member and spend their points.
///
/// Modelled on how UK hospitality schemes are actually operated (ICRTouch's
/// TouchPoint/TouchLoyalty being the reference point): points accrue on spend,
/// the venue sets what they are worth and the minimum that can be cashed in,
/// and at the counter the clerk and the customer *agree an amount* — "put a
/// fiver of your points against it" — rather than being offered one
/// all-or-nothing button. So this screen lets the clerk choose how many points
/// to spend, in the scheme's own steps.
///
/// A member is found by phone, name or card number, because all three happen:
/// nobody carries a card, except the customers who do. Enrolling is offered
/// inline when there is no match, because the moment to sign someone up is
/// while they are standing there.
Future<RedemptionResult?> showLoyaltyDialog(
  BuildContext context, {
  required CommerceRepository commerce,
  required int outstandingMinor,
  bool redeem = true,
  int spendMinor = 0,
  LoyaltyCustomer? known,
}) =>
    showDialog<RedemptionResult>(
      context: context,
      builder: (_) => _LoyaltyDialog(
        commerce: commerce,
        outstandingMinor: outstandingMinor,
        redeem: redeem,
        spendMinor: spendMinor,
        known: known,
      ),
    );

class _LoyaltyDialog extends StatefulWidget {
  const _LoyaltyDialog({
    required this.commerce,
    required this.outstandingMinor,
    required this.redeem,
    required this.spendMinor,
    this.known,
  });

  /// The member already on the bill (a scanned card): the dialog opens on
  /// their scheme and points, no search (Pontardawe RFC, 2026-10-13).
  final LoyaltyCustomer? known;

  final CommerceRepository commerce;
  final int outstandingMinor;
  final bool redeem;

  /// The goods on this bill, for showing what the sale will earn.
  final int spendMinor;

  @override
  State<_LoyaltyDialog> createState() => _LoyaltyDialogState();
}

class _LoyaltyDialogState extends State<_LoyaltyDialog> {
  final _search = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();

  List<LoyaltyCustomer> _matches = const [];
  LoyaltyCustomer? _customer;

  /// How many points the clerk has agreed to spend. Null until they choose, so
  /// the dialog can default to the whole redeemable balance without that
  /// looking like a decision the customer made.
  int? _points;

  String? _error;
  bool _busy = false;
  bool _enrolling = false;

  /// The schemes somebody new may join, with the venue's default picked.
  late final List<LoyaltyScheme> _schemes = tillSchemes(widget.commerce.schemes);
  late int? _schemeId = initialSchemeId(_schemes);

  @override
  void initState() {
    super.initState();
    final known = widget.known;
    if (known != null) _select(known);
  }

  @override
  void dispose() {
    _search.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  /// Look the member up. A number is tried as a phone first — that is the exact
  /// match and the common case — then falls back to the broader search, so
  /// "07…" finds the person even when the number was stored with spaces.
  Future<void> _lookup() async {
    final term = _search.text.trim();
    if (term.length < 2) return;
    setState(() {
      _busy = true;
      _error = null;
      _customer = null;
      _matches = const [];
      _enrolling = false;
      _points = null;
    });

    try {
      final looksLikeNumber = RegExp(r'^[\d +()-]+$').hasMatch(term);
      if (looksLikeNumber) {
        try {
          final exact = await widget.commerce.loyaltyByPhone(term);
          if (mounted) setState(() => _select(exact));
          return;
        } on CommerceException {
          // Not this number exactly; fall through to the search below.
        }
      }

      final found = await widget.commerce.searchLoyalty(term);
      if (!mounted) return;
      if (found.isEmpty) {
        setState(() {
          // Not found is an opportunity, not a failure.
          _enrolling = true;
          // Carry what they typed into the right field, so enrolling is one
          // more tap rather than typing the number out again.
          if (looksLikeNumber) {
            _phone.text = term;
          } else {
            _name.text = term;
          }
        });
      } else if (found.length == 1) {
        setState(() => _select(found.first));
      } else {
        setState(() => _matches = found);
      }
    } catch (_) {
      if (mounted) setState(() => _error = tr('Could not reach the server.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Choose a member and default the redemption to everything they can spend
  /// against this bill — the common case, still adjustable.
  void _select(LoyaltyCustomer customer) {
    _customer = customer;
    _matches = const [];
    _error = null;
    _points = widget.redeem ? customer.maxRedeemMinor(widget.outstandingMinor) : 0;
  }

  Future<void> _enrol() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final customer = await widget.commerce.enrol(
        phone: _phone.text.trim(),
        name: _name.text.trim().isEmpty ? 'Guest' : _name.text.trim(),
        schemeId: _schemeId,
      );
      if (mounted) {
        setState(() {
          _select(customer);
          _enrolling = false;
        });
      }
    } on CommerceException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not reach the server.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final customer = _customer;
    // _points now holds the MONEY to take off (minor). The points spent are
    // that amount divided by the point value, to five decimals.
    final max = customer?.maxRedeemMinor(widget.outstandingMinor) ?? 0;
    final chosen = (_points ?? max).clamp(0, max);
    final worth = chosen;
    final spentPoints = customer?.pointsForMinor(chosen) ?? 0;

    return AlertDialog(
      title: Text(widget.redeem ? tr('Loyalty points') : tr('Attach customer')),
      content: SizedBox(
        width: _enrolling && _schemes.isNotEmpty ? 520 : 430,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The member is already on the bill (their card was scanned), so
              // there is nobody to search for (Pontardawe RFC, 2026-10-14).
              if (widget.known == null)
              PosTextField(
                controller: _search,
                autofocus: true,
                submitLabel: tr('Search'),
                decoration: InputDecoration(
                  labelText: tr('Phone, name or card number'),
                  hintText: tr('Search the loyalty scheme'),
                  suffixIcon: IconButton(
                    icon: _busy
                        ? const SizedBox(
                            width: 18, height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.search),
                    onPressed: _busy ? null : _lookup,
                  ),
                ),
                onSubmitted: (_) => _lookup(),
              ),

              // More than one match: let the clerk pick rather than guessing at
              // the first, which is how the wrong customer gets the points.
              if (_matches.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(tr('{0} members match', [_matches.length]),
                    style: theme.textTheme.bodySmall),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final match in _matches)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.person_outline),
                          title: Text(match.name),
                          subtitle: Text(
                            [
                              if (match.memberNumber != null)
                                'Member ${match.memberNumber}',
                              if (match.scheme != null) match.scheme!.name,
                              if (match.phone?.isNotEmpty ?? false) match.phone!,
                              '${match.pointsLabel} pts',
                              if (match.tierName?.isNotEmpty ?? false)
                                match.tierName!,
                            ].join(' · '),
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          onTap: () => setState(() => _select(match)),
                        ),
                    ],
                  ),
                ),
              ],

              if (_enrolling) ...[
                const SizedBox(height: 12),
                _Banner(
                  message: tr('Not a member yet — sign them up?'),
                  isError: false,
                ),
                const SizedBox(height: 10),
                if (_schemes.isNotEmpty) ...[
                  SchemePicker(
                    schemes: _schemes,
                    selected: _schemeId,
                    onChanged: (id) => setState(() => _schemeId = id),
                  ),
                  const SizedBox(height: 12),
                ],
                PosTextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: tr('Name')),
                ),
                const SizedBox(height: 10),
                PosTextField(
                  controller: _phone,
                  mode: PosKeyboardMode.number,
                  decoration: InputDecoration(labelText: tr('Phone number')),
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _enrol,
                  icon: const Icon(Icons.person_add_alt),
                  label: Text(tr('Enrol this customer')),
                ),
              ] else if (_error != null) ...[
                const SizedBox(height: 12),
                _Banner(message: _error!, isError: true),
              ],

              if (customer != null) ...[
                const SizedBox(height: 14),
                _MemberCard(
                  customer: customer,
                  willEarn: customer.pointsFor(widget.spendMinor),
                ),

                if (widget.redeem) ...[
                  const SizedBox(height: 14),
                  if (!customer.enabled)
                    _Banner(
                      message: tr('The loyalty scheme is switched off.'),
                      isError: true,
                    )
                  else if (max <= 0)
                    _Banner(
                      message: _whyNoRedeem(customer, widget.outstandingMinor),
                      isError: false,
                    )
                  else
                    _PointsChooser(
                      customer: customer,
                      options: customer.redeemAmountOptions(
                        widget.outstandingMinor,
                      ),
                      selectedMinor: chosen,
                      onChanged: (minor) => setState(() => _points = minor),
                    ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        // Attaching without redeeming still earns points on the sale, which is
        // the whole reason a customer gives their number at the counter.
        if (customer != null && widget.redeem)
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              RedemptionResult(
                amountMinor: 0,
                reference: customer.phone ?? '',
                customer: customer,
              ),
            ),
            child: Text(tr('Earn only')),
          ),
        FilledButton(
          onPressed: customer == null
              ? null
              : !widget.redeem
                  ? () => Navigator.pop(
                        context,
                        RedemptionResult(
                          amountMinor: 0,
                          reference: customer.phone ?? '',
                          customer: customer,
                        ),
                      )
                  : chosen > 0
                      ? () => Navigator.pop(
                            context,
                            RedemptionResult(
                              amountMinor: worth,
                              reference: customer.phone ?? '',
                              customer: customer,
                              points: spentPoints,
                            ),
                          )
                      : null,
          child: Text(
            !widget.redeem
                ? tr('Attach')
                : worth > 0
                    ? tr('Take off {0}', [_money(worth)])
                    : tr('Spend points'),
          ),
        ),
      ],
    );
  }
}

/// Why a member cannot spend points on this bill, said so the clerk can tell
/// them. "Nothing left to redeem" covered a bill smaller than the smallest
/// redemption, and Pontardawe RFC read it as redeeming being broken
/// (2026-10-20, a Freddo against a 100-point minimum).
String _whyNoRedeem(LoyaltyCustomer c, int outstandingMinor) {
  if (c.pointValueMinor <= 0) {
    return tr('Points have no value set yet. Set "Value of 1 point" in the back office, Loyalty Settings.');
  }
  if (c.pointsBalance < c.minRedeemPoints) {
    return tr('{0} points are needed to redeem — they have {1}.', [c.minRedeemPoints, c.pointsLabel]);
  }
  if (outstandingMinor <= 0) return tr('Nothing left to pay on this bill.');
  if (outstandingMinor < c.minRedeemMinor) {
    return tr('The smallest redemption is {0}, more than the {1} left on this bill. Lower "Minimum to redeem" in the back office, Loyalty Settings, to allow it.', [_money(c.minRedeemMinor), _money(outstandingMinor)]);
  }
  if (!c.redeemable) return tr('Points cannot be spent on this membership right now.');
  return tr('Nothing left to redeem against this bill.');
}

/// Who the member is and where they stand — balance, tier, and what this sale
/// will add. The last of those is what a clerk reads out to close the loop
/// ("that's another 24 points"), and it was missing entirely before.
class _MemberCard extends StatelessWidget {
  const _MemberCard({required this.customer, required this.willEarn});

  final LoyaltyCustomer customer;
  final int willEarn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  customer.name,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              if (customer.scheme != null)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Chip(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: customer.scheme!.color,
                    label: Text(
                      customer.scheme!.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              if (customer.tierName?.isNotEmpty ?? false)
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    customer.tierMultiplier > 1
                        ? '${customer.tierName} '
                            '×${customer.tierMultiplier.toStringAsFixed(
                                customer.tierMultiplier % 1 == 0 ? 0 : 1)}'
                        : customer.tierName!,
                  ),
                ),
            ],
          ),
          if (customer.memberNumber != null)
            Text(
              tr('Member {0}', [customer.memberNumber]),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.onPrimaryContainer,
              ),
            ),
          if (customer.scheme != null && customer.scheme!.rewardType != 'none')
            Text(
              customer.scheme!.rewardLabel,
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                customer.pointsLabel,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  tr('points · worth {0}', [_money(customer.pointsValueMinor)]),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
          if (willEarn > 0) ...[
            const SizedBox(height: 4),
            Text(
              tr('This sale earns {0} more.', [willEarn]),
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// How many points to spend.
///
/// Offered in the scheme's own redemption steps, so a till can never hand back
/// a fraction of a step the back office would refuse. The whole redeemable
/// balance is preselected because that is what most customers ask for; the
/// smaller amounts exist because some want to keep a balance.
class _PointsChooser extends StatelessWidget {
  const _PointsChooser({
    required this.customer,
    required this.options,
    required this.selectedMinor,
    required this.onChanged,
  });

  final LoyaltyCustomer customer;

  /// Money amounts (minor) the clerk may take off: the amount that clears the
  /// bill, and round pounds below it.
  final List<int> options;
  final int selectedMinor;
  final void Function(int minor) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final max = options.isEmpty ? 0 : options.last;
    final spent = customer.pointsForMinor(selectedMinor);
    final left = customer.pointsBalance - spent;
    String pts(double p) => p == p.roundToDouble()
        ? p.toStringAsFixed(0)
        : p.toStringAsFixed(2);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('How much off the bill?'), style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),

        // The amount that clears the bill is first and preselected: one tap
        // clears the product, whatever its price. Round pounds below it for a
        // customer who wants to keep some.
        if (options.length <= 6)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final minor in options)
                ChoiceChip(
                  label: Text(minor == max
                      ? tr('Clear {0}', [_money(minor)])
                      : _money(minor)),
                  selected: selectedMinor == minor,
                  onSelected: (_) => onChanged(minor),
                ),
            ],
          )
        else
          Column(
            children: [
              Slider(
                value: selectedMinor.toDouble().clamp(
                      options.first.toDouble(),
                      max.toDouble(),
                    ),
                min: options.first.toDouble(),
                max: max.toDouble(),
                divisions: options.length - 1,
                label: _money(selectedMinor),
                onChanged: (value) {
                  final nearest = options.reduce(
                    (a, b) => (a - value).abs() < (b - value).abs() ? a : b,
                  );
                  onChanged(nearest);
                },
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_money(options.first), style: theme.textTheme.bodySmall),
                  TextButton(
                    onPressed: () => onChanged(max),
                    child: Text(tr('Clear the bill')),
                  ),
                  Text(_money(max), style: theme.textTheme.bodySmall),
                ],
              ),
            ],
          ),

        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(child: Text(tr('Comes off the bill'))),
                  Text(
                    '-${_money(selectedMinor)}',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 17),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(tr('Points spent / left'),
                        style: theme.textTheme.bodySmall),
                  ),
                  Text('${pts(spent)} / ${pts(left)}',
                      style: theme.textTheme.bodySmall),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Choose a gratuity. Returns the rate in tenths of a percent, or 0 to remove.
Future<int?> showGratuityDialog(
  BuildContext context, {
  required TenderSettings settings,
  required int baseMinor,
  int currentBp = 0,
}) =>
    showDialog<int>(
      context: context,
      builder: (_) => _GratuityDialog(
        settings: settings,
        baseMinor: baseMinor,
        currentBp: currentBp,
      ),
    );

class _GratuityDialog extends StatefulWidget {
  const _GratuityDialog({
    required this.settings,
    required this.baseMinor,
    required this.currentBp,
  });

  final TenderSettings settings;
  final int baseMinor;
  final int currentBp;

  @override
  State<_GratuityDialog> createState() => _GratuityDialogState();
}

class _GratuityDialogState extends State<_GratuityDialog> {
  late int _bp = widget.currentBp;
  final _custom = TextEditingController();

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final amount = TenderSettings.gratuityOn(widget.baseMinor, _bp);
    // A custom cash amount is entered as money, then converted back to a rate
    // so the receipt can still print the percentage.
    final customMinor = (double.tryParse(_custom.text) ?? 0) * 100;

    return AlertDialog(
      title: Text(tr('Gratuity')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('On {0}', [_money(widget.baseMinor)]),
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final percent in widget.settings.gratuityPresets)
                  ChoiceChip(
                    label: Text('${percent.toStringAsFixed(
                        percent % 1 == 0 ? 0 : 1)}%'),
                    selected: _bp == (percent * 10).round(),
                    onSelected: (_) => setState(() {
                      _bp = (percent * 10).round();
                      _custom.clear();
                    }),
                  ),
                ChoiceChip(
                  label: Text(tr('None')),
                  selected: _bp == 0,
                  onSelected: (_) => setState(() {
                    _bp = 0;
                    _custom.clear();
                  }),
                ),
              ],
            ),
            const SizedBox(height: 14),
            PosTextField(
              controller: _custom,
              mode: PosKeyboardMode.decimal,
              decoration: InputDecoration(
                labelText: tr('Or a set amount (£)'),
                prefixText: '£ ',
              ),
              onChanged: (_) => setState(() {
                final minor = (double.tryParse(_custom.text) ?? 0) * 100;
                _bp = widget.baseMinor > 0
                    ? (minor * 1000 / widget.baseMinor).round()
                    : 0;
              }),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(
                children: [
                  Expanded(child: Text(tr('Gratuity'))),
                  Text(
                    _money(customMinor > 0 ? customMinor.round() : amount),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 17),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _bp),
          child: Text(tr('Apply')),
        ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: isError ? scheme.errorContainer : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.info_outline,
            size: 17,
            color: isError ? scheme.onErrorContainer : scheme.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                color: isError
                    ? scheme.onErrorContainer
                    : scheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({
    required this.title,
    required this.amountMinor,
    this.subtitle,
  });

  final String title;
  final int amountMinor;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: scheme.onPrimaryContainer)),
                if (subtitle?.isNotEmpty ?? false)
                  Text(subtitle!,
                      style: TextStyle(
                          fontSize: 12,
                          color: scheme.onPrimaryContainer
                              .withValues(alpha: 0.75))),
              ],
            ),
          ),
          Text(
            _money(amountMinor),
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: scheme.onPrimaryContainer,
            ),
          ),
        ],
      ),
    );
  }
}
