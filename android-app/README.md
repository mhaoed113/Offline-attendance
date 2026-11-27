# Offline Attendance (version 2)

A phone app for TAs that takes attendance by scanning student ID QR codes with no internet, wifi or mobile data. It replaces the scan-to-Excel app and the manual Excel comparison.

Design: see the "Offline Attendance System: Design v1" doc. This is the MVP from that doc: phone only, no server.

## What it does

1. **Add class lists**: one file or many at once. The class list exported from the university system (`.xlsx`) is read directly. The app uses its Code, Student Name and English Name columns and takes the course code and section from the file name (for example `64713-7950021.xlsx`). Other Excel or CSV files work too, with English or Arabic headers or no header at all.
2. **Take attendance offline.** Scan each ID card:
   - green beep: registered, marked present
   - yellow double beep: already scanned
   - red buzz: not registered in this section (record as guest, or ignore)

   The screen shows *present / registered* live. Students can be marked by hand (with a reason) for a forgotten or damaged card, or by typing the ID. Every scan is saved straight away, so closing the app loses nothing.
3. **End session.** Everyone not scanned is marked absent, and the absent list appears at once.
4. **Entry checklist.** For each absentee: copy the ID, enter it in the university absence form, tick it. The course list shows how many absences are still to enter.
5. **History and totals** for each course, with a warning colour for students absent 25% or more (after at least 4 sessions).
6. **Export** one session as CSV, or the whole course in the class-list layout (.xlsx, with one numbered column per session marked P or A, plus absence totals). Back up and restore all data as one compressed file (`.json.gz`).

Changes after a session ends (excused, arrived late, proxy scan) need a reason, and are logged.

## Install the APK (Android)

Copy `offline-attendance-v2.apk` to the phone, open it, and allow "install unknown apps" when asked. The app asks for the camera the first time you scan.

iPhone: use the offline web app (`offline-attendance-web.zip`, see its README). It has the same features and needs no App Store.

## Roster file format

Any sheet with a student ID column works. Best results:

| Student ID | Name |
| --- | --- |
| 20210012 | Ahmed Ali |

Old `.xls` files must be saved as `.xlsx` or `.csv` first. A sample is in `sample/sample-roster.csv`.

## Assumptions in this version

- The QR code on the ID holds the student ID. If it holds more text (for example a link or `ID:...;NAME:...`), the app looks for a roster ID inside it.
- Leading zeros lost by Excel are tolerated (`00451` matches `451`).
- There is no university API or bulk upload, so absences are entered one form per student with the checklist.

## Build

Requires Flutter 3.50 or newer.

```bash
flutter pub get
flutter test                               # 21 tests: ID matching, class-list parsing, database, upgrade, export
flutter test test_stress/stress_test.dart  # load test with faculty-size data
flutter build apk --release
# iOS (on a Mac): flutter build ipa
```

Code layout:

- `lib/src/student_id.dart`: ID cleaning and roster matching
- `lib/src/roster_import.dart`: Excel/CSV roster parsing
- `lib/src/db.dart`: local SQLite database (sections, enrollments, sessions, records, audit log)
- `lib/src/export.dart`: CSV exports
- `lib/screens/`: home, add course, course, scan, session result, help

The release APK is signed with the debug key, which is fine for sharing directly with TAs. Before publishing on Google Play, create an upload key and configure signing in `android/app/build.gradle.kts`.

## Next (phase 2 in the design)

Attendance server with sync and a dashboard for doctors, a browser helper that fills the university absence form for each absentee, burst detection and random spot checks, several phones scanning one large hall.
