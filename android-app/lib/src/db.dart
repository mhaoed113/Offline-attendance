import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'models.dart';
import 'roster_import.dart';

const _uuid = Uuid();

/// Summary row for the section list.
class SectionSummary {
  final Section section;
  final int rosterSize;
  final int sessionCount;
  final DateTime? lastSession;
  final bool hasOpenSession;

  const SectionSummary({
    required this.section,
    required this.rosterSize,
    required this.sessionCount,
    required this.lastSession,
    required this.hasOpenSession,
  });
}

/// Summary row for a section's session history.
class SessionSummary {
  final Session session;
  final int present;
  final int absent;
  final int guests;
  final int absentNotEntered;

  const SessionSummary({
    required this.session,
    required this.present,
    required this.absent,
    required this.guests,
    required this.absentNotEntered,
  });
}

/// Result of recording a scan.
enum MarkResult { marked, alreadyPresent, sessionClosed }

/// All local storage. Everything works with no network.
class AppDatabase {
  final Database db;
  AppDatabase._(this.db);

  static const _version = 2;

  static Future<AppDatabase> open({
    DatabaseFactory? factory,
    String? path,
  }) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? p.join(await f.getDatabasesPath(), 'attendance.db');
    final db = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: _version,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) => _createSchema(db),
        onUpgrade: (db, from, to) async {
          if (from < 2) {
            await db.execute(
              "ALTER TABLE enrollments ADD COLUMN name_en TEXT NOT NULL DEFAULT ''",
            );
            await db.execute(
              'CREATE INDEX IF NOT EXISTS idx_records_student ON records(student_id)',
            );
          }
        },
      ),
    );
    return AppDatabase._(db);
  }

  static Future<void> _createSchema(Database db) async {
    final b = db.batch();
    b.execute('''
      CREATE TABLE sections (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        course_code TEXT NOT NULL,
        course_name TEXT NOT NULL,
        kind TEXT NOT NULL,
        group_name TEXT NOT NULL,
        created_at TEXT NOT NULL
      )''');
    b.execute('''
      CREATE TABLE enrollments (
        section_id INTEGER NOT NULL REFERENCES sections(id) ON DELETE CASCADE,
        student_id TEXT NOT NULL,
        name TEXT NOT NULL,
        name_en TEXT NOT NULL DEFAULT '',
        PRIMARY KEY (section_id, student_id)
      )''');
    b.execute('''
      CREATE TABLE sessions (
        id TEXT PRIMARY KEY,
        section_id INTEGER NOT NULL REFERENCES sections(id) ON DELETE CASCADE,
        started_at TEXT NOT NULL,
        ended_at TEXT,
        status TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT ''
      )''');
    b.execute('''
      CREATE TABLE records (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
        student_id TEXT NOT NULL,
        name TEXT NOT NULL,
        status TEXT NOT NULL,
        method TEXT NOT NULL,
        recorded_at TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        entered INTEGER NOT NULL DEFAULT 0,
        UNIQUE (session_id, student_id)
      )''');
    b.execute('''
      CREATE TABLE audit_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        at TEXT NOT NULL,
        session_id TEXT,
        student_id TEXT,
        action TEXT NOT NULL,
        detail TEXT NOT NULL DEFAULT ''
      )''');
    b.execute('CREATE INDEX idx_records_student ON records(student_id)');
    b.execute('CREATE INDEX idx_sessions_section ON sessions(section_id)');
    await b.commit(noResult: true);
  }

  Future<void> close() => db.close();

  // ---------------------------------------------------------------- sections

  Future<int> createSection(Section s, List<RosterRow> roster) async {
    return db.transaction((txn) async {
      final id = await txn.insert('sections', s.toMap());
      final b = txn.batch();
      for (final r in roster) {
        b.insert(
          'enrollments',
          Enrollment(
            sectionId: id,
            studentId: r.studentId,
            name: r.name,
            nameEn: r.nameEn,
          ).toMap(),
        );
      }
      await b.commit(noResult: true);
      return id;
    });
  }

  Future<void> updateSection(Section s) =>
      db.update('sections', s.toMap(), where: 'id = ?', whereArgs: [s.id]);

  Future<void> deleteSection(int id) =>
      db.delete('sections', where: 'id = ?', whereArgs: [id]);

  /// Finds a section by course code, group and kind (used by bulk import to
  /// update a roster instead of creating a duplicate course).
  Future<Section?> findSection(String code, String group, String kind) async {
    final rows = await db.query(
      'sections',
      where: 'course_code = ? AND group_name = ? AND kind = ?',
      whereArgs: [code, group, kind],
      limit: 1,
    );
    return rows.isEmpty ? null : Section.fromMap(rows.first);
  }

  Future<Section?> section(int id) async {
    final rows = await db.query('sections', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Section.fromMap(rows.first);
  }

  Future<List<SectionSummary>> sectionSummaries() async {
    final rows = await db.rawQuery('''
      SELECT s.*,
        (SELECT COUNT(*) FROM enrollments e WHERE e.section_id = s.id) AS roster_size,
        (SELECT COUNT(*) FROM sessions x WHERE x.section_id = s.id) AS session_count,
        (SELECT MAX(started_at) FROM sessions x WHERE x.section_id = s.id) AS last_session,
        (SELECT COUNT(*) FROM sessions x WHERE x.section_id = s.id AND x.status = 'open') AS open_count
      FROM sections s
      ORDER BY s.course_code, s.course_name, s.kind, s.group_name
    ''');
    return rows
        .map(
          (m) => SectionSummary(
            section: Section.fromMap(m),
            rosterSize: m['roster_size'] as int,
            sessionCount: m['session_count'] as int,
            lastSession: m['last_session'] == null
                ? null
                : DateTime.parse(m['last_session'] as String),
            hasOpenSession: (m['open_count'] as int) > 0,
          ),
        )
        .toList();
  }

  // ----------------------------------------------------------------- roster

  Future<List<Enrollment>> roster(int sectionId) async {
    final rows = await db.query(
      'enrollments',
      where: 'section_id = ?',
      whereArgs: [sectionId],
      orderBy: 'name, student_id',
    );
    return rows.map(Enrollment.fromMap).toList();
  }

  /// Replaces the roster. Past sessions keep their records unchanged.
  /// Returns (added, removed) counts.
  Future<(int, int)> replaceRoster(int sectionId, List<RosterRow> rows) async {
    return db.transaction((txn) async {
      final old = (await txn.query(
        'enrollments',
        columns: ['student_id'],
        where: 'section_id = ?',
        whereArgs: [sectionId],
      )).map((m) => m['student_id'] as String).toSet();
      final fresh = rows.map((r) => r.studentId).toSet();
      await txn.delete(
        'enrollments',
        where: 'section_id = ?',
        whereArgs: [sectionId],
      );
      final b = txn.batch();
      for (final r in rows) {
        b.insert(
          'enrollments',
          Enrollment(
            sectionId: sectionId,
            studentId: r.studentId,
            name: r.name,
            nameEn: r.nameEn,
          ).toMap(),
        );
      }
      await b.commit(noResult: true);
      await _log(
        txn,
        null,
        null,
        'roster_replaced',
        'section $sectionId: ${fresh.difference(old).length} added, ${old.difference(fresh).length} removed',
      );
      return (fresh.difference(old).length, old.difference(fresh).length);
    });
  }

  // --------------------------------------------------------------- sessions

  Future<Session?> openSession(int sectionId) async {
    final rows = await db.query(
      'sessions',
      where: "section_id = ? AND status = 'open'",
      whereArgs: [sectionId],
      limit: 1,
    );
    return rows.isEmpty ? null : Session.fromMap(rows.first);
  }

  /// Starts a session, or returns the section's session that is still open.
  Future<Session> startSession(int sectionId, {DateTime? now}) async {
    final existing = await openSession(sectionId);
    if (existing != null) return existing;
    final s = Session(
      id: _uuid.v4(),
      sectionId: sectionId,
      startedAt: now ?? DateTime.now(),
      status: SessionStatus.open,
    );
    await db.insert('sessions', s.toMap());
    return s;
  }

  Future<Session?> session(String id) async {
    final rows = await db.query('sessions', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Session.fromMap(rows.first);
  }

  Future<List<SessionSummary>> sessionSummaries(int sectionId) async {
    final rows = await db.rawQuery(
      '''
      SELECT x.*,
        SUM(CASE WHEN r.status = 'present' THEN 1 ELSE 0 END) AS present,
        SUM(CASE WHEN r.status = 'absent' THEN 1 ELSE 0 END) AS absent,
        SUM(CASE WHEN r.status = 'guest' THEN 1 ELSE 0 END) AS guests,
        SUM(CASE WHEN r.status = 'absent' AND r.entered = 0 THEN 1 ELSE 0 END) AS not_entered
      FROM sessions x LEFT JOIN records r ON r.session_id = x.id
      WHERE x.section_id = ?
      GROUP BY x.id
      ORDER BY x.started_at DESC
    ''',
      [sectionId],
    );
    return rows
        .map(
          (m) => SessionSummary(
            session: Session.fromMap(m),
            present: (m['present'] as int?) ?? 0,
            absent: (m['absent'] as int?) ?? 0,
            guests: (m['guests'] as int?) ?? 0,
            absentNotEntered: (m['not_entered'] as int?) ?? 0,
          ),
        )
        .toList();
  }

  Future<void> deleteSession(String id) =>
      db.delete('sessions', where: 'id = ?', whereArgs: [id]);

  /// Marks a registered student present in an open session.
  Future<MarkResult> markPresent(
    String sessionId,
    Enrollment student, {
    RecordMethod method = RecordMethod.scan,
    String note = '',
    DateTime? now,
  }) async {
    return db.transaction((txn) async {
      final s = await txn.query(
        'sessions',
        where: 'id = ?',
        whereArgs: [sessionId],
      );
      if (s.isEmpty || s.first['status'] != 'open') {
        return MarkResult.sessionClosed;
      }
      final existing = await txn.query(
        'records',
        where: 'session_id = ? AND student_id = ?',
        whereArgs: [sessionId, student.studentId],
      );
      if (existing.isNotEmpty) return MarkResult.alreadyPresent;
      await txn.insert(
        'records',
        AttendanceRecord(
          id: _uuid.v4(),
          sessionId: sessionId,
          studentId: student.studentId,
          name: student.name,
          status: RecordStatus.present,
          method: method,
          recordedAt: now ?? DateTime.now(),
          note: note,
        ).toMap(),
      );
      if (method == RecordMethod.manual) {
        await _log(txn, sessionId, student.studentId, 'manual_present', note);
      }
      return MarkResult.marked;
    });
  }

  /// Records someone who is not on this section's roster.
  Future<MarkResult> addGuest(
    String sessionId,
    String studentId, {
    String name = '',
    String note = '',
    DateTime? now,
  }) async {
    return db.transaction((txn) async {
      final s = await txn.query(
        'sessions',
        where: 'id = ?',
        whereArgs: [sessionId],
      );
      if (s.isEmpty || s.first['status'] != 'open') {
        return MarkResult.sessionClosed;
      }
      final existing = await txn.query(
        'records',
        where: 'session_id = ? AND student_id = ?',
        whereArgs: [sessionId, studentId],
      );
      if (existing.isNotEmpty) return MarkResult.alreadyPresent;
      await txn.insert(
        'records',
        AttendanceRecord(
          id: _uuid.v4(),
          sessionId: sessionId,
          studentId: studentId,
          name: name,
          status: RecordStatus.guest,
          method: RecordMethod.scan,
          recordedAt: now ?? DateTime.now(),
          note: note,
        ).toMap(),
      );
      await _log(txn, sessionId, studentId, 'guest_added', note);
      return MarkResult.marked;
    });
  }

  /// Removes a present or guest mark from an open session (scanned by mistake).
  Future<void> undoMark(
    String sessionId,
    String studentId,
    String reason,
  ) async {
    await db.transaction((txn) async {
      await txn.delete(
        'records',
        where: "session_id = ? AND student_id = ? AND status != 'absent'",
        whereArgs: [sessionId, studentId],
      );
      await _log(txn, sessionId, studentId, 'mark_removed', reason);
    });
  }

  /// Ends the session: every registered student with no mark becomes absent.
  /// No more scans are accepted afterwards.
  Future<Session> closeSession(String sessionId, {DateTime? now}) async {
    return db.transaction((txn) async {
      final rows = await txn.query(
        'sessions',
        where: 'id = ?',
        whereArgs: [sessionId],
      );
      final s = Session.fromMap(rows.first);
      if (s.status == SessionStatus.closed) return s;
      final ts = now ?? DateTime.now();
      final missing = await txn.rawQuery(
        '''
        SELECT e.student_id, e.name FROM enrollments e
        WHERE e.section_id = ?
          AND NOT EXISTS (SELECT 1 FROM records r
                          WHERE r.session_id = ? AND r.student_id = e.student_id)
      ''',
        [s.sectionId, sessionId],
      );
      final b = txn.batch();
      for (final m in missing) {
        b.insert(
          'records',
          AttendanceRecord(
            id: _uuid.v4(),
            sessionId: sessionId,
            studentId: m['student_id'] as String,
            name: m['name'] as String,
            status: RecordStatus.absent,
            method: RecordMethod.auto,
            recordedAt: ts,
          ).toMap(),
        );
      }
      await b.commit(noResult: true);
      final closed = s.copyWith(endedAt: ts, status: SessionStatus.closed);
      await txn.update(
        'sessions',
        closed.toMap(),
        where: 'id = ?',
        whereArgs: [sessionId],
      );
      return closed;
    });
  }

  Future<List<AttendanceRecord>> records(String sessionId) async {
    final rows = await db.query(
      'records',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'student_id',
    );
    return rows.map(AttendanceRecord.fromMap).toList();
  }

  /// Ticks or unticks an absentee on the entry checklist.
  Future<void> setEntered(String recordId, bool entered) => db.update(
    'records',
    {'entered': entered ? 1 : 0},
    where: 'id = ?',
    whereArgs: [recordId],
  );

  /// Changes a record after the session closed (for example an absent
  /// student who showed a valid excuse). Always needs a reason, and is logged.
  Future<void> changeStatus(
    AttendanceRecord r,
    RecordStatus to,
    String reason,
  ) async {
    await db.transaction((txn) async {
      await txn.update(
        'records',
        {
          'status': to.name,
          'method': RecordMethod.manual.name,
          'note': reason,
          'entered': 0,
        },
        where: 'id = ?',
        whereArgs: [r.id],
      );
      await _log(
        txn,
        r.sessionId,
        r.studentId,
        'status_changed',
        '${r.status.name} -> ${to.name}: $reason',
      );
    });
  }

  /// Absence totals per registered student across closed sessions.
  Future<List<StudentTotal>> totals(int sectionId) async {
    final rows = await db.rawQuery(
      '''
      SELECT e.student_id, e.name,
        (SELECT COUNT(*) FROM records r JOIN sessions x ON x.id = r.session_id
          WHERE x.section_id = e.section_id AND x.status = 'closed'
            AND r.student_id = e.student_id AND r.status = 'absent') AS absences,
        (SELECT COUNT(*) FROM records r JOIN sessions x ON x.id = r.session_id
          WHERE x.section_id = e.section_id AND x.status = 'closed'
            AND r.student_id = e.student_id AND r.status IN ('absent', 'present')) AS sessions
      FROM enrollments e
      WHERE e.section_id = ?
      ORDER BY absences DESC, e.name
    ''',
      [sectionId],
    );
    return rows
        .map(
          (m) => StudentTotal(
            studentId: m['student_id'] as String,
            name: m['name'] as String,
            absences: m['absences'] as int,
            sessions: m['sessions'] as int,
          ),
        )
        .toList();
  }

  Future<Map<String, List<AttendanceRecord>>> recordsForSection(
    int sectionId,
  ) async {
    final rows = await db.rawQuery(
      '''
      SELECT r.* FROM records r JOIN sessions x ON x.id = r.session_id
      WHERE x.section_id = ?''',
      [sectionId],
    );
    final out = <String, List<AttendanceRecord>>{};
    for (final m in rows) {
      final r = AttendanceRecord.fromMap(m);
      out.putIfAbsent(r.sessionId, () => []).add(r);
    }
    return out;
  }

  Future<List<Session>> sessions(int sectionId) async {
    final rows = await db.query(
      'sessions',
      where: 'section_id = ?',
      whereArgs: [sectionId],
      orderBy: 'started_at',
    );
    return rows.map(Session.fromMap).toList();
  }

  // ----------------------------------------------------------------- backup

  /// Everything on the phone as JSON, so data survives a lost or reset phone.
  Future<String> exportBackup() async {
    final data = {
      'format': 'offline-attendance-backup',
      'version': 1,
      'exported_at': DateTime.now().toIso8601String(),
      for (final t in [
        'sections',
        'enrollments',
        'sessions',
        'records',
        'audit_log',
      ])
        t: await db.query(t),
    };
    return const JsonEncoder.withIndent(' ').convert(data);
  }

  /// Replaces everything on the phone with a backup.
  Future<void> importBackup(String json) async {
    final data = jsonDecode(json);
    if (data is! Map || data['format'] != 'offline-attendance-backup') {
      throw const FormatException('This is not an attendance backup file.');
    }
    await db.transaction((txn) async {
      for (final t in [
        'audit_log',
        'records',
        'sessions',
        'enrollments',
        'sections',
      ]) {
        await txn.delete(t);
      }
      for (final t in [
        'sections',
        'enrollments',
        'sessions',
        'records',
        'audit_log',
      ]) {
        final b = txn.batch();
        for (final row in (data[t] as List? ?? const [])) {
          b.insert(t, Map<String, Object?>.from(row as Map));
        }
        await b.commit(noResult: true);
      }
    });
  }

  Future<void> _log(
    DatabaseExecutor ex,
    String? sessionId,
    String? studentId,
    String action,
    String detail,
  ) {
    return ex.insert('audit_log', {
      'at': DateTime.now().toIso8601String(),
      'session_id': sessionId,
      'student_id': studentId,
      'action': action,
      'detail': detail,
    });
  }
}
