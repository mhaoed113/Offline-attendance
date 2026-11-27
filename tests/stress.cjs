// IndexedDB load test in Chromium. Usage: node tests/stress.cjs <app-url> <sections> <students> <sessions>
const { chromium } = require('playwright');
const [url, S, N, K] = process.argv.slice(2);
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  await page.goto(url);
  const res = await page.evaluate(async ([S, N, K]) => {
    const db = await import('./db.js');
    const idb = await db.openDb();
    const t = {};
    const time = async (k, f) => { const a = performance.now(); const r = await f(); t[k] = +(performance.now() - a).toFixed(1); return r; };
    const ids = [];
    const fill0 = performance.now();
    for (let s = 0; s < S; s++) {
      const rows = Array.from({ length: N }, (_, i) => ({ studentId: `72${String(s * 1000 + i).padStart(6, '0')}`, name: `طالب رقم ${i} في المجموعة ${s}`, nameEn: `Student ${i}` }));
      const id = await db.createSection({ courseCode: `C${s}`, courseName: '', kind: 'Lecture', group: `G${s}` }, rows);
      ids.push(id);
      await new Promise((resolve, reject) => {
        const tx = idb.transaction(['sessions', 'records'], 'readwrite');
        for (let k = 0; k < K; k++) {
          const sid = crypto.randomUUID();
          const start = new Date(2026, 8, 1 + k * 3, 9).toISOString();
          tx.objectStore('sessions').put({ id: sid, sectionId: id, startedAt: start, endedAt: start, status: 'closed', note: '' });
          for (const r of rows) {
            const p = Math.random() < 0.85;
            tx.objectStore('records').put({ id: crypto.randomUUID(), sessionId: sid, studentId: r.studentId, name: r.name, status: p ? 'present' : 'absent', method: p ? 'scan' : 'auto', recordedAt: start, note: '', entered: false });
          }
        }
        tx.oncomplete = resolve; tx.onerror = () => reject(tx.error);
      });
    }
    t['fill (setup)'] = +(performance.now() - fill0).toFixed(0);
    const target = ids[Math.floor(ids.length / 2)];
    await time('home: list all courses', () => db.sectionSummaries());
    await time('course: open (roster+sessions+records)', () => Promise.all([db.roster(target), db.sessions(target), db.recordsForSection(target)]));
    const live = await db.startSession(target);
    const roster = await db.roster(target);
    const per = [];
    for (const e of roster.slice(0, Math.round(roster.length * 0.9))) { const a = performance.now(); await db.mark(live.id, e); per.push(performance.now() - a); }
    per.sort((a, b) => a - b);
    t['scan: save one scan (median)'] = +per[per.length >> 1].toFixed(1);
    t['scan: save one scan (slowest)'] = +per[per.length - 1].toFixed(1);
    await time('end session', () => db.closeSession(live.id));
    const json = await time('backup: export everything', () => db.exportBackup());
    const est = await navigator.storage.estimate();
    return { t, records: (await db.counts()).records, backupMB: +(json.length / 1048576).toFixed(1), usageMB: +(est.usage / 1048576).toFixed(1) };
  }, [Number(S), Number(N), Number(K)]);
  console.log(`=== ${S} sections x ${N} students x ${K} sessions = ${res.records} records, storage ${res.usageMB} MB, backup ${res.backupMB} MB`);
  for (const [k, v] of Object.entries(res.t)) console.log(`${k.padEnd(40)} ${String(v).padStart(9)} ms`);
  await browser.close();
})().catch((e) => { console.error(e); process.exit(1); });
