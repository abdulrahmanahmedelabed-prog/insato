// An audioplayers source for a WAV file of the app.
//
// Android, iOS, Windows: the file on disk. Web: the file lives in the app's
// browser file system, so its bytes are handed to the player (a blob).

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'io.dart';

/// A playable source for the WAV at [path].
Future<Source> localAudioSource(String path) async => kIsWeb
    ? BytesSource(await File(path).readAsBytes(), mimeType: 'audio/wav')
    : DeviceFileSource(path, mimeType: 'audio/wav');
