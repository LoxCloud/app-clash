/// Reading the Connect JSON a LoxCloud backend sends.
///
/// The backend answers with the **Proto3 JSON mapping**, not with whatever the
/// Go structs marshal to: field names are lowerCamelCase (`refreshToken`,
/// `is2faEnabled`, `subInfo`), and every `int64` is a JSON *string*, because a
/// 64-bit integer does not fit a JavaScript number. Both of those differ from
/// the Go field tags, so nothing here may assume the Go spelling.
library;

/// Reads an `int64` that Proto3 JSON wrote as a string, tolerating a number.
///
/// A backend that marshals with a different encoder may send either, so both
/// are accepted; anything else is null rather than a throw, because one odd
/// field should not fail a whole login.
int? protoInt64(Object? value) {
  return switch (value) {
    final int number => number,
    final String text => int.tryParse(text.trim()),
    final double number when number == number.truncateToDouble() =>
      number.toInt(),
    _ => null,
  };
}

/// Reads a `bool` that may have arrived as a string.
bool? protoBool(Object? value) {
  return switch (value) {
    final bool flag => flag,
    'true' => true,
    'false' => false,
    _ => null,
  };
}

/// Reads a repeated field, treating a missing one as empty.
List<Object?> protoList(Object? value) {
  return switch (value) {
    final List<Object?> list => list,
    _ => const [],
  };
}

/// Reads a nested message, treating a missing one as empty.
Map<String, Object?> protoMessage(Object? value) {
  return switch (value) {
    final Map<String, Object?> map => map,
    final Map<Object?, Object?> map => {
      for (final MapEntry(:key, :value) in map.entries) '$key': value,
    },
    _ => const {},
  };
}

/// Reads a string field, or null when absent or not a string.
String? protoString(Object? value) => value is String ? value : null;

/// A `Timestamp`, which Proto3 JSON writes as RFC 3339 text.
///
/// Returned as UTC. A timestamp without an offset is taken as UTC, which is what
/// the backend writes: `DateTime.parse` would read such a value as local time,
/// shifting every expiry by the machine's offset.
DateTime? protoTimestamp(Object? value) {
  final text = protoString(value);
  if (text == null || text.isEmpty) return null;
  final parsed = DateTime.tryParse(text);
  if (parsed == null) return null;
  return parsed.isUtc
      ? parsed
      : DateTime.utc(
          parsed.year,
          parsed.month,
          parsed.day,
          parsed.hour,
          parsed.minute,
          parsed.second,
          parsed.millisecond,
          parsed.microsecond,
        );
}

DateTime? protoUnixTime(Object? value) {
  final seconds = protoInt64(value);
  if (seconds == null || seconds <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
}
