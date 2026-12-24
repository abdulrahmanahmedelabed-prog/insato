// Saving a file in the browser: the bytes become a blob that the browser
// downloads (its download bar / Downloads folder). Native: not used.

import 'browser_download_stub.dart'
    if (dart.library.js_interop) 'browser_download_web.dart'
    as impl;

/// Starts a browser download of [bytes] as [fileName]. Returns false where
/// there is no browser (native builds).
Future<bool> downloadInBrowser(
  List<int> bytes, {
  required String fileName,
  String mimeType = 'application/octet-stream',
}) => impl.downloadInBrowser(bytes, fileName: fileName, mimeType: mimeType);
