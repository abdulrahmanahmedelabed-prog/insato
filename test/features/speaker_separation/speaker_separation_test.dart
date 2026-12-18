import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:insato/data/repositories.dart';
import 'package:insato/diarization/speaker_calibration.dart';
import 'package:insato/features/link_import/media_transcript.dart';
import 'package:insato/features/speaker_separation/gemini_speaker_check.dart';
import 'package:insato/features/speaker_separation/speaker_separation_settings.dart';
import 'package:insato/session/meeting_session_controller.dart';
import 'package:insato/speech/model_catalog.dart';

import '../../session/fakes.dart' show memoryDb;

void main() {
  test('store: model choice, unknown ids ignored, hint deleted with meeting',
      () async {
    final db = memoryDb();
    addTearDown(db.close);
    final store = SpeakerSeparationStore(db);
    expect((await store.load()).speakerModelId, isNull);
    await store.setSpeakerModelId('3dspeaker-campplus-zh-en');
    expect((await store.load()).speakerModelId, '3dspeaker-campplus-zh-en');
    await store.setSpeakerModelId('whisper-small'); // not a speaker model
    expect((await store.load()).speakerModelId, isNull);
    await store.setSpeakerModelId(null);
    expect((await store.load()).speakerModelId, isNull);

    final meetings = MeetingRepository(db);
    final m = await meetings.create(title: 'x');
    await store.setSpeakerHint(m.id, 3);
    expect(await store.speakerHint(m.id), 3);
    await store.setSpeakerHint(m.id, 99);
    expect(await store.speakerHint(m.id), isNull);
    await store.setSpeakerHint(m.id, 2);
    await meetings.delete(m.id);
    expect(await store.speakerHint(m.id), isNull);
  });

  test('calibration follows the embedding size', () {
    expect(calibrationForEmbeddings(256).modelId, 'wespeaker-resnet34');
    expect(calibrationForEmbeddings(192).modelId, '3dspeaker-campplus-zh-en');
    expect(
      calibrationForEmbeddings(256, preferredModelId: '3dspeaker-campplus-zh-en')
          .modelId,
      'wespeaker-resnet34',
    );
    expect(calibrationForEmbeddings(null), same(kResnet34Calibration));
  });

  test('the preferred speaker model is used when installed', () {
    const cam = '3dspeaker-campplus-zh-en';
    expect(ModelCatalog.tryById(cam)!.kind, ModelKind.speaker);
    expect(pickInstalledModelId(ModelKind.speaker, (_) => true, preferred: cam),
        cam);
    expect(
      pickInstalledModelId(ModelKind.speaker, (id) => id != cam, preferred: cam),
      'wespeaker-resnet34',
    );
    expect(
      pickInstalledModelId(ModelKind.speaker, (_) => true,
          preferred: 'whisper-small'),
      'wespeaker-resnet34',
    );
  });

  test('8 kHz WAV and speaker counting', () {
    final wav = encodeWav8k(Float32List(16000));
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(ByteData.sublistView(wav).getUint32(24, Endian.little), 8000);
    expect(wav.length, 44 + 8000 * 2);
    final t = parseMediaTranscript('''
{"title":null,"language":"ar","segments":[
 {"start":"0:00","end":"0:10","speaker":"Speaker 1","language":"ar","text":"a"},
 {"start":"0:10","end":"0:20","speaker":"Speaker 2","language":"ar","text":"b"},
 {"start":"0:20","end":"0:21","speaker":"Speaker 3","language":"ar","text":"c"}]}''');
    expect(distinctSpeakers(t), 2);
  });
}
