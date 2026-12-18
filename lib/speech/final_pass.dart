// Two-pass transcription (v1.2): the fast on-device draft is shown live,
// and a more accurate free cloud engine (Gemini, or Groq Whisper) replaces
// it batch by batch. After Stop the remaining batches are finished before
// the minutes are written.
//
// * [BatchTranscriber]: transcribes several speech segments at once (Gemini
//   sends ~45–120 s of concatenated speech per request; Groq is wrapped
//   segment by segment by [AsrBatchTranscriber]).
// * [FinalTranscriptionPass]: collects stored draft segments with their
//   audio, cuts them into windows ([planFinalPassWindows]), runs the
//   windows one at a time through a chain of transcribers (a used-up free
//   quota or a missing key moves to the next one for the rest of the run;
//   other failures only for that window) and hands each final result to a
//   sink (the database while recording, the in-memory transcript while
//   re-transcribing). A segment no engine could transcribe keeps its draft.

import 'dart:async';
import 'dart:math' as math;

import '../core/errors.dart';
import '../core/interfaces.dart';
import '../core/models.dart';
import 'cloud_asr_engine.dart' show CloudAsrQuotaExhaustedException;

/// Transcribes several speech segments in one go.
abstract class BatchTranscriber {
  /// Engine name for diagnostics.
  String get name;

  /// Longest audio (ms, sum of the segments) of one batch.
  int get maxBatchMs;

  /// Transcribes [segments] (chronological). Returns one result per
  /// segment, in order; null where the engine returned nothing usable for
  /// that segment (its draft is kept).
  ///
  /// Throws [CloudAsrQuotaExhaustedException] when the free quota is used
  /// up, [MissingApiKeyException] for a missing / invalid key and
  /// [AsrException] for other failures.
  Future<List<AsrResult?>> transcribeBatch(List<SpeechSegment> segments);

  /// Releases resources.
  Future<void> dispose();
}

/// [BatchTranscriber] over a per-segment [AsrEngine] (Groq Whisper): the
/// segments are transcribed one after the other; a failure of one segment
/// keeps its draft, a used-up quota or a key problem fails the batch.
class AsrBatchTranscriber implements BatchTranscriber {
  /// Wraps [engine]; [languageHint] is passed with every segment.
  AsrBatchTranscriber(this.engine, {this.languageHint});

  /// The wrapped engine.
  final AsrEngine engine;

  /// Language forced for every segment (null = detected).
  final String? languageHint;

  @override
  String get name => engine.name;

  @override
  int get maxBatchMs => 60000;

  @override
  Future<List<AsrResult?>> transcribeBatch(
    List<SpeechSegment> segments,
  ) async {
    final out = <AsrResult?>[];
    for (final s in segments) {
      try {
        out.add(await engine.transcribe(s, languageHint: languageHint));
      } on CloudAsrQuotaExhaustedException {
        rethrow;
      } on MissingApiKeyException {
        rethrow;
      } on InsatoException {
        out.add(null);
      }
    }
    return out;
  }

  @override
  Future<void> dispose() => engine.dispose();
}

/// Splits segments of durations [durationsMs] (chronological) into windows
/// of consecutive segments: a window closes once it holds at least
/// [targetMs] of speech, and never exceeds [maxMs] (a single longer segment
/// gets a window of its own) or [maxSegments] segments. Returns the window
/// sizes (segment counts), covering every segment.
List<int> planFinalPassWindows(
  List<int> durationsMs, {
  int targetMs = 60000,
  int maxMs = 110000,
  int maxSegments = 40,
}) {
  final out = <int>[];
  var count = 0;
  var ms = 0;
  for (final d0 in durationsMs) {
    final d = math.max(0, d0);
    if (count > 0 && (ms + d > maxMs || count >= maxSegments)) {
      out.add(count);
      count = 0;
      ms = 0;
    }
    count++;
    ms += d;
    if (ms >= targetMs) {
      out.add(count);
      count = 0;
      ms = 0;
    }
  }
  if (count > 0) out.add(count);
  return out;
}

/// Receives the final result of a stored segment.
typedef FinalTextSink = Future<void> Function(String segmentId, AsrResult r);

/// Summary of a [FinalTranscriptionPass].
class FinalPassReport {
  /// Creates a report.
  const FinalPassReport({
    required this.finalized,
    required this.keptDraft,
    required this.engines,
  });

  /// Segments whose final text was stored.
  final int finalized;

  /// Segments that kept their draft (no engine could transcribe them).
  final int keptDraft;

  /// Names of the engines that produced final text.
  final Set<String> engines;
}

class _Item {
  _Item(this.id, this.audio);
  final String id;
  final SpeechSegment audio;
}

/// The second pass of two-pass transcription (see the file comment).
class FinalTranscriptionPass {
  /// Creates a pass over the transcriber chain [transcribers] (first =
  /// preferred). [onNotice] receives Arabic notices (an engine was
  /// abandoned); [onChanged] fires whenever [pendingIds] changes.
  FinalTranscriptionPass({
    required List<BatchTranscriber> transcribers,
    required this.sink,
    this.targetBatchMs = 60000,
    this.maxBatchMs = 110000,
    this.maxBatchSegments = 40,
    this.onNotice,
    this.onChanged,
  }) : _chain = List.of(transcribers);

  final List<BatchTranscriber> _chain;

  /// Where final results go.
  final FinalTextSink sink;

  /// Speech collected before a window is sent while recording.
  final int targetBatchMs;

  /// Upper bound of a window.
  final int maxBatchMs;

  /// Upper bound of segments per window.
  final int maxBatchSegments;

  /// Arabic notices.
  final void Function(String noticeAr)? onNotice;

  /// Change listener.
  final void Function()? onChanged;

  final List<_Item> _queued = [];
  final Set<String> _pending = {};
  final Set<String> _usedEngines = {};
  Future<void> _tail = Future<void>.value();
  int _active = 0;
  int _finalized = 0;
  int _keptDraft = 0;
  bool _aborted = false;
  final Set<String> _noticed = {};

  /// Ids of segments still showing their draft (queued or in flight).
  Set<String> get pendingIds => Set.unmodifiable(_pending);

  /// True while transcribers remain.
  bool get hasEngine => _active < _chain.length;

  /// Queues the stored segment [segmentId] with its [audio]. A window is
  /// sent once [targetBatchMs] of speech is queued.
  void add(String segmentId, SpeechSegment audio) {
    if (_aborted) return;
    _queued.add(_Item(segmentId, audio));
    _pending.add(segmentId);
    onChanged?.call();
    final ms = _queued.fold<int>(0, (a, i) => a + i.audio.durationMs);
    if (ms >= _limitTarget) _flush(all: false);
  }

  int get _limitTarget => math.min(targetBatchMs, _limitMax);

  int get _limitMax {
    if (!hasEngine) return maxBatchMs;
    return math.min(maxBatchMs, _chain[_active].maxBatchMs);
  }

  void _flush({required bool all}) {
    if (_queued.isEmpty) return;
    final sizes = planFinalPassWindows(
      [for (final i in _queued) i.audio.durationMs],
      targetMs: _limitTarget,
      maxMs: _limitMax,
      maxSegments: maxBatchSegments,
    );
    var taken = 0;
    for (var w = 0; w < sizes.length; w++) {
      final isLast = w == sizes.length - 1;
      if (isLast && !all) {
        final ms = _queued
            .skip(taken)
            .take(sizes[w])
            .fold<int>(0, (a, i) => a + i.audio.durationMs);
        if (ms < _limitTarget) break; // Keep collecting.
      }
      final window = _queued.sublist(taken, taken + sizes[w]);
      taken += sizes[w];
      _tail = _tail.then((_) => _run(window));
    }
    _queued.removeRange(0, taken);
  }

  Future<void> _run(List<_Item> window) async {
    if (_aborted) return;
    List<AsrResult?>? results;
    String? engine;
    while (results == null && hasEngine && !_aborted) {
      final t = _chain[_active];
      try {
        results = await t.transcribeBatch([for (final i in window) i.audio]);
        engine = t.name;
      } on CloudAsrQuotaExhaustedException catch (e) {
        _abandon(t, e.messageAr);
      } on MissingApiKeyException catch (e) {
        _abandon(t, e.messageAr);
      } catch (e) {
        // Transient failure: try the next engine for this window only.
        final next = _active + 1;
        if (next >= _chain.length) break;
        try {
          results = await _chain[next].transcribeBatch([
            for (final i in window) i.audio,
          ]);
          engine = _chain[next].name;
        } catch (_) {
          break;
        }
      }
    }
    for (var k = 0; k < window.length; k++) {
      final item = window[k];
      final r = results != null && k < results.length ? results[k] : null;
      if (r != null && !_aborted) {
        try {
          await sink(item.id, r);
          _finalized++;
          if (engine != null) _usedEngines.add(engine);
        } catch (_) {
          _keptDraft++;
        }
      } else {
        _keptDraft++;
      }
      _pending.remove(item.id);
    }
    onChanged?.call();
  }

  void _abandon(BatchTranscriber t, String reasonAr) {
    if (_chain[_active] != t) return;
    _active++;
    final next = hasEngine ? _chain[_active].name : null;
    final key = t.name;
    if (_noticed.add(key)) {
      onNotice?.call(
        next == null
            ? '$reasonAr أُبقيت مسودة التفريغ على الجهاز لما تبقّى.'
            : '$reasonAr يُكمل إنصاتو التفريغ النهائي عبر محرك بديل.',
      );
    }
  }

  /// Sends everything queued and waits for every window. [onProgress]
  /// receives `(done, total)` segments.
  Future<FinalPassReport> finish({
    void Function(int done, int total)? onProgress,
  }) async {
    final total = _pending.length + _finalized + _keptDraft;
    _flush(all: true);
    void report() => onProgress?.call(_finalized + _keptDraft, total);
    report();
    while (true) {
      final t = _tail;
      final timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        report();
      });
      try {
        await t;
      } finally {
        timer.cancel();
      }
      if (identical(t, _tail)) break;
    }
    report();
    return FinalPassReport(
      finalized: _finalized,
      keptDraft: _keptDraft,
      engines: Set.unmodifiable(_usedEngines),
    );
  }

  /// Stops sending (queued segments keep their drafts).
  void abort() {
    _aborted = true;
    _queued.clear();
    _pending.clear();
    onChanged?.call();
  }

  /// Releases the transcribers.
  Future<void> dispose() async {
    for (final t in _chain) {
      try {
        await t.dispose();
      } catch (_) {
        // Best effort.
      }
    }
  }
}
