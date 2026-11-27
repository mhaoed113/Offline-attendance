import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'db.dart';

/// Gives every screen access to the local database.
class AppScope extends InheritedWidget {
  final AppDatabase db;
  const AppScope({super.key, required this.db, required super.child});

  static AppDatabase of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.db;

  @override
  bool updateShouldNotify(AppScope oldWidget) => db != oldWidget.db;
}

String fmtDate(DateTime d) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]} ${d.year}';
}

String fmtTime(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String fileStamp(DateTime d) =>
    '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}-'
    '${d.hour.toString().padLeft(2, '0')}${d.minute.toString().padLeft(2, '0')}';

String safeFileName(String s) =>
    s.replaceAll(RegExp(r'[^\w\-؀-ۿ]+'), '_').replaceAll(RegExp(r'_+'), '_');

/// Writes a text file and opens the share sheet (save to Files, Drive,
/// WhatsApp, email, a laptop over USB...). Works offline; sending happens
/// whenever the chosen app has a connection.
Future<void> shareTextFile(
  BuildContext context,
  String fileName,
  String content, {
  String mime = 'text/csv',
}) async {
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$fileName');
  await file.writeAsString(content);
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile(file.path, mimeType: mime)],
      subject: fileName,
      sharePositionOrigin: origin,
    ),
  );
}

Future<void> shareBytesFile(
  BuildContext context,
  String fileName,
  List<int> bytes,
  String mime,
) async {
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$fileName');
  await file.writeAsBytes(bytes);
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile(file.path, mimeType: mime)],
      subject: fileName,
      sharePositionOrigin: origin,
    ),
  );
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String body, {
  String ok = 'OK',
  bool destructive = false,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(c).colorScheme.error,
                )
              : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Asks for a short reason. Returns null if cancelled.
Future<String?> askReason(
  BuildContext context,
  String title, {
  String hint = 'Reason',
  List<String> quick = const [],
}) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (quick.isNotEmpty)
              Wrap(
                spacing: 8,
                children: [
                  for (final q in quick)
                    ActionChip(
                      label: Text(q),
                      onPressed: () => setState(() => ctrl.text = q),
                    ),
                ],
              ),
            TextField(
              controller: ctrl,
              autofocus: quick.isEmpty,
              decoration: InputDecoration(hintText: hint),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: ctrl.text.trim().isEmpty
                ? null
                : () => Navigator.pop(c, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}
