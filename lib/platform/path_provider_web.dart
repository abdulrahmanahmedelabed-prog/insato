// path_provider for the browser's virtual file system (see path_provider.dart).

import 'io_web.dart';

/// Root of the persisted app data in the browser.
const String kWebDataRoot = '/insato';

Future<Directory> _dir(String path) async =>
    Directory(path)..createSync(recursive: true);

/// Browser: `/insato/documents`.
Future<Directory> getApplicationDocumentsDirectory() =>
    _dir('$kWebDataRoot/documents');

/// Browser: `/insato/support`.
Future<Directory> getApplicationSupportDirectory() =>
    _dir('$kWebDataRoot/support');

/// Browser: `/insato/cache`.
Future<Directory> getApplicationCacheDirectory() => _dir('$kWebDataRoot/cache');

/// Browser: `/tmp/insato` (not persisted).
Future<Directory> getTemporaryDirectory() =>
    _dir('${WebFileSystem.tempRoot}/insato');

/// Browser: `/insato/library`.
Future<Directory> getLibraryDirectory() => _dir('$kWebDataRoot/library');

/// Browser: none (downloads go through the browser's download bar).
Future<Directory?> getDownloadsDirectory() async => null;

/// Browser: none.
Future<Directory?> getExternalStorageDirectory() async => null;
