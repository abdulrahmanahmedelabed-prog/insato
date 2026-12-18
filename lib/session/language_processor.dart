// Meeting-language policy around a segment processor (v1.2):
//
// * several spoken languages selected → [LanguageRestriction]: Whisper
//   detects each segment's language but is restricted to the selected set;
//   a detection outside it, with low confidence, or whose text contradicts
//   the language's script (Latin output for Arabic) is decoded again forced
//   to the preferred language (the previous segments' one, else the
//   primary), then the other selected languages, keeping the best result;
// * "any language" → [LanguageLock]: the language is detected once over the
//   first ~20–30 s of speech (segments concatenated up to Whisper's 30 s
//   window) and locked; only a long (≥ 4 s), confident detection repeated
//   on two consecutive segments switches it;
// * one language → no wrapper (the language is simply forced).
//
// Whisper always runs with task = transcribe (never translate).

import 'dart:async';

import '../core/errors.dart';
import '../core/models.dart';
import '../speech/language_policy.dart';
import '../speech/processing_isolate.dart' show ProcessedSegment;
import 'meeting_session_controller.dart'
    show LanguageAwareProcessor, SegmentProcessor;

ProcessedSegment _withAsr(
  ProcessedSegment base,
  AsrResult asr, {
  String? language,
}) => ProcessedSegment(
  index: base.index,
  startMs: base.startMs,
  endMs: base.endMs,
  asr: AsrResult(
    text: asr.text,
    language: language ?? asr.language,
    confidence: asr.confidence,
    rejection: asr.rejection,
  ),
  embedding: base.embedding,
  embeddingErrorAr: base.embeddingErrorAr,
);

/// Restrict-and-retry processor for several spoken languages.
class RestrictedLanguageProcessor implements SegmentProcessor {
  /// Wraps [inner] (configured without a forced language) for [restriction].
  RestrictedLanguageProcessor(this._inner, this.restriction);

  final LanguageAwareProcessor _inner;

  /// The policy (shared state: the previous segments' language).
  final LanguageRestriction restriction;

  int _pending = 0;

  @override
  int get pendingCount => _pending;

  @override
  Future<ProcessedSegment> process(SpeechSegment segment) async {
    _pending++;
    try {
      final first = await _inner.processWith(segment);
      final duration = segment.durationMs;
      final verdict = restriction.judge(first.asr, durationMs: duration);
      if (verdict.accepted) {
        restriction.accept(verdict.language);
        return _withAsr(first, first.asr, language: verdict.language);
      }
      final candidates = <(String, AsrResult)>[];
      final detected = resolveSegmentLanguage(
        reported: first.asr.language,
        text: first.asr.text,
      );
      for (var i = 0; i < verdict.retry.length; i++) {
        final lang = verdict.retry[i];
        final r = await _inner.processWith(
          segment,
          languageHint: lang,
          embed: false,
        );
        candidates.add((lang, r.asr));
        if (scoreTranscript(r.asr, language: lang, durationMs: duration) >=
            1) {
          break; // The preferred language (or the next) passes the checks.
        }
      }
      // The detection itself competes when it named an allowed language
      // (after the preferred-language candidates: ties go to those).
      if (detected != null && restriction.allowed.contains(detected)) {
        candidates.add((detected, first.asr));
      }
      final best = restriction.pickBest(candidates, durationMs: duration);
      if (best == null) return first;
      restriction.accept(best.score >= 1 ? best.language : null);
      return _withAsr(first, best.result, language: best.language);
    } finally {
      _pending--;
    }
  }

  @override
  Future<void> dispose({bool waitForPending = false}) =>
      _inner.dispose(waitForPending: waitForPending);
}

class _Held {
  _Held(this.segment);
  final SpeechSegment segment;
  final Completer<ProcessedSegment> done = Completer<ProcessedSegment>();
}

/// "Any language" processor: detect once, lock, switch only on repeated
/// confident evidence (see the file comment).
class LockedLanguageProcessor implements SegmentProcessor {
  /// Wraps [inner] (configured without a forced language).
  LockedLanguageProcessor(
    this._inner, {
    LanguageLock? lock,
    this.detectWindowMs = 20000,
    this.maxDetectMs = 30000,
    this.idle = const Duration(seconds: 4),
  }) : lock = lock ?? LanguageLock();

  final LanguageAwareProcessor _inner;

  /// The lock.
  final LanguageLock lock;

  /// Speech collected before the language is detected.
  final int detectWindowMs;

  /// Longest detection sample (Whisper's window).
  final int maxDetectMs;

  /// Detection runs with less speech when no segment arrived for this long
  /// (short meetings, end of a recording).
  final Duration idle;

  final List<_Held> _held = [];
  int _heldMs = 0;
  Timer? _timer;
  Future<void>? _detecting;
  int _pending = 0;
  bool _disposed = false;

  @override
  int get pendingCount => _pending + _held.length;

  @override
  Future<ProcessedSegment> process(SpeechSegment segment) {
    if (_disposed) {
      return Future.error(
        const AsrException('تم إيقاف المعالجة؛ لا يمكن إضافة مقاطع جديدة.'),
      );
    }
    if (lock.isLocked && _detecting == null) return _run(segment);
    final h = _Held(segment);
    _held.add(h);
    _heldMs += segment.durationMs;
    if (_detecting == null) {
      if (_heldMs >= detectWindowMs) {
        _startDetection();
      } else {
        _timer?.cancel();
        _timer = Timer(idle, _startDetection);
      }
    }
    return h.done.future;
  }

  void _startDetection() {
    _timer?.cancel();
    _timer = null;
    if (_detecting != null || _held.isEmpty) return;
    _detecting = _detect().whenComplete(() => _detecting = null);
  }

  Future<void> _detect() async {
    final sample = concatenateForDetection(
      [for (final h in _held) h.segment],
      maxMs: maxDetectMs,
    );
    try {
      final r = await _inner.processWith(sample, embed: false);
      lock.lockFrom(reported: r.asr.language, text: r.asr.text);
    } catch (_) {
      lock.lockFrom();
    }
    final held = List.of(_held);
    _held.clear();
    _heldMs = 0;
    for (final h in held) {
      h.done.complete(_run(h.segment));
    }
  }

  Future<ProcessedSegment> _run(SpeechSegment segment) async {
    _pending++;
    try {
      if (!lock.detectsOn(segment.durationMs)) {
        return await _inner.processWith(segment, languageHint: lock.locked);
      }
      final auto = await _inner.processWith(segment);
      final decision = lock.observe(
        durationMs: segment.durationMs,
        reported: auto.asr.language,
        text: auto.asr.text,
        confidence: auto.asr.confidence,
      );
      if (decision != LockDecision.redecode) {
        return _withAsr(
          auto,
          auto.asr,
          language: resolveSegmentLanguage(
            reported: auto.asr.language,
            text: auto.asr.text,
          ),
        );
      }
      final locked = lock.locked;
      final again = await _inner.processWith(
        segment,
        languageHint: locked,
        embed: false,
      );
      lock.confirmLocked(again.asr.text);
      return _withAsr(auto, again.asr);
    } finally {
      _pending--;
    }
  }

  @override
  Future<void> dispose({bool waitForPending = false}) async {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    if (_held.isNotEmpty) {
      if (waitForPending) {
        _startDetection();
        await _detecting;
      } else {
        for (final h in _held) {
          h.done.completeError(const AsrException('تم إيقاف المعالجة.'));
        }
        _held.clear();
      }
    }
    await _inner.dispose(waitForPending: waitForPending);
  }
}

/// Wraps [inner] with the language policy of [languages] (ordered; empty =
/// any language): none for one language, [RestrictedLanguageProcessor] for
/// several, [LockedLanguageProcessor] for any.
SegmentProcessor applyLanguagePolicy(
  LanguageAwareProcessor inner,
  List<String> languages,
) {
  if (languages.length == 1) return inner;
  if (languages.isEmpty) return LockedLanguageProcessor(inner);
  return RestrictedLanguageProcessor(inner, LanguageRestriction(languages));
}
