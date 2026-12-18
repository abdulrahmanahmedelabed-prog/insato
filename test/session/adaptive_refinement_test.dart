// End-to-end reproduction of the field report through PostProcessor.refine:
// a meeting whose live labels are all «متحدث 1» (a voiceprint that blends
// everyone matched every voice) is separated by the adaptive refinement,
// and the blended automatic voiceprint is forgotten.

import 'package:flutter_test/flutter_test.dart';
import 'package:insato/core/models.dart';
import 'package:insato/data/repositories.dart';
import 'package:insato/data/secure_settings.dart';
import 'package:insato/diarization/vector_math.dart';
import 'package:insato/session/post_processor.dart';

import '../diarization/synthetic.dart';
import 'fakes.dart';

void main() {
  for (final adaptive in [false, true]) {
    test('collapsed meeting, adaptive refinement: $adaptive', () async {
      final db = memoryDb();
      addTearDown(db.close);
      final meetings = MeetingRepository(db);
      final segments = SegmentRepository(db);
      final speakers = SpeakerRepository(db);
      final post = PostProcessor(
        db: db,
        meetings: meetings,
        segments: segments,
        speakers: speakers,
        settings: AppSettings(db),
        adaptiveDiarization: adaptive,
      );
      final g = SyntheticVoices(11, dim: 256);
      final centres = g.centres(3, correlation: 0.8);
      final turns = conversation(g, centres, segments: 60, sigma: 0.0447);
      final everyone = await speakers.create(
        centroid: meanNormalized(centres),
        embeddingCount: 150,
      );
      expect(everyone.isNamedByUser, isFalse);
      final meeting = await meetings.create(title: 'سهرة');
      for (var i = 0; i < turns.length; i++) {
        await segments.insert(
          TranscriptSegment(
            id: '',
            meetingId: meeting.id,
            index: i,
            startMs: turns[i].startMs,
            endMs: turns[i].endMs,
            text: 'جملة $i',
            speakerId: everyone.id,
            embedding: turns[i].embedding,
          ),
        );
      }
      await post.refine(meeting.id);
      final segs = await segments.getForMeeting(meeting.id);
      final labels = [for (final s in segs) s.speakerId];
      final truth = [for (final s in segs) turns[s.index].speaker];
      if (!adaptive) {
        // The v1.2 behaviour the owner saw: one speaker for everybody.
        expect(labels.toSet(), hasLength(1));
        return;
      }
      expect(labels.toSet(), hasLength(3));
      expect(purity(truth, labels), greaterThanOrEqualTo(0.95));
      // The blended automatic voiceprint no longer matches anybody.
      final after = await speakers.get(everyone.id);
      expect(after == null || after.centroid == null ||
          !labels.contains(everyone.id) ||
          cosine(after.centroid!, meanNormalized(centres)!) < 0.99,
          isTrue);
    });
  }
}
