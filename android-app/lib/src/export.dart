import 'package:csv/csv.dart';
import 'package:excel/excel.dart';

import 'models.dart';

String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _time(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// CSV of one session: every registered student plus guests.
///
/// Starts with a UTF-8 byte order mark so Excel shows Arabic names correctly.
String sessionCsv(
  Section section,
  Session session,
  List<AttendanceRecord> records,
) {
  final sorted = [...records]
    ..sort((a, b) {
      final s = a.status.index.compareTo(b.status.index);
      return s != 0 ? s : a.studentId.compareTo(b.studentId);
    });
  final rows = <List<Object?>>[
    [
      'Course',
      'Section',
      'Date',
      'Student ID',
      'Name',
      'Status',
      'Method',
      'Time',
      'Entered in university system',
      'Note',
    ],
    for (final r in sorted)
      [
        section.title,
        section.subtitle,
        _date(session.startedAt),
        r.studentId,
        r.name,
        r.status.name,
        r.method.name,
        r.status == RecordStatus.absent ? '' : _time(r.recordedAt),
        r.status == RecordStatus.absent ? (r.entered ? 'yes' : 'no') : '',
        r.note,
      ],
  ];
  return '\uFEFF${Csv().encode(rows)}';
}

/// CSV with one row per registered student and one column per session
/// (P = present, A = absent), plus absence totals.
String sectionMatrixCsv(
  Section section,
  List<Enrollment> roster,
  List<Session> sessions,
  Map<String, List<AttendanceRecord>> recordsBySession,
) {
  final closed =
      sessions.where((s) => s.status == SessionStatus.closed).toList()
        ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
  final lookup = <String, Map<String, RecordStatus>>{
    for (final s in closed)
      s.id: {
        for (final r in recordsBySession[s.id] ?? const <AttendanceRecord>[])
          r.studentId: r.status,
      },
  };
  final rows = <List<Object?>>[
    [
      'Student ID',
      'Name',
      for (final s in closed) '${_date(s.startedAt)} ${_time(s.startedAt)}',
      'Absences',
      'Sessions',
    ],
  ];
  for (final e in roster) {
    var absences = 0;
    final cells = <String>[];
    for (final s in closed) {
      final st = lookup[s.id]![e.studentId];
      if (st == RecordStatus.present) {
        cells.add('P');
      } else if (st == RecordStatus.absent) {
        cells.add('A');
        absences++;
      } else {
        cells.add(''); // enrolled after this session
      }
    }
    rows.add([e.studentId, e.name, ...cells, absences, closed.length]);
  }
  return '\uFEFF${Csv().encode(rows)}';
}

/// Absentee IDs, one per line, for pasting.
String absentIdsText(List<AttendanceRecord> records) => records
    .where((r) => r.status == RecordStatus.absent)
    .map((r) => r.name.isEmpty ? r.studentId : '${r.studentId}\t${r.name}')
    .join('\n');

/// The course's attendance in the university class-list layout
/// (Code, Student Name, English Name, then one numbered column per session),
/// as an .xlsx file. A second sheet lists the date of each numbered session.
List<int> classListXlsx(
  Section section,
  List<Enrollment> roster,
  List<Session> sessions,
  Map<String, List<AttendanceRecord>> recordsBySession,
) {
  final closed =
      sessions.where((s) => s.status == SessionStatus.closed).toList()
        ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
  final lookup = <String, Map<String, RecordStatus>>{
    for (final s in closed)
      s.id: {
        for (final r in recordsBySession[s.id] ?? const <AttendanceRecord>[])
          r.studentId: r.status,
      },
  };
  final book = Excel.createExcel();
  final defaultName = book.getDefaultSheet()!;
  final sheetName = section.courseCode.isEmpty
      ? 'Attendance'
      : section.courseCode;
  book.rename(defaultName, sheetName);
  final sheet = book[sheetName];
  sheet.appendRow([
    TextCellValue('Code'),
    TextCellValue('Student Name'),
    TextCellValue('English Name'),
    for (var i = 0; i < closed.length; i++) IntCellValue(i + 1),
    TextCellValue('Absences'),
  ]);
  for (final e in roster) {
    var absences = 0;
    final cells = <CellValue?>[];
    for (final s in closed) {
      final st = lookup[s.id]![e.studentId];
      if (st == RecordStatus.present) {
        cells.add(TextCellValue('P'));
      } else if (st == RecordStatus.absent) {
        cells.add(TextCellValue('A'));
        absences++;
      } else {
        cells.add(null);
      }
    }
    sheet.appendRow([
      TextCellValue(e.studentId),
      TextCellValue(e.name),
      TextCellValue(e.nameEn),
      ...cells,
      IntCellValue(absences),
    ]);
  }
  final key = book['Sessions'];
  key.appendRow([
    TextCellValue('No.'),
    TextCellValue('Date'),
    TextCellValue('Start'),
    TextCellValue('Present'),
    TextCellValue('Absent'),
  ]);
  for (var i = 0; i < closed.length; i++) {
    final st = lookup[closed[i].id]!.values;
    key.appendRow([
      IntCellValue(i + 1),
      TextCellValue(_date(closed[i].startedAt)),
      TextCellValue(_time(closed[i].startedAt)),
      IntCellValue(st.where((x) => x == RecordStatus.present).length),
      IntCellValue(st.where((x) => x == RecordStatus.absent).length),
    ]);
  }
  return book.encode()!;
}
