// Browser imports: one Gemini request transcribes the whole recording with
// speaker labels (the user's free key, accepted notice).
//
// The browser build has no voice-embedding runtime (sherpa-onnx's
// WebAssembly build offers none), so the usual pipeline — VAD → ASR per
// segment → voiceprints → clustering — could not tell speakers apart.
// Instead the archived 16 kHz WAV is reduced to 8 kHz mono and sent inline
// to Gemini, which returns a timestamped verbatim transcript with
// consistent speaker labels ([transcribeWithGemini]); it becomes the
// meeting's transcript with one automatic speaker per label. This is also
// the fastest path (one request instead of one per window).
//
// Inline requests are limited to 20 MB (base64), so recordings up to
// [kGeminiDirectMaxDuration] go this way; longer ones, or when Gemini is
// not set up, fall back to the regular pipeline (cloud transcription
// without speaker separation).

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/wav_writer.dart';
import '../../core/models.dart';
import '../../data/repositories.dart';
import '../../minutes/gemini_client.dart';
import '../link_import/link_import_controller.dart'
    show linkGeminiClientProvider;
import '../link_import/media_transcript.dart';
import '../speaker_separation/gemini_speaker_check.dart' show encodeWav8k;

/// Longest recording transcribed in one inline Gemini request: 8 kHz 16-bit
/// mono is 16 kB/s, so 15 minutes ≈ 14.4 MB, 19.2 MB as base64.
const Duration kGeminiDirectMaxDuration = Duration(minutes: 15);

/// Transcribes an imported recording directly (see the file comment).
class GeminiDirectImport {
  /// Creates the importer.
  GeminiDirectImport({
    required this.client,
    required this.meetings,
    required this.segments,
    required this.speakers,
  });

  /// A Gemini client, or null when Gemini is not set up / accepted.
  final Future<GeminiClient?> Function() client;

  /// Meetings.
  final MeetingRepository meetings;

  /// Transcript segments.
  final SegmentRepository segments;

  /// Speakers.
  final SpeakerRepository speakers;

  /// True when Gemini is set up (key + accepted notice).
  Future<bool> isAvailable() async => (await client()) != null;

  /// Transcribes the archived WAV at [wavPath] of [meetingId] and stores
  /// the transcript. Returns the number of segments, or null when this
  /// path does not apply (too long, Gemini not set up) and the regular
  /// pipeline should run. Throws on a Gemini failure.
  Future<int?> transcribe(
    String meetingId,
    String wavPath,
    int durationMs, {
    void Function(double fraction)? onProgress,
  }) async {
    if (durationMs > kGeminiDirectMaxDuration.inMilliseconds) return null;
    final c = await client();
    if (c == null) return null;
    final samples = await readWavAsFloat32(wavPath);
    final wav = encodeWav8k(samples);
    onProgress?.call(0.1);
    // Rough progress from the streamed answer (≈ 18 characters per second
    // of speech in the JSON).
    final expected = (durationMs / 1000 * 18).clamp(200, 1e9);
    final transcript = await transcribeWithGemini(
      c,
      [inlineAudioPart(wav, 'audio/wav')],
      onDelta: (chars) =>
          onProgress?.call(0.1 + 0.85 * (chars / expected).clamp(0.0, 1.0)),
    );
    if (transcript.utterances.isEmpty) return 0;
    final ids = <String, String>{};
    final generic = RegExp(
      r'^(speaker|المتحدث|متحدث)\s*\d+$',
      caseSensitive: false,
    );
    for (final label in transcript.speakers) {
      final sp = generic.hasMatch(label)
          ? await speakers.create()
          : await speakers.create(name: label, isNamedByUser: false);
      ids[label] = sp.id;
    }
    var i = 0;
    for (final u in transcript.utterances) {
      await segments.insert(
        TranscriptSegment(
          id: '',
          meetingId: meetingId,
          index: i++,
          startMs: u.startMs,
          endMs: u.endMs,
          text: u.text,
          speakerId: ids[u.speaker],
          language: u.language ?? transcript.language,
        ),
      );
    }
    await meetings.updateStatus(meetingId, MeetingStatus.ready);
    onProgress?.call(1);
    return i;
  }
}

/// The direct Gemini import of the browser build.
final geminiDirectImportProvider = Provider<GeminiDirectImport>(
  (ref) => GeminiDirectImport(
    client: ref.watch(linkGeminiClientProvider),
    meetings: ref.watch(meetingRepositoryProvider),
    segments: ref.watch(segmentRepositoryProvider),
    speakers: ref.watch(speakerRepositoryProvider),
  ),
);
