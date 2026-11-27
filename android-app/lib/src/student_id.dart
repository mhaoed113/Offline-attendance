// Rules for turning raw QR text or spreadsheet cells into student IDs, and
// for matching a scan against a roster.

/// Cleans an ID read from a spreadsheet cell or a QR code.
///
/// * trims spaces and invisible characters,
/// * converts Arabic-Indic and Persian digits to ASCII digits,
/// * drops a trailing ".0" that Excel adds to numbers,
/// * upper-cases letters.
String normalizeId(String raw) {
  var s = raw.trim();
  s = s.replaceAll(
    RegExp('[\\u200B-\\u200F\\u202A-\\u202E\\u2066-\\u2069\\uFEFF]'),
    '',
  );
  final buf = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      buf.writeCharCode(0x30 + r - 0x0660); // Arabic-Indic digits
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      buf.writeCharCode(0x30 + r - 0x06F0); // Persian digits
    } else {
      buf.writeCharCode(r);
    }
  }
  s = buf.toString().replaceAll(RegExp(r'\s+'), '');
  if (RegExp(r'^\d+\.0+$').hasMatch(s)) {
    s = s.substring(0, s.indexOf('.'));
  }
  return s.toUpperCase();
}

bool _allDigits(String s) => s.isNotEmpty && RegExp(r'^\d+$').hasMatch(s);

String _stripLeadingZeros(String s) {
  final t = s.replaceFirst(RegExp(r'^0+'), '');
  return t.isEmpty ? '0' : t;
}

/// Looks up roster IDs quickly, tolerating the usual differences between a
/// QR code and a spreadsheet: leading zeros lost by Excel, and QR codes that
/// hold more than the bare ID (for example "ID:2021001;NAME:...").
class RosterIndex {
  final Map<String, String> _exact = {};
  final Map<String, String> _numeric = {};

  RosterIndex(Iterable<String> rosterIds) {
    for (final id in rosterIds) {
      final n = normalizeId(id);
      if (n.isEmpty) continue;
      _exact[n] = id;
      if (_allDigits(n)) _numeric[_stripLeadingZeros(n)] = id;
    }
  }

  bool get isEmpty => _exact.isEmpty;

  /// Returns the roster ID this scan refers to, or null if none matches.
  String? match(String raw) {
    final n = normalizeId(raw);
    if (n.isEmpty) return null;
    final direct = _lookup(n);
    if (direct != null) return direct;

    // The QR may carry extra text: try each alphanumeric token, longest first.
    final tokens =
        raw
            .split(RegExp(r'[^0-9A-Za-z٠-٩۰-۹]+'))
            .map(normalizeId)
            .where((t) => t.length >= 3)
            .toList()
          ..sort((a, b) => b.length.compareTo(a.length));
    for (final t in tokens) {
      final hit = _lookup(t);
      if (hit != null) return hit;
    }
    return null;
  }

  String? _lookup(String n) {
    final e = _exact[n];
    if (e != null) return e;
    if (_allDigits(n)) return _numeric[_stripLeadingZeros(n)];
    return null;
  }
}

/// Best guess at the ID inside an unregistered QR code, for showing to the
/// TA and storing on a guest record.
String bestGuessId(String raw) {
  final n = normalizeId(raw);
  if (RegExp(r'^[0-9A-Z-]{3,20}$').hasMatch(n)) return n;
  final digits = RegExp(r'\d{4,}').allMatches(raw).map((m) => m.group(0)!);
  if (digits.isNotEmpty) {
    return digits.reduce((a, b) => a.length >= b.length ? a : b);
  }
  return n.length > 40 ? n.substring(0, 40) : n;
}
