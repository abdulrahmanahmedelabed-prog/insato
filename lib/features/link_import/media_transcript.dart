// Transcription of media by Gemini (the user's free key, accepted notice):
//
// * a public YouTube video: the URL is passed to Gemini as `file_data` /
//   `file_uri` (Gemini API "video understanding"; public videos only). The
//   app never downloads or scrapes YouTube;
// * a short audio clip sent inline (speaker cross-check, see
//   speaker_separation/gemini_speaker_check.dart).
//
// Gemini returns a timestamped verbatim transcript with speaker labels as
// JSON; it becomes a meeting with one automatic speaker per label and no
// audio (evidence opens the video at the cited time).

import 'dart:convert';
import 'dart:typed_data';

import '../../core/models.dart';
import '../../data/repositories.dart';
import '../../minutes/content_prompt.dart' show parseClockMs;
import '../../minutes/gemini_client.dart';
import '../../minutes/json_repair.dart';
import 'link_classifier.dart';

/// One timed utterance returned by Gemini.
class MediaUtterance {
  /// Creates an utterance.
  const MediaUtterance({
    required this.startMs,
    required this.endMs,
    required this.speaker,
    required this.text,
    this.language,
  });

  /// Start, ms.
  final int startMs;

  /// End, ms.
  final int endMs;

  /// Speaker label as given ("Speaker 1", a name…).
  final String speaker;

  /// Verbatim text.
  final String text;

  /// ISO-639-1 code, when given.
  final String? language;
}

/// A transcript returned by Gemini.
class MediaTranscript {
  /// Creates a transcript.
  const MediaTranscript({
    required this.utterances,
    this.title,
    this.language,
  });

  /// Utterances in time order.
  final List<MediaUtterance> utterances;

  /// Title of the video, when Gemini could tell.
  final String? title;

  /// Main language code.
  final String? language;

  /// Distinct speaker labels, in order of first appearance.
  List<String> get speakers {
    final out = <String>[];
    for (final u in utterances) {
      if (!out.contains(u.speaker)) out.add(u.speaker);
    }
    return out;
  }

  /// End of the last utterance.
  int get durationMs =>
      utterances.fold(0, (m, u) => u.endMs > m ? u.endMs : m);
}

/// Strict JSON schema of the transcript answer.
Map<String, dynamic> mediaTranscriptSchema() {
  Map<String, dynamic> obj(Map<String, dynamic> p) => {
    'type': 'object',
    'properties': p,
    'required': p.keys.toList(),
    'additionalProperties': false,
  };
  const str = {'type': 'string'};
  const nstr = {
    'type': ['string', 'null'],
  };
  return obj({
    'title': nstr,
    'language': str,
    'segments': {
      'type': 'array',
      'items': obj({
        'start': str,
        'end': str,
        'speaker': str,
        'language': nstr,
        'text': str,
      }),
    },
  });
}

/// System instruction of the transcription.
const String kMediaTranscriptSystemPrompt = '''
You are a professional transcriber. Transcribe the speech of the given audio or video verbatim, in the language actually spoken (never translate; keep code-switching as spoken; Arabic dialects in Arabic script).
Rules:
- Split into segments at every change of speaker and at least every 30 seconds; give each segment its start and end time as hh:mm:ss from the beginning of the media.
- Label speakers by voice consistently through the whole media: "Speaker 1", "Speaker 2", … in order of first appearance. Use a person's real name only if it is clearly said or shown (e.g. a caption or a self-introduction). Different voices must get different labels; the same voice always the same label.
- language: the ISO-639-1 code of each segment (e.g. "ar", "en").
- Leave out music, silence and noise; do not describe visuals.
- Never invent words. If a passage is unintelligible, write "[غير مفهوم]".
- title: the title of the video when it is shown or said, else null.
- Return only JSON matching the schema.''';

/// User text of the transcription request.
const String kMediaTranscriptUserText =
    'Transcribe this media following the system instructions.';

/// Parses Gemini's answer (tolerant).
MediaTranscript parseMediaTranscript(String text) {
  final j = decodeJsonObjectTolerant(text);
  if (j == null) {
    throw const FormatException('unreadable transcript JSON');
  }
  final raw = j['segments'];
  final out = <MediaUtterance>[];
  if (raw is List) {
    for (final r in raw) {
      if (r is! Map) continue;
      final t = (r['text'] is String ? r['text'] as String : '').trim();
      final start = parseClockMs(r['start']);
      if (t.isEmpty || start == null) continue;
      var end = parseClockMs(r['end']) ?? start;
      if (end < start + 300) end = start + 300;
      final sp = (r['speaker'] is String ? r['speaker'] as String : '').trim();
      final lang = r['language'] is String
          ? (r['language'] as String).trim().toLowerCase()
          : null;
      out.add(
        MediaUtterance(
          startMs: start,
          endMs: end,
          speaker: sp.isEmpty ? 'Speaker 1' : sp,
          text: t,
          language: lang == null || lang.isEmpty || lang.length > 8
              ? null
              : lang,
        ),
      );
    }
  }
  out.sort((a, b) => a.startMs.compareTo(b.startMs));
  final title = j['title'] is String ? (j['title'] as String).trim() : '';
  return MediaTranscript(
    utterances: out,
    title: title.isEmpty ? null : title,
    language: j['language'] is String ? j['language'] as String : null,
  );
}

/// The `file_data` part of a public YouTube video.
Map<String, dynamic> youtubeFilePart(MediaLink link) => {
  'file_data': {'file_uri': link.youtubeUri.toString()},
};

/// An inline audio part (≤ 20 MB per request).
Map<String, dynamic> inlineAudioPart(Uint8List bytes, String mimeType) => {
  'inline_data': {'mime_type': mimeType, 'data': base64Encode(bytes)},
};

/// Asks Gemini to transcribe [parts] (a YouTube file part or inline audio).
Future<MediaTranscript> transcribeWithGemini(
  GeminiClient client,
  List<Map<String, dynamic>> parts, {
  void Function(int receivedChars)? onDelta,
  bool video = false,
}) async {
  final r = await client.generateStructured(
    system: kMediaTranscriptSystemPrompt,
    user: kMediaTranscriptUserText,
    schema: mediaTranscriptSchema(),
    mediaParts: parts,
    // Low video resolution: the speech is what matters (fewer tokens).
    extraConfig: video ? const {'mediaResolution': 'MEDIA_RESOLUTION_LOW'} : const {},
    onDelta: onDelta,
  );
  return parseMediaTranscript(r.text);
}

/// Stores [transcript] as a new meeting: one automatic speaker per label
/// (a name Gemini heard is kept as the speaker's name), segments without
/// audio or embeddings, [sourceUrl] remembered. Returns the meeting id.
Future<String> createMeetingFromTranscript({
  required MediaTranscript transcript,
  required MeetingRepository meetings,
  required SegmentRepository segments,
  required SpeakerRepository speakers,
  required String title,
  String? sourceUrl,
  MeetingContext context = MeetingContext.empty,
  DateTime? createdAt,
}) async {
  if (transcript.utterances.isEmpty) {
    throw const FormatException('empty transcript');
  }
  final meeting = await meetings.create(
    title: title,
    createdAt: createdAt,
    status: MeetingStatus.processing,
    context: context,
    sourceUrl: sourceUrl,
  );
  final ids = <String, String>{};
  for (final label in transcript.speakers) {
    final generic = RegExp(
      r'^(speaker|المتحدث|متحدث)\s*\d+$',
      caseSensitive: false,
    ).hasMatch(label);
    final sp = generic
        ? await speakers.create()
        : await speakers.create(name: label, isNamedByUser: false);
    ids[label] = sp.id;
  }
  var i = 0;
  for (final u in transcript.utterances) {
    await segments.insert(
      TranscriptSegment(
        id: '',
        meetingId: meeting.id,
        index: i++,
        startMs: u.startMs,
        endMs: u.endMs,
        text: u.text,
        speakerId: ids[u.speaker],
        language: u.language ?? transcript.language,
      ),
    );
  }
  await meetings.setDuration(meeting.id, transcript.durationMs);
  await meetings.updateStatus(meeting.id, MeetingStatus.ready);
  return meeting.id;
}
