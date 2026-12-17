import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/api.dart';
import '../data/membership.dart';
import '../data/session.dart';
import '../platform/native_auth.dart';
import '../platform/passkey.dart';
import 'membership_section.dart';
import 'photo_crop.dart';
import 'settings_page.dart';
import 'widgets.dart';
import 'phone_field.dart';
import '../platform/firebase_phone.dart';

/// What this member can change about themselves, and what they can prove.
///
/// EVERYTHING HERE IS THE VENUE'S TO ALLOW. A venue whose membership list is
/// its own record switches self-service off, and then this page shows the same
/// facts with nothing to press — which is more use than hiding it, because the
/// member can still read their details out to somebody at the venue.
///
/// A method the venue does not offer does not appear at all. There is no point
/// letting somebody set a password for a venue that will not accept one.
final accountProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final token = await ref.watch(sessionProvider.future);
  if (token == null) throw ApiError('Please sign in.', status: 401);
  return ref.read(apiProvider).account();
});

class AccountPage extends ConsumerWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider);
    return account.when(
      loading: () => const Center(child: CircularProgressIndicator.adaptive()),
      error: (e, _) => LoadFailed(error: e, onRetry: () => ref.invalidate(accountProvider)),
      data: (a) => RefreshIndicator.adaptive(
        onRefresh: () {
          ref.invalidate(membershipProvider);
          return ref.refresh(accountProvider.future);
        },
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                _You(account: a),
                const SizedBox(height: 10),
                const _Membership(),
                const SizedBox(height: 10),
                _Security(account: a),
                const SizedBox(height: 10),
                _Devices(account: a),
                const SizedBox(height: 10),
                const _LeaveCard(),
                const SizedBox(height: 10),
                const _DeleteCard(),
                const SizedBox(height: 10),
                // The app rather than the member: how it looks, notifications,
                // privacy and terms, and about the venue and Vesopa.
                Card(
                  elevation: 0,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: SettingRow(
                      icon: Icons.settings_outlined,
                      title: 'Settings',
                      subtitle: 'Look, alerts, privacy',
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => SettingsPage.open(context),
                    ),
                  ),
                ),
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

// ---------------------------------------------------------------------------
// Who they are
// ---------------------------------------------------------------------------

/// The value, or a dash where there is none.
String _orDash(Object? v) {
  final s = '${v ?? ''}'.trim();
  return s.isEmpty ? '—' : s;
}

/// A green that reads on the page, light or dark, for "confirmed".
Color _good(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? const Color(0xFF7BD88F) : const Color(0xFF1E7B34);

class _You extends ConsumerWidget {
  const _You({required this.account});

  final Map<String, dynamic> account;

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController(text: '${account['name'] ?? ''}');
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('The name on your card'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Your name'),
          onSubmitted: (v) => Navigator.pop(dialog, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !context.mounted) return;
    await runWithFeedback(context, ref, () async {
      await ref.read(apiProvider).setName(name);
      ref
        ..invalidate(accountProvider)
        // The card carries the name, so it is stale the moment this changes.
        ..invalidate(meProvider);
    }, done: 'Name changed.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canEdit = account['can_edit'] != false;
    return SettingsCard(
      title: 'You',
      children: [
        const _PhotoRow(),
        // The value first, what it is under it: the icon says the rest.
        SettingRow(
          icon: Icons.badge_outlined,
          title: _orDash(account['name']),
          subtitle: 'Name',
          trailing: canEdit ? const Icon(Icons.edit_outlined, size: 20) : null,
          onTap: canEdit ? () => _rename(context, ref) : null,
        ),
        SettingRow(
          icon: Icons.alternate_email,
          title: _orDash(account['email']),
          shrinkTo: 0.7,
          subtitle: 'Email',
          // Deliberately not editable here. An email address IS the way back
          // into this membership, so changing it is the venue's to do at the
          // till where somebody can be recognised — not a field on a phone
          // that has been left unlocked on a table.
          trailing: const Tooltip(
            message: 'Ask at the club to change this',
            child: Icon(Icons.lock_outline, size: 18),
          ),
        ),
        _PhoneRow(account: account),
        if (account['vesopa_linked'] == true)
          SettingRow(
            icon: Icons.verified_user_outlined,
            title: 'Vesopa account',
            subtitle: 'Connected',
            subtitleIcon: Icons.check_circle,
            subtitleColor: _good(context),
          ),
      ],
    );
  }
}

/// The member's photograph, on their card at the till.
///
/// THE MEMBER'S OWN TO ADD. The venue could always attach one in the back
/// office; now the person can, from the camera or the gallery, and it
/// reaches the till the same way. A clerk who can see it is them is the
/// whole point of a photo on a membership.
///
/// The member frames it themselves under a round window (ui/photo_crop.dart)
/// and only that square leaves the phone -- a 12-megapixel photograph is not
/// a face for a 60-pixel circle -- and a browser gets a file picker, which on
/// a phone opens the camera anyway.
class _PhotoRow extends ConsumerWidget {
  const _PhotoRow();

  /// What the photo button offers: the camera and the photos on a phone,
  /// the photos elsewhere, and taking it off when there is one. One choice
  /// goes straight ahead.
  Future<void> _change(BuildContext context, WidgetRef ref, {required bool has}) async {
    final phone = !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
    const remove = 'remove';
    final choices = <(Object, IconData, String)>[
      if (phone) (ImageSource.camera, Icons.photo_camera_outlined, 'Take a photo'),
      (ImageSource.gallery, Icons.photo_library_outlined, phone ? 'Choose a photo' : 'Choose a picture'),
      if (has) (remove, Icons.delete_outline, 'Remove photo'),
    ];
    Object? chosen = choices.length == 1 ? choices.single.$1 : null;
    if (chosen == null) {
      // The device's own chooser: an action sheet on an iPhone and iPad (a
      // popover-style sheet there, as Photos and Contacts use), the bottom
      // sheet everywhere else.
      final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
      chosen = ios
          ? await showCupertinoModalPopup<Object>(
              context: context,
              builder: (sheet) => CupertinoActionSheet(
                title: const Text('Your photo'),
                message: const Text('Shown at the till'),
                actions: [
                  for (final (value, _, label) in choices)
                    CupertinoActionSheetAction(
                      isDestructiveAction: value == remove,
                      onPressed: () => Navigator.pop(sheet, value),
                      child: Text(label),
                    ),
                ],
                cancelButton: CupertinoActionSheetAction(
                  isDefaultAction: true,
                  onPressed: () => Navigator.pop(sheet),
                  child: const Text('Cancel'),
                ),
              ),
            )
          : await showModalBottomSheet<Object>(
              context: context,
              showDragHandle: true,
              builder: (sheet) {
                final error = Theme.of(sheet).colorScheme.error;
                return SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (value, icon, label) in choices)
                        ListTile(
                          leading: Icon(icon, color: value == remove ? error : null),
                          title: Text(label, style: value == remove ? TextStyle(color: error) : null),
                          onTap: () => Navigator.pop(sheet, value),
                        ),
                      const SizedBox(height: 8),
                    ],
                  ),
                );
              },
            );
    }
    if (chosen == null || !context.mounted) return;
    if (chosen == remove) return _remove(context, ref);
    final source = chosen as ImageSource;
    final XFile? picked;
    try {
      picked = await ImagePicker().pickImage(
        source: source,
        // Room to zoom in on a face before cropping; the crop itself is
        // what is sent, at most 1024 square (ui/photo_crop.dart).
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 92,
        preferredCameraDevice: CameraDevice.front,
        // The system photo picker needs no library permission; asking for
        // full metadata would put a "allow access to all photos" prompt
        // between the member and their picture for nothing.
        requestFullMetadata: false,
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('The camera or photos could not be opened.'), behavior: SnackBarBehavior.floating),
        );
      }
      return;
    }
    if (picked == null || !context.mounted) return;
    // Framed by the member before it goes anywhere: pinch, drag, Save.
    final raw = await picked.readAsBytes();
    if (!context.mounted) return;
    final bytes = await PhotoCropPage.open(context, raw);
    if (bytes == null || !context.mounted) return;
    await runWithFeedback(context, ref, () async {
      await ref.read(apiProvider).uploadPhoto(bytes, 'photo.jpg');
      ref.invalidate(meProvider);
    }, done: 'Your photo is on your card.');
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog.adaptive(
        title: const Text('Remove your photo?'),
        content: const Text('Your card will show your initials instead.'),
        actions: [
          DialogAction(onPressed: () => Navigator.pop(dialog, false), child: const Text('Keep it')),
          DialogAction(primary: true, onPressed: () => Navigator.pop(dialog, true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    await runWithFeedback(context, ref, () async {
      await ref.read(apiProvider).removePhoto();
      ref.invalidate(meProvider);
    }, done: 'Photo removed.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).value ?? const <String, dynamic>{};
    final brand = ref.watch(brandProvider).value;
    final url = me['photo_url'] as String?;
    final api = ref.read(apiProvider);
    final name = '${me['name'] ?? ''}'.trim();
    final initials = name.isEmpty
        ? '?'
        : name.split(RegExp(r'\s+')).take(2).map((w) => w.isEmpty ? '' : w[0].toUpperCase()).join();
    final has = url != null && url.isNotEmpty;
    // One button: changing and removing are both in its sheet, so the row
    // keeps its width for the words.
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: SettingRow(
        leading: CircleAvatar(
          radius: 22,
          backgroundColor: brand?.iconColour.withValues(alpha: 0.2),
          foregroundImage: has ? NetworkImage(api.resolve(url)) : null,
          child: Text(initials, style: TextStyle(fontWeight: FontWeight.w800, color: brand?.text)),
        ),
        title: 'Photo',
        subtitle: has ? 'Shown at the till' : 'Add one for the till',
        trailing: RowIconButton(
          icon: has ? Icons.photo_camera_outlined : Icons.add_a_photo_outlined,
          tooltip: has ? 'Change or remove photo' : 'Add a photo',
          onPressed: () => _change(context, ref, has: has),
        ),
        onTap: () => _change(context, ref, has: has),
      ),
    );
  }
}

/// The membership: when it runs to, what the venue's term and fee are, and
/// how to renew.
///
/// Read off /me, which carries the venue's scheme beside the member's date.
/// A venue with no expiry set on the member shows nothing about dates --
/// "no expiry" is not something to announce -- but still shows the fee and
/// term where the venue runs paid memberships.
///
/// A venue that runs memberships (the Memberships module) answers
/// /me/membership, and then the card is [MembershipSection]: plan, state,
/// family, and joining or renewing online with Dojo. Renewing at the till
/// below is still what it offers where the venue takes no money online.
class _Membership extends ConsumerWidget {
  const _Membership();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).value ?? const <String, dynamic>{};
    final full = ref.watch(membershipProvider).value;
    if (full != null) {
      final plan = full['plan'] is Map ? full['plan'] as Map : const {};
      return MembershipSection(
        membership: full,
        tillRenew: (context) => _renew(
          context,
          fee: (full['renew_minor'] as num?)?.toInt() ?? 0,
          term: (plan['term_months'] as num?)?.toInt(),
          renewal: plan['season_ends'],
          expired: full['state'] == 'expired',
        ),
      );
    }
    final m = (me['membership'] as Map?) ?? const {};
    final expiry = m['expiry'] ?? me['membership_expiry'];
    final expired = m['expired'] == true;
    final term = (m['term_months'] as num?)?.toInt();
    final fee = (m['fee_minor'] as num?)?.toInt() ?? 0;
    final renewal = m['renewal_date'];
    final paid = fee > 0 || (term != null && term > 0);
    if (expiry == null && !paid) return const SizedBox.shrink();

    final theme = Theme.of(context);
    String howLong() {
      if (renewal != null) return 'Runs to ${shortDate(renewal)} each year';
      if (term != null && term > 0) return '$term month${term == 1 ? '' : 's'} at a time';
      return '';
    }

    return SettingsCard(
      title: 'Membership',
      children: [
        if (expiry != null)
          SettingRow(
            icon: expired ? Icons.event_busy : Icons.event_available,
            color: expired ? theme.colorScheme.error : null,
            title: expired ? 'Ended' : 'Runs until',
            value: shortDate(expiry),
          )
        else
          const SettingRow(icon: Icons.event_available, title: 'No end date'),
        if (paid)
          SettingRow(
            icon: Icons.autorenew,
            title: 'Renewal',
            subtitle: howLong().isEmpty ? null : howLong(),
            value: fee > 0 ? money(fee) : null,
          ),
        if (paid || expiry != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: FilledButton.tonalIcon(
              onPressed: () => _renew(context, fee: fee, term: term, renewal: renewal, expired: expired),
              icon: const Icon(Icons.autorenew),
              label: Text(expired ? 'Renew' : expiry != null ? 'Renew early' : 'How to renew'),
            ),
          ),
      ],
    );
  }

  /// What renewing means at this venue. The money is taken at the till --
  /// paying in the app is a question for the venue (see the plan) -- so this
  /// says so plainly rather than pretending to take a card.
  Future<void> _renew(BuildContext context, {required int fee, int? term, Object? renewal, required bool expired}) {
    final until = renewal != null
        ? 'to ${when(renewal, time: false)}'
        : term != null && term > 0
            ? 'for another $term month${term == 1 ? '' : 's'}'
            : '';
    return showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog.adaptive(
        title: const Text('Renewing your membership'),
        content: Text(
          '${fee > 0 ? 'It costs ${money(fee)}, ' : ''}'
          'paid at the till. Show your card and ask to renew; your membership then runs $until '
          'and your points ${expired ? 'can be spent again' : 'carry on as they are'}.',
        ),
        actions: [DialogAction(primary: true, onPressed: () => Navigator.pop(dialog), child: const Text('Got it'))],
      ),
    );
  }
}

class _PhoneRow extends ConsumerWidget {
  const _PhoneRow({required this.account});

  final Map<String, dynamic> account;

  /// Add a mobile number, any country.
  ///
  /// On the phone apps Firebase texts the code and proves the number
  /// (lib/platform/firebase_phone.dart); elsewhere, or on a build without
  /// Firebase, the server texts it as before. Errors are shown inside the
  /// dialog: a snackbar would sit on the page behind it, dimmed and unread.
  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final phone = TextEditingController();
    final code = TextEditingController();
    var country = countries.first;
    var sent = false;
    var busy = false;
    String? error;
    String? verification;
    String? e164;
    DateTime? sentAt;
    final brand = ref.read(brandProvider).value;
    var useFirebase = firebasePhoneOnDevice && (brand?.signIn.firebasePhone ?? false);
    final api = ref.read(apiProvider);
    // Android read the text itself: the number is proved without typing.
    Future<void> Function(String)? onProved;
    final late = firebasePhoneOnDevice ? firebasePhoneProved.listen((t) => onProved?.call(t)) : null;

    final added = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setLocal) {
          Future<void> proved(String idToken) async {
            final stored = await api.addPhoneProved(idToken);
            ref.invalidate(accountProvider);
            if (dialog.mounted) Navigator.pop(dialog, stored);
          }

          onProved = (token) async {
            if (!sent || busy || verification == null) return;
            setLocal(() => busy = true);
            try {
              await proved(token);
            } on ApiError catch (e) {
              setLocal(() => error = e.message);
            } finally {
              if (dialog.mounted) setLocal(() => busy = false);
            }
          };

          Future<void> go() async {
            setLocal(() {
              busy = true;
              error = null;
            });
            try {
              if (!sent) {
                e164 = toInternational(country, phone.text);
                if (e164 == null) throw ApiError('Please enter your mobile number.');
                if (useFirebase) {
                  try {
                    final check = await firebasePhoneStart(e164!);
                    if (check.token != null) return await proved(check.token!);
                    verification = check.verification;
                  } on FirebasePhoneUnavailable {
                    useFirebase = false;
                    await api.addPhone(e164!);
                  }
                } else {
                  await api.addPhone(e164!);
                }
                setLocal(() {
                  sent = true;
                  sentAt = DateTime.now();
                });
                return;
              }
              if (code.text.trim().isEmpty) throw ApiError('Enter the code from the text message.');
              if (useFirebase && verification != null) {
                return await proved(await firebasePhoneConfirm(verification!, code.text.trim()));
              }
              await api.confirmPhone(phone: e164!, code: code.text.trim());
              ref.invalidate(accountProvider);
              if (dialog.mounted) Navigator.pop(dialog, e164);
            } on ApiError catch (e) {
              setLocal(() => error = e.message);
            } catch (_) {
              setLocal(() => error = 'That did not work. Please try again.');
            } finally {
              if (dialog.mounted) setLocal(() => busy = false);
            }
          }

          final scheme = Theme.of(dialog).colorScheme;
          return AlertDialog(
            title: Text(sent ? 'Enter the code' : 'Add your mobile number'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PhoneField(
                    controller: phone,
                    country: country,
                    enabled: !sent && !busy,
                    autofocus: true,
                    onCountry: (c) => setLocal(() => country = c),
                  ),
                  if (sent) ...[
                    const SizedBox(height: 12),
                    Text('We sent a code to $e164.', style: Theme.of(dialog).textTheme.bodySmall),
                    const SizedBox(height: 8),
                    TextField(
                      controller: code,
                      autofocus: true,
                      enabled: !busy,
                      keyboardType: TextInputType.number,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                      decoration: const InputDecoration(labelText: 'Code from the text'),
                      // The keyboard's suggested code confirms by itself.
                      onChanged: (v) {
                        if (v.length == 6 && !busy) go();
                      },
                      onSubmitted: (_) => go(),
                    ),
                    // Another text to the same number a minute after the last.
                    StreamBuilder<int>(
                      stream: Stream<int>.periodic(const Duration(seconds: 1), (i) => i),
                      builder: (context, _) {
                        final left = sentAt == null ? 0 : 60 - DateTime.now().difference(sentAt!).inSeconds;
                        return TextButton(
                          onPressed: left > 0 || busy
                              ? null
                              : () {
                                  code.clear();
                                  sent = false;
                                  go();
                                },
                          child: Text(left > 0 ? 'Send a new code in ${left}s' : 'Send a new code'),
                        );
                      },
                    ),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.errorContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(error!, style: TextStyle(color: scheme.onErrorContainer)),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: busy ? null : () => Navigator.pop(dialog), child: const Text('Cancel')),
              FilledButton(
                onPressed: busy ? () {} : go,
                child: busy ? const ButtonSpinner(size: 18) : Text(sent ? 'Confirm' : 'Text me a code'),
              ),
            ],
          );
        },
      ),
    );
    await late?.cancel();
    phone.dispose();
    code.dispose();
    if (added != null && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$added confirmed.'), behavior: SnackBarBehavior.floating),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canEdit = account['can_edit'] != false;
    final phone = account['phone'] as String?;
    final verified = account['phone_verified'] == true;
    final none = phone == null || phone.isEmpty;
    final scheme = Theme.of(context).colorScheme;
    return SettingRow(
      icon: Icons.smartphone_outlined,
      title: none ? 'Add your mobile' : phone,
      // A number is no use with its last digits cut off: it shrinks instead.
      fitTitle: !none,
      // A number the till typed in is not one we may text a sign-in code to.
      // Saying so is the difference between "it is broken" and "there is one
      // more step".
      subtitle: none ? 'Mobile' : verified ? 'Confirmed' : 'Tap to confirm',
      subtitleIcon: none ? null : verified ? Icons.check_circle : Icons.error_outline,
      subtitleColor: none ? null : verified ? _good(context) : scheme.error,
      trailing: !canEdit
          ? null
          : verified
              ? RowIconButton(
                  icon: Icons.delete_outline,
                  tooltip: 'Remove number',
                  onPressed: () async {
                    final sure = await confirmAction(
                      context,
                      title: 'Remove $phone?',
                      body: 'You can add a number again at any time.',
                      action: 'Remove',
                    );
                    if (!sure || !context.mounted) return;
                    await runWithFeedback(context, ref, () async {
                      await ref.read(apiProvider).removePhone();
                      ref.invalidate(accountProvider);
                    }, done: 'Number removed.');
                  },
                )
              : const Icon(Icons.chevron_right),
      onTap: canEdit && !verified ? () => _add(context, ref) : null,
    );
  }
}

// ---------------------------------------------------------------------------
// What they can prove
// ---------------------------------------------------------------------------

class _Security extends ConsumerWidget {
  const _Security({required this.account});

  final Map<String, dynamic> account;

  List<String> get _methods => (account['methods'] as List? ?? const []).cast<String>();

  Future<void> _password(BuildContext context, WidgetRef ref, {required bool has}) async {
    final current = TextEditingController();
    final next = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(has ? 'Change your password' : 'Set a password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (has)
              TextField(
                controller: current,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Current password'),
              ),
            if (has) const SizedBox(height: 12),
            TextField(
              controller: next,
              obscureText: true,
              autofocus: !has,
              decoration: const InputDecoration(
                labelText: 'New password',
                helperText: 'At least 8 characters. A phrase you will remember beats a short muddle.',
                helperMaxLines: 3,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final ok = await runWithFeedback(dialog, ref, () async {
                await ref.read(apiProvider).setPassword(
                  current: has ? current.text : null,
                  password: next.text,
                );
                ref.invalidate(accountProvider);
              }, done: has ? 'Password changed.' : 'Password set.');
              if (ok && dialog.mounted) Navigator.pop(dialog);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    current.dispose();
    next.dispose();
  }

  Future<void> _addPasskey(BuildContext context, WidgetRef ref) async {
    await runWithFeedback(context, ref, () async {
      final api = ref.read(apiProvider);
      final options = await api.passkeyRegistrationOptions();
      final PasskeyResult result;
      try {
        result = await passkeyCreate(options);
      } on NativeAuthError catch (e) {
        // The phone's own words ("this device has no screen lock") beat a
        // general "that did not work". A cancel never gets here: it is
        // PasskeyCancelled, which runWithFeedback keeps quiet about.
        throw ApiError(e.message);
      }
      await api.addPasskey(challenge: result.challenge, credential: result.credential);
      await rememberVenuePasskeyHere();
      ref.invalidate(accountProvider);
    }, done: 'Passkey added.');
  }

  /// Ask first: a passkey removed is a way in gone, on every device it synced to.
  Future<void> _removePasskey(BuildContext context, WidgetRef ref, Map<String, dynamic> key) async {
    final vesopa = key['kind'] == 'vesopa';
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog.adaptive(
        title: const Text('Remove this passkey?'),
        content: Text(
          vesopa
              ? 'It stops working everywhere you use your Vesopa account. You can still sign in another way.'
              : 'You can still sign in another way, and add a new passkey any time.',
        ),
        actions: [
          DialogAction(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          DialogAction(primary: true, onPressed: () => Navigator.pop(d, true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    await runWithFeedback(context, ref, () async {
      await ref.read(apiProvider).removePasskey('${key['id']}');
      ref.invalidate(accountProvider);
    }, done: 'Passkey removed.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canEdit = account['can_edit'] != false;
    final hasPassword = account['has_password'] == true;
    final passkeys = (account['passkeys'] as List? ?? const []).cast<Map<String, dynamic>>();
    final offersPassword = _methods.contains('password');
    final offersPasskey = _methods.contains('passkey');

    // Nothing this venue offers and nothing to show: a card with one line
    // saying "no settings" is worse than no card.
    if (!offersPassword && !offersPasskey && passkeys.isEmpty) return const SizedBox.shrink();

    return SettingsCard(
      title: 'Signing in',
      children: [
        if (offersPassword)
          SettingRow(
            icon: Icons.password_outlined,
            title: 'Password',
            value: hasPassword ? 'Set' : 'Not set',
            trailing: canEdit ? const Icon(Icons.chevron_right) : null,
            onTap: canEdit ? () => _password(context, ref, has: hasPassword) : null,
          ),
        // Every passkey that signs this member in, the venue's own and the one
        // on their Vesopa account alike: in a venue's own app the Vesopa one
        // is usually the one they use, so leaving it out would show an empty
        // list to somebody who signs in with a passkey every day.
        for (final k in passkeys)
          _PasskeyTile(
            passkey: k,
            onRemove: canEdit ? () => _removePasskey(context, ref, k) : null,
          ),
        if (offersPasskey && canEdit)
          passkeysSupported()
              ? SettingRow(
                  icon: Icons.add_moderator_outlined,
                  title: 'Add a passkey',
                  subtitle: 'Face, fingerprint or PIN',
                  trailing: const Icon(Icons.add),
                  onTap: () => _addPasskey(context, ref),
                )
              : const SettingRow(
                  icon: Icons.info_outline,
                  title: 'Passkeys',
                  // Said plainly rather than left as a button that does
                  // nothing: this app on this device genuinely cannot.
                  subtitle: 'Add one in a web browser',
                ),
      ],
    );
  }
}

/// One passkey: what it is, then where it was added and when last used.
///
///   iCloud Keychain
///   iPad · used 10 Oct
///
/// The server works out "iCloud Keychain" from the authenticator's id
/// (vesopa_server/src/passkey_providers.js) and "iPad" from the device the
/// member added it on; either can be missing for an older passkey, and the
/// line simply says less.
class _PasskeyTile extends StatelessWidget {
  const _PasskeyTile({required this.passkey, this.onRemove});

  final Map<String, dynamic> passkey;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final k = passkey;
    final name = (k['name'] as String?)?.trim();
    final provider = k['provider'] as String?;
    final device = k['device'] as String?;
    final vesopa = k['kind'] == 'vesopa';
    final title = name != null && name.isNotEmpty ? name : (provider ?? 'Passkey');
    final line = [
      if (vesopa) 'Vesopa account' else if (device != null && device.isNotEmpty) _shortDevice(device),
      k['last_used_at'] != null ? 'used ${shortDate(k['last_used_at'])}' : 'added ${shortDate(k['created_at'])}',
    ].where((w) => w.trim().isNotEmpty).join(' · ');
    return SettingRow(
      icon: vesopa ? Icons.verified_user_outlined : Icons.key_outlined,
      title: title,
      subtitle: line,
      trailing: onRemove == null
          ? null
          : RowIconButton(icon: Icons.delete_outline, tooltip: 'Remove passkey', onPressed: onRemove),
    );
  }
}

/// "iPad" from "iPad · iOS 17.7": the device, without its system version.
String _shortDevice(String label) => label.split(' · ').first.trim();

// ---------------------------------------------------------------------------
// Leaving
// ---------------------------------------------------------------------------

/// Signing out, and giving the app up altogether.
///
/// The two are deliberately not the same button and not the same weight.
/// Signing out is ordinary and reversible. Removing the app signs out every
/// device, stops notifications — so it asks
/// first, and says plainly that the membership and the points are the
/// venue's record and stay exactly where they are. Somebody tidying up their
/// phone must not be able to delete their points by accident.
class _LeaveCard extends ConsumerStatefulWidget {
  const _LeaveCard();

  @override
  ConsumerState<_LeaveCard> createState() => _LeaveCardState();
}

class _LeaveCardState extends ConsumerState<_LeaveCard> {
  var _busy = false;

  Future<void> _go({required bool remove}) async {
    final sure = remove
        ? await confirmAction(
            context,
            title: 'Remove the app from your membership?',
            body: 'Every device is signed out and notifications stop. Your membership and points stay with the club.',
            action: 'Remove',
          )
        : await confirmAction(
            context,
            title: 'Sign out?',
            body: 'Your membership and points stay with the club.',
            action: 'Sign out',
          );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    await signOutHere(ref, remove: remove);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SettingsCard(
      title: 'This device',
      children: [
        SettingRow(
          icon: Icons.logout,
          title: 'Sign out',
          onTap: _busy ? null : () => _go(remove: false),
        ),
        SettingRow(
          icon: Icons.phonelink_erase_outlined,
          color: theme.colorScheme.error,
          title: 'Remove app',
          subtitle: 'Signs out every device',
          onTap: _busy ? null : () => _go(remove: true),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Deleting the account and its data
// ---------------------------------------------------------------------------

/// A request already waiting, or null.
final deletionProvider = FutureProvider.autoDispose<Map<String, dynamic>?>((ref) async {
  final token = await ref.watch(sessionProvider.future);
  if (token == null) return null;
  return ref.read(apiProvider).deletionRequest();
});

/// Where the same request can be made, seen or cancelled without the app --
/// the page the store listing links to.
Uri deletionPage(String slug) => Uri.parse(
  'https://auth.vesopa.com/delete-account/${Uri.encodeComponent(slug)}',
);

/// "Delete account and data", which Google Play requires inside the app.
///
/// Unlike "Remove the app from my membership" above it, this deletes the
/// membership's personal data: name, contact details, photo, card and sign-in.
/// The member chooses when -- automatically after 7, 15 or 30 days, which they
/// can cancel until then, or as soon as possible, which Vesopa's team carries
/// out -- and Vesopa Auth runs the request and emails them about it.
class _DeleteCard extends ConsumerWidget {
  const _DeleteCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final pending = ref.watch(deletionProvider);
    final request = pending.value;
    final slug = ref.read(configProvider).slug;

    return SettingsCard(
      title: 'Your data',
      children: [
        if (request != null)
          SettingRow(
            icon: Icons.schedule,
            color: theme.colorScheme.error,
            title: 'Deletion requested',
            subtitle: request['mode'] == 'review'
                ? 'Soon. We will email you'
                : 'On ${shortDate(request['due_at'])}. Cancel from our email',
            subtitleMaxLines: 2,
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => launchUrl(
              request['manage_url'] is String ? Uri.parse(request['manage_url'] as String) : deletionPage(slug),
              mode: LaunchMode.externalApplication,
            ),
          )
        else
          SettingRow(
            icon: Icons.delete_forever_outlined,
            color: theme.colorScheme.error,
            title: 'Delete account',
            subtitle: 'Details, photo, card',
            trailing: const Icon(Icons.chevron_right),
            onTap: pending.isLoading
                ? null
                : () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => const _DeleteSheet(),
                  ),
          ),
      ],
    );
  }
}

class _DeleteSheet extends ConsumerStatefulWidget {
  const _DeleteSheet();

  @override
  ConsumerState<_DeleteSheet> createState() => _DeleteSheetState();
}

class _DeleteSheetState extends ConsumerState<_DeleteSheet> {
  var _mode = 'scheduled';
  var _days = 30;
  var _understood = false;
  var _busy = false;

  Future<void> _submit() async {
    setState(() => _busy = true);
    final ok = await runWithFeedback(context, ref, () async {
      await ref.read(apiProvider).requestDeletion(mode: _mode, days: _mode == 'scheduled' ? _days : null);
      ref.invalidate(deletionProvider);
    }, done: 'Request sent. We have emailed you a copy.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final slug = ref.read(configProvider).slug;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Delete your account and data', style: theme.textTheme.titleLarge),
            const SizedBox(height: 10),
            const Text(
              'We delete your name, email address, phone number and photo, your card and member number, '
              'your password and passkeys, the devices you signed in on, your notifications and inbox.',
            ),
            const SizedBox(height: 8),
            Text(
              'The venue keeps its sales and points records for tax, with your name removed, and gift card '
              'balances so they can still be used. Your points and membership cannot be brought back.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Text('When', style: theme.textTheme.titleSmall),
            RadioGroup<String>(
              groupValue: _mode,
              onChanged: (v) {
                if (!_busy && v != null) setState(() => _mode = v);
              },
              child: Column(
                children: [
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'scheduled',
                  title: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      const Text('After'),
                      DropdownButton<int>(
                        value: _days,
                        items: const [7, 15, 30]
                            .map((d) => DropdownMenuItem(value: d, child: Text('$d days')))
                            .toList(),
                        onChanged: _busy ? null : (d) => setState(() {
                          _days = d ?? 30;
                          _mode = 'scheduled';
                        }),
                      ),
                    ],
                  ),
                  subtitle: const Text('You can cancel until then.'),
                ),
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: 'review',
                  title: const Text('As soon as possible'),
                  subtitle: const Text('Within two working days.'),
                ),
                ],
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _understood,
              onChanged: _busy ? null : (v) => setState(() => _understood = v ?? false),
              title: const Text('I understand it cannot be undone.'),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.error, foregroundColor: theme.colorScheme.onError),
                onPressed: _understood && !_busy ? _submit : null,
                child: Text(_busy ? 'Sending…' : 'Request deletion'),
              ),
            ),
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                onPressed: () => launchUrl(deletionPage(slug), mode: LaunchMode.externalApplication),
                child: const Text('More about deleting your data'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Where they are signed in
// ---------------------------------------------------------------------------

class _Devices extends ConsumerWidget {
  const _Devices({required this.account});

  final Map<String, dynamic> account;

  static String _platform(Object? p) => switch (p) {
    'web' => 'Web browser',
    'windows' => 'Windows app',
    'android' => 'Android',
    'ios' => 'iPhone or iPad',
    _ => 'Device',
  };

  Future<void> _signOutOne(BuildContext context, WidgetRef ref, Map<String, dynamic> d) async {
    final name = _name(d);
    final sure = await confirmAction(
      context,
      title: 'Sign out $name?',
      body: 'It will need to sign in again.',
      action: 'Sign out',
    );
    if (!sure || !context.mounted) return;
    await runWithFeedback(context, ref, () async {
      await ref.read(apiProvider).signOutDevice('${d['id']}');
      ref.invalidate(accountProvider);
    }, done: '$name signed out.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = (account['devices'] as List? ?? const []).cast<Map<String, dynamic>>();
    if (devices.isEmpty) return const SizedBox.shrink();
    return SettingsCard(
      title: 'Signed in on',
      children: [
        for (final d in devices)
          SettingRow(
            icon: _icon(d),
            title: _name(d),
            shrinkTo: 0.75,
            subtitle: d['current'] == true ? 'This device' : 'Used ${shortDate(d['last_seen_at'])}',
            subtitleIcon: d['current'] == true ? Icons.check_circle : null,
            subtitleColor: d['current'] == true ? _good(context) : null,
            // One device at a time: a lost phone, an old tablet. This device
            // signs out from Sign out, not from here.
            trailing: d['current'] == true
                ? null
                : RowIconButton(
                    icon: Icons.logout,
                    tooltip: 'Sign out ${_name(d)}',
                    onPressed: () => _signOutOne(context, ref, d),
                  ),
          ),
        if (devices.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              onPressed: () async {
                final sure = await confirmAction(
                  context,
                  title: 'Sign out other devices?',
                  body: 'Only this device stays signed in.',
                  action: 'Sign out',
                );
                if (!sure || !context.mounted) return;
                await runWithFeedback(context, ref, () async {
                  await ref.read(apiProvider).signOutOthers();
                  ref.invalidate(accountProvider);
                }, done: 'Other devices signed out.');
              },
              icon: const Icon(Icons.logout),
              label: const Text('Sign out others'),
            ),
          ),
      ],
    );
  }

  /// "iPad" from "iPad · iOS 17.7", or the kind of device.
  static String _name(Map<String, dynamic> d) {
    final label = (d['label'] as String?)?.trim() ?? '';
    return label.isNotEmpty ? _shortDevice(label) : _platform(d['platform']);
  }

  static IconData _icon(Map<String, dynamic> d) {
    final label = '${d['label'] ?? ''}'.toLowerCase();
    return switch (d['platform']) {
      'ios' => label.contains('ipad') ? Icons.tablet_mac_outlined : Icons.phone_iphone,
      'android' => Icons.phone_android,
      'windows' => Icons.computer_outlined,
      'web' => Icons.language,
      _ => label.contains('ipad')
          ? Icons.tablet_mac_outlined
          : label.contains('iphone')
              ? Icons.phone_iphone
              : label.contains('windows')
                  ? Icons.computer_outlined
                  : Icons.smartphone_outlined,
    };
  }
}
