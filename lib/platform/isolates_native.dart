// Native [runIsolated]: Isolate.run.

import 'dart:async';
import 'dart:isolate';

/// Runs [computation] in a short-lived isolate.
Future<R> runIsolated<R>(
  FutureOr<R> Function() computation, {
  String? debugName,
}) => Isolate.run(computation, debugName: debugName);
