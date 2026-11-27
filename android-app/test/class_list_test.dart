import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_attendance/src/roster_import.dart';

void main() {
  // Same file layout as the university system's class list export
  // (namespace-prefixed XML, absolute part paths, a table), with fake names.
  test('reads the university class list format', () {
    final bytes = File('test/fixtures/12345-6789012.xlsx').readAsBytesSync();
    final r = parseRosterFile('12345-6789012.xlsx', bytes);
    expect(r.rows.length, 198);
    expect(r.columnsUsed, contains('"Code"'));
    expect(r.columnsUsed, contains('"Student Name"'));
    expect(r.columnsUsed, contains('"English Name"'));
    expect(r.rows.first.studentId, '72990001');
    expect(r.rows.every((x) => RegExp(r'^7299\d{4}$').hasMatch(x.studentId)), isTrue);
    // English column repeats the Arabic name for some students: treated as no English name.
    expect(r.rows.first.nameEn, '');
    expect(r.rows[1].nameEn, isNotEmpty);
    expect(r.suggestedCode, '12345');
    expect(r.suggestedGroup, '6789012');
  });

  test('file name suggestions', () {
    const base = RosterParseResult(rows: [], skipped: 0, duplicates: 0, columnsUsed: '');
    final a = base.withSource('64713-7950021 (1).xlsx', '64713');
    expect((a.suggestedCode, a.suggestedGroup), ('64713', '7950021'));
    final b = base.withSource('roster.xlsx', 'CS201');
    expect(b.suggestedCode, 'CS201');
  });
}
