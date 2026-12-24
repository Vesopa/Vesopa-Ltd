// Vesopa Play's own notification on Android (owner, 2026-12-19): a media
// notification on its own channel, "Vesopa Play" (not the channel that brings
// order and staff notices), showing the song, its art and back / play / next,
// plus Android's media controls. Its buttons steer the venue's Spotify through
// the back office, whichever speaker is playing.
//
// While a TV shows the music (owner, 2026-12-24) it names that TV after the
// artist, and has one more button, Stop showing. That one is after back, play and
// next, in Android 13's fourth place; older Android, which shows only those
// three, is as it was.
//
// Android only: on iPhone and iPad the lock screen belongs to the app making
// the sound (the Spotify app, or Apple's MusicKit player inside Go), and iOS
// shows that by itself.

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cast.dart';
import 'play_state.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// The TV this device put the music on, or null.
@visibleForTesting
CastTv? musicOnTv() => VesopaCast.role == 'nowplaying' ? VesopaCast.on : null;

/// What the notification says and offers for [n].
@visibleForTesting
(MediaItem, List<MediaControl>) playNotice(PlayNow n, {CastTv? tv}) {
  final item = n.item!;
  final art = item['image'] as String?;
  return (
    MediaItem(
      id: '${item['uri'] ?? item['name']}',
      title: '${item['name']}',
      artist: [((item['artists'] as List?) ?? const []).join(', '), if (tv != null) tv.name].where((s) => s.isNotEmpty).join(' · '),
      album: [if (item['album'] != null) '${item['album']}', if (n.device != null) 'on ${n.device!['name']}'].join(' · '),
      duration: n.durationMs > 0 ? Duration(milliseconds: n.durationMs) : null,
      artUri: art == null ? null : Uri.parse(art),
    ),
    [
      MediaControl.skipToPrevious,
      n.playing ? MediaControl.pause : MediaControl.play,
      MediaControl.skipToNext,
      if (tv != null) MediaControl.custom(androidIcon: 'drawable/ic_tv_off', label: tr('Stop showing'), name: _stopShowing),
    ],
  );
}

const _stopShowing = 'stop_showing';

class _PlayHandler extends BaseAudioHandler {
  _PlayHandler(this._now);
  final PlayNowNotifier Function() _now;

  @override
  Future<void> play() => _now().toggle();
  @override
  Future<void> pause() => _now().toggle();
  @override
  Future<void> skipToNext() => _now().next();
  @override
  Future<void> skipToPrevious() => _now().previous();
  @override
  Future<void> seek(Duration position) => _now().seek(position.inMilliseconds);
  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    final tv = musicOnTv();
    if (name != _stopShowing || tv == null) return;
    try {
      await VesopaCast.stop(tv);
    } on CastFailure catch (_) {
      // It did not answer: the button is still there to press again.
    }
  }
  @override
  Future<void> stop() async {
    playbackState.add(playbackState.value.copyWith(playing: false, processingState: AudioProcessingState.idle));
  }

  void show(PlayNow n) {
    final item = n.item;
    if (item == null) {
      playbackState.add(PlaybackState(processingState: AudioProcessingState.idle, playing: false));
      return;
    }
    final (words, controls) = playNotice(n, tv: musicOnTv());
    mediaItem.add(words);
    playbackState.add(PlaybackState(
      controls: controls,
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: AudioProcessingState.ready,
      playing: n.playing,
      updatePosition: Duration(milliseconds: n.positionAt(DateTime.now())),
    ));
  }
}

/// Starts the notification the first time music plays (Android only) and keeps
/// it in step with [playNowProvider]. Call once from a widget that has a ref.
class PlayNotice {
  PlayNotice._();
  static _PlayHandler? _handler;
  static bool _starting = false;
  static PlayNow? _last;

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void follow(WidgetRef ref) {
    if (!supported) return;
    ref.listen<PlayNow>(playNowProvider, (_, n) async {
      _last = n;
      if (_handler == null) {
        // Only once something is playing, and while Go is on screen (Android
        // will not start a media service from the background).
        if (!n.playing || n.item == null || _starting) return;
        _starting = true;
        try {
          _handler = await AudioService.init(
            builder: () => _PlayHandler(() => ref.read(playNowProvider.notifier)),
            config: AudioServiceConfig(
              androidNotificationChannelId: 'com.vesopa.go.play',
              androidNotificationChannelName: 'Vesopa Play',
              androidNotificationChannelDescription: tr('The venue\'s music: what is playing, with back, play and next.'),
              // Vesopa Go's mark, in the TV and music colour, not a white square.
              androidNotificationIcon: 'drawable/ic_stat_go',
              notificationColor: const Color(0xFF6D45C4),
              androidStopForegroundOnPause: true,
            ),
          );
          // A TV took the music, or let it go, with the same song playing.
          VesopaCast.phase.addListener(() {
            final last = _last;
            if (last != null) _handler?.show(last);
          });
        } catch (_) {
          return;
        } finally {
          _starting = false;
        }
      }
      _handler?.show(n);
    });
  }
}
