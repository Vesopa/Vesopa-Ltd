/// A PIN pad, asked for as a question rather than as a lock screen.
///
/// The idle screen has a pad of its own and keeps it: that one is the lock on
/// the till and owns the whole display. This is the small version — "who is
/// this?" asked in the middle of something else — and it exists because two
/// features now need it and neither of them is signing on.
///
/// A time clock anybody can punch on a colleague's behalf proves nothing, and a
/// Sign On key that hands the till to whoever presses it is not a handover, it
/// is an unlocked till. Both are answered by asking for four digits.
///
/// Deliberately its own pad rather than the platform keyboard: a counter
/// terminal has no keyboard, and the one it can raise covers the dialog.
library;

import 'package:flutter/material.dart' hide Text;

import 'package:vesopa_epos/i18n/i18n.dart';
/// A staff PIN is 1 to 8 digits, unique per venue (owner, 2026-12-16). A pad
/// signs on the moment the digits are exactly somebody's PIN
/// (StaffRepository.isWholePin, which pauses briefly when another PIN starts
/// with them), and at eight digits it checks what was typed, so a wrong PIN is
/// told, cleared and typed again.
const maxPinLength = 8;

/// No empty slots: one dot per digit typed (owner, 2026-12-17).
const pinDots = 0;

/// Ask for a PIN. Resolves to the digits typed, or null if it was dismissed.
///
/// One question, one answer: a wrong PIN closes this and it is the caller's
/// job to decide what happens next. Where the answer is "ask again" — the sign
/// on pad, the idle screen — build on [PinPad] instead, so a mistyped digit
/// does not cost a dialog dismissal and a reopen.
///
/// [isWholePin] answers early on an exact PIN; without it the dialog answers
/// at [maxPinLength] digits.
Future<String?> askForPin(
  BuildContext context,
  String title, {
  Future<bool> Function(String typed)? isWholePin,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _PinDialog(title: title, isWholePin: isWholePin),
    );

/// The dots and the keypad, without any opinion about what checks the answer.
///
/// Pulled out of the dialog below because the sign on pad needs the same keys
/// and emphatically not the same behaviour on a miss. Two copies of a keypad is
/// how one of them ends up with the backspace key in a different place from the
/// other, on the same till, for the same staff member.
class PinPad extends StatelessWidget {
  const PinPad({
    super.key,
    required this.pin,
    required this.onKey,
    this.length = pinDots,
    this.enabled = true,
  });

  /// What has been typed so far. Drawn as dots, never as digits.
  final String pin;

  /// A digit, or `<` for backspace.
  final ValueChanged<String> onKey;

  final int length;

  /// False while an answer is being checked, so a second press cannot start a
  /// second check against a PIN that is already being looked up.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Dots, not the digits. Somebody types this at a counter with a queue
        // behind them.
        if (pin.isEmpty)
          SizedBox(
            height: 14,
            child: Text(
              '1 to 8 digits',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < (pin.length > length ? pin.length : length); i++)
              Container(
                width: 14,
                height: 14,
                margin: const EdgeInsets.symmetric(horizontal: 7),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < pin.length
                      ? scheme.primary
                      : scheme.surfaceContainerHighest,
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
          ['', '0', '<'],
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final key in row)
                  SizedBox(
                    width: 72,
                    height: 52,
                    child: key.isEmpty
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: OutlinedButton(
                              onPressed: enabled ? () => onKey(key) : null,
                              child: key == '<'
                                  ? const Icon(
                                      Icons.backspace_outlined,
                                      size: 18,
                                    )
                                  : Text(
                                      key,
                                      style: const TextStyle(fontSize: 20),
                                    ),
                            ),
                          ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.title, this.isWholePin});

  final String title;
  final Future<bool> Function(String typed)? isWholePin;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  String _pin = '';

  void _key(String key) {
    setState(() {
      if (key == '<') {
        if (_pin.isNotEmpty) _pin = _pin.substring(0, _pin.length - 1);
      } else if (_pin.length < maxPinLength) {
        _pin += key;
      }
    });
    if (key != '<') _answerIfWhole();
  }

  Future<void> _answerIfWhole() async {
    final typed = _pin;
    if (typed.isEmpty) return;
    final whole = typed.length >= maxPinLength ||
        (widget.isWholePin != null && await widget.isWholePin!(typed));
    // Only if nothing more was typed while that was looked up.
    if (!whole || !mounted || _pin != typed) return;
    Navigator.of(context).pop(typed);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 260,
      child: PinPad(pin: _pin, onKey: _key),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
    ],
  );
}
