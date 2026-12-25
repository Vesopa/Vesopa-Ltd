import 'package:flutter/material.dart';

/// How much room the app's window has. Always the window, never the device:
/// an iPad in Slide Over is as narrow as a phone, and Split View, Stage
/// Manager and turning the iPad all change it while the app is open.
///
///  * compact: phones, Slide Over, a third or (11-inch) half of Split View.
///    The phone design, with the floating tab bar.
///  * medium: iPad upright, half or two thirds of a 13-inch. The side rail,
///    and pages laid out in columns.
///  * expanded: iPad on its side, 13-inch upright. The rail, plus a second
///    pane (the basket beside the menu, an order beside the list).
enum WindowSize {
  compact,
  medium,
  expanded;

  bool get wide => this != compact;
}

abstract final class Fit {
  static const double mediumFrom = 600;
  static const double expandedFrom = 1000;

  static const double rail = 96;
  static const double sidePane = 340;

  /// Forms and plain reading (account, checkout, one order) never get wider.
  static const double form = 640;

  static WindowSize forWidth(double width) => width >= expandedFrom
      ? WindowSize.expanded
      : width >= mediumFrom
      ? WindowSize.medium
      : WindowSize.compact;

  static WindowSize of(BuildContext context) => forWidth(MediaQuery.sizeOf(context).width);

  /// How many columns of at least [min] fit in [width] with [gap] between.
  static int columns(double width, {double min = 220, double gap = 16, int most = 4}) =>
      ((width + gap) / (min + gap)).floor().clamp(1, most);
}

/// The [bar] of a page whose content starts [margin] in from the sides, over
/// that content instead of in the window's corners. As ever on a phone, where
/// the margin is small.
PreferredSizeWidget inLineWith(double margin, AppBar bar) => PreferredSize(
  preferredSize: bar.preferredSize,
  child: Padding(
    padding: EdgeInsets.symmetric(horizontal: margin > 20 ? margin - 20 : 0),
    child: bar,
  ),
);

/// Its child, centred and never wider than [width].
class MaxWidth extends StatelessWidget {
  const MaxWidth({super.key, this.width = Fit.form, this.alignment = Alignment.topCenter, required this.child});

  final double width;
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: alignment,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: child,
    ),
  );
}
