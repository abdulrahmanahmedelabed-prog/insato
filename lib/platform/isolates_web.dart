// Web [runIsolated]: inline on the page's thread.

import 'dart:async';

/// Runs [computation] on the page's thread after one event-loop turn.
Future<R> runIsolated<R>(
  FutureOr<R> Function() computation, {
  String? debugName,
}) async {
  await Future<void>.delayed(Duration.zero);
  return computation();
}
