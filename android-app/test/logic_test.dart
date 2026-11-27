import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_attendance/src/roster_import.dart';
import 'package:offline_attendance/src/student_id.dart';

void main() {
  group('normalizeId', () {
    test('trims, removes Excel .0 and upper-cases', () {
      expect(normalizeId(' 20210012.0 '), '20210012');
      expect(normalizeId('cs-1001'), 'CS-1001');
    });
    test('converts Arabic-Indic digits', () {
      expect(normalizeId('٢٠٢١٠٠١٢'), '20210012');
    });
    test('removes invisible direction marks', () {
      expect(normalizeId('‏2021‎0012'), '20210012');
    });
  });

  group('RosterIndex.match', () {
    final index = RosterIndex(['20210012', '00451', 'CS-77']);
    test('exact match', () => expect(index.match('20210012'), '20210012'));
    test('leading zeros lost by Excel still match', () {
      expect(index.match('451'), '00451');
      expect(index.match('000451'), '00451');
    });
    test('QR with extra text finds the ID inside', () {
      expect(index.match('ID:20210012;NAME:Ahmed Ali'), '20210012');
      expect(index.match('https://uni.edu/s?id=20210012'), '20210012');
    });
    test('unknown code returns null', () {
      expect(index.match('99999999'), isNull);
      expect(index.match('hello world'), isNull);
    });
  });

  group('parseRosterTable', () {
    test('finds English header columns', () {
      final r = parseRosterTable([
        ['Course roster CS201'],
        ['#', 'Student Name', 'Student ID', 'Email'],
        ['1', 'Ahmed Ali', '20210012', 'a@x.edu'],
        ['2', 'Mona Samir', '20210013', 'm@x.edu'],
        ['3', 'Mona Samir', '20210013', 'm@x.edu'],
        ['', '', '', ''],
      ]);
      expect(r.rows.map((e) => e.studentId), ['20210012', '20210013']);
      expect(r.rows.first.name, 'Ahmed Ali');
      expect(r.duplicates, 1);
    });

    test('finds Arabic header columns', () {
      final r = parseRosterTable([
        ['م', 'الاسم', 'الرقم الجامعي'],
        ['1', 'أحمد علي', '20210012'],
      ]);
      expect(r.rows.single.studentId, '20210012');
      expect(r.rows.single.name, 'أحمد علي');
    });

    test('works without a header', () {
      final r = parseRosterTable([
        ['Ahmed Ali', '20210012'],
        ['Mona Samir', '20210013'],
      ]);
      expect(r.rows.map((e) => e.studentId), ['20210012', '20210013']);
      expect(r.rows.last.name, 'Mona Samir');
    });

    test('rejects a file with no IDs', () {
      expect(
        () => parseRosterTable([
          ['Name'],
          ['Ahmed'],
        ]),
        throwsA(isA<RosterFormatException>()),
      );
    });
  });

  group('parseRosterFile', () {
    test('reads a semicolon CSV with BOM', () {
      final bytes = Uint8List.fromList([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode(
          'Student ID;Name\r\n20210012;Ahmed Ali\r\n20210013;Mona Samir\r\n',
        ),
      ]);
      final r = parseRosterFile('roster.csv', bytes);
      expect(r.rows.length, 2);
      expect(r.rows[1].name, 'Mona Samir');
    });

    test('reads an xlsx with numeric IDs', () {
      final book = Excel.createExcel();
      final sheet = book[book.getDefaultSheet()!];
      sheet.appendRow([TextCellValue('ID'), TextCellValue('Name')]);
      sheet.appendRow([IntCellValue(20210012), TextCellValue('Ahmed Ali')]);
      sheet.appendRow([DoubleCellValue(20210013), TextCellValue('Mona Samir')]);
      final bytes = Uint8List.fromList(book.encode()!);
      final r = parseRosterFile('roster.xlsx', bytes);
      expect(r.rows.map((e) => e.studentId), ['20210012', '20210013']);
    });

    test('explains that old .xls files need converting', () {
      expect(
        () => parseRosterFile('roster.xls', Uint8List(0)),
        throwsA(isA<RosterFormatException>()),
      );
    });
  });
}
