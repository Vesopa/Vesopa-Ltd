/// Reading JSON that came over the network: a wrong type is a default, never
/// a crash.
int asInt(Object? v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) return int.tryParse(v) ?? double.tryParse(v)?.round() ?? fallback;
  if (v is bool) return v ? 1 : 0;
  return fallback;
}

int? asIntOrNull(Object? v) => v == null ? null : asInt(v);

double? asDouble(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

String asString(Object? v, [String fallback = '']) => v == null ? fallback : v.toString();

String? asStringOrNull(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

bool asBool(Object? v) => v == true || v == 1 || v == '1' || v == 'true';

List<Map<String, dynamic>> asMaps(Object? v) =>
    v is List ? v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList() : const [];

Map<String, dynamic> asMap(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};

DateTime? asTime(Object? v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();
