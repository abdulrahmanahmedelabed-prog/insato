// Running CPU-heavy pure-Dart work off the UI thread where possible.
//
// Android, iOS, Windows: `Isolate.run`. Web: dart2js has no isolates, so
// the work runs on the page's thread (after yielding once so the UI can
// show a progress state first).

import 'dart:async';

import 'isolates_native.dart'
    if (dart.library.js_interop) 'isolates_web.dart'
    as impl;

/// Runs [computation] in a short-lived isolate (inline on the web).
Future<R> runIsolated<R>(
  FutureOr<R> Function() computation, {
  String? debugName,
}) => impl.runIsolated(computation, debugName: debugName);
