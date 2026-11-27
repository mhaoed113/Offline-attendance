import 'package:material_ui/material_ui.dart';

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final h = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      appBar: AppBar(title: const Text('How it works')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('No internet needed in class', style: h),
          const Text(
            'Everything is stored on this phone. You only need a connection (or a cable) '
            'to get the roster file onto the phone and to send exports afterwards.',
          ),
          const SizedBox(height: 16),
          Text('1. Before the term', style: h),
          const Text(
            'Add each course and import its registered students list from the university '
            'system (Excel .xlsx or CSV). Update the roster any time students add or drop.',
          ),
          const SizedBox(height: 16),
          Text('2. In class', style: h),
          const Text(
            'Open the course and tap "Take attendance". Scan each student ID card:\n'
            '• Green beep: registered, marked present.\n'
            '• Yellow double beep: already scanned.\n'
            '• Red buzz: not registered in this section. Record as guest or ignore.\n\n'
            'Use "Mark by hand" for a forgotten or damaged card (a reason is saved). '
            'Long-press a scanned student to remove them. '
            'Compare the present count with a quick headcount of the room.',
          ),
          const SizedBox(height: 16),
          Text('3. End of class', style: h),
          const Text(
            'Tap "End session". Everyone not scanned is marked absent and the absent list '
            'appears straight away, so you can call out names to double-check.',
          ),
          const SizedBox(height: 16),
          Text('4. Entering absences', style: h),
          const Text(
            'Open the session\'s Absent tab. For each student, tap the copy button, paste the '
            'ID into the university absence form, then tick the student. The course list shows how '
            'many absences are still to enter. You can also export a CSV or copy all absent IDs.',
          ),
          const SizedBox(height: 16),
          Text('Keep your data safe', style: h),
          const Text(
            'Use "Back up all data" from the main menu now and then, and save the file to '
            'Drive, email or a computer. "Restore from backup" brings it back on a new phone.',
          ),
        ],
      ),
    );
  }
}
