/// Setting the customer display up, from the till.
///
/// The display is a separate application with its own window and its own
/// settings screen, and for a while that was the only place to configure it.
/// That is wrong for the venue: the manager is standing at the till, the
/// display is a screen facing the other way with no keyboard in front of it,
/// and "go round the counter and press the small cog" is not a setup procedure.
///
/// So the till owns the settings, and this is the channel.
///
/// TWO FILES, THE SAME WAY THE BASKET TRAVELS
///
/// Both live in the folder the two applications already share — see
/// [customerDisplayDirectory]. No socket, no port, no shared process, for
/// exactly the reasons given at the top of `customer_display.dart`.
///
///   * `settings.json` — written here, read by the display. The till is the
///     authority: whatever is in this file is what the display does.
///   * `status.json`   — written by the display, read here. What it is actually
///     doing, and which monitors it can see, so the till can offer them by name
///     instead of asking somebody to guess.
///
/// The status file is why the till's screen picker can work at all. The till
/// cannot enumerate the display's monitors — on a two-machine setup they are
/// not even its own — so it asks the display to say, and offers back what it
/// was told.
library;

import 'dart:convert';
import 'dart:io';

import 'customer_display.dart';
import 'display_link.dart';
import 'package:vesopa_epos/l10n/tr.dart';

/// The shape of both files. A reader seeing a higher one leaves the file alone
/// rather than half-applying it.
const displayControlFormat = 1;

const displayControlFile = 'settings.json';
const displayStatusFile = 'status.json';

/// Field readers that never throw.
///
/// A cast would: `raw['idle_seconds'] as num?` on a string throws, and the
/// whole file goes with it. These fall back one field at a time, so a settings
/// file with one bad number in it still sets the other six things — which is
/// the documented promise of [DisplayControl.fromJson].
String _str(Object? value, String fallback) =>
    value is String ? value : fallback;

int _int(Object? value, int fallback) =>
    value is num ? value.toInt() : fallback;

bool _bool(Object? value, {required bool fallback}) =>
    value is bool ? value : fallback;

/// How the customer display should behave. The till's copy is the real one.
class DisplayControl {
  const DisplayControl({
    this.advertFolder = '',
    this.idleSeconds = 45,
    this.dwellSeconds = 12,
    this.showPrices = true,
    this.thankYou = 'Thank you',
    this.thankYouSeconds = 20,
    this.screenKey = '',
    this.fullScreen = true,
    this.advertVolume = 0,
    this.billOnRight = false,
    this.billShare = 50,
    this.fillScreen = false,
    this.standingMessage = '',
    this.customerQr = '',
    this.customerQrCaption = 'Scan to join',
    this.childLock = false,
    this.screenSize = 'auto',
    this.zoom = 100,
    this.touch = true,
    this.tiles = const [],
    this.tilePlace = 'bottom',
    this.welcomeText = '',
    this.specialTitle = '',
    this.specialText = '',
  });

  /// BIG SCREENS (2026-10-17): "Customer Display we are using a big screen on
  /// a pub". All off by default, so a counter display is what it was.
  ///
  /// A preset: auto, monitor, tv32, tv43, tv55, tv65, tv75, tv100.
  final String screenSize;

  /// A percentage on top of [screenSize], 50 to 300.
  final int zoom;

  /// Whether the display reacts to touch at all. Off for a TV nobody can
  /// reach; this till runs it.
  final bool touch;

  /// The tiles that are on, in order (clock, date, welcome, special, qr,
  /// cards, total), and where they go: 'bottom' or 'side'.
  final List<String> tiles;
  final String tilePlace;

  /// What the welcome and special tiles say.
  final String welcomeText;
  final String specialTitle;
  final String specialText;

  /// A folder of pictures and clips on the display's machine.
  final String advertFolder;

  /// With a bill on screen and nothing rung up for this long, the adverts take
  /// the whole screen. Zero means never.
  final int idleSeconds;

  /// How long each still advert stays up.
  final int dwellSeconds;

  /// Whether a price is shown against each line. The total always is.
  final bool showPrices;

  /// What the screen says once a sale has been paid for.
  final String thankYou;

  /// How long that message stays up before the adverts take the screen back.
  ///
  /// Its own number rather than [idleSeconds]. Idle asks how long a bill nobody
  /// is adding to stays up — generously, because the clerk is mid-conversation
  /// and the bill is still live. This asks how long the total stays up after
  /// the money has changed hands, which is a customer checking their change and
  /// then walking away: the venue's answer is twenty seconds, not forty-five.
  ///
  /// Zero holds it until the next sale. Ringing anything up before it expires
  /// shows the new sale at once and needs no rule of its own — the basket the
  /// display is reading has changed, and is no longer paid.
  final int thankYouSeconds;

  /// Which monitor, by the key the display reported in its status. Empty means
  /// "wherever the window opens" — see the display's `data/screens.dart`.
  final String screenKey;

  /// Fill that screen, with no title bar and nothing to drag.
  final bool fullScreen;

  /// How loud video adverts play, 0 to 100.
  ///
  /// **Silent by default, and that is the right default.** A screen on a bar
  /// counter playing a soundtrack at the person waiting to be served is a
  /// complaint, not a feature — so sound is something a venue turns on for a
  /// room where it makes sense, not something they discover and have to
  /// switch off.
  final int advertVolume;

  /// Which side of the screen the bill is on.
  ///
  /// Which side is right depends on where the customer stands relative to the
  /// till, and that is a property of the counter, not of the software.
  final bool billOnRight;

  /// How much of the screen's width the bill takes, as a percentage.
  ///
  /// A venue whose adverts are portrait posters wants a narrow bill; one
  /// ringing up long rounds wants a wide one. Clamped when it is applied
  /// rather than here, so a hand-edited file cannot produce a bill with no
  /// width at all.
  final int billShare;

  /// A code for the customer to point their phone at, or empty for none.
  ///
  /// Whatever the venue wants it to be: a sign-up page, a wallet pass, a review
  /// link. Neither this application nor the display knows or cares what it
  /// means — the display draws the square and this carries the string.
  ///
  /// The moment it earns its keep is narrow and worth naming: a customer
  /// watching their round go up is the one person in the day who is looking at
  /// that screen with a phone already in their hand.
  final String customerQr;

  /// The line under it. A code with no instruction beside it is a square nobody
  /// points a phone at.
  final String customerQrCaption;

  /// Whether adverts fill the panel, cropping to fit, instead of sitting inside
  /// it with bars around them.
  ///
  /// Off by default: cropping a poster that has a phone number along the bottom
  /// cuts the phone number off, and that is a worse first impression than a
  /// letterbox.
  final bool fillScreen;

  /// A line the venue sets, shown across the bottom of the adverts.
  ///
  /// For the thing the staff would otherwise have to say to everybody — "Ask
  /// about our loyalty card", "Kitchen closes at nine". Empty shows nothing at
  /// all rather than an empty strip.
  final String standingMessage;

  /// Whether the customer screen ignores being touched.
  ///
  /// A customer display sits at hand height on a counter, and the people
  /// nearest it are queueing children, somebody leaning on it while they find
  /// their card, and a cloth at the end of the night. Any of those brings its
  /// status bars up; a determined one gets into its settings and points it at
  /// an empty folder.
  ///
  /// Set from here and only from here. A lock the locked screen can undo is not
  /// a lock, which is why the display has no switch for it of its own.
  final bool childLock;

  DisplayControl copyWith({
    String? advertFolder,
    int? idleSeconds,
    int? dwellSeconds,
    bool? showPrices,
    String? thankYou,
    int? thankYouSeconds,
    String? screenKey,
    bool? fullScreen,
    int? advertVolume,
    bool? billOnRight,
    int? billShare,
    bool? fillScreen,
    String? standingMessage,
    String? customerQr,
    String? customerQrCaption,
    bool? childLock,
    String? screenSize,
    int? zoom,
    bool? touch,
    List<String>? tiles,
    String? tilePlace,
    String? welcomeText,
    String? specialTitle,
    String? specialText,
  }) => DisplayControl(
    advertFolder: advertFolder ?? this.advertFolder,
    idleSeconds: idleSeconds ?? this.idleSeconds,
    dwellSeconds: dwellSeconds ?? this.dwellSeconds,
    showPrices: showPrices ?? this.showPrices,
    thankYou: thankYou ?? this.thankYou,
    thankYouSeconds: thankYouSeconds ?? this.thankYouSeconds,
    screenKey: screenKey ?? this.screenKey,
    fullScreen: fullScreen ?? this.fullScreen,
    advertVolume: advertVolume ?? this.advertVolume,
    billOnRight: billOnRight ?? this.billOnRight,
    billShare: billShare ?? this.billShare,
    fillScreen: fillScreen ?? this.fillScreen,
    standingMessage: standingMessage ?? this.standingMessage,
    customerQr: customerQr ?? this.customerQr,
    customerQrCaption: customerQrCaption ?? this.customerQrCaption,
    childLock: childLock ?? this.childLock,
    screenSize: screenSize ?? this.screenSize,
    zoom: zoom ?? this.zoom,
    touch: touch ?? this.touch,
    tiles: tiles ?? this.tiles,
    tilePlace: tilePlace ?? this.tilePlace,
    welcomeText: welcomeText ?? this.welcomeText,
    specialTitle: specialTitle ?? this.specialTitle,
    specialText: specialText ?? this.specialText,
  );

  Map<String, Object?> toJson() => {
    'format': displayControlFormat,
    'updated_at': DateTime.now().toIso8601String(),
    'advert_folder': advertFolder,
    'idle_seconds': idleSeconds,
    'dwell_seconds': dwellSeconds,
    'show_prices': showPrices,
    'thank_you': thankYou,
    'thank_you_seconds': thankYouSeconds,
    'screen_key': screenKey,
    'full_screen': fullScreen,
    'advert_volume': advertVolume,
    'bill_on_right': billOnRight,
    'bill_share': billShare,
    'fill_screen': fillScreen,
    'standing_message': standingMessage,
    'customer_qr': customerQr,
    'customer_qr_caption': customerQrCaption,
    'child_lock': childLock,
    'screen_size': screenSize,
    'zoom': zoom,
    'touch': touch,
    'tiles': tiles,
    'tile_place': tilePlace,
    'welcome_text': welcomeText,
    'special_title': specialTitle,
    'special_text': specialText,
  };

  /// Null when the file is from a newer till than this build understands.
  ///
  /// Every other malformed field falls back to its default rather than
  /// rejecting the file. A settings file with one bad number in it should still
  /// set the other six things.
  static DisplayControl? fromJson(Object? raw) {
    if (raw is! Map) return null;
    if (_int(raw['format'], 0) > displayControlFormat) {
      return null;
    }
    return DisplayControl(
      advertFolder: _str(raw['advert_folder'], ''),
      idleSeconds: _int(raw['idle_seconds'], 45),
      dwellSeconds: _int(raw['dwell_seconds'], 12),
      showPrices: _bool(raw['show_prices'], fallback: true),
      thankYou: _str(raw['thank_you'], tr('Thank you')),
      thankYouSeconds: _int(raw['thank_you_seconds'], 20),
      screenKey: _str(raw['screen_key'], ''),
      fullScreen: _bool(raw['full_screen'], fallback: true),
      advertVolume: _int(raw['advert_volume'], 0),
      billOnRight: _bool(raw['bill_on_right'], fallback: false),
      billShare: _int(raw['bill_share'], 50),
      fillScreen: _bool(raw['fill_screen'], fallback: false),
      standingMessage: _str(raw['standing_message'], ''),
      customerQr: _str(raw['customer_qr'], ''),
      customerQrCaption: _str(raw['customer_qr_caption'], tr('Scan to join')),
      // Absent means unlocked. A settings file written by an older till has
      // never heard of this, and the wrong way to read its silence is as
      // "lock every screen in the building".
      childLock: _bool(raw['child_lock'], fallback: false),
      screenSize: _str(raw['screen_size'], 'auto'),
      zoom: _int(raw['zoom'], 100).clamp(50, 300),
      touch: _bool(raw['touch'], fallback: true),
      tiles: [
        for (final t in (raw['tiles'] is List ? raw['tiles'] as List : const []))
          if (t is String && t.isNotEmpty) t,
      ],
      tilePlace: _str(raw['tile_place'], 'bottom'),
      welcomeText: _str(raw['welcome_text'], ''),
      specialTitle: _str(raw['special_title'], ''),
      specialText: _str(raw['special_text'], ''),
    );
  }
}

/// A monitor the display can see, as it described it.
class DisplayScreenOption {
  const DisplayScreenOption({required this.key, required this.label});

  final String key;
  final String label;

  Map<String, Object?> toJson() => {'key': key, 'label': label};

  static DisplayScreenOption? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['key'];
    final label = raw['label'];
    if (key is! String || key.isEmpty) return null;
    return DisplayScreenOption(
      key: key,
      label: label is String && label.isNotEmpty ? label : key,
    );
  }
}

/// What the display says it is doing.
class DisplayStatus {
  const DisplayStatus({
    required this.updatedAt,
    this.appVersion = '',
    this.following = '',
    this.screens = const [],
    this.screenKey = '',
    this.fullScreen = false,
    this.advertCount = 0,
    this.childLock = false,
    this.width = 0,
    this.height = 0,
    this.screenSize = 'auto',
    this.zoom = 100,
    this.touch = true,
    this.tiles = const [],
    this.tilesSupported = const [],
    this.link = 'file',
    this.strayTouchAt,
  });

  /// When a finger last touched a display whose customers are not meant to
  /// touch it: a touch meant for this till that Windows sent to the other
  /// monitor (Pontardawe RFC's lounge, 2026-11-30). Null from displays before
  /// 1.7.13 and when nothing has touched it.
  final DateTime? strayTouchAt;

  /// What the big-screen settings actually are over there, and the tiles that
  /// build can draw (empty on a display before 1.7.0, which has none).
  final String screenSize;
  final int zoom;
  final bool touch;
  final List<String> tiles;
  final List<String> tilesSupported;

  /// How this till is reaching it: 'local' (WebSocket on this PC), 'cloud'
  /// (through the back office) or 'file'.
  final String link;

  /// By the display's clock. Used only to decide whether it is still running.
  final DateTime updatedAt;

  final String appVersion;

  /// The basket file the display resolved. Shown on the till so a display
  /// following the wrong till is visible rather than merely wrong.
  final String following;

  final List<DisplayScreenOption> screens;
  final String screenKey;
  final bool fullScreen;
  final int advertCount;

  /// Whether the lock is actually on over there, as opposed to having been
  /// asked for. The two differ for as long as it takes the file to be picked
  /// up, and a lock indicator that lies for two seconds is a lock indicator
  /// nobody trusts.
  final bool childLock;

  /// The size the display's window is actually running at, in logical pixels.
  ///
  /// Not the same question as what its monitor could do: a display left
  /// windowed on a 4K panel reports 1280x720, and that is the number a manager
  /// needs to see before they wonder why the bill looks small.
  final int width;
  final int height;

  /// What to print beside the screen's name on the till. Empty while the
  /// display has not reported a size — an older build, or one that has only
  /// just started — so the till says nothing rather than "0 x 0".
  String get runningAt => width > 0 && height > 0 ? '$width x $height' : '';

  /// Whether the display is running.
  ///
  /// It writes its status every few seconds, so a minute of silence is a
  /// display that has been closed or has fallen over. Short, unlike the
  /// basket's staleness window, because this one is read by a manager who is
  /// standing there setting the thing up and wants to know now.
  bool get isLive => DateTime.now().difference(updatedAt).inMinutes < 1;

  Map<String, Object?> toJson() => {
    'format': displayControlFormat,
    'updated_at': updatedAt.toIso8601String(),
    'app_version': appVersion,
    'following': following,
    'screens': [for (final screen in screens) screen.toJson()],
    'screen_key': screenKey,
    'full_screen': fullScreen,
    'advert_count': advertCount,
    'child_lock': childLock,
    'width': width,
    'height': height,
    'screen_size': screenSize,
    'zoom': zoom,
    'touch': touch,
    'tiles': tiles,
    'tiles_supported': tilesSupported,
    'link': link,
    if (strayTouchAt != null) 'stray_touch_at': strayTouchAt!.toIso8601String(),
  };

  static DisplayStatus? fromJson(Object? raw) {
    if (raw is! Map) return null;
    if (_int(raw['format'], 0) > displayControlFormat) {
      return null;
    }
    return DisplayStatus(
      // A status with no usable timestamp is treated as ancient, not as new:
      // the till would otherwise report a display that is not there as live.
      updatedAt: DateTime.tryParse(_str(raw['updated_at'], '')) ??
          DateTime(1970),
      appVersion: _str(raw['app_version'], ''),
      following: _str(raw['following'], ''),
      screens: [
        for (final screen in (raw['screens'] as List?) ?? const [])
          ?DisplayScreenOption.fromJson(screen),
      ],
      screenKey: _str(raw['screen_key'], ''),
      fullScreen: _bool(raw['full_screen'], fallback: false),
      advertCount: _int(raw['advert_count'], 0),
      childLock: _bool(raw['child_lock'], fallback: false),
      width: _int(raw['width'], 0),
      height: _int(raw['height'], 0),
      screenSize: _str(raw['screen_size'], 'auto'),
      zoom: _int(raw['zoom'], 100),
      touch: _bool(raw['touch'], fallback: true),
      tiles: [
        for (final t in (raw['tiles'] is List ? raw['tiles'] as List : const []))
          if (t is String) t,
      ],
      tilesSupported: [
        for (final t in (raw['tiles_supported'] is List ? raw['tiles_supported'] as List : const []))
          if (t is String) t,
      ],
      link: _str(raw['link'], 'file'),
      strayTouchAt: DateTime.tryParse(_str(raw['stray_touch_at'], '')),
    );
  }
}

/// Read what the till has set, or the defaults if it has never set anything.
///
/// Defaults rather than null, so the settings screen opens on a sensible form
/// on a till that has never had a display attached.
Future<DisplayControl> readDisplayControl({Directory? override}) async {
  try {
    final folder = await customerDisplayDirectory(override: override);
    if (folder == null) return const DisplayControl();

    final file = File('${folder.path}/$displayControlFile');
    if (!await file.exists()) return const DisplayControl();

    return DisplayControl.fromJson(jsonDecode(await file.readAsString())) ??
        const DisplayControl();
  } catch (_) {
    return const DisplayControl();
  }
}

/// Write what the display should do.
///
/// Atomic, for the same reason the basket is: the reader is a different process
/// and a half-written settings file is a display that has applied three of its
/// seven settings.
///
/// Returns whether it was written, so the till's settings screen can say
/// plainly that it could not be saved rather than appearing to have saved it.
Future<bool> writeDisplayControl(
  DisplayControl control, {
  Directory? override,
}) async {
  try {
    final folder = await customerDisplayDirectory(override: override);
    if (folder == null) return false;

    // Over the live link first: on screen the moment the manager changes it.
    if (override == null) DisplayLinkHub.instance.sendControl(control.toJson());

    final file = File('${folder.path}/$displayControlFile');
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(control.toJson()), flush: true);
    await temp.rename(file.path);
    return true;
  } catch (_) {
    return false;
  }
}

/// Take any customer's code off the screen, leaving everything else alone.
///
/// Called when the till starts. The sheet that puts a code up takes it down
/// again when it closes, which covers every graceful exit and nothing else — a
/// till that is killed, crashes, or loses power while a code is up leaves that
/// customer's code on a screen facing the room, and nobody watches a customer
/// display for faults.
///
/// A no-op when there is nothing up, so it costs one read on a machine with no
/// display attached and never writes a file that did not already exist.
Future<bool> clearCustomerCode({Directory? override}) async {
  try {
    final current = await readDisplayControl(override: override);
    if (current.customerQr.isEmpty) return true;
    return await writeDisplayControl(
      current.copyWith(customerQr: '', customerQrCaption: ''),
      override: override,
    );
  } catch (_) {
    return false;
  }
}

/// Read what the display last said about itself, or null if it has never said
/// anything — a display that has not been installed, or has never been run.
Future<DisplayStatus?> readDisplayStatus({Directory? override}) async {
  try {
    final folder = await customerDisplayDirectory(override: override);
    if (folder == null) return null;

    final file = File('${folder.path}/$displayStatusFile');
    if (!await file.exists()) return null;

    return DisplayStatus.fromJson(jsonDecode(await file.readAsString()));
  } catch (_) {
    return null;
  }
}
