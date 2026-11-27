import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

// A small, tolerant .xlsx reader.
//
// The university system exports class lists with a .NET library that writes
// namespace-prefixed XML (<x:row>), absolute part paths (/xl/worksheets/sheet.xml)
// and a non-standard sheet file name. General-purpose Excel packages reject
// those files, so this reader follows the workbook relationships instead of
// assuming file names, and matches elements by local name.

class XlsxSheet {
  final String name;
  final List<List<String>> rows;
  const XlsxSheet(this.name, this.rows);
}

class XlsxReadException implements Exception {
  final String message;
  XlsxReadException(this.message);
  @override
  String toString() => message;
}

/// Reads the first worksheet that has data.
XlsxSheet readFirstXlsxSheet(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw XlsxReadException('This file is not a valid Excel (.xlsx) file.');
  }

  String? text(String path) {
    final p = path.startsWith('/') ? path.substring(1) : path;
    final f =
        zip.findFile(p) ??
        zip.files
            .where((f) => f.name.toLowerCase() == p.toLowerCase())
            .firstOrNull;
    if (f == null) return null;
    final content = f.content as List<int>;
    var s = utf8.decode(content, allowMalformed: true);
    if (s.startsWith('﻿')) s = s.substring(1);
    return s;
  }

  Iterable<XmlElement> byLocal(XmlNode n, String local) =>
      n.descendants.whereType<XmlElement>().where((e) => e.name.local == local);

  String? attr(XmlElement e, String local) {
    for (final a in e.attributes) {
      if (a.name.local == local) return a.value;
    }
    return null;
  }

  String resolve(String base, String target) {
    if (target.startsWith('/')) return target.substring(1);
    final dir = base.contains('/')
        ? base.substring(0, base.lastIndexOf('/'))
        : '';
    final parts = [
      ...dir.split('/').where((s) => s.isNotEmpty),
      ...target.split('/'),
    ];
    final out = <String>[];
    for (final p in parts) {
      if (p == '..') {
        if (out.isNotEmpty) out.removeLast();
      } else if (p != '.') {
        out.add(p);
      }
    }
    return out.join('/');
  }

  // Locate the workbook from the package relationships.
  var workbookPath = 'xl/workbook.xml';
  final rootRels = text('_rels/.rels');
  if (rootRels != null) {
    for (final r in byLocal(XmlDocument.parse(rootRels), 'Relationship')) {
      if ((attr(r, 'Type') ?? '').endsWith('/officeDocument')) {
        workbookPath = resolve('', attr(r, 'Target') ?? workbookPath);
      }
    }
  }
  final wbXml = text(workbookPath);
  if (wbXml == null) throw XlsxReadException('The Excel file has no workbook.');
  final wb = XmlDocument.parse(wbXml);

  final relsPath = resolve(
    workbookPath,
    '_rels/${workbookPath.split('/').last}.rels',
  );
  final rels = <String, String>{};
  String? sharedPath;
  final relsXml = text(relsPath);
  if (relsXml != null) {
    for (final r in byLocal(XmlDocument.parse(relsXml), 'Relationship')) {
      final target = resolve(workbookPath, attr(r, 'Target') ?? '');
      rels[attr(r, 'Id') ?? ''] = target;
      if ((attr(r, 'Type') ?? '').endsWith('/sharedStrings')) {
        sharedPath = target;
      }
    }
  }

  final shared = <String>[];
  final ssXml = text(sharedPath ?? 'xl/sharedStrings.xml');
  if (ssXml != null) {
    for (final si in byLocal(XmlDocument.parse(ssXml), 'si')) {
      // Rich text has several <t> runs; phonetic hints (<rPh>) are skipped.
      final buf = StringBuffer();
      for (final t in byLocal(si, 't')) {
        if (t.parentElement?.name.local == 'rPh' ||
            t.ancestors.whereType<XmlElement>().any(
              (a) => a.name.local == 'rPh',
            )) {
          continue;
        }
        buf.write(t.innerText);
      }
      shared.add(buf.toString());
    }
  }

  final sheets = byLocal(wb, 'sheet').toList();
  if (sheets.isEmpty) throw XlsxReadException('The Excel file has no sheets.');

  for (final sh in sheets) {
    final rid = attr(sh, 'id');
    final path =
        rels[rid] ?? 'xl/worksheets/sheet${sheets.indexOf(sh) + 1}.xml';
    final xml = text(path);
    if (xml == null) continue;
    final rows = _readSheet(XmlDocument.parse(xml), shared);
    if (rows.any((r) => r.any((c) => c.trim().isNotEmpty))) {
      return XlsxSheet(attr(sh, 'name') ?? '', rows);
    }
  }
  return XlsxSheet(attr(sheets.first, 'name') ?? '', const []);
}

int _colIndex(String ref) {
  var n = 0;
  for (final c in ref.codeUnits) {
    if (c >= 65 && c <= 90) {
      n = n * 26 + (c - 64);
    } else if (c >= 97 && c <= 122) {
      n = n * 26 + (c - 96);
    } else {
      break;
    }
  }
  return n - 1;
}

String _number(String v) {
  final d = double.tryParse(v);
  if (d == null) return v;
  if (d == d.roundToDouble() && d.abs() < 1e15) return d.toInt().toString();
  return v;
}

List<List<String>> _readSheet(XmlDocument doc, List<String> shared) {
  final out = <List<String>>[];
  for (final row in doc.descendants.whereType<XmlElement>().where(
    (e) => e.name.local == 'row',
  )) {
    final cells = <String>[];
    var next = 0;
    for (final c in row.childElements.where((e) => e.name.local == 'c')) {
      String? ref, type;
      for (final a in c.attributes) {
        if (a.name.local == 'r') ref = a.value;
        if (a.name.local == 't') type = a.value;
      }
      final col = ref != null ? _colIndex(ref) : next;
      next = col + 1;
      String value = '';
      final v = c.childElements
          .where((e) => e.name.local == 'v')
          .firstOrNull
          ?.innerText;
      switch (type) {
        case 's':
          final i = int.tryParse(v ?? '');
          value = (i != null && i >= 0 && i < shared.length) ? shared[i] : '';
        case 'inlineStr':
          value = c.descendants
              .whereType<XmlElement>()
              .where((e) => e.name.local == 't')
              .map((e) => e.innerText)
              .join();
        case 'str' || 'e':
          value = v ?? '';
        case 'b':
          value = v == '1' ? 'TRUE' : 'FALSE';
        default:
          value = v == null ? '' : _number(v);
      }
      while (cells.length < col) {
        cells.add('');
      }
      if (col < cells.length) {
        cells[col] = value;
      } else {
        cells.add(value);
      }
    }
    out.add(cells);
  }
  return out;
}
