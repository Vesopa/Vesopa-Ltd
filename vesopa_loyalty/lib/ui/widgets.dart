import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api.dart';
import '../data/brand.dart';
import '../data/session.dart';
import '../data/venue_style.dart';
import '../platform/passkey.dart';

/// The venue's logo, or its initial on its colour.
///
/// In a venue's own build it is the crest the build carries, on nothing: the
/// same picture as the icon on the home screen and the splash before it, not
/// a back-office logo boxed into a rounded square (owner, 2026-10-12). It is
/// there before the network is.
class VenueLogo extends StatelessWidget {
  const VenueLogo({super.key, required this.brand, this.size = 40});

  final Brand brand;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: brand.primary, borderRadius: BorderRadius.circular(size * 0.22)),
      child: Text(
        brand.name.isEmpty ? '?' : brand.name.characters.first.toUpperCase(),
        style: TextStyle(color: Brand.onColour(brand.primary), fontSize: size * 0.45, fontWeight: FontWeight.w800),
      ),
    );
    final url = brand.logo ?? brand.icon;
    final Widget remote = url == null
        ? fallback
        : ClipRRect(
            borderRadius: BorderRadius.circular(size * 0.22),
            child: Image.network(url, width: size, height: size, fit: BoxFit.contain, errorBuilder: (_, _, _) => fallback),
          );
    if (VenueStyle.art) {
      return Center(
        child: Image.asset(
          'assets/venue/crest.png',
          width: size,
          height: size,
          fit: BoxFit.contain,
          semanticLabel: brand.name,
          errorBuilder: (_, _, _) => remote,
        ),
      );
    }
    return Center(child: remote);
  }
}

/// A titled group of settings rows.
class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// One row of a settings card: an icon, a title on one line, at most one
/// short line under it, and what can be done with it at the end.
///
/// ONE ROW FOR EVERY CARD (owner, 2026-12-17: "too much texts, broken words,
/// layouts"). A [ListTile] wraps its title word by word once a wide trailing
/// button ("Remove", "Sign out") and large type squeeze it, which on an
/// iPhone app on an iPad came out as "Aut/om/atic". Here a title never wraps
/// (it ends in "…" instead), a subtitle is one line unless a row asks for
/// more, and the actions at the end are icons with tooltips, which a screen
/// reader reads out ([RowIconButton]).
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.subtitleIcon,
    this.subtitleColor,
    this.value,
    this.trailing,
    this.onTap,
    this.color,
    this.titleMaxLines = 1,
    this.subtitleMaxLines = 1,
    this.fitTitle = false,
    this.shrinkTo = 0.84,
  });

  final IconData? icon;

  /// In place of [icon]: a photo, a coloured bar.
  final Widget? leading;
  final String title;
  final String? subtitle;

  /// A small icon before the subtitle: a tick for "confirmed", a warning.
  final IconData? subtitleIcon;
  final Color? subtitleColor;

  /// A short value at the end, before [trailing]: "Set", "00002", "£40.00".
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// The icon and title in this colour: the error colour for a row that
  /// deletes or removes something.
  final Color? color;
  final int titleMaxLines;
  final int subtitleMaxLines;

  /// Shrink the title to fit rather than cut it short: a phone number is no
  /// use with its last digits replaced by "…".
  final bool fitTitle;

  /// How far a one-line title may shrink to fit before it ends in "…".
  final double shrinkTo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final titleStyle = theme.textTheme.bodyLarge?.copyWith(color: color, fontWeight: FontWeight.w600, height: 1.25);
    // A title of more than a line is information (an address, opening
    // hours), not a label: lighter, and a size down.
    final Widget titleText = titleMaxLines > 1
        ? Text(
            title,
            maxLines: titleMaxLines,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(color: color, height: 1.3),
          )
        : FitText(title, style: titleStyle, shrinkAll: fitTitle, smallest: shrinkTo);
    final sub = subtitle;
    final subColour = subtitleColor ?? muted;
    // An icon sits in a fixed slot so every title lines up; a photo or a
    // coloured bar brings its own width.
    final lead = leading ?? (icon == null ? null : SizedBox(width: 24, child: Center(child: Icon(icon, color: color))));
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              if (lead != null) ...[
                lead,
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleText,
                    if (sub != null && sub.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          children: [
                            if (subtitleIcon != null) ...[
                              Icon(subtitleIcon, size: 15, color: subColour),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: subtitleMaxLines > 1
                                  ? Text(
                                      sub,
                                      maxLines: subtitleMaxLines,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(color: subColour),
                                    )
                                  : FitText(sub, style: theme.textTheme.bodySmall?.copyWith(color: subColour)),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 8),
                Text(
                  value!,
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted, fontWeight: FontWeight.w600),
                ),
              ],
              if (trailing != null) ...[
                const SizedBox(width: 4),
                IconTheme.merge(data: IconThemeData(color: muted), child: trailing!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One line of text that never wraps: drawn as it is where it fits, a
/// little smaller where that is all it takes (down to [smallest]), and only
/// then ended with "…". With [shrinkAll] it shrinks as far as it must and is
/// never cut (a phone number).
class FitText extends StatelessWidget {
  const FitText(this.text, {super.key, this.style, this.shrinkAll = false, this.smallest = 0.84});

  final String text;
  final TextStyle? style;
  final bool shrinkAll;
  final double smallest;

  @override
  Widget build(BuildContext context) {
    final line = Text(text, maxLines: 1, softWrap: false, overflow: TextOverflow.visible, style: style);
    final shrunk = FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: line);
    if (shrinkAll) return shrunk;
    return LayoutBuilder(
      builder: (context, box) {
        if (!box.hasBoundedWidth) return line;
        final painter = TextPainter(
          text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final width = painter.width;
        painter.dispose();
        if (width <= box.maxWidth) return line;
        if (width * smallest <= box.maxWidth) return shrunk;
        return Text(text, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: style);
      },
    );
  }
}

/// [SettingRow] with a switch at the end; a tap anywhere on the row flips it.
class SettingSwitchRow extends StatelessWidget {
  const SettingSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: SettingRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: Switch.adaptive(value: value, onChanged: onChanged),
    ),
  );
}

/// An icon button at the end of a [SettingRow]: delete, sign out, change.
/// The tooltip is also what a screen reader says.
class RowIconButton extends StatelessWidget {
  const RowIconButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.color});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(icon, color: color),
    tooltip: tooltip,
    onPressed: onPressed,
    visualDensity: VisualDensity.compact,
  );
}

/// Ask before something that cannot simply be pressed again: removing,
/// signing out. Answers true for yes.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  String? body,
  required String action,
  String cancel = 'Cancel',
}) async {
  final sure = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog.adaptive(
      title: Text(title),
      content: body == null ? null : Text(body),
      actions: [
        DialogAction(onPressed: () => Navigator.pop(d, false), child: Text(cancel)),
        DialogAction(primary: true, onPressed: () => Navigator.pop(d, true), child: Text(action)),
      ],
    ),
  );
  return sure == true;
}

const _shortMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "25 Oct" this year, "25 Oct 2025" before it, from the server's timestamp
/// or date. Empty when it will not read.
String shortDate(Object? iso, {DateTime? now}) {
  final d = iso is String ? DateTime.tryParse(iso)?.toLocal() : null;
  if (d == null) return '';
  final today = now ?? DateTime.now();
  final day = '${d.day} ${_shortMonths[d.month - 1]}';
  return d.year == today.year ? day : '$day ${d.year}';
}

/// Run something that talks to the server, and say what happened.
///
/// ONE PLACE FOR THIS because every action on the account page has the same
/// three endings — it worked, the server said no, or the network is down —
/// and writing that out eleven times is eleven chances for one of them to
/// quietly do nothing. A button that appears to do nothing is the single
/// most common way a settings page gets reported as broken.
///
/// Answers whether it succeeded, so a dialog can decide to close itself.
Future<bool> runWithFeedback(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function() job, {
  required String done,
  String Function()? doneText,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text, {bool bad = false}) {
    // Captured before the await: the context may be gone by the time this
    // runs, and a message nobody sees is the failure this function exists
    // to prevent.
    messenger?.showSnackBar(SnackBar(
      content: Text(text),
      behavior: SnackBarBehavior.floating,
      backgroundColor: bad ? Theme.of(context).colorScheme.error : null,
    ));
  }

  try {
    await job();
    // [doneText] when what to say depends on the answer, read after the job.
    say(doneText?.call() ?? done);
    return true;
  } on PasskeyCancelled {
    // Somebody changed their mind. Not a failure, and nothing to report.
    return false;
  } on ApiError catch (e) {
    say(e.message, bad: true);
    return false;
  } catch (_) {
    say('That did not work. Please try again.', bad: true);
    return false;
  }
}

/// A page with nothing on it yet: what will be here, said plainly. A venue's
/// own build puts its picture above the words (posts and a ball on its way
/// over, assets/venue/empty.png); everywhere else it is the words alone, as
/// before.
class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (VenueStyle.art) ...[
          Image.asset(
            'assets/venue/empty.png',
            width: 220,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
          const SizedBox(height: 16),
        ],
        Text(text, textAlign: TextAlign.center),
      ],
    ),
  );
}

class PoweredBy extends StatelessWidget {
  const PoweredBy({super.key});

  @override
  Widget build(BuildContext context) => Text(
    'Powered by Vesopa',
    textAlign: TextAlign.center,
    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55)),
  );
}

/// A failed load, said plainly, with a way to try again. A signed-out answer
/// signs the app out.
class LoadFailed extends ConsumerWidget {
  const LoadFailed({super.key, required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = error is ApiError ? error as ApiError : null;
    if (api != null && api.signedOut) {
      // The server has signed this device out: back to the sign-in page.
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(sessionProvider.notifier).clear());
    }
    final signedIn = ref.watch(sessionProvider).value != null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(api?.message ?? 'Something went wrong. Please try again.', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
            // Always a way out: a membership the server will not answer for
            // (lapsed, paused, or an account changed elsewhere) can otherwise
            // leave a member stuck on this page with no Account to sign out from.
            if (signedIn) ...[
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () => signOutHere(ref),
                icon: const Icon(Icons.logout),
                label: const Text('Sign out'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A '#rrggbb' colour from the back office, or null when it will not read.
Color? hexColour(String? value) {
  final hex = (value ?? '').replaceFirst('#', '');
  if (hex.length != 6) return null;
  final v = int.tryParse(hex, radix: 16);
  return v == null ? null : Color(0xff000000 | v);
}

/// Something arriving: it fades in and rises a little, once, after [delay].
///
/// For the first look at a page -- the card, then what is under it -- so the
/// page assembles rather than blinking in whole. Plays once per element; a
/// rebuild (a refresh, a new balance) never replays it. Off where the device
/// asks for less motion.
class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.child, this.delay = Duration.zero, this.rise = 18});

  final Widget child;
  final Duration delay;
  final double rise;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.status != AnimationStatus.dismissed || _c.isAnimating) return;
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      _c.value = 1;
    } else {
      Future.delayed(widget.delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _t,
    child: widget.child,
    builder: (context, child) => Opacity(
      opacity: _t.value,
      child: Transform.translate(offset: Offset(0, widget.rise * (1 - _t.value)), child: child),
    ),
  );
}

/// An [IndexedStack] whose newly chosen page fades through rather than
/// snapping in. Every page stays alive underneath, exactly as before, so a
/// half-scrolled list or a half-typed field is still there on the way back.
class FadeIndexedStack extends StatefulWidget {
  const FadeIndexedStack({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<FadeIndexedStack> createState() => _FadeIndexedStackState();
}

class _FadeIndexedStackState extends State<FadeIndexedStack> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: 1);

  @override
  void didUpdateWidget(FadeIndexedStack old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index && !(MediaQuery.maybeOf(context)?.disableAnimations ?? false)) {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) {
      final t = Curves.easeOutCubic.transform(_c.value);
      return Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 10 * (1 - t)), child: child),
      );
    },
    child: IndexedStack(index: widget.index, children: widget.children),
  );
}

/// A button in an [AlertDialog.adaptive]: the iPhone's own dialog button on
/// Apple devices, Material's elsewhere. [primary] is the one the dialog is
/// asking for (bold on Apple, filled elsewhere).
class DialogAction extends StatelessWidget {
  const DialogAction({super.key, required this.onPressed, required this.child, this.primary = false});

  final VoidCallback? onPressed;
  final Widget child;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final apple = defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS;
    if (apple) return CupertinoDialogAction(onPressed: onPressed, isDefaultAction: primary, child: child);
    return primary ? FilledButton(onPressed: onPressed, child: child) : TextButton(onPressed: onPressed, child: child);
  }
}

/// Where a venue's own app is in the stores, for a venue whose back office has
/// no "play" link yet (owner, 2026-10-25: link the Play app from
/// member.pontardawerfc.com).
const _venuePlay = {'pontardawe-rfc': 'https://play.google.com/store/apps/details?id=com.vesopaepos.pontardawerfc'};

/// "Get it on Google Play" on the web page of a venue that has its own app.
/// Nothing in the apps themselves, or for a venue without one.
class GetTheApp extends StatelessWidget {
  const GetTheApp({super.key, required this.brand});

  final Brand brand;

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();
    final play = brand.links['play'] ?? _venuePlay[brand.slug];
    if (play == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Center(
        child: OutlinedButton.icon(
          icon: const Icon(Icons.shop_outlined),
          label: Text('Get the ${brand.name} app on Google Play'),
          onPressed: () => launchUrl(Uri.parse(play), webOnlyWindowName: '_blank'),
        ),
      ),
    );
  }
}

/// The spinner inside a button while its press is on its way (sending a code,
/// signing in): a ring in the button's own text colour, so it shows on the
/// club's white button and on an ordinary one alike. Not the adaptive one: on
/// an iPhone that is Apple's small grey wheel, which hardly showed (owner,
/// 2026-10-25: "Add loading on the button press while sending the Otp").
class ButtonSpinner extends StatelessWidget {
  const ButtonSpinner({super.key, this.size = 22});

  final double size;

  @override
  Widget build(BuildContext context) {
    final color = DefaultTextStyle.of(context).style.color ?? Theme.of(context).colorScheme.primary;
    return Semantics(
      label: 'Please wait',
      child: SizedBox(width: size, height: size, child: CircularProgressIndicator(strokeWidth: 2.6, color: color)),
    );
  }
}
