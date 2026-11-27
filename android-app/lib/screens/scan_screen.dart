import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../src/app_state.dart';
import '../src/db.dart';
import '../src/models.dart';
import '../src/student_id.dart';
import 'session_screen.dart';

enum _Kind { ok, duplicate, unknown, info }

class _Feedback {
  final _Kind kind;
  final String title;
  final String subtitle;
  const _Feedback(this.kind, this.title, this.subtitle);
}

class _Recent {
  final String studentId;
  final String name;
  final DateTime at;
  final bool guest;
  final bool manual;
  const _Recent(
    this.studentId,
    this.name,
    this.at, {
    this.guest = false,
    this.manual = false,
  });
}

/// Scanning screen. Works with no network: the roster is already on the
/// phone and every scan is saved to the local database straight away, so
/// closing the app or a dead battery loses nothing.
class ScanScreen extends StatefulWidget {
  final Section section;
  final String sessionId;
  const ScanScreen({super.key, required this.section, required this.sessionId});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 400,
    formats: const [
      BarcodeFormat.qrCode,
      BarcodeFormat.dataMatrix,
      BarcodeFormat.code128,
      BarcodeFormat.code39,
    ],
  );
  final _ok = AudioPlayer();
  final _dup = AudioPlayer();
  final _bad = AudioPlayer();

  late AppDatabase _db;
  List<Enrollment> _roster = [];
  Map<String, Enrollment> _byId = {};
  RosterIndex _index = RosterIndex(const []);
  final Set<String> _present = {};
  final List<_Recent> _recent = [];
  int _guests = 0;
  bool _loaded = false;
  bool _busy = false;
  bool _soundOn = true;

  // The camera keeps seeing the same card for a moment; ignore repeats of the
  // same code within this window instead of reporting a duplicate each frame.
  String? _lastRaw;
  DateTime _lastRawAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const _repeatWindow = Duration(milliseconds: 2500);

  _Feedback _feedback = const _Feedback(
    _Kind.info,
    'Ready to scan',
    'Hold each student ID card up to the camera',
  );
  Timer? _feedbackTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _db = AppScope.of(context);
      _load();
    }
  }

  Future<void> _load() async {
    for (final (p, f) in [
      (_ok, 'sounds/ok.wav'),
      (_dup, 'sounds/dup.wav'),
      (_bad, 'sounds/bad.wav'),
    ]) {
      await p.setPlayerMode(PlayerMode.lowLatency);
      await p.setReleaseMode(ReleaseMode.stop);
      await p.setSource(AssetSource(f));
    }
    final roster = await _db.roster(widget.section.id!);
    final records = await _db.records(widget.sessionId);
    if (!mounted) return;
    setState(() {
      _roster = roster;
      _byId = {for (final e in roster) e.studentId: e};
      _index = RosterIndex(roster.map((e) => e.studentId));
      for (final r in records) {
        if (r.status == RecordStatus.present) _present.add(r.studentId);
        if (r.status == RecordStatus.guest) _guests++;
      }
      final sorted = [...records]
        ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
      _recent.addAll(
        sorted
            .take(30)
            .map(
              (r) => _Recent(
                r.studentId,
                r.name,
                r.recordedAt,
                guest: r.status == RecordStatus.guest,
                manual: r.method == RecordMethod.manual,
              ),
            ),
      );
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    _controller.dispose();
    _ok.dispose();
    _dup.dispose();
    _bad.dispose();
    super.dispose();
  }

  void _show(_Feedback f) {
    _feedbackTimer?.cancel();
    setState(() => _feedback = f);
    _feedbackTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(
          () => _feedback = const _Feedback(
            _Kind.info,
            'Ready to scan',
            'Hold each student ID card up to the camera',
          ),
        );
      }
    });
  }

  Future<void> _play(AudioPlayer p) async {
    if (!_soundOn) return;
    try {
      await p.stop();
      await p.resume();
    } catch (_) {
      /* sound is a nice-to-have */
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (!_loaded || _busy) return;
    for (final b in capture.barcodes) {
      final raw = b.rawValue;
      if (raw == null || raw.trim().isEmpty) continue;
      final now = DateTime.now();
      if (raw == _lastRaw && now.difference(_lastRawAt) < _repeatWindow) {
        _lastRawAt = now;
        continue;
      }
      _lastRaw = raw;
      _lastRawAt = now;
      _handleCode(raw);
      break; // one card at a time
    }
  }

  Future<void> _handleCode(String raw, {bool typed = false}) async {
    final id = _index.match(raw);
    if (id == null) {
      await _unknown(raw);
      return;
    }
    final student = _byId[id]!;
    if (_present.contains(id)) {
      HapticFeedback.mediumImpact();
      _play(_dup);
      _show(
        _Feedback(
          _Kind.duplicate,
          'Already scanned',
          '${student.name}  ·  $id',
        ),
      );
      return;
    }
    final res = await _db.markPresent(
      widget.sessionId,
      student,
      method: typed ? RecordMethod.manual : RecordMethod.scan,
      note: typed ? 'ID typed by TA' : '',
    );
    if (!mounted) return;
    if (res == MarkResult.sessionClosed) {
      _show(
        const _Feedback(
          _Kind.unknown,
          'Session is closed',
          'Start a new session to scan.',
        ),
      );
      return;
    }
    HapticFeedback.lightImpact();
    _play(_ok);
    setState(() {
      _present.add(id);
      _recent.insert(
        0,
        _Recent(id, student.name, DateTime.now(), manual: typed),
      );
    });
    _show(
      _Feedback(
        _Kind.ok,
        student.displayName,
        [id, if (student.nameEn.isNotEmpty) student.nameEn].join('  ·  '),
      ),
    );
  }

  Future<void> _unknown(String raw) async {
    HapticFeedback.heavyImpact();
    _play(_bad);
    final guess = bestGuessId(raw);
    _show(_Feedback(_Kind.unknown, 'Not registered in this section', guess));
    _busy = true;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Not on the roster',
                style: Theme.of(c).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text('Code read: $guess'),
              const SizedBox(height: 4),
              const Text(
                'This student is not registered in this section. '
                'They may be from another group, or the card may not be a student ID.',
              ),
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: () => Navigator.pop(c, 'guest'),
                child: const Text('Record as guest'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.pop(c, 'ignore'),
                child: const Text('Ignore'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == 'guest') {
      final r = await _db.addGuest(
        widget.sessionId,
        guess,
        note: 'Scanned: $raw',
      );
      if (r == MarkResult.marked && mounted) {
        setState(() {
          _guests++;
          _recent.insert(0, _Recent(guess, '', DateTime.now(), guest: true));
        });
      }
    }
    // Don't immediately re-trigger on the same card still in front of the camera.
    _lastRawAt = DateTime.now();
    _busy = false;
  }

  Future<void> _typeId() async {
    _busy = true;
    final ctrl = TextEditingController();
    final id = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Type a student ID'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            hintText: 'For a damaged or unreadable card',
          ),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, ctrl.text),
            child: const Text('Mark present'),
          ),
        ],
      ),
    );
    _busy = false;
    if (id != null && id.trim().isNotEmpty) await _handleCode(id, typed: true);
  }

  Future<void> _pickFromList() async {
    _busy = true;
    final remaining = _roster
        .where((e) => !_present.contains(e.studentId))
        .toList();
    final picked = await showModalBottomSheet<Enrollment>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => _RosterPicker(students: remaining),
    );
    if (picked != null && mounted) {
      final reason = await askReason(
        context,
        'Why mark ${picked.name.isEmpty ? picked.studentId : picked.name} by hand?',
        quick: const ['Forgot ID', 'Damaged card', 'Camera problem'],
      );
      if (reason != null) {
        final r = await _db.markPresent(
          widget.sessionId,
          picked,
          method: RecordMethod.manual,
          note: reason,
        );
        if (r == MarkResult.marked && mounted) {
          setState(() {
            _present.add(picked.studentId);
            _recent.insert(
              0,
              _Recent(
                picked.studentId,
                picked.name,
                DateTime.now(),
                manual: true,
              ),
            );
          });
          _show(
            _Feedback(
              _Kind.ok,
              picked.name.isEmpty ? picked.studentId : picked.name,
              'Marked by hand: $reason',
            ),
          );
        }
      }
    }
    _busy = false;
  }

  Future<void> _undo(_Recent r) async {
    _busy = true;
    final reason = await askReason(
      context,
      'Remove ${r.name.isEmpty ? r.studentId : r.name}?',
      quick: const ['Scanned by mistake', 'Left early', 'Proxy scan'],
    );
    if (reason != null) {
      await _db.undoMark(widget.sessionId, r.studentId, reason);
      if (mounted) {
        setState(() {
          _recent.remove(r);
          if (r.guest) {
            _guests--;
          } else {
            _present.remove(r.studentId);
          }
        });
      }
    }
    _busy = false;
  }

  Future<void> _end() async {
    final absent = _roster.length - _present.length;
    final ok = await confirm(
      context,
      'End this session?',
      '${_present.length} present, $absent will be marked absent. '
          'No more scans can be added after this.',
      ok: 'End session',
    );
    if (!ok || !mounted) return;
    await _db.closeSession(widget.sessionId);
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) =>
            SessionScreen(section: widget.section, sessionId: widget.sessionId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg, icon) = switch (_feedback.kind) {
      _Kind.ok => (const Color(0xFF1B8A3A), Colors.white, Icons.check_circle),
      _Kind.duplicate => (const Color(0xFFE0A800), Colors.black, Icons.repeat),
      _Kind.unknown => (const Color(0xFFC62828), Colors.white, Icons.error),
      _Kind.info => (
        scheme.surfaceContainerHighest,
        scheme.onSurface,
        Icons.qr_code_scanner,
      ),
    };
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.section.title, overflow: TextOverflow.ellipsis),
            Text(
              'Session open · scans save offline',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _soundOn ? 'Mute' : 'Sound on',
            icon: Icon(_soundOn ? Icons.volume_up : Icons.volume_off),
            onPressed: () => setState(() => _soundOn = !_soundOn),
          ),
          IconButton(
            tooltip: 'Torch',
            icon: const Icon(Icons.flashlight_on_outlined),
            onPressed: () => _controller.toggleTorch(),
          ),
          IconButton(
            tooltip: 'Switch camera',
            icon: const Icon(Icons.cameraswitch_outlined),
            onPressed: () => _controller.switchCamera(),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            flex: 5,
            child: Stack(
              fit: StackFit.expand,
              children: [
                MobileScanner(
                  controller: _controller,
                  onDetect: _onDetect,
                  errorBuilder: (context, error) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        error.errorCode ==
                                MobileScannerErrorCode.permissionDenied
                            ? 'Camera permission is needed to scan IDs. Allow it in the phone settings, '
                                  'or mark students by hand below.'
                            : 'Camera problem: ${error.errorCode.name}. You can still type IDs or pick from the list.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ),
                Center(
                  child: Container(
                    width: 240,
                    height: 240,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white70, width: 3),
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ],
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            color: bg,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(icon, color: fg, size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _feedback.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: fg,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        _feedback.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: fg),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${_present.length} / ${_roster.length}',
                      style: TextStyle(
                        color: fg,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      _guests > 0 ? 'present · $_guests guests' : 'present',
                      style: TextStyle(color: fg),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: _recent.isEmpty
                ? const Center(
                    child: Text(
                      'Scanned students appear here. Long-press one to remove it.',
                    ),
                  )
                : ListView.builder(
                    itemCount: _recent.length,
                    itemBuilder: (context, i) {
                      final r = _recent[i];
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          r.guest
                              ? Icons.person_outline
                              : (r.manual ? Icons.edit_note : Icons.check),
                          color: r.guest ? scheme.error : scheme.primary,
                        ),
                        title: Text(r.name.isEmpty ? r.studentId : r.name),
                        subtitle: Text(
                          [
                            r.studentId,
                            if (r.guest) 'guest',
                            if (r.manual) 'by hand',
                          ].join(' · '),
                        ),
                        trailing: Text(fmtTime(r.at)),
                        onLongPress: () => _undo(r),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Row(
                children: [
                  IconButton.outlined(
                    tooltip: 'Type an ID',
                    onPressed: _typeId,
                    icon: const Icon(Icons.keyboard),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickFromList,
                      icon: const Icon(Icons.how_to_reg_outlined),
                      label: const Text('Mark by hand'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _loaded ? _end : null,
                      icon: const Icon(Icons.stop_circle_outlined),
                      label: const Text('End session'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RosterPicker extends StatefulWidget {
  final List<Enrollment> students;
  const _RosterPicker({required this.students});

  @override
  State<_RosterPicker> createState() => _RosterPickerState();
}

class _RosterPickerState extends State<_RosterPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final list = widget.students
        .where((e) => q.isEmpty || e.matches(q))
        .toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.75,
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              8 + MediaQuery.of(context).viewInsets.bottom * 0,
            ),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search not-yet-present students',
              ),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? const Center(child: Text('No matching students'))
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (context, i) => ListTile(
                      title: Text(
                        list[i].name.isEmpty ? list[i].studentId : list[i].name,
                      ),
                      subtitle: Text(
                        [
                          list[i].studentId,
                          if (list[i].nameEn.isNotEmpty) list[i].nameEn,
                        ].join(' · '),
                      ),
                      onTap: () => Navigator.pop(context, list[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
