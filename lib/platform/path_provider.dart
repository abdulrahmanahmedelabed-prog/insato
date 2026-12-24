// The app's view of path_provider.
//
// Android, iOS, Windows: package:path_provider. Web: fixed directories of
// the browser's virtual file system (see io_web.dart); temporary files live
// under `/tmp` and are not persisted.
//
// Import this file instead of package:path_provider everywhere in lib/.

export 'package:path_provider/path_provider.dart'
    if (dart.library.js_interop) 'path_provider_web.dart';
