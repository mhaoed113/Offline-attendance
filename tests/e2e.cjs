// End-to-end test in Chromium with a fake camera that shows QR codes.
// Usage: node tests/e2e.cjs <app-url> <fake-camera.y4m> <class-list.xlsx>
const { chromium } = require('playwright');

const [url, y4m, classList] = process.argv.slice(2);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const check = (cond, msg) => { if (!cond) throw new Error(`FAILED: ${msg}`); console.log(`ok - ${msg}`); };

(async () => {
  const browser = await chromium.launch({
    args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', `--use-file-for-fake-video-capture=${y4m}`],
  });
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1, permissions: ['camera', 'clipboard-read', 'clipboard-write'], acceptDownloads: true });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });

  await page.goto(url);
  await page.waitForSelector('text=Add your first course');
  check(true, 'home screen loads');

  // Import the university class list.
  await page.click('#add');
  const [chooser] = await Promise.all([page.waitForEvent('filechooser'), page.click('#pick')]);
  await chooser.setFiles(classList);
  await page.waitForSelector('text=198 students');
  const code = await page.inputValue('[data-code="0"]');
  const group = await page.inputValue('[data-group="0"]');
  check(code === '12345' && group === '6789012', `course code and section from file name (${code} / ${group})`);
  const cols = await page.textContent('.card .s');
  check(/"Code"/.test(cols) && /"Student Name"/.test(cols) && /"English Name"/.test(cols), `columns detected: ${cols}`);
  await page.click('#go');
  await page.waitForSelector('text=Added 198 students');
  await page.click('#go'); // Done
  await page.waitForSelector('.item >> text=12345');
  check(true, 'section appears on home');
  await page.screenshot({ path: '/tmp/claude-0/e2e/1-home.png' });

  // Take attendance.
  await page.click('.item >> text=12345');
  await page.click('#start');
  await page.waitForSelector('#count');
  await page.waitForFunction(() => document.querySelector('#count').textContent.startsWith('1 /'), null, { timeout: 15000 });
  check(true, 'QR scan marks student present (1 / 198)');
  const fb = await page.textContent('#fb-t');
  await page.screenshot({ path: '/tmp/claude-0/e2e/2-scan-ok.png' });
  console.log('   feedback:', fb);

  // Unknown code -> red + sheet.
  await page.waitForSelector('text=Not on the roster', { timeout: 15000 });
  await page.screenshot({ path: '/tmp/claude-0/e2e/3-scan-unknown.png' });
  await page.click('[data-v="guest"]');
  await page.waitForFunction(() => document.querySelector('#count-s').textContent.includes('1 guests'));
  check(true, 'unregistered code recorded as guest');

  // Same student again -> duplicate, count unchanged.
  await page.waitForFunction(() => document.querySelector('#fb').classList.contains('dup'), null, { timeout: 20000 });
  check((await page.textContent('#count')).startsWith('1 /'), 'second scan of same card is a duplicate');

  // Mark by hand.
  await page.click('#byhand');
  await page.fill('.modal input[type=search]', '72990010');
  await page.click('.pick-list [data-id="72990010"]');
  await page.click('.chip >> text=Forgot ID');
  await page.click('[data-v="__input"]');
  await page.waitForFunction(() => document.querySelector('#count').textContent.startsWith('2 /'));
  check(true, 'mark by hand with reason');

  // End session.
  await page.click('#end');
  await page.click('[data-v="yes"]');
  await page.waitForSelector('text=Absent (196)');
  check(true, 'end session: 196 absent, list shown at once');
  check(await page.isVisible('text=Back up now'), 'backup prompt after session');
  await page.screenshot({ path: '/tmp/claude-0/e2e/4-result.png' });

  // Entry checklist.
  await page.click('.item [data-tick]');
  await page.waitForSelector('text=Entry checklist: 1 of 196 entered');
  await page.click('.item [data-copy]');
  const clip = await page.evaluate(() => navigator.clipboard.readText());
  check(/^7299\d{4}$/.test(clip), `copy ID to clipboard (${clip})`);

  // Backup download.
  const [dl] = await Promise.all([page.waitForEvent('download'), page.click('#backup-now')]);
  const path = await dl.path();
  const raw = require('fs').readFileSync(path);
  const backup = JSON.parse((raw[0] === 0x1f ? require('zlib').gunzipSync(raw) : raw).toString('utf8'));
  check(dl.suggestedFilename().endsWith('.json.gz'), `backup is compressed (${dl.suggestedFilename()}, ${raw.length} bytes)`);
  check(backup.records.length === 199 && backup.enrollments.length === 198, `backup has all data (${backup.records.length} records)`);

  // Class-list export.
  await page.goBack();
  await page.waitForSelector('#start');
  await page.click('#menu');
  const [x] = await Promise.all([page.waitForEvent('download'), page.click('[data-v="classlist"]')]);
  check(x.suggestedFilename().endsWith('.xlsx'), `class-list export ${x.suggestedFilename()}`);

  // Offline: reload with no network, data still there.
  await page.goto(url);
  await page.waitForFunction(() => navigator.serviceWorker?.controller != null, null, { timeout: 10000 }).catch(() => {});
  await page.reload();
  await page.waitForFunction(() => navigator.serviceWorker?.controller != null, null, { timeout: 10000 });
  await ctx.setOffline(true);
  await page.reload();
  await page.waitForSelector('.item >> text=12345');
  check(true, 'app opens and shows data with the network off');
  await page.click('.item >> text=12345');
  await page.click('#start');
  await page.waitForSelector('#count');
  await page.waitForFunction(() => /^[12] \//.test(document.querySelector('#count').textContent) && document.querySelector('#fb').classList.contains('ok'), null, { timeout: 20000 });
  check(true, 'scanning works offline');
  await page.screenshot({ path: '/tmp/claude-0/e2e/5-offline-scan.png' });
  await ctx.setOffline(false);

  // Restore that backup on a "new phone" (fresh browser profile).
  const ctx2 = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const p2 = await ctx2.newPage();
  await p2.goto(url);
  await p2.waitForSelector('text=Add your first course');
  await p2.click('#menu');
  await p2.click('[data-v="restore"]');
  const [ch2] = await Promise.all([p2.waitForEvent('filechooser'), p2.click('[data-v="yes"]')]);
  await ch2.setFiles({ name: dl.suggestedFilename(), mimeType: 'application/gzip', buffer: raw });
  await p2.waitForSelector('.item >> text=12345');
  check(true, 'backup restores on a fresh install');
  await ctx2.close();

  check(errors.length === 0, `no page errors${errors.length ? ': ' + errors.join(' | ') : ''}`);
  await browser.close();
})().catch((e) => { console.error(e.message); process.exit(1); });
