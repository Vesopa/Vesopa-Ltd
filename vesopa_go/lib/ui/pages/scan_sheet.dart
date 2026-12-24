/// One camera sheet for everything Go scans: a table's QR, a product barcode
/// or PLU, a gift card or a member's card. It answers with the code; the
/// caller decides what the code means.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../nfc/code_camera.dart';
import '../theme.dart';
import '../tv.dart';
import 'package:vesopa_go/l10n/tr.dart';

Future<String?> scanCode(BuildContext context, {required String title, String hint = ''}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => _ScanSheet(title: title, hint: hint),
    );

class _ScanSheet extends StatefulWidget {
  const _ScanSheet({required this.title, required this.hint});
  final String title;
  final String hint;
  @override
  State<_ScanSheet> createState() => _ScanSheetState();
}

class _ScanSheetState extends State<_ScanSheet> {
  final _typed = TextEditingController();
  bool _done = false;
  bool _camera = GoDevice.hasCamera;

  void _finish(String code) {
    if (_done || code.trim().isEmpty) return;
    _done = true;
    HapticFeedback.mediumImpact();
    Navigator.pop(context, code.trim());
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.title, style: t.titleLarge),
          if (widget.hint.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(widget.hint, style: t.bodyMedium)),
          const SizedBox(height: 14),
          // No camera (a TV, a stick, a box): the number only.
          if (_camera) SizedBox(
            height: 300,
            child: CodeCameraView(onCode: _finish, radius: Tp.radius, onNone: () => setState(() => _camera = false)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _typed,
            autofocus: !_camera,
            textInputAction: TextInputAction.done,
            onSubmitted: _finish,
            decoration: InputDecoration(
              labelText: _camera ? tr('Or type the number') : tr('Type the number'),
              suffixIcon: IconButton(tooltip: tr('Use this number'), icon: const Icon(Icons.arrow_forward_rounded), onPressed: () => _finish(_typed.text)),
            ),
          ),
        ]),
      ),
    );
  }
}
