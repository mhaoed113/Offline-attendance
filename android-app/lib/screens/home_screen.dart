import 'dart:convert';

import 'dart:io' show gzip;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../src/app_state.dart';
import '../src/db.dart';
import 'add_section_screen.dart';
import 'bulk_import_screen.dart';
import 'help_screen.dart';
import 'section_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Future<List<SectionSummary>>? _future;
  String _q = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= AppScope.of(context).sectionSummaries();
  }

  void _reload() =>
      setState(() => _future = AppScope.of(context).sectionSummaries());

  Future<void> _addSection() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.upload_file),
              title: const Text('One class list'),
              subtitle: const Text('Import a single course section'),
              onTap: () => Navigator.pop(c, 'one'),
            ),
            ListTile(
              leading: const Icon(Icons.library_add_outlined),
              title: const Text('Several class lists at once'),
              subtitle: const Text('Select many files; each becomes a section'),
              onTap: () => Navigator.pop(c, 'many'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => choice == 'one'
            ? const AddSectionScreen()
            : const BulkImportScreen(),
      ),
    );
    if (added == true) _reload();
  }

  Future<void> _exportBackup() async {
    final db = AppScope.of(context);
    final json = await db.exportBackup();
    // Compressed: attendance data shrinks many times over, so a full term
    // fits in a WhatsApp or email attachment.
    final bytes = gzip.encode(utf8.encode(json));
    if (!mounted) return;
    await shareBytesFile(
      context,
      'attendance-backup-${fileStamp(DateTime.now())}.json.gz',
      bytes,
      'application/gzip',
    );
  }

  Future<void> _importBackup() async {
    final db = AppScope.of(context);
    final ok = await confirm(
      context,
      'Restore a backup?',
      'Everything on this phone will be replaced by the backup file. This cannot be undone.',
      ok: 'Choose file',
      destructive: true,
    );
    if (!ok) return;
    final pick = await FilePicker.pickFiles();
    if (pick.isEmpty) return;
    final bytes = await pick.first.readAsBytes();
    try {
      final raw = bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b
          ? gzip.decode(bytes)
          : bytes;
      await db.importBackup(utf8.decode(raw));
      if (!mounted) return;
      toast(context, 'Backup restored.');
      _reload();
    } catch (e) {
      if (!mounted) return;
      toast(context, 'Could not restore: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My courses'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'backup':
                  _exportBackup();
                case 'restore':
                  _importBackup();
                case 'help':
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const HelpScreen()),
                  );
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'backup', child: Text('Back up all data')),
              PopupMenuItem(
                value: 'restore',
                child: Text('Restore from backup'),
              ),
              PopupMenuItem(value: 'help', child: Text('How it works')),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addSection,
        icon: const Icon(Icons.add),
        label: const Text('Add course'),
      ),
      body: FutureBuilder<List<SectionSummary>>(
        future: _future,
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final all = snap.data!;
          if (all.isEmpty) return _EmptyState(onAdd: _addSection);
          final q = _q.toLowerCase();
          final items = q.isEmpty
              ? all
              : all
                    .where(
                      (s) => '${s.section.title} ${s.section.subtitle}'
                          .toLowerCase()
                          .contains(q),
                    )
                    .toList();
          return Column(
            children: [
              if (all.length > 6)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: 'Search ${all.length} sections',
                    ),
                    onChanged: (v) => setState(() => _q = v),
                  ),
                ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: ListView.separated(
                    padding: const EdgeInsets.only(bottom: 96),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final s = items[i];
                      final last = s.lastSession == null
                          ? 'No sessions yet'
                          : 'Last: ${fmtDate(s.lastSession!)}';
                      return ListTile(
                        leading: CircleAvatar(
                          child: Icon(
                            s.section.kind.toLowerCase().contains('lab')
                                ? Icons.science_outlined
                                : Icons.school_outlined,
                          ),
                        ),
                        title: Text(s.section.title),
                        subtitle: Text(
                          [
                            if (s.section.subtitle.isNotEmpty)
                              s.section.subtitle,
                            '${s.rosterSize} students',
                            last,
                          ].join(' · '),
                        ),
                        trailing: s.hasOpenSession
                            ? const Chip(
                                label: Text('Open'),
                                visualDensity: VisualDensity.compact,
                              )
                            : const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  SectionScreen(sectionId: s.section.id!),
                            ),
                          );
                          _reload();
                        },
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final VoidCallback onAdd;
  const _EmptyState({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.qr_code_scanner,
              size: 72,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              'Add your first course',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Import the registered students list (Excel or CSV) while you have a connection. '
              'After that, attendance works fully offline.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.upload_file),
              label: const Text('Import class lists'),
            ),
          ],
        ),
      ),
    );
  }
}
