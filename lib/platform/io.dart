// The app's view of `dart:io`.
//
// Android, iOS, Windows (and the Dart VM running the tests): exactly
// `dart:io`. Web: a small browser implementation of the subset the app uses
// ([File], [Directory], [RandomAccessFile], [IOSink], [Platform],
// [WebSocket], exceptions) over an in-memory file system that is persisted
// to IndexedDB ("browser storage"), plus stubs for what a browser cannot do
// (processes, server sockets, network interfaces) that throw
// [UnsupportedError]. See `io_web.dart` and docs/ARCHITECTURE.md (Web).
//
// Import this file instead of `dart:io` everywhere in lib/.

export 'dart:io' if (dart.library.js_interop) 'io_web.dart';
