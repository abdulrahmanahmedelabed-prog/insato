// Native stub of browser_download.dart.

/// No browser: nothing downloaded.
Future<bool> downloadInBrowser(
  List<int> bytes, {
  required String fileName,
  String mimeType = 'application/octet-stream',
}) async => false;
