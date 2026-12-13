import 'package:flutter/material.dart';

import '../app/theme.dart';
import 'api.dart';

/// A failure in words, with a way to try again.
class ErrorPanel extends StatelessWidget {
  const ErrorPanel({super.key, required this.error, this.onRetry});
  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final offline = error is ApiException && (error as ApiException).offline;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(offline ? Icons.wifi_off_rounded : Icons.error_outline_rounded, size: 48, color: Brand.crema),
          const SizedBox(height: 12),
          Text(messageOf(error), textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
          if (onRetry != null) ...[
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('Try again')),
          ],
        ]),
      ),
    );
  }
}

String messageOf(Object error) {
  if (error is ApiException) return error.message;
  return 'Something went wrong. Please try again.';
}

void showMessage(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: error ? Brand.danger : Brand.ink,
    ));
}

/// "Powered by Vesopa EPOS", where the app names what it runs on.
class PoweredBy extends StatelessWidget {
  const PoweredBy({super.key, this.light = false});
  final bool light;
  @override
  Widget build(BuildContext context) => Text(
        'Powered by Vesopa EPOS',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12,
          letterSpacing: 0.4,
          color: (light ? Brand.cream : Brand.ink).withValues(alpha: 0.6),
        ),
      );
}

/// A busy button: disabled with a spinner while [busy].
class BusyButton extends StatelessWidget {
  const BusyButton({super.key, required this.label, required this.onPressed, this.busy = false, this.icon});
  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: busy ? null : onPressed,
        child: busy
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Brand.cream))
            : Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
                Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
              ]),
      );
}

/// A dialog with one text box. It owns its controller, so nothing is
/// disposed while the dialog is still animating away. Answers the text, or
/// null when cancelled. [check] answers a problem to show, or null when the
/// text will do.
class TextPromptDialog extends StatefulWidget {
  const TextPromptDialog({
    super.key,
    required this.title,
    required this.action,
    this.initial = '',
    this.hint,
    this.help,
    this.intro,
    this.keyboard = TextInputType.text,
    this.obscure = false,
    this.maxLength,
    this.multiline = false,
    this.capitalise = TextCapitalization.sentences,
    this.check,
    this.danger = false,
    this.cancel = 'Cancel',
  });

  final String title;
  final String action;
  final String initial;
  final String? hint;
  final String? help;
  final String? intro;
  final TextInputType keyboard;
  final bool obscure;
  final int? maxLength;
  final bool multiline;
  final TextCapitalization capitalise;
  final String? Function(String)? check;
  final bool danger;
  final String cancel;

  @override
  State<TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<TextPromptDialog> {
  late final c = TextEditingController(text: widget.initial);
  String? problem;

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  void submit() {
    final p = widget.check?.call(c.text);
    if (p != null) {
      setState(() => problem = p);
      return;
    }
    Navigator.pop(context, c.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.intro != null) ...[Text(widget.intro!), const SizedBox(height: 12)],
          TextField(
            controller: c,
            autofocus: true,
            obscureText: widget.obscure,
            keyboardType: widget.multiline ? TextInputType.multiline : widget.keyboard,
            textCapitalization: widget.capitalise,
            maxLength: widget.maxLength,
            minLines: 1,
            maxLines: widget.multiline ? 3 : 1,
            onSubmitted: widget.multiline ? null : (_) => submit(),
            decoration: InputDecoration(hintText: widget.hint, helperText: widget.help, helperMaxLines: 3, errorText: problem),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(widget.cancel)),
          FilledButton(
            style: widget.danger ? FilledButton.styleFrom(backgroundColor: Brand.danger, foregroundColor: Colors.white) : null,
            onPressed: submit,
            child: Text(widget.action),
          ),
        ],
      );
}
