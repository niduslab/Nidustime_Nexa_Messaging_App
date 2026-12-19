/// Unwraps the `{status, message, data}` envelope.
dynamic unwrap(dynamic res) => res is Map && res.containsKey('data') ? res['data'] : res;

Map<String, dynamic> asMap(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<dynamic> asList(dynamic v) => v is List ? v : const [];
int asInt(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
double asDouble(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
String asStr(dynamic v) => v == null ? '' : '$v';

String fmtMinutes(int m) => '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';

/// Minutes -> hour-based text for every time figure the backend sends in minutes:
/// `8h 30m`, `45m`, `3h`, `0h`, `-1h 15m`. Never raw minutes.
String fmtDuration(num minutes) {
  final total = minutes.abs().round();
  if (total == 0) return '0h';
  final h = total ~/ 60, m = total % 60;
  final body = h == 0 ? '${m}m' : (m == 0 ? '${h}h' : '${h}h ${m}m');
  return minutes < 0 ? '-$body' : body;
}
