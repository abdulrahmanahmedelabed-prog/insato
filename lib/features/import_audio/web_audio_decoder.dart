// Import decoding in the browser: the file's bytes (from the app's browser
// file system) are decoded by Web Audio's `decodeAudioData` in an
// OfflineAudioContext running at 16 kHz, so the browser also resamples.
// Channels are mixed down and handed out as PCM16 chunks, exactly like the
// native decoders do (audio_decoder.dart, [NativeDecodeSession]).

import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../core/models.dart' show kSampleRate;
import '../../platform/io_web.dart';
import 'audio_decoder.dart';
import 'strings.dart';

/// The browser decoder.
NativeAudioDecoder? browserAudioDecoder() => const WebAudioDecoder();

/// [NativeAudioDecoder] over Web Audio.
class WebAudioDecoder implements NativeAudioDecoder {
  /// Creates the decoder.
  const WebAudioDecoder({this.maxChunkBytes = 256 * 1024});

  /// Upper bound of PCM bytes per [NativeDecodeSession.read].
  final int maxChunkBytes;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<NativeDecodeSession> open(String path) async {
    final file = File(path);
    if (!file.existsSync()) {
      throw const ImportException(ImportFailure.notFound, IS.notFound);
    }
    final bytes = await file.readAsBytes();
    final web.AudioBuffer buffer;
    try {
      final ctx = web.OfflineAudioContext(
        web.OfflineAudioContextOptions(
          numberOfChannels: 1,
          length: 1,
          sampleRate: kSampleRate,
        ),
      );
      buffer = await ctx.decodeAudioData(bytes.buffer.toJS).toDart;
    } catch (e) {
      throw ImportException(
        ImportFailure.unsupported,
        IS.unsupportedUnknown,
        debugDetails: 'decodeAudioData: $e',
      );
    }
    final channels = buffer.numberOfChannels;
    final length = buffer.length;
    final mono = Float32List(length);
    for (var c = 0; c < channels; c++) {
      final data = buffer.getChannelData(c).toDart;
      for (var i = 0; i < length; i++) {
        mono[i] += data[i];
      }
    }
    if (channels > 1) {
      final k = 1 / channels;
      for (var i = 0; i < length; i++) {
        mono[i] *= k;
      }
    }
    return _WebSession(
      mono,
      maxChunkBytes,
      NativeAudioInfo(
        sampleRate: buffer.sampleRate.round(),
        channels: 1,
        durationMs: (buffer.duration * 1000).round(),
        codec: 'browser',
      ),
    );
  }
}

class _WebSession implements NativeDecodeSession {
  _WebSession(this._samples, this._chunkBytes, this.info);

  Float32List? _samples;
  final int _chunkBytes;
  int _pos = 0;

  @override
  final NativeAudioInfo info;

  @override
  Future<PcmChunk?> read() async {
    final s = _samples;
    if (s == null || _pos >= s.length) return null;
    final n = math.min(_chunkBytes ~/ 2, s.length - _pos);
    final out = Int16List(n);
    for (var i = 0; i < n; i++) {
      final v = (s[_pos + i] * 32767).round();
      out[i] = v < -32768 ? -32768 : (v > 32767 ? 32767 : v);
    }
    _pos += n;
    return PcmChunk(
      out.buffer.asUint8List(),
      sampleRate: info.sampleRate,
      channels: 1,
    );
  }

  @override
  Future<void> close() async => _samples = null;
}
