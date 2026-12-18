// Per-model speaker-similarity calibration.
//
// Cosine similarities of speaker embeddings are not comparable across
// models: the English VoxCeleb ResNet34 puts two *different* people heard
// through the same loudspeaker or room at 0.45–0.65, CAM++ and ERes2Net
// spread voices further apart. One global threshold (0.55, the v1.2
// default) therefore merged everybody into «متحدث 1» with ResNet34 on
// played-back videos and far-field recordings. Each model gets its own
// starting thresholds here; the offline refinement then adapts the cut to
// every meeting (speaker_count.dart) within the model's bounds.
//
// Pure Dart: used by the session, the refinement isolate and unit tests.

import 'dart:math' as math;

/// Similarity thresholds of one speaker embedding model.
class SpeakerModelCalibration {
  /// Creates a calibration.
  const SpeakerModelCalibration({
    required this.modelId,
    required this.matchThreshold,
    required this.refineThreshold,
    required this.linkThreshold,
    required this.minRefineThreshold,
    required this.maxRefineThreshold,
    this.minEmbedMs = 1500,
    this.unnamedVoiceprintPenalty = 0.08,
    this.consistencyDrop = 0.1,
  });

  /// Catalogue id of the model (`ModelCatalog`).
  final String modelId;

  /// Live tracker: minimum similarity to join a meeting cluster.
  final double matchThreshold;

  /// Offline refinement: average-linkage threshold used when the meeting
  /// has too little structure to estimate one.
  final double refineThreshold;

  /// Minimum centroid ↔ voiceprint similarity to give a cluster a saved
  /// name.
  final double linkThreshold;

  /// Lowest / highest threshold the per-meeting estimate may choose.
  final double minRefineThreshold;

  /// See [minRefineThreshold].
  final double maxRefineThreshold;

  /// Only segments (or merged runs of short neighbours) at least this long
  /// may open a speaker or move a centroid.
  final int minEmbedMs;

  /// Added to the threshold of automatic voiceprints the user never named
  /// («متحدث 3» from another meeting): they are weaker evidence and were
  /// the ones that grew into a "voice of everybody".
  final double unnamedVoiceprintPenalty;

  /// Live tracker: a segment whose similarity to a cluster's own speech is
  /// this far below the cluster's usual self-similarity opens a new speaker
  /// even when it passes [matchThreshold].
  final double consistencyDrop;

  /// The calibration with the user's [matchThreshold] when they changed the
  /// default in Settings (the other thresholds move by the same amount).
  SpeakerModelCalibration withUserThreshold(double? userThreshold) {
    if (userThreshold == null ||
        !userThreshold.isFinite ||
        (userThreshold - kLegacyDefaultMatchThreshold).abs() < 1e-9) {
      return this;
    }
    final shift = userThreshold - matchThreshold;
    double c(double v) => math.min(0.95, math.max(0.05, v + shift));
    return SpeakerModelCalibration(
      modelId: modelId,
      matchThreshold: c(matchThreshold),
      refineThreshold: c(refineThreshold),
      linkThreshold: c(linkThreshold),
      minRefineThreshold: c(minRefineThreshold),
      maxRefineThreshold: c(maxRefineThreshold),
      minEmbedMs: minEmbedMs,
      unnamedVoiceprintPenalty: unnamedVoiceprintPenalty,
      consistencyDrop: consistencyDrop,
    );
  }

  /// Threshold of a voiceprint: [base] plus the penalty for unnamed ones.
  double voiceprintThreshold(double base, {required bool namedByUser}) =>
      math.min(0.95, namedByUser ? base : base + unnamedVoiceprintPenalty);
}

/// The match threshold Settings shipped with before per-model calibration;
/// a stored value equal to it means "not customised".
const double kLegacyDefaultMatchThreshold = 0.55;

/// WeSpeaker ResNet34-LM (VoxCeleb, English): different speakers through one
/// loudspeaker often reach 0.5–0.6, so the cut sits higher.
const SpeakerModelCalibration kResnet34Calibration = SpeakerModelCalibration(
  modelId: 'wespeaker-resnet34',
  matchThreshold: 0.62,
  refineThreshold: 0.58,
  linkThreshold: 0.66,
  minRefineThreshold: 0.45,
  maxRefineThreshold: 0.78,
);

/// 3D-Speaker CAM++ (zh + en, 200k speakers).
const SpeakerModelCalibration kCamPlusCalibration = SpeakerModelCalibration(
  modelId: '3dspeaker-campplus-zh-en',
  matchThreshold: 0.56,
  refineThreshold: 0.5,
  linkThreshold: 0.6,
  minRefineThreshold: 0.38,
  maxRefineThreshold: 0.74,
);

/// 3D-Speaker ERes2Net base.
const SpeakerModelCalibration kEres2netCalibration = SpeakerModelCalibration(
  modelId: '3dspeaker-eres2net-base',
  matchThreshold: 0.58,
  refineThreshold: 0.52,
  linkThreshold: 0.62,
  minRefineThreshold: 0.4,
  maxRefineThreshold: 0.75,
);

/// Every calibrated model.
const List<SpeakerModelCalibration> kSpeakerCalibrations = [
  kResnet34Calibration,
  kCamPlusCalibration,
  kEres2netCalibration,
];

/// Calibration of the model [modelId]; the ResNet34 one (the default model)
/// for unknown or missing ids.
SpeakerModelCalibration speakerCalibrationFor(String? modelId) {
  for (final c in kSpeakerCalibrations) {
    if (c.modelId == modelId) return c;
  }
  return kResnet34Calibration;
}
