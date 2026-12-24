// Behind the gear of Vesopa Play: the accounts, the library, this device's own
// speaker, and Alexa.

import 'package:flutter/material.dart';

import '../../play/apple_music.dart';
import '../../play/audio_route.dart';
import '../theme.dart';
import 'play_alexa.dart' show showAlexa;
import 'play_bits.dart';
import 'play_library.dart';
import 'play_screens.dart' show playEchos, showScreens;
import 'play_speakers.dart';
import 'package:vesopa_go/l10n/tr.dart';

/// [context] is the page's: what a row opens stays when the sheet has gone.
Future<void> showPlaySettings(
  BuildContext context, {
  required Map<String, dynamic> status,
  required Map<String, dynamic>? alexa,
  required bool refused,
  required VoidCallback onSpotify,
  required VoidCallback onChangeSpotify,
  required void Function(String provider, String name) onDisconnect,
  required VoidCallback onOtherPhone,
  required VoidCallback onApple,
  required VoidCallback onAlexaChanged,
}) {
  bool has(String who, String what) => (status[who] as Map?)?[what] == true;
  final spotify = has('spotify', 'connected') && !refused;
  final apple = has('apple', 'connected');
  final account = '${(status['spotify'] as Map?)?['account'] ?? ''}';
  final linked = playList(alexa?['accounts']).isNotEmpty || playEchos(alexa).isNotEmpty;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (ctx) {
      Widget row(String key, Widget leading, String title, String? about, VoidCallback go, {Widget? trailing}) => ListTile(
            key: ValueKey('play-set-$key'),
            minTileHeight: 60,
            leading: SizedBox.square(dimension: 32, child: Center(child: leading)),
            title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            subtitle: about == null ? null : Text(about, style: TextStyle(fontSize: 15, color: ctx.playQuiet)),
            trailing: trailing ?? Icon(Icons.chevron_right_rounded, color: ctx.playQuiet),
            onTap: () {
              Navigator.pop(ctx);
              go();
            },
          );
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 16), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Semantics(header: true, child: Text(tr('Vesopa Play settings'), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
            ),
            if (has('configured', 'spotify')) ...[
              row('spotify', spotifyMark(ctx.goDark ? 'icon-white' : 'icon-black', height: 30), tr('Spotify'),
                  refused ? ((status['spotify'] as Map?)?['refused_why'] == 'vesopa' ? tr('Spotify has paused Vesopa Play') : tr('Spotify has not accepted this account yet. Change account.')) : !spotify ? tr('Connect on this device') : tr('{0} is connected. Change account.', [account.isEmpty ? tr('An account') : account]),
                  spotify || refused ? onChangeSpotify : onSpotify),
              if (spotify || refused) row('spotify-off', const Icon(Icons.link_off_rounded, size: 28), tr('Disconnect Spotify'), null, () => onDisconnect('spotify', tr('Spotify'))),
              row('phone', const Icon(Icons.qr_code_rounded, size: 28), tr('Connect with another phone'), tr('Show a code to scan'), onOtherPhone),
            ],
            if (has('configured', 'apple'))
              row('apple', Image.asset('assets/play/apple-music-icon.png', width: 32, height: 32, excludeFromSemantics: true), tr('Apple Music'),
                  apple ? tr('Connected') : AppleMusicOnDevice.native ? tr('Connect on this device') : tr('Plays in Apple\'s web player'), onApple),
            if (apple) row('apple-off', const Icon(Icons.link_off_rounded, size: 28), tr('Disconnect Apple Music'), null, () => onDisconnect('apple', tr('Apple Music'))),
            if (spotify) row('library', const Icon(Icons.library_music_rounded, size: 28), tr('Spotify library'), tr('Liked Songs, albums, playlists and the queue'), () => showPlayLibrary(context)),
            if (AudioRoutes.supported) row('speaker', const Icon(Icons.speaker_phone_rounded, size: 28), tr('This device\'s speaker'), tr('Bluetooth, AirPlay and volume'), () => showDeviceSpeaker(context)),
            row('screens', const Icon(Icons.cast_rounded, size: 28), tr('Screens and speakers'), tr('Google TVs, Echos and the venue\'s speakers'), () => showScreens(context)),
            row('alexa', ClipRRect(borderRadius: BorderRadius.circular(7), child: Image.asset('assets/play/alexa-logo.png', width: 32, height: 32, excludeFromSemantics: true)), tr('Alexa settings'),
                alexa == null ? tr('Needs the newest back office.') : linked ? tr('Alexa is connected') : tr('Connect Alexa'), () async {
              await showAlexa(context);
              onAlexaChanged();
            }),
          ]),
        ),
      );
    },
  );
}
