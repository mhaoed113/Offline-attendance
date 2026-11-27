import * as db from './db.js';
import {
  RosterIndex, bestGuessId, parseRosterTable, suggestFromNames, cellText, RosterFormatError,
  sessionCsv, classListRows, sectionTitle, sectionSubtitle, totals, toCsv, fmtYmd, fmtHm,
} from './logic.js';

const APP_VERSION = '1.0.0';
const $ = (sel, el = document) => el.querySelector(sel);
const app = $('#app');

// ---------------------------------------------------------------- helpers

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const fmtDate = (iso) => { const d = new Date(iso); return `${DAYS[d.getDay()]} ${d.getDate()} ${MONTHS[d.getMonth()]} ${d.getFullYear()}`; };
const fmtTime = (iso) => fmtHm(new Date(iso));
const stamp = (d = new Date()) => `${fmtYmd(d).replace(/-/g, '')}-${fmtHm(d).replace(':', '')}`;
const safe = (s) => String(s).replace(/[^\w\-؀-ۿ]+/g, '_').replace(/_+/g, '_');
const isIos = /iP(hone|ad|od)/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
const isStandalone = () => matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;

function toast(msg, ms = 2600) {
  const t = document.createElement('div');
  t.className = 'toast';
  t.textContent = msg;
  document.body.appendChild(t);
  setTimeout(() => t.remove(), ms);
}

function modal(html, { onMount } = {}) {
  return new Promise((resolve) => {
    const wrap = document.createElement('div');
    wrap.className = 'modal-wrap';
    wrap.innerHTML = `<div class="modal" role="dialog" aria-modal="true">${html}</div>`;
    document.body.appendChild(wrap);
    const close = (v) => { wrap.remove(); resolve(v); };
    wrap.addEventListener('click', (e) => {
      if (e.target === wrap) close(null);
      const b = e.target.closest('[data-v]');
      if (b) close(b.dataset.v === '__input' ? $('input', wrap).value.trim() : b.dataset.v);
    });
    onMount?.(wrap, close);
  });
}

const confirmBox = (title, body, ok = 'OK', danger = false) =>
  modal(`<h2>${esc(title)}</h2><p>${esc(body)}</p>
    <div class="row end"><button class="btn text" data-v="">Cancel</button>
    <button class="btn ${danger ? 'danger' : 'primary'}" data-v="yes">${esc(ok)}</button></div>`).then((v) => v === 'yes');

function askReason(title, quick = []) {
  return modal(`<h2>${esc(title)}</h2>
    <div class="chips">${quick.map((q) => `<button class="chip" data-q="${esc(q)}">${esc(q)}</button>`).join('')}</div>
    <input type="text" placeholder="Reason" autocomplete="off">
    <div class="row end"><button class="btn text" data-v="">Cancel</button>
    <button class="btn primary" data-v="__input" disabled>Save</button></div>`, {
    onMount(w) {
      const input = $('input', w), save = $('[data-v="__input"]', w);
      const upd = () => { save.disabled = !input.value.trim(); };
      input.addEventListener('input', upd);
      w.querySelectorAll('[data-q]').forEach((c) => c.addEventListener('click', (e) => { e.stopPropagation(); input.value = c.dataset.q; upd(); }));
      if (!quick.length) input.focus();
    },
  }).then((v) => v || null);
}

/** Saves a file: the share sheet where available (iPhone), otherwise a download. */
async function saveFile(name, blob) {
  const file = new File([blob], name, { type: blob.type });
  if (navigator.canShare?.({ files: [file] })) {
    try { await navigator.share({ files: [file], title: name }); return true; } catch (e) { if (e.name === 'AbortError') return false; }
  }
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = name;
  document.body.appendChild(a);
  a.click();
  setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 4000);
  return true;
}

function pickFiles({ multiple = false, accept = '.xlsx,.csv,.txt' } = {}) {
  return new Promise((resolve) => {
    const i = document.createElement('input');
    i.type = 'file';
    i.accept = accept;
    i.multiple = multiple;
    i.style.display = 'none';
    i.addEventListener('change', () => { resolve([...i.files]); i.remove(); });
    document.body.appendChild(i);
    i.click();
  });
}

async function parseRosterFile(file) {
  const lower = file.name.toLowerCase();
  if (lower.endsWith('.xls')) throw new RosterFormatError('Old .xls files are not supported. Save the file as .xlsx or .csv first.');
  const buf = new Uint8Array(await file.arrayBuffer());
  let table, sheetName = '';
  try {
    const wb = XLSX.read(buf, { type: 'array', cellDates: false, raw: false, codepage: 65001 });
    // First sheet with data.
    for (const n of wb.SheetNames) {
      const rows = XLSX.utils.sheet_to_json(wb.Sheets[n], { header: 1, raw: true, defval: '' });
      if (rows.some((r) => r.some((c) => String(c).trim()))) { table = rows.map((r) => r.map(cellText)); sheetName = n; break; }
    }
  } catch {
    throw new RosterFormatError('This file could not be read.');
  }
  if (!table) throw new RosterFormatError('The file is empty.');
  if (!lower.endsWith('.xlsx')) sheetName = '';
  const result = parseRosterTable(table);
  return { ...result, ...suggestFromNames(file.name, sheetName), fileName: file.name };
}

// ---------------------------------------------------------------- sounds

let audio;
function beep(kind) {
  if (localStorage.getItem('sound') === 'off') return;
  try {
    audio ??= new (window.AudioContext || window.webkitAudioContext)();
    if (audio.state === 'suspended') audio.resume();
    const seq = kind === 'ok' ? [[1760, 0, 0.12]] : kind === 'dup' ? [[880, 0, 0.08], [880, 0.14, 0.08]] : [[220, 0, 0.45]];
    for (const [f, at, dur] of seq) {
      const o = audio.createOscillator(), g = audio.createGain();
      o.type = kind === 'bad' ? 'square' : 'sine';
      o.frequency.value = f;
      g.gain.setValueAtTime(0.0001, audio.currentTime + at);
      g.gain.exponentialRampToValueAtTime(0.4, audio.currentTime + at + 0.01);
      g.gain.exponentialRampToValueAtTime(0.0001, audio.currentTime + at + dur);
      o.connect(g).connect(audio.destination);
      o.start(audio.currentTime + at);
      o.stop(audio.currentTime + at + dur + 0.02);
    }
  } catch { /* sound is optional */ }
  navigator.vibrate?.(kind === 'ok' ? 40 : kind === 'dup' ? [40, 60, 40] : 300);
}

// ---------------------------------------------------------------- routing

let cleanup = null;
const routes = [
  [/^#\/?$/, home],
  [/^#\/import$/, importScreen],
  [/^#\/section\/(\d+)$/, (m) => sectionScreen(Number(m[1]))],
  [/^#\/scan\/([\w-]+)$/, (m) => scanScreen(m[1])],
  [/^#\/session\/([\w-]+)$/, (m) => sessionScreen(m[1])],
  [/^#\/help$/, help],
];

async function render() {
  cleanup?.();
  cleanup = null;
  const h = location.hash || '#/';
  for (const [re, fn] of routes) {
    const m = h.match(re);
    if (m) { window.scrollTo(0, 0); await fn(m); return; }
  }
  location.hash = '#/';
}
window.addEventListener('hashchange', render);
const go = (h, replace = false) => {
  if (location.hash === h) render();
  else if (replace) { history.replaceState(null, '', h); render(); }
  else location.hash = h;
};

function bar(title, sub = '', { back = null, actions = '' } = {}) {
  return `<header class="bar">
    ${back ? `<a class="icon-btn" href="${back}" aria-label="Back">‹</a>` : ''}
    <div class="bar-title"><div class="t">${esc(title)}</div>${sub ? `<div class="s">${esc(sub)}</div>` : ''}</div>
    ${actions}</header>`;
}

// ---------------------------------------------------------------- backup banner

async function backupBanner() {
  const last = await db.getMeta('lastBackupAt');
  const dirty = await db.getMeta('dirtySince');
  if (!dirty) return '';
  const days = last ? (Date.now() - new Date(last).getTime()) / 864e5 : Infinity;
  if (days < 2) return '';
  const when = last ? `Last backup ${fmtDate(last)}.` : 'You have not backed up yet.';
  return `<div class="banner warn"><div><b>Back up your attendance.</b> ${when}
    ${isIos ? 'iPhone can delete website data, so keep a backup file in Files, iCloud Drive or WhatsApp.' : ''}</div>
    <button class="btn small" id="backup-now">Back up now</button></div>`;
}

async function doBackup() {
  const json = await db.exportBackup();
  let blob = new Blob([json], { type: 'application/json' });
  let name = `attendance-backup-${stamp()}.json`;
  if ('CompressionStream' in window) {
    // About 10 times smaller, so a full term fits in a WhatsApp or email attachment.
    blob = await new Response(blob.stream().pipeThrough(new CompressionStream('gzip'))).blob();
    blob = new Blob([blob], { type: 'application/gzip' });
    name += '.gz';
  }
  const ok = await saveFile(name, blob);
  if (ok) toast('Backup saved. Keep the file somewhere safe.');
}

async function doRestore() {
  if (!(await confirmBox('Restore a backup?', 'Everything in this app on this phone will be replaced by the backup file.', 'Choose file', true))) return;
  const [f] = await pickFiles({ accept: '.json,.gz,application/json,application/gzip' });
  if (!f) return;
  try {
    const head = new Uint8Array(await f.slice(0, 2).arrayBuffer());
    const text = head[0] === 0x1f && head[1] === 0x8b
      ? await new Response(f.stream().pipeThrough(new DecompressionStream('gzip'))).text()
      : await f.text();
    await db.importBackup(text);
    toast('Backup restored.');
    render();
  } catch (e) { toast(`Could not restore: ${e.message}`); }
}

function installHint() {
  if (isStandalone() || !isIos || localStorage.getItem('hideInstall') === '1') return '';
  return `<div class="banner info"><div><b>Add this app to your Home Screen</b> so it works offline in class:
    tap the Share button <span class="kbd">⎋</span> in Safari, then <b>Add to Home Screen</b>. Open it from the icon after that.</div>
    <button class="btn small text" id="hide-install">Hide</button></div>`;
}

// ---------------------------------------------------------------- home

async function home() {
  const items = await db.sectionSummaries();
  let q = '';
  app.innerHTML = `${bar('My courses', `Offline Attendance ${APP_VERSION}`, {
    actions: `<button class="icon-btn" id="menu" aria-label="Menu">⋮</button>`,
  })}
  <main>${installHint()}${await backupBanner()}
    ${items.length > 6 ? `<input class="search" type="search" placeholder="Search ${items.length} sections">` : ''}
    <div id="list"></div>
  </main>
  <button class="fab" id="add">＋ Add class lists</button>`;

  const list = $('#list');
  const draw = () => {
    if (!items.length) {
      list.innerHTML = `<div class="empty"><div class="big">▣</div><h2>Add your first course</h2>
        <p>Import the class list from the university system (.xlsx) while you have a connection.
        After that, attendance works with no internet.</p></div>`;
      return;
    }
    const f = items.filter((x) => !q || `${sectionTitle(x.section)} ${sectionSubtitle(x.section)}`.toLowerCase().includes(q));
    list.innerHTML = f.map((x) => `<a class="item" href="#/section/${x.section.id}">
      <div class="avatar">${x.section.kind === 'Lab' ? '⚗' : '✎'}</div>
      <div class="grow"><div class="t">${esc(sectionTitle(x.section))}</div>
      <div class="s">${esc([sectionSubtitle(x.section), `${x.rosterSize} students`, x.lastSession ? `Last: ${fmtDate(x.lastSession)}` : 'No sessions yet'].filter(Boolean).join(' · '))}</div></div>
      ${x.hasOpen ? '<span class="pill">Open</span>' : '<span class="chev">›</span>'}</a>`).join('') || '<p class="muted pad">No matching sections.</p>';
  };
  draw();
  $('.search')?.addEventListener('input', (e) => { q = e.target.value.toLowerCase(); draw(); });
  $('#add').onclick = () => go('#/import');
  $('#backup-now')?.addEventListener('click', async () => { await doBackup(); render(); });
  $('#hide-install')?.addEventListener('click', () => { localStorage.setItem('hideInstall', '1'); render(); });
  $('#menu').onclick = async () => {
    const v = await modal(`<div class="menu">
      <button data-v="backup">Back up all data</button>
      <button data-v="restore">Restore from backup</button>
      <button data-v="sound">${localStorage.getItem('sound') === 'off' ? 'Turn scan sounds on' : 'Turn scan sounds off'}</button>
      <button data-v="help">How it works</button></div>`);
    if (v === 'backup') { await doBackup(); render(); }
    if (v === 'restore') doRestore();
    if (v === 'sound') { localStorage.setItem('sound', localStorage.getItem('sound') === 'off' ? 'on' : 'off'); toast('Saved'); }
    if (v === 'help') go('#/help');
  };
}

// ---------------------------------------------------------------- import

async function importScreen() {
  const items = [];
  let kind = 'Lecture';
  app.innerHTML = `${bar('Import class lists', '', { back: '#/' })}
  <main>
    <p>Choose one or more class lists exported from the university system (.xlsx), or any Excel/CSV file with a
    <b>Code</b> or <b>Student ID</b> column. Each file becomes one section. A file for a section that already exists
    (same code, section and type) updates its roster.</p>
    <div class="seg" id="kind">${['Lecture', 'Lab', 'Tutorial'].map((k) => `<button data-k="${k}" class="${k === kind ? 'on' : ''}">${k}s</button>`).join('')}</div>
    <button class="btn outline wide" id="pick">Choose files</button>
    <div id="items"></div>
  </main>
  <div class="bottom"><button class="btn primary wide" id="go" disabled>Import</button></div>`;

  const draw = () => {
    $('#items').innerHTML = items.map((it, i) => `<div class="card">
      <label class="row"><input type="checkbox" data-inc="${i}" ${it.include ? 'checked' : ''} ${it.error || it.outcome ? 'disabled' : ''}>
      <b class="grow">${esc(it.fileName)}</b></label>
      ${it.error ? `<p class="err">${esc(it.error)}</p>` : `
        <p class="s">${it.result.rows.length} students · ${esc(it.result.columnsUsed)}</p>
        ${it.outcome ? `<p class="ok">${esc(it.outcome)}</p>` : `<div class="row">
          <label class="field grow">Course code<input data-code="${i}" value="${esc(it.code)}"></label>
          <label class="field grow">Section<input data-group="${i}" value="${esc(it.group)}"></label></div>
          <details><summary>Preview</summary>${it.result.rows.slice(0, 5).map((r) => `<div class="s mono">${esc(r.studentId)} · ${esc(r.name)}${r.nameEn ? ` · ${esc(r.nameEn)}` : ''}</div>`).join('')}</details>`}`}
    </div>`).join('');
    const ready = items.filter((i) => i.include && !i.error && !i.outcome);
    const n = ready.reduce((s, i) => s + i.result.rows.length, 0);
    const goBtn = $('#go');
    const finished = items.length && items.every((i) => i.outcome || i.error || !i.include);
    goBtn.disabled = !ready.length && !finished;
    goBtn.textContent = ready.length ? `Import ${ready.length} section${ready.length > 1 ? 's' : ''} (${n} students)` : finished ? 'Done' : 'Import';
  };
  $('#kind').onclick = (e) => {
    const b = e.target.closest('[data-k]');
    if (!b) return;
    kind = b.dataset.k;
    $('#kind').querySelectorAll('button').forEach((x) => x.classList.toggle('on', x === b));
  };
  $('#items').addEventListener('input', (e) => {
    const t = e.target;
    if (t.dataset.code) items[t.dataset.code].code = t.value.trim();
    if (t.dataset.group) items[t.dataset.group].group = t.value.trim();
  });
  $('#items').addEventListener('change', (e) => {
    if (e.target.dataset.inc) { items[e.target.dataset.inc].include = e.target.checked; draw(); }
  });
  $('#pick').onclick = async () => {
    const files = await pickFiles({ multiple: true });
    for (const f of files) {
      try {
        const r = await parseRosterFile(f);
        items.push({ fileName: f.name, result: r, code: r.code, group: r.group, include: true });
      } catch (e) {
        items.push({ fileName: f.name, error: e instanceof RosterFormatError ? e.message : 'Could not read this file.', include: false });
      }
    }
    $('#pick').textContent = 'Add more files';
    draw();
  };
  $('#go').onclick = async () => {
    const ready = items.filter((i) => i.include && !i.error && !i.outcome);
    if (!ready.length) { go('#/'); return; }
    $('#go').disabled = true;
    for (const it of ready) {
      const existing = await db.findSection(it.code, it.group, kind);
      if (existing) {
        const { added, removed } = await db.replaceRoster(existing.id, it.result.rows);
        it.outcome = `Updated: ${added} added, ${removed} removed`;
      } else {
        await db.createSection({ courseCode: it.code, courseName: '', kind, group: it.group }, it.result.rows);
        it.outcome = `Added ${it.result.rows.length} students`;
      }
    }
    draw();
    toast('Imported. Back up when you can.');
  };
}

// ---------------------------------------------------------------- section

async function sectionScreen(id) {
  const section = await db.getSection(id);
  if (!section) return go('#/');
  const [roster, sessions, recs] = await Promise.all([db.roster(id), db.sessions(id), db.recordsForSection(id)]);
  const open = sessions.find((s) => s.status === 'open');
  let tab = sessionStorage.getItem('sectionTab') || 'sessions';
  let q = '';

  app.innerHTML = `${bar(sectionTitle(section), `${sectionSubtitle(section)} · ${roster.length} students`, {
    back: '#/', actions: `<button class="icon-btn" id="menu" aria-label="Menu">⋮</button>`,
  })}
  <nav class="tabs"><button data-t="sessions">Sessions</button><button data-t="students">Students</button></nav>
  <main id="body"></main>
  <button class="fab" id="start">${open ? 'Resume open session' : '▶ Take attendance'}</button>`;

  const tot = totals(roster, sessions, recs);
  const draw = () => {
    document.querySelectorAll('.tabs button').forEach((b) => b.classList.toggle('on', b.dataset.t === tab));
    if (tab === 'sessions') {
      $('#body').innerHTML = sessions.length ? sessions.map((s) => {
        const r = recs.get(s.id) ?? [];
        const p = r.filter((x) => x.status === 'present').length, a = r.filter((x) => x.status === 'absent').length;
        const g = r.filter((x) => x.status === 'guest').length, todo = r.filter((x) => x.status === 'absent' && !x.entered).length;
        const right = s.status === 'open' ? '<span class="pill">Open</span>' : todo ? `<span class="pill red">${todo} to enter</span>` : '<span class="ok">✓</span>';
        return `<a class="item" href="${s.status === 'open' ? `#/scan/${s.id}` : `#/session/${s.id}`}" data-sid="${s.id}">
          <div class="grow"><div class="t">${fmtDate(s.startedAt)} · ${fmtTime(s.startedAt)}</div>
          <div class="s">${s.status === 'open' ? `Open · ${p} scanned so far` : `${p}/${p + a} present · ${a} absent${g ? ` · ${g} guests` : ''}`}</div></div>${right}</a>`;
      }).join('') : '<div class="empty"><p>No sessions yet. Tap "Take attendance" at the start of class.</p></div>';
    } else {
      const f = tot.filter((t) => !q || `${t.studentId} ${t.name} ${t.nameEn}`.toLowerCase().includes(q));
      $('#body').innerHTML = `<input class="search" type="search" placeholder="Search by name or ID" value="${esc(q)}">
        ${f.map((t) => {
          const warn = t.sessions >= 4 && t.absences / t.sessions >= 0.25;
          return `<div class="item"><div class="grow"><div class="t">${esc(t.name || t.studentId)}</div>
            <div class="s">${esc([t.studentId, t.nameEn].filter(Boolean).join(' · '))}</div></div>
            <div class="${warn ? 'err b' : ''}">${t.sessions ? `${t.absences} absent (${Math.round((100 * t.absences) / t.sessions)}%)` : '–'}</div></div>`;
        }).join('')}`;
      const s = $('.search', $('#body'));
      s.addEventListener('input', (e) => { q = e.target.value.toLowerCase(); const pos = e.target.selectionStart; draw(); const n = $('.search', $('#body')); n.focus(); n.setSelectionRange(pos, pos); });
    }
  };
  draw();
  document.querySelector('.tabs').onclick = (e) => { const b = e.target.closest('[data-t]'); if (b) { tab = b.dataset.t; sessionStorage.setItem('sectionTab', tab); draw(); } };

  // Long-press a session to delete it.
  let pressTimer;
  $('#body').addEventListener('pointerdown', (e) => {
    const a = e.target.closest('[data-sid]');
    if (!a) return;
    pressTimer = setTimeout(async () => {
      a.addEventListener('click', (ev) => ev.preventDefault(), { once: true });
      if (await confirmBox('Delete this session?', 'The session and its records will be deleted from this phone.', 'Delete', true)) {
        await db.deleteSession(a.dataset.sid);
        render();
      }
    }, 650);
  });
  ['pointerup', 'pointerleave', 'pointercancel'].forEach((ev) => $('#body').addEventListener(ev, () => clearTimeout(pressTimer)));

  $('#start').onclick = async () => {
    beep('silent'); // unlocks audio on iPhone from this tap
    const s = await db.startSession(id);
    go(`#/scan/${s.id}`);
  };
  $('#menu').onclick = async () => {
    const v = await modal(`<div class="menu">
      <button data-v="classlist">Export in class-list format (.xlsx)</button>
      <button data-v="csv">Export all attendance (CSV)</button>
      <button data-v="roster">Update roster from a new class list</button>
      <button data-v="edit">Edit course details</button>
      <button data-v="delete" class="err">Delete course</button></div>`);
    if (v === 'classlist') {
      const { sheet, key } = classListRows(roster, sessions, recs);
      const wb = XLSX.utils.book_new();
      XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(sheet), (section.courseCode || 'Attendance').slice(0, 31));
      XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(key), 'Sessions');
      const out = XLSX.write(wb, { type: 'array', bookType: 'xlsx' });
      await saveFile(`${safe(sectionTitle(section))}-${safe(section.group)}-attendance.xlsx`,
        new Blob([out], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' }));
    }
    if (v === 'csv') {
      const { sheet } = classListRows(roster, sessions, recs);
      await saveFile(`${safe(sectionTitle(section))}-attendance-${stamp()}.csv`, new Blob([toCsv(sheet)], { type: 'text/csv' }));
    }
    if (v === 'roster') {
      const [f] = await pickFiles();
      if (!f) return;
      try {
        const r = await parseRosterFile(f);
        if (!(await confirmBox('Replace the roster?', `${r.rows.length} students found (${r.columnsUsed}). Past sessions keep their records.`, 'Replace'))) return;
        const { added, removed } = await db.replaceRoster(id, r.rows);
        toast(`Roster updated: ${added} added, ${removed} removed.`);
        render();
      } catch (e) { toast(e.message); }
    }
    if (v === 'edit') {
      const r = await modal(`<h2>Edit course</h2>
        <label class="field">Course code<input id="e-code" value="${esc(section.courseCode)}"></label>
        <label class="field">Course name<input id="e-name" value="${esc(section.courseName)}"></label>
        <label class="field">Section<input id="e-group" value="${esc(section.group)}"></label>
        <div class="row end"><button class="btn text" data-v="">Cancel</button><button class="btn primary" data-v="save">Save</button></div>`, {
        onMount(w, close) { w.querySelector('[data-v="save"]').addEventListener('click', (e) => {
          e.stopPropagation();
          close({ courseCode: $('#e-code', w).value.trim(), courseName: $('#e-name', w).value.trim(), group: $('#e-group', w).value.trim() });
        }); },
      });
      if (r && typeof r === 'object') { await db.updateSection({ ...section, ...r }); render(); }
    }
    if (v === 'delete' && (await confirmBox('Delete this course?', `The roster and all ${sessions.length} sessions will be deleted from this phone.`, 'Delete', true))) {
      await db.deleteSection(id);
      go('#/');
    }
  };
}

// ---------------------------------------------------------------- scan

async function scanScreen(sessionId) {
  const session = await db.getSession(sessionId);
  if (!session) return go('#/');
  if (session.status !== 'open') return go(`#/session/${sessionId}`, true);
  const section = await db.getSection(session.sectionId);
  const roster = await db.roster(session.sectionId);
  const byId = new Map(roster.map((e) => [e.studentId, e]));
  const index = new RosterIndex(roster.map((e) => e.studentId));
  const existing = await db.records(sessionId);
  const present = new Set(existing.filter((r) => r.status === 'present').map((r) => r.studentId));
  let guests = existing.filter((r) => r.status === 'guest').length;
  const recent = existing.sort((a, b) => b.recordedAt.localeCompare(a.recordedAt)).slice(0, 40)
    .map((r) => ({ id: r.studentId, name: r.name, at: r.recordedAt, guest: r.status === 'guest', manual: r.method === 'manual' }));

  app.innerHTML = `${bar(sectionTitle(section), 'Session open · scans save on this phone', {
    back: `#/section/${section.id}`,
    actions: `<button class="icon-btn" id="torch" aria-label="Torch" hidden>☀</button>`,
  })}
  <div class="scan">
    <div class="cam"><video id="video" playsinline muted autoplay></video><div class="frame"></div>
      <div class="cam-msg" id="cam-msg">Starting camera…</div></div>
    <div class="feedback info" id="fb"><div class="grow"><div class="ft" id="fb-t">Ready to scan</div>
      <div class="fs" id="fb-s">Hold each student ID card up to the camera</div></div>
      <div class="count"><div class="n" id="count"></div><div class="fs" id="count-s">present</div></div></div>
    <div class="recent" id="recent"></div>
    <div class="scan-actions">
      <button class="btn outline" id="type" aria-label="Type an ID">⌨</button>
      <button class="btn outline grow" id="byhand">Mark by hand</button>
      <button class="btn primary grow" id="end">End session</button>
    </div>
  </div>`;

  const updCount = () => {
    $('#count').textContent = `${present.size} / ${roster.length}`;
    $('#count-s').textContent = guests ? `present · ${guests} guests` : 'present';
  };
  const drawRecent = () => {
    $('#recent').innerHTML = recent.length ? recent.map((r, i) => `<div class="item small" data-i="${i}">
      <span class="${r.guest ? 'err' : 'ok'}">${r.guest ? '◌' : r.manual ? '✎' : '✓'}</span>
      <div class="grow"><div class="t">${esc(r.name || r.id)}</div><div class="s">${esc([r.id, r.guest && 'guest', r.manual && 'by hand'].filter(Boolean).join(' · '))}</div></div>
      <span class="s">${fmtTime(r.at)}</span></div>`).join('')
      : '<p class="muted pad center">Scanned students appear here. Long-press one to remove it.</p>';
  };
  updCount();
  drawRecent();

  let fbTimer;
  const feedback = (kind, title, sub) => {
    const fb = $('#fb');
    fb.className = `feedback ${kind}`;
    $('#fb-t').textContent = title;
    $('#fb-s').textContent = sub;
    clearTimeout(fbTimer);
    fbTimer = setTimeout(() => {
      fb.className = 'feedback info';
      $('#fb-t').textContent = 'Ready to scan';
      $('#fb-s').textContent = 'Hold each student ID card up to the camera';
    }, 4000);
  };

  let busy = false, lastRaw = null, lastAt = 0;
  async function handle(raw, typed = false) {
    const id = index.match(raw);
    if (!id) {
      beep('bad');
      const guess = bestGuessId(raw);
      feedback('bad', 'Not registered in this section', guess);
      busy = true;
      const v = await modal(`<h2>Not on the roster</h2><p>Code read: <b class="mono">${esc(guess)}</b></p>
        <p>This student is not registered in this section. They may be from another group, or the card may not be a student ID.</p>
        <div class="col"><button class="btn tonal" data-v="guest">Record as guest</button><button class="btn outline" data-v="ignore">Ignore</button></div>`);
      if (v === 'guest' && (await db.mark(sessionId, { studentId: guess, name: '' }, { status: 'guest', note: `Scanned: ${raw}` })) === 'marked') {
        guests++;
        recent.unshift({ id: guess, name: '', at: new Date().toISOString(), guest: true });
        updCount(); drawRecent();
      }
      lastAt = Date.now();
      busy = false;
      return;
    }
    const st = byId.get(id);
    if (present.has(id)) {
      beep('dup');
      feedback('dup', 'Already scanned', `${st.name} · ${id}`);
      return;
    }
    const res = await db.mark(sessionId, st, typed ? { method: 'manual', note: 'ID typed by TA' } : {});
    if (res === 'closed') { feedback('bad', 'Session is closed', 'Start a new session to scan.'); return; }
    beep('ok');
    present.add(id);
    recent.unshift({ id, name: st.name, at: new Date().toISOString(), manual: typed });
    updCount(); drawRecent();
    feedback('ok', st.name || id, [id, st.nameEn].filter(Boolean).join(' · '));
  }

  // Camera + decoding loop.
  const video = $('#video');
  const canvas = document.createElement('canvas');
  const ctx = canvas.getContext('2d', { willReadFrequently: true });
  let stream, running = true, detector = null;
  if ('BarcodeDetector' in window) {
    try {
      const formats = await BarcodeDetector.getSupportedFormats();
      if (formats.includes('qr_code')) detector = new BarcodeDetector({ formats: formats.filter((f) => ['qr_code', 'data_matrix', 'code_128', 'code_39'].includes(f)) });
    } catch { detector = null; }
  }
  try {
    stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: { ideal: 'environment' }, width: { ideal: 1280 }, height: { ideal: 720 } }, audio: false });
    video.srcObject = stream;
    await video.play().catch(() => {});
    $('#cam-msg').hidden = true;
    const track = stream.getVideoTracks()[0];
    if (track.getCapabilities?.().torch) {
      const t = $('#torch'); t.hidden = false;
      let on = false;
      t.onclick = () => { on = !on; track.applyConstraints({ advanced: [{ torch: on }] }); };
    }
  } catch (e) {
    $('#cam-msg').textContent = e.name === 'NotAllowedError'
      ? 'Camera permission is needed to scan IDs. Allow it in Settings › Safari › Camera (or the browser settings), or type IDs and mark by hand below.'
      : 'The camera could not start. You can still type IDs or mark students by hand.';
  }

  async function tick() {
    if (!running) return;
    if (!busy && video.readyState >= 2 && video.videoWidth) {
      let raw = null;
      try {
        if (detector) {
          const codes = await detector.detect(video);
          raw = codes[0]?.rawValue ?? null;
        } else {
          // Decode the centre of the frame at a modest size: fast enough on older iPhones.
          const vw = video.videoWidth, vh = video.videoHeight;
          const side = Math.min(vw, vh) * 0.8;
          const size = Math.min(560, side);
          canvas.width = canvas.height = size;
          ctx.drawImage(video, (vw - side) / 2, (vh - side) / 2, side, side, 0, 0, size, size);
          const img = ctx.getImageData(0, 0, size, size);
          raw = jsQR(img.data, size, size, { inversionAttempts: 'dontInvert' })?.data ?? null;
        }
      } catch { raw = null; }
      if (raw && raw.trim()) {
        const now = Date.now();
        if (!(raw === lastRaw && now - lastAt < 2500)) {
          lastRaw = raw;
          lastAt = now;
          await handle(raw);
        } else {
          lastAt = now;
        }
      }
    }
    setTimeout(tick, detector ? 80 : 60);
  }
  tick();

  cleanup = () => { running = false; stream?.getTracks().forEach((t) => t.stop()); clearTimeout(fbTimer); };
  // Stop the camera if the app goes to the background; restart on return.
  const onVis = () => { if (document.hidden) { cleanup?.(); } else if (location.hash === `#/scan/${sessionId}`) render(); };
  document.addEventListener('visibilitychange', onVis);
  const prevCleanup = cleanup;
  cleanup = () => { prevCleanup(); document.removeEventListener('visibilitychange', onVis); };

  $('#type').onclick = async () => {
    busy = true;
    const v = await modal(`<h2>Type a student ID</h2><input type="text" inputmode="numeric" placeholder="For a damaged or unreadable card">
      <div class="row end"><button class="btn text" data-v="">Cancel</button><button class="btn primary" data-v="__input">Mark present</button></div>`,
    { onMount(w, close) { const i = $('input', w); i.focus(); i.addEventListener('keydown', (e) => { if (e.key === 'Enter') close(i.value.trim()); }); } });
    busy = false;
    if (v) await handle(v, true);
  };

  $('#byhand').onclick = async () => {
    busy = true;
    const remaining = roster.filter((e) => !present.has(e.studentId));
    const picked = await modal(`<h2>Mark by hand</h2><input type="search" placeholder="Search not-yet-present students">
      <div class="pick-list"></div><div class="row end"><button class="btn text" data-v="">Cancel</button></div>`, {
      onMount(w, close) {
        const list = $('.pick-list', w), input = $('input', w);
        const draw = () => {
          const q = input.value.toLowerCase();
          list.innerHTML = remaining.filter((e) => !q || `${e.studentId} ${e.name} ${e.nameEn}`.toLowerCase().includes(q)).slice(0, 200)
            .map((e) => `<button class="item small" data-id="${esc(e.studentId)}"><div class="grow"><div class="t">${esc(e.name || e.studentId)}</div><div class="s">${esc([e.studentId, e.nameEn].filter(Boolean).join(' · '))}</div></div></button>`).join('')
            || '<p class="muted pad">No matching students</p>';
        };
        input.addEventListener('input', draw);
        list.addEventListener('click', (e) => { const b = e.target.closest('[data-id]'); if (b) { e.stopPropagation(); close(b.dataset.id); } });
        draw();
      },
    });
    if (picked) {
      const st = byId.get(picked);
      const reason = await askReason(`Why mark ${st.name || st.studentId} by hand?`, ['Forgot ID', 'Damaged card', 'Camera problem']);
      if (reason && (await db.mark(sessionId, st, { method: 'manual', note: reason })) === 'marked') {
        present.add(st.studentId);
        recent.unshift({ id: st.studentId, name: st.name, at: new Date().toISOString(), manual: true });
        updCount(); drawRecent();
        feedback('ok', st.name || st.studentId, `Marked by hand: ${reason}`);
      }
    }
    busy = false;
  };

  let press;
  $('#recent').addEventListener('pointerdown', (e) => {
    const row = e.target.closest('[data-i]');
    if (!row) return;
    press = setTimeout(async () => {
      busy = true;
      const r = recent[Number(row.dataset.i)];
      const reason = await askReason(`Remove ${r.name || r.id}?`, ['Scanned by mistake', 'Left early', 'Proxy scan']);
      if (reason) {
        await db.undoMark(sessionId, r.id, reason);
        recent.splice(recent.indexOf(r), 1);
        if (r.guest) guests--; else present.delete(r.id);
        updCount(); drawRecent();
      }
      busy = false;
    }, 600);
  });
  ['pointerup', 'pointerleave', 'pointercancel'].forEach((ev) => $('#recent').addEventListener(ev, () => clearTimeout(press)));

  $('#end').onclick = async () => {
    busy = true;
    const absent = roster.length - present.size;
    if (!(await confirmBox('End this session?', `${present.size} present, ${absent} will be marked absent. No more scans can be added after this.`, 'End session'))) { busy = false; return; }
    await db.closeSession(sessionId);
    sessionStorage.setItem('justClosed', sessionId);
    go(`#/session/${sessionId}`, true);
  };
}

// ---------------------------------------------------------------- session result

async function sessionScreen(sessionId) {
  const session = await db.getSession(sessionId);
  if (!session) return go('#/');
  if (session.status === 'open') return go(`#/scan/${sessionId}`, true);
  const section = await db.getSection(session.sectionId);
  let recs = await db.records(sessionId);
  let tab = 'absent';
  const justClosed = sessionStorage.getItem('justClosed') === sessionId;
  sessionStorage.removeItem('justClosed');

  app.innerHTML = `${bar(sectionTitle(section), `${fmtDate(session.startedAt)} · ${fmtTime(session.startedAt)}`, {
    back: `#/section/${section.id}`,
    actions: `<button class="icon-btn" id="copyall" aria-label="Copy all absent IDs">⧉</button><button class="icon-btn" id="export" aria-label="Export CSV">⇪</button>`,
  })}
  <nav class="tabs" id="tabs"></nav>
  ${justClosed ? `<div class="banner warn"><div><b>Session saved on this phone.</b> Back up now so it is safe even if the phone is lost${isIos ? ' or iPhone clears website data' : ''}.</div>
    <button class="btn small" id="backup-now">Back up now</button></div>` : ''}
  <main id="body"></main>`;

  $('#backup-now')?.addEventListener('click', async (e) => { await doBackup(); e.target.closest('.banner').remove(); });

  const by = (st) => recs.filter((r) => r.status === st).sort((a, b) => a.studentId.localeCompare(b.studentId));
  const draw = () => {
    const absent = by('absent'), present = by('present'), guests = by('guest');
    $('#tabs').innerHTML = [['absent', `Absent (${absent.length})`], ['present', `Present (${present.length})`], ['guest', `Guests (${guests.length})`]]
      .map(([k, l]) => `<button data-t="${k}" class="${tab === k ? 'on' : ''}">${l}</button>`).join('');
    if (tab === 'absent') {
      const todo = absent.filter((r) => !r.entered).length, done = absent.length - todo;
      $('#body').innerHTML = absent.length ? `<div class="banner ${todo ? 'info' : 'good'}"><div>
          <b>${todo ? `Entry checklist: ${done} of ${absent.length} entered` : `All ${absent.length} absences entered in the university system`}</b>
          <div class="progress"><span style="width:${(100 * done) / absent.length}%"></span></div>
          <div class="s">Copy each ID into the university absence form, then tick it. Long-press a student to change their status.</div></div></div>
        ${absent.map((r) => `<div class="item ${r.entered ? 'done' : ''}" data-id="${r.id}">
          <input type="checkbox" data-tick="${r.id}" ${r.entered ? 'checked' : ''} aria-label="Entered">
          <div class="grow" data-tick-row="${r.id}"><div class="t">${esc(r.name || r.studentId)}</div><div class="s mono">${esc(r.studentId)}</div></div>
          <button class="btn small outline" data-copy="${esc(r.studentId)}">Copy ID</button></div>`).join('')}`
        : '<div class="empty"><p>Everyone was present.</p></div>';
    } else {
      const list = tab === 'present' ? present : guests;
      $('#body').innerHTML = list.length ? list.map((r) => `<div class="item small" data-id="${r.id}"><div class="grow"><div class="t">${esc(r.name || r.studentId)}</div>
        <div class="s">${esc([r.studentId, r.method === 'scan' ? `scanned ${fmtTime(r.recordedAt)}` : r.method === 'manual' ? `by hand${r.note ? `: ${r.note}` : ''}` : ''].filter(Boolean).join(' · '))}</div></div></div>`).join('')
        : `<div class="empty"><p>${tab === 'present' ? 'Nobody was marked present.' : 'No guests. Students scanned who are not on the roster appear here.'}</p></div>`;
    }
  };
  draw();

  $('#tabs').onclick = (e) => { const b = e.target.closest('[data-t]'); if (b) { tab = b.dataset.t; draw(); } };
  $('#body').addEventListener('click', async (e) => {
    const copy = e.target.closest('[data-copy]');
    if (copy) {
      await navigator.clipboard.writeText(copy.dataset.copy).then(() => toast(`${copy.dataset.copy} copied`), () => toast('Copy failed'));
      return;
    }
    const tick = e.target.closest('[data-tick]') || e.target.closest('[data-tick-row]');
    if (tick) {
      const id = tick.dataset.tick || tick.dataset.tickRow;
      const r = recs.find((x) => x.id === id);
      const v = tick.dataset.tick ? tick.checked : !r.entered;
      await db.setEntered(id, v);
      r.entered = v;
      draw();
    }
  });
  let press;
  $('#body').addEventListener('pointerdown', (e) => {
    const row = e.target.closest('[data-id]');
    if (!row || tab === 'guest' || e.target.closest('button,input')) return;
    press = setTimeout(async () => {
      const r = recs.find((x) => x.id === row.dataset.id);
      const to = r.status === 'absent' ? 'present' : 'absent';
      const reason = await askReason(`Mark ${r.name || r.studentId} ${to}?`,
        to === 'present' ? ['Excused', 'Arrived late', 'Forgot ID'] : ['Proxy scan', 'Left early', 'Scanned by mistake']);
      if (reason) { await db.changeStatus(r, to, reason); recs = await db.records(sessionId); draw(); }
    }, 600);
  });
  ['pointerup', 'pointerleave', 'pointercancel'].forEach((ev) => $('#body').addEventListener(ev, () => clearTimeout(press)));

  $('#copyall').onclick = async () => {
    const a = by('absent');
    if (!a.length) return toast('No absences');
    await navigator.clipboard.writeText(a.map((r) => (r.name ? `${r.studentId}\t${r.name}` : r.studentId)).join('\n'))
      .then(() => toast(`${a.length} absent IDs copied`), () => toast('Copy failed'));
  };
  $('#export').onclick = () => saveFile(`${safe(sectionTitle(section))}-${stamp(new Date(session.startedAt))}.csv`,
    new Blob([sessionCsv(section, session, recs)], { type: 'text/csv' }));
}

// ---------------------------------------------------------------- help

function help() {
  app.innerHTML = `${bar('How it works', '', { back: '#/' })}<main class="prose">
  <h3>No internet needed in class</h3><p>Everything is saved on this phone. You only need a connection to open the app the first time and to import class lists.</p>
  ${isIos ? '<h3>iPhone: add to Home Screen</h3><p>In Safari tap Share, then <b>Add to Home Screen</b>, and always open the app from that icon. It then works offline and iPhone keeps its data much more reliably.</p>' : ''}
  <h3>1. Before the term</h3><p>Tap <b>Add class lists</b> and choose the class list files exported from the university system (you can pick many at once). Each file becomes one section; the course code and section come from the file name.</p>
  <h3>2. In class</h3><p>Open the section and tap <b>Take attendance</b>. Scan each ID card: green beep = present, yellow double beep = already scanned, red buzz = not registered in this section (record as guest or ignore). Use <b>Mark by hand</b> for a forgotten card; a reason is saved. Long-press a scanned student to remove them. Compare the count with a quick headcount.</p>
  <h3>3. End of class</h3><p>Tap <b>End session</b>. Everyone not scanned is marked absent and the list appears at once.</p>
  <h3>4. Entering absences</h3><p>In the Absent tab, tap <b>Copy ID</b>, paste it into the university absence form, then tick the student.</p>
  <h3>Back up</h3><p>Use <b>Back up all data</b> often and keep the file in Files, iCloud Drive, Google Drive or WhatsApp. <b>Restore from backup</b> brings everything back on a new phone. The app reminds you when there is data that has not been backed up.</p>
  <p class="muted">Version ${APP_VERSION}</p></main>`;
}

// ---------------------------------------------------------------- start

(async () => {
  try { await navigator.storage?.persist?.(); } catch { /* not supported */ }
  if ('serviceWorker' in navigator && location.protocol !== 'file:') {
    navigator.serviceWorker.register('./sw.js').then((reg) => {
      reg.addEventListener('updatefound', () => {
        const nw = reg.installing;
        nw?.addEventListener('statechange', () => {
          if (nw.state === 'installed' && navigator.serviceWorker.controller) {
            const b = document.createElement('div');
            b.className = 'toast action';
            b.innerHTML = 'A new version is ready. <button class="btn small">Reload</button>';
            b.querySelector('button').onclick = () => location.reload();
            document.body.appendChild(b);
          }
        });
      });
    }).catch(() => {});
  }
  render();
})();
