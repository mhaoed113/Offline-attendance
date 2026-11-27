import 'package:flutter_test/flutter_test.dart';
import 'package:offline_attendance/src/db.dart';
import 'package:offline_attendance/src/export.dart';
import 'package:offline_attendance/src/models.dart';
import 'package:offline_attendance/src/roster_import.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late AppDatabase db;
  late int sectionId;

  setUp(() async {
    db = await AppDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    sectionId = await db.createSection(
      Section(
        courseCode: 'CS201',
        courseName: 'Data Structures',
        kind: 'Lab',
        group: 'G3',
        createdAt: DateTime(2026, 11, 1),
      ),
      const [
        RosterRow('1001', 'Ahmed'),
        RosterRow('1002', 'Mona'),
        RosterRow('1003', 'Omar'),
      ],
    );
  });

  tearDown(() => db.close());

  test(
    'full session: scan, duplicate, guest, close, absentees, entry checklist',
    () async {
      final s = await db.startSession(sectionId);
      final roster = await db.roster(sectionId);
      final ahmed = roster.firstWhere((e) => e.studentId == '1001');

      expect(await db.markPresent(s.id, ahmed), MarkResult.marked);
      expect(await db.markPresent(s.id, ahmed), MarkResult.alreadyPresent);
      expect(await db.addGuest(s.id, '9999'), MarkResult.marked);

      // Starting again returns the same open session.
      expect((await db.startSession(sectionId)).id, s.id);

      final closed = await db.closeSession(s.id);
      expect(closed.status, SessionStatus.closed);

      final records = await db.records(s.id);
      final absent = records
          .where((r) => r.status == RecordStatus.absent)
          .map((r) => r.studentId)
          .toSet();
      expect(absent, {'1002', '1003'});
      expect(
        records.where((r) => r.status == RecordStatus.guest).single.studentId,
        '9999',
      );

      // No scans after closing.
      expect(await db.markPresent(s.id, roster[1]), MarkResult.sessionClosed);

      // Entry checklist.
      final mona = records.firstWhere((r) => r.studentId == '1002');
      await db.setEntered(mona.id, true);
      final summary = (await db.sessionSummaries(sectionId)).single;
      expect(summary.present, 1);
      expect(summary.absent, 2);
      expect(summary.guests, 1);
      expect(summary.absentNotEntered, 1);
    },
  );

  test('totals, status change and matrix export', () async {
    final roster = await db.roster(sectionId);
    final ahmed = roster.firstWhere((e) => e.studentId == '1001');

    final s1 = await db.startSession(sectionId, now: DateTime(2026, 11, 2, 9));
    await db.markPresent(s1.id, ahmed);
    await db.closeSession(s1.id);
    final s2 = await db.startSession(sectionId, now: DateTime(2026, 11, 9, 9));
    await db.closeSession(s2.id);

    var totals = {for (final t in await db.totals(sectionId)) t.studentId: t};
    expect(totals['1001']!.absences, 1);
    expect(totals['1002']!.absences, 2);
    expect(totals['1002']!.sessions, 2);

    // Excuse Mona for session 2.
    final rec = (await db.records(s2.id))
        .firstWhere((r) => r.studentId == '1002');
    await db.changeStatus(rec, RecordStatus.present, 'Excused');
    totals = {for (final t in await db.totals(sectionId)) t.studentId: t};
    expect(totals['1002']!.absences, 1);

    final csv = sectionMatrixCsv(
      (await db.section(sectionId))!,
      roster,
      await db.sessions(sectionId),
      await db.recordsForSection(sectionId),
    );
    final lines = csv.replaceFirst('﻿', '').trim().split(RegExp(r'\r?\n'));
    expect(
      lines.first,
      startsWith('Student ID,Name,2026-11-02 09:00,2026-11-09 09:00,Absences'),
    );
    expect(lines.firstWhere((l) => l.startsWith('1001')), '1001,Ahmed,P,A,1,2');
  });

  test('replace roster keeps past records', () async {
    final s = await db.startSession(sectionId);
    await db.closeSession(s.id);
    final (added, removed) = await db.replaceRoster(sectionId, const [
      RosterRow('1001', 'Ahmed'),
      RosterRow('1004', 'Sara'),
    ]);
    expect((added, removed), (1, 2));
    expect((await db.records(s.id)).length, 3);
    expect((await db.roster(sectionId)).map((e) => e.studentId).toSet(), {
      '1001',
      '1004',
    });
  });

  test('backup round trip', () async {
    final s = await db.startSession(sectionId);
    await db.closeSession(s.id);
    final json = await db.exportBackup();
    await db.deleteSection(sectionId);
    expect(await db.sectionSummaries(), isEmpty);
    await db.importBackup(json);
    final sections = await db.sectionSummaries();
    expect(sections.single.rosterSize, 3);
    expect((await db.records(s.id)).length, 3);
  });
}
