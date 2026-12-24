/// A new customer, or a change to one: their name, mobile and email, and for
/// a new one whether they want offers. It stays open until the back office has
/// taken it, so nothing typed is lost to a bad connection.
library;

import 'package:flutter/material.dart';

import '../../data/customer.dart';
import 'customer_view.dart' show limeButton;
import 'package:vesopa_go/l10n/tr.dart';

/// What was typed, trimmed.
typedef CustomerDetails = ({String name, String phone, String email, bool marketing});

/// Asks for a customer's details. [save] keeps them and answers what went
/// wrong, or null. Answers what was saved, or null when the sheet was closed.
Future<CustomerDetails?> askCustomerDetails(BuildContext context, {GoCustomer? customer, required Future<String?> Function(CustomerDetails) save}) =>
    showModalBottomSheet<CustomerDetails>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => _CustomerForm(customer: customer, save: save),
    );

class _CustomerForm extends StatefulWidget {
  const _CustomerForm({required this.customer, required this.save});
  final GoCustomer? customer;
  final Future<String?> Function(CustomerDetails) save;

  @override
  State<_CustomerForm> createState() => _CustomerFormState();
}

class _CustomerFormState extends State<_CustomerForm> {
  late final _name = TextEditingController(text: widget.customer?.name);
  late final _phone = TextEditingController(text: widget.customer?.phone);
  late final _email = TextEditingController(text: widget.customer?.email);
  bool _marketing = false;
  bool _busy = false;
  bool _noName = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final d = (name: _name.text.trim(), phone: _phone.text.trim(), email: _email.text.trim(), marketing: _marketing);
    setState(() {
      _noName = d.name.isEmpty;
      _error = null;
      _busy = !_noName;
    });
    if (_noName) return;
    final wrong = await widget.save(d);
    if (!mounted) return;
    if (wrong == null) return Navigator.pop(context, d);
    setState(() {
      _busy = false;
      _error = wrong;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.customer;
    Widget field(String key, TextEditingController text, IconData icon, String label,
            {TextInputType? keyboard, TextCapitalization capitals = TextCapitalization.none, String? wrong, bool last = false}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            key: ValueKey(key),
            controller: text,
            autofocus: key == 'customer-name',
            keyboardType: keyboard,
            textCapitalization: capitals,
            autocorrect: false,
            textInputAction: last ? TextInputAction.done : TextInputAction.next,
            onSubmitted: last ? (_) => _save() : null,
            decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon), errorText: wrong),
          ),
        );
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          header: true,
          child: Text(c == null ? tr('New customer') : tr('Edit {0}', [c.name]), style: const TextStyle(fontSize: 24, height: 1.2, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 18),
        field('customer-name', _name, Icons.person_outline_rounded, tr('Name'), capitals: TextCapitalization.words, wrong: _noName ? tr('Type their name first') : null),
        field('customer-phone', _phone, Icons.call_outlined, tr('Mobile'), keyboard: TextInputType.phone),
        field('customer-mail', _email, Icons.mail_outline_rounded, tr('Email'), keyboard: TextInputType.emailAddress, last: true),
        if (c == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(tr('Happy to hear about offers')),
              value: _marketing,
              onChanged: (v) => setState(() => _marketing = v),
            ),
          ),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!, style: TextStyle(fontSize: 15, color: Theme.of(context).colorScheme.error))),
        FilledButton(
          key: const ValueKey('customer-save'),
          style: limeButton(height: 58),
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
              : Text(c == null ? tr('Add and join loyalty') : tr('Save'), textAlign: TextAlign.center),
        ),
      ]),
    );
  }
}
