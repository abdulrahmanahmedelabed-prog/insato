// Field report (v1.2 Windows build): a recording with several different
// voices — a video played aloud and people in the room — was labelled
// «متحدث 1» throughout. These synthetic tests reproduce the two causes and
// prove the fix:
//
// * voices heard through one loudspeaker / room share a strong common
//   component, so different people score 0.55–0.65 with the ResNet34 model:
//   above the old fixed thresholds (0.55 live, 0.5 refinement);
// * an automatic voiceprint learned from such a collapsed meeting is the
//   average of everybody and matched every voice in the next meeting.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:insato/core/models.dart';
import 'package:insato/diarization/clustering.dart';
import 'package:insato/diarization/speaker_calibration.dart';
import 'package:insato/diarization/speaker_count.dart';
import 'package:insato/diarization/speaker_tracker.dart';
import 'package:insato/diarization/vector_math.dart';

import 'synthetic.dart';

/// Noise giving a sample ↔ centre cosine of about 0.85 in 192 dimensions.
const double kSigma = 0.0447;

List<DiarizationItem> itemsOf(List<Turn> turns) => [
      for (var i = 0; i < turns.length; i++)
        DiarizationItem(
          id: 's$i',
          embedding: turns[i].embedding,
          startMs: turns[i].startMs,
          endMs: turns[i].endMs,
        ),
    ];

List<Object?> labelsOf(RefinementResult r, int n) =>
    [for (var i = 0; i < n; i++) r.clusterIdBySegment['s$i']];

Speaker autoSpeaker(String id, Float32List centroid) => Speaker(
      id: id,
      name: 'متحدث 1',
      colorValue: 0xFF000000,
      isNamedByUser: false,
      createdAt: DateTime.utc(2026),
      centroid: centroid,
      embeddingCount: 120,
    );

void main() {
  group('same-room voices (reproduces «all متحدث 1»)', () {
    late SyntheticVoices g;
    late List<Float32List> centres;
    late List<Turn> turns;

    setUp(() {
      g = SyntheticVoices(7);
      centres = g.centres(4, correlation: 0.8);
      turns = conversation(g, centres, segments: 80, sigma: kSigma);
    });

    test('different voices really score above the old thresholds', () {
      final cross = <double>[];
      for (var i = 0; i < turns.length; i++) {
        for (var j = i + 1; j < turns.length; j++) {
          if (turns[i].speaker != turns[j].speaker) {
            cross.add(cosine(turns[i].embedding, turns[j].embedding));
          }
        }
      }
      final mean = cross.reduce((a, b) => a + b) / cross.length;
      expect(mean, greaterThan(0.5));
    });

    test('old refinement (fixed 0.5) collapses everybody into one', () {
      final r = refineSpeakers(
        items: [
          for (var i = 0; i < turns.length; i++)
            ('s$i', turns[i].embedding, turns[i].durationMs),
        ],
        knownSpeakers: const [],
      );
      expect(r.clusters, hasLength(1));
    });

    test('old live tracker (0.55) labels everybody as one speaker', () {
      final t = SpeakerTracker(knownSpeakers: const []);
      final keys = <String?>{};
      for (var i = 0; i < turns.length; i++) {
        keys.add(t
            .assign(
              segmentIndex: i,
              startMs: turns[i].startMs,
              endMs: turns[i].endMs,
              embedding: turns[i].embedding,
            )
            .speakerKey);
      }
      expect(keys.length, lessThanOrEqualTo(2));
    });

    test('adaptive refinement finds the four voices', () {
      final (r, report) = refineSpeakersAdaptive(
        items: itemsOf(turns),
        knownSpeakers: const [],
        calibration: kResnet34Calibration,
      );
      final truth = [for (final t in turns) t.speaker];
      final labels = labelsOf(r, turns.length);
      expect(report.estimate.source, SpeakerCountSource.silhouette);
      expect(report.estimate.speakers, 4);
      expect(r.clusters, hasLength(4));
      expect(purity(truth, labels), greaterThanOrEqualTo(0.95));
      expect(coverage(truth, labels), greaterThanOrEqualTo(0.95));
    });

    test('live tracker with the calibrated, stricter rule keeps voices apart',
        () {
      final cal = kResnet34Calibration;
      final t = SpeakerTracker(
        knownSpeakers: const [],
        matchThreshold: cal.matchThreshold,
        newSpeakerMinDurationMs: cal.minEmbedMs.toDouble(),
        consistencyDrop: cal.consistencyDrop,
      );
      final labels = <Object?>[];
      for (var i = 0; i < turns.length; i++) {
        labels.add(t
            .assign(
              segmentIndex: i,
              startMs: turns[i].startMs,
              endMs: turns[i].endMs,
              embedding: turns[i].embedding,
            )
            .speakerKey);
      }
      final truth = [for (final t in turns) t.speaker];
      expect(labels.toSet().length, greaterThanOrEqualTo(3));
      expect(purity(truth, labels), greaterThanOrEqualTo(0.8));
    });

    test('a speaker-count hint picks that many speakers', () {
      final (r, report) = refineSpeakersAdaptive(
        items: itemsOf(turns),
        knownSpeakers: const [],
        calibration: kResnet34Calibration,
        speakerCountHint: 4,
      );
      expect(report.estimate.source, SpeakerCountSource.hint);
      expect(r.clusters, hasLength(4));
    });
  });

  group('a voiceprint that blends several voices', () {
    late List<Float32List> centres;
    late List<Turn> turns;
    late Speaker blended;

    setUp(() {
      final g = SyntheticVoices(11);
      centres = g.centres(3, correlation: 0.8);
      turns = conversation(g, centres, segments: 60, sigma: kSigma);
      blended = autoSpeaker('vp-all', meanNormalized(centres)!);
    });

    test('old refinement links and merges every voice into it', () {
      final r = refineSpeakers(
        items: [
          for (var i = 0; i < turns.length; i++)
            ('s$i', turns[i].embedding, turns[i].durationMs),
        ],
        knownSpeakers: [blended],
        clusterThreshold: 0.5,
        linkThreshold: 0.6,
      );
      expect(r.clusters, hasLength(1));
      expect(r.clusters.single.linkedSpeakerId, 'vp-all');
    });

    test('adaptive refinement detects it and keeps the voices apart', () {
      final (r, report) = refineSpeakersAdaptive(
        items: itemsOf(turns),
        knownSpeakers: [blended],
        calibration: kResnet34Calibration,
      );
      expect(report.blendedVoiceprintIds, {'vp-all'});
      expect(r.clusters, hasLength(3));
      expect(r.clusters.where((c) => c.linkedSpeakerId == 'vp-all'), isEmpty);
      final truth = [for (final t in turns) t.speaker];
      expect(purity(truth, labelsOf(r, turns.length)),
          greaterThanOrEqualTo(0.95));
    });

    test('live tracker does not let it absorb the other voices', () {
      final cal = kResnet34Calibration;
      final t = SpeakerTracker(
        knownSpeakers: [blended],
        matchThreshold: cal.matchThreshold,
        knownSpeakerThresholdOf: (s) => cal.voiceprintThreshold(
            cal.matchThreshold,
            namedByUser: s.isNamedByUser),
        newSpeakerMinDurationMs: cal.minEmbedMs.toDouble(),
        consistencyDrop: cal.consistencyDrop,
      );
      final labels = <Object?>[];
      for (var i = 0; i < turns.length; i++) {
        labels.add(t
            .assign(
              segmentIndex: i,
              startMs: turns[i].startMs,
              endMs: turns[i].endMs,
              embedding: turns[i].embedding,
            )
            .speakerKey);
      }
      final truth = [for (final t in turns) t.speaker];
      expect(labels.toSet().length, greaterThanOrEqualTo(3));
      expect(purity(truth, labels), greaterThanOrEqualTo(0.8));
    });

    test('a well-separated voiceprint is not flagged', () {
      final g = SyntheticVoices(3);
      final c = g.centres(3, correlation: 0.8);
      final own = autoSpeaker('vp-0', c[0]);
      final turns = conversation(g, c, segments: 60, sigma: kSigma);
      final (r, report) = refineSpeakersAdaptive(
        items: itemsOf(turns),
        knownSpeakers: [own],
        calibration: kResnet34Calibration,
      );
      expect(report.blendedVoiceprintIds, isEmpty);
      final linked = r.clusters.where((x) => x.linkedSpeakerId == 'vp-0');
      expect(linked, hasLength(1));
    });
  });

  test('one lecturer stays one speaker', () {
    final g = SyntheticVoices(21);
    final c = g.centres(1);
    final turns = conversation(g, c, segments: 50, sigma: kSigma);
    final (r, report) = refineSpeakersAdaptive(
      items: itemsOf(turns),
      knownSpeakers: const [],
      calibration: kResnet34Calibration,
    );
    expect(report.estimate.source, SpeakerCountSource.noStructure);
    expect(r.clusters, hasLength(1));
  });

  test('well-separated voices are still found (no regression)', () {
    final g = SyntheticVoices(5);
    final c = g.centres(3, correlation: 0.2);
    final turns = conversation(g, c, segments: 45, sigma: kSigma);
    final (r, _) = refineSpeakersAdaptive(
      items: itemsOf(turns),
      knownSpeakers: const [],
      calibration: kResnet34Calibration,
    );
    expect(r.clusters, hasLength(3));
  });

  group('mergeShortNeighbours', () {
    final g = SyntheticVoices(1);
    final v = g.centres(2);
    DiarizationItem it(String id, int s, int e, {String? group, int c = 0}) =>
        DiarizationItem(
            id: id, embedding: v[c], startMs: s, endMs: e, group: group);

    test('joins consecutive short segments of one group into a run', () {
      final runs = mergeShortNeighbours([
        it('a', 0, 600),
        it('b', 800, 1400),
        it('c', 1500, 2000),
        it('d', 5000, 9000),
      ], minMs: 1500);
      expect([for (final r in runs) r.memberIds], [
        ['a', 'b', 'c'],
        ['d'],
      ]);
      expect(runs.first.durationMs, 1700);
      expect(runs.first.id, 'a');
    });

    test('never joins across groups, long gaps or pinned segments', () {
      final runs = mergeShortNeighbours([
        it('a', 0, 600, group: 'x'),
        it('b', 700, 1300, group: 'y'),
        it('c', 5000, 5600, group: 'y'),
        it('d', 5700, 6300, group: 'y'),
      ], minMs: 1500, pinned: {'d'});
      expect([for (final r in runs) r.memberIds], [
        ['a'],
        ['b'],
        ['c'],
        ['d'],
      ]);
    });

    test('expanded results cover every original segment', () {
      final g = SyntheticVoices(9);
      final c = g.centres(2, correlation: 0.5);
      final turns =
          conversation(g, c, segments: 40, sigma: kSigma, minMs: 400, maxMs: 2500);
      final (r, report) = refineSpeakersAdaptive(
        items: itemsOf(turns),
        knownSpeakers: const [],
        calibration: kResnet34Calibration,
      );
      expect(report.mergedRuns, greaterThan(0));
      expect(r.clusterIdBySegment.length + r.skippedSegmentIds.length,
          turns.length);
    });
  });

  group('calibration', () {
    test('known models have their own thresholds, unknown ids fall back', () {
      expect(speakerCalibrationFor('3dspeaker-campplus-zh-en').matchThreshold,
          lessThan(kResnet34Calibration.matchThreshold));
      expect(speakerCalibrationFor('nope'), same(kResnet34Calibration));
      expect(speakerCalibrationFor(null), same(kResnet34Calibration));
    });

    test('the untouched old default keeps the calibrated values', () {
      expect(kResnet34Calibration.withUserThreshold(0.55),
          same(kResnet34Calibration));
    });

    test('a customised threshold shifts every threshold', () {
      final c = kResnet34Calibration.withUserThreshold(0.7);
      expect(c.matchThreshold, closeTo(0.7, 1e-9));
      expect(c.refineThreshold,
          closeTo(kResnet34Calibration.refineThreshold + 0.08, 1e-9));
    });

    test('unnamed voiceprints need a stronger match', () {
      expect(
          kResnet34Calibration.voiceprintThreshold(0.6, namedByUser: false),
          greaterThan(
              kResnet34Calibration.voiceprintThreshold(0.6, namedByUser: true)));
    });
  });

  test('silhouette is high for separated groups and 0 for one', () {
    final g = SyntheticVoices(4);
    final c = g.centres(2);
    final v = [
      for (var i = 0; i < 10; i++) g.sample(c[i % 2], kSigma),
    ];
    final labels = [for (var i = 0; i < 10; i++) i % 2];
    expect(weightedSilhouette(v, labels), greaterThan(0.5));
    expect(weightedSilhouette(v, List.filled(10, 0)), 0);
  });
}
