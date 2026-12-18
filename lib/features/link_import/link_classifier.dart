// What a pasted / shared link is, and how to fetch it (pure Dart).
//
// * YouTube (watch, youtu.be, shorts, live, embed, music, mobile): never
//   downloaded or scraped (YouTube terms of service). With Gemini set up,
//   the public video URL is given to Gemini, which transcribes it.
// * Google Drive, Dropbox and OneDrive / SharePoint public share links are
//   rewritten to their direct-download form.
// * Any other http(s) URL is downloaded as a media file; the content decides
//   (an HTML page is refused).

import 'dart:convert';

/// Kind of a media link.
enum MediaLinkKind {
  /// A YouTube video (transcribed by Gemini).
  youtube,

  /// A Google Drive file.
  googleDrive,

  /// A Dropbox file.
  dropbox,

  /// A OneDrive / SharePoint file.
  oneDrive,

  /// Any other http(s) URL (expected to be an audio / video file).
  direct,
}

/// A classified link.
class MediaLink {
  /// Creates a link.
  const MediaLink({
    required this.kind,
    required this.original,
    this.downloadUri,
    this.videoId,
  });

  /// Kind.
  final MediaLinkKind kind;

  /// The URL as found in the text.
  final Uri original;

  /// Where to download the file (null for YouTube).
  final Uri? downloadUri;

  /// The YouTube video id.
  final String? videoId;

  /// The canonical public URL of a YouTube video.
  Uri? get youtubeUri => videoId == null
      ? null
      : Uri.parse('https://www.youtube.com/watch?v=$videoId');

  /// URL opening the YouTube video at [ms] (null for other kinds).
  Uri? youtubeAt(int ms) => videoId == null
      ? null
      : Uri.parse(
          'https://www.youtube.com/watch?v=$videoId&t=${(ms / 1000).floor()}s',
        );
}

/// Why a text is not a usable link.
enum LinkProblem {
  /// No URL in the text.
  noUrl,

  /// Not http(s).
  unsupportedScheme,

  /// A private / local address (never fetched).
  localAddress,
}

/// Result of [classifyMediaLink]: a link, or a problem.
typedef LinkClassification = ({MediaLink? link, LinkProblem? problem});

final RegExp _urlPattern = RegExp(r'''(?:https?://|www\.|youtu\.be/)[^\s<>"'«»]+''',
    caseSensitive: false);

/// The first URL in [text] (shared texts often carry a title before it).
String? extractFirstUrl(String text) {
  final m = _urlPattern.firstMatch(text);
  if (m == null) return null;
  var url = m.group(0)!;
  // Trailing punctuation of the surrounding sentence.
  url = url.replaceFirst(RegExp(r'[.,;:!?)\]،؛]+$'), '');
  if (!url.toLowerCase().startsWith('http')) url = 'https://$url';
  return url;
}

final RegExp _ytId = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// The YouTube video id of [u], or null.
String? youtubeVideoId(Uri u) {
  final host = u.host.toLowerCase();
  String? id;
  if (host == 'youtu.be') {
    id = u.pathSegments.isEmpty ? null : u.pathSegments.first;
  } else if (host == 'youtube.com' ||
      host.endsWith('.youtube.com') ||
      host == 'youtube-nocookie.com' ||
      host.endsWith('.youtube-nocookie.com')) {
    final segs = u.pathSegments;
    if (segs.isNotEmpty && segs.first == 'watch') {
      id = u.queryParameters['v'];
    } else if (segs.length >= 2 &&
        const {'shorts', 'live', 'embed', 'v', 'e'}.contains(segs.first)) {
      id = segs[1];
    } else {
      id = u.queryParameters['v'];
    }
  }
  return id != null && _ytId.hasMatch(id) ? id : null;
}

bool _isLocalHost(String host) {
  final h = host.toLowerCase();
  if (h == 'localhost' || h.endsWith('.local') || h.endsWith('.localhost')) {
    return true;
  }
  final ip = RegExp(r'^(\d+)\.(\d+)\.(\d+)\.(\d+)$').firstMatch(h);
  if (ip != null) {
    final a = int.parse(ip.group(1)!), b = int.parse(ip.group(2)!);
    return a == 10 ||
        a == 127 ||
        a == 0 ||
        (a == 169 && b == 254) ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }
  return h == '::1' || h.startsWith('[') || h.startsWith('fe80') ||
      h.startsWith('fc') || h.startsWith('fd');
}

/// Google Drive file id of [u], or null.
String? _driveId(Uri u) {
  final host = u.host.toLowerCase();
  if (host != 'drive.google.com' && host != 'docs.google.com') return null;
  final segs = u.pathSegments;
  final d = segs.indexOf('d');
  if (d >= 0 && d + 1 < segs.length) return segs[d + 1];
  return u.queryParameters['id'];
}

/// Base64url (no padding) "u!" share token of the OneDrive shares API.
String oneDriveShareToken(String url) =>
    'u!${base64Url.encode(utf8.encode(url)).replaceAll('=', '')}';

/// Classifies the first link in [text].
LinkClassification classifyMediaLink(String text) {
  final raw = extractFirstUrl(text.trim());
  if (raw == null) return (link: null, problem: LinkProblem.noUrl);
  final u = Uri.tryParse(raw);
  if (u == null || u.host.isEmpty) {
    return (link: null, problem: LinkProblem.noUrl);
  }
  if (u.scheme != 'https' && u.scheme != 'http') {
    return (link: null, problem: LinkProblem.unsupportedScheme);
  }
  if (_isLocalHost(u.host)) {
    return (link: null, problem: LinkProblem.localAddress);
  }
  final yt = youtubeVideoId(u);
  if (yt != null) {
    return (
      link: MediaLink(kind: MediaLinkKind.youtube, original: u, videoId: yt),
      problem: null,
    );
  }
  final host = u.host.toLowerCase();
  final drive = _driveId(u);
  if (drive != null) {
    return (
      link: MediaLink(
        kind: MediaLinkKind.googleDrive,
        original: u,
        // Skips the "cannot scan for viruses" page of large public files.
        downloadUri: Uri.https('drive.usercontent.google.com', '/download', {
          'id': drive,
          'export': 'download',
          'confirm': 't',
        }),
      ),
      problem: null,
    );
  }
  if (host == 'dropbox.com' || host.endsWith('.dropbox.com')) {
    final q = Map<String, String>.of(u.queryParameters)
      ..remove('dl')
      ..['dl'] = '1';
    return (
      link: MediaLink(
        kind: MediaLinkKind.dropbox,
        original: u,
        downloadUri: u.replace(queryParameters: q),
      ),
      problem: null,
    );
  }
  if (host == '1drv.ms' ||
      host == 'onedrive.live.com' ||
      host.endsWith('.sharepoint.com')) {
    final Uri download;
    if (host.endsWith('.sharepoint.com')) {
      download = u.replace(
        queryParameters: {...u.queryParameters, 'download': '1'},
      );
    } else {
      download = Uri.parse(
        'https://api.onedrive.com/v1.0/shares/'
        '${oneDriveShareToken(u.toString())}/root/content',
      );
    }
    return (
      link: MediaLink(
        kind: MediaLinkKind.oneDrive,
        original: u,
        downloadUri: download,
      ),
      problem: null,
    );
  }
  return (
    link: MediaLink(kind: MediaLinkKind.direct, original: u, downloadUri: u),
    problem: null,
  );
}
