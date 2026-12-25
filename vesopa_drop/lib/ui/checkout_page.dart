import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/theme.dart';
import '../core/api.dart';
import '../data/account.dart';
import '../data/basket.dart';
import '../data/drop_api.dart';
import '../data/local.dart';
import '../data/models.dart';
import '../data/orders.dart';
import 'adaptive.dart';
import 'order_page.dart';
import 'sign_in_sheet.dart';

/// Checkout as a guest (owner, 2026-12-20: "Guest or account"): name and phone,
/// the address for a delivery, how to pay, a note, then one order to the
/// restaurant through Vesopa online ordering. A delivery can be paid by card, on
/// the restaurant's own payment page (Dojo or Teya); a collection is paid for
/// when it is collected. The server prices the order.
///
/// A wide window (1000 and up) keeps the order, its total and the button in a
/// card beside the form; anything narrower is one column with the button
/// along the bottom.
class CheckoutPage extends ConsumerStatefulWidget {
  const CheckoutPage({super.key});

  @override
  ConsumerState<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends ConsumerState<CheckoutPage> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _line1 = TextEditingController();
  final _line2 = TextEditingController();
  final _town = TextEditingController();
  final _postcode = TextEditingController();
  final _instructions = TextEditingController();
  final _note = TextEditingController();

  bool _remember = true;
  bool _filled = false;
  String? _pay;
  bool _placing = false;
  String? _error;
  bool _tried = false;

  PostcodeCheck? _check;
  bool _checking = false;
  String? _checkError;
  Timer? _debounce;

  /// One key per order attempt, kept across retries so a lost answer never
  /// places the order twice.
  String _key = _newKey();

  static String _newKey() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  static const _cardWidth = 360.0;
  static const _gap = 32.0;
  static final _card = BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(20),
    border: Border.all(color: const Color(0xFFE7E7E1)),
  );

  @override
  void dispose() {
    for (final c in [_name, _phone, _line1, _line2, _town, _postcode, _instructions, _note]) {
      c.dispose();
    }
    _debounce?.cancel();
    super.dispose();
  }

  void _fill(MyDetails d) {
    if (_filled) return;
    _filled = true;
    // Never over what is already there (the account may have filled it first).
    if (_name.text.trim().isEmpty) _name.text = d.name;
    if (_phone.text.trim().isEmpty) _phone.text = d.phone;
    final a = d.address;
    if (a != null && _line1.text.trim().isEmpty) {
      _line1.text = a.line1;
      _line2.text = a.line2 ?? '';
      _town.text = a.town ?? '';
      _postcode.text = a.postcode;
      _instructions.text = a.instructions ?? '';
      WidgetsBinding.instance.addPostFrameCallback((_) => _postcodeChanged(a.postcode));
    }
  }

  bool _accountFilled = false;

  /// Signed in: the account's name and phone fill any box still empty.
  void _fillAccount(DropAccount a) {
    if (_accountFilled) return;
    _accountFilled = true;
    if (_name.text.trim().isEmpty && a.name != null) _name.text = a.name!;
    if (_phone.text.trim().isEmpty && a.phone != null) _phone.text = a.phone!;
  }

  void _useAddress(Address a) {
    HapticFeedback.selectionClick();
    setState(() {
      _line1.text = a.line1;
      _line2.text = a.line2 ?? '';
      _town.text = a.town ?? '';
      _postcode.text = a.postcode;
      _instructions.text = a.instructions ?? '';
    });
    _postcodeChanged(a.postcode);
  }

  void _postcodeChanged(String v) {
    _debounce?.cancel();
    final pc = tidyPostcode(v);
    setState(() {
      _check = null;
      _checkError = null;
    });
    if (pc == null) return;
    _debounce = Timer(const Duration(milliseconds: 500), () async {
      final slug = ref.read(basketProvider).slug;
      if (slug == null) return;
      setState(() => _checking = true);
      try {
        final c = await ref.read(dropApiProvider).checkPostcode(slug, pc);
        if (!mounted) return;
        setState(() => _check = c);
        // "sa84eg" becomes "SA8 4EG" once the restaurant has checked it.
        if (c.postcode.isNotEmpty && _postcode.text != c.postcode && tidyPostcode(_postcode.text) == c.postcode) {
          _postcode.value = TextEditingValue(
            text: c.postcode,
            selection: TextSelection.collapsed(offset: c.postcode.length),
          );
        }
      } on ApiException catch (e) {
        if (mounted) setState(() => _checkError = e.message);
      } finally {
        if (mounted) setState(() => _checking = false);
      }
    });
  }

  /// The ways this restaurant takes payment for this kind of order.
  ///
  /// A collection is only ever paid for at the counter. The server's route for
  /// it (vesopa_server/src/dinein.js) opens no payment page, whatever is asked
  /// or the restaurant has switched on, and tells the till to take the money:
  /// a card offered here would never be charged.
  List<(String, String, String)> _ways(Restaurant? r, DeliveryInfo? info, bool delivery) {
    if (!delivery) return const [('later', 'Pay when you collect', 'At the counter')];
    return [
      if (info != null && info.payCard && r != null && r.onlinePay) ('card', 'Pay now by card', 'On the restaurant\'s secure payment page'),
      if (info != null && info.payCash) ('cash', 'Cash to the driver', 'Have the right money ready if you can'),
    ];
  }

  String? _problem({
    bool restaurantClosedForCollection = false,
    required bool delivery,
    required DeliveryInfo? info,
    required int subtotal,
    required List<(String, String, String)> ways,
  }) {
    if (_name.text.trim().isEmpty) return 'Please add your name.';
    if (_phone.text.replaceAll(RegExp(r'[^0-9]'), '').length < 7) return 'Please add a phone number the restaurant can call.';
    if (delivery) {
      if (info == null) return 'Still checking delivery. Try again in a moment.';
      if (!info.available) return info.reason ?? 'Delivery is not available right now.';
      if (subtotal < info.minOrderPence) return 'The minimum for delivery is ${money(info.minOrderPence)}.';
      if (_line1.text.trim().isEmpty) return 'Please add the first line of your address.';
      if (tidyPostcode(_postcode.text) == null) return 'Please add a full UK postcode.';
      if (_check != null && !_check!.within) return 'That postcode is outside this restaurant\'s delivery area.';
    }
    if (!delivery && restaurantClosedForCollection) return 'This restaurant is not taking collection orders in the app right now.';
    if (ways.isEmpty) return 'This restaurant is not taking payment for this kind of order online.';
    if (_pay == null || !ways.any((w) => w.$1 == _pay)) return 'Please choose how to pay.';
    return null;
  }

  Future<void> _place(Restaurant? r, DeliveryInfo? info, List<(String, String, String)> ways, String? pay) async {
    // The latest choice, even one made a moment before this tap.
    if (!ways.any((w) => w.$1 == _pay)) _pay = pay;
    final basket = ref.read(basketProvider);
    final delivery = ref.read(orderModeProvider) == OrderMode.delivery;
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _tried = true);
    final problem = _problem(
      delivery: delivery,
      info: info,
      subtotal: basket.subtotalPence - (r?.offer?.discountFor(basket.subtotalPence) ?? 0),
      ways: ways,
      restaurantClosedForCollection: r != null && !r.collectionOpen,
    );
    if (problem != null) {
      HapticFeedback.heavyImpact();
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _placing = true;
      _error = null;
    });
    final api = ref.read(dropApiProvider);
    final address = Address(
      line1: _line1.text.trim(),
      line2: _line2.text.trim().isEmpty ? null : _line2.text.trim(),
      town: _town.text.trim().isEmpty ? null : _town.text.trim(),
      postcode: tidyPostcode(_postcode.text) ?? _postcode.text.trim(),
      instructions: _instructions.text.trim().isEmpty ? null : _instructions.text.trim(),
    );
    try {
      final placed = delivery
          ? await api.placeDelivery(
              basket.slug!,
              name: _name.text.trim(),
              phone: _phone.text.trim(),
              address: address,
              pay: _pay!,
              lines: basket.toJson(),
              note: _note.text.trim(),
              idempotencyKey: _key,
            )
          : await api.placeCollection(
              basket.slug!,
              name: _name.text.trim(),
              phone: _phone.text.trim(),
              lines: basket.toJson(),
              note: _note.text.trim(),
              idempotencyKey: _key,
            );
      _key = _newKey();
      await ref
          .read(detailsProvider.notifier)
          .save(MyDetails(name: _name.text.trim(), phone: _phone.text.trim(), address: delivery ? address : null, remember: _remember));
      await ref
          .read(myOrdersProvider.notifier)
          .add(
            MyOrder(
              publicId: placed.publicId,
              slug: basket.slug!,
              restaurant: basket.restaurant ?? '',
              placedAt: DateTime.now(),
              totalPence: placed.totalPence,
              delivery: delivery,
            ),
          );
      // On the account too, if signed in; never holds the order up.
      unawaited(
        ref.read(sessionProvider.notifier).linkOrder(placed.publicId).then((linked) {
          if (linked) container.invalidate(accountOrdersProvider);
        }),
      );
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      // Straight to the order; a card payment opens from there, so the
      // person always lands somewhere that says where their order is.
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => OrderPage(publicId: placed.publicId, openPay: placed.payUrl),
        ),
        (route) => route.isFirst,
      );
      ref.read(basketProvider.notifier).clear();
    } on ApiException catch (e) {
      HapticFeedback.heavyImpact();
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final basket = ref.watch(basketProvider);
    final mode = ref.watch(orderModeProvider);
    final delivery = mode == OrderMode.delivery;
    final details = ref.watch(detailsProvider);
    if (details.hasValue) _fill(details.value!);
    final session = ref.watch(sessionProvider).value;
    final signedIn = session != null && session.signedIn;
    if (signedIn) _fillAccount(session.account!);
    final saved = signedIn ? (ref.watch(savedAddressesProvider).value ?? const <SavedAddress>[]) : const <SavedAddress>[];
    final r = (ref.watch(restaurantsProvider).value ?? const <Restaurant>[]).where((x) => x.slug == basket.slug).firstOrNull;
    final infoAsync = basket.slug == null ? null : ref.watch(deliveryInfoProvider(basket.slug!));
    final info = infoAsync?.value;
    final ways = _ways(r, info, delivery);
    // The chosen way, if this restaurant still offers it; the only way, if one.
    final pay = ways.any((w) => w.$1 == _pay) ? _pay : (ways.length == 1 ? ways.first.$1 : null);
    // As the server prices it: the restaurant's offer first, then the fee on
    // what is left (vesopa_server/src/delivery.js).
    final discount = r?.offer?.discountFor(basket.subtotalPence) ?? 0;
    final afterOffer = basket.subtotalPence - discount;
    final fee = delivery && info != null && info.available ? info.feeFor(afterOffer) : 0;
    final total = afterOffer + fee;

    final pad = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final window = MediaQuery.sizeOf(context);
    final side = Fit.forWidth(window.width) == WindowSize.expanded;
    final edge = max(pad.left, pad.right);
    // The list itself stays as wide as the window, so it scrolls from anywhere.
    final margin = side ? max(32 + edge, (window.width - Fit.form - _gap - _cardWidth) / 2) : max(16 + edge, (window.width - Fit.form) / 2);

    if (basket.isEmpty) {
      return Scaffold(
        backgroundColor: Drop.paper,
        appBar: AppBar(backgroundColor: Drop.paper, foregroundColor: Drop.ink),
        body: const Center(
          child: Text('Your basket is empty.', style: TextStyle(color: Drop.ink)),
        ),
      );
    }

    final lines = [
      for (final l in basket.lines)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${l.qty}×  ', style: const TextStyle(fontWeight: FontWeight.w700)),
              Expanded(child: Text(l.options.isEmpty ? l.dish.name : '${l.dish.name} (${l.optionsText})')),
              Text(money(l.totalPence)),
            ],
          ),
        ),
    ];
    final sums = [
      const Divider(color: Color(0xFFEDEDE8)),
      _Row('Subtotal', money(basket.subtotalPence)),
      if (discount > 0) _Row(r!.offer!.text, '−${money(discount)}', lime: true),
      if (delivery) _Row('Delivery fee', info == null ? '…' : (fee == 0 ? 'Free' : money(fee))),
      const SizedBox(height: 4),
    ];
    final totalRow = _Row('Total', money(total), bold: true);
    // What went wrong, and the button: along the bottom, or in the side card.
    final problem = [
      if (_error != null)
        Semantics(
          liveRegion: true,
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFFFE9E5), borderRadius: BorderRadius.circular(12)),
            child: Text(
              _error!,
              key: const Key('error'),
              style: const TextStyle(color: Color(0xFF8A1A0B), fontWeight: FontWeight.w600),
            ),
          ),
        ),
    ];
    final place = FilledButton(
      key: const Key('place'),
      onPressed: _placing ? null : () => _place(r, info, ways, pay),
      style: FilledButton.styleFrom(
        backgroundColor: Drop.lime,
        foregroundColor: Drop.ink,
        disabledBackgroundColor: const Color(0xFFD6E39A),
        minimumSize: const Size(double.infinity, 56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      child: _placing
          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Drop.ink))
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (pay == 'card') const Padding(padding: EdgeInsets.only(right: 8), child: Icon(Icons.lock_rounded, size: 18)),
                Flexible(
                  child: Padding(
                    // Only felt when large text makes the words taller than the button.
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          pay == 'card' ? 'Pay ${money(total)} and order' : 'Place order · ${money(total)}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        if (pay == 'later')
                          const Text(
                            'Pay when you collect',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
    // Too little height (a short window, or the keyboard up): all of the side
    // card but the button scrolls, a new problem always from the top.
    final roomy = window.height - keyboard - pad.top >= 560;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Drop.paper,
        appBar: inLineWith(
          margin - edge,
          AppBar(
            backgroundColor: Drop.paper,
            surfaceTintColor: Colors.transparent,
            foregroundColor: Drop.ink,
            title: Text('Checkout', style: Drop.display(20, color: Drop.ink)),
          ),
        ),
        body: DefaultTextStyle.merge(
          style: const TextStyle(color: Drop.ink),
          child: Theme(
            data: Theme.of(context).copyWith(
              colorScheme: const ColorScheme.light(primary: Drop.ink, onPrimary: Drop.lime, surface: Drop.paper, onSurface: Drop.ink),
              textSelectionTheme: const TextSelectionThemeData(cursorColor: Drop.ink),
            ),
            // The same row at every width: the form is always its first child, so
            // a resize never rebuilds the boxes being typed in.
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: FocusTraversalGroup(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(margin, 4, side ? _gap : margin, pad.bottom + (side ? 40 : 130)),
                      children: [
                        Text(
                          basket.restaurant ?? '',
                          style: const TextStyle(fontSize: 14, color: Color(0xFF5E5E57), fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 12),
                        _ModeSwitch(mode: mode, onChanged: (m) => ref.read(orderModeProvider.notifier).set(m)),
                        if (!delivery && r != null && !r.collectionOpen) ...[
                          const SizedBox(height: 12),
                          _Note(
                            icon: Icons.storefront_rounded,
                            warn: true,
                            text: 'This restaurant is not taking collection orders in the app right now.',
                            action: ('Deliver instead', () => ref.read(orderModeProvider.notifier).set(OrderMode.delivery)),
                          ),
                        ],
                        if (delivery) ...[
                          const SizedBox(height: 12),
                          if (infoAsync == null || infoAsync.isLoading)
                            const _Note(icon: Icons.schedule_rounded, text: 'Checking delivery for this restaurant…')
                          else if (infoAsync.hasError)
                            _Note(
                              icon: Icons.wifi_off_rounded,
                              warn: true,
                              text: 'We could not check delivery just now. ${infoAsync.error}',
                              action: ('Try again', () => ref.invalidate(deliveryInfoProvider(basket.slug!))),
                            )
                          else if (!info!.available)
                            _Note(
                              icon: Icons.delivery_dining_rounded,
                              warn: true,
                              text: info.reason ?? 'This restaurant is not delivering right now.',
                              action: ('Collect instead', () => ref.read(orderModeProvider.notifier).set(OrderMode.collection)),
                            )
                          else
                            _Note(
                              icon: Icons.delivery_dining_rounded,
                              text: [
                                'Delivers within ${info.radiusMiles.toStringAsFixed(info.radiusMiles % 1 == 0 ? 0 : 1)} miles, in about ${info.minutes} min.',
                                if (info.minOrderPence > 0) 'Minimum order ${money(info.minOrderPence)}.',
                                if (info.freeOverPence != null) 'Free delivery over ${money(info.freeOverPence!)}.',
                              ].join(' '),
                            ),
                        ],
                        _Section('Your details'),
                        if (!signedIn)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _Note(
                              icon: Icons.person_outline_rounded,
                              text: 'Have a Vesopa Drop account? Sign in to fill this in. Or carry on as a guest.',
                              action: ('Sign in', () => showSignIn(context)),
                            ),
                          ),
                        _Field(
                          _name,
                          'Name',
                          key: const Key('name'),
                          autofill: AutofillHints.name,
                          caps: TextCapitalization.words,
                          invalid: _tried && _name.text.trim().isEmpty,
                        ),
                        _Field(
                          _phone,
                          'Phone number',
                          key: const Key('phone'),
                          autofill: AutofillHints.telephoneNumber,
                          keyboard: TextInputType.phone,
                          help: 'The restaurant or driver calls this if they need you.',
                          invalid: _tried && _phone.text.replaceAll(RegExp(r'[^0-9]'), '').length < 7,
                        ),
                        if (delivery) ...[
                          _Section('Delivery address'),
                          if (saved.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final s in saved)
                                    ChoiceChip(
                                      key: Key('saved-${s.id}'),
                                      label: Text(s.label ?? s.address.line1),
                                      selected:
                                          _line1.text.trim() == s.address.line1 &&
                                          tidyPostcode(_postcode.text) == tidyPostcode(s.address.postcode),
                                      selectedColor: Drop.lime,
                                      backgroundColor: Colors.white,
                                      labelStyle: const TextStyle(color: Drop.ink, fontWeight: FontWeight.w600),
                                      side: const BorderSide(color: Color(0xFFE7E7E1)),
                                      onSelected: (_) => _useAddress(s.address),
                                    ),
                                ],
                              ),
                            ),
                          _Field(
                            _line1,
                            'House number and street',
                            key: const Key('line1'),
                            autofill: AutofillHints.streetAddressLine1,
                            caps: TextCapitalization.words,
                            invalid: _tried && _line1.text.trim().isEmpty,
                          ),
                          _Field(
                            _line2,
                            'Flat, building (optional)',
                            autofill: AutofillHints.streetAddressLine2,
                            caps: TextCapitalization.words,
                          ),
                          _Field(_town, 'Town (optional)', autofill: AutofillHints.addressCity, caps: TextCapitalization.words),
                          _Field(
                            _postcode,
                            'Postcode',
                            key: const Key('postcode'),
                            autofill: AutofillHints.postalCode,
                            caps: TextCapitalization.characters,
                            onChanged: _postcodeChanged,
                            invalid: _tried && tidyPostcode(_postcode.text) == null,
                            trailing: _checking
                                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Drop.ink))
                                : _check == null
                                ? null
                                : Icon(
                                    _check!.within ? Icons.check_circle_rounded : Icons.cancel_rounded,
                                    color: _check!.within ? Drop.limeInk : const Color(0xFF9B1C0C),
                                  ),
                            help: _check == null
                                ? (_checkError ?? 'We check it is in the delivery area.')
                                : _check!.within
                                ? 'Delivers to you · ${_check!.miles.toStringAsFixed(1)} miles away'
                                : 'Outside the delivery area (${_check!.miles.toStringAsFixed(1)} miles). You can collect instead.',
                          ),
                          _Field(
                            _instructions,
                            'Instructions for the driver (optional)',
                            caps: TextCapitalization.sentences,
                            help: 'For example: blue door, ring twice.',
                          ),
                        ],
                        _Section('Payment'),
                        if (ways.isEmpty)
                          const _Note(
                            icon: Icons.info_outline_rounded,
                            warn: true,
                            text: 'This restaurant is not taking payment for this kind of order online.',
                          )
                        else
                          Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0xFFE7E7E1)),
                            ),
                            child: Column(
                              children: [
                                for (var i = 0; i < ways.length; i++) ...[
                                  if (i > 0) const Divider(height: 1, indent: 54, color: Color(0xFFEDEDE8)),
                                  _PayOption(
                                    title: ways[i].$2,
                                    subtitle: ways[i].$3,
                                    on: pay == ways[i].$1,
                                    icon: ways[i].$1 == 'card' ? Icons.credit_card_rounded : Icons.payments_outlined,
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() => _pay = ways[i].$1);
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                        if (r != null && r.onlineDemo && pay == 'card') ...[
                          const SizedBox(height: 8),
                          const _Note(
                            icon: Icons.science_outlined,
                            warn: true,
                            text: 'Card payments at this restaurant are in test mode: no money is taken and the order is a test.',
                          ),
                        ],
                        _Section('Note for the restaurant'),
                        _Field(_note, 'Anything else they should know (optional)', caps: TextCapitalization.sentences),
                        const SizedBox(height: 6),
                        Semantics(
                          checked: _remember,
                          child: InkWell(
                            onTap: () => setState(() => _remember = !_remember),
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Row(
                                children: [
                                  Checkbox(
                                    value: _remember,
                                    onChanged: (v) => setState(() => _remember = v ?? false),
                                    activeColor: Drop.ink,
                                    checkColor: Drop.lime,
                                  ),
                                  Expanded(
                                    child: Text(
                                      'Remember my details on this ${Fit.forWidth(window.width).wide ? 'device' : 'phone'}',
                                      style: const TextStyle(fontSize: 14.5),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (!side) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: _card,
                            child: Column(children: [...lines, ...sums, totalRow]),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Text(
                          delivery
                              ? 'Your name, phone number and address go to ${basket.restaurant ?? 'the restaurant'} so they can make and deliver your order.'
                              : 'Your name and phone number go to ${basket.restaurant ?? 'the restaurant'} so they can make your order.',
                          style: const TextStyle(fontSize: 12.5, color: Color(0xFF5E5E57), height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ),
                if (side)
                  Padding(
                    padding: EdgeInsets.fromLTRB(0, 4, margin, 16 + pad.bottom),
                    child: SizedBox(
                      width: _cardWidth,
                      child: AtLeast(
                        height: 200,
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Container(
                            padding: const EdgeInsets.all(20),
                            decoration: _card,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (roomy) ...[
                                  Semantics(
                                    header: true,
                                    child: Text('Your order', style: Drop.display(18, color: Drop.ink)),
                                  ),
                                  const SizedBox(height: 14),
                                ],
                                Flexible(
                                  child: SingleChildScrollView(
                                    key: ValueKey(roomy ? null : _error),
                                    primary: false,
                                    child: Column(
                                      children: [
                                        if (!roomy) ...problem,
                                        ...lines,
                                        if (!roomy) ...[...sums, totalRow],
                                      ],
                                    ),
                                  ),
                                ),
                                if (roomy) ...[...sums, totalRow],
                                const SizedBox(height: 18),
                                if (roomy) ...problem,
                                place,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: side
            ? null
            : Container(
                // Above the keyboard, not behind it, while there is room for both.
                padding: EdgeInsets.fromLTRB(margin, 10, margin, 12 + pad.bottom + (window.height - keyboard >= 300 ? keyboard : 0)),
                decoration: const BoxDecoration(
                  color: Drop.paper,
                  border: Border(top: BorderSide(color: Color(0xFFE7E7E1))),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [...problem, place]),
              ),
      ),
    );
  }
}

/// Its child, given at least [height] to lay out in, whatever there is; what
/// does not fit is cut off at the bottom. For the moments when a keyboard
/// leaves a short window next to nothing.
class AtLeast extends StatelessWidget {
  const AtLeast({super.key, required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final h = max(height, box.maxHeight);
      return ClipRect(
        child: OverflowBox(alignment: Alignment.topCenter, minHeight: h, maxHeight: h, child: child),
      );
    },
  );
}

class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({required this.mode, required this.onChanged});

  final OrderMode mode;
  final ValueChanged<OrderMode> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget tab(OrderMode m, String label) {
      final on = mode == m;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onChanged(m);
            },
            borderRadius: BorderRadius.circular(12),
            // The other half filling in says it was tapped; no ripple.
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            enableFeedback: false,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              constraints: const BoxConstraints(minHeight: 44),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? Drop.ink : Colors.transparent, borderRadius: BorderRadius.circular(12)),
              child: Text(
                label,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: on ? Drop.lime : const Color(0xFF3A3A36)),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0xFFEDEDE8), borderRadius: BorderRadius.circular(16)),
      child: Material(
        type: MaterialType.transparency,
        child: Row(children: [tab(OrderMode.delivery, 'Delivery'), tab(OrderMode.collection, 'Collection')]),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 22, 2, 10),
    child: Semantics(
      header: true,
      child: Text(text, style: Drop.display(18, color: Drop.ink)),
    ),
  );
}

class _Field extends StatelessWidget {
  const _Field(
    this.controller,
    this.label, {
    super.key,
    this.autofill,
    this.keyboard,
    this.caps = TextCapitalization.none,
    this.help,
    this.onChanged,
    this.trailing,
    this.invalid = false,
  });

  final TextEditingController controller;
  final String label;
  final String? autofill;
  final TextInputType? keyboard;
  final TextCapitalization caps;
  final String? help;
  final ValueChanged<String>? onChanged;
  final Widget? trailing;
  final bool invalid;

  @override
  Widget build(BuildContext context) {
    final line = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: invalid ? const Color(0xFFC0392B) : const Color(0xFFE0E0D9)),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        keyboardType: keyboard,
        textCapitalization: caps,
        autofillHints: autofill == null ? null : [autofill!],
        onChanged: onChanged,
        style: const TextStyle(color: Drop.ink, fontSize: 16),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Color(0xFF5E5E57)),
          floatingLabelStyle: const TextStyle(color: Drop.ink, fontWeight: FontWeight.w600),
          helperText: help,
          helperMaxLines: 3,
          helperStyle: const TextStyle(color: Color(0xFF5E5E57)),
          suffixIcon: trailing == null ? null : Padding(padding: const EdgeInsets.all(14), child: trailing),
          filled: true,
          fillColor: Colors.white,
          border: line,
          enabledBorder: line,
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Drop.ink, width: 1.6),
          ),
        ),
      ),
    );
  }
}

class _PayOption extends StatelessWidget {
  const _PayOption({required this.title, required this.subtitle, required this.on, required this.icon, required this.onTap});

  final String title;
  final String subtitle;
  final bool on;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    checked: on,
    inMutuallyExclusiveGroup: true,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: on ? Drop.ink : Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: on ? Drop.ink : const Color(0xFFB9B9B1), width: 2),
              ),
              child: on ? const Icon(Icons.circle, size: 9, color: Drop.lime) : null,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  Text(subtitle, style: const TextStyle(fontSize: 12.5, color: Color(0xFF5E5E57))),
                ],
              ),
            ),
            Icon(icon, color: const Color(0xFF3A3A36)),
          ],
        ),
      ),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, this.warn = false, this.action});

  final IconData icon;
  final String text;
  final bool warn;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: warn ? const Color(0xFFFFF6DD) : const Color(0xFFEDF2D6), borderRadius: BorderRadius.circular(14)),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: warn ? const Color(0xFF7A4B00) : Drop.limeInk),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: TextStyle(fontSize: 13.5, height: 1.4, color: warn ? const Color(0xFF5A3A00) : const Color(0xFF2F3A06))),
              if (action != null)
                TextButton(
                  onPressed: action!.$2,
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: Drop.ink),
                  child: Text(action!.$1, style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.bold = false, this.lime = false});

  final String label;
  final String value;
  final bool bold;
  final bool lime;

  @override
  Widget build(BuildContext context) {
    final s = TextStyle(
      fontSize: bold ? 17 : 14.5,
      fontWeight: bold || lime ? FontWeight.w800 : FontWeight.w500,
      color: lime ? Drop.limeInk : Drop.ink,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: s)),
          Text(value, style: s),
        ],
      ),
    );
  }
}
