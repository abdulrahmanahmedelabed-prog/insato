// Loading sherpa-onnx and making a model file visible to it.
//
// Android, iOS, Windows: the FFI bindings are initialised synchronously and
// sherpa-onnx opens model files from disk. Web: the WebAssembly module is
// loaded once (from the sherpa_onnx_web assets) and the model's bytes are
// copied from the app's browser file system into the module's own
// in-memory file system at the same path.

import 'sherpa_runtime_native.dart'
    if (dart.library.js_interop) 'sherpa_runtime_web.dart'
    as impl;

/// Makes sherpa-onnx ready to open [modelPath].
Future<void> prepareSherpaModel(String modelPath) =>
    impl.prepareSherpaModel(modelPath);
