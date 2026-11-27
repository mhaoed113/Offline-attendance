// Plain data classes for the attendance app.
//
// The same shape is stored in the local SQLite database (see db.dart) and
// in JSON backups.

enum SessionStatus { open, closed }

enum RecordStatus { present, absent, guest }

enum RecordMethod { scan, manual, auto }

class Section {
  final int? id;
  final String courseCode;
  final String courseName;

  /// "Lecture" or "Lab" (free text so other kinds, like "Tutorial", work).
  final String kind;

  /// Section or group label, for example "G3".
  final String group;
  final DateTime createdAt;

  const Section({
    this.id,
    required this.courseCode,
    required this.courseName,
    required this.kind,
    required this.group,
    required this.createdAt,
  });

  String get title {
    final parts = [
      if (courseCode.isNotEmpty) courseCode,
      if (courseName.isNotEmpty) courseName,
    ];
    return parts.isEmpty ? 'Untitled course' : parts.join(' · ');
  }

  String get subtitle => [
    kind,
    if (group.isNotEmpty) group,
  ].where((s) => s.isNotEmpty).join(' · ');

  Map<String, Object?> toMap() => {
    if (id != null) 'id': id,
    'course_code': courseCode,
    'course_name': courseName,
    'kind': kind,
    'group_name': group,
    'created_at': createdAt.toIso8601String(),
  };

  factory Section.fromMap(Map<String, Object?> m) => Section(
    id: m['id'] as int?,
    courseCode: (m['course_code'] as String?) ?? '',
    courseName: (m['course_name'] as String?) ?? '',
    kind: (m['kind'] as String?) ?? '',
    group: (m['group_name'] as String?) ?? '',
    createdAt: DateTime.parse(m['created_at'] as String),
  );
}

/// A registered student in one section (a roster row).
class Enrollment {
  final int sectionId;
  final String studentId;
  final String name;

  /// Latin-script name, if the class list has one.
  final String nameEn;

  const Enrollment({
    required this.sectionId,
    required this.studentId,
    required this.name,
    this.nameEn = '',
  });

  String get displayName => name.isEmpty ? studentId : name;

  bool matches(String query) {
    final q = query.toLowerCase();
    return studentId.toLowerCase().contains(q) ||
        name.toLowerCase().contains(q) ||
        nameEn.toLowerCase().contains(q);
  }

  Map<String, Object?> toMap() => {
    'section_id': sectionId,
    'student_id': studentId,
    'name': name,
    'name_en': nameEn,
  };

  factory Enrollment.fromMap(Map<String, Object?> m) => Enrollment(
    sectionId: m['section_id'] as int,
    studentId: m['student_id'] as String,
    name: (m['name'] as String?) ?? '',
    nameEn: (m['name_en'] as String?) ?? '',
  );
}

/// One lecture or lab on one date.
class Session {
  final String id; // UUID made on the phone
  final int sectionId;
  final DateTime startedAt;
  final DateTime? endedAt;
  final SessionStatus status;
  final String note;

  const Session({
    required this.id,
    required this.sectionId,
    required this.startedAt,
    this.endedAt,
    required this.status,
    this.note = '',
  });

  Session copyWith({DateTime? endedAt, SessionStatus? status, String? note}) =>
      Session(
        id: id,
        sectionId: sectionId,
        startedAt: startedAt,
        endedAt: endedAt ?? this.endedAt,
        status: status ?? this.status,
        note: note ?? this.note,
      );

  Map<String, Object?> toMap() => {
    'id': id,
    'section_id': sectionId,
    'started_at': startedAt.toIso8601String(),
    'ended_at': endedAt?.toIso8601String(),
    'status': status.name,
    'note': note,
  };

  factory Session.fromMap(Map<String, Object?> m) => Session(
    id: m['id'] as String,
    sectionId: m['section_id'] as int,
    startedAt: DateTime.parse(m['started_at'] as String),
    endedAt: m['ended_at'] == null
        ? null
        : DateTime.parse(m['ended_at'] as String),
    status: SessionStatus.values.byName(m['status'] as String),
    note: (m['note'] as String?) ?? '',
  );
}

class AttendanceRecord {
  final String id; // UUID
  final String sessionId;
  final String studentId;
  final String name;
  final RecordStatus status;
  final RecordMethod method;
  final DateTime recordedAt;
  final String note;

  /// For absentees: ticked once the TA has entered the absence into the
  /// university system.
  final bool entered;

  const AttendanceRecord({
    required this.id,
    required this.sessionId,
    required this.studentId,
    required this.name,
    required this.status,
    required this.method,
    required this.recordedAt,
    this.note = '',
    this.entered = false,
  });

  AttendanceRecord copyWith({
    RecordStatus? status,
    RecordMethod? method,
    String? note,
    bool? entered,
    DateTime? recordedAt,
  }) => AttendanceRecord(
    id: id,
    sessionId: sessionId,
    studentId: studentId,
    name: name,
    status: status ?? this.status,
    method: method ?? this.method,
    recordedAt: recordedAt ?? this.recordedAt,
    note: note ?? this.note,
    entered: entered ?? this.entered,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'session_id': sessionId,
    'student_id': studentId,
    'name': name,
    'status': status.name,
    'method': method.name,
    'recorded_at': recordedAt.toIso8601String(),
    'note': note,
    'entered': entered ? 1 : 0,
  };

  factory AttendanceRecord.fromMap(Map<String, Object?> m) => AttendanceRecord(
    id: m['id'] as String,
    sessionId: m['session_id'] as String,
    studentId: m['student_id'] as String,
    name: (m['name'] as String?) ?? '',
    status: RecordStatus.values.byName(m['status'] as String),
    method: RecordMethod.values.byName(m['method'] as String),
    recordedAt: DateTime.parse(m['recorded_at'] as String),
    note: (m['note'] as String?) ?? '',
    entered: (m['entered'] as int? ?? 0) == 1,
  );
}

/// Absence total for one student across a section's closed sessions.
class StudentTotal {
  final String studentId;
  final String name;
  final int absences;
  final int sessions;

  const StudentTotal({
    required this.studentId,
    required this.name,
    required this.absences,
    required this.sessions,
  });

  double get absenceRate => sessions == 0 ? 0 : absences / sessions;
}
