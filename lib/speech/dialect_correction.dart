// Dialect-aware post-correction (optional; Settings «تصحيح أخطاء التفريغ
// باللهجة», off by default and never used by on-device-only users): after
// transcription, low-confidence or suspicious segments are sent — with a
// few neighbouring segments as context — to the free cloud engine the user
// already accepted (Gemini, else Groq), asking ONLY to fix obvious
// recognition errors in the same dialect: no rewriting, no MSA, no
// translation. The answer is per-segment JSON with a `changed` flag; every
// change is validated ([validateCorrections]) and the original text and
// kind are kept so the user can undo the correction.
//
// The selection, windowing, prompt and validation are pure Dart
// (unit-tested); [DialectCorrector] applies them to a meeting.

import 'dart:convert';
import 'dart:math' as math;

import '../core/models.dart';
import '../data/repositories.dart'
    show SegmentRepository, kAsrCorrectionUndoKeyPrefix;
import '../data/database.dart';
import '../minutes/json_repair.dart';
import 'arabic_dialects.dart';
import 'language_policy.dart';

/// Asks a cloud model for a JSON answer under [schema].
typedef CorrectionLlm =
    Future<String> Function(
      String system,
      String user,
      Map<String, dynamic> schema,
    );

/// True when [s] deserves a second look: low recogniser confidence, an
/// unintelligible segment with a guess, Latin-only text in an Arabic
/// meeting, or very little text for a long stretch of speech.
bool isSuspiciousSegment(TranscriptSegment s, {String primaryLanguage = 'ar'}) {
  final text = s.text.trim();
  if (text.isEmpty) return false; // Nothing to correct (re-transcribe it).
  if (s.isUnintelligible) return true;
  final conf = s.asrConfidence;
  if (conf != null && conf < 0.6) return true;
  if (isForeignScriptOutput(text: text, decodingLanguage: primaryLanguage)) {
    return true;
  }
  final seconds = (s.endMs - s.startMs) / 1000;
  if (seconds >= 3 && text.length / seconds < 1.5) return true;
  return false;
}

/// A context window: segment positions (into the meeting's list) sent
/// together; [targets] are the ones to correct.
class CorrectionWindow {
  /// Creates a window.
  const CorrectionWindow(this.positions, this.targets);

  /// Positions in the meeting's segment list, ascending.
  final List<int> positions;

  /// Subset of [positions] to correct.
  final Set<int> targets;
}

/// Groups [suspicious] positions (ascending) of a list of [count] segments
/// into windows with [context] neighbours on each side; overlapping
/// windows merge, each holds at most [maxSegments] positions.
List<CorrectionWindow> planCorrectionWindows(
  List<int> suspicious,
  int count, {
  int context = 3,
  int maxSegments = 30,
}) {
  final out = <CorrectionWindow>[];
  List<int>? cur;
  Set<int>? targets;
  for (final p in suspicious) {
    if (p < 0 || p >= count) continue;
    final lo = math.max(0, p - context);
    final hi = math.min(count - 1, p + context);
    if (cur != null && lo <= cur.last + 1 && hi - cur.first < maxSegments) {
      for (var i = cur.last + 1; i <= hi; i++) {
        cur.add(i);
      }
      targets!.add(p);
      continue;
    }
    if (cur != null) out.add(CorrectionWindow(cur, targets!));
    cur = [for (var i = lo; i <= hi; i++) i];
    targets = {p};
  }
  if (cur != null) out.add(CorrectionWindow(cur, targets!));
  return out;
}

/// System instruction of a correction request.
String buildCorrectionSystem({
  required ArabicDialect dialect,
  List<String> languages = const ['ar'],
}) {
  final dialectLine = dialect.isConcrete && dialect != ArabicDialect.msa
      ? 'The speakers use ${dialect.code} Arabic (${dialect.labelAr}); '
            'markers: ${kDialectMarkers[dialect]}.'
      : 'The speakers may use any Arabic dialect (or Standard Arabic).';
  return [
    ('You proofread an automatic speech-recognition transcript of a '
        'conversation. Some lines contain obvious recognition errors '
        '(misheard words, split or merged words, wrong letters).'),
    ('Fix ONLY obvious recognition errors in the lines marked TARGET, using '
        'the neighbouring lines as context. Keep everything else exactly as '
        'it is.'),
    ('Rules: write in the SAME dialect as spoken — never convert to Modern '
        'Standard Arabic, never translate, never paraphrase, summarise, add '
        'or remove content, never change correct dialect words (e.g. مش، '
        'بدّي، عايز، أبغى، شنو، واش، برشا) and keep code-switched English / '
        'French words. If a line is fine or you are not sure, return it '
        'unchanged with "changed": false.'),
    dialectLine,
    ('Spoken languages: ${languages.isEmpty ? 'any' : languages.join(', ')}.'),
    ('Return JSON {"segments": [{"id": <number>, "text": <string>, '
        '"changed": <bool>}]} with one entry per TARGET line.'),
  ].join('\n');
}

/// User text of a correction request: one line per segment of the window,
/// `[id] TARGET: text` or `[id] context: text`.
String buildCorrectionUser(List<(int, String, bool)> lines) {
  final b = StringBuffer('Transcript excerpt:\n');
  for (final (id, text, target) in lines) {
    b.writeln('[$id] ${target ? 'TARGET' : 'context'}: $text');
  }
  return b.toString();
}

/// JSON schema of a correction answer.
Map<String, dynamic> correctionSchema() => {
  'type': 'object',
  'properties': {
    'segments': {
      'type': 'array',
      'items': {
        'type': 'object',
        'properties': {
          'id': {'type': 'integer'},
          'text': {'type': 'string'},
          'changed': {'type': 'boolean'},
        },
        'required': ['id', 'text', 'changed'],
        'additionalProperties': false,
      },
    },
  },
  'required': ['segments'],
  'additionalProperties': false,
};

Set<String> _tokens(String s) => s
    .replaceAll(RegExp(r'[\p{P}\p{S}]', unicode: true), ' ')
    .split(RegExp(r'\s+'))
    .where((w) => w.isNotEmpty)
    .toSet();

/// Validates a correction answer for [targets] (id → original text).
/// Returns id → corrected text for accepted changes only:
///
/// * the id must be a target, at most once; `changed` must be true and the
///   text must really differ (whitespace ignored);
/// * the new text is not empty, not far shorter / longer than the original
///   (length ratio 0.5–1.8 for originals of 8+ characters: a rewrite, not
///   a fix), and keeps at least a third of the original words for
///   originals of 4+ words;
/// * Arabic-script originals stay Arabic-script (no translation or
///   transliteration).
///
/// A malformed answer yields no changes.
Map<int, String> validateCorrections(String answer, Map<int, String> targets) {
  final j = decodeJsonObjectTolerant(answer);
  final list = j?['segments'];
  if (list is! List) return const {};
  final out = <int, String>{};
  final seen = <int>{};
  for (final e in list) {
    if (e is! Map) continue;
    final id = e['id'];
    if (id is! num) continue;
    final i = id.toInt();
    if (!targets.containsKey(i) || !seen.add(i)) continue;
    if (e['changed'] != true) continue;
    final raw = e['text'];
    if (raw is! String) continue;
    final fixed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    final orig = targets[i]!.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (fixed.isEmpty || fixed == orig) continue;
    if (orig.length >= 8) {
      final ratio = fixed.length / orig.length;
      if (ratio < 0.5 || ratio > 1.8) continue;
    }
    final ot = _tokens(orig);
    if (ot.length >= 4) {
      final kept = ot.intersection(_tokens(fixed)).length;
      if (kept * 3 < ot.length) continue;
    }
    if (dominantScript(orig) == TextScript.arabic &&
        dominantScript(fixed) != TextScript.arabic) {
      continue;
    }
    out[i] = fixed;
  }
  return out;
}

/// Summary of a correction run.
class CorrectionReport {
  /// Creates a report.
  const CorrectionReport({required this.checked, required this.changed});

  /// Segments sent for checking.
  final int checked;

  /// Segments corrected.
  final int changed;
}

/// Runs the post-correction of a meeting and its undo.
class DialectCorrector {
  /// Creates the corrector.
  DialectCorrector({
    required this.db,
    required this.segments,
    required this.llm,
    this.dialect = ArabicDialect.auto,
    this.languages = const ['ar'],
  });

  /// Database (undo data lives in the settings table).
  final AppDatabase db;

  /// Segment store.
  final SegmentRepository segments;

  /// The cloud model.
  final CorrectionLlm llm;

  /// Dialect of the meeting.
  final ArabicDialect dialect;

  /// Spoken languages.
  final List<String> languages;

  static String _key(String meetingId) =>
      '$kAsrCorrectionUndoKeyPrefix$meetingId';

  /// Corrects [meetingId]'s suspicious segments. A failing window is
  /// skipped (the text stays as it was). [onProgress] receives
  /// `(done, total)` windows.
  Future<CorrectionReport> run(
    String meetingId, {
    void Function(int done, int total)? onProgress,
  }) async {
    final segs = await segments.getForMeeting(meetingId);
    final primary = languages.isEmpty ? 'ar' : languages.first;
    final suspicious = [
      for (var i = 0; i < segs.length; i++)
        if (isSuspiciousSegment(segs[i], primaryLanguage: primary)) i,
    ];
    final windows = planCorrectionWindows(suspicious, segs.length);
    final system = buildCorrectionSystem(dialect: dialect, languages: languages);
    final undo = await _loadUndo(meetingId);
    var changed = 0;
    for (var w = 0; w < windows.length; w++) {
      onProgress?.call(w, windows.length);
      final win = windows[w];
      final lines = [
        for (final p in win.positions)
          (p, segs[p].text.trim(), win.targets.contains(p)),
      ];
      try {
        final answer = await llm(
          system,
          buildCorrectionUser(lines),
          correctionSchema(),
        );
        final fixes = validateCorrections(answer, {
          for (final p in win.targets) p: segs[p].text,
        });
        for (final e in fixes.entries) {
          final s = segs[e.key];
          undo.putIfAbsent(s.id, () => {'t': s.text, 'k': s.kind.wire});
          await segments.applyTranscription(
            s.id,
            text: e.value,
            kind: SegmentKind.speech,
            language: s.language,
            asrConfidence: s.asrConfidence,
          );
          changed++;
        }
      } catch (_) {
        // A failed window keeps its text; the others still run.
      }
    }
    onProgress?.call(windows.length, windows.length);
    if (changed > 0) await _saveUndo(meetingId, undo);
    return CorrectionReport(checked: suspicious.length, changed: changed);
  }

  /// True when [meetingId] has corrections that can be undone.
  Future<bool> canUndo(String meetingId) async =>
      (await _loadUndo(meetingId)).isNotEmpty;

  /// Restores the original texts of [meetingId]'s corrections (segments
  /// edited by the user since are restored too). Returns the number of
  /// segments restored.
  Future<int> undo(String meetingId) async {
    final undo = await _loadUndo(meetingId);
    var n = 0;
    for (final e in undo.entries) {
      final s = await segments.get(e.key);
      if (s == null) continue;
      final t = e.value['t'];
      final k = SegmentKind.values.firstWhere(
        (x) => x.wire == e.value['k'],
        orElse: () => s.kind,
      );
      if (t is! String) continue;
      await segments.applyTranscription(
        s.id,
        text: t,
        kind: k,
        language: s.language,
        asrConfidence: s.asrConfidence,
      );
      n++;
    }
    await (db.delete(db.settings)..where((r) => r.key.equals(_key(meetingId))))
        .go();
    return n;
  }

  Future<Map<String, Map<String, Object?>>> _loadUndo(String meetingId) async {
    final row = await (db.select(db.settings)
          ..where((r) => r.key.equals(_key(meetingId))))
        .getSingleOrNull();
    if (row == null) return {};
    try {
      final v = jsonDecode(row.value);
      if (v is! Map) return {};
      return {
        for (final e in v.entries)
          if (e.key is String && e.value is Map)
            e.key as String: (e.value as Map).cast<String, Object?>(),
      };
    } on FormatException {
      return {};
    }
  }

  Future<void> _saveUndo(
    String meetingId,
    Map<String, Map<String, Object?>> undo,
  ) => db
      .into(db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: _key(meetingId), value: jsonEncode(undo)),
      );
}
