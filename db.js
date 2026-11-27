// Local storage in IndexedDB. Everything works with no network.

const DB_NAME = 'offline-attendance';
const VERSION = 1;

let _db;

function req(r) {
  return new Promise((resolve, reject) => {
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
  });
}
function done(tx) {
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error);
    tx.onabort = () => reject(tx.error || new Error('Transaction aborted'));
  });
}

export async function openDb() {
  if (_db) return _db;
  _db = await new Promise((resolve, reject) => {
    const r = indexedDB.open(DB_NAME, VERSION);
    r.onupgradeneeded = () => {
      const db = r.result;
      db.createObjectStore('sections', { keyPath: 'id', autoIncrement: true });
      const en = db.createObjectStore('enrollments', { keyPath: ['sectionId', 'studentId'] });
      en.createIndex('section', 'sectionId');
      const se = db.createObjectStore('sessions', { keyPath: 'id' });
      se.createIndex('section', 'sectionId');
      const re = db.createObjectStore('records', { keyPath: 'id' });
      re.createIndex('session', 'sessionId');
      re.createIndex('sessionStudent', ['sessionId', 'studentId'], { unique: true });
      db.createObjectStore('audit', { keyPath: 'id', autoIncrement: true });
      db.createObjectStore('meta');
    };
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
  });
  return _db;
}

const uuid = () =>
  crypto.randomUUID
    ? crypto.randomUUID()
    : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
        const r = (Math.random() * 16) | 0;
        return (c === 'x' ? r : (r & 3) | 8).toString(16);
      });

async function tx(stores, mode, fn) {
  const db = await openDb();
  const t = db.transaction(stores, mode);
  const result = await fn(t);
  await done(t);
  return result;
}

function audit(t, sessionId, studentId, action, detail = '') {
  t.objectStore('audit').add({ at: new Date().toISOString(), sessionId, studentId, action, detail });
}

function markDirty(t) {
  t.objectStore('meta').put(new Date().toISOString(), 'dirtySince');
}

// ---------------------------------------------------------------- meta

export async function getMeta(key) {
  return tx(['meta'], 'readonly', (t) => req(t.objectStore('meta').get(key)));
}
export async function setMeta(key, value) {
  return tx(['meta'], 'readwrite', (t) => { t.objectStore('meta').put(value, key); });
}

// ---------------------------------------------------------------- sections

export async function createSection(section, rows) {
  return tx(['sections', 'enrollments', 'meta'], 'readwrite', async (t) => {
    const id = await req(t.objectStore('sections').add({ ...section, createdAt: new Date().toISOString() }));
    const en = t.objectStore('enrollments');
    for (const r of rows) en.put({ sectionId: id, studentId: r.studentId, name: r.name, nameEn: r.nameEn ?? '' });
    markDirty(t);
    return id;
  });
}

export async function updateSection(section) {
  return tx(['sections', 'meta'], 'readwrite', (t) => { t.objectStore('sections').put(section); markDirty(t); });
}

export async function findSection(code, group, kind) {
  const all = await tx(['sections'], 'readonly', (t) => req(t.objectStore('sections').getAll()));
  return all.find((s) => s.courseCode === code && s.group === group && s.kind === kind) ?? null;
}

export async function getSection(id) {
  return tx(['sections'], 'readonly', (t) => req(t.objectStore('sections').get(id)));
}

export async function deleteSection(id) {
  return tx(['sections', 'enrollments', 'sessions', 'records', 'meta'], 'readwrite', async (t) => {
    t.objectStore('sections').delete(id);
    const enKeys = await req(t.objectStore('enrollments').index('section').getAllKeys(id));
    for (const k of enKeys) t.objectStore('enrollments').delete(k);
    const sessions = await req(t.objectStore('sessions').index('section').getAll(id));
    for (const s of sessions) {
      t.objectStore('sessions').delete(s.id);
      const rk = await req(t.objectStore('records').index('session').getAllKeys(s.id));
      for (const k of rk) t.objectStore('records').delete(k);
    }
    markDirty(t);
  });
}

export async function sectionSummaries() {
  return tx(['sections', 'enrollments', 'sessions'], 'readonly', async (t) => {
    const sections = await req(t.objectStore('sections').getAll());
    const out = [];
    for (const s of sections) {
      const rosterSize = await req(t.objectStore('enrollments').index('section').count(s.id));
      const sessions = await req(t.objectStore('sessions').index('section').getAll(s.id));
      const last = sessions.reduce((m, x) => (x.startedAt > m ? x.startedAt : m), '');
      out.push({ section: s, rosterSize, sessionCount: sessions.length, lastSession: last || null, hasOpen: sessions.some((x) => x.status === 'open') });
    }
    const key = (x) => `${x.section.courseCode}|${x.section.courseName}|${x.section.kind}|${x.section.group}`;
    return out.sort((a, b) => key(a).localeCompare(key(b)));
  });
}

// ---------------------------------------------------------------- roster

export async function roster(sectionId) {
  const rows = await tx(['enrollments'], 'readonly', (t) => req(t.objectStore('enrollments').index('section').getAll(sectionId)));
  return rows.sort((a, b) => a.name.localeCompare(b.name) || a.studentId.localeCompare(b.studentId));
}

export async function replaceRoster(sectionId, rows) {
  return tx(['enrollments', 'audit', 'meta'], 'readwrite', async (t) => {
    const store = t.objectStore('enrollments');
    const oldKeys = await req(store.index('section').getAllKeys(sectionId));
    const old = new Set(oldKeys.map((k) => k[1]));
    const fresh = new Set(rows.map((r) => r.studentId));
    for (const k of oldKeys) store.delete(k);
    for (const r of rows) store.put({ sectionId, studentId: r.studentId, name: r.name, nameEn: r.nameEn ?? '' });
    const added = [...fresh].filter((x) => !old.has(x)).length;
    const removed = [...old].filter((x) => !fresh.has(x)).length;
    audit(t, null, null, 'roster_replaced', `section ${sectionId}: ${added} added, ${removed} removed`);
    markDirty(t);
    return { added, removed };
  });
}

// ---------------------------------------------------------------- sessions

export async function sessions(sectionId) {
  const all = await tx(['sessions'], 'readonly', (t) => req(t.objectStore('sessions').index('section').getAll(sectionId)));
  return all.sort((a, b) => b.startedAt.localeCompare(a.startedAt));
}

export async function getSession(id) {
  return tx(['sessions'], 'readonly', (t) => req(t.objectStore('sessions').get(id)));
}

export async function startSession(sectionId) {
  return tx(['sessions', 'meta'], 'readwrite', async (t) => {
    const existing = (await req(t.objectStore('sessions').index('section').getAll(sectionId))).find((s) => s.status === 'open');
    if (existing) return existing;
    const s = { id: uuid(), sectionId, startedAt: new Date().toISOString(), endedAt: null, status: 'open', note: '' };
    t.objectStore('sessions').add(s);
    markDirty(t);
    return s;
  });
}

export async function deleteSession(id) {
  return tx(['sessions', 'records', 'meta'], 'readwrite', async (t) => {
    t.objectStore('sessions').delete(id);
    const keys = await req(t.objectStore('records').index('session').getAllKeys(id));
    for (const k of keys) t.objectStore('records').delete(k);
    markDirty(t);
  });
}

export async function records(sessionId) {
  return tx(['records'], 'readonly', (t) => req(t.objectStore('records').index('session').getAll(sessionId)));
}

export async function recordsForSection(sectionId) {
  return tx(['sessions', 'records'], 'readonly', async (t) => {
    const ss = await req(t.objectStore('sessions').index('section').getAll(sectionId));
    const map = new Map();
    for (const s of ss) map.set(s.id, await req(t.objectStore('records').index('session').getAll(s.id)));
    return map;
  });
}

/** Adds a present or guest mark. Returns 'marked' | 'already' | 'closed'. */
export async function mark(sessionId, student, { status = 'present', method = 'scan', note = '' } = {}) {
  return tx(['sessions', 'records', 'audit', 'meta'], 'readwrite', async (t) => {
    const s = await req(t.objectStore('sessions').get(sessionId));
    if (!s || s.status !== 'open') return 'closed';
    const existing = await req(t.objectStore('records').index('sessionStudent').get([sessionId, student.studentId]));
    if (existing) return 'already';
    t.objectStore('records').add({
      id: uuid(), sessionId, studentId: student.studentId, name: student.name ?? '', status, method,
      recordedAt: new Date().toISOString(), note, entered: false,
    });
    if (method === 'manual' || status === 'guest') audit(t, sessionId, student.studentId, status === 'guest' ? 'guest_added' : 'manual_present', note);
    markDirty(t);
    return 'marked';
  });
}

export async function undoMark(sessionId, studentId, reason) {
  return tx(['records', 'audit', 'meta'], 'readwrite', async (t) => {
    const r = await req(t.objectStore('records').index('sessionStudent').get([sessionId, studentId]));
    if (r && r.status !== 'absent') t.objectStore('records').delete(r.id);
    audit(t, sessionId, studentId, 'mark_removed', reason);
    markDirty(t);
  });
}

/** Ends the session: every registered student without a mark becomes absent. */
export async function closeSession(sessionId) {
  return tx(['sessions', 'enrollments', 'records', 'meta'], 'readwrite', async (t) => {
    const s = await req(t.objectStore('sessions').get(sessionId));
    if (s.status === 'closed') return s;
    const now = new Date().toISOString();
    const roster = await req(t.objectStore('enrollments').index('section').getAll(s.sectionId));
    const marked = new Set((await req(t.objectStore('records').index('session').getAll(sessionId))).map((r) => r.studentId));
    for (const e of roster) {
      if (marked.has(e.studentId)) continue;
      t.objectStore('records').add({
        id: uuid(), sessionId, studentId: e.studentId, name: e.name, status: 'absent', method: 'auto',
        recordedAt: now, note: '', entered: false,
      });
    }
    const closed = { ...s, endedAt: now, status: 'closed' };
    t.objectStore('sessions').put(closed);
    markDirty(t);
    return closed;
  });
}

export async function setEntered(recordId, entered) {
  return tx(['records', 'meta'], 'readwrite', async (t) => {
    const r = await req(t.objectStore('records').get(recordId));
    t.objectStore('records').put({ ...r, entered });
    markDirty(t);
  });
}

export async function changeStatus(record, to, reason) {
  return tx(['records', 'audit', 'meta'], 'readwrite', async (t) => {
    t.objectStore('records').put({ ...record, status: to, method: 'manual', note: reason, entered: false });
    audit(t, record.sessionId, record.studentId, 'status_changed', `${record.status} -> ${to}: ${reason}`);
    markDirty(t);
  });
}

// ---------------------------------------------------------------- backup

const STORES = ['sections', 'enrollments', 'sessions', 'records', 'audit'];

export async function exportBackup() {
  const data = await tx(STORES, 'readonly', async (t) => {
    const out = {};
    for (const s of STORES) out[s] = await req(t.objectStore(s).getAll());
    return out;
  });
  await setMeta('lastBackupAt', new Date().toISOString());
  await setMeta('dirtySince', null);
  return JSON.stringify({ format: 'offline-attendance-web-backup', version: 1, exportedAt: new Date().toISOString(), ...data });
}

export async function importBackup(json) {
  const data = JSON.parse(json);
  if (data?.format !== 'offline-attendance-web-backup') throw new Error('This is not a backup from the web app.');
  await tx([...STORES, 'meta'], 'readwrite', async (t) => {
    for (const s of STORES) t.objectStore(s).clear();
    for (const s of STORES) for (const row of data[s] ?? []) t.objectStore(s).put(row);
    t.objectStore('meta').put(new Date().toISOString(), 'lastBackupAt');
    t.objectStore('meta').put(null, 'dirtySince');
  });
}

export async function counts() {
  return tx(STORES, 'readonly', async (t) => {
    const out = {};
    for (const s of STORES) out[s] = await req(t.objectStore(s).count());
    return out;
  });
}
