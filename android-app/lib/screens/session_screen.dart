import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../src/app_state.dart';
import '../src/db.dart';
import '../src/export.dart';
import '../src/models.dart';

/// Result of a closed session: the absentee entry checklist, present
/// students and guests.
class SessionScreen extends StatefulWidget {
  final Section section;
  final String sessionId;
  const SessionScreen({
    super.key,
    required this.section,
    required this.sessionId,
  });

  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen> {
  late AppDatabase _db;
  Session? _session;
  List<AttendanceRecord> _records = [];
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _db = AppScope.of(context);
      _load();
    }
  }

  Future<void> _load() async {
    final s = await _db.session(widget.sessionId);
    final r = await _db.records(widget.sessionId);
    if (!mounted) return;
    setState(() {
      _session = s;
      _records = r;
      _loaded = true;
    });
  }

  List<AttendanceRecord> _by(RecordStatus s) =>
      _records.where((r) => r.status == s).toList()
        ..sort((a, b) => a.studentId.compareTo(b.studentId));

  Future<void> _toggleEntered(AttendanceRecord r, bool v) async {
    await _db.setEntered(r.id, v);
    setState(() {
      final i = _records.indexWhere((x) => x.id == r.id);
      _records[i] = r.copyWith(entered: v);
    });
  }

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) toast(context, '$what copied');
  }

  Future<void> _change(AttendanceRecord r) async {
    final to = r.status == RecordStatus.absent
        ? RecordStatus.present
        : RecordStatus.absent;
    final reason = await askReason(
      context,
      to == RecordStatus.present
          ? 'Mark ${r.name.isEmpty ? r.studentId : r.name} present?'
          : 'Mark ${r.name.isEmpty ? r.studentId : r.name} absent?',
      quick: to == RecordStatus.present
          ? const ['Excused', 'Arrived late', 'Forgot ID']
          : const ['Proxy scan', 'Left early', 'Scanned by mistake'],
    );
    if (reason == null) return;
    await _db.changeStatus(r, to, reason);
    await _load();
  }

  Future<void> _export() async {
    final csv = sessionCsv(widget.section, _session!, _records);
    await shareTextFile(
      context,
      '${safeFileName(widget.section.title)}-${fileStamp(_session!.startedAt)}.csv',
      csv,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final absent = _by(RecordStatus.absent);
    final present = _by(RecordStatus.present);
    final guests = _by(RecordStatus.guest);
    final toEnter = absent.where((r) => !r.entered).length;
    final s = _session!;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.section.title, overflow: TextOverflow.ellipsis),
              Text(
                '${fmtDate(s.startedAt)} · ${fmtTime(s.startedAt)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Copy all absent IDs',
              icon: const Icon(Icons.copy_all),
              onPressed: absent.isEmpty
                  ? null
                  : () => _copy(
                      absentIdsText(absent),
                      '${absent.length} absent IDs',
                    ),
            ),
            IconButton(
              tooltip: 'Export CSV',
              icon: const Icon(Icons.ios_share),
              onPressed: _export,
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: 'Absent (${absent.length})'),
              Tab(text: 'Present (${present.length})'),
              Tab(text: 'Guests (${guests.length})'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            Column(
              children: [
                _EntryHeader(total: absent.length, toEnter: toEnter),
                Expanded(
                  child: absent.isEmpty
                      ? const Center(child: Text('Everyone was present.'))
                      : ListView.builder(
                          padding: const EdgeInsets.only(bottom: 24),
                          itemCount: absent.length,
                          itemBuilder: (context, i) {
                            final r = absent[i];
                            return _AbsentTile(
                              record: r,
                              onEntered: (v) => _toggleEntered(r, v),
                              onCopy: () => _copy(r.studentId, r.studentId),
                              onLongPress: () => _change(r),
                            );
                          },
                        ),
                ),
              ],
            ),
            _SimpleList(
              records: present,
              empty: 'Nobody was marked present.',
              onLongPress: _change,
            ),
            _SimpleList(
              records: guests,
              empty: 'No guests. Students scanned who are not on the roster appear here.',
            ),
          ],
        ),
      ),
    );
  }
}

class _EntryHeader extends StatelessWidget {
  final int total;
  final int toEnter;
  const _EntryHeader({required this.total, required this.toEnter});

  @override
  Widget build(BuildContext context) {
    if (total == 0) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final done = total - toEnter;
    return Container(
      width: double.infinity,
      color: toEnter == 0 ? scheme.primaryContainer : scheme.secondaryContainer,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            toEnter == 0
                ? 'All $total absences entered in the university system'
                : 'Entry checklist: $done of $total entered',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: total == 0 ? 1 : done / total),
          const SizedBox(height: 6),
          const Text(
            'Copy each ID into the university absence form, then tick it. '
            'Long-press a student to change their status.',
          ),
        ],
      ),
    );
  }
}

class _AbsentTile extends StatelessWidget {
  final AttendanceRecord record;
  final ValueChanged<bool> onEntered;
  final VoidCallback onCopy;
  final VoidCallback onLongPress;
  const _AbsentTile({
    required this.record,
    required this.onEntered,
    required this.onCopy,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final r = record;
    return ListTile(
      leading: Checkbox(
        value: r.entered,
        onChanged: (v) => onEntered(v ?? false),
      ),
      title: Text(
        r.name.isEmpty ? r.studentId : r.name,
        style: r.entered
            ? TextStyle(
                color: Theme.of(context).disabledColor,
                decoration: TextDecoration.lineThrough,
              )
            : null,
      ),
      subtitle: Text(
        r.studentId,
        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      ),
      trailing: IconButton(
        tooltip: 'Copy ID',
        icon: const Icon(Icons.copy),
        onPressed: onCopy,
      ),
      onTap: () => onEntered(!r.entered),
      onLongPress: onLongPress,
    );
  }
}

class _SimpleList extends StatelessWidget {
  final List<AttendanceRecord> records;
  final String empty;
  final void Function(AttendanceRecord)? onLongPress;
  const _SimpleList({
    required this.records,
    required this.empty,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    if (records.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(empty, textAlign: TextAlign.center),
        ),
      );
    }
    return ListView.builder(
      itemCount: records.length,
      itemBuilder: (context, i) {
        final r = records[i];
        final how = switch (r.method) {
          RecordMethod.scan => 'scanned ${fmtTime(r.recordedAt)}',
          RecordMethod.manual =>
            'by hand${r.note.isNotEmpty ? ': ${r.note}' : ''}',
          RecordMethod.auto => '',
        };
        return ListTile(
          dense: true,
          title: Text(r.name.isEmpty ? r.studentId : r.name),
          subtitle: Text([r.studentId, if (how.isNotEmpty) how].join(' · ')),
          onLongPress: onLongPress == null ? null : () => onLongPress!(r),
        );
      },
    );
  }
}
