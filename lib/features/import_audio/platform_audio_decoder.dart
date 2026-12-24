// The platform's audio decoder for imports.
//
// Android, iOS, Windows: the MethodChannel decoders ([MethodChannelAudioDecoder]).
// Web: the browser's own decoders (Web Audio `decodeAudioData`, which also
// reads the audio track of MP4 / WebM videos), see web_audio_decoder.dart.

import 'audio_decoder.dart';
import 'web_audio_decoder_stub.dart'
    if (dart.library.js_interop) 'web_audio_decoder.dart'
    as web;

/// The browser decoder (web builds), else null.
NativeAudioDecoder? browserAudioDecoder() => web.browserAudioDecoder();
