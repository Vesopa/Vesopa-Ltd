import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api.dart';
import '../data/brand.dart';
import '../data/preferences.dart';
import '../data/session.dart';
import '../data/venue_style.dart';
import '../platform/push.dart';
import '../platform/wallet.dart';
import 'account_page.dart';
import 'venue_intro.dart';
import 'licenses_page.dart';
import 'widgets.dart';

/// The app's own settings: how it looks, what it does with the screen and
/// notifications, the small print, and who is behind it.
///
/// THE ACCOUNT TAB IS THE MEMBER; THIS IS THE APP. Name, photo, membership,
/// signing in and their data stay on the Account tab, where somebody looks
/// for "me". Everything here is about this copy of the app on this device,
/// and none of it is the venue's to switch off.
///
/// Opened from the gear at the top of the app (ui/home.dart) and from the
/// foot of the Account tab.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage()));

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

/// The club's own words under its name, from its venue.json (a venue build).
const _tagline = String.fromEnvironment('VENUE_TAGLINE');

/// Where a venue's own privacy policy is, for a venue whose back office has
/// no "privacy" link yet. Its store listings already name these.
const _venuePrivacy = {'pontardawe-rfc': 'https://pontardawerfc.com/privacy'};

/// A venue's own pages for this app, on its own website, in place of
/// Vesopa's (the owner, 2026-10-25: "All the privacy URLs should be in the
/// pontardawerfc official website"). The store listings name the same ones.
const _venueAppPages = {
  'pontardawe-rfc': (
    privacy: 'https://pontardawerfc.com/app/privacy',
    choices: 'https://pontardawerfc.com/app/privacy-choices',
    terms: 'https://pontardawerfc.com/app/terms',
  ),
};

/// Vesopa's own pages, which every venue's app shares.
const vesopaPrivacy = 'https://loyalty.vesopa.com/privacy';
const vesopaTerms = 'https://auth.vesopa.com/terms';
const vesopaSupport = 'https://loyalty.vesopa.com/support';
const vesopaWebsite = 'https://vesopasoftware.com';

class _SettingsPageState extends ConsumerState<SettingsPage> {
  Choices? _choices;
  PackageInfo? _package;
  var _busy = false;
  var _wallet = false;
  // Whether the phone lets this app notify; the "Notification settings" row
  // shows only when it does not (owner, 2026-10-25).
  var _osAllowed = true;

  @override
  void initState() {
    super.initState();
    Choices.of(ref.read(configProvider).slug).then((c) {
      if (mounted) setState(() => _choices = c);
    });
    PackageInfo.fromPlatform().then((p) {
      if (mounted) setState(() => _package = p);
    }, onError: (Object _) {});
    AppleWallet.available().then((ok) {
      if (mounted) setState(() => _wallet = ok);
    });
    _checkAllowed();
  }

  Future<void> _checkAllowed() async {
    final ok = await pushAllowed();
    if (mounted) setState(() => _osAllowed = ok);
  }

  Future<void> _signOut() async {
    final sure = await confirmAction(
      context,
      title: 'Sign out?',
      body: 'Your membership and points stay with the club.',
      action: 'Sign out',
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    await signOutHere(ref);
    // Back to the sign-in page underneath.
    nav.popUntil((r) => r.isFirst);
  }

  /// The Account page over this one, where passkeys and devices are kept.
  void _openAccount() => Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      appBar: AppBar(
        flexibleSpace: VenueStyle.enabled ? const ClubGradient(intensity: 0.6) : null,
        backgroundColor: VenueStyle.enabled ? Colors.transparent : null,
        foregroundColor: VenueStyle.enabled ? Colors.white : null,
        titleTextStyle: VenueStyle.enabled ? Theme.of(context).appBarTheme.titleTextStyle?.copyWith(color: Colors.white) : null,
        title: const Text('Account'),
      ),
      body: const SafeArea(child: AccountPage()),
    ),
  ));

  void _say(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
  }

  Future<void> _open(String url) async {
    try {
      final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!ok) _say(url);
    } catch (_) {
      _say(url);
    }
  }

  Future<void> _setNotifications(Brand brand, bool on) async {
    final choices = _choices;
    if (choices == null) return;
    setState(() => _busy = true);
    final said = await switchNotifications(ref.read(apiProvider), brand, choices, on);
    if (!mounted) return;
    setState(() => _busy = false);
    _checkAllowed();
    if (said != null) _say(said);
  }

  /// "1.1.0 (7)", as the stores show it, once the platform has said.
  String get _version {
    final p = _package;
    if (p == null || p.version.isEmpty) return '';
    return p.buildNumber.isEmpty || p.buildNumber == p.version ? p.version : '${p.version} (${p.buildNumber})';
  }

  @override
  Widget build(BuildContext context) {
    final brand = ref.watch(brandProvider).requireValue;
    final theme = Theme.of(context);
    final account = ref.watch(accountProvider).value;
    final mode = ref.watch(appearanceProvider);
    final glow = ref.watch(cardGlowProvider);
    final choices = _choices;
    final canPush = pushAvailable(brand);
    final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final phone = !kIsWeb && (ios || defaultTargetPlatform == TargetPlatform.android);
    final privacy = brand.links['privacy'] ?? _venuePrivacy[brand.slug];
    final appPages = _venueAppPages[brand.slug];
    final passkeys = (account?['passkeys'] as List?)?.length ?? 0;
    final devices = (account?['devices'] as List?)?.length ?? 0;

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: VenueStyle.enabled ? const ClubGradient(intensity: 0.6) : null,
        backgroundColor: VenueStyle.enabled ? Colors.transparent : null,
        foregroundColor: VenueStyle.enabled ? Colors.white : null,
        titleTextStyle: VenueStyle.enabled ? theme.appBarTheme.titleTextStyle?.copyWith(color: Colors.white) : null,
        title: const Text('Settings'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                // ---- How it looks -------------------------------------------
                // Only where there is a dark look to choose: a venue's own app
                // or page has the club's shades in both (data/venue_style.dart).
                // Every other venue's app is drawn in the one set of colours
                // its back office chose, and a dark mode guessed from those
                // would be a look nobody at the venue had seen.
                if (VenueStyle.enabled) ...[
                  SettingsCard(
                    title: 'Appearance',
                    children: [
                      const SizedBox(height: 8),
                      AppearancePicker(
                        mode: mode,
                        onChanged: (m) => ref.read(appearanceProvider.notifier).set(m),
                      ),
                      const SizedBox(height: 6),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],

                // ---- The card and notifications -----------------------------
                SettingsCard(
                  title: 'Card and alerts',
                  children: [
                    // A browser cannot change the screen at all, so the switch
                    // would do nothing there.
                    if (!kIsWeb)
                      SettingSwitchRow(
                        icon: Icons.brightness_high_outlined,
                        title: 'Bright card',
                        subtitle: 'Easier to scan',
                        value: glow,
                        onChanged: (v) => ref.read(cardGlowProvider.notifier).set(v),
                      ),
                    SettingSwitchRow(
                      icon: Icons.notifications_active_outlined,
                      title: 'Notifications',
                      subtitle: canPush ? 'News and offers' : 'Not on this device',
                      value: choices?.notifications ?? false,
                      onChanged: (choices == null || _busy || !canPush) ? null : (v) => _setNotifications(brand, v),
                    ),
                    // A phone that was asked once and said no will not ask
                    // again; only its own settings can change that. Shown only
                    // while notifications are blocked there.
                    if (phone && !_osAllowed)
                      SettingRow(
                        icon: Icons.notifications_off_outlined,
                        color: theme.colorScheme.error,
                        title: 'Allow notifications',
                        subtitle: 'Blocked in your phone settings',
                        trailing: const Icon(Icons.open_in_new, size: 18),
                        onTap: () async {
                          await pushOpenSettings();
                          // Back from the phone's settings: look again.
                          Future.delayed(const Duration(seconds: 2), _checkAllowed);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),

                // ---- What it is connected to --------------------------------
                SettingsCard(
                  title: 'Connections',
                  children: [
                    // Kept on the Account page: these open it.
                    SettingRow(
                      icon: Icons.fingerprint,
                      title: 'Passkeys',
                      value: passkeys == 0 ? 'None' : '$passkeys',
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openAccount,
                    ),
                    if (devices > 0)
                      SettingRow(
                        icon: Icons.devices_other,
                        title: 'Devices',
                        value: '$devices',
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _openAccount,
                      ),
                    if (_wallet)
                      const SettingRow(
                        icon: Icons.wallet_outlined,
                        title: 'Apple Wallet',
                        subtitle: 'Add it from the Card tab',
                      ),
                    if (GoogleWallet.available && brand.googleWallet)
                      const SettingRow(
                        icon: Icons.wallet_outlined,
                        title: 'Google Wallet',
                        subtitle: 'Add it from the Card tab',
                      ),
                    if (ios)
                      const SettingRow(
                        icon: Icons.watch_outlined,
                        title: 'Apple Watch',
                        subtitle: 'Your card, on your wrist',
                      ),
                  ],
                ),
                const SizedBox(height: 10),

                // ---- The small print -----------------------------------------
                SettingsCard(
                  title: 'Privacy and terms',
                  children: [
                    if (privacy != null)
                      _LinkRow(
                        icon: Icons.privacy_tip_outlined,
                        title: 'Club privacy policy',
                        onTap: () => _open(privacy),
                      ),
                    _LinkRow(
                      icon: Icons.shield_outlined,
                      title: privacy == null ? 'Privacy policy' : 'App privacy policy',
                      onTap: () => _open(appPages?.privacy ?? vesopaPrivacy),
                    ),
                    if (appPages != null)
                      _LinkRow(
                        icon: Icons.tune,
                        title: 'Privacy choices',
                        onTap: () => _open(appPages.choices),
                      ),
                    _LinkRow(
                      icon: Icons.gavel_outlined,
                      title: appPages == null ? 'Terms of use' : 'Terms',
                      onTap: () => _open(appPages?.terms ?? vesopaTerms),
                    ),
                    SettingRow(
                      icon: Icons.code,
                      title: 'Licences',
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => LicensesPage(appName: brand.name, version: _version),
                      )),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                _AboutVenue(brand: brand, onOpen: _open),
                GetTheApp(brand: brand),
                const SizedBox(height: 10),

                // ---- Who makes it -------------------------------------------
                SettingsCard(
                  title: 'About Vesopa',
                  children: [
                    const SettingRow(
                      icon: Icons.storefront_outlined,
                      title: 'Vesopa Software Ltd',
                      subtitle: 'Made in Wales',
                    ),
                    if (_version.isNotEmpty)
                      SettingRow(
                        icon: Icons.info_outline,
                        title: 'Version',
                        value: _version,
                      ),
                    _LinkRow(
                      icon: Icons.help_outline,
                      title: 'Help and support',
                      onTap: () => _open(vesopaSupport),
                    ),
                    _LinkRow(
                      icon: Icons.language,
                      title: 'vesopasoftware.com',
                      onTap: () => _open(vesopaWebsite),
                    ),
                  ],
                ),

                // ---- Leaving ------------------------------------------------
                // Here as well as on Account, which needs the server to load:
                // Settings always opens, so signing out always works.
                if (ref.watch(sessionProvider).value != null) ...[
                  const SizedBox(height: 10),
                  SettingsCard(
                    title: 'This device',
                    children: [
                      SettingRow(
                        icon: Icons.logout,
                        title: 'Sign out',
                        subtitle: 'Your points stay safe',
                        onTap: _busy ? null : _signOut,
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 22),
                const PoweredBy(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Light, dark, or as the phone is: three tiles, an icon over a short word.
///
/// NOT A SEGMENTED BUTTON. Its icon and label share one line, and on a
/// narrow screen with large type the words broke mid-word ("Aut/om/atic",
/// owner, 2026-12-17). Here each choice is its own tile, the icon carries the
/// meaning, and the one short word never wraps.
class AppearancePicker extends StatelessWidget {
  const AppearancePicker({super.key, required this.mode, required this.onChanged});

  final ThemeMode mode;
  final ValueChanged<ThemeMode> onChanged;

  static const _choices = [
    (ThemeMode.system, Icons.brightness_auto_outlined, 'Auto', 'Match my phone'),
    (ThemeMode.light, Icons.light_mode_outlined, 'Light', 'Always light'),
    (ThemeMode.dark, Icons.dark_mode_outlined, 'Dark', 'Always dark'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // The club red sinks into a dark page; its lighter icon shade reads.
    final accent = theme.brightness == Brightness.dark ? (theme.iconTheme.color ?? scheme.primary) : scheme.primary;
    return Row(
      children: [
        for (final (i, (value, icon, label, said)) in _choices.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              button: true,
              selected: value == mode,
              label: '$label. $said',
              excludeSemantics: true,
              child: Tooltip(
                message: said,
                child: Material(
                  color: value == mode ? accent.withValues(alpha: 0.14) : scheme.surface.withValues(alpha: 0.6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: value == mode ? accent : scheme.outlineVariant,
                      width: value == mode ? 2 : 1,
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => onChanged(value),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, color: value == mode ? accent : scheme.onSurfaceVariant),
                          const SizedBox(height: 4),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              maxLines: 1,
                              softWrap: false,
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: value == mode ? FontWeight.w800 : FontWeight.w600,
                                color: value == mode ? accent : null,
                              ),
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
        ],
      ],
    );
  }
}

/// A row that opens a page outside the app.
class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.icon, required this.title, required this.onTap});

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SettingRow(
    icon: icon,
    title: title,
    trailing: const Icon(Icons.open_in_new, size: 18),
    onTap: onTap,
  );
}

/// The club's crest: bundled in its own build, the back office's logo
/// everywhere else.
class _Crest extends StatelessWidget {
  const _Crest({required this.brand, required this.size});

  final Brand brand;
  final double size;

  @override
  Widget build(BuildContext context) => VenueIntro.enabled
      ? Image.asset(
          VenueIntro.crestAsset,
          height: size,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => VenueLogo(brand: brand, size: size),
        )
      : VenueLogo(brand: brand, size: size);
}

/// The venue, in brief: who they are, where, when, and how to reach them.
/// The Venue tab has the full page; this is the "about" a settings screen is
/// expected to have, from the same branding.
class _AboutVenue extends StatelessWidget {
  const _AboutVenue({required this.brand, required this.onOpen});

  final Brand brand;
  final void Function(String url) onOpen;

  static const _links = <String, (IconData, String)>{
    'website': (Icons.language, 'Website'),
    'phone': (Icons.call_outlined, 'Call'),
    'email': (Icons.mail_outline, 'Email'),
    'facebook': (Icons.facebook, 'Facebook'),
    'instagram': (Icons.photo_camera_outlined, 'Instagram'),
    'x': (Icons.alternate_email, 'X'),
    'tiktok': (Icons.music_note_outlined, 'TikTok'),
  };

  static String _href(String key, String value) => switch (key) {
    'phone' => 'tel:${value.replaceAll(' ', '')}',
    'email' => 'mailto:$value',
    _ => value.startsWith('http') ? value : 'https://$value',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = brand.venue.isNotEmpty ? brand.venue : brand.name;
    final tagline = _tagline.isNotEmpty ? _tagline : null;
    return SettingsCard(
      title: 'About',
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            _Crest(brand: brand, size: 52),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Whole, a size smaller if need be: never broken mid-word.
                  FitText(name, shrinkAll: true, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  if (tagline != null)
                    Text(
                      tagline,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (brand.welcome.isNotEmpty) ...[
          const SizedBox(height: 10),
          // The Venue tab has all of it.
          Text(brand.welcome, maxLines: 3, overflow: TextOverflow.ellipsis),
        ],
        const SizedBox(height: 4),
        if (brand.address != null)
          SettingRow(
            icon: Icons.place_outlined,
            title: brand.address!,
            titleMaxLines: 2,
            trailing: brand.location == null ? null : const Icon(Icons.directions),
            onTap: brand.location == null
                ? null
                : () => onOpen('https://www.google.com/maps/dir/?api=1&destination=${brand.location!.latitude},${brand.location!.longitude}'),
          ),
        if (brand.hours != null) SettingRow(icon: Icons.schedule, title: brand.hours!, titleMaxLines: 2),
        if (brand.links.keys.any(_links.containsKey)) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in brand.links.entries)
                if (_links.containsKey(e.key))
                  ActionChip(
                    avatar: Icon(_links[e.key]!.$1, size: 18),
                    label: Text(_links[e.key]!.$2),
                    tooltip: e.value,
                    onPressed: () => onOpen(_href(e.key, e.value)),
                  ),
            ],
          ),
          const SizedBox(height: 6),
        ],
      ],
    );
  }
}

/// Notifications on or off for this device, the same way wherever the switch
/// is: ask the platform for a channel, hand it to the server, remember the
/// choice. Answers what to tell the member, or null when there is nothing to.
Future<String?> switchNotifications(LoyaltyApi api, Brand brand, Choices choices, bool on) async {
  try {
    if (on) {
      final channel = await pushSubscribe(brand);
      if (channel == null) {
        return 'Notifications are off. News is always under the bell.';
      }
      if (channel.isDeviceToken) {
        await api.addDeviceToken(channel.kind, channel.channelUri!);
      } else if (channel.kind == 'wns') {
        await api.addWindowsChannel(channel.channelUri!);
      } else {
        await api.addWebPush(channel.subscription!);
      }
      await choices.setNotifications(true);
      return 'Notifications are on.';
    }
    final endpoint = await pushUnsubscribe();
    if (endpoint != null) await api.removePush(endpoint);
    await choices.setNotifications(false);
    return null;
  } on ApiError catch (e) {
    return e.message;
  } catch (_) {
    return 'That did not work. Please try again.';
  }
}
