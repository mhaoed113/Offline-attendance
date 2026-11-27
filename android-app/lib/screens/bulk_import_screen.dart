import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../src/app_state.dart';
import '../src/models.dart';
import '../src/roster_import.dart';

class _Item {
  final String fileName;
  final RosterParseResult? result;
  final String? error;
  final TextEditingController code;
  final TextEditingController group;
  bool include;
  String? outcome;

  _Item(this.fileName, this.result, this.error)
    : code = TextEditingController(text: result?.suggestedCode ?? ''),
      group = TextEditingController(text: result?.suggestedGroup ?? ''),
      include = result != null;
}

/// Imports many class lists at once: one course section per file.
class BulkImportScreen extends StatefulWidget {
  const BulkImportScreen({super.key});

  @override
  State<BulkImportScreen> createState() => _BulkImportScreenState();
}

class _BulkImportScreenState extends State<BulkImportScreen> {
  final List<_Item> _items = [];
  String _kind = 'Lecture';
  bool _busy = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _pick());
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xlsx', 'csv', 'txt'],
    );
    if (files.isEmpty) {
      if (_items.isEmpty && mounted) Navigator.pop(context, false);
      return;
    }
    setState(() => _busy = true);
    final parsed = <_Item>[];
    for (final f in files) {
      try {
        parsed.add(
          _Item(f.name, parseRosterFile(f.name, await f.readAsBytes()), null),
        );
      } on RosterFormatException catch (e) {
        parsed.add(_Item(f.name, null, e.message));
      } catch (e) {
        parsed.add(_Item(f.name, null, 'Could not read this file.'));
      }
    }
    if (!mounted) return;
    setState(() {
      _items.addAll(parsed);
      _busy = false;
    });
  }

  Future<void> _import() async {
    final db = AppScope.of(context);
    setState(() => _busy = true);
    for (final it in _items.where((i) => i.include && i.result != null)) {
      final code = it.code.text.trim();
      final group = it.group.text.trim();
      final existing = await db.findSection(code, group, _kind);
      if (existing != null) {
        final (added, removed) = await db.replaceRoster(
          existing.id!,
          it.result!.rows,
        );
        it.outcome = 'Updated: $added added, $removed removed';
      } else {
        await db.createSection(
          Section(
            courseCode: code,
            courseName: '',
            kind: _kind,
            group: group,
            createdAt: DateTime.now(),
          ),
          it.result!.rows,
        );
        it.outcome = 'Added ${it.result!.rows.length} students';
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ok = _items.where((i) => i.include && i.result != null).length;
    final students = _items
        .where((i) => i.include && i.result != null)
        .fold<int>(0, (s, i) => s + i.result!.rows.length);
    return Scaffold(
      appBar: AppBar(title: const Text('Import class lists')),
      body: _busy && _items.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
              children: [
                const Text(
                  'Each file becomes one course section. Files for a section that '
                  'already exists (same code, section and type) update its roster.',
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'Lecture', label: Text('Lectures')),
                    ButtonSegment(value: 'Lab', label: Text('Labs')),
                    ButtonSegment(value: 'Tutorial', label: Text('Tutorials')),
                  ],
                  selected: {_kind},
                  onSelectionChanged: _done
                      ? null
                      : (s) => setState(() => _kind = s.first),
                ),
                const SizedBox(height: 8),
                for (final it in _items)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (it.result != null && !_done)
                                Checkbox(
                                  value: it.include,
                                  onChanged: (v) =>
                                      setState(() => it.include = v ?? false),
                                ),
                              Expanded(
                                child: Text(
                                  it.fileName,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                              ),
                            ],
                          ),
                          if (it.error != null)
                            Text(
                              it.error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            )
                          else ...[
                            Text(
                              '${it.result!.rows.length} students · ${it.result!.columnsUsed}',
                            ),
                            if (!_done)
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: it.code,
                                      decoration: const InputDecoration(
                                        labelText: 'Course code',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: TextField(
                                      controller: it.group,
                                      decoration: const InputDecoration(
                                        labelText: 'Section',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            if (it.outcome != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  it.outcome!,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (!_done)
                  TextButton.icon(
                    onPressed: _busy ? null : _pick,
                    icon: const Icon(Icons.add),
                    label: const Text('Add more files'),
                  ),
              ],
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: _done
              ? FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Done'),
                )
              : FilledButton(
                  onPressed: ok == 0 || _busy ? null : _import,
                  child: Text(
                    _busy
                        ? 'Importing…'
                        : 'Import $ok sections ($students students)',
                  ),
                ),
        ),
      ),
    );
  }
}
