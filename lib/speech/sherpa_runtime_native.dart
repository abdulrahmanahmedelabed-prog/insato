// Native side of sherpa_runtime.dart.

import 'sherpa_asr_engine.dart' show ensureSherpaBindings;

/// Initialises the FFI bindings; files are opened from disk.
Future<void> prepareSherpaModel(String modelPath) async =>
    ensureSherpaBindings();
