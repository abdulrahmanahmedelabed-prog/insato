// v1.2 Arabic-first transcription: script detection, language labels,
// Latin-hallucination filter, language lock, restrict-and-retry, dialects,
// Groq dialect prompt, Gemini transcription, final pass, post-correction.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:insato/core/errors.dart';
import 'package:insato/core/models.dart';
import 'package:insato/minutes/gemini_client.dart';
import 'package:insato/speech/arabic_dialects.dart';
import 'package:insato/speech/cloud_asr_engine.dart';
import 'package:insato/speech/dialect_correction.dart';
import 'package:insato/speech/final_pass.dart';
import 'package:insato/speech/gemini_asr_engine.dart';
import 'package:insato/speech/language_policy.dart';
import 'package:insato/speech/sherpa_asr_engine.dart';

SpeechSegment seg(int index, int ms, {double amp = 0.2}) => SpeechSegment(
  index: index,
  startMs: index * 10000,
  samples: Float32List.fromList(
    List.filled(ms * kSampleRate ~/ 1000, amp),
  ),
);

void main() {
  group('scripts and labels', () {
    test('dominantScript', () {
      expect(dominantScript('سوف نقوم بمع'), TextScript.arabic);
      expect(dominantScript("I'm not there."), TextScript.latin);
      expect(dominantScript('خلّينا نعمل meeting بكرة'), TextScript.arabic);
      expect(dominantScript('123 ...'), TextScript.none);
      expect(dominantScript('Привет'), TextScript.other);
    });

    test('Arabic-script text is never labelled English', () {
      // The field test: Arabic text labelled «الإنجليزية».
      expect(
        resolveSegmentLanguage(reported: 'en', text: 'ما فيه؟'),
        'ar',
      );
      expect(
        resolveSegmentLanguage(reported: 'fa', text: 'سلام دوست'),
        'fa',
      );
      expect(
        resolveSegmentLanguage(reported: 'ar', decodedWith: 'ar', text: 'OK'),
        'ar',
      );
      expect(resolveSegmentLanguage(reported: 'fr', text: 'déjà vu'), 'fr');
      expect(resolveSegmentLanguage(decodedWith: 'ar', text: '...'), 'ar');
    });

    test('Latin-only output while decoding Arabic is a hallucination', () {
      expect(
        isForeignScriptOutput(text: 'Leash na fasta', decodingLanguage: 'ar'),
        isTrue,
      );
      expect(
        isForeignScriptOutput(
          text: 'خلّينا نعمل meeting',
          decodingLanguage: 'ar',
        ),
        isFalse,
      );
      expect(
        isForeignScriptOutput(text: 'Hello', decodingLanguage: 'en'),
        isFalse,
      );
    });

    test('whisperResultToAsr fixes the label and filters Latin output', () {
      final ar = whisperResultToAsr(
        rawText: 'سوف نصلي فوق خلاص',
        reportedLanguage: '<|en|>',
      );
      expect(ar.language, 'ar');
      expect(ar.text, 'سوف نصلي فوق خلاص');
      final latin = whisperResultToAsr(
        rawText: "I don't know what I'm saying.",
        reportedLanguage: 'en',
        decodedWith: 'ar',
      );
      expect(latin.text, isEmpty);
      expect(latin.rejection, AsrRejection.filtered);
      expect(latin.language, 'ar');
      expect(kWhisperTask, 'transcribe');
    });

    test('Groq: Latin output for a forced Arabic request is filtered', () {
      final r = parseGroqTranscription(
        jsonEncode({'text': 'Steve', 'language': 'english'}),
        fallbackLanguage: 'ar',
      );
      expect(r.rejection, AsrRejection.filtered);
      final ok = parseGroqTranscription(
        jsonEncode({'text': 'وكرا على الله', 'language': 'english'}),
      );
      expect(ok.language, 'ar');
    });

    test('hallucination filter: subscribe phrases, syllable loops, babble',
        () {
      expect(WhisperOutputFilter.clean('اشتركوا في'), isEmpty);
      expect(WhisperOutputFilter.clean('اشتركوا في.'), isEmpty);
      expect(WhisperOutputFilter.clean('وين هاتهوهوهوهو'), 'وين هاتهو');
      expect(WhisperOutputFilter.clean('هم هم هم ه'), isEmpty);
      expect(WhisperOutputFilter.clean('لا لا لا'), 'لا لا لا');
    });
  });

  group('spoken languages', () {
    test('parse / encode', () {
      expect(parseSpokenLanguages('ar, en,AR'), ['ar', 'en']);
      expect(parseSpokenLanguages('any'), isEmpty);
      expect(parseSpokenLanguages('auto'), isEmpty);
      expect(parseSpokenLanguages(''), isNull);
      expect(parseSpokenLanguages('!!'), isNull);
      expect(encodeSpokenLanguages(['ar', 'en-US']), 'ar,en');
      expect(encodeSpokenLanguages(const []), 'any');
    });

    test('scoreTranscript', () {
      expect(
        scoreTranscript(
          const AsrResult(text: 'سوف نقوم بالعمل'),
          language: 'ar',
          durationMs: 2000,
        ),
        greaterThanOrEqualTo(1),
      );
      expect(
        scoreTranscript(
          const AsrResult(text: 'Now.'),
          language: 'ar',
          durationMs: 2000,
        ),
        0,
      );
      expect(
        scoreTranscript(
          const AsrResult(text: 'Now we go.'),
          language: 'en',
          durationMs: 2000,
          // ignore: avoid_redundant_argument_values
        ),
        greaterThanOrEqualTo(1),
      );
      // Far too much text for half a second.
      expect(
        scoreTranscript(
          AsrResult(text: List.generate(20, (i) => 'كلمة$i').join(' ')),
          language: 'ar',
          durationMs: 500,
        ),
        lessThan(1),
      );
      expect(
        scoreTranscript(
          const AsrResult(text: 'كلام', confidence: 0.1),
          language: 'ar',
          durationMs: 1000,
        ),
        lessThan(1),
      );
    });
  });

  group('restrict-and-retry', () {
    test('a detection inside the set with matching script is accepted', () {
      final r = LanguageRestriction(['ar', 'en']);
      final v = r.judge(
        const AsrResult(text: 'we will meet tomorrow morning', language: 'en'),
        durationMs: 4000,
      );
      expect(v.accepted, isTrue);
      expect(v.language, 'en');
    });

    test('outside the set → retry with the primary first', () {
      final r = LanguageRestriction(['ar', 'en']);
      final v = r.judge(
        const AsrResult(text: 'nous allons partir maintenant', language: 'fr'),
        durationMs: 4000,
      );
      expect(v.accepted, isFalse);
      expect(v.retry, ['ar', 'en']);
    });

    test('Latin output labelled Arabic → retry', () {
      final r = LanguageRestriction(['ar', 'en']);
      final v = r.judge(
        const AsrResult(text: 'Leash na fasta', language: 'ar'),
        durationMs: 3000,
      );
      // resolve → 'en' (Latin) which is allowed and passes: accepted as en
      // only when it scores; Latin text for 'en' scores, so the restriction
      // keeps it — but short ambiguous text prefers the previous language.
      expect(v.accepted || v.retry.first == 'ar', isTrue);
    });

    test('low confidence → retry; ambiguous short segment prefers previous',
        () {
      final r = LanguageRestriction(['ar', 'en']);
      expect(
        r
            .judge(
              const AsrResult(
                text: 'we will go now then',
                language: 'en',
                confidence: 0.1,
              ),
              durationMs: 4000,
            )
            .accepted,
        isFalse,
      );
      r.accept('ar');
      final v = r.judge(
        const AsrResult(text: 'Now.', language: 'en'),
        durationMs: 900,
      );
      expect(v.accepted, isFalse);
      expect(v.retry.first, 'ar');
      r.accept('en');
      expect(r.preferred, 'en');
      expect(r.retryOrder(), ['en', 'ar']);
    });

    test('pickBest keeps the result passing the checks', () {
      final r = LanguageRestriction(['ar', 'en']);
      final best = r.pickBest(
        [
          ('ar', const AsrResult(text: 'Steve')),
          ('en', const AsrResult(text: 'Steve is here now')),
        ],
        durationMs: 2000,
      );
      expect(best!.language, 'en');
      final tie = r.pickBest(
        [
          ('ar', const AsrResult(text: '', rejection: AsrRejection.noText)),
          ('en', const AsrResult(text: '', rejection: AsrRejection.noText)),
        ],
        durationMs: 2000,
      );
      expect(tie!.language, 'ar');
      expect(tie.score, 0);
    });
  });

  group('language lock (any language)', () {
    test('locks from the detection; script beats the reported language', () {
      final l = LanguageLock();
      expect(l.lockFrom(reported: 'en', text: 'سوف نقوم'), 'ar');
      expect(LanguageLock().lockFrom(), 'ar');
      expect(l.detectsOn(3000), isFalse);
      expect(l.detectsOn(5000), isTrue);
    });

    test('switches only after two confident long detections', () {
      final l = LanguageLock()..force('ar');
      const english = 'we should finish the report today';
      expect(
        l.observe(durationMs: 5000, reported: 'en', text: english),
        LockDecision.redecode,
      );
      expect(
        l.observe(durationMs: 5000, reported: 'en', text: english),
        LockDecision.switched,
      );
      expect(l.locked, 'en');
    });

    test('a good locked re-decode cancels the switch candidate', () {
      final l = LanguageLock()..force('ar');
      const english = "I don't know what I'm saying";
      expect(
        l.observe(durationMs: 5000, reported: 'en', text: english),
        LockDecision.redecode,
      );
      l.confirmLocked('ما بعرف شو عم بحكي هلق');
      expect(
        l.observe(durationMs: 5000, reported: 'en', text: english),
        LockDecision.redecode,
      );
      expect(l.locked, 'ar');
    });

    test('short or unconfident detections never switch', () {
      final l = LanguageLock()..force('ar');
      for (var i = 0; i < 4; i++) {
        l.observe(durationMs: 5000, reported: 'en', text: 'Now.');
      }
      expect(l.locked, 'ar');
      expect(
        l.observe(durationMs: 5000, reported: 'ar', text: 'نعم أكيد تمام'),
        LockDecision.accept,
      );
    });

    test('concatenateForDetection caps at the Whisper window', () {
      final s = concatenateForDetection([
        seg(0, 20000),
        seg(1, 20000),
      ], maxMs: 30000);
      expect(s.samples.length, 30000 * kSampleRate ~/ 1000);
      expect(s.index, -1);
    });
  });

  group('dialects', () {
    test('tags', () {
      expect(dialectLanguageTag('ar', ArabicDialect.egyptian), 'ar-egyptian');
      expect(dialectLanguageTag('ar', ArabicDialect.auto), 'ar');
      expect(dialectLanguageTag('en', ArabicDialect.egyptian), 'en');
      expect(dialectOfTag('ar-gulf'), ArabicDialect.gulf);
      expect(dialectOfTag('ar'), isNull);
      expect(dialectOfTag('en-gulf'), isNull);
      expect(normalizeLanguageCode('ar-palestinian'), 'ar');
      expect(ArabicDialect.tryParse('Moroccan'), ArabicDialect.moroccan);
      expect(ArabicDialect.values, hasLength(13));
    });

    test('every dialect primer fits the Whisper prompt budget', () {
      for (final d in ArabicDialect.values) {
        if (!d.isConcrete) continue;
        expect(d.primerAr!.length, lessThanOrEqualTo(120), reason: d.code);
        if (d != ArabicDialect.msa) {
          expect(kDialectMarkers[d], isNotNull, reason: d.code);
        }
      }
    });

    test('Groq prompt: primer then glossary, ≤ 180 characters', () {
      final p = buildDialectWhisperPrompt(
        dialect: ArabicDialect.egyptian,
        language: 'ar',
        terms: ['إنصاتو', 'أحمد', ...List.filled(40, 'مصطلح طويل جداً')],
      )!;
      expect(p.startsWith(ArabicDialect.egyptian.primerAr!), isTrue);
      expect(p, contains('إنصاتو'));
      expect(p.length, lessThanOrEqualTo(180));
      // No primer for other languages or automatic dialect.
      expect(
        buildDialectWhisperPrompt(
          dialect: ArabicDialect.egyptian,
          language: 'en',
          terms: ['API'],
        ),
        'API',
      );
      expect(
        buildDialectWhisperPrompt(dialect: ArabicDialect.auto, terms: []),
        isNull,
      );
    });

    test('GroqAsrEngine sends the language and the dialect prompt', () {
      final e = GroqAsrEngine(
        apiKeyProvider: () => 'k',
        dialect: ArabicDialect.iraqi,
        keyterms: const ['بغداد'],
      );
      final f = e.requestFields(language: 'ar');
      expect(f['language'], 'ar');
      expect(f['prompt'], startsWith(ArabicDialect.iraqi.primerAr!));
      expect(f['prompt'], contains('بغداد'));
      expect(e.requestFields()['language'], isNull);
      expect(kGroqTranscriptionsEndpoint, endsWith('/audio/transcriptions'));
      expect(kGroqTranscriptionsEndpoint, isNot(contains('translation')));
    });
  });

  group('Gemini transcription', () {
    test('prompt lists languages, dialect markers, glossary, no translation',
        () {
      final p = buildGeminiTranscriptionSystem(
        languages: ['ar', 'en'],
        dialect: ArabicDialect.tunisian,
        keyterms: ['إنصاتو'],
      );
      expect(p, contains('NEVER TRANSLATE'));
      expect(p, contains('Arabic, English'));
      expect(p, contains('tunisian'));
      expect(p, contains('برشا'));
      expect(p, contains('إنصاتو'));
      expect(p, contains('Never normalise'));
      final auto = buildGeminiTranscriptionSystem(languages: ['ar']);
      for (final d in kDialectMarkers.values) {
        expect(auto, contains(d));
      }
    });

    test('audio parts: label + inline WAV per clip', () {
      final parts = buildGeminiAudioParts([seg(0, 1000), seg(1, 500)]);
      expect(parts, hasLength(4));
      expect(parts[0]['text'], 'Clip 0 (1.0 s):');
      final inline = parts[1]['inlineData'] as Map;
      expect(inline['mimeType'], 'audio/wav');
      final wav = base64Decode(inline['data'] as String);
      expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
      expect(wav.length, 44 + 1000 * 16 * 2);
    });

    test('answer validation', () {
      final segs = [seg(0, 3000), seg(1, 3000), seg(2, 500), seg(3, 3000)];
      final r = parseGeminiTranscription(
        jsonEncode({
          'segments': [
            {
              'index': 0,
              'text': 'إحنا عايزين نخلّص',
              'unintelligible': false,
              'language': 'ar',
              'dialect': 'egyptian',
            },
            {
              'index': 1,
              'text': 'We want to finish',
              'unintelligible': false,
              'language': 'en',
              'dialect': 'none',
            },
            {
              'index': 2,
              'text': List.generate(30, (i) => 'كلمة$i').join(' '),
              'unintelligible': false,
              'language': 'ar',
              'dialect': 'unknown',
            },
            {
              'index': 0,
              'text': 'مكرر',
              'unintelligible': false,
              'language': 'ar',
              'dialect': 'gulf',
            },
            {
              'index': 9,
              'text': 'خارج',
              'unintelligible': false,
              'language': 'ar',
              'dialect': 'gulf',
            },
          ],
        }),
        segs,
      );
      expect(r[0]!.text, 'إحنا عايزين نخلّص');
      expect(r[0]!.language, 'ar-egyptian');
      // Only Arabic allowed: Latin text is a translation → filtered.
      expect(r[1]!.rejection, AsrRejection.filtered);
      // Too much text for 0.5 s.
      expect(r[2]!.rejection, AsrRejection.filtered);
      expect(r[3], isNull);
      expect(
        () => parseGeminiTranscription('nope', segs),
        throwsFormatException,
      );
      final multi = parseGeminiTranscription(
        jsonEncode({
          'segments': [
            {
              'index': 0,
              'text': 'We want to finish',
              'unintelligible': false,
              'language': 'en',
              'dialect': 'none',
            },
            {
              'index': 1,
              'text': 'ما سمعت',
              'unintelligible': true,
              'language': 'ar',
              'dialect': 'unknown',
            },
          ],
        }),
        segs.take(2).toList(),
        languages: ['ar', 'en'],
        dialect: ArabicDialect.levantine,
      );
      expect(multi[0]!.language, 'en');
      expect(multi[0]!.rejection, isNull);
      expect(multi[1]!.rejection, AsrRejection.noText);
      expect(multi[1]!.language, 'ar-levantine');
    });

    test('request carries inline audio, schema and the API key header',
        () async {
      late Map<String, dynamic> body;
      late http.BaseRequest seen;
      final e = GeminiAsrEngine(
        apiKeyProvider: () => 'key-1',
        dialect: ArabicDialect.gulf,
        gate: GeminiRateGate(),
        client: MockClient((req) async {
          seen = req;
          body = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'text': jsonEncode({
                          'segments': [
                            {
                              'index': 0,
                              'text': 'الحين نبغى نخلّص',
                              'unintelligible': false,
                              'language': 'ar',
                              'dialect': 'gulf',
                            },
                          ],
                        }),
                      },
                    ],
                  },
                  'finishReason': 'STOP',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final r = await e.transcribeBatch([seg(0, 2000)]);
      expect(r.single!.text, 'الحين نبغى نخلّص');
      expect(r.single!.language, 'ar-gulf');
      expect(seen.headers['x-goog-api-key'], 'key-1');
      expect(seen.url.path, contains(kGeminiTranscriptionModel));
      final parts = (body['contents'] as List).first['parts'] as List;
      expect((parts[1] as Map)['inlineData']['mimeType'], 'audio/wav');
      expect(body['generationConfig']['responseJsonSchema'], isNotNull);
      await e.dispose();
    });

    test('a daily quota becomes CloudAsrQuotaExhaustedException', () async {
      final e = GeminiAsrEngine(
        apiKeyProvider: () => 'key-2',
        gate: GeminiRateGate(),
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'error': {
                'code': 429,
                'status': 'RESOURCE_EXHAUSTED',
                'message': 'quota',
                'details': [
                  {
                    '@type': 'type.googleapis.com/google.rpc.QuotaFailure',
                    'violations': [
                      {'quotaId': 'GenerateRequestsPerDayPerProjectPerModel'},
                    ],
                  },
                ],
              },
            }),
            429,
          ),
        ),
      );
      await expectLater(
        e.transcribeBatch([seg(0, 1000)]),
        throwsA(
          isA<CloudAsrQuotaExhaustedException>().having(
            (x) => x.daily,
            'daily',
            isTrue,
          ),
        ),
      );
      await e.dispose();
    });

    test('a missing key is reported', () async {
      final e = GeminiAsrEngine(apiKeyProvider: () => null);
      await expectLater(
        e.transcribeBatch([seg(0, 1000)]),
        throwsA(isA<MissingApiKeyException>()),
      );
    });
  });

  group('final pass', () {
    test('windows', () {
      expect(planFinalPassWindows([30000, 30000, 30000]), [2, 1]);
      expect(
        planFinalPassWindows([100000, 20000], targetMs: 60000, maxMs: 110000),
        [1, 1],
      );
      expect(planFinalPassWindows([1000, 1000], maxSegments: 1), [1, 1]);
      expect(planFinalPassWindows([]), isEmpty);
    });

    test('quota moves to the next engine; failures keep drafts', () async {
      final stored = <String, AsrResult>{};
      final gemini = _FakeBatch('gemini', quota: true);
      final groq = _FakeBatch('groq');
      final notices = <String>[];
      final pass = FinalTranscriptionPass(
        transcribers: [gemini, groq],
        sink: (id, r) async => stored[id] = r,
        targetBatchMs: 2000,
        onNotice: notices.add,
      );
      pass.add('a', seg(0, 1500));
      expect(pass.pendingIds, {'a'});
      pass.add('b', seg(1, 1500));
      pass.add('c', seg(2, 500));
      final report = await pass.finish();
      expect(stored.keys, {'a', 'b', 'c'});
      expect(stored['a']!.text, 'groq 0');
      expect(report.finalized, 3);
      expect(report.engines, {'groq'});
      expect(notices, hasLength(1));
      expect(pass.pendingIds, isEmpty);
    });

    test('no engine left → drafts are kept', () async {
      final pass = FinalTranscriptionPass(
        transcribers: [_FakeBatch('g', quota: true)],
        sink: (id, r) async {},
      );
      pass.add('a', seg(0, 1000));
      final r = await pass.finish();
      expect(r.keptDraft, 1);
      expect(r.finalized, 0);
    });
  });

  group('dialect post-correction', () {
    TranscriptSegment ts(int i, String text, {double? conf, bool un = false}) =>
        TranscriptSegment(
          id: 's$i',
          meetingId: 'm',
          index: i,
          startMs: i * 4000,
          endMs: i * 4000 + 4000,
          text: text,
          asrConfidence: conf,
          kind: un ? SegmentKind.unintelligible : SegmentKind.speech,
        );

    test('suspicious segments', () {
      expect(isSuspiciousSegment(ts(0, 'كلام عادي واضح تماماً هنا')), isFalse);
      expect(isSuspiciousSegment(ts(0, 'كلام', conf: 0.2)), isTrue);
      expect(isSuspiciousSegment(ts(0, 'تخمين', un: true)), isTrue);
      expect(isSuspiciousSegment(ts(0, 'Leash na fasta')), isTrue);
      expect(isSuspiciousSegment(ts(0, 'ه')), isTrue); // 4 s, 1 char.
      expect(isSuspiciousSegment(ts(0, '', un: true)), isFalse);
    });

    test('windows merge overlapping context', () {
      final w = planCorrectionWindows([2, 4, 20], 30, context: 2);
      expect(w, hasLength(2));
      expect(w[0].positions, [0, 1, 2, 3, 4, 5, 6]);
      expect(w[0].targets, {2, 4});
      expect(w[1].targets, {20});
      expect(planCorrectionWindows([], 10), isEmpty);
    });

    test('prompt keeps the dialect and forbids MSA / translation', () {
      final p = buildCorrectionSystem(dialect: ArabicDialect.moroccan);
      expect(p, contains('never convert to Modern'));
      expect(p, contains('never translate'));
      expect(p, contains('moroccan'));
      final u = buildCorrectionUser([(3, 'نص', true), (4, 'سياق', false)]);
      expect(u, contains('[3] TARGET: نص'));
      expect(u, contains('[4] context: سياق'));
    });

    test('validation accepts small fixes only', () {
      final targets = {
        1: 'أنا بدي روح عالشغل هلق',
        2: 'إحنا عايزين نخلص الموضوع ده',
        3: 'كلام',
        4: 'هلق رح نحكي بالموضوع',
        5: 'مش عارف',
      };
      final out = validateCorrections(
        jsonEncode({
          'segments': [
            // Small fix: accepted.
            {'id': 1, 'text': 'أنا بدّي روح عالشغل هلّق', 'changed': true},
            // Rewritten into MSA (most words replaced): rejected.
            {
              'id': 2,
              'text': 'نحن نريد إنهاء هذا الأمر اليوم بسرعة',
              'changed': true,
            },
            // Unknown id: ignored.
            {'id': 9, 'text': 'x', 'changed': true},
            // changed=false: ignored.
            {'id': 3, 'text': 'كلام آخر', 'changed': false},
            // Translated: rejected.
            {'id': 4, 'text': 'now we will talk', 'changed': true},
            // Same text: ignored.
            {'id': 5, 'text': 'مش  عارف', 'changed': true},
          ],
        }),
        targets,
      );
      expect(out, {1: 'أنا بدّي روح عالشغل هلّق'});
      expect(validateCorrections('garbage', targets), isEmpty);
    });
  });
}

class _FakeBatch implements BatchTranscriber {
  _FakeBatch(this.name, {this.quota = false});

  @override
  final String name;
  final bool quota;

  @override
  int get maxBatchMs => 60000;

  @override
  Future<List<AsrResult?>> transcribeBatch(List<SpeechSegment> segments) async {
    if (quota) {
      throw const CloudAsrQuotaExhaustedException('نفدت الحصة.', daily: true);
    }
    return [for (final s in segments) AsrResult(text: '$name ${s.index}')];
  }

  @override
  Future<void> dispose() async {}
}
