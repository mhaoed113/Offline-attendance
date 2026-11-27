import 'package:material_ui/material_ui.dart';

import 'screens/home_screen.dart';
import 'src/app_state.dart';
import 'src/db.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await AppDatabase.open();
  runApp(AttendanceApp(db: db));
}

class AttendanceApp extends StatelessWidget {
  final AppDatabase db;
  const AttendanceApp({super.key, required this.db});

  @override
  Widget build(BuildContext context) {
    return AppScope(
      db: db,
      child: MaterialApp(
        title: 'Offline Attendance',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorSchemeSeed: const Color(0xFF1F5FAD),
          useMaterial3: true,
        ),
        darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xFF1F5FAD),
          brightness: Brightness.dark,
          useMaterial3: true,
        ),
        home: const HomeScreen(),
      ),
    );
  }
}
