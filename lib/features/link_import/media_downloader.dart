// Downloads a media file from a link into the app's temporary folder, with
// progress, cancel and a size limit; the file is then imported like a
// picked file (import_audio) and deleted afterwards.

import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../platform/io.dart';
import '../import_audio/audio_formats.dart';
import 'strings.dart';

/// Largest download (1 GiB).
const int kMaxDownloadBytes = 1 << 30;

/// A download failure with an Arabic message.
class DownloadException implements Exception {
  /// Creates the failure.
  const DownloadException(this.messageAr, {this.details});

  /// Arabic message for the user.
  final String messageAr;

  /// Technical details (logs).
  final String? details;

  @override
  String toString() => 'DownloadException($messageAr; $details)';
}

/// The download was cancelled by the user.
class DownloadCancelled implements Exception {
  /// Creates the signal.
  const DownloadCancelled();
}

/// A downloaded file.
class DownloadedMedia {
  /// Creates the result.
  const DownloadedMedia({
    required this.path,
    required this.fileName,
    required this.bytes,
  });

  /// Local path (in the temporary folder; delete when done).
  final String path;

  /// File name for display / title.
  final String fileName;

  /// Size.
  final int bytes;
}

/// File name of a `Content-Disposition` header, or null.
String? fileNameFromContentDisposition(String? header) {
  if (header == null) return null;
  final star = RegExp(r"filename\*\s*=\s*[^']*'[^']*'([^;]+)", caseSensitive: false)
      .firstMatch(header);
  if (star != null) {
    try {
      return Uri.decodeComponent(star.group(1)!.trim());
    } catch (_) {
      // Fall through to the plain parameter.
    }
  }
  final plain = RegExp(r'filename\s*=\s*"?([^";]+)"?', caseSensitive: false)
      .firstMatch(header);
  return plain?.group(1)?.trim();
}

/// A safe file name: path separators and reserved characters replaced,
/// at most 120 characters, never empty.
String sanitizeFileName(String name) {
  var n = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
  if (n.length > 120) {
    final ext = p.extension(n);
    n = '${n.substring(0, 120 - ext.length)}$ext';
  }
  return n.isEmpty || n == '.' || n == '..' ? 'media' : n;
}

/// True when [head] / [contentType] describe a web page rather than media.
bool looksLikeWebPage(String? contentType, Uint8List head) {
  final ct = contentType?.toLowerCase() ?? '';
  if (ct.startsWith('text/html') || ct.contains('xhtml')) return true;
  final start = String.fromCharCodes(
    head.take(64).where((b) => b >= 9 && b < 128),
  ).trimLeft().toLowerCase();
  return start.startsWith('<!doctype html') ||
      start.startsWith('<html') ||
      start.startsWith('<head');
}

/// Downloads [uri] into [directory]. [onProgress] receives received bytes
/// and the total (null when unknown); [isCancelled] is polled per chunk.
///
/// Throws [DownloadException] (HTTP error, web page instead of media, not
/// audio / video, too large, network) or [DownloadCancelled]. The partial
/// file is deleted on any failure.
Future<DownloadedMedia> downloadMedia(
  Uri uri, {
  required String directory,
  http.Client? client,
  void Function(int received, int? total)? onProgress,
  bool Function()? isCancelled,
  int maxBytes = kMaxDownloadBytes,
  Duration idleTimeout = const Duration(seconds: 60),
}) async {
  final c = client ?? http.Client();
  File? file;
  IOSink? sink;
  try {
    final request = http.Request('GET', uri)
      ..followRedirects = true
      ..maxRedirects = 10
      ..headers['User-Agent'] = 'Insato/1.2 (media import)';
    final http.StreamedResponse response;
    try {
      response = await c.send(request).timeout(idleTimeout);
    } on TimeoutException {
      throw const DownloadException(LS.downloadNetwork, details: 'timeout');
    } on SocketException catch (e) {
      throw DownloadException(LS.downloadNetwork, details: '$e');
    } on http.ClientException catch (e) {
      throw DownloadException(LS.downloadNetwork, details: '$e');
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw DownloadException(LS.downloadPrivate,
          details: 'HTTP ${response.statusCode}');
    }
    if (response.statusCode == 404) {
      throw const DownloadException(LS.downloadNotFound, details: 'HTTP 404');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DownloadException(LS.downloadHttp(response.statusCode),
          details: 'HTTP ${response.statusCode}');
    }
    final total = response.contentLength;
    if (total != null && total > maxBytes) {
      throw DownloadException(LS.downloadTooLarge,
          details: 'content-length $total');
    }
    var name = fileNameFromContentDisposition(
          response.headers['content-disposition'],
        ) ??
        (uri.pathSegments.isNotEmpty ? uri.pathSegments.last : 'media');
    name = sanitizeFileName(name);
    final dir = Directory(directory);
    await dir.create(recursive: true);
    file = File(p.join(
      dir.path,
      '${DateTime.now().millisecondsSinceEpoch}-$name',
    ));
    sink = file.openWrite();
    var received = 0;
    final head = BytesBuilder(copy: false);
    var checked = false;
    await for (final chunk
        in response.stream.timeout(idleTimeout, onTimeout: (s) {
      s.addError(const DownloadException(LS.downloadNetwork,
          details: 'idle timeout'));
      s.close();
    })) {
      if (isCancelled?.call() ?? false) throw const DownloadCancelled();
      received += chunk.length;
      if (received > maxBytes) {
        throw DownloadException(LS.downloadTooLarge,
            details: 'more than $maxBytes bytes');
      }
      if (!checked) {
        head.add(chunk);
        if (head.length >= 64) {
          checked = true;
          final h = head.toBytes();
          if (looksLikeWebPage(response.headers['content-type'], h)) {
            throw const DownloadException(LS.downloadWebPage,
                details: 'html instead of media');
          }
          if (sniffAudioHeader(h) is SniffedNotAudio) {
            throw const DownloadException(LS.downloadNotMedia,
                details: 'not audio / video');
          }
        }
      }
      sink.add(chunk);
      onProgress?.call(received, total);
    }
    await sink.flush();
    await sink.close();
    sink = null;
    if (received == 0) {
      throw const DownloadException(LS.downloadEmpty, details: 'empty body');
    }
    // A name without a known extension gets one from the content.
    if (containerForExtension(fileExtension(name)) == null) {
      final raf = await file.open();
      final h = await raf.read(64);
      await raf.close();
      final sniffed = sniffAudioHeader(Uint8List.fromList(h));
      if (sniffed is SniffedAudio) {
        name = '$name.${sniffed.container.extensions.first}';
      }
    }
    return DownloadedMedia(path: file.path, fileName: name, bytes: received);
  } catch (_) {
    try {
      await sink?.close();
    } catch (_) {
      // Ignored.
    }
    try {
      if (file != null && await file.exists()) await file.delete();
    } catch (_) {
      // A temporary file; the OS cleans it.
    }
    rethrow;
  } finally {
    if (client == null) c.close();
  }
}
