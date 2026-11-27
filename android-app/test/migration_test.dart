import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_attendance/src/db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('a phone with version 1 data upgrades without losing anything', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('mig');
    final path = '${dir.path}/a.db';
    final v1 = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(version: 1, onCreate: (db, _) async {
      await db.execute('CREATE TABLE sections (id INTEGER PRIMARY KEY AUTOINCREMENT, course_code TEXT NOT NULL, course_name TEXT NOT NULL, kind TEXT NOT NULL, group_name TEXT NOT NULL, created_at TEXT NOT NULL)');
      await db.execute('CREATE TABLE enrollments (section_id INTEGER NOT NULL, student_id TEXT NOT NULL, name TEXT NOT NULL, PRIMARY KEY (section_id, student_id))');
      await db.execute("CREATE TABLE sessions (id TEXT PRIMARY KEY, section_id INTEGER NOT NULL, started_at TEXT NOT NULL, ended_at TEXT, status TEXT NOT NULL, note TEXT NOT NULL DEFAULT '')");
      await db.execute("CREATE TABLE records (id TEXT PRIMARY KEY, session_id TEXT NOT NULL, student_id TEXT NOT NULL, name TEXT NOT NULL, status TEXT NOT NULL, method TEXT NOT NULL, recorded_at TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', entered INTEGER NOT NULL DEFAULT 0, UNIQUE (session_id, student_id))");
      await db.execute("CREATE TABLE audit_log (id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, session_id TEXT, student_id TEXT, action TEXT NOT NULL, detail TEXT NOT NULL DEFAULT '')");
      await db.insert('sections', {'course_code': 'CS1', 'course_name': '', 'kind': 'Lab', 'group_name': 'G1', 'created_at': '2026-11-01T00:00:00'});
      await db.insert('enrollments', {'section_id': 1, 'student_id': '1001', 'name': 'Ahmed'});
    }));
    await v1.close();
    final db = await AppDatabase.open(factory: databaseFactoryFfi, path: path);
    final roster = await db.roster(1);
    expect(roster.single.name, 'Ahmed');
    expect(roster.single.nameEn, '');
    await db.close();
    await dir.delete(recursive: true);
  });
}
