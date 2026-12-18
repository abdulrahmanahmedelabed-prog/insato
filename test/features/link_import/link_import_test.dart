import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:insato/core/models.dart';
import 'package:insato/data/repositories.dart';
import 'package:insato/features/import_audio/audio_formats.dart';
import 'package:insato/features/link_import/link_classifier.dart';
import 'package:insato/features/link_import/media_downloader.dart';
import 'package:insato/features/link_import/media_transcript.dart';
import 'package:insato/features/link_import/strings.dart';
import 'package:insato/minutes/gemini_client.dart';

import '../../session/fakes.dart' show memoryDb;

Uint8List mp4Head() => Uint8List.fromList([
  0, 0, 0, 0x20, ...ascii.encode('ftypisom'), ...List.filled(120, 0),
]);

void main() {
  group('classifyMediaLink', () {
    MediaLink link(String s) => classifyMediaLink(s).link!;

    test('YouTube forms give the video id and never a download', () {
      for (final s in [
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=10',
        'https://youtu.be/dQw4w9WgXcQ?si=abc',
        'youtu.be/dQw4w9WgXcQ',
        'https://m.youtube.com/watch?v=dQw4w9WgXcQ',
        'https://www.youtube.com/shorts/dQw4w9WgXcQ',
        'https://www.youtube.com/live/dQw4w9WgXcQ',
        'https://www.youtube.com/embed/dQw4w9WgXcQ',
        'https://music.youtube.com/watch?v=dQw4w9WgXcQ',
        'شاهد هذا: https://youtu.be/dQw4w9WgXcQ، رائع',
      ]) {
        final l = link(s);
        expect(l.kind, MediaLinkKind.youtube, reason: s);
        expect(l.videoId, 'dQw4w9WgXcQ', reason: s);
        expect(l.downloadUri, isNull);
      }
      expect(
        link('https://youtu.be/dQw4w9WgXcQ').youtubeAt(75500).toString(),
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=75s',
      );
    });

    test('Google Drive share links become direct downloads', () {
      for (final s in [
        'https://drive.google.com/file/d/1AbC_dEf/view?usp=sharing',
        'https://drive.google.com/open?id=1AbC_dEf',
      ]) {
        final l = link(s);
        expect(l.kind, MediaLinkKind.googleDrive);
        expect(l.downloadUri!.host, 'drive.usercontent.google.com');
        expect(l.downloadUri!.queryParameters['id'], '1AbC_dEf');
        expect(l.downloadUri!.queryParameters['confirm'], 't');
      }
    });

    test('Dropbox links get dl=1 and keep rlkey', () {
      final l = link(
        'https://www.dropbox.com/scl/fi/xyz/talk.m4a?rlkey=k1&dl=0',
      );
      expect(l.kind, MediaLinkKind.dropbox);
      expect(l.downloadUri!.queryParameters, {'rlkey': 'k1', 'dl': '1'});
    });

    test('OneDrive uses the shares API, SharePoint download=1', () {
      final l = link('https://1drv.ms/u/s!AbCd');
      expect(l.kind, MediaLinkKind.oneDrive);
      expect(
        l.downloadUri.toString(),
        'https://api.onedrive.com/v1.0/shares/'
        '${oneDriveShareToken('https://1drv.ms/u/s!AbCd')}/root/content',
      );
      expect(oneDriveShareToken('https://1drv.ms/u/s!AbCd'), isNot(contains('=')));
      final sp = link('https://contoso.sharepoint.com/:u:/g/x?e=1');
      expect(sp.downloadUri!.queryParameters['download'], '1');
    });

    test('other http(s) links are direct', () {
      final l = link('https://example.com/a/b/talk.mp3.');
      expect(l.kind, MediaLinkKind.direct);
      expect(l.downloadUri.toString(), 'https://example.com/a/b/talk.mp3');
    });

    test('problems', () {
      expect(classifyMediaLink('لا رابط هنا').problem, LinkProblem.noUrl);
      expect(classifyMediaLink('http://192.168.1.5/a.mp3').problem,
          LinkProblem.localAddress);
      expect(classifyMediaLink('https://localhost/a.mp3').problem,
          LinkProblem.localAddress);
      expect(classifyMediaLink('https://10.0.0.1/x').problem,
          LinkProblem.localAddress);
    });
  });

  group('downloadMedia', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('dl_'));
    tearDown(() => dir.delete(recursive: true));

    MockClient client(
      int status,
      List<int> body, {
      Map<String, String> headers = const {},
    }) => MockClient.streaming((req, _) async {
      return http.StreamedResponse(
        Stream.fromIterable([body.sublist(0, body.length ~/ 2), body.sublist(body.length ~/ 2)]),
        status,
        contentLength: body.length,
        headers: headers,
      );
    });

    test('downloads with progress and a name from Content-Disposition', () async {
      final progress = <int>[];
      final m = await downloadMedia(
        Uri.parse('https://example.com/dl?id=1'),
        directory: dir.path,
        client: client(200, mp4Head(), headers: {
          'content-disposition': "attachment; filename*=UTF-8''%D9%86%D8%AF%D9%88%D8%A9.mp4",
          'content-type': 'video/mp4',
        }),
        onProgress: (r, _) => progress.add(r),
      );
      expect(m.fileName, 'ندوة.mp4');
      expect(m.bytes, mp4Head().length);
      expect(File(m.path).lengthSync(), mp4Head().length);
      expect(progress.last, mp4Head().length);
      expect(isVideoFileName(m.fileName), isTrue);
    });

    test('adds an extension from the content when the name has none', () async {
      final m = await downloadMedia(
        Uri.parse('https://example.com/download'),
        directory: dir.path,
        client: client(200, mp4Head()),
      );
      expect(m.fileName, 'download.m4a');
    });

    test('a web page is refused and nothing is left behind', () async {
      final html = utf8.encode('<!DOCTYPE html><html>${' ' * 100}</html>');
      await expectLater(
        downloadMedia(
          Uri.parse('https://example.com/page'),
          directory: dir.path,
          client: client(200, html, headers: {'content-type': 'text/html'}),
        ),
        throwsA(isA<DownloadException>().having(
          (e) => e.messageAr, 'message', LS.downloadWebPage)),
      );
      expect(dir.listSync(), isEmpty);
    });

    test('a document is refused', () async {
      final pdf = [...ascii.encode('%PDF-1.7'), ...List.filled(100, 0)];
      await expectLater(
        downloadMedia(Uri.parse('https://e.com/a.pdf'),
            directory: dir.path, client: client(200, pdf)),
        throwsA(isA<DownloadException>().having(
          (e) => e.messageAr, 'message', LS.downloadNotMedia)),
      );
    });

    test('HTTP errors and size limit', () async {
      await expectLater(
        downloadMedia(Uri.parse('https://e.com/x'),
            directory: dir.path, client: client(403, [1])),
        throwsA(isA<DownloadException>().having(
          (e) => e.messageAr, 'm', LS.downloadPrivate)),
      );
      await expectLater(
        downloadMedia(Uri.parse('https://e.com/x'),
            directory: dir.path, client: client(404, [1])),
        throwsA(isA<DownloadException>().having(
          (e) => e.messageAr, 'm', LS.downloadNotFound)),
      );
      await expectLater(
        downloadMedia(Uri.parse('https://e.com/x'),
            directory: dir.path, client: client(200, mp4Head()), maxBytes: 10),
        throwsA(isA<DownloadException>().having(
          (e) => e.messageAr, 'm', LS.downloadTooLarge)),
      );
    });

    test('cancel deletes the partial file', () async {
      await expectLater(
        downloadMedia(Uri.parse('https://e.com/x.mp4'),
            directory: dir.path,
            client: client(200, mp4Head()),
            isCancelled: () => true),
        throwsA(isA<DownloadCancelled>()),
      );
      expect(dir.listSync(), isEmpty);
    });

    test('helpers', () {
      expect(sanitizeFileName('a/b:c?.mp3'), 'a_b_c_.mp3');
      expect(sanitizeFileName(''), 'media');
      expect(fileNameFromContentDisposition('attachment; filename="x y.mp3"'),
          'x y.mp3');
      expect(fileNameFromContentDisposition(null), isNull);
    });
  });

  group('video containers', () {
    test('video extensions and magic bytes are recognised', () {
      expect(containerForExtension('mkv'), AudioContainer.webm);
      expect(containerForExtension('m4v'), AudioContainer.mp4);
      expect(containerForExtension('wmv'), AudioContainer.wma);
      expect(containerForExtension('avi'), AudioContainer.avi);
      final avi = Uint8List.fromList([
        ...ascii.encode('RIFF'), 0, 0, 0, 0, ...ascii.encode('AVI LIST'),
      ]);
      expect(detectAudioContainer(avi, 'x.bin'), AudioContainer.avi);
      final mkv = Uint8List.fromList([0x1A, 0x45, 0xDF, 0xA3, 0, 0, 0, 0]);
      expect(detectAudioContainer(mkv, 'film.mkv'), AudioContainer.webm);
      expect(detectAudioContainer(mp4Head(), 'clip.mov'), AudioContainer.mp4);
      expect(isVideoFileName('clip.MOV'), isTrue);
      expect(isVideoFileName('memo.m4a'), isFalse);
      expect(kImportMimeTypes, contains('video/*'));
    });
  });

  group('Gemini transcript', () {
    const answer = '''
{"title":"حلقة تجريبية","language":"ar","segments":[
 {"start":"00:00:05","end":"00:00:12","speaker":"Speaker 1","language":"ar","text":"أهلاً بكم"},
 {"start":"00:00:00","end":"00:00:04","speaker":"Speaker 2","language":"en","text":"Hello"},
 {"start":"00:01:02","end":"00:01:00","speaker":"سارة","language":null,"text":"شكراً"},
 {"start":"bad","end":"x","speaker":"Speaker 1","language":"ar","text":"تُهمل"},
 {"start":"00:02:00","end":"00:02:03","speaker":"Speaker 1","language":"ar","text":"  "}
]}''';

    test('parse: sorted, bad times and empty text dropped, end ≥ start', () {
      final t = parseMediaTranscript(answer);
      expect(t.title, 'حلقة تجريبية');
      expect([for (final u in t.utterances) u.text], ['Hello', 'أهلاً بكم', 'شكراً']);
      expect(t.speakers, ['Speaker 2', 'Speaker 1', 'سارة']);
      expect(t.utterances.last.endMs, greaterThan(t.utterances.last.startMs));
      expect(t.durationMs, 62300);
    });

    test('request carries the public YouTube URL as file_data before the text',
        () async {
      Map<String, dynamic>? sent;
      final c = GeminiClient(
        apiKey: 'k',
        stream: false,
        client: MockClient((req) async {
          sent = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': answer},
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
      final link = classifyMediaLink('https://youtu.be/dQw4w9WgXcQ').link!;
      final t = await transcribeWithGemini(c, [youtubeFilePart(link)], video: true);
      expect(t.utterances, hasLength(3));
      final parts = (sent!['contents'] as List).first['parts'] as List;
      expect(parts.first, {
        'file_data': {'file_uri': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'},
      });
      expect(parts.last['text'], kMediaTranscriptUserText);
      expect(sent!['generationConfig']['mediaResolution'], 'MEDIA_RESOLUTION_LOW');
      expect(sent!['generationConfig']['responseMimeType'], 'application/json');
    });

    test('a meeting is built with one speaker per label and the link', () async {
      final db = memoryDb();
      addTearDown(db.close);
      final meetings = MeetingRepository(db);
      final segments = SegmentRepository(db);
      final speakers = SpeakerRepository(db);
      final id = await createMeetingFromTranscript(
        transcript: parseMediaTranscript(answer),
        meetings: meetings,
        segments: segments,
        speakers: speakers,
        title: 'فيديو',
        sourceUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        context: MeetingContext(contentType: ContentType.media.id),
      );
      final m = (await meetings.get(id))!;
      expect(m.status, MeetingStatus.ready);
      expect(m.audioPath, isNull);
      expect(m.sourceUrl, contains('dQw4w9WgXcQ'));
      expect(m.type, ContentType.media);
      expect(m.durationMs, 62300);
      final segs = await segments.getForMeeting(id);
      expect(segs, hasLength(3));
      expect(segs.map((s) => s.speakerId).toSet(), hasLength(3));
      final names = {for (final s in await speakers.getAll()) s.name};
      expect(names, contains('سارة'));
      expect(names.where((n) => n.startsWith('متحدث')), hasLength(2));
      expect(segs.first.language, 'en');
    });
  });
}
