// Pure logic shared by the web app and its tests: ID cleaning, roster
// matching, class-list parsing and CSV export. Mirrors the Android app.

/** Cleans an ID from a spreadsheet cell or a QR code. */
export function normalizeId(raw) {
  let s = String(raw ?? '').trim();
  s = s.replace(/[​-‏‪-‮⁦-⁩﻿]/g, '');
  s = s.replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660));
  s = s.replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0));
  s = s.replace(/\s+/g, '');
  if (/^\d+\.0+$/.test(s)) s = s.slice(0, s.indexOf('.'));
  return s.toUpperCase();
}

const allDigits = (s) => /^\d+$/.test(s);
const stripZeros = (s) => s.replace(/^0+/, '') || '0';

/** Fast roster lookup that tolerates lost leading zeros and QR codes with extra text. */
export class RosterIndex {
  constructor(ids) {
    this.exact = new Map();
    this.numeric = new Map();
    for (const id of ids) {
      const n = normalizeId(id);
      if (!n) continue;
      this.exact.set(n, id);
      if (allDigits(n)) this.numeric.set(stripZeros(n), id);
    }
  }
  lookup(n) {
    if (this.exact.has(n)) return this.exact.get(n);
    if (allDigits(n)) return this.numeric.get(stripZeros(n)) ?? null;
    return null;
  }
  match(raw) {
    const n = normalizeId(raw);
    if (!n) return null;
    const direct = this.lookup(n);
    if (direct) return direct;
    const tokens = String(raw)
      .split(/[^0-9A-Za-z٠-٩۰-۹]+/)
      .map(normalizeId)
      .filter((t) => t.length >= 3)
      .sort((a, b) => b.length - a.length);
    for (const t of tokens) {
      const hit = this.lookup(t);
      if (hit) return hit;
    }
    return null;
  }
}

/** Best guess at the ID inside an unregistered code. */
export function bestGuessId(raw) {
  const n = normalizeId(raw);
  if (/^[0-9A-Z-]{3,20}$/.test(n)) return n;
  const digits = String(raw).match(/\d{4,}/g);
  if (digits) return digits.reduce((a, b) => (a.length >= b.length ? a : b));
  return n.slice(0, 40);
}

export class RosterFormatError extends Error {}

const ID_WORDS = [
  'student id', 'studentid', 'student_id', 'id', 'student no', 'student number',
  'code', 'student code', 'academic id', 'university id', 'reg no', 'registration',
  'seat', 'رقم', 'الرقم', 'كود', 'الكود', 'رقم الطالب', 'كود الطالب', 'الرقم الجامعي', 'رقم القيد',
];
const NAME_WORDS = ['name', 'student name', 'full name', 'arabic name', 'الاسم', 'اسم', 'اسم الطالب'];
const EN_NAME_WORDS = [
  'english name', 'name (english)', 'name in english', 'name_en', 'en name',
  'الاسم بالانجليزية', 'الاسم باللغة الانجليزية', 'الاسم بالإنجليزية',
];

function scoreHeader(cell, words) {
  const c = String(cell ?? '').trim().toLowerCase();
  if (!c) return 0;
  if (words.includes(c)) return 3;
  for (const w of words) if (w.length > 2 && c.includes(w)) return 2;
  return 0;
}

const looksLikeId = (s) => {
  const n = normalizeId(s);
  return /^[0-9A-Z-]{3,20}$/.test(n) && /\d/.test(n);
};
const hasArabic = (s) => /[؀-ۿ]/.test(s);
const squash = (s) => s.replace(/\s+/g, ' ').trim();

/** Finds ID / name / English-name columns and returns the students. */
export function parseRosterTable(table) {
  const rows = table
    .map((r) => r.map((c) => (c == null ? '' : String(c))))
    .filter((r) => r.some((c) => c.trim() !== ''));
  if (!rows.length) throw new RosterFormatError('The file is empty.');

  let headerRow = null, idCol = null, nameCol = null, enCol = null;
  for (let r = 0; r < rows.length && r < 10; r++) {
    let bestId = 0, bestName = 0, iCol = null, nCol = null;
    rows[r].forEach((cell, c) => {
      const si = scoreHeader(cell, ID_WORDS);
      const sn = scoreHeader(cell, NAME_WORDS);
      if (si > bestId && si >= sn) { bestId = si; iCol = c; }
      if (sn > bestName && sn > si) { bestName = sn; nCol = c; }
    });
    if (iCol != null) { headerRow = r; idCol = iCol; nameCol = nCol; break; }
  }

  if (headerRow != null) {
    rows[headerRow].forEach((cell, c) => {
      if (enCol == null && c !== idCol && scoreHeader(cell, EN_NAME_WORDS) > 0) {
        enCol = c;
        if (nameCol === c) nameCol = null;
      }
    });
    if (nameCol == null) {
      rows[headerRow].forEach((cell, c) => {
        if (nameCol == null && c !== idCol && c !== enCol && scoreHeader(cell, NAME_WORDS) > 0) nameCol = c;
      });
    }
  }

  const data = rows.slice(headerRow == null ? 0 : headerRow + 1);
  const width = Math.max(...data.map((r) => r.length), 0);

  if (idCol == null) {
    let best = -1;
    for (let c = 0; c < width; c++) {
      const n = data.filter((r) => looksLikeId(r[c] ?? '')).length;
      if (n > best) { best = n; idCol = c; }
    }
    if (idCol == null || best <= 0) {
      throw new RosterFormatError('Could not find a student ID column. Put the IDs in a column titled "Code" or "Student ID".');
    }
  }
  if (nameCol == null) {
    let bestLen = 0;
    for (let c = 0; c < width; c++) {
      if (c === idCol || c === enCol) continue;
      const vals = data.map((r) => (r[c] ?? '').trim()).filter(Boolean);
      if (!vals.length) continue;
      if (vals.filter((v) => !looksLikeId(v)).length < vals.length / 2) continue;
      const avg = vals.reduce((s, v) => s + v.length, 0) / vals.length;
      if (avg > bestLen) { bestLen = avg; nameCol = c; }
    }
  }

  const seen = new Set();
  const out = [];
  let skipped = 0, duplicates = 0;
  for (const r of data) {
    const id = normalizeId(r[idCol] ?? '');
    if (!id || !looksLikeId(id)) { skipped++; continue; }
    if (seen.has(id)) { duplicates++; continue; }
    seen.add(id);
    let name = nameCol != null ? squash(r[nameCol] ?? '') : '';
    let nameEn = enCol != null ? squash(r[enCol] ?? '') : '';
    if (nameEn === name || hasArabic(nameEn)) nameEn = '';
    if (!name && nameEn) { name = nameEn; nameEn = ''; }
    out.push({ studentId: id, name, nameEn });
  }
  if (!out.length) throw new RosterFormatError('No student IDs were found in the file.');

  const label = (c) =>
    headerRow != null && (rows[headerRow][c] ?? '').trim() ? `"${rows[headerRow][c].trim()}"` : `column ${c + 1}`;
  return {
    rows: out,
    skipped,
    duplicates,
    columnsUsed:
      `IDs from ${label(idCol)}` +
      (nameCol != null ? `, names from ${label(nameCol)}` : ', no name column found') +
      (enCol != null ? `, English names from ${label(enCol)}` : ''),
  };
}

/** "64713-7950021.xlsx" (sheet "64713") -> { code: "64713", group: "7950021" }. */
export function suggestFromNames(fileName, sheetName = '') {
  let stem = fileName.includes('.') ? fileName.slice(0, fileName.lastIndexOf('.')) : fileName;
  stem = stem.replace(/\s*\(\d+\)\s*$/, '').trim();
  const parts = stem.split(/[-_ ]+/).filter(Boolean);
  let code = parts[0] ?? '';
  let group = parts.slice(1).join('-');
  const sheet = (sheetName ?? '').trim();
  if (sheet && !/^(sheet|ورقة)\s*\d*$/i.test(sheet) && (!code || !/^\d+$/.test(code))) {
    if (sheet !== code && !group) group = code;
    code = sheet;
  }
  return { code, group };
}

/** Cell value from SheetJS (raw) to text, keeping whole numbers whole. */
export function cellText(v) {
  if (v == null) return '';
  if (typeof v === 'number') return Number.isInteger(v) && Math.abs(v) < 1e15 ? String(v) : String(v);
  if (v instanceof Date) return v.toISOString();
  return String(v);
}

// ---------------------------------------------------------------- export

const pad = (n) => String(n).padStart(2, '0');
export const fmtYmd = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
export const fmtHm = (d) => `${pad(d.getHours())}:${pad(d.getMinutes())}`;

function csvCell(v) {
  const s = v == null ? '' : String(v);
  return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}
export const toCsv = (rows) => '﻿' + rows.map((r) => r.map(csvCell).join(',')).join('\r\n') + '\r\n';

export function sessionCsv(section, session, records) {
  const order = { present: 0, absent: 1, guest: 2 };
  const sorted = [...records].sort((a, b) => order[a.status] - order[b.status] || a.studentId.localeCompare(b.studentId));
  const start = new Date(session.startedAt);
  return toCsv([
    ['Course', 'Section', 'Date', 'Student ID', 'Name', 'Status', 'Method', 'Time', 'Entered in university system', 'Note'],
    ...sorted.map((r) => [
      sectionTitle(section), sectionSubtitle(section), fmtYmd(start), r.studentId, r.name, r.status, r.method,
      r.status === 'absent' ? '' : fmtHm(new Date(r.recordedAt)),
      r.status === 'absent' ? (r.entered ? 'yes' : 'no') : '', r.note ?? '',
    ]),
  ]);
}

/** Rows for the class-list layout: Code, names, one numbered column per session, absences. */
export function classListRows(roster, sessions, recordsBySession) {
  const closed = sessions.filter((s) => s.status === 'closed').sort((a, b) => a.startedAt.localeCompare(b.startedAt));
  const look = closed.map((s) => new Map((recordsBySession.get(s.id) ?? []).map((r) => [r.studentId, r.status])));
  const header = ['Code', 'Student Name', 'English Name', ...closed.map((_, i) => i + 1), 'Absences'];
  const body = roster.map((e) => {
    let abs = 0;
    const cells = look.map((m) => {
      const st = m.get(e.studentId);
      if (st === 'present') return 'P';
      if (st === 'absent') { abs++; return 'A'; }
      return '';
    });
    return [e.studentId, e.name, e.nameEn ?? '', ...cells, abs];
  });
  const key = [['No.', 'Date', 'Start', 'Present', 'Absent'], ...closed.map((s, i) => {
    const st = [...look[i].values()];
    const d = new Date(s.startedAt);
    return [i + 1, fmtYmd(d), fmtHm(d), st.filter((x) => x === 'present').length, st.filter((x) => x === 'absent').length];
  })];
  return { sheet: [header, ...body], key };
}

export function sectionTitle(s) {
  const parts = [s.courseCode, s.courseName].filter(Boolean);
  return parts.length ? parts.join(' · ') : 'Untitled course';
}
export function sectionSubtitle(s) {
  return [s.kind, s.group].filter(Boolean).join(' · ');
}

/** Absence totals per student across closed sessions. */
export function totals(roster, sessions, recordsBySession) {
  const closed = sessions.filter((s) => s.status === 'closed');
  const abs = new Map(), seen = new Map();
  for (const s of closed) {
    for (const r of recordsBySession.get(s.id) ?? []) {
      if (r.status === 'absent' || r.status === 'present') seen.set(r.studentId, (seen.get(r.studentId) ?? 0) + 1);
      if (r.status === 'absent') abs.set(r.studentId, (abs.get(r.studentId) ?? 0) + 1);
    }
  }
  return roster
    .map((e) => ({ ...e, absences: abs.get(e.studentId) ?? 0, sessions: seen.get(e.studentId) ?? 0 }))
    .sort((a, b) => b.absences - a.absences || a.name.localeCompare(b.name));
}
