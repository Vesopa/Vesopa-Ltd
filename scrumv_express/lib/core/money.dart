/// £ from pence, the way every Vesopa screen shows money.
String money(num minor) {
  final pence = minor.round();
  final sign = pence < 0 ? '-' : '';
  final abs = pence.abs();
  final pounds = abs ~/ 100;
  final rest = (abs % 100).toString().padLeft(2, '0');
  final grouped = pounds.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return '$sign£$grouped.$rest';
}

/// Pence from what somebody typed ("2.5", "£2.50", "2"); null if it is not money.
int? pence(String typed) {
  final t = typed.replaceAll('£', '').replaceAll(',', '').trim();
  if (!RegExp(r'^\d{1,4}(\.\d{1,2})?$').hasMatch(t)) return null;
  final parts = t.split('.');
  final pounds = int.parse(parts[0]);
  final p = parts.length == 2 ? int.parse(parts[1].padRight(2, '0')) : 0;
  return pounds * 100 + p;
}
