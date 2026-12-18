import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:insato/core/models.dart';
import 'package:insato/minutes/content_export.dart';
import 'package:insato/minutes/content_prompt.dart';
import 'package:insato/minutes/export_service.dart';
import 'package:insato/minutes/minutes_backend.dart';
import 'package:insato/minutes/minutes_generator.dart';

class _Backend implements MinutesBackend {
  _Backend(this.answer);
  final String answer;
  MinutesBackendRequest? last;

  @override
  String get displayName => 'Fake';
  @override
  String get engineId => 'fake';
  @override
  bool get sendsDataOffDevice => false;
  @override
  void close() {}
  @override
  Future<MinutesBackendResult> generateStructured(
    MinutesBackendRequest request, {
    MinutesBackendProgressCallback? onProgress,
  }) async {
    last = request;
    return MinutesBackendResult(text: answer, model: 'fake-1');
  }
}

TranscriptSegment seg(int i, int start, String text) => TranscriptSegment(
  id: 's$i',
  meetingId: 'm',
  index: i,
  startMs: start,
  endMs: start + 3000,
  text: text,
  speakerId: 'a',
);

final speakers = {
  'a': Speaker(
    id: 'a',
    name: 'خالد',
    colorValue: 0,
    isNamedByUser: true,
    createdAt: DateTime.utc(2026),
  ),
};

Meeting meetingOf(ContentType? t) => Meeting(
  id: 'm',
  title: 'سهرة الخميس',
  createdAt: DateTime(2026, 12, 3, 21),
  status: MeetingStatus.ready,
  durationMs: 3600000,
  context: MeetingContext(contentType: t?.id),
);

void main() {
  test('every non-meeting type has a strict schema; meetings have none', () {
    for (final t in ContentType.values) {
      final spec = contentSpecFor(t);
      if (t.isMeeting) {
        expect(spec, isNull);
        continue;
      }
      final schema = contentJsonSchema(spec!);
      void strict(Object? node) {
        if (node is Map) {
          if (node['type'] == 'object') {
            expect(node['additionalProperties'], false);
            expect((node['required'] as List).toSet(),
                (node['properties'] as Map).keys.toSet());
          }
          node.values.forEach(strict);
        } else if (node is List) {
          node.forEach(strict);
        }
      }

      strict(schema);
      final secs = (schema['properties'] as Map)['sections'] as Map;
      expect((secs['properties'] as Map).keys,
          [for (final s in spec.sections) s.key]);
      final prompt = contentSystemPrompt(spec);
      for (final s in spec.sections) {
        expect(prompt, contains(s.titleAr));
      }
    }
  });

  test('a conversation is never written as minutes', () {
    final p = contentSystemPrompt(contentSpecFor(ContentType.conversation)!);
    expect(p, contains('Do NOT write minutes'));
    expect(p, contains('no decisions, tasks, quorum'));
  });

  test('the engine uses the type prompt and parses sections', () async {
    final backend = _Backend(jsonEncode({
      'title': 'سهرة جميلة',
      'summary': 'تحدث الأصدقاء عن السفر.',
      'participants': ['خالد'],
      'languages_detected': ['العربية'],
      'sections': {
        'topics': [
          {'title': 'السفر', 'text': 'رحلة إلى الجبل', 'evidence': [0, 99]},
        ],
        'highlights': [
          {'text': 'نكتة عن الطريق', 'speaker': 'خالد', 'evidence': [1]},
          {'text': '', 'speaker': null, 'evidence': []},
        ],
        'remember': [],
      },
    }));
    final engine = StructuredMinutesEngine(
      backend: backend,
      clock: () => DateTime.utc(2026, 12, 4),
    );
    final out = await engine.generate(
      meeting: meetingOf(ContentType.conversation),
      segments: [seg(0, 0, 'سافرنا إلى الجبل'), seg(1, 4000, 'ههه')],
      speakersById: speakers,
    );
    expect(backend.last!.system, contains('سهرة وسمر'));
    expect(backend.last!.user, contains('Recording type: محادثة / سهرة وسمر'));
    expect(backend.last!.context, isNull);
    expect(out.contentType, 'conversation');
    expect(out.isContentOutput, isTrue);
    expect(out.decisions, isEmpty);
    expect(out.actionItems, isEmpty);
    expect(out.sections.map((s) => s.key), ['topics', 'highlights', 'remember']);
    expect(out.sections.first.items.single.evidence, [0]);
    expect(out.sections[1].items, hasLength(1));
    expect(out.model, 'fake-1');

    // Stored and read back.
    final back = Minutes.fromJson(out.toJson());
    expect(back.sections[1].items.single.speaker, 'خالد');
    expect(back.contentType, 'conversation');
  });

  test('chapters get their times (or their first evidence line)', () {
    final spec = contentSpecFor(ContentType.media)!;
    final m = parseContentAnswer(
      {
        'title': 't',
        'summary': 's',
        'participants': [],
        'languages_detected': [],
        'sections': {
          'chapters': [
            {'title': 'ثانٍ', 'start': '00:10:00', 'text': 'x', 'evidence': []},
            {'title': 'أول', 'start': 'bad', 'text': 'y', 'evidence': [3]},
          ],
          'key_points': [],
          'key_quotes': [
            {'text': 'q', 'speaker': 'a', 'start': '1:05', 'evidence': []},
          ],
        },
      },
      spec: spec,
      generatedAt: DateTime.utc(2026),
      model: 'm',
      segmentStartMs: {3: 42000},
    );
    final ch = m.sections.first.items;
    expect([for (final c in ch) c.title], ['أول', 'ثانٍ']);
    expect(ch.first.atMs, 42000);
    expect(ch.last.atMs, 600000);
    expect(m.sections.last.items.single.atMs, 65000);
  });

  test('meeting minutes keep the v1.2 JSON shape (approval hashes)', () {
    final m = Minutes(
      title: 't',
      summary: 's',
      attendees: const [],
      topics: const [],
      decisions: const [],
      actionItems: const [],
      openQuestions: const [],
      languagesDetected: const [],
      generatedAt: DateTime.utc(2026),
      model: 'x',
    );
    expect(m.contentJson().containsKey('content_type'), isFalse);
    expect(m.contentJson().containsKey('sections'), isFalse);
    expect(m.isContentOutput, isFalse);
  });

  group('exports of a non-meeting output', () {
    final minutes = Minutes(
      title: 'محاضرة الجبر',
      summary: 'شرح المصفوفات.',
      attendees: const ['د. سعاد'],
      topics: const [],
      decisions: const [],
      actionItems: const [],
      openQuestions: const [],
      languagesDetected: const ['العربية'],
      generatedAt: DateTime.utc(2026),
      model: 'x',
      contentType: 'lecture',
      sections: const [
        ContentSection(key: 'outline', title: 'مخطط المحاضرة', items: [
          ContentItem(title: 'مقدمة', text: 'تعريف المصفوفة'),
        ]),
        ContentSection(key: 'definitions', title: 'التعريفات والمصطلحات', items: [
          ContentItem(title: 'المصفوفة', text: 'جدول أعداد'),
        ]),
        ContentSection(key: 'questions', title: 'الأسئلة', items: []),
      ],
    );
    final meeting = meetingOf(ContentType.lecture);

    test('outline: no meeting sections, type in the title block', () {
      final blocks = contentOutline(meeting, minutes);
      expect((blocks.first as ContentTitleBlock).kicker, 'ملخّص المحاضرة');
      final headings = [
        for (final b in blocks)
          if (b is ContentHeadingBlock) b.text,
      ];
      expect(headings, ['الملخّص', 'المشاركون', 'مخطط المحاضرة',
          'التعريفات والمصطلحات', 'الأسئلة']);
    });

    test('Markdown and plain text', () {
      final svc = ExportService();
      final md = svc.toMarkdown(meeting, minutes, speakers);
      expect(md, startsWith('# ملخّص المحاضرة: محاضرة الجبر'));
      expect(md, contains('1. مقدمة: تعريف المصفوفة'));
      expect(md, isNot(contains('القرارات')));
      expect(md, isNot(contains('محضر اجتماع')));
      final txt = svc.toPlainText(meeting, minutes, speakers);
      expect(txt, contains('▪ التعريفات والمصطلحات'));
      expect(txt, contains('لا شيء مذكور.'));
    });

    test('item lines', () {
      expect(
        contentItemLine(const ContentItem(
          text: 'نص', title: 'فصل', atMs: 65000, speaker: 'ليلى')),
        '[00:01:05] فصل: نص — ليلى',
      );
    });
  });

  group('suggestContentType', () {
    test('keywords decide; no evidence stays a meeting', () {
      expect(
        suggestContentType(transcript: 'جملة عادية', speakerCount: 1),
        ContentType.teamMeeting,
      );
      expect(
        suggestContentType(
            transcript: 'النصاب مكتمل وننتقل إلى جدول الأعمال', speakerCount: 5),
        ContentType.officialMeeting,
      );
      expect(
        suggestContentType(
            transcript: 'ههه تذكرون لما سافرنا؟ والله سالفة', speakerCount: 4),
        ContentType.conversation,
      );
      expect(
        suggestContentType(
            transcript: 'في هذه المحاضرة نعرّف المصفوفة، تعريف', speakerCount: 1),
        ContentType.lecture,
      );
      expect(
        suggestContentType(transcript: 'كلام', speakerCount: 2, fromVideo: true),
        ContentType.media,
      );
      expect(
        suggestContentType(transcript: 'x', speakerCount: 2, isCall: true),
        ContentType.call,
      );
    });
  });
}
