// Speaker separation preferences (v1.2.1 field fix): the speaker embedding
// model and the optional cloud cross-check of the number of speakers.
//
// Kept in the settings table under their own keys (not in AppSettingsData)
// so the speech settings stay untouched.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database.dart';
import '../../diarization/speaker_calibration.dart';
import '../../data/repositories.dart'
    show databaseProvider, kSpeakerHintKeyPrefix;
import '../../speech/model_catalog.dart';

/// Speaker separation preferences.
class SpeakerSeparationSettings {
  /// Creates a snapshot.
  const SpeakerSeparationSettings({this.speakerModelId});

  /// Catalogue id of the preferred speaker embedding model (null: the
  /// recommended one, or whichever is installed).
  final String? speakerModelId;
}

/// Reads and writes [SpeakerSeparationSettings].
class SpeakerSeparationStore {
  /// Creates the store over [_db].
  SpeakerSeparationStore(this._db);

  final AppDatabase _db;

  /// Settings-table key of [SpeakerSeparationSettings.speakerModelId].
  static const String kSpeakerModelId = 'speaker_model_id';

  Future<String?> _get(String key) async {
    final row = await (_db.select(_db.settings)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> _put(String key, String? value) async {
    if (value == null) {
      await (_db.delete(_db.settings)..where((t) => t.key.equals(key))).go();
      return;
    }
    await _db.into(_db.settings).insertOnConflictUpdate(
          SettingsCompanion.insert(key: key, value: value),
        );
  }

  /// Current preferences (unknown model ids are ignored).
  Future<SpeakerSeparationSettings> load() async {
    final id = (await _get(kSpeakerModelId))?.trim();
    final spec = id == null ? null : ModelCatalog.tryById(id);
    return SpeakerSeparationSettings(
      speakerModelId: spec != null && spec.kind == ModelKind.speaker ? id : null,
    );
  }

  /// Sets the preferred speaker model (null: automatic).
  Future<void> setSpeakerModelId(String? id) => _put(kSpeakerModelId, id);


  /// The number of speakers a cloud cross-check heard in [meetingId].
  Future<int?> speakerHint(String meetingId) async {
    final n = int.tryParse(await _get('$kSpeakerHintKeyPrefix$meetingId') ?? '');
    return n != null && n >= 1 && n <= 30 ? n : null;
  }

  /// Remembers [count] (null clears it) for [meetingId].
  Future<void> setSpeakerHint(String meetingId, int? count) => _put(
        '$kSpeakerHintKeyPrefix$meetingId',
        count != null && count >= 1 && count <= 30 ? '$count' : null,
      );
}

/// The store.
final speakerSeparationStoreProvider = Provider<SpeakerSeparationStore>(
  (ref) => SpeakerSeparationStore(ref.watch(databaseProvider)),
);

/// The current preferences (invalidate after a change).
final speakerSeparationSettingsProvider =
    FutureProvider<SpeakerSeparationSettings>(
  (ref) => ref.watch(speakerSeparationStoreProvider).load(),
);

/// Calibration for the embeddings of a meeting: the model that produces
/// [dimension]-sized embeddings when it is the preferred / default one,
/// otherwise by size (ResNet34 = 256, CAM++ = 192).
SpeakerModelCalibration calibrationForEmbeddings(
  int? dimension, {
  String? preferredModelId,
}) {
  final preferred = speakerCalibrationFor(preferredModelId);
  final dimOf = kSpeakerModelDimensions[preferred.modelId];
  if (dimension == null || dimOf == null || dimOf == dimension) {
    return preferred;
  }
  for (final e in kSpeakerModelDimensions.entries) {
    if (e.value == dimension) return speakerCalibrationFor(e.key);
  }
  return preferred;
}

/// Embedding size of the calibrated models.
const Map<String, int> kSpeakerModelDimensions = {
  'wespeaker-resnet34': 256,
  '3dspeaker-campplus-zh-en': 192,
};
