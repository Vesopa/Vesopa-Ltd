// The controls of Vesopa Play, the same for Spotify and Apple Music: shuffle,
// back, play, next and repeat; the place in the song; how loud; the account.
//
// Nothing here goes away (owner, 2026-12-23: "I think the volume button and lot
// of buttons are missing"). A control that cannot work just now looks it, and
// says why when it is touched or read out: give it a [why].

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';
import 'play_bits.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// One round key. With a [why] it is faded, and touching it says why.
class PlayKey extends StatelessWidget {
  const PlayKey({super.key, required this.icon, required this.name, required this.onTap, this.why, this.on, this.size = 56, this.iconSize = 34});
  final IconData icon;
  final String name;
  final VoidCallback onTap;
  final String? why;

  /// Shuffle and repeat: whether it is on. Null for a key that only acts.
  final bool? on;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colour = why != null ? context.playQuiet.withValues(alpha: 0.5) : on == true ? context.playInk : context.goText;
    final go = why == null ? onTap : () => playSay(context, why!);
    return Semantics(
      container: true,
      button: true,
      enabled: why == null,
      toggled: on,
      label: name,
      hint: why,
      onTap: go,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: Stack(alignment: Alignment.center, children: [
          Positioned.fill(
            child: IconButton(iconSize: iconSize, padding: EdgeInsets.zero, style: IconButton.styleFrom(foregroundColor: colour), tooltip: name, onPressed: go, icon: Icon(icon)),
          ),
          // On is said by more than a colour.
          if (on == true) Positioned(bottom: 5, child: IgnorePointer(child: Container(width: 5, height: 5, decoration: BoxDecoration(color: colour, shape: BoxShape.circle)))),
        ]),
      ),
    );
  }
}

/// Shuffle, back, play or pause (large, in Vesopa's lime), next, repeat.
class PlayButtons extends StatelessWidget {
  const PlayButtons({
    super.key,
    required this.playing,
    required this.onPlay,
    required this.onBack,
    required this.onNext,
    required this.shuffle,
    required this.onShuffle,
    required this.repeat,
    required this.onRepeat,
    this.busy = false,
    this.playWhy,
    this.skipWhy,
    this.modeWhy,
    this.centred = false,
    this.spread = false,
    this.low = false,
  });
  final bool playing;
  final bool busy;
  final VoidCallback onPlay, onBack, onNext;
  final bool shuffle;
  final ValueChanged<bool> onShuffle;

  /// 'off', 'context' (all of it) or 'track'; a touch goes to the next one.
  final String repeat;
  final ValueChanged<String> onRepeat;

  /// Why play, back and next, or shuffle and repeat, cannot work just now.
  final String? playWhy, skipWhy, modeWhy;
  final bool centred;

  /// From one side of the room to the other, as in the bar.
  final bool spread;

  /// The bar of a page with little height: a smaller Play, still 60.
  final bool low;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final tight = low || box.maxWidth < 72 + 4 * 56;
        final side = tight ? 48.0 : 56.0;
        final main = tight ? (box.maxWidth - 4 * side).clamp(48.0, low ? 60.0 : 64.0) : 72.0;
        final gap = ((box.maxWidth - main - 4 * side) / 4).clamp(0.0, spread ? 40.0 : 14.0);
        final go = playWhy == null ? onPlay : () => playSay(context, playWhy!);
        final next = switch (repeat) { 'off' => 'context', 'context' => 'track', _ => 'off' };
        return Row(mainAxisAlignment: centred ? MainAxisAlignment.center : MainAxisAlignment.start, children: [
          PlayKey(key: const ValueKey('play-shuffle'), icon: Icons.shuffle_rounded, name: shuffle ? tr('Shuffle is on') : tr('Shuffle'), on: shuffle, why: modeWhy, size: side, iconSize: 26, onTap: () => onShuffle(!shuffle)),
          SizedBox(width: gap),
          PlayKey(key: const ValueKey('play-back'), icon: Icons.skip_previous_rounded, name: tr('Back one song'), why: skipWhy, size: side, onTap: onBack),
          SizedBox(width: gap),
          Semantics(
            container: true,
            button: true,
            enabled: playWhy == null,
            label: playing ? tr('Pause') : tr('Play'),
            hint: playWhy,
            onTap: go,
            excludeSemantics: true,
            child: SizedBox.square(
              dimension: main,
              child: IconButton.filled(
                key: const ValueKey('play-toggle'),
                style: IconButton.styleFrom(
                  backgroundColor: playWhy == null ? Tp.brandLime : context.playLine,
                  foregroundColor: playWhy == null ? GoPalette.lime.on : context.playQuiet,
                ),
                iconSize: main * 0.56,
                padding: EdgeInsets.zero,
                tooltip: playing ? tr('Pause') : tr('Play'),
                onPressed: go,
                icon: busy
                    ? SizedBox.square(dimension: main * 0.4, child: CircularProgressIndicator(strokeWidth: 3, color: GoPalette.lime.on))
                    : Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              ),
            ),
          ),
          SizedBox(width: gap),
          PlayKey(key: const ValueKey('play-next'), icon: Icons.skip_next_rounded, name: tr('Next song'), why: skipWhy, size: side, onTap: onNext),
          SizedBox(width: gap),
          PlayKey(
            key: const ValueKey('play-repeat'),
            icon: repeat == 'track' ? Icons.repeat_one_rounded : Icons.repeat_rounded,
            name: switch (repeat) { 'context' => tr('Repeats all of it'), 'track' => tr('Repeats this song'), _ => tr('Repeat') },
            on: repeat != 'off',
            why: modeWhy,
            size: side,
            iconSize: 26,
            onTap: () => onRepeat(next),
          ),
        ]);
      });
}

/// Where the song is, with its times. With no song it lies still.
class PlaySeek extends StatelessWidget {
  const PlaySeek({super.key, required this.at, required this.of, this.still = false, required this.onChanged, required this.onChangeEnd});

  /// The song only would play: its length is known, its line does not move yet.
  final bool still;

  /// In milliseconds; [of] is 0 while nothing plays.
  final int at, of;
  final ValueChanged<double> onChanged, onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 15, color: context.playQuiet, fontFeatures: Tp.tabular);
    final song = of > 0 && !still;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Row(children: [
        ExcludeSemantics(child: Text(playClock(song ? at.clamp(0, of) : 0), style: style)),
        const SizedBox(width: 12),
        Expanded(
          child: PlaySlider(
            key: const ValueKey('play-seek'),
            label: tr('Place in the song'),
            words: (v) => song ? tr('{0} of {1}', [playClock(v.round()), playClock(of)]) : tr('Nothing playing'),
            value: song ? at.toDouble() : 0,
            max: song ? of.toDouble() : 1,
            onChanged: song ? onChanged : null,
            onChangeEnd: song ? onChangeEnd : null,
          ),
        ),
        const SizedBox(width: 12),
        ExcludeSemantics(child: Text(playClock(of), style: style)),
      ]),
    );
  }
}

/// How loud. [value] is 0 to 1, or null while it is not known; with a [why] the
/// line lies still and the reason stands under it.
class PlayLoudness extends StatelessWidget {
  const PlayLoudness({super.key, this.sliderKey, required this.value, this.of, this.why, this.onChanged, this.onChangeEnd, this.thick = false});
  final Key? sliderKey;

  /// The bar's: a broad line between a quiet and a loud speaker, no number.
  final bool thick;
  final double? value;

  /// Whose volume it is, when that is not the speaker named beside it.
  final String? of;
  final String? why;
  final ValueChanged<double>? onChanged, onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final v = value;
    final shut = why != null || v == null;
    final number = v == null ? '–' : '${(v * 100).round()}';
    final quiet = TextStyle(fontSize: 16, color: context.playQuiet, fontFeatures: Tp.tabular);
    final under = why ?? of;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(shut ? Icons.volume_mute_rounded : thick ? Icons.volume_down_rounded : Icons.volume_up_rounded, size: thick ? 28 : 24, color: thick ? context.goText : context.playQuiet),
        const SizedBox(width: 12),
        Expanded(
          child: PlaySlider(
            key: sliderKey,
            label: [tr('Volume'), ?of].join(', '),
            words: (x) => '${(x * 100).round()}%',
            value: v ?? 0,
            max: 1,
            onChanged: shut ? null : onChanged,
            onChangeEnd: shut ? null : onChangeEnd,
            thick: thick,
          ),
        ),
        SizedBox(width: thick ? 6 : 12),
        if (thick && MediaQuery.sizeOf(context).width >= 1000) Icon(Icons.volume_up_rounded, size: 28, color: context.goText),
        if (!thick) ExcludeSemantics(child: ConstrainedBox(constraints: const BoxConstraints(minWidth: 26), child: Text(number, textAlign: TextAlign.end, style: quiet))),
      ]),
      if (under != null) Text(under, style: TextStyle(fontSize: 15, height: 1.3, color: context.playQuiet)),
    ]);
  }
}

/// The speaker, and how loud: side by side where there is room.
class SpeakerAndVolume extends StatelessWidget {
  const SpeakerAndVolume({super.key, required this.speaker, required this.volume});
  final Widget speaker, volume;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => box.maxWidth / context.playText >= 520
            ? Row(children: [Expanded(child: speaker), const SizedBox(width: 24), Expanded(child: volume)])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [speaker, const SizedBox(height: 4), volume]),
      );
}

/// Spotify said no to the account: once, in plain words, with two ways out.
class SpotifyRefusedNotice extends StatelessWidget {
  const SpotifyRefusedNotice({super.key, this.account, this.byVesopa = false, required this.onOther, required this.onTryAgain});

  /// Null: Spotify often gives no name for an account it refuses.
  final String? account;

  /// Spotify stopped Vesopa Play itself: no other account would help.
  final bool byVesopa;
  final VoidCallback onOther;
  final VoidCallback onTryAgain;

  @override
  Widget build(BuildContext context) {
    final dark = context.goDark;
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 16, fontWeight: FontWeight.w700);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const ValueKey('spotify-refused'),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(color: dark ? const Color(0xFF3A2E12) : const Color(0xFFFFF3D6), borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(byVesopa ? tr('Spotify has paused Vesopa Play') : (account ?? '').isEmpty ? tr('Spotify has not accepted this account yet') : tr('Spotify has not accepted {0} yet', [account!]), style: const TextStyle(fontSize: 18, height: 1.25, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(byVesopa ? tr('Your account is fine. Vesopa has to renew its own Spotify Premium; it then works again by itself.') : tr('Its music and speakers cannot be used here until it does.'), style: const TextStyle(fontSize: 16, height: 1.35)),
          const SizedBox(height: 10),
          Wrap(spacing: 10, runSpacing: 8, children: [
            if (byVesopa) OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), textStyle: style), onPressed: onTryAgain, child: Text(tr('Try again')))
            else ...[
              FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(48, 48), textStyle: style), onPressed: onOther, child: Text(tr('Use another account'))),
              OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), textStyle: style), onPressed: () => showSpotifyFix(context, onTryAgain: onTryAgain), child: Text(tr('How to fix'))),
            ],
          ]),
        ]),
      ),
    );
  }
}

/// Change account, where the Spotify app is on the device: true for the account
/// it is signed in to, false for another one, null when closed.
Future<bool?> askWhichSpotify(BuildContext context) => showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) {
        Widget row(bool app, IconData icon, String title, String about) => ListTile(
              key: ValueKey('spotify-which-${app ? 'app' : 'other'}'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
              leading: Icon(icon, size: 28),
              title: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              subtitle: Text(about, style: TextStyle(fontSize: 15, color: ctx.playQuiet)),
              trailing: Icon(Icons.chevron_right_rounded, color: ctx.playQuiet),
              onTap: () => Navigator.pop(ctx, app),
            );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), child: Semantics(header: true, child: Text(tr('Which Spotify account?'), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)))),
              row(true, Icons.open_in_new_rounded, tr('The one in the Spotify app'), tr('Opens the Spotify app on this device, then comes back here')),
              row(false, Icons.person_add_alt_1_rounded, tr('A different account'), tr('Sign in to it on Spotify\'s own page')),
            ]),
          ),
        );
      },
    );

/// "How to fix", for a refused account.
Future<void> showSpotifyFix(BuildContext context, {required VoidCallback onTryAgain}) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, child: Text(tr('Use this Spotify account'), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
            const SizedBox(height: 8),
            Text(tr('Spotify only allows accounts Vesopa has added. Ask Vesopa to add this account\'s email, then try again.'), style: const TextStyle(fontSize: 17, height: 1.4)),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () => launchUrl(Uri(scheme: 'mailto', path: 'support@vesopa.com', query: 'subject=${Uri.encodeComponent('Vesopa Play: please add my Spotify account')}')),
              icon: const Icon(Icons.mail_rounded),
              label: Text(tr('Email Vesopa')),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(ctx);
                onTryAgain();
              },
              child: Text(tr('Try again')),
            ),
          ]),
        ),
      ),
    );

/// Disconnect: asked once.
Future<bool> sureToDisconnect(BuildContext context, String name) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Disconnect {0}?', [name])),
        content: Text(tr('It is disconnected for the whole venue. You can connect again at any time.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(key: const ValueKey('play-disconnect-yes'), onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Disconnect'))),
        ],
      ),
    ) ??
    false;
