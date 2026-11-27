import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';

import 'student_id.dart';
import 'xlsx_reader.dart';

class RosterRow {
  final String studentId;
  final String name;

  /// Latin-script name, when the file has one (empty otherwise).
  final String nameEn;
  const RosterRow(this.studentId, this.name, [this.nameEn = '']);
}

class RosterParseResult {
  final List<RosterRow> rows;

  /// Rows that were skipped because they had no usable ID.
  final int skipped;

  /// Same ID listed more than once (only the first is kept).
  final int duplicates;

  /// Human-readable description of which columns were used.
  final String columnsUsed;

  /// Course code and section guessed from the file and sheet names, for
  /// example "64713-7950021.xlsx" gives "64713" and "7950021".
  final String suggestedCode;
  final String suggestedGroup;

  /// The file name the roster came from.
  final String fileName;

  const RosterParseResult({
    required this.rows,
    required this.skipped,
    required this.duplicates,
    required this.columnsUsed,
    this.suggestedCode = '',
    this.suggestedGroup = '',
    this.fileName = '',
  });

  RosterParseResult withSource(String fileName, String sheetName) {
    final stem = fileName.contains('.')
        ? fileName.substring(0, fileName.lastIndexOf('.'))
        : fileName;
    // Drop copy suffixes such as " (1)".
    final clean = stem.replaceAll(RegExp(r'\s*\(\d+\)\s*$'), '').trim();
    final parts = clean
        .split(RegExp(r'[-_ ]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    var code = parts.isNotEmpty ? parts.first : '';
    var group = parts.length > 1 ? parts.sublist(1).join('-') : '';
    final sheet = sheetName.trim();
    if (sheet.isNotEmpty &&
        !RegExp(
          r'^(sheet|ورقة)\s*\d*$',
          caseSensitive: false,
        ).hasMatch(sheet)) {
      if (code.isEmpty || !RegExp(r'^\d+$').hasMatch(code)) {
        if (sheet != code) group = group.isEmpty ? code : group;
        code = sheet;
      }
    }
    return RosterParseResult(
      rows: rows,
      skipped: skipped,
      duplicates: duplicates,
      columnsUsed: columnsUsed,
      suggestedCode: code,
      suggestedGroup: group,
      fileName: fileName,
    );
  }
}

class RosterFormatException implements Exception {
  final String message;
  RosterFormatException(this.message);
  @override
  String toString() => message;
}

/// Parses a roster file (.xlsx, .csv or .txt) into student rows.
RosterParseResult parseRosterFile(String fileName, Uint8List bytes) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.xls')) {
    throw RosterFormatException(
      'Old .xls files are not supported. Open the file in Excel and save it as .xlsx or .csv.',
    );
  }
  final isZip = bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  if (lower.endsWith('.xlsx') || isZip) {
    final XlsxSheet sheet;
    try {
      sheet = readFirstXlsxSheet(bytes);
    } on XlsxReadException catch (e) {
      throw RosterFormatException(e.message);
    } on FormatException {
      throw RosterFormatException('This Excel file could not be read.');
    }
    return parseRosterTable(sheet.rows).withSource(fileName, sheet.name);
  }
  return parseRosterTable(_readCsv(_decodeText(bytes)))
      .withSource(fileName, '');
}

String _decodeText(Uint8List bytes) {
  var b = bytes;
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
    b = b.sublist(3);
  }
  try {
    return utf8.decode(b);
  } on FormatException {
    // Excel on Windows often saves CSV in a legacy code page.
    return latin1.decode(b);
  }
}

List<List<String>> _readCsv(String text) {
  // The csv package detects the delimiter (, ; tab |) and line endings.
  final rows = Csv(autoDetect: true, dynamicTyping: false).decode(text);
  return rows.map((r) => r.map((c) => c?.toString() ?? '').toList()).toList();
}

const _idHeaderWords = [
  'student id',
  'studentid',
  'student_id',
  'id',
  'student no',
  'student number',
  'code',
  'student code',
  'academic id',
  'university id',
  'reg no',
  'registration',
  'seat',
  'رقم',
  'الرقم',
  'كود',
  'الكود',
  'رقم الطالب',
  'كود الطالب',
  'الرقم الجامعي',
  'رقم القيد',
];

const _nameHeaderWords = [
  'name',
  'student name',
  'full name',
  'arabic name',
  'الاسم',
  'اسم',
  'اسم الطالب',
];

const _englishNameHeaderWords = [
  'english name',
  'name (english)',
  'name in english',
  'name_en',
  'en name',
  'الاسم بالانجليزية',
  'الاسم باللغة الانجليزية',
  'الاسم بالإنجليزية',
];

bool _hasArabic(String s) => RegExp(r'[\u0600-\u06FF]').hasMatch(s);

int _scoreHeader(String cell, List<String> words) {
  final c = cell.trim().toLowerCase();
  if (c.isEmpty) return 0;
  if (words.contains(c)) return 3;
  for (final w in words) {
    if (w.length > 2 && c.contains(w)) return 2;
  }
  return 0;
}

bool _looksLikeId(String s) {
  final n = normalizeId(s);
  return RegExp(r'^[0-9A-Z-]{3,20}$').hasMatch(n) && RegExp(r'\d').hasMatch(n);
}

/// Finds the ID and name columns and returns the student rows.
///
/// Works with or without a header row. If there is no recognisable header,
/// the ID column is the one whose values look most like IDs, and the name
/// column is the text column with the longest values.
RosterParseResult parseRosterTable(List<List<String>> table) {
  final rows = table.where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
  if (rows.isEmpty) {
    throw RosterFormatException('The file is empty.');
  }

  int? headerRow;
  int? idCol;
  int? nameCol;

  // Look for a header in the first 10 rows.
  for (var r = 0; r < rows.length && r < 10; r++) {
    var bestId = 0, bestName = 0;
    int? iCol, nCol;
    for (var c = 0; c < rows[r].length; c++) {
      final si = _scoreHeader(rows[r][c], _idHeaderWords);
      final sn = _scoreHeader(rows[r][c], _nameHeaderWords);
      if (si > bestId && si >= sn) {
        bestId = si;
        iCol = c;
      }
      if (sn > bestName && sn > si) {
        bestName = sn;
        nCol = c;
      }
    }
    if (iCol != null) {
      headerRow = r;
      idCol = iCol;
      nameCol = nCol;
      break;
    }
  }

  int? enCol;
  if (headerRow != null) {
    for (var c = 0; c < rows[headerRow].length; c++) {
      if (c == idCol) continue;
      if (_scoreHeader(rows[headerRow][c], _englishNameHeaderWords) > 0) {
        enCol = c;
        if (nameCol == c) nameCol = null;
        break;
      }
    }
    if (nameCol == null) {
      for (var c = 0; c < rows[headerRow].length; c++) {
        if (c == idCol || c == enCol) continue;
        if (_scoreHeader(rows[headerRow][c], _nameHeaderWords) > 0) {
          nameCol = c;
          break;
        }
      }
    }
  }

  final dataStart = headerRow == null ? 0 : headerRow + 1;
  final data = rows.sublist(dataStart);
  final width = data.fold<int>(0, (m, r) => r.length > m ? r.length : m);

  if (idCol == null) {
    // No header: pick the column with the most ID-like values.
    var best = -1;
    for (var c = 0; c < width; c++) {
      final n = data.where((r) => c < r.length && _looksLikeId(r[c])).length;
      if (n > best) {
        best = n;
        idCol = c;
      }
    }
    if (idCol == null || best <= 0) {
      throw RosterFormatException(
        'Could not find a student ID column. Put the IDs in a column titled "Student ID".',
      );
    }
  }

  if (nameCol == null) {
    // Pick the column (other than ID) with the longest non-ID text.
    var bestLen = 0.0;
    for (var c = 0; c < width; c++) {
      if (c == idCol || c == enCol) continue;
      final vals = data
          .where((r) => c < r.length && r[c].trim().isNotEmpty)
          .map((r) => r[c].trim())
          .toList();
      if (vals.isEmpty) continue;
      final textual = vals.where((v) => !_looksLikeId(v)).length;
      if (textual < vals.length / 2) continue;
      final avg = vals.fold<int>(0, (s, v) => s + v.length) / vals.length;
      if (avg > bestLen) {
        bestLen = avg;
        nameCol = c;
      }
    }
  }

  final seen = <String>{};
  final out = <RosterRow>[];
  var skipped = 0, dups = 0;
  for (final r in data) {
    final rawId = idCol < r.length ? r[idCol] : '';
    final id = normalizeId(rawId);
    if (id.isEmpty || !_looksLikeId(id)) {
      skipped++;
      continue;
    }
    if (!seen.add(id)) {
      dups++;
      continue;
    }
    var name = (nameCol != null && nameCol < r.length) ? r[nameCol].trim() : '';
    var en = (enCol != null && enCol < r.length) ? r[enCol].trim() : '';
    // Some systems repeat the Arabic name in the English column.
    if (en == name || _hasArabic(en)) en = '';
    if (name.isEmpty && en.isNotEmpty) {
      name = en;
      en = '';
    }
    out.add(
      RosterRow(
        id,
        name.replaceAll(RegExp(r'\s+'), ' '),
        en.replaceAll(RegExp(r'\s+'), ' '),
      ),
    );
  }

  if (out.isEmpty) {
    throw RosterFormatException('No student IDs were found in the file.');
  }

  String colLabel(int c) =>
      headerRow != null &&
          c < rows[headerRow].length &&
          rows[headerRow][c].trim().isNotEmpty
      ? '"${rows[headerRow][c].trim()}"'
      : 'column ${c + 1}';

  return RosterParseResult(
    rows: out,
    skipped: skipped,
    duplicates: dups,
    columnsUsed:
        'IDs from ${colLabel(idCol)}${nameCol != null ? ', names from ${colLabel(nameCol)}' : ', no name column found'}'
        '${enCol != null ? ', English names from ${colLabel(enCol)}' : ''}',
  );
}
