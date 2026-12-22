import 'package:flutter/material.dart';

import '../data/licence.dart';
import 'package:vesopa_epos_display/l10n/tr.dart';

/// The Licence section, the same in every product's settings.
///
/// Four facts, because those are the four questions somebody actually asks:
/// which licence is this, which machine is it on, how long does it run, and is
/// anything about to stop working.
///
/// ONE FILE, FOUR APPS, for the same reason as data/licence.dart: four copies
/// of a panel is four places for the wording to drift, and the wording here is
/// read down a telephone to somebody in a venue.
class LicencePanel extends StatelessWidget {
  const LicencePanel({required this.state, this.onRefresh, super.key});

  /// Null while it is being fetched, or where the server could not answer.
  final LicenceState? state;
  final VoidCallback? onRefresh;

  static String _day(DateTime d) =>
      '${d.day} ${tr(const [
        'January', 'February', 'March', 'April', 'May', 'June',
        'July', 'August', 'September', 'October', 'November', 'December',
      ][d.month - 1])} ${d.year}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = state;

    /*
     * NOT AN ERROR, AND NOT SHOWN AS ONE.
     *
     * A server that could not be asked, or one too old to answer, is the
     * ordinary state of a venue with a flaky line — not a fault to alarm
     * somebody about on a settings page. It says what it knows, which is
     * nothing, and offers to ask again.
     */
    if (s == null) {
      return _Card(
        title: tr('Licence'),
        children: [
          Text(
            tr('The back office could not be asked about this licence just now.'),
            style: theme.textTheme.bodyMedium,
          ),
          if (onRefresh != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRefresh, child: Text(tr('Check again'))),
          ],
        ],
      );
    }

    final rows = <Widget>[];

    rows.add(_Row(
      label: tr('Licence key'),
      // A venue with no key is counted rather than keyed, which is most of them
      // and is not something to apologise for.
      value: s.keyPrefix == null ? tr('Not issued') : '${s.keyPrefix}…',
      note: s.keyLabel,
    ));

    rows.add(_Row(
      label: tr('Registered device'),
      value: s.device ?? tr('Not registered to a machine'),
    ));

    if (s.hasSubscription) {
      final ends = s.endsAt;
      rows.add(_Row(
        label: tr('Subscription'),
        value: s.status == 'active'
            ? tr('Active')
            : '${s.status![0].toUpperCase()}${s.status!.substring(1)}',
        note: ends == null ? null : tr('Ends {0}', [_day(ends)]),
      ));
    } else {
      rows.add(_Row(
        label: tr('Subscription'),
        value: tr('No limit set for this venue'),
      ));
    }

    if (s.limit != null) {
      rows.add(_Row(label: tr('Licensed devices'), value: '${s.limit}'));
    }

    return _Card(
      title: tr('Licence'),
      children: [
        ...rows,
        // The warning, and only while there is something to warn about. A
        // renewal notice that is always on screen is a notice nobody reads on
        // the day it matters.
        if (s.lapsing || s.notice != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            // A hold from Vesopa is not a subscription that ended, and
            // "please renew" would send a manager to the wrong place.
            child: Text(
              s.notice ??
                  tr('This subscription has ended. {0} keeps working until {1}, then it will stop. Please renew it.', [s.label, _day(s.renewBy!)]),
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
        ],
        if (onRefresh != null) ...[
          const SizedBox(height: 14),
          OutlinedButton(onPressed: onRefresh, child: Text(tr('Check again'))),
        ],
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.symmetric(vertical: 8),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              ...children,
            ],
          ),
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.note});
  final String label;
  final String value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.textTheme.bodySmall?.color,
            )),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: theme.textTheme.bodyMedium),
                if (note != null)
                  Text(note!, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown INSTEAD of the product when its licence has lapsed past its grace.
///
/// It names the venue's product and says what to do. A lock that only says
/// "unavailable" is a support call; this is somebody's till at seven in the
/// morning and the sentence has to be enough to act on without ringing anybody.
class LicenceLockedPage extends StatelessWidget {
  const LicenceLockedPage({required this.state, this.onRetry, super.key});

  final LicenceState state;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  state.held
                      ? tr('{0} is {1}', [state.label, state.paused == 'removed' ? tr('removed') : tr('paused')])
                      : tr('{0} is locked', [state.label]),
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 14),
                Text(
                  state.notice ??
                      tr('This venue\'s subscription for {0} has ended, so it can no longer be used.', [state.label.toLowerCase()]),
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 10),
                Text(
                  state.held
                      ? tr('This screen unlocks itself as soon as Vesopa turns it back on.')
                      : tr('Renew it in the Vesopa back office, or contact Vesopa. This screen unlocks itself as soon as the subscription is active again.'),
                  style: theme.textTheme.bodyMedium,
                ),
                if (state.endsAt != null && !state.held) ...[
                  const SizedBox(height: 10),
                  Text(
                    tr('Ended {0}.', [LicencePanel._day(state.endsAt!)]),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (onRetry != null) ...[
                  const SizedBox(height: 26),
                  FilledButton(onPressed: onRetry, child: Text(tr('Check again'))),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A strip along the top of a staff screen while Vesopa has paused or removed
/// this product: through its grace day, and on the till until the bill on
/// screen is finished.
///
/// Only on screens staff work at (the till, the kitchen). A customer display or
/// a kiosk shows it in its settings instead: "paused, contact Vesopa" is for
/// the venue, not for somebody buying a coffee.
class LicenceNoticeStrip extends StatelessWidget {
  const LicenceNoticeStrip({required this.state, super.key});

  final LicenceState? state;

  @override
  Widget build(BuildContext context) {
    final s = state;
    // Also while locked: the till holds its lock until the bill on screen is
    // paid or parked, and says why meanwhile.
    if (s == null || s.notice == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.errorContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.pause_circle_outline, size: 20, color: theme.colorScheme.onErrorContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  s.notice!,
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
