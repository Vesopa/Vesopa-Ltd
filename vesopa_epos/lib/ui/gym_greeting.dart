/// What a member sees when they swipe at the gym door.
///
/// THIS IS THE FILE THE "NO POP UPS" REQUIREMENT LIVES IN
///
/// "They use this as a self service where no one mans the till. Maybe another
/// prefix for gym member cards due to it being unmanned and can't have pop ups."
///
/// A dialog is a thing that waits. It takes the keyboard, it takes the tap, and
/// it stays where it is until somebody answers it — which at a counter is
/// exactly right and at an unmanned door is a screen frozen on one member's
/// name until a member of staff walks over from the other end of the building.
/// The next four people to swipe get nothing at all, and their visits are
/// recorded against a screen nobody can read.
///
/// So this is not a dialog. It is a layer painted over the whole till that
///
///   * takes no route, so nothing can be "behind" it and nothing has to be
///     popped before the till can be used again;
///   * swallows no input, so a member of staff can carry on ringing a sale up
///     underneath it — [IgnorePointer] is the whole of that;
///   * clears itself after the venue's few seconds, so the till is always ready
///     for the next person;
///   * and is replaced instantly by the next swipe rather than queueing behind
///     it, because two members arriving together is the normal case at half
///     past six in the morning and the second one must not be shown the first
///     one's name.
///
/// WHY IT IS PAINTED ABOVE THE IDLE LOCK
///
/// An unmanned gym till spends its whole life locked: nobody is signed on to it
/// and the screensaver is down. That is the state the door has to work in, so
/// the greeting is mounted in `_LockedTill` *after* the shutter — see main.dart.
/// Under it, the one screen this feature exists to draw would be the one screen
/// nobody ever sees.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/gym.dart';
import 'theme.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// The greeting currently on screen, if any.
///
/// A notifier rather than a `showDialog`, because the thing being modelled is
/// "what does the door currently say", which has exactly one answer at a time
/// and is replaced rather than stacked.
final gymGreetingProvider = NotifierProvider<GymGreeting, GymAnswer?>(
  GymGreeting.new,
);

class GymGreeting extends Notifier<GymAnswer?> {
  Timer? _clear;

  @override
  GymAnswer? build() {
    ref.onDispose(() => _clear?.cancel());
    return null;
  }

  /// Say this, for [seconds], and then stop saying it.
  ///
  /// A second call replaces the first outright — including its timer. Two
  /// members arriving together is the ordinary case, and the second one must
  /// get their own full few seconds rather than the tail of somebody else's.
  void show(GymAnswer answer, {required int seconds}) {
    if (!answer.speaks) return;
    _clear?.cancel();
    state = answer;
    _clear = Timer(Duration(seconds: seconds.clamp(2, 30)), () {
      state = null;
    });
  }

  /// Take it away now. Used by the Gym page when somebody touches the screen,
  /// which is the one moment there demonstrably *is* a person there.
  void dismiss() {
    _clear?.cancel();
    state = null;
  }
}

/// The layer itself. Wraps the till; draws nothing at all when the door has
/// nothing to say.
class GymGreetingLayer extends ConsumerWidget {
  const GymGreetingLayer({super.key, required this.apiBase});

  /// For the member's photograph, which is a server-relative path.
  final String apiBase;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final answer = ref.watch(gymGreetingProvider);

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: answer == null
          ? const SizedBox.shrink()
          : _GymPanel(
              // Keyed on the member and the outcome, so a second swipe by
              // somebody else animates as a change rather than editing the
              // first person's name in place under the second person's nose.
              key: ValueKey('${answer.outcome}/${answer.memberName}/'
                  '${answer.cardNumber}/${identityHashCode(answer)}'),
              answer: answer,
              apiBase: apiBase,
            ),
    );
  }
}

class _GymPanel extends StatelessWidget {
  const _GymPanel({super.key, required this.answer, required this.apiBase});

  final GymAnswer answer;
  final String apiBase;

  @override
  Widget build(BuildContext context) {
    final look = _lookFor(answer);

    // IgnorePointer is not a detail. Without it this layer would swallow every
    // tap on the till for the whole time it is up, which is a dialog by another
    // name -- and a member of staff ringing a sale up at the same counter would
    // find the screen dead for six seconds each time somebody came through the
    // door.
    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Material(
                elevation: 12,
                borderRadius: BorderRadius.circular(20),
                color: look.background,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 26,
                    vertical: 22,
                  ),
                  child: Row(
                    children: [
                      _Face(
                        answer: answer,
                        apiBase: apiBase,
                        icon: look.icon,
                        ink: look.ink,
                      ),
                      const SizedBox(width: 22),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              look.headline,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 34,
                                height: 1.1,
                                fontWeight: FontWeight.w800,
                                color: look.ink,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              look.detail,
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.3,
                                color: look.ink.withValues(alpha: 0.86),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The member's photograph, or the outcome as a symbol.
///
/// The photograph is the only check there is at a door with nobody on it: the
/// member sees whose card they have just used. Where the venue has taken none,
/// a large symbol does the same job the colour does, for anybody who cannot
/// separate the green from the red.
class _Face extends StatelessWidget {
  const _Face({
    required this.answer,
    required this.apiBase,
    required this.icon,
    required this.ink,
  });

  final GymAnswer answer;
  final String apiBase;
  final IconData icon;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final url = answer.photoUrl;
    if (url == null || url.isEmpty) {
      return Icon(icon, size: 64, color: ink);
    }

    final absolute = url.startsWith('http') ? url : '$apiBase$url';
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Image.network(
        absolute,
        width: 84,
        height: 84,
        fit: BoxFit.cover,
        // A photograph that cannot be fetched must not leave a hole where the
        // member expected to see their face. The symbol is the same one a venue
        // with no photographs gets.
        errorBuilder: (_, _, _) => Icon(icon, size: 64, color: ink),
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : Icon(icon, size: 64, color: ink),
      ),
    );
  }
}

/// How one outcome looks and what it says.
class _Look {
  const _Look({
    required this.background,
    required this.ink,
    required this.icon,
    required this.headline,
    required this.detail,
  });

  final Color background;
  final Color ink;
  final IconData icon;
  final String headline;
  final String detail;
}

_Look _lookFor(GymAnswer a) {
  final name = (a.memberName ?? '').trim();
  final first = name.isEmpty ? '' : name.split(' ').first;

  switch (a.outcome) {
    case GymOutcome.entered:
      final soon = a.expiringInDays;
      return _Look(
        background: Pos.green,
        ink: Colors.white,
        icon: Icons.check_circle_outline,
        headline: first.isEmpty ? tr('Welcome in') : tr('Welcome, {0}', [first]),
        detail: soon == null
            ? tr('Signed in at {0}. Swipe the same card on your way out.', [_clock()])
            : soon <= 0
            ? tr('Signed in at {0}. Your membership runs out today — please see us about renewing it.', [_clock()])
            : tr('Signed in at {0}. Your membership runs out in {1} day{2} — please see us about renewing it.', [_clock(), soon, soon == 1 ? '' : 's']),
      );

    case GymOutcome.left:
      final minutes = a.minutes;
      return _Look(
        background: Pos.chrome,
        ink: Colors.white,
        icon: Icons.logout,
        headline: first.isEmpty ? tr('Goodbye') : tr('See you soon, {0}', [first]),
        detail: minutes == null || minutes <= 0
            ? tr('Signed out at {0}.', [_clock()])
            : tr('Signed out at {0} — {1} in the gym.', [_clock(), _spell(minutes)]),
      );

    case GymOutcome.expired when a.refusedForState:
      // Turned away by the Memberships module for a state, not a date. Saying
      // "has run out" to somebody whose membership is frozen, or waiting for
      // approval, is telling them something untrue at a door with nobody there
      // to correct it.
      return _Look(
        background: a.reason == 'pending' ? Pos.amber : Pos.red,
        ink: a.reason == 'pending' ? Pos.onBrand : Colors.white,
        icon: switch (a.reason) {
          'frozen' => Icons.ac_unit,
          'pending' => Icons.hourglass_top,
          'no_gym' => Icons.block,
          _ => Icons.event_busy,
        },
        headline: [
          if (first.isNotEmpty) first,
          switch (a.reason) {
            'frozen' => tr('membership is frozen'),
            'pending' => tr('membership is waiting for approval'),
            'cancelled' => tr('membership is cancelled'),
            'no_gym' => tr('your plan does not include the gym'),
            _ => tr('not able to sign in'),
          },
        ].join(' — ').replaceFirstMapped(
          RegExp(r'^[a-z]'),
          (m) => m[0]!.toUpperCase(),
        ),
        detail:
            tr('{0} Please see a member of staff.', [_sentence(a.message ?? _fallbackMessage(a.reason))]),
      );

    case GymOutcome.expired:
      final when = a.membershipExpiry;
      final days = a.expiredDays;
      return _Look(
        background: Pos.red,
        ink: Colors.white,
        icon: Icons.event_busy,
        headline: a.refused
            ? tr('Membership has run out')
            : first.isEmpty
            ? tr('Membership has run out')
            : tr('{0} — membership has run out', [first]),
        detail:
            [
              if (when != null) tr('It expired on {0}', [_pretty(when)]),
              if (days != null && days > 0) tr('{0} day{1} ago', [days, days == 1 ? '' : 's']),
            ].join(', ') +
            (a.refused
                ? tr('. Please see a member of staff to renew it.')
                : tr('. You are signed in — please see a member of staff to renew.')),
      );

    case GymOutcome.unknown:
      return _Look(
        background: Pos.amber,
        ink: Pos.onBrand,
        icon: Icons.help_outline,
        headline: tr('Card not recognised'),
        detail:
            tr('That card ({0}) is not on this gym\'s member list. The reader is working — please see a member of staff.', [a.cardNumber ?? tr('unknown')]),
      );

    case GymOutcome.ignored:
      // Deliberately shown rather than silent. Somebody standing at a door who
      // gets no response at all swipes again, and again, and then goes to find
      // somebody; a line saying "already signed in" ends it.
      return _Look(
        background: Pos.chrome,
        ink: Colors.white,
        icon: Icons.done_all,
        headline: first.isEmpty ? tr('Already signed in') : tr('{0} — already in', [first]),
        detail:
            tr('That card was read a moment ago, so this swipe was ignored. Swipe again when you leave.'),
      );

    case GymOutcome.queued:
      return _Look(
        background: Pos.chrome,
        ink: Colors.white,
        icon: Icons.cloud_off,
        headline: tr('Recorded'),
        detail:
            tr('The till cannot reach the back office at the moment, so it cannot greet you by name. Your visit has been saved and will be sent across when the connection returns.'),
      );

    case GymOutcome.notGym:
      // Never drawn -- GymGreeting.show refuses it -- but the switch has to be
      // exhaustive, and a default clause here would be a silent hole the next
      // outcome falls through.
      return const _Look(
        background: Pos.chrome,
        ink: Colors.white,
        icon: Icons.help_outline,
        headline: '',
        detail: '',
      );
  }
}

String _clock() {
  final now = DateTime.now();
  return '${now.hour.toString().padLeft(2, '0')}:'
      '${now.minute.toString().padLeft(2, '0')}';
}

String _spell(int minutes) {
  if (minutes < 60) return '$minutes minute${minutes == 1 ? '' : 's'}';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  final h = '$hours hour${hours == 1 ? '' : 's'}';
  return rest == 0 ? h : '$h $rest min';
}

/// `2026-03-04` as `4 March 2026`. A date on a screen a member is reading is a
/// date, not a database column.
String _pretty(String iso) {
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return iso;
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  return '${parsed.day} ${tr(months[parsed.month - 1])} ${parsed.year}';
}

/// The server's refusal as a sentence: its dates written out, and a full stop.
String _sentence(String text) {
  final dated = text.trim().replaceAllMapped(
    RegExp(r'\b\d{4}-\d{2}-\d{2}\b'),
    (m) => _pretty(m[0]!),
  );
  if (dated.isEmpty) return dated;
  return dated.endsWith('.') ? dated : '$dated.';
}

/// What to say when a server sent a reason and no words for it.
String _fallbackMessage(String? reason) => switch (reason) {
  'frozen' => tr('Your membership is frozen'),
  'pending' => tr('Your membership is waiting for approval'),
  'cancelled' => tr('Your membership has been cancelled'),
  'no_gym' => tr('Your plan does not include the gym'),
  _ => tr('This card cannot be used at the door'),
};
