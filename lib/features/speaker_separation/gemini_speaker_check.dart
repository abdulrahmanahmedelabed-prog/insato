// Optional cloud cross-check of speaker separation (meeting menu «التحقق من
// عدد المتحدثين عبر Gemini»): the first minutes of the recording, reduced
// to 8 kHz mono, are sent to Gemini (the user's free key, accepted notice),
// which transcribes them with speaker labels. The number of distinct
// voices it heard becomes the meeting's speaker-count hint (unless the user
// gave one) and the speakers are refined again with it.

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/pcm.dart';
import '../../audio/wav_writer.dart';
import '../../core/models.dart';
import '../../session/providers.dart';
import '../link_import/link_import_controller.dart' show linkGeminiClientProvider;
import '../link_import/media_transcript.dart';
import 'speaker_separation_settings.dart';

/// Longest excerpt sent (inline requests are limited to 20 MB, base64).
const Duration kSpeakerCheckMaxAudio = Duration(minutes: 12);

/// 8 kHz mono 16-bit WAV of [samples16k] (16 kHz mono float samples).
Uint8List encodeWav8k(Float32List samples16k) {
  final n = samples16k.length ~/ 2;
  final down = Float32List(n);
  for (var i = 0; i < n; i++) {
    down[i] = (samples16k[2 * i] + samples16k[2 * i + 1]) / 2;
  }
  final pcm = float32ToPcm16Bytes(down);
  return Uint8List.fromList([
    ...buildWavHeader(sampleRate: 8000, channels: 1, dataBytes: pcm.length),
    ...pcm,
  ]);
}

/// Distinct voices Gemini heard in [t], ignoring labels with under 3 s of
/// speech (stray mislabels).
int distinctSpeakers(MediaTranscript t) {
  final ms = <String, int>{};
  for (final u in t.utterances) {
    ms[u.speaker] = (ms[u.speaker] ?? 0) + (u.endMs - u.startMs);
  }
  final n = ms.values.where((v) => v >= 3000).length;
  return n == 0 ? (ms.isEmpty ? 0 : 1) : n;
}

/// Outcome of [runGeminiSpeakerCheck].
enum SpeakerCheckOutcome {
  /// Hint stored and refinement started.
  done,

  /// Gemini is not set up / accepted.
  needsGemini,

  /// The meeting has no recording.
  noAudio,

  /// Gemini heard nobody.
  nothingHeard,
}

/// Runs the cross-check of [meeting]; returns the outcome and the count.
Future<(SpeakerCheckOutcome, int?)> runGeminiSpeakerCheck(
  WidgetRef ref,
  Meeting meeting,
) async {
  final stored = meeting.audioPath;
  if (stored == null) return (SpeakerCheckOutcome.noAudio, null);
  final client = await ref.read(linkGeminiClientProvider)();
  if (client == null) return (SpeakerCheckOutcome.needsGemini, null);
  try {
    final path = await ref.read(appPathsProvider).resolveRecording(stored);
    final maxSamples = kSpeakerCheckMaxAudio.inSeconds * 16000;
    final buf = <double>[];
    await for (final chunk in readWavChunks(path)) {
      buf.addAll(chunk);
      if (buf.length >= maxSamples) break;
    }
    final samples = Float32List.fromList(
      buf.length > maxSamples ? buf.sublist(0, maxSamples) : buf,
    );
    final t = await transcribeWithGemini(client, [
      inlineAudioPart(encodeWav8k(samples), 'audio/wav'),
    ]);
    final n = distinctSpeakers(t);
    if (n == 0) return (SpeakerCheckOutcome.nothingHeard, null);
    await ref.read(speakerSeparationStoreProvider).setSpeakerHint(meeting.id, n);
    await ref.read(meetingJobsProvider(meeting.id).notifier).refineSpeakers();
    return (SpeakerCheckOutcome.done, n);
  } finally {
    client.close();
  }
}
