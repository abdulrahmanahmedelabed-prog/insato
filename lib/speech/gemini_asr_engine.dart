// Gemini audio transcription (free tier; same API key and privacy notice as
// the Gemini minutes engine). Benchmarks put Gemini far ahead of Whisper on
// colloquial Arabic dialects, so it is the most accurate free option.
//
// Request (`generateContent`, see `minutes/gemini_client.dart`): the user
// turn interleaves a text label per segment («Clip 3 (4.2 s):») with the
// segment's audio as `inlineData` (`mimeType: audio/wav`, base64 16-bit PCM
// WAV at 16 kHz). Windows of ~45–110 s of speech (≈ 3.5 MB of WAV, 4.7 MB
// base64) stay far below the 20 MB inline-request limit, so the Files API
// is never needed. The answer is strict JSON (`responseJsonSchema`): one
// entry per clip index with the verbatim text in the spoken language and
// dialect, an `unintelligible` flag, the language and the dialect.
//
// Free-tier limits: requests are sent one window at a time (the final pass
// queues them); a per-minute 429 is waited out by the client (≤ 65 s), a
// daily quota raises [CloudAsrQuotaExhaustedException] so the final pass
// falls back (Groq Whisper, else the on-device draft stays). Transcription
// keeps its own rate gate: Gemini's free quotas are per model, and the
// transcription model differs from the minutes model.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/errors.dart';
import '../core/interfaces.dart';
import '../core/models.dart';
import '../minutes/gemini_client.dart';
import '../minutes/json_repair.dart';
import 'arabic_dialects.dart';
import 'cloud_asr_engine.dart'
    show ApiKeyProvider, CloudAsrQuotaExhaustedException, encodeWav16;
import 'final_pass.dart';
import 'language_policy.dart';
import 'sherpa_asr_engine.dart'
    show WhisperOutputFilter, normalizeLanguageCode, prepareForWhisper, rmsDbfs;

/// Gemini model of transcription: the newest Flash (audio understanding is
/// markedly better than Flash-Lite; it has its own free quota).
const String kGeminiTranscriptionModel = 'gemini-flash-latest';

/// Rate gate of Gemini transcription requests (separate from minutes).
final GeminiRateGate geminiAsrRateGate = GeminiRateGate();

/// English name of a language code for the prompt.
String _englishLanguageName(String code) => switch (code) {
  'ar' => 'Arabic',
  'en' => 'English',
  'fr' => 'French',
  'es' => 'Spanish',
  'de' => 'German',
  'tr' => 'Turkish',
  'fa' => 'Persian',
  'ur' => 'Urdu',
  'hi' => 'Hindi',
  'zh' => 'Chinese',
  'ru' => 'Russian',
  'it' => 'Italian',
  'pt' => 'Portuguese',
  'id' => 'Indonesian',
  'ms' => 'Malay',
  'ja' => 'Japanese',
  'ko' => 'Korean',
  'ku' => 'Kurdish',
  'he' => 'Hebrew',
  _ => code,
};

/// The system instruction of a transcription request.
///
/// [languages] are the allowed spoken languages (first = primary; empty =
/// any), [dialect] the Arabic dialect of the meeting, [keyterms] glossary
/// terms and names (spelling hints).
String buildGeminiTranscriptionSystem({
  required List<String> languages,
  ArabicDialect dialect = ArabicDialect.auto,
  List<String> keyterms = const [],
}) {
  final b = StringBuffer()
    ..writeln(
      'You are a meticulous verbatim transcriber of recorded speech. '
      'Colloquial Arabic dialects are your specialty.',
    )
    ..writeln(
      'You receive numbered audio clips of one recording, in chronological '
      'order (consecutive speech; speakers may change between clips). For '
      'EACH clip write exactly what was said.',
    )
    ..writeln()
    ..writeln('Rules:')
    ..writeln(
      '- TRANSCRIBE, NEVER TRANSLATE. Every word stays in the language it '
      'was spoken in, in that language\'s own script. Arabic speech is '
      'written in Arabic script; never output English (or a Latin '
      'transliteration) for Arabic speech.',
    )
    ..writeln(
      '- Write the dialect as spoken. Never normalise it to Modern Standard '
      'Arabic and never "correct" it: keep dialect words, spellings, '
      'negation forms (مش، مو، ماكو، موش، ما…ش as in مابعرفش), pronouns, '
      'verb prefixes and future markers (بدّي، عم، رح، ح، با، ب، غادي) and '
      'dialect letters (ڤ، چ، ڨ، ڭ، گ) when that sound is spoken.',
    )
    ..writeln(
      '- Code-switching is normal: keep English or French words exactly as '
      'spoken inside an Arabic sentence (e.g. «خلّينا نعمل meeting بكرة»).',
    )
    ..writeln(
      '- Do not summarise, paraphrase, reorder, complete cut-off words, fix '
      'grammar, add speaker names, timestamps or descriptions of sounds.',
    )
    ..writeln(
      '- Never invent text. If a clip has no intelligible speech (noise, '
      'music, mumbling, too quiet), set "unintelligible": true and put in '
      '"text" only the words you are sure of (or nothing). Never output '
      'subtitle or channel phrases such as "thanks for watching" or '
      '«اشتركوا في القناة» unless they were clearly said.',
    )
    ..writeln(
      '- "language": the ISO-639-1 code of the language mostly spoken in '
      'the clip.',
    )
    ..writeln(
      '- "dialect": for Arabic speech one of ${[for (final d in ArabicDialect.values) if (d.isConcrete) d.code].join(', ')} '
      '("unknown" if unsure); for other languages "none".',
    )
    ..writeln();
  if (languages.isEmpty) {
    b.writeln('Spoken languages: any (Arabic is the most likely).');
  } else {
    final names = [for (final l in languages) _englishLanguageName(l)];
    b.writeln(
      languages.length == 1
          ? 'Spoken language: ${names.first}.'
          : 'Spoken languages (the speakers use only these; ${names.first} '
                'is the main one): ${names.join(', ')}. Transcribe each '
                'utterance verbatim in whichever of these languages it was '
                'spoken in.',
    );
  }
  if (languages.isEmpty || languages.contains('ar')) {
    if (dialect.isConcrete && dialect != ArabicDialect.msa) {
      b.writeln(
        'Arabic dialect of the speakers: ${dialect.code} '
        '(${dialect.labelAr}). Typical markers: ${kDialectMarkers[dialect]}.',
      );
    } else if (dialect == ArabicDialect.msa) {
      b.writeln(
        'The speakers mostly use Modern Standard Arabic; still write any '
        'dialect words exactly as spoken.',
      );
    } else {
      b.writeln(
        'The Arabic dialect is not known in advance; it may be any of: '
        'Palestinian/Gazan, Levantine, Egyptian, Gulf/Saudi, Iraqi, Yemeni, '
        'Sudanese, Libyan, Tunisian, Algerian, Moroccan, or Standard Arabic. '
        'Recognise it from the speech and write it as spoken. Markers:',
      );
      for (final e in kDialectMarkers.entries) {
        b.writeln('  * ${e.value}');
      }
    }
  }
  final terms = <String>[];
  for (final t in keyterms) {
    final x = t.trim();
    if (x.isNotEmpty && !terms.contains(x)) terms.add(x);
    if (terms.length >= 60) break;
  }
  if (terms.isNotEmpty) {
    b.writeln(
      'Names and terms that may occur (use these spellings when you hear '
      'them; never insert them otherwise): ${terms.join('، ')}.',
    );
  }
  return b.toString().trim();
}

/// JSON schema of the answer for [count] clips.
Map<String, dynamic> geminiTranscriptionSchema() => {
  'type': 'object',
  'properties': {
    'segments': {
      'type': 'array',
      'items': {
        'type': 'object',
        'properties': {
          'index': {'type': 'integer'},
          'text': {'type': 'string'},
          'unintelligible': {'type': 'boolean'},
          'language': {'type': 'string'},
          'dialect': {'type': 'string'},
        },
        'required': ['index', 'text', 'unintelligible', 'language', 'dialect'],
        'additionalProperties': false,
      },
    },
  },
  'required': ['segments'],
  'additionalProperties': false,
};

/// The user-turn parts of a request: per segment a text label and the WAV
/// audio (inline, base64).
List<Map<String, dynamic>> buildGeminiAudioParts(List<SpeechSegment> segs) => [
  for (var i = 0; i < segs.length; i++) ...[
    {
      'text':
          'Clip $i (${(segs[i].durationMs / 1000).toStringAsFixed(1)} s):',
    },
    {
      'inlineData': {
        'mimeType': 'audio/wav',
        'data': base64Encode(
          encodeWav16(prepareForWhisper(segs[i].samples, minSeconds: 0)),
        ),
      },
    },
  ],
];

/// The user text after the clips.
String geminiTranscriptionUserText(int count) =>
    'Transcribe each of the $count clips above (indices 0 to ${count - 1}). '
    'Return one JSON object {"segments": [...]} with exactly one entry per '
    'clip index.';

/// Parses and validates a transcription answer for [segments] (the clips
/// in order). Returns one result per clip (null when the clip is missing
/// from the answer). Validation:
///
/// * unknown / duplicate indices are ignored;
/// * text passes the Whisper hallucination filter;
/// * `unintelligible` → [AsrRejection.noText] (kept as unintelligible
///   speech, with the sure words as its guess);
/// * far more text than the clip can hold (> 30 characters per second) is
///   a hallucination → [AsrRejection.filtered];
/// * Latin-only text when only Arabic is allowed is a translation /
///   transliteration → [AsrRejection.filtered];
/// * the language label follows the text's script; Arabic text carries
///   the dialect (`ar-egyptian`; [dialect] when the answer gives none).
///
/// Throws [FormatException] when the answer is not a JSON object with a
/// `segments` list.
List<AsrResult?> parseGeminiTranscription(
  String answer,
  List<SpeechSegment> segments, {
  List<String> languages = const ['ar'],
  ArabicDialect dialect = ArabicDialect.auto,
}) {
  final j = decodeJsonObjectTolerant(answer);
  final list = j?['segments'];
  if (list is! List) {
    throw const FormatException('Gemini transcription: no segments list');
  }
  final out = List<AsrResult?>.filled(segments.length, null);
  final onlyArabic = languages.length == 1 && languages.first == 'ar';
  for (final e in list) {
    if (e is! Map) continue;
    final idx = e['index'];
    if (idx is! num) continue;
    final i = idx.toInt();
    if (i < 0 || i >= segments.length || out[i] != null) continue;
    final raw = (e['text'] is String ? e['text'] as String : '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final reported = normalizeLanguageCode(
      e['language'] is String ? e['language'] as String : null,
    );
    final dialectOut =
        ArabicDialect.tryParse(e['dialect'] is String ? e['dialect'] as String : null) ??
        (dialect.isConcrete ? dialect : null);
    final text = WhisperOutputFilter.clean(raw);
    final forced = onlyArabic ? 'ar' : null;
    final lang =
        resolveSegmentLanguage(
          reported: reported,
          decodedWith: forced,
          text: text,
        ) ??
        (languages.isEmpty ? null : languages.first);
    final tag = dialectLanguageTag(lang, dialectOut);
    final unintelligible = e['unintelligible'] == true;
    final seconds = segments[i].durationMs / 1000;
    if (raw.isEmpty || unintelligible) {
      out[i] = AsrResult(
        text: unintelligible ? text : '',
        language: tag,
        rejection: AsrRejection.noText,
      );
      continue;
    }
    if (text.isEmpty ||
        text.length / (seconds < 0.5 ? 0.5 : seconds) > 30 ||
        isForeignScriptOutput(text: text, decodingLanguage: forced)) {
      out[i] = AsrResult(
        text: '',
        language: tag,
        rejection: AsrRejection.filtered,
      );
      continue;
    }
    out[i] = AsrResult(text: text, language: tag);
  }
  return out;
}

/// Maps a Gemini client error to the ASR error types.
InsatoException mapGeminiAsrError(Object e) {
  if (e is GeminiQuotaExceededException) {
    return CloudAsrQuotaExhaustedException(
      e.daily
          ? 'استُنفدت الحصة المجانية اليومية لتفريغ Gemini.'
          : 'بلغ تفريغ Gemini حدّ الطلبات المجاني مؤقتاً.',
      daily: e.daily,
      retryAfter: e.retryAfter,
      debugDetails: e.debugDetails,
    );
  }
  if (e is MissingApiKeyException) return e;
  if (e is InsatoException) {
    return AsrException(
      'تعذّر التفريغ عبر Gemini: ${e.messageAr}',
      debugDetails: e.debugDetails,
      cause: e,
    );
  }
  return AsrException(
    'تعذّر التفريغ عبر Gemini.',
    debugDetails: '$e',
    cause: e,
  );
}

/// Gemini transcription as a [BatchTranscriber] (and, one segment per
/// request, an [AsrEngine]).
class GeminiAsrEngine implements BatchTranscriber, AsrEngine {
  /// Creates the engine.
  GeminiAsrEngine({
    required this.apiKeyProvider,
    this.languages = const ['ar'],
    this.dialect = ArabicDialect.auto,
    this.keyterms = const [],
    this.models = const [kGeminiTranscriptionModel],
    this.maxBatchMs = 110000,
    http.Client? client,
    GeminiRateGate? gate,
    this._delay,
    this.minRmsDbfs = -60,
  }) : _http = client ?? http.Client(),
       _ownsHttp = client == null,
       _gate = gate ?? geminiAsrRateGate;

  /// Source of the Gemini API key.
  final ApiKeyProvider apiKeyProvider;

  /// Allowed spoken languages (first = primary; empty = any).
  final List<String> languages;

  /// Arabic dialect of the meeting.
  final ArabicDialect dialect;

  /// Glossary terms / names.
  final List<String> keyterms;

  /// Models to try, in order (a 404 moves to the next one).
  final List<String> models;

  @override
  final int maxBatchMs;

  /// Segments quieter than this are silence (no request).
  final double minRmsDbfs;

  final http.Client _http;
  final bool _ownsHttp;
  final GeminiRateGate _gate;
  final Future<void> Function(Duration)? _delay;
  int _model = 0;
  bool _disposed = false;

  @override
  String get name => 'gemini (cloud)';

  @override
  Future<void> initialize() async {
    await _key();
  }

  Future<String> _key() async {
    final k = (await apiKeyProvider())?.trim();
    if (k == null || k.isEmpty) {
      throw const MissingApiKeyException(
        'لم يُضبط مفتاح Gemini API بعد. أنشئ مفتاحاً مجانياً من Google AI '
        'Studio وأدخله في الإعدادات.',
      );
    }
    return k;
  }

  @override
  Future<AsrResult> transcribe(
    SpeechSegment segment, {
    String? languageHint,
  }) async {
    if (segment.samples.isEmpty || rmsDbfs(segment.samples) < minRmsDbfs) {
      return const AsrResult(text: '', rejection: AsrRejection.silence);
    }
    final r = await transcribeBatch([segment]);
    return r.first ?? const AsrResult(text: '', rejection: AsrRejection.noText);
  }

  @override
  Future<List<AsrResult?>> transcribeBatch(
    List<SpeechSegment> segments,
  ) async {
    if (_disposed) throw const AsrException('محرك تفريغ Gemini مُغلق.');
    if (segments.isEmpty) return const [];
    final key = await _key();
    final system = buildGeminiTranscriptionSystem(
      languages: languages,
      dialect: dialect,
      keyterms: keyterms,
    );
    final parts = buildGeminiAudioParts(segments);
    while (true) {
      final client = GeminiClient(
        apiKey: key,
        client: _http,
        model: models[_model],
        stream: false,
        maxAttempts: 3,
        idleTimeout: const Duration(minutes: 3),
        gate: _gate,
        delay: _delay,
      );
      try {
        final res = await client.generateStructured(
          system: system,
          user: geminiTranscriptionUserText(segments.length),
          schema: geminiTranscriptionSchema(),
          userParts: parts,
        );
        try {
          return parseGeminiTranscription(
            res.text,
            segments,
            languages: languages,
            dialect: dialect,
          );
        } on FormatException catch (e) {
          throw AsrException(
            'استجابة غير مفهومة من خدمة Gemini.',
            debugDetails: e.message,
            cause: e,
          );
        }
      } on GeminiModelNotFoundException {
        if (_model + 1 >= models.length) {
          throw const AsrException('نموذج Gemini للتفريغ غير متاح لهذا المفتاح.');
        }
        _model++;
      } on AsrException {
        rethrow;
      } on MinutesGenerationException catch (e) {
        throw mapGeminiAsrError(e);
      } on InsatoException catch (e) {
        throw mapGeminiAsrError(e);
      }
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (_ownsHttp) _http.close();
  }
}
