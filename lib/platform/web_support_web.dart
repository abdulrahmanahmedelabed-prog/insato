// Web side of web_support.dart.

import 'io_web.dart';

/// Loads the index of the files stored in the browser.
Future<void> initPlatformStorage() => WebFileSystem.init();

/// Bytes of the files in browser storage.
int get webStoredFileBytes => WebFileSystem.usedBytes;
