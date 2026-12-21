// Vesopa Play's own notification on Android (owner, 2026-12-19): a media
// notification on its own channel, "Vesopa Play" (not the channel that brings
// order and staff notices), showing the song, its art and back / play / next,
// plus Android's media controls. Its buttons steer the venue's Spotify through
// the back office, whichever speaker is playing.
//
// Android only: on iPhone and iPad the lock screen belongs to the app making
// the sound (the Spotify app, or Apple's MusicKit player inside Go), and iOS
// shows that by itself.

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'play_state.dart';
import 'package:vesopa_go/l10n/tr.dart';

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
  Future<void> stop() async {
    playbackState.add(playbackState.value.copyWith(playing: false, processingState: AudioProcessingState.idle));
  }

  void show(PlayNow n) {
    final item = n.item;
    if (item == null) {
      playbackState.add(PlaybackState(processingState: AudioProcessingState.idle, playing: false));
      return;
    }
    final art = item['image'] as String?;
    mediaItem.add(MediaItem(
      id: '${item['uri'] ?? item['name']}',
      title: '${item['name']}',
      artist: ((item['artists'] as List?) ?? const []).join(', '),
      album: [if (item['album'] != null) '${item['album']}', if (n.device != null) 'on ${n.device!['name']}'].join(' · '),
      duration: n.durationMs > 0 ? Duration(milliseconds: n.durationMs) : null,
      artUri: art == null ? null : Uri.parse(art),
    ));
    playbackState.add(PlaybackState(
      controls: [MediaControl.skipToPrevious, n.playing ? MediaControl.pause : MediaControl.play, MediaControl.skipToNext],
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

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void follow(WidgetRef ref) {
    if (!supported) return;
    ref.listen<PlayNow>(playNowProvider, (_, n) async {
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
              androidNotificationIcon: 'mipmap/ic_launcher',
              androidStopForegroundOnPause: true,
            ),
          );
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
