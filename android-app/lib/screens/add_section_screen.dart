import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../src/app_state.dart';
import '../src/models.dart';
import '../src/roster_import.dart';

/// Picks a roster file and parses it. Returns null if cancelled; shows the
/// error and returns null if the file can't be read.
Future<RosterParseResult?> pickRoster(BuildContext context) async {
  final pick = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['xlsx', 'csv', 'txt'],
  );
  if (pick.isEmpty) return null;
  final f = pick.first;
  final Uint8List bytes = await f.readAsBytes();
  try {
    return parseRosterFile(f.name, bytes);
  } on RosterFormatException catch (e) {
    if (context.mounted) toast(context, e.message);
    return null;
  }
}

/// Creates a course section from a roster file.
class AddSectionScreen extends StatefulWidget {
  const AddSectionScreen({super.key});

  @override
  State<AddSectionScreen> createState() => _AddSectionScreenState();
}

class _AddSectionScreenState extends State<AddSectionScreen> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _group = TextEditingController();
  String _kind = 'Lecture';
  RosterParseResult? _roster;
  bool _saving = false;

  Future<void> _pick() async {
    final r = await pickRoster(context);
    if (r == null) return;
    setState(() {
      _roster = r;
      if (_code.text.trim().isEmpty) _code.text = r.suggestedCode;
      if (_group.text.trim().isEmpty) _group.text = r.suggestedGroup;
    });
  }

  Future<void> _save() async {
    if (_roster == null) return;
    setState(() => _saving = true);
    final db = AppScope.of(context);
    await db.createSection(
      Section(
        courseCode: _code.text.trim(),
        courseName: _name.text.trim(),
        kind: _kind,
        group: _group.text.trim(),
        createdAt: DateTime.now(),
      ),
      _roster!.rows,
    );
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final r = _roster;
    final canSave =
        r != null &&
        (_code.text.trim().isNotEmpty || _name.text.trim().isNotEmpty) &&
        !_saving;
    return Scaffold(
      appBar: AppBar(title: const Text('Add course')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _code,
            decoration: const InputDecoration(
              labelText: 'Course code',
              hintText: 'e.g. CS201',
            ),
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Course name (optional)',
              hintText: 'e.g. Data Structures',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'Lecture',
                label: Text('Lecture'),
                icon: Icon(Icons.school_outlined),
              ),
              ButtonSegment(
                value: 'Lab',
                label: Text('Lab'),
                icon: Icon(Icons.science_outlined),
              ),
              ButtonSegment(value: 'Tutorial', label: Text('Tutorial')),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _group,
            decoration: const InputDecoration(
              labelText: 'Section / group (optional)',
              hintText: 'e.g. G3',
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Registered students',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'Choose the class list exported from the university system (.xlsx), or any '
            'Excel or CSV file with a student ID or Code column. The course code and '
            'section are filled in from the file name.',
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _pick,
            icon: const Icon(Icons.upload_file),
            label: Text(
              r == null ? 'Choose roster file' : 'Choose a different file',
            ),
          ),
          if (r != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${r.rows.length} students found',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(r.columnsUsed),
                    if (r.duplicates > 0)
                      Text('${r.duplicates} duplicate IDs ignored'),
                    if (r.skipped > 0)
                      Text('${r.skipped} rows without a valid ID skipped'),
                    const Divider(),
                    for (final row in r.rows.take(5))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          '${row.studentId}   ${row.name}${row.nameEn.isNotEmpty ? '\n            ${row.nameEn}' : ''}',
                          style: const TextStyle(
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    if (r.rows.length > 5)
                      Text('… and ${r.rows.length - 5} more'),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: canSave ? _save : null,
            child: const Text('Save course'),
          ),
          if (r != null &&
              _code.text.trim().isEmpty &&
              _name.text.trim().isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Enter a course code or name to save.'),
            ),
        ],
      ),
    );
  }
}
