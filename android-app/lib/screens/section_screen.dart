import 'package:material_ui/material_ui.dart';

import '../src/app_state.dart';
import '../src/db.dart';
import '../src/export.dart';
import '../src/models.dart';
import 'add_section_screen.dart';
import 'scan_screen.dart';
import 'session_screen.dart';

/// One course section: start attendance, past sessions, student totals.
class SectionScreen extends StatefulWidget {
  final int sectionId;
  const SectionScreen({super.key, required this.sectionId});

  @override
  State<SectionScreen> createState() => _SectionScreenState();
}

class _Data {
  final Section section;
  final List<SessionSummary> sessions;
  final List<StudentTotal> totals;
  final int rosterSize;
  const _Data(this.section, this.sessions, this.totals, this.rosterSize);
}

class _SectionScreenState extends State<SectionScreen> {
  Future<_Data>? _future;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<_Data> _load() async {
    final db = AppScope.of(context);
    final section = await db.section(widget.sectionId);
    final sessions = await db.sessionSummaries(widget.sectionId);
    final totals = await db.totals(widget.sectionId);
    final roster = await db.roster(widget.sectionId);
    return _Data(section!, sessions, totals, roster.length);
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _startOrResume(_Data d) async {
    final db = AppScope.of(context);
    final session = await db.startSession(widget.sectionId);
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScanScreen(section: d.section, sessionId: session.id),
      ),
    );
    _reload();
  }

  Future<void> _openSession(Section section, Session s) async {
    final db = AppScope.of(context);
    final route = s.status == SessionStatus.open
        ? MaterialPageRoute(
            builder: (_) => ScanScreen(section: section, sessionId: s.id),
          )
        : MaterialPageRoute(
            builder: (_) => SessionScreen(section: section, sessionId: s.id),
          );
    await Navigator.push(context, route);
    if (mounted) {
      // A session may have been closed from the scan screen.
      await db.session(s.id);
      _reload();
    }
  }

  Future<void> _updateRoster() async {
    final db = AppScope.of(context);
    final r = await pickRoster(context);
    if (r == null || !mounted) return;
    final ok = await confirm(
      context,
      'Replace the roster?',
      '${r.rows.length} students found (${r.columnsUsed}). '
          'Past sessions keep their records. New sessions use the new list.',
      ok: 'Replace',
    );
    if (!ok) return;
    final (added, removed) = await db.replaceRoster(widget.sectionId, r.rows);
    if (!mounted) return;
    toast(context, 'Roster updated: $added added, $removed removed.');
    _reload();
  }

  Future<void> _exportMatrix(_Data d) async {
    final db = AppScope.of(context);
    final roster = await db.roster(widget.sectionId);
    final sessions = await db.sessions(widget.sectionId);
    final records = await db.recordsForSection(widget.sectionId);
    final csv = sectionMatrixCsv(d.section, roster, sessions, records);
    if (!mounted) return;
    await shareTextFile(
      context,
      '${safeFileName(d.section.title)}-attendance-${fileStamp(DateTime.now())}.csv',
      csv,
    );
  }

  Future<void> _exportClassList(_Data d) async {
    final db = AppScope.of(context);
    final roster = await db.roster(widget.sectionId);
    final sessions = await db.sessions(widget.sectionId);
    final records = await db.recordsForSection(widget.sectionId);
    final bytes = classListXlsx(d.section, roster, sessions, records);
    if (!mounted) return;
    await shareBytesFile(
      context,
      '${safeFileName(d.section.title)}-${safeFileName(d.section.group)}-attendance.xlsx',
      bytes,
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  Future<void> _delete(_Data d) async {
    final db = AppScope.of(context);
    final ok = await confirm(
      context,
      'Delete this course?',
      'The roster and all ${d.sessions.length} sessions will be deleted from this phone. '
          'Back up or export first if you need them.',
      ok: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    await db.deleteSection(widget.sectionId);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _edit(Section s) async {
    final code = TextEditingController(text: s.courseCode);
    final name = TextEditingController(text: s.courseName);
    final group = TextEditingController(text: s.group);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Edit course'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: code,
              decoration: const InputDecoration(labelText: 'Course code'),
            ),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Course name'),
            ),
            TextField(
              controller: group,
              decoration: const InputDecoration(labelText: 'Section / group'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await AppScope.of(context).updateSection(
      Section(
        id: s.id,
        courseCode: code.text.trim(),
        courseName: name.text.trim(),
        kind: s.kind,
        group: group.text.trim(),
        createdAt: s.createdAt,
      ),
    );
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Data>(
      future: _future,
      builder: (context, snap) {
        if (!snap.hasData) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        final d = snap.data!;
        final open = d.sessions
            .where((s) => s.session.status == SessionStatus.open)
            .firstOrNull;
        return DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.section.title, overflow: TextOverflow.ellipsis),
                  Text(
                    '${d.section.subtitle} · ${d.rosterSize} students',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              actions: [
                PopupMenuButton<String>(
                  onSelected: (v) {
                    switch (v) {
                      case 'roster':
                        _updateRoster();
                      case 'export':
                        _exportMatrix(d);
                      case 'classlist':
                        _exportClassList(d);
                      case 'edit':
                        _edit(d.section);
                      case 'delete':
                        _delete(d);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'roster',
                      child: Text('Update roster'),
                    ),
                    PopupMenuItem(
                      value: 'classlist',
                      child: Text('Export in class-list format (.xlsx)'),
                    ),
                    PopupMenuItem(
                      value: 'export',
                      child: Text('Export all attendance (CSV)'),
                    ),
                    PopupMenuItem(
                      value: 'edit',
                      child: Text('Edit course details'),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text('Delete course'),
                    ),
                  ],
                ),
              ],
              bottom: const TabBar(
                tabs: [
                  Tab(text: 'Sessions'),
                  Tab(text: 'Students'),
                ],
              ),
            ),
            floatingActionButton: FloatingActionButton.extended(
              onPressed: () => _startOrResume(d),
              icon: const Icon(Icons.qr_code_scanner),
              label: Text(
                open == null ? 'Take attendance' : 'Resume open session',
              ),
            ),
            body: TabBarView(
              children: [
                _SessionsTab(
                  sessions: d.sessions,
                  onTap: (s) => _openSession(d.section, s),
                  onDelete: (s) async {
                    final ok = await confirm(
                      context,
                      'Delete this session?',
                      '${fmtDate(s.startedAt)} ${fmtTime(s.startedAt)} and its records will be deleted.',
                      ok: 'Delete',
                      destructive: true,
                    );
                    if (!ok || !context.mounted) return;
                    await AppScope.of(context).deleteSession(s.id);
                    _reload();
                  },
                ),
                _StudentsTab(totals: d.totals),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SessionsTab extends StatelessWidget {
  final List<SessionSummary> sessions;
  final void Function(Session) onTap;
  final void Function(Session) onDelete;
  const _SessionsTab({
    required this.sessions,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'No sessions yet. Tap "Take attendance" at the start of class.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 96),
      itemCount: sessions.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final s = sessions[i];
        final isOpen = s.session.status == SessionStatus.open;
        final total = s.present + s.absent;
        return ListTile(
          title: Text(
            '${fmtDate(s.session.startedAt)} · ${fmtTime(s.session.startedAt)}',
          ),
          subtitle: Text(
            isOpen
                ? 'Open · ${s.present} scanned so far'
                : '${s.present}/$total present · ${s.absent} absent'
                      '${s.guests > 0 ? ' · ${s.guests} guests' : ''}',
          ),
          trailing: isOpen
              ? Chip(
                  label: const Text('Open'),
                  backgroundColor: scheme.tertiaryContainer,
                  visualDensity: VisualDensity.compact,
                )
              : s.absentNotEntered > 0
              ? Chip(
                  label: Text('${s.absentNotEntered} to enter'),
                  backgroundColor: scheme.errorContainer,
                  visualDensity: VisualDensity.compact,
                )
              : Icon(Icons.check_circle, color: scheme.primary),
          onTap: () => onTap(s.session),
          onLongPress: () => onDelete(s.session),
        );
      },
    );
  }
}

class _StudentsTab extends StatefulWidget {
  final List<StudentTotal> totals;
  const _StudentsTab({required this.totals});

  @override
  State<_StudentsTab> createState() => _StudentsTabState();
}

class _StudentsTabState extends State<_StudentsTab> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final list = widget.totals
        .where(
          (t) =>
              q.isEmpty ||
              t.studentId.toLowerCase().contains(q) ||
              t.name.toLowerCase().contains(q),
        )
        .toList();
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search by name or ID',
            ),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 96),
            itemCount: list.length,
            itemBuilder: (context, i) {
              final t = list[i];
              final pct = (t.absenceRate * 100).round();
              final warn = t.sessions >= 4 && t.absenceRate >= 0.25;
              return ListTile(
                dense: true,
                title: Text(t.name.isEmpty ? t.studentId : t.name),
                subtitle: Text(t.studentId),
                trailing: Text(
                  t.sessions == 0 ? '-' : '${t.absences} absent ($pct%)',
                  style: TextStyle(
                    color: warn ? scheme.error : null,
                    fontWeight: warn ? FontWeight.bold : null,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
