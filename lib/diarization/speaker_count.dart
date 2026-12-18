// Per-meeting speaker-count estimation and adaptive offline refinement.
//
// Why: with one fixed similarity threshold every voice of a recording made
// through one loudspeaker (a video played aloud) or one far-field room
// microphone ends up above the threshold and the whole meeting becomes
// «متحدث 1». The structure of the meeting itself tells where the cut is:
//
// 1. Short segments say little about a voice. Consecutive short segments of
//    the same live speaker / call side are merged into runs of at least
//    [SpeakerModelCalibration.minEmbedMs] (duration-weighted mean of their
//    embeddings ≈ embedding of the joined audio) before clustering.
// 2. [estimateSpeakerClustering] builds the full average-linkage dendrogram
//    of the long items and scores every cut from 2 to [maxSpeakers]
//    clusters with the (duration-weighted) silhouette. A clear best cut
//    gives the threshold, clamped to the model's bounds; a user hint
//    ("number of speakers") picks the cut directly; no clear structure
//    falls back to the model's calibrated threshold (one speaker stays one).
// 3. [blendedVoiceprints] finds saved voiceprints that match two or more
//    clearly different voices of this meeting: a voiceprint learned from a
//    meeting that had been collapsed into one speaker is the average of
//    several people and would otherwise swallow everybody again. Such
//    voiceprints may still name one cluster when the user named them, but
//    never merge clusters; unnamed ones are ignored for this meeting (and the
//    caller forgets them).
// 4. [refineSpeakersAdaptive] runs [refineSpeakers] with that threshold and
//    those voiceprint rules and expands the merged runs back to segments.
//
// Pure Dart (no Flutter imports): runs in the refinement isolate and tests.

import 'dart:math' as math;
import 'dart:typed_data';

import '../core/models.dart';
import 'channel_cue.dart';
import 'clustering.dart';
import 'speaker_calibration.dart';
import 'vector_math.dart';

/// Minimum silhouette for a cut to count as real speaker structure.
const double kMinSpeakerSilhouette = 0.12;

/// Largest number of items in the estimation dendrogram (longest kept).
const int kMaxEstimationItems = 320;

/// How [SpeakerClusteringEstimate.threshold] was chosen.
enum SpeakerCountSource {
  /// Too few long items: the model's calibrated threshold.
  tooFewItems,

  /// The silhouette found a clear number of speakers.
  silhouette,

  /// No clear structure: one speaker, or the calibrated threshold.
  noStructure,

  /// The user (or a cloud cross-check) gave the number of speakers.
  hint,
}

/// Result of [estimateSpeakerClustering].
class SpeakerClusteringEstimate {
  /// Creates an estimate.
  const SpeakerClusteringEstimate({
    required this.threshold,
    required this.speakers,
    required this.silhouette,
    required this.source,
    this.labels = const [],
  });

  /// Average-linkage threshold for [refineSpeakers].
  final double threshold;

  /// Estimated number of speakers (null when unknown).
  final int? speakers;

  /// Silhouette of the chosen cut (0 when none).
  final double silhouette;

  /// How the threshold was chosen.
  final SpeakerCountSource source;

  /// Cluster label per input vector at the chosen cut (empty when no cut
  /// was computed).
  final List<int> labels;
}

/// One merge of [averageLinkageDendrogram]: clusters `a` and `b` (indices of
/// the current roots) merged at similarity [similarity].
typedef DendrogramMerge = ({int a, int b, double similarity});

/// Full weighted average-linkage (UPGMA) dendrogram of L2-normalised
/// [vectors]: `n − 1` merges in order (similarities non-increasing).
List<DendrogramMerge> averageLinkageDendrogram(
  List<Float32List> vectors, {
  List<double>? weights,
}) {
  final n = vectors.length;
  final w = [for (var i = 0; i < n; i++) weights?[i] ?? 1.0];
  final sim = List.generate(n, (_) => Float64List(n));
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      final s = cosine(vectors[i], vectors[j]);
      sim[i][j] = s;
      sim[j][i] = s;
    }
  }
  final alive = List<bool>.filled(n, true);
  final merges = <DendrogramMerge>[];
  for (var step = 0; step < n - 1; step++) {
    var bi = -1, bj = -1;
    var best = double.negativeInfinity;
    for (var i = 0; i < n; i++) {
      if (!alive[i]) continue;
      final row = sim[i];
      for (var j = i + 1; j < n; j++) {
        if (alive[j] && row[j] > best) {
          best = row[j];
          bi = i;
          bj = j;
        }
      }
    }
    if (bi < 0) break;
    merges.add((a: bi, b: bj, similarity: best));
    final wa = w[bi], wb = w[bj];
    for (var k = 0; k < n; k++) {
      if (!alive[k] || k == bi || k == bj) continue;
      final s = (wa * sim[bi][k] + wb * sim[bj][k]) / (wa + wb);
      sim[bi][k] = s;
      sim[k][bi] = s;
    }
    w[bi] = wa + wb;
    alive[bj] = false;
  }
  return merges;
}

/// Labels (0.. in order of first appearance) after applying the first
/// `n − k` merges of [merges] to `n` items.
List<int> cutDendrogram(int n, List<DendrogramMerge> merges, int k) {
  final parent = List<int>.generate(n, (i) => i);
  int root(int i) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  final steps = math.max(0, math.min(merges.length, n - k));
  for (var s = 0; s < steps; s++) {
    final m = merges[s];
    final ra = root(m.a), rb = root(m.b);
    if (ra != rb) parent[rb] = ra;
  }
  final ids = <int, int>{};
  return [for (var i = 0; i < n; i++) ids.putIfAbsent(root(i), () => ids.length)];
}

/// Duration-weighted mean silhouette of [labels] with cosine distance.
/// Items alone in their cluster score 0; one cluster scores 0.
double weightedSilhouette(
  List<Float32List> vectors,
  List<int> labels, {
  List<double>? weights,
}) {
  final n = vectors.length;
  final k = labels.isEmpty ? 0 : labels.reduce(math.max) + 1;
  if (n < 2 || k < 2) return 0;
  final w = [for (var i = 0; i < n; i++) weights?[i] ?? 1.0];
  var total = 0.0, wsum = 0.0;
  for (var i = 0; i < n; i++) {
    final dist = Float64List(k);
    final mass = Float64List(k);
    for (var j = 0; j < n; j++) {
      if (j == i) continue;
      dist[labels[j]] += w[j] * (1 - cosine(vectors[i], vectors[j]));
      mass[labels[j]] += w[j];
    }
    final own = labels[i];
    double s;
    if (mass[own] <= 0) {
      s = 0;
    } else {
      final a = dist[own] / mass[own];
      var b = double.infinity;
      for (var c = 0; c < k; c++) {
        if (c == own || mass[c] <= 0) continue;
        b = math.min(b, dist[c] / mass[c]);
      }
      s = !b.isFinite || math.max(a, b) <= 0 ? 0 : (b - a) / math.max(a, b);
    }
    total += w[i] * s;
    wsum += w[i];
  }
  return wsum <= 0 ? 0 : total / wsum;
}

/// Estimates the clustering threshold of one meeting from its long
/// segments (see the file header). [speakerCountHint] (≥ 1) forces the
/// number of speakers when the dendrogram allows it.
SpeakerClusteringEstimate estimateSpeakerClustering(
  List<Float32List> vectors, {
  required SpeakerModelCalibration calibration,
  List<double>? weights,
  int? speakerCountHint,
  int maxSpeakers = 12,
  double minSilhouette = kMinSpeakerSilhouette,
}) {
  final fallback = calibration.refineThreshold;
  final n = vectors.length;
  final hint = speakerCountHint != null && speakerCountHint >= 1
      ? speakerCountHint
      : null;
  if (n < (hint == null ? 6 : 2)) {
    return SpeakerClusteringEstimate(
      threshold: fallback,
      speakers: hint,
      silhouette: 0,
      source: SpeakerCountSource.tooFewItems,
    );
  }
  final merges = averageLinkageDendrogram(vectors, weights: weights);
  // Threshold that stops the dendrogram at exactly k clusters.
  double thresholdFor(int k) {
    final done = n - k; // merges applied
    final last = done > 0 ? merges[done - 1].similarity : 1.0;
    final next = done < merges.length ? merges[done].similarity : -1.0;
    return (last + next) / 2;
  }

  if (hint != null) {
    final k = math.min(hint, n);
    final t = thresholdFor(k).clamp(0.05, 0.98).toDouble();
    final labels = cutDendrogram(n, merges, k);
    return SpeakerClusteringEstimate(
      threshold: t,
      speakers: k,
      silhouette: weightedSilhouette(vectors, labels, weights: weights),
      source: SpeakerCountSource.hint,
      labels: labels,
    );
  }

  var bestK = 1;
  var bestS = 0.0;
  List<int> bestLabels = List.filled(n, 0);
  final kMax = math.min(maxSpeakers, n - 1);
  for (var k = 2; k <= kMax; k++) {
    final labels = cutDendrogram(n, merges, k);
    final s = weightedSilhouette(vectors, labels, weights: weights);
    if (s > bestS + 1e-9) {
      bestS = s;
      bestK = k;
      bestLabels = labels;
    }
  }
  if (bestK < 2 || bestS < minSilhouette) {
    // No clear structure: the model's calibrated threshold (a single voice
    // stays one; weakly separated voices are left to it).
    return SpeakerClusteringEstimate(
      threshold: fallback,
      speakers: null,
      silhouette: bestS,
      source: SpeakerCountSource.noStructure,
      labels: List.filled(n, 0),
    );
  }
  final t = thresholdFor(bestK)
      .clamp(calibration.minRefineThreshold, calibration.maxRefineThreshold)
      .toDouble();
  return SpeakerClusteringEstimate(
    threshold: t,
    speakers: bestK,
    silhouette: bestS,
    source: SpeakerCountSource.silhouette,
    labels: bestLabels,
  );
}

/// One segment for [refineSpeakersAdaptive].
class DiarizationItem {
  /// Creates an item.
  const DiarizationItem({
    required this.id,
    required this.embedding,
    required this.startMs,
    required this.endMs,
    this.group,
  });

  /// Segment id.
  final String id;

  /// Speaker embedding (any norm).
  final Float32List embedding;

  /// Start / end in the meeting, ms.
  final int startMs;

  /// See [startMs].
  final int endMs;

  /// Short neighbours merge only within one group (live speaker, call side).
  final String? group;

  /// Duration in ms.
  int get durationMs => math.max(0, endMs - startMs);
}

/// A run of short neighbours (or one segment) clustered as one item; its id
/// is the first member's id.
class MergedRun {
  /// Creates a run.
  const MergedRun(this.memberIds, this.embedding, this.durationMs);

  /// Segment ids, in time order.
  final List<String> memberIds;

  /// Duration-weighted mean embedding (L2-normalised).
  final Float32List embedding;

  /// Total speech, ms.
  final int durationMs;

  /// The run's item id.
  String get id => memberIds.first;
}

/// Merges consecutive segments shorter than [minMs] (same [DiarizationItem.group],
/// gaps ≤ [maxGapMs]) into runs until each reaches [minMs]. Segments in
/// [pinned] (user locks) are never merged. Items must be in time order.
List<MergedRun> mergeShortNeighbours(
  List<DiarizationItem> items, {
  required int minMs,
  int maxGapMs = 600,
  Set<String> pinned = const {},
}) {
  final out = <MergedRun>[];
  List<DiarizationItem> run = [];
  void flush() {
    if (run.isEmpty) return;
    if (run.length == 1) {
      out.add(MergedRun([run.first.id], l2Normalize(run.first.embedding),
          run.first.durationMs));
    } else {
      final dim = run.first.embedding.length;
      final acc = Float64List(dim);
      var ms = 0;
      for (final it in run) {
        addScaledInPlace(
            acc, l2Normalize(it.embedding), math.max(1, it.durationMs) / 1000);
        ms += it.durationMs;
      }
      out.add(MergedRun(
          [for (final it in run) it.id], normalizeAccumulator(acc), ms));
    }
    run = [];
  }

  for (final it in items) {
    final short = it.durationMs < minMs && !pinned.contains(it.id);
    if (!short) {
      flush();
      out.add(MergedRun([it.id], l2Normalize(it.embedding), it.durationMs));
      continue;
    }
    if (run.isNotEmpty) {
      final last = run.last;
      final joinable = last.group == it.group &&
          it.startMs - last.endMs <= maxGapMs &&
          last.embedding.length == it.embedding.length;
      if (!joinable) flush();
    }
    run.add(it);
    final total = run.fold<int>(0, (a, r) => a + r.durationMs);
    if (total >= minMs) flush();
  }
  flush();
  return out;
}

/// Ids of voiceprints in [knownSpeakers] that reach their link threshold
/// ([thresholdOf]) for two or more of the distinct [clusterCentroids] of
/// this meeting about equally well (best − second < [ambiguity]): the
/// average of several voices. A real voice matches its own cluster clearly
/// better than a similar-sounding neighbour.
Set<String> blendedVoiceprints({
  required List<Float32List> clusterCentroids,
  required List<Speaker> knownSpeakers,
  required double Function(Speaker speaker) thresholdOf,
  double ambiguity = 0.06,
}) {
  final out = <String>{};
  if (clusterCentroids.length < 2) return out;
  for (final s in knownSpeakers) {
    final vp = s.centroid;
    if (!isUsableEmbedding(vp, dimension: clusterCentroids.first.length)) {
      continue;
    }
    final t = thresholdOf(s);
    final sims = [for (final c in clusterCentroids) cosine(c, vp!)]
      ..sort((a, b) => b.compareTo(a));
    if (sims[1] >= t && sims[0] - sims[1] < ambiguity) out.add(s.id);
  }
  return out;
}

/// What [refineSpeakersAdaptive] decided, for logs and tests.
class AdaptiveRefinementReport {
  /// Creates a report.
  const AdaptiveRefinementReport({
    required this.estimate,
    required this.blendedVoiceprintIds,
    required this.mergedRuns,
  });

  /// Threshold estimate.
  final SpeakerClusteringEstimate estimate;

  /// Voiceprints found to blend several voices of this meeting.
  final Set<String> blendedVoiceprintIds;

  /// Runs of short neighbours that were clustered as one item.
  final int mergedRuns;
}

/// [refineSpeakers] with per-meeting threshold estimation, short-neighbour
/// merging and blended-voiceprint guards (see the file header). Returns the
/// result over the original segment ids and a report.
(RefinementResult, AdaptiveRefinementReport) refineSpeakersAdaptive({
  required List<DiarizationItem> items,
  required List<Speaker> knownSpeakers,
  required SpeakerModelCalibration calibration,
  int? speakerCountHint,
  Map<String, String> lockedAssignments = const {},
  Map<String, ChannelProfile> channelProfiles = const {},
  double? linkThreshold,
}) {
  final link = linkThreshold ?? calibration.linkThreshold;
  double thresholdOf(Speaker s) =>
      calibration.voiceprintThreshold(link, namedByUser: s.isNamedByUser);

  final usable = [
    for (final it in items)
      if (isUsableEmbedding(it.embedding)) it,
  ];
  final skippedUnusable = [
    for (final it in items)
      if (!isUsableEmbedding(it.embedding)) it.id,
  ];
  // The dominant dimension (an old meeting may mix embedding models).
  final dims = <int, int>{};
  for (final it in usable) {
    dims.update(it.embedding.length, (c) => c + 1, ifAbsent: () => 1);
  }
  final dim = dims.isEmpty
      ? null
      : dims.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  final sameDim = [
    for (final it in usable)
      if (it.embedding.length == dim) it,
  ];

  final runs = mergeShortNeighbours(
    sameDim,
    minMs: calibration.minEmbedMs,
    pinned: lockedAssignments.keys.toSet(),
  );
  final membersOf = {for (final r in runs) r.id: r.memberIds};

  // Estimation over the long runs, longest first when there are many.
  final long = [
    for (final r in runs)
      if (r.durationMs >= calibration.minEmbedMs) r,
  ];
  final sample = long.length <= kMaxEstimationItems
      ? long
      : ([...long]..sort((a, b) => b.durationMs.compareTo(a.durationMs)))
          .sublist(0, kMaxEstimationItems);
  final estimate = estimateSpeakerClustering(
    [for (final r in sample) r.embedding],
    weights: [
      for (final r in sample) math.min(8.0, math.max(0.5, r.durationMs / 1000))
    ],
    calibration: calibration,
    speakerCountHint: speakerCountHint,
  );

  // Blended voiceprints, judged on the estimated clusters of this meeting.
  var blended = <String>{};
  if (estimate.labels.isNotEmpty &&
      (estimate.speakers ?? 1) >= 2 &&
      knownSpeakers.isNotEmpty) {
    final k = estimate.labels.reduce(math.max) + 1;
    final accs = List.generate(k, (_) => Float64List(dim!));
    final mass = List<int>.filled(k, 0);
    for (var i = 0; i < sample.length; i++) {
      addScaledInPlace(accs[estimate.labels[i]], sample[i].embedding,
          sample[i].durationMs / 1000);
      mass[estimate.labels[i]] += sample[i].durationMs;
    }
    final centroids = [
      for (var c = 0; c < k; c++)
        if (mass[c] >= 3000) normalizeAccumulator(accs[c]),
    ];
    blended = blendedVoiceprints(
      clusterCentroids: centroids,
      knownSpeakers: knownSpeakers,
      thresholdOf: thresholdOf,
    );
  }
  final usableKnown = [
    for (final s in knownSpeakers)
      if (!blended.contains(s.id) || s.isNamedByUser) s,
  ];

  final result = refineSpeakers(
    items: [for (final r in runs) (r.id, r.embedding, r.durationMs)],
    knownSpeakers: usableKnown,
    clusterThreshold: estimate.threshold,
    linkThreshold: link,
    linkThresholdOf: thresholdOf,
    lockedAssignments: lockedAssignments,
    channelProfiles: channelProfiles,
    mergeVoiceprintIds: {
      for (final s in usableKnown)
        if (!blended.contains(s.id)) s.id,
    },
  );

  // Expand runs back to their segments.
  final clusters = [
    for (final c in result.clusters)
      RefinedCluster(
        id: c.id,
        segmentIds: [
          for (final s in c.segmentIds) ...membersOf[s] ?? [s],
        ],
        centroid: c.centroid,
        totalMs: c.totalMs,
        linkReason: c.linkReason,
        linkedSpeakerId: c.linkedSpeakerId,
        linkSimilarity: c.linkSimilarity,
      ),
  ];
  final bySegment = <String, String>{
    for (final c in clusters)
      for (final s in c.segmentIds) s: c.id,
  };
  final skipped = <String>[
    ...skippedUnusable,
    for (final it in usable)
      if (it.embedding.length != dim) it.id,
    for (final s in result.skippedSegmentIds) ...membersOf[s] ?? [s],
  ];
  return (
    RefinementResult(
      clusters: clusters,
      clusterIdBySegment: bySegment,
      skippedSegmentIds: skipped,
      blendedVoiceprintIds: blended,
    ),
    AdaptiveRefinementReport(
      estimate: estimate,
      blendedVoiceprintIds: blended,
      mergedRuns: runs.where((r) => r.memberIds.length > 1).length,
    ),
  );
}
