# Offline Attendance

Take attendance by scanning student ID QR codes, with no internet in the hall.

- **Web app (iPhone and any phone):** the files at the root of this repository, served by GitHub Pages.
- **Android app (Flutter):** `android-app/`. See `android-app/README.md`.

## Web app

This is the same app as the Android APK, as a web app you can install. After the first visit it works fully offline.

## For TAs (iPhone)

1. While you have internet, open the app link in **Safari**.
2. Tap **Share**, then **Add to Home Screen**, then **Add**.
3. Always open the app from the new **Attendance** icon. From then on it works with no internet.
4. Back up often: open the menu ⋮ and tap **Back up all data**. Save the file to Files, iCloud Drive or WhatsApp. iPhone can delete website data, so this file is your safety net. **Restore from backup** brings everything back.

Android phones can use the APK, or open the same link in Chrome and choose **Install app**.

## Hosting (GitHub Pages)

1. Upload every file in this folder to the root of a GitHub repository.
2. In the repository, go to **Settings > Pages > Build and deployment**, choose **Deploy from a branch**, pick **main** and **/ (root)**, and tap **Save**.

The link is `https://<user>.github.io/<repo>/`. The camera and offline mode need HTTPS, and GitHub Pages provides it.

When you change a file, bump `VERSION` in `sw.js` so phones pick up the new version. Phones then show "A new version is ready".

## Files

- `index.html`, `style.css`, `app.js`: the app itself.
- `logic.js`: ID matching, class-list parsing and exports. It uses the same rules as the Android app.
- `db.js`: storage on the phone (IndexedDB).
- `sw.js`, `manifest.webmanifest`, `icons/`: offline support and the home-screen icon.
- `vendor/`: SheetJS (reads Excel files) and jsQR (reads QR codes). They are bundled so nothing loads from the internet.
- `tests/`: an end-to-end test with a fake camera, a storage load test, and a sample class list in the university format (with fake names).
