// Widgets of content types and link import: the type card and change flow,
// a non-meeting output and its tabs, the context page fields, the link
// dialog and the YouTube-without-Gemini message.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:insato/core/models.dart';
import 'package:insato/data/repositories.dart';
import 'package:insato/features/content_types/content_type_widgets.dart';
import 'package:insato/features/content_types/strings.dart';
import 'package:insato/features/context/context_logic.dart' show MeetingSetup;
import 'package:insato/features/context/meeting_context_page.dart';
import 'package:insato/features/context/strings.dart';
import 'package:insato/features/link_import/link_import_controller.dart';
import 'package:insato/features/link_import/link_import_ui.dart';
import 'package:insato/features/link_import/strings.dart';
import 'package:insato/features/tasks/tasks.dart' show TS;
import 'package:insato/ui/screens/meeting_detail_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

Minutes lectureOutput() => Minutes(
  title: 'محاضرة الجبر',
  summary: 'شرح المصفوفات وخصائصها.',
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
      ContentItem(title: 'مقدمة', text: 'تعريف المصفوفة', evidence: [0]),
    ]),
    ContentSection(key: 'questions', title: 'الأسئلة', items: []),
  ],
);

void main() {
  testWidgets('a lecture shows its output, its type and no meeting tabs',
      (t) async {
    setScreenSize(t, kPhone);
    final env = UiTestEnv();
    final seeded = await env.run(t, () async {
      final s = await seedMeeting(env, withMinutes: false);
      final repo = MeetingRepository(env.db);
      await repo.setContentType(s.meeting.id, ContentType.lecture);
      await repo.saveMinutes(s.meeting.id, lectureOutput());
      return s;
    });
    await pumpScreen(t, env, MeetingDetailScreen(meetingId: seeded.meeting.id));
    expect(find.text('ملخّص المحاضرة'), findsWidgets); // tab label
    expect(find.text(TS.tasksTitle), findsNothing);
    expect(find.text(CTS.current('محاضرة / درس')), findsOneWidget);
    expect(find.text('مخطط المحاضرة'), findsOneWidget);
    expect(find.text('1. مقدمة'), findsOneWidget);
    expect(find.text(CTS.emptySection), findsOneWidget);
    expect(find.text('القرارات'), findsNothing);
    await env.dispose(t);
  });

  testWidgets('changing the type stores it and offers to regenerate',
      (t) async {
    setScreenSize(t, kPhone);
    final env = UiTestEnv();
    final seeded = await env.run(t, () => seedMeeting(env));
    await pumpScreen(t, env, MeetingDetailScreen(meetingId: seeded.meeting.id));
    expect(find.text(TS.tasksTitle), findsOneWidget);
    await t.tap(find.text(CTS.change));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('type-conversation')));
    await settle(t);
    expect(find.text(CTS.regenerateOffer), findsOneWidget);
    await t.tap(find.text(CTS.later));
    await settle(t, rounds: 10);
    final m = await env.run(
      t,
      () => MeetingRepository(env.db).get(seeded.meeting.id),
    );
    expect(m!.type, ContentType.conversation);
    // Minutes written for a meeting no longer fit; consent reminder shown.
    expect(find.byKey(const ValueKey('conversation-consent')), findsOneWidget);
    expect(find.text(CTS.outputOfOtherType('اجتماع فريق')), findsOneWidget);
    expect(find.text(TS.tasksTitle), findsNothing);
    await env.dispose(t);
  });

  testWidgets('the context page sets type and speaker count', (t) async {
    setScreenSize(t, const Size(500, 1600));
    final env = UiTestEnv();
    MeetingSetup? result;
    await pumpScreen(
      t,
      env,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              result = await showMeetingContextPage(context),
          child: const Text('open'),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('content-type-field')));
    await settle(t);
    await t.tap(find.text('محادثة / سهرة وسمر').last);
    await settle(t);
    expect(find.byKey(const ValueKey('conversation-consent')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('speaker-count-field')), '40');
    await t.pump();
    expect(find.text(CTS.speakersInvalid), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('speaker-count-field')), '4');
    await t.pump();
    await t.tap(find.text(CS.startRecording));
    await settle(t);
    expect(result!.context.contentType, 'conversation');
    expect(result!.context.expectedSpeakers, 4);
    await env.dispose(t);
  });

  testWidgets('link dialog explains the link and needs the confirmation',
      (t) async {
    setScreenSize(t, kPhone);
    final env = UiTestEnv();
    LinkRequest? got;
    await pumpScreen(
      t,
      env,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => got = await showDialog<LinkRequest>(
            context: context,
            builder: (_) => const LinkImportDialog(),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('link-input')), 'كلام فقط');
    await t.pump();
    expect(find.text(LS.noUrl), findsOneWidget);
    await t.enterText(
      find.byKey(const ValueKey('link-input')),
      'https://youtu.be/dQw4w9WgXcQ',
    );
    await t.pump();
    expect(find.text(LS.kindYoutube), findsOneWidget);
    final start = find.byKey(const ValueKey('link-start'));
    expect(t.widget<FilledButton>(start).onPressed, isNull);
    await t.tap(find.byKey(const ValueKey('link-legal')));
    await t.pump();
    await t.tap(start);
    await settle(t);
    expect(got!.text, 'https://youtu.be/dQw4w9WgXcQ');
    await env.dispose(t);
  });

  testWidgets('YouTube without Gemini: the Arabic explanation, no download',
      (t) async {
    setScreenSize(t, kPhone);
    final env = UiTestEnv();
    env.extraOverrides.add(
      linkGeminiClientProvider.overrideWithValue(() async => null),
    );
    await pumpScreen(
      t,
      env,
      Scaffold(
        body: Consumer(
          builder: (context, ref, _) => Column(
            children: [
              TextButton(
                onPressed: () => ref
                    .read(linkImportProvider.notifier)
                    .start(const LinkRequest(text: 'https://youtu.be/dQw4w9WgXcQ')),
                child: const Text('go'),
              ),
              LinkImportProgressCard(onOpen: (_) {}),
            ],
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await settle(t);
    expect(find.text(LS.youtubeNeedsGemini), findsOneWidget);
    expect(find.text(LS.openSettings), findsOneWidget);
    await env.dispose(t);
  });

  testWidgets('a YouTube meeting opens the video at the cited time',
      (t) async {
    setScreenSize(t, kPhone);
    final env = UiTestEnv();
    final opened = <Uri>[];
    env.extraOverrides.add(
      urlOpenerProvider.overrideWithValue((u) async {
        opened.add(u);
        return true;
      }),
    );
    final seeded = await env.run(t, () async {
      final db = env.db;
      final repo = MeetingRepository(db);
      final m = await repo.create(
        title: 'فيديو',
        status: MeetingStatus.ready,
        sourceUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        context: const MeetingContext(contentType: 'lecture'),
      );
      await SegmentRepository(db).insert(
        TranscriptSegment(
          id: '',
          meetingId: m.id,
          index: 0,
          startMs: 83000,
          endMs: 86000,
          text: 'المصفوفة جدول',
        ),
      );
      await repo.saveMinutes(m.id, lectureOutput());
      return m;
    });
    await pumpScreen(t, env, MeetingDetailScreen(meetingId: seeded.id));
    await t.tap(find.text('00:01:23'));
    await settle(t);
    expect(opened.single.toString(),
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=83s');
    await env.dispose(t);
  });
}
