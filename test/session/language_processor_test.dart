// Meeting-language policy processors (restrict-and-retry, detect-once
// lock), the speech override storage, the transcript language label and
// the spoken-language multi-select widget.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:insato/core/models.dart';
import 'package:insato/data/meeting_speech_prefs.dart';
import 'package:insato/data/secure_settings.dart';
import 'package:insato/session/language_processor.dart';
import 'package:insato/session/meeting_session_controller.dart';
import 'package:insato/speech/arabic_dialects.dart';
import 'package:insato/speech/language_policy.dart';
import 'package:insato/ui/strings_ar.dart';
import 'package:insato/ui/transcription_strings.dart';
import 'package:insato/ui/widgets/speech_settings.dart';
import 'package:material_ui/material_ui.dart';

SpeechSegment seg(int index, int ms) => SpeechSegment(
  index: index,
  startMs: index * 10000,
  samples: Float32List(ms * kSampleRate ~/ 1000),
);

/// Scripted processor: `script(segmentIndex, hint)` gives the ASR result.
class _Scripted implements LanguageAwareProcessor {
  _Scripted(this.script);
  final AsrResult Function(int index, String? hint) script;
  final List<(int, String?, bool)> calls = [];

  @override
  int get pendingCount => 0;

  @override
  Future<ProcessedSegment> process(SpeechSegment segment) =>
      processWith(segment);

  @override
  Future<ProcessedSegment> processWith(
    SpeechSegment segment, {
    String? languageHint,
    bool embed = true,
  }) async {
    calls.add((segment.index, languageHint, embed));
    return ProcessedSegment(
      index: segment.index,
      startMs: segment.startMs,
      endMs: segment.endMs,
      asr: script(segment.index, languageHint),
      embedding: embed ? Float32List.fromList([1, 0]) : null,
    );
  }

  @override
  Future<void> dispose({bool waitForPending = false}) async {}
}

void main() {
  group('RestrictedLanguageProcessor', () {
    test('accepted detection: one decode, label from the script', () async {
      final inner = _Scripted(
        (i, h) => const AsrResult(text: 'سوف نقوم بالعمل غداً', language: 'en'),
      );
      final p = RestrictedLanguageProcessor(
        inner,
        LanguageRestriction(['ar', 'en']),
      );
      final r = await p.process(seg(0, 4000));
      expect(r.asr.language, 'ar');
      expect(inner.calls, [(0, null, true)]);
    });

    test('Latin hallucination → re-decoded in the primary language', () async {
      final inner = _Scripted(
        (i, h) => h == null
            ? const AsrResult(text: 'Leash na fasta', language: 'fr')
            : h == 'ar'
            ? const AsrResult(text: 'ليش ما فاتت', language: 'ar')
            : const AsrResult(text: 'Leash', language: 'en'),
      );
      final p = RestrictedLanguageProcessor(
        inner,
        LanguageRestriction(['ar', 'en']),
      );
      final r = await p.process(seg(0, 3000));
      expect(r.asr.text, 'ليش ما فاتت');
      expect(r.asr.language, 'ar');
      // The retry reuses the first decode's embedding.
      expect(r.embedding, isNotNull);
      expect(inner.calls, [(0, null, true), (0, 'ar', false)]);
    });

    test('primary fails → the other languages are tried, best kept', () async {
      final inner = _Scripted(
        (i, h) => switch (h) {
          null => const AsrResult(text: 'xx', language: 'de'),
          'ar' => const AsrResult(text: '', rejection: AsrRejection.noText),
          _ => const AsrResult(text: 'we finish the report', language: 'en'),
        },
      );
      final restriction = LanguageRestriction(['ar', 'en']);
      final p = RestrictedLanguageProcessor(inner, restriction);
      final r = await p.process(seg(0, 3000));
      expect(r.asr.text, 'we finish the report');
      expect(r.asr.language, 'en');
      expect(restriction.previous, 'en');
    });
  });

  group('LockedLanguageProcessor', () {
    test('detects once over the first speech, then forces it', () async {
      final inner = _Scripted(
        (i, h) => i == -1
            ? const AsrResult(text: 'سوف نقوم بالعمل', language: 'en')
            : AsrResult(text: 'نص $i', language: h),
      );
      final p = LockedLanguageProcessor(
        inner,
        detectWindowMs: 5000,
        idle: const Duration(milliseconds: 10),
      );
      final a = p.process(seg(0, 3000));
      final b = p.process(seg(1, 3000)); // 6 s ≥ 5 s → detection.
      final ra = await a;
      final rb = await b;
      expect(p.lock.locked, 'ar');
      expect(ra.asr.text, 'نص 0');
      expect(rb.asr.language, 'ar');
      expect(inner.calls.first, (-1, null, false));
      expect(inner.calls.skip(1).map((c) => c.$2), ['ar', 'ar']);
    });

    test('idle timer detects with less speech', () async {
      final inner = _Scripted(
        (i, h) => const AsrResult(text: 'نعم أكيد', language: 'ar'),
      );
      final p = LockedLanguageProcessor(
        inner,
        idle: const Duration(milliseconds: 10),
      );
      final r = await p.process(seg(0, 1000));
      expect(r.asr.text, 'نعم أكيد');
      expect(p.lock.locked, 'ar');
    });

    test('long segments detect; a disputed one is re-decoded', () async {
      final inner = _Scripted(
        (i, h) => h == null && i >= 0
            ? const AsrResult(
                text: "I don't know what I'm saying",
                language: 'en',
              )
            : const AsrResult(text: 'ما بعرف شو عم بحكي هلق', language: 'ar'),
      );
      final lock = LanguageLock()..force('ar');
      final p = LockedLanguageProcessor(inner, lock: lock);
      final r = await p.process(seg(0, 6000));
      expect(r.asr.text, 'ما بعرف شو عم بحكي هلق');
      expect(lock.locked, 'ar');
      final r2 = await p.process(seg(1, 6000));
      expect(r2.asr.language, 'ar');
      expect(lock.locked, 'ar');
    });
  });

  test('applyLanguagePolicy picks the wrapper', () {
    final inner = _Scripted((i, h) => const AsrResult(text: ''));
    expect(identical(applyLanguagePolicy(inner, ['ar']), inner), isTrue);
    expect(applyLanguagePolicy(inner, const []), isA<LockedLanguageProcessor>());
    expect(
      applyLanguagePolicy(inner, ['ar', 'en']),
      isA<RestrictedLanguageProcessor>(),
    );
  });

  test('SessionEngineRequest languages', () {
    const one = SessionEngineRequest(
      asrEngine: 'local',
      whisperModelId: 'x',
      languageHint: 'ar',
    );
    expect(one.spokenLanguages, ['ar']);
    expect(one.languageHint, 'ar');
    final multi = one.withOverrides(spokenLanguages: ['ar', 'en']);
    expect(multi.languageHint, isNull);
    expect(one.withOverrides(clearLanguageHint: true).spokenLanguages, isEmpty);
    final r = SessionEngineRequest.fromSettings(
      const AppSettingsData(spokenLanguages: ['ar', 'fr']),
      dialect: ArabicDialect.libyan,
    );
    expect(r.spokenLanguages, ['ar', 'fr']);
    expect(r.dialect, ArabicDialect.libyan);
    expect(pickFastDraftModelId('whisper-turbo', (id) => true), 'whisper-small');
    expect(pickFastDraftModelId('whisper-turbo', (id) => false), 'whisper-turbo');
  });

  test('MeetingSpeechOverride encode / decode', () {
    const o = MeetingSpeechOverride(
      languages: ['ar', 'en'],
      dialect: ArabicDialect.sudanese,
    );
    expect(MeetingSpeechOverride.decode(o.encode()), o);
    const any = MeetingSpeechOverride(languages: []);
    expect(MeetingSpeechOverride.decode(any.encode()).languages, isEmpty);
    expect(MeetingSpeechOverride.decode('junk').isEmpty, isTrue);
    expect(
      o.languagesFor(const AppSettingsData()),
      ['ar', 'en'],
    );
    expect(
      MeetingSpeechOverride.none.dialectFor(
        const AppSettingsData(meetingDialect: 'yemeni'),
      ),
      ArabicDialect.yemeni,
    );
  });

  test('transcript label shows the dialect, never English for Arabic', () {
    expect(
      AsrS.segmentLanguageLabel('ar-egyptian', S.languageName),
      ArabicDialect.egyptian.labelAr,
    );
    expect(AsrS.segmentLanguageLabel('ar', S.languageName), isNull);
    expect(AsrS.segmentLanguageLabel('en', S.languageName), 'الإنجليزية');
    expect(AsrS.segmentLanguageLabel(null, S.languageName), isNull);
  });

  testWidgets('SpokenLanguagesSelector: add, make primary, remove, any', (
    t,
  ) async {
    var selected = <String>['ar'];
    Widget app() => MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SpokenLanguagesSelector(
              selected: selected,
              onChanged: (v) => setState(() => selected = v),
            ),
          ),
        ),
      ),
    );
    await t.pumpWidget(app());
    expect(find.text('العربية (${AsrS.primary})'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('lang-add-en')));
    await t.pump();
    expect(selected, ['ar', 'en']);
    await t.tap(find.byKey(const ValueKey('lang-selected-en')));
    await t.pump();
    expect(selected, ['en', 'ar']);
    // Remove Arabic (the delete icon of its chip).
    await t.tap(find.byTooltip(AsrS.removeLanguage).last);
    await t.pump();
    expect(selected, ['en']);
    await t.tap(find.byKey(const ValueKey('lang-any')));
    await t.pump();
    expect(selected, isEmpty);
    expect(find.text(AsrS.anyLanguageHelper), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('lang-add-fr')));
    await t.pump();
    expect(selected, ['fr']);
  });
}
