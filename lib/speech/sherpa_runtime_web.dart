// Web side of sherpa_runtime.dart.

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../platform/io_web.dart';

final Set<String> _mounted = <String>{};

/// Loads the WebAssembly module and copies [modelPath] into its file system.
Future<void> prepareSherpaModel(String modelPath) async {
  await sherpa.initBindingsAsync();
  final path = WebFileSystem.normalize(modelPath);
  if (_mounted.contains(path)) return;
  final bytes = await File(path).readAsBytes();
  final module = globalContext.getProperty<JSObject>('Module'.toJS);
  final slash = path.lastIndexOf('/');
  final dir = slash <= 0 ? '/' : path.substring(0, slash);
  final name = path.substring(slash + 1);
  if (dir != '/') {
    module.callMethodVarArgs<JSAny?>('FS_createPath'.toJS, [
      '/'.toJS,
      dir.substring(1).toJS,
      true.toJS,
      true.toJS,
    ]);
  }
  try {
    module.callMethodVarArgs<JSAny?>('FS_unlink'.toJS, [path.toJS]);
  } catch (_) {
    // Not there yet.
  }
  module.callMethodVarArgs<JSAny?>('FS_createDataFile'.toJS, [
    dir.toJS,
    name.toJS,
    bytes.toJS,
    true.toJS,
    true.toJS,
    true.toJS,
  ]);
  _mounted.add(path);
}
