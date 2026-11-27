// Load test with faculty-size data. Not part of the normal test run:
//   flutter test test_stress/stress_test.dart
//
// Fills a database on disk the way a full term would, then times the
// operations a TA does on the phone. Desktop timings; a mid-range phone is
// typically 3 to 5 times slower.

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_attendance/src/db.dart';
import 'package:offline_attendance/src/export.dart';
import 'package:offline_attendance/src/models.dart';
import 'package:offline_attendance/src/roster_import.dart';
import 'package:offline_attendance/src/student_id.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

Future<T> timed<T>(
  String label,
  Future<T> Function() f,
  Map<String, double> out,
) async {
  final sw = Stopwatch()..start();
  final r = await f();
  out[label] = sw.elapsedMicroseconds / 1000;
  return r;
}

Future<void> runScenario(
  String name,
  int sections,
  int students,
  int sessions,
) async {
  sqfliteFfiInit();
  final dir = await Directory.systemTemp.createTemp('stress');
  final path = '${dir.path}/attendance.db';
  final db = await AppDatabase.open(factory: databaseFactoryFfi, path: path);
  final rnd = Random(42);
  const uuid = Uuid();
  final t = <String, double>{};

  final fill = Stopwatch()..start();
  final ids = <int>[];
  for (var s = 0; s < sections; s++) {
    final roster = [
      for (var i = 0; i < students; i++)
        RosterRow(
          '72${(s * 1000 + i).toString().padLeft(6, '0')}',
          'طالب رقم $i في المجموعة $s',
          'Student $i of group $s',
        ),
    ];
    ids.add(
      await db.createSection(
        Section(
          courseCode: 'C$s',
          courseName: 'Course $s',
          kind: s.isEven ? 'Lecture' : 'Lab',
          group: 'G$s',
          createdAt: DateTime(2026, 9, 1),
        ),
        roster,
      ),
    );
    // A term of closed sessions, about 85% attendance, written in bulk.
    await db.db.transaction((txn) async {
      for (var k = 0; k < sessions; k++) {
        final sid = uuid.v4();
        final start = DateTime(2026, 9, 1).add(Duration(days: k * 3, hours: 9));
        await txn.insert(
          'sessions',
          Session(
            id: sid,
            sectionId: ids.last,
            startedAt: start,
            endedAt: start.add(const Duration(hours: 2)),
            status: SessionStatus.closed,
          ).toMap(),
        );
        final b = txn.batch();
        for (final r in roster) {
          final present = rnd.nextDouble() < 0.85;
          b.insert(
            'records',
            AttendanceRecord(
              id: uuid.v4(),
              sessionId: sid,
              studentId: r.studentId,
              name: r.name,
              status: present ? RecordStatus.present : RecordStatus.absent,
              method: present ? RecordMethod.scan : RecordMethod.auto,
              recordedAt: start,
              entered: !present && rnd.nextBool(),
            ).toMap(),
          );
        }
        await b.commit(noResult: true);
      }
    });
  }
  t['fill (setup, not user-facing)'] = fill.elapsedMilliseconds.toDouble();

  final target = ids[ids.length ~/ 2];
  await timed('home: list all courses', () => db.sectionSummaries(), t);
  await timed('course: session history', () => db.sessionSummaries(target), t);
  await timed('course: student absence totals', () => db.totals(target), t);
  await timed('scan screen: load roster', () => db.roster(target), t);

  // A live class: scan every student, one at a time, as the app does.
  final live = await db.startSession(target);
  final roster = await db.roster(target);
  final index = RosterIndex(roster.map((e) => e.studentId));
  final byId = {for (final e in roster) e.studentId: e};
  final perScan = <double>[];
  for (final e in roster.take((roster.length * 0.9).round())) {
    final sw = Stopwatch()..start();
    final id = index.match('ID:${e.studentId};X')!;
    await db.markPresent(live.id, byId[id]!);
    perScan.add(sw.elapsedMicroseconds / 1000);
  }
  perScan.sort();
  t['scan: save one scan (median)'] = perScan[perScan.length ~/ 2];
  t['scan: save one scan (slowest)'] = perScan.last;
  await timed(
    'end session (mark absentees)',
    () => db.closeSession(live.id),
    t,
  );
  await timed('session result: load records', () => db.records(live.id), t);

  final csv = await timed('export: whole course CSV', () async {
    return sectionMatrixCsv(
      (await db.section(target))!,
      roster,
      await db.sessions(target),
      await db.recordsForSection(target),
    );
  }, t);
  final backup = await timed(
    'backup: export everything',
    () => db.exportBackup(),
    t,
  );

  final total =
      (await db.db.rawQuery('SELECT COUNT(*) c FROM records')).first['c']
          as int;
  await db.close();
  final size = File(path).lengthSync();
  await dir.delete(recursive: true);

  // ignore: avoid_print
  print(
    '\n=== $name: $sections courses x $students students x $sessions sessions '
    '= $total attendance records, database ${(size / 1048576).toStringAsFixed(1)} MB, '
    'backup ${(backup.length / 1048576).toStringAsFixed(1)} MB, course CSV ${(csv.length / 1024).toStringAsFixed(0)} KB',
  );
  for (final e in t.entries) {
    // ignore: avoid_print
    print('${e.key.padRight(36)} ${e.value.toStringAsFixed(1).padLeft(10)} ms');
  }
}

void main() {
  test(
    'typical TA load',
    () => runScenario('Typical TA', 15, 200, 28),
    timeout: const Timeout(Duration(minutes: 10)),
  );
  test(
    'one phone holding a large share of the faculty',
    () => runScenario('Heavy', 120, 300, 30),
    timeout: const Timeout(Duration(minutes: 30)),
  );
}
