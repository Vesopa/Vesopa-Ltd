/// The customer's half of the screen.
///
/// A bill read from three or four feet away by somebody who is not wearing
/// their glasses. Everything about this panel follows from that: large type, a
/// total that is the biggest thing on the screen, and the newest line always
/// visible without anybody touching anything.
library;

import 'package:flutter/material.dart';

import '../data/basket_feed.dart';
import 'customer_qr.dart';
import 'theme.dart';
import 'package:vesopa_epos_display/l10n/tr.dart';

class BillPanel extends StatefulWidget {
  const BillPanel({
    super.key,
    required this.basket,
    required this.showPrices,
    required this.thankYou,
    this.customerQr = '',
    this.customerQrCaption = '',
  });

  final Basket basket;
  final bool showPrices;
  final String thankYou;

  /// A code for the customer to point their phone at, or empty for none.
  ///
  /// Drawn beside the total rather than over the adverts on purpose. A customer
  /// reading their bill is looking at this half of the screen, and it is the
  /// one moment in the day when they are looking at this screen with a phone
  /// already in their hand.
  final String customerQr;
  final String customerQrCaption;

  @override
  State<BillPanel> createState() => _BillPanelState();
}

class _BillPanelState extends State<BillPanel> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(BillPanel old) {
    super.didUpdateWidget(old);
    // Follow the bottom as items are rung up.
    //
    // The whole point of the screen is that the customer sees the thing that
    // just went on — a bill that has scrolled past the visible area and stayed
    // there is showing them the start of their round while the clerk adds the
    // end of it. Jumped rather than animated: an item lands in well under the
    // time an animation would take, and a queue of them would never settle.
    if (old.basket.lines.length != widget.basket.lines.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final basket = widget.basket;

    final qr = widget.customerQr.trim();

    // A code with no bill under it gets the panel to itself, at a size somebody
    // can actually scan from the customer's side of the counter.
    //
    // This is the shape the move is normally in: "I cannot find my loyalty
    // card" is said before anything is rung up, so there is no bill to sit the
    // code under. Left as the footer of an empty list it was a postage stamp
    // stranded at the bottom of half a black screen, which is a code nobody
    // takes their phone out for.
    if (qr.isNotEmpty && !basket.hasSale) {
      return ColoredBox(
        color: Brand.panel,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: LayoutBuilder(
              builder: (context, box) => CustomerQr(
                data: qr,
                caption: tr(widget.customerQrCaption),
                // As big as the panel allows, within reason. A pole display and
                // a 27-inch screen are both real, and a code sized for one is
                // unscannable or absurd on the other.
                size: (box.biggest.shortestSide * 0.8).clamp(180.0, 380.0),
                captionSize: 22,
              ),
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: Brand.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The member, above their own bill.
          //
          // "Can we add the customer's name and points to the customer display
          // screen. Maybe a custom field above it so we can change it to like
          // Welcome... etc."
          //
          // Drawn only when the till actually sent a name — which means never
          // for a sale with nobody attached, and never for a till that has not
          // been updated yet. An empty band with a greeting and no name in it
          // would be worse than no band.
          if (basket.customerName != null)
            _MemberGreeting(
              greeting: basket.greeting ?? tr('Welcome'),
              name: basket.customerName!,
              points: basket.customerPoints,
              detail: basket.customerDetail,
            ),
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(28, 28, 28, 8),
              itemCount: basket.lines.length,
              itemBuilder: (_, i) =>
                  _Line(line: basket.lines[i], showPrice: widget.showPrices),
            ),
          ),
          _Totals(
            basket: basket,
            thankYou: widget.thankYou,
            customerQr: widget.customerQr,
            customerQrCaption: widget.customerQrCaption,
          ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.line, required this.showPrice});

  final BasketLine line;
  final bool showPrice;

  @override
  Widget build(BuildContext context) {
    // A modifier is a choice under the item above it. Indented, quieter, and
    // without a price of its own unless it has one — "Dash Lime" costing
    // nothing does not need a £0.00 beside it to be understood.
    final modifier = line.isModifier;
    final quantity = line.quantity;
    final showQuantity = !modifier && quantity != 1;

    return Padding(
      padding: EdgeInsets.only(left: modifier ? 26 : 0, bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showQuantity)
            SizedBox(
              width: 56,
              child: Text(
                _quantity(quantity),
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: Brand.lime,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.name,
                  style: TextStyle(
                    fontSize: modifier ? 20 : 26,
                    fontWeight: modifier ? FontWeight.w400 : FontWeight.w600,
                    color: modifier ? Brand.inkSoft : Brand.ink,
                    height: 1.2,
                  ),
                ),

                // What is in it, under the item.
                //
                // On the screen the customer is looking at, because this is
                // the one screen in the building they can read for themselves
                // — the menu they ordered from may have been a printed card,
                // and asking across a counter is exactly what somebody with an
                // allergy would rather not have to do.
                //
                // Only ever what has been declared. Nothing is drawn for a
                // product nobody has filled in, because a customer reading
                // "no allergens" over an unanswered question is the one
                // failure this whole feature must not have.
                if (line.allergens.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      tr('Contains {0}', [line.allergens.join(', ').toLowerCase()]),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: Brand.inkSoft,
                        height: 1.25,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (showPrice && !(modifier && line.totalMinor == 0)) ...[
            const SizedBox(width: 16),
            Text(
              money(line.totalMinor),
              style: TextStyle(
                fontSize: modifier ? 20 : 26,
                fontWeight: modifier ? FontWeight.w400 : FontWeight.w600,
                color: modifier ? Brand.inkSoft : Brand.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// "2" rather than "2.0", but "0.5" where a venue sells by weight.
  static String _quantity(double value) =>
      value == value.roundToDouble()
          ? '${value.round()}'
          : value.toStringAsFixed(2);
}

class _Totals extends StatelessWidget {
  const _Totals({
    required this.basket,
    required this.thankYou,
    required this.customerQr,
    required this.customerQrCaption,
  });

  final Basket basket;
  final String thankYou;
  final String customerQr;
  final String customerQrCaption;

  @override
  Widget build(BuildContext context) {
    final paid = basket.state == 'paid';

    return Container(
      padding: const EdgeInsets.fromLTRB(28, 20, 28, 28),
      decoration: const BoxDecoration(
        color: Brand.panelSoft,
        border: Border(top: BorderSide(color: Brand.line, width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A total of nothing is not a total. When the till has put a code up
          // before anything is rung up -- which is the usual way round, since
          // the conversation is "I cannot find my card" -- a great big
          // "Total £0.00" over the code says the wrong thing entirely.
          if (basket.hasSale) ...[
            if (basket.discountMinor > 0)
              _Row(
                label: tr('Discount'),
                value: '-${money(basket.discountMinor)}',
                size: 20,
                muted: true,
              ),
            _Row(
              label: tr('Total'),
              value: money(basket.totalMinor),
              size: 46,
              bold: true,
            ),
          ],
          if (paid) ...[
            const SizedBox(height: 10),
            _Row(label: tr('Paid'), value: money(basket.paidMinor), size: 24),
            // The one moment this screen genuinely earns its keep: a customer
            // checking their change without having to ask.
            if (basket.changeMinor > 0)
              _Row(
                label: tr('Change'),
                value: money(basket.changeMinor),
                size: 34,
                bold: true,
                accent: true,
              ),
            const SizedBox(height: 12),
            Text(
              basket.message ?? tr(thankYou),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 24,
                color: Brand.lime,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],

          // The customer's code, under the total.
          //
          // Deliberately below everything and deliberately small. The bill is
          // what this panel is for and the total is what the customer is
          // checking; a code that competed with either would be a code that got
          // in the way of the thing people actually came to the counter to do.
          //
          // It stays up while a sale is on screen and after it is paid for,
          // because "scan to join" is answered while the change is being
          // counted at least as often as before.
          if (customerQr.trim().isNotEmpty) ...[
            const SizedBox(height: 18),
            Center(
              child: CustomerQr(
                data: customerQr,
                caption: tr(customerQrCaption),
                size: 116,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.label,
    required this.value,
    required this.size,
    this.bold = false,
    this.muted = false,
    this.accent = false,
  });

  final String label;
  final String value;
  final double size;
  final bool bold;
  final bool muted;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final colour = accent
        ? Brand.lime
        : muted
        ? Brand.inkSoft
        : Brand.ink;
    final style = TextStyle(
      fontSize: size,
      color: colour,
      fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: style),
          Text(value, style: style),
        ],
      ),
    );
  }
}

/// The member's welcome, across the top of their bill.
///
/// Read from three or four feet away by somebody who is not wearing their
/// glasses, like everything else on this screen — so the name is the size of a
/// heading and the points sit under it rather than beside it, where a long
/// name would push them off the edge.
class _MemberGreeting extends StatelessWidget {
  const _MemberGreeting({
    required this.greeting,
    required this.name,
    required this.points,
    this.detail,
  });

  /// Plan, member number and expiry, under the name. Null draws nothing.
  final String? detail;

  final String greeting;
  final String name;

  /// Null when the till did not send one — an older till, or a customer with
  /// no points scheme. The line is simply left off rather than showing a zero,
  /// which would be a claim about a balance nobody has checked.
  final int? points;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 18),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Brand.line, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            greeting,
            style: TextStyle(
              fontSize: 20,
              height: 1.1,
              color: Brand.inkSoft,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 34,
              height: 1.15,
              fontWeight: FontWeight.w700,
              color: Brand.ink,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: 2),
            Text(
              detail!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 18, height: 1.2, color: Brand.inkSoft),
            ),
          ],
          if (points != null) ...[
            const SizedBox(height: 2),
            Text(
              tr('{0} point{1}', [points, points == 1 ? '' : 's']),
              style: TextStyle(
                fontSize: 20,
                height: 1.2,
                color: Brand.lime,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
