// One link import at a time: classify → (YouTube) Gemini transcript →
// meeting → output, or (files) download → recording import.

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/errors.dart';
import '../../core/models.dart';
import '../../minutes/gemini_client.dart';
import '../../platform/io.dart';
import '../../platform/path_provider.dart';
import '../../platform/web_support.dart';
import '../../session/providers.dart';
import '../import_audio/import_controller.dart';
import '../import_audio/recording_importer.dart';
import 'link_classifier.dart';
import 'media_downloader.dart';
import 'media_transcript.dart';
import 'strings.dart';

/// Phase of the link job.
enum LinkPhase {
  /// Nothing running.
  idle,

  /// Downloading a file.
  downloading,

  /// Gemini transcribes a YouTube video.
  transcribing,

  /// Finished: a meeting exists or the recording import took over.
  done,

  /// Failed ([LinkJobState.errorAr]).
  failed,

  /// Cancelled by the user.
  cancelled,
}

/// State of the link job.
class LinkJobState {
  /// Creates a state.
  const LinkJobState({
    this.phase = LinkPhase.idle,
    this.statusAr,
    this.progress,
    this.errorAr,
    this.meetingId,
    this.needsGemini = false,
  });

  /// Phase.
  final LinkPhase phase;

  /// Arabic status line.
  final String? statusAr;

  /// 0..1 when known.
  final double? progress;

  /// Arabic error.
  final String? errorAr;

  /// Meeting created (YouTube).
  final String? meetingId;

  /// The failure is "set up Gemini first".
  final bool needsGemini;

  /// True while running.
  bool get isRunning =>
      phase == LinkPhase.downloading || phase == LinkPhase.transcribing;
}

/// What the user asked for.
class LinkRequest {
  /// Creates a request.
  const LinkRequest({required this.text, this.title});

  /// Pasted / shared text containing the link.
  final String text;

  /// Title chosen by the user (null: suggested).
  final String? title;
}

/// A Gemini client when the user set Gemini up and accepted its notice,
/// else null (overridable in tests).
final linkGeminiClientProvider = Provider<Future<GeminiClient?> Function()>((
  ref,
) {
  return () async {
    final key = await ref.read(secureSettingsProvider).getGeminiApiKey();
    if (key == null || key.trim().isEmpty) return null;
    final settings = await ref.read(appSettingsProvider).load();
    if (!settings.geminiPrivacyAcknowledged) return null;
    return GeminiClient(apiKey: key, model: settings.geminiModel);
  };
});

/// HTTP client of downloads (overridable in tests).
final linkHttpClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

/// Folder of downloads (overridable in tests).
final linkDownloadDirProvider = Provider<Future<String> Function()>(
  (ref) => () async =>
      p.join((await getTemporaryDirectory()).path, 'link_downloads'),
);

/// The link job controller.
class LinkImportController extends Notifier<LinkJobState> {
  bool _cancel = false;

  @override
  LinkJobState build() => const LinkJobState();

  /// Requests cancellation.
  void cancel() => _cancel = true;

  /// Clears a finished state.
  void clear() {
    if (!state.isRunning) state = const LinkJobState();
  }

  void _set(LinkJobState s) {
    if (ref.mounted) state = s;
  }

  /// Runs [request]. Returns the created meeting id (YouTube), or null.
  Future<String?> start(LinkRequest request) async {
    if (state.isRunning) {
      _set(const LinkJobState(phase: LinkPhase.failed, errorAr: LS.busy));
      return null;
    }
    _cancel = false;
    final c = classifyMediaLink(request.text);
    final link = c.link;
    if (link == null) {
      _set(
        LinkJobState(
          phase: LinkPhase.failed,
          errorAr: switch (c.problem!) {
            LinkProblem.noUrl => LS.noUrl,
            LinkProblem.unsupportedScheme => LS.badScheme,
            LinkProblem.localAddress => LS.localAddress,
          },
        ),
      );
      return null;
    }
    if (link.kind == MediaLinkKind.youtube) return _youtube(link, request);
    await _download(link, request);
    return null;
  }

  Future<String?> _youtube(MediaLink link, LinkRequest request) async {
    final client = await ref.read(linkGeminiClientProvider)();
    if (client == null) {
      _set(
        const LinkJobState(
          phase: LinkPhase.failed,
          errorAr: LS.youtubeNeedsGemini,
          needsGemini: true,
        ),
      );
      return null;
    }
    _set(
      const LinkJobState(
        phase: LinkPhase.transcribing,
        statusAr: LS.transcribing,
      ),
    );
    try {
      final transcript = await transcribeWithGemini(
        client,
        [youtubeFilePart(link)],
        video: true,
        onDelta: (n) => _set(
          LinkJobState(
            phase: LinkPhase.transcribing,
            statusAr: LS.transcribingChars(n),
          ),
        ),
      );
      if (_cancel) {
        _set(const LinkJobState(phase: LinkPhase.cancelled, statusAr: LS.cancelled));
        return null;
      }
      if (transcript.utterances.isEmpty) {
        _set(
          const LinkJobState(phase: LinkPhase.failed, errorAr: LS.emptyTranscript),
        );
        return null;
      }
      final given = request.title?.trim();
      final id = await createMeetingFromTranscript(
        transcript: transcript,
        meetings: ref.read(meetingRepositoryProvider),
        segments: ref.read(segmentRepositoryProvider),
        speakers: ref.read(speakerRepositoryProvider),
        title: given != null && given.isNotEmpty
            ? given
            : (transcript.title ?? 'فيديو يوتيوب'),
        sourceUrl: link.youtubeUri.toString(),
        context: MeetingContext(
          contentType: ContentType.media.id,
          expectedSpeakers: transcript.speakers.length,
        ),
      );
      _set(
        LinkJobState(phase: LinkPhase.done, statusAr: LS.done, meetingId: id),
      );
      if (ref.mounted) {
        unawaited(
          ref
              .read(meetingJobsProvider(id).notifier)
              .generateMinutes(automatic: true),
        );
      }
      return id;
    } on InsatoException catch (e) {
      _set(
        LinkJobState(
          phase: LinkPhase.failed,
          errorAr: LS.geminiFailed(e.messageAr),
        ),
      );
      return null;
    } on FormatException {
      _set(
        const LinkJobState(phase: LinkPhase.failed, errorAr: LS.emptyTranscript),
      );
      return null;
    } finally {
      client.close();
    }
  }

  Future<void> _download(MediaLink link, LinkRequest request) async {
    final busy = ref.read(importJobProvider.notifier).busyReason();
    if (busy != null) {
      _set(LinkJobState(phase: LinkPhase.failed, errorAr: busy));
      return;
    }
    _set(
      LinkJobState(
        phase: LinkPhase.downloading,
        statusAr: LS.downloading(0, null),
      ),
    );
    final client = ref.read(linkHttpClientProvider)();
    try {
      final dir = await ref.read(linkDownloadDirProvider)();
      final media = await downloadMedia(
        link.downloadUri!,
        directory: dir,
        client: client,
        isCancelled: () => _cancel,
        onProgress: (r, t) => _set(
          LinkJobState(
            phase: LinkPhase.downloading,
            statusAr: LS.downloading(r, t),
            progress: t == null || t <= 0 ? null : r / t,
          ),
        ),
      );
      final given = request.title?.trim();
      _set(
        const LinkJobState(phase: LinkPhase.done, statusAr: LS.handedToImport),
      );
      unawaited(
        ref
            .read(importJobProvider.notifier)
            .start(
              ImportRequest(
                path: media.path,
                displayName: media.fileName,
                title: given == null || given.isEmpty ? null : given,
                deleteSourceWhenDone: true,
                sourceUrl: link.original.toString(),
              ),
            ),
      );
    } on DownloadCancelled {
      _set(const LinkJobState(phase: LinkPhase.cancelled, statusAr: LS.cancelled));
    } on DownloadException catch (e) {
      // Browser: most sites do not allow other pages to download their
      // files (CORS), which looks like a network error.
      final msg = kIsWeb && e.messageAr == LS.downloadNetwork
          ? kWebLinkDownloadAr
          : e.messageAr;
      _set(LinkJobState(phase: LinkPhase.failed, errorAr: msg));
    } on FileSystemException {
      _set(const LinkJobState(phase: LinkPhase.failed, errorAr: LS.downloadNetwork));
    } finally {
      client.close();
    }
  }
}

/// The link job.
final linkImportProvider = NotifierProvider<LinkImportController, LinkJobState>(
  LinkImportController.new,
);
