// Cloud helpers of transcription that need the user's keys and consents:
// the engine of the dialect-aware post-correction, and which cloud engines
// can re-transcribe a meeting right now.

import 'package:http/http.dart' as http;

import '../data/secure_settings.dart';
import '../features/groq/groq_api.dart' show GroqModelInfo;
import '../features/groq/groq_minutes_backend.dart' show GroqTextGenerator;
import '../features/local_llm/llm_generator.dart' show LlmGenerationRequest;
import '../minutes/gemini_client.dart';
import '../speech/dialect_correction.dart' show CorrectionLlm;

/// Groq chat model of the post-correction when none is chosen.
const String kDefaultCorrectionGroqModel = 'llama-3.3-70b-versatile';

Future<String?> _key(Future<String?> Function() read) async {
  try {
    final k = (await read())?.trim();
    return k == null || k.isEmpty ? null : k;
  } catch (_) {
    return null;
  }
}

/// The free cloud engine of the dialect-aware post-correction, or null
/// when none may be used: only an engine whose key is stored and whose
/// notice the user accepted (Gemini first, else Groq), and only when the
/// user transcribes with a cloud engine (on-device-only users never send
/// their transcript for correction). [close] releases its HTTP client.
Future<({CorrectionLlm llm, String name, void Function() close})?>
createCorrectionLlm(SecureSettings secure, AppSettingsData s) async {
  if (!s.dialectCorrection || s.usesLocalAsr) return null;
  final gemini = s.geminiPrivacyAcknowledged
      ? await _key(secure.getGeminiApiKey)
      : null;
  if (gemini != null) {
    final client = http.Client();
    final g = GeminiClient(
      apiKey: gemini,
      client: client,
      model: s.geminiModel,
      stream: false,
    );
    return (
      llm: (String system, String user, Map<String, dynamic> schema) async =>
          (await g.generateStructured(
            system: system,
            user: user,
            schema: schema,
          )).text,
      name: 'Gemini',
      close: client.close,
    );
  }
  final groqOk = s.groqPrivacyAcknowledged || s.groqAsrPrivacyAcknowledged;
  final groq = groqOk ? await _key(secure.getGroqApiKey) : null;
  if (groq != null) {
    final gen = GroqTextGenerator.open(
      apiKey: groq,
      info: GroqModelInfo(
        id: s.groqModel ?? kDefaultCorrectionGroqModel,
        contextWindow: 32768,
      ),
    );
    return (
      llm: (String system, String user, Map<String, dynamic> schema) async =>
          (await gen.generate(
            LlmGenerationRequest(
              system: system,
              user: user,
              maxTokens: 2048,
              schema: schema,
              temperature: 0,
            ),
          )).text,
      name: 'Groq',
      close: () => gen.close(),
    );
  }
  return null;
}

/// Cloud transcription engines that can re-transcribe now
/// (`AppSettingsData.asrGemini` / `asrCloud`), most accurate first: the key
/// is stored and the notice accepted.
Future<List<String>> availableRetranscribeEngines(
  SecureSettings secure,
  AppSettingsData s,
) async => [
  if (s.geminiPrivacyAcknowledged && await _key(secure.getGeminiApiKey) != null)
    AppSettingsData.asrGemini,
  if (s.groqAsrPrivacyAcknowledged && await _key(secure.getGroqApiKey) != null)
    AppSettingsData.asrCloud,
];
