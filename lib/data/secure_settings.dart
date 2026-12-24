// Settings storage.
//
// * [SecureSettings]: API keys, kept only in platform secure storage via
//   flutter_secure_storage (Android Keystore-backed encryption, iOS
//   Keychain, a DPAPI-encrypted file in %APPDATA%\Insato\Insato on
//   Windows). Never written to the SQLite database.
// * [AppSettings]: non-secret preferences in the `settings` table, exposed as
//   an immutable [AppSettingsData] snapshot and a change stream.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/errors.dart';
import '../platform/web_support.dart';
import '../speech/arabic_dialects.dart' show ArabicDialect;
import '../speech/language_policy.dart'
    show encodeSpokenLanguages, parseSpokenLanguages;
import 'database.dart';
import 'repositories.dart';

// ---------------------------------------------------------------------------
// Secure settings (API keys)
// ---------------------------------------------------------------------------

/// The platform keystore could not be read (for example the iOS keychain
/// while the device is locked). Distinct from "no key configured": the key
/// may well exist, so callers should retry or postpone rather than ask the
/// user to enter it again.
class SecureStorageUnavailableException extends InsatoException {
  const SecureStorageUnavailableException(super.messageAr,
      {super.debugDetails, super.cause});
}

/// API keys stored in the platform's secure storage.
class SecureSettings {
  /// Creates the store. [storage] can be injected for tests.
  SecureSettings({FlutterSecureStorage? storage})
      : _storage = storage ?? defaultStorage;

  /// The storage used by default.
  ///
  /// On iOS the keychain items use `kSecAttrAccessibleAfterFirstUnlock-
  /// ThisDeviceOnly`: they stay readable while the phone is locked (a
  /// recording continues in the background with the screen off, and cloud
  /// ASR / minutes need the keys then), and they never migrate to another
  /// device (a backup restores them only onto the same device). The plugin
  /// default (`WhenUnlocked`) fails every read while the device is locked and
  /// lets the keys travel to a new device in encrypted backups. Not synchronizable (iCloud Keychain).
  static const FlutterSecureStorage defaultStorage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
      synchronizable: false,
    ),
  );

  final FlutterSecureStorage _storage;

  /// Last value read from or written to the keystore in this process, per
  /// key (null value = known to be absent). Used when a later read fails
  /// transiently (e.g. a locked device), so a running meeting keeps working.
  final Map<String, String?> _lastKnown = {};

  /// Secure-storage key of the Google Gemini API key (free from Google AI
  /// Studio, aistudio.google.com/apikey).
  static const String geminiApiKeyKey = 'insato.gemini_api_key';

  /// Secure-storage key of the Groq API key (free plan, from
  /// console.groq.com/keys). One key serves both Groq minutes and Groq
  /// Whisper transcription.
  static const String groqApiKeyKey = 'insato.groq_api_key';

  /// Secure-storage key of the Anthropic (Claude) API key of versions before
  /// 1.2 (paid engine, removed). Only deleted by [deleteLegacyPaidKeys].
  static const String legacyAnthropicApiKeyKey = 'insato.anthropic_api_key';

  /// Secure-storage key of the Deepgram API key of versions before 1.2
  /// (paid engine, removed). Only deleted by [deleteLegacyPaidKeys].
  static const String legacyDeepgramApiKeyKey = 'insato.deepgram_api_key';

  /// Marker written once [migrateAccessibility] has rewritten the keys.
  static const String accessibilityMigratedKey =
      'insato.keychain_accessibility_v1';

  Future<String?> _read(String key) async {
    try {
      final v = await _storage.read(key: key);
      final t = v?.trim();
      final out = (t == null || t.isEmpty) ? null : t;
      _lastKnown[key] = out;
      return out;
    } on PlatformException catch (e) {
      // A missing item is reported as null, never as an exception: an error
      // means the keystore could not be read (iOS: errSecInteractionNotAllowed
      // while locked). That is not "no key": fall back to the value seen
      // earlier in this process, or report the failure distinctly.
      if (_lastKnown.containsKey(key)) return _lastKnown[key];
      throw SecureStorageUnavailableException(
        'تعذّرت قراءة المفاتيح المحفوظة الآن. افتح قفل الجهاز وحاول مجددًا.',
        debugDetails: 'secure storage read failed: ${e.code} ${e.message}',
        cause: e,
      );
    }
  }

  /// Rewrites stored keys once so that items created with an older keychain
  /// accessibility class (the plugin default `WhenUnlocked`) get the class of
  /// [defaultStorage]. Changing the option does not touch existing items;
  /// the plugin's write deletes the old item and re-adds it with the new
  /// class. Call at app start while in the foreground (device unlocked).
  /// Never throws: on failure it is retried at the next launch.
  Future<void> migrateAccessibility() async {
    try {
      if (await _storage.read(key: accessibilityMigratedKey) != null) return;
      for (final k in [geminiApiKeyKey, groqApiKeyKey]) {
        final v = await _storage.read(key: k);
        if (v != null && v.trim().isNotEmpty) {
          await _storage.write(key: k, value: v);
        }
      }
      await _storage.write(key: accessibilityMigratedKey, value: '1');
    } on PlatformException {
      // Locked or unavailable keystore: try again next launch.
    }
  }

  Future<void> _write(String key, String? value) async {
    final t = value?.trim();
    if (t == null || t.isEmpty) {
      await _storage.delete(key: key);
      _lastKnown[key] = null;
    } else {
      await _storage.write(key: key, value: t);
      _lastKnown[key] = t;
    }
  }

  /// The Google Gemini API key, or null when not configured.
  Future<String?> getGeminiApiKey() => _read(geminiApiKeyKey);

  /// Stores the Gemini API key (trimmed). A blank value clears it.
  Future<void> setGeminiApiKey(String key) => _write(geminiApiKeyKey, key);

  /// Removes the Gemini API key.
  Future<void> clearGeminiApiKey() => _write(geminiApiKeyKey, null);

  /// The Groq API key, or null when not configured.
  Future<String?> getGroqApiKey() => _read(groqApiKeyKey);

  /// Stores the Groq API key (trimmed). A blank value clears it.
  Future<void> setGroqApiKey(String key) => _write(groqApiKeyKey, key);

  /// Removes the Groq API key.
  Future<void> clearGroqApiKey() => _write(groqApiKeyKey, null);

  /// Deletes the API keys of the paid engines removed in 1.2 (Anthropic
  /// Claude, Deepgram). Throws a [PlatformException] when the keystore cannot
  /// be written now (the caller retries at the next launch).
  Future<void> deleteLegacyPaidKeys() async {
    for (final k in [legacyAnthropicApiKeyKey, legacyDeepgramApiKeyKey]) {
      await _storage.delete(key: k);
      _lastKnown.remove(k);
    }
  }
}

// ---------------------------------------------------------------------------
// App settings (non-secret preferences)
// ---------------------------------------------------------------------------

/// Immutable snapshot of all app preferences.
class AppSettingsData {
  /// Creates a snapshot; every field defaults to the app default.
  const AppSettingsData({
    this.asrEngine = defaultAsrEngine,
    this.whisperModelId = defaultWhisperModelId,
    this.spokenLanguages = defaultSpokenLanguages,
    this.meetingDialect = defaultMeetingDialect,
    this.dialectCorrection = false,
    this.fastLiveDrafts = true,
    this.keepAudio = true,
    this.matchThreshold = defaultMatchThreshold,
    this.consentAcknowledged = false,
    this.minutesDetail = detailDetailed,
    this.minutesEngine = engineGemini,
    this.geminiModel = defaultGeminiModel,
    this.geminiPrivacyAcknowledged = false,
    this.groqModel,
    this.groqPrivacyAcknowledged = false,
    this.groqAsrModel = defaultGroqAsrModel,
    this.groqAsrPrivacyAcknowledged = false,
    this.cloudFallbackAuto = false,
    this.localLlmModelId,
    this.serverUrl = defaultServerUrl,
    this.serverModel,
    this.audioSource = audioSourceBoth,
    this.inputDeviceId,
    this.farFieldMode = false,
    this.profilesFeatureAcknowledged = false,
  });

  /// [asrEngine] value for on-device recognition (sherpa-onnx Whisper).
  static const String asrLocal = 'local';

  /// [asrEngine] value for cloud recognition (Groq Whisper, free plan).
  static const String asrCloud = 'cloud';

  /// [asrEngine] value for Gemini transcription (free tier): two-pass — the
  /// on-device draft is shown live and Gemini's text replaces it.
  static const String asrGemini = 'gemini';

  /// Allowed [asrEngine] values.
  static const List<String> asrEngines = [asrLocal, asrCloud, asrGemini];

  /// Default [asrEngine]: on-device on Android / iOS / Windows; Gemini in
  /// the browser, where on-device Whisper is not offered
  /// (see platform/web_support.dart).
  static const String defaultAsrEngine = kIsWebBuild ? asrGemini : asrLocal;

  /// Default spoken languages of a meeting (owner decision: Arabic first).
  static const List<String> defaultSpokenLanguages = ['ar'];

  /// Default [meetingDialect] (detected from the speech).
  static const String defaultMeetingDialect = 'auto';

  /// [minutesDetail] value for detailed minutes.
  static const String detailDetailed = 'detailed';

  /// [minutesDetail] value for concise minutes.
  static const String detailConcise = 'concise';

  /// Allowed [minutesDetail] values.
  static const List<String> minutesDetails = [detailDetailed, detailConcise];

  /// [minutesEngine] value: Google Gemini API (free tier by default).
  static const String engineGemini = 'gemini';

  /// [minutesEngine] value: Groq API (free plan, OpenAI-compatible).
  static const String engineGroq = 'groq';

  /// [minutesEngine] value: on-device GGUF model (F14).
  static const String engineLocal = 'local';

  /// [minutesEngine] value: local network server, Ollama / LM Studio (F14).
  static const String engineServer = 'server';

  /// Allowed [minutesEngine] values.
  static const List<String> minutesEngines = [
    engineGemini,
    engineGroq,
    engineLocal,
    engineServer,
  ];

  /// The free cloud minutes engines (each needs its own key and accepted
  /// privacy notice).
  static const List<String> cloudMinutesEngines = [engineGemini, engineGroq];

  /// Groq Whisper model: large-v3 (most accurate, the default).
  static const String groqWhisperLargeV3 = 'whisper-large-v3';

  /// Groq Whisper model: large-v3-turbo (faster, slightly less accurate).
  static const String groqWhisperLargeV3Turbo = 'whisper-large-v3-turbo';

  /// Allowed [groqAsrModel] values.
  static const List<String> groqAsrModels = [
    groqWhisperLargeV3,
    groqWhisperLargeV3Turbo,
  ];

  /// Default Groq Whisper model (best accuracy for Arabic).
  static const String defaultGroqAsrModel = groqWhisperLargeV3;

  /// [audioSource] value: microphone only.
  static const String audioSourceMic = 'mic';

  /// [audioSource] value: system audio (WASAPI loopback) only.
  static const String audioSourceSystem = 'system';

  /// [audioSource] value: microphone mixed with system audio.
  static const String audioSourceBoth = 'both';

  /// Allowed [audioSource] values.
  static const List<String> audioSources = [
    audioSourceMic,
    audioSourceSystem,
    audioSourceBoth,
  ];

  /// Default on-device Whisper model id.
  static const String defaultWhisperModelId = 'whisper-turbo';

  /// Default voice match threshold (cosine similarity).
  static const double defaultMatchThreshold = 0.55;

  /// Default Gemini model: Google's alias of the newest stable Flash-Lite model
  /// (available on the free tier). When an account lacks it, the engine
  /// discovers a Flash model through `models.list` (see `gemini_client.dart`).
  static const String defaultGeminiModel = 'gemini-flash-lite-latest';

  /// Default local-server endpoint (Ollama's default port on this machine).
  static const String defaultServerUrl = 'http://127.0.0.1:11434';

  /// All defaults.
  static const AppSettingsData defaults = AppSettingsData();

  /// `'local'` (on-device) or `'cloud'`.
  final String asrEngine;

  /// Id of the on-device Whisper model (see speech/model_catalog.dart).
  final String whisperModelId;

  /// Languages spoken in meetings, ordered (first = primary); empty means
  /// "any language" (no restriction, less accurate). One language forces
  /// it; several restrict Whisper's per-segment detection to them.
  final List<String> spokenLanguages;

  /// The language forced for recognition: the only spoken language, or
  /// null when several (or any) languages are allowed.
  String? get languageHint =>
      spokenLanguages.length == 1 ? spokenLanguages.first : null;

  /// Spoken Arabic dialect of meetings (`ArabicDialect.code`, `auto` =
  /// detected).
  final String meetingDialect;

  /// [meetingDialect] as an [ArabicDialect].
  ArabicDialect get dialect =>
      ArabicDialect.tryParse(meetingDialect) ?? ArabicDialect.auto;

  /// After transcription, suspicious segments are sent to the chosen free
  /// cloud engine to fix obvious recognition errors in the same dialect
  /// (originals kept for undo). Off by default; never used with on-device
  /// transcription only.
  final bool dialectCorrection;

  /// Live drafts use a faster Whisper model (Small) when it is installed and
  /// the accurate text comes later (cloud final pass, or the selected model
  /// over the recording after the meeting).
  final bool fastLiveDrafts;

  /// Whether to keep the WAV recording after processing.
  final bool keepAudio;

  /// Cosine similarity threshold (0..1) for matching a voice to a speaker.
  final double matchThreshold;

  /// Whether the user acknowledged the recording-consent reminder.
  final bool consentAcknowledged;

  /// `'detailed'` or `'concise'`.
  final String minutesDetail;

  /// Minutes engine (F14): [engineGemini] (default), [engineGroq],
  /// [engineLocal] or [engineServer]. Also used by "Ask your meetings" (F8)
  /// and the consistency checker.
  final String minutesEngine;

  /// Gemini model id (engine `gemini`), e.g. `gemini-flash-lite-latest`.
  final String geminiModel;

  /// The user read and accepted the Gemini free-tier data notice (Google
  /// may use free-tier prompts and responses to improve its products, and
  /// human reviewers may read them). Nothing is sent to Gemini before this.
  final bool geminiPrivacyAcknowledged;

  /// Groq chat model id (engine `groq`); null = picked automatically from
  /// the key's live model list (the largest Llama / Qwen / gpt-oss model).
  final String? groqModel;

  /// The user read and accepted the Groq data notice (Groq states that it
  /// does not use API data for training, but the transcript is processed on
  /// its servers). Nothing is sent to Groq for minutes before this.
  final bool groqPrivacyAcknowledged;

  /// Groq Whisper model of cloud transcription ([groqAsrModels]).
  final String groqAsrModel;

  /// The user read and accepted the cloud-transcription notice (audio
  /// segments are sent to Groq). Cloud transcription never starts before.
  final bool groqAsrPrivacyAcknowledged;

  /// When the selected free cloud minutes engine has used up its daily
  /// quota, switch automatically to the other free cloud engine (if its key
  /// is stored and its notice accepted) instead of only offering it.
  final bool cloudFallbackAuto;

  /// Catalog id of the on-device GGUF model (engine `local`); null = the
  /// catalog's recommended model.
  final String? localLlmModelId;

  /// Base URL of the local-network server (engine `server`).
  final String serverUrl;

  /// Model name on the local server (engine `server`); null = not chosen.
  final String? serverModel;

  /// Windows only (F13): what to record — [audioSourceMic],
  /// [audioSourceSystem] or [audioSourceBoth] (default). Ignored on
  /// Android / iOS, which always record the microphone.
  final String audioSource;

  /// Input device id chosen by the user (F18); null = system default.
  final String? inputDeviceId;

  /// Far-field "meeting room" profile (F18): automatic gain and noise
  /// suppression where supported, VAD tuned for distant speech.
  final bool farFieldMode;

  /// The user read the speaker-profiles notice (F16; profiles are still
  /// opt-in per speaker).
  final bool profilesFeatureAcknowledged;

  /// True when on-device ASR is selected.
  bool get usesLocalAsr => asrEngine == asrLocal;

  /// True when concise minutes are selected.
  bool get conciseMinutes => minutesDetail == detailConcise;

  /// True when cloud (Groq Whisper) transcription is selected.
  bool get usesCloudAsr => asrEngine == asrCloud;

  /// True when Gemini transcription (two-pass) is selected.
  bool get usesGeminiAsr => asrEngine == asrGemini;

  /// True when the selected minutes engine sends the transcript off the
  /// device to a cloud provider (Gemini or Groq).
  bool get minutesEngineIsCloud => cloudMinutesEngines.contains(minutesEngine);

  /// Returns a copy with the given fields replaced. The `clear*` flags
  /// reset nullable fields to null ([clearLanguageHint] = auto-detect).
  AppSettingsData copyWith({
    String? asrEngine,
    String? whisperModelId,
    List<String>? spokenLanguages,
    String? meetingDialect,
    bool? dialectCorrection,
    bool? fastLiveDrafts,
    bool? keepAudio,
    double? matchThreshold,
    bool? consentAcknowledged,
    String? minutesDetail,
    String? minutesEngine,
    String? geminiModel,
    bool? geminiPrivacyAcknowledged,
    String? groqModel,
    bool clearGroqModel = false,
    bool? groqPrivacyAcknowledged,
    String? groqAsrModel,
    bool? groqAsrPrivacyAcknowledged,
    bool? cloudFallbackAuto,
    String? localLlmModelId,
    bool clearLocalLlmModelId = false,
    String? serverUrl,
    String? serverModel,
    bool clearServerModel = false,
    String? audioSource,
    String? inputDeviceId,
    bool clearInputDeviceId = false,
    bool? farFieldMode,
    bool? profilesFeatureAcknowledged,
  }) {
    return AppSettingsData(
      asrEngine: asrEngine ?? this.asrEngine,
      whisperModelId: whisperModelId ?? this.whisperModelId,
      spokenLanguages: spokenLanguages ?? this.spokenLanguages,
      meetingDialect: meetingDialect ?? this.meetingDialect,
      dialectCorrection: dialectCorrection ?? this.dialectCorrection,
      fastLiveDrafts: fastLiveDrafts ?? this.fastLiveDrafts,
      keepAudio: keepAudio ?? this.keepAudio,
      matchThreshold: matchThreshold ?? this.matchThreshold,
      consentAcknowledged: consentAcknowledged ?? this.consentAcknowledged,
      minutesDetail: minutesDetail ?? this.minutesDetail,
      minutesEngine: minutesEngine ?? this.minutesEngine,
      geminiModel: geminiModel ?? this.geminiModel,
      geminiPrivacyAcknowledged:
          geminiPrivacyAcknowledged ?? this.geminiPrivacyAcknowledged,
      groqModel: clearGroqModel ? null : (groqModel ?? this.groqModel),
      groqPrivacyAcknowledged:
          groqPrivacyAcknowledged ?? this.groqPrivacyAcknowledged,
      groqAsrModel: groqAsrModel ?? this.groqAsrModel,
      groqAsrPrivacyAcknowledged:
          groqAsrPrivacyAcknowledged ?? this.groqAsrPrivacyAcknowledged,
      cloudFallbackAuto: cloudFallbackAuto ?? this.cloudFallbackAuto,
      localLlmModelId: clearLocalLlmModelId
          ? null
          : (localLlmModelId ?? this.localLlmModelId),
      serverUrl: serverUrl ?? this.serverUrl,
      serverModel: clearServerModel ? null : (serverModel ?? this.serverModel),
      audioSource: audioSource ?? this.audioSource,
      inputDeviceId:
          clearInputDeviceId ? null : (inputDeviceId ?? this.inputDeviceId),
      farFieldMode: farFieldMode ?? this.farFieldMode,
      profilesFeatureAcknowledged:
          profilesFeatureAcknowledged ?? this.profilesFeatureAcknowledged,
    );
  }

  List<Object?> get _fields => [
        asrEngine,
        whisperModelId,
        spokenLanguages.join(','),
        meetingDialect,
        dialectCorrection,
        fastLiveDrafts,
        keepAudio,
        matchThreshold,
        consentAcknowledged,
        minutesDetail,
        minutesEngine,
        geminiModel,
        geminiPrivacyAcknowledged,
        groqModel,
        groqPrivacyAcknowledged,
        groqAsrModel,
        groqAsrPrivacyAcknowledged,
        cloudFallbackAuto,
        localLlmModelId,
        serverUrl,
        serverModel,
        audioSource,
        inputDeviceId,
        farFieldMode,
        profilesFeatureAcknowledged,
      ];

  @override
  bool operator ==(Object other) {
    if (other is! AppSettingsData) return false;
    final a = _fields;
    final b = other._fields;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_fields);

  @override
  String toString() => 'AppSettingsData(asrEngine: $asrEngine, '
      'whisperModelId: $whisperModelId, spokenLanguages: $spokenLanguages, '
      'meetingDialect: $meetingDialect, '
      'dialectCorrection: $dialectCorrection, '
      'fastLiveDrafts: $fastLiveDrafts, '
      'keepAudio: $keepAudio, matchThreshold: $matchThreshold, '
      'consentAcknowledged: $consentAcknowledged, '
      'minutesDetail: $minutesDetail, '
      'minutesEngine: $minutesEngine, geminiModel: $geminiModel, '
      'geminiPrivacyAcknowledged: $geminiPrivacyAcknowledged, '
      'groqModel: $groqModel, '
      'groqPrivacyAcknowledged: $groqPrivacyAcknowledged, '
      'groqAsrModel: $groqAsrModel, '
      'groqAsrPrivacyAcknowledged: $groqAsrPrivacyAcknowledged, '
      'cloudFallbackAuto: $cloudFallbackAuto, '
      'localLlmModelId: $localLlmModelId, serverUrl: $serverUrl, '
      'serverModel: $serverModel, audioSource: $audioSource, '
      'inputDeviceId: $inputDeviceId, farFieldMode: $farFieldMode, '
      'profilesFeatureAcknowledged: $profilesFeatureAcknowledged)';

  /// Builds a snapshot from raw `settings` table values, falling back to the
  /// default for any missing or invalid entry.
  factory AppSettingsData.fromMap(Map<String, String> m) {
    String choice(String key, List<String> allowed, String def) {
      final v = m[key]?.trim();
      return (v != null && allowed.contains(v)) ? v : def;
    }

    String nonEmpty(String key, String def) {
      final v = m[key]?.trim();
      return (v == null || v.isEmpty) ? def : v;
    }

    String? optional(String key) {
      final v = m[key]?.trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    bool flag(String key, bool def) => switch (m[key]?.trim()) {
          'true' || '1' => true,
          'false' || '0' => false,
          _ => def,
        };

    final threshold = double.tryParse(m[AppSettings.kMatchThreshold] ?? '');
    final server = normalizeServerUrl(m[AppSettings.kServerUrl]);
    return AppSettingsData(
      asrEngine: switch (
          choice(AppSettings.kAsrEngine, asrEngines, defaultAsrEngine)) {
        // The browser build has no on-device Whisper.
        asrLocal when kIsWebBuild => asrGemini,
        final v => v,
      },
      whisperModelId:
          nonEmpty(AppSettings.kWhisperModelId, defaultWhisperModelId),
      spokenLanguages: spokenLanguagesFrom(m),
      meetingDialect:
          ArabicDialect.tryParse(m[AppSettings.kMeetingDialect])?.code ??
              defaultMeetingDialect,
      dialectCorrection: flag(AppSettings.kDialectCorrection, false),
      fastLiveDrafts: flag(AppSettings.kFastLiveDrafts, true),
      keepAudio: flag(AppSettings.kKeepAudio, true),
      matchThreshold: (threshold != null && isValidThreshold(threshold))
          ? threshold
          : defaultMatchThreshold,
      consentAcknowledged: flag(AppSettings.kConsentAcknowledged, false),
      minutesDetail:
          choice(AppSettings.kMinutesDetail, minutesDetails, detailDetailed),
      // A stored `claude` (removed paid engine) falls back to Gemini.
      minutesEngine:
          choice(AppSettings.kMinutesEngine, minutesEngines, engineGemini),
      geminiModel: normalizeGeminiModel(m[AppSettings.kGeminiModel]) ??
          defaultGeminiModel,
      geminiPrivacyAcknowledged:
          flag(AppSettings.kGeminiPrivacyAcknowledged, false),
      groqModel: normalizeGroqModel(m[AppSettings.kGroqModel]),
      groqPrivacyAcknowledged:
          flag(AppSettings.kGroqPrivacyAcknowledged, false),
      groqAsrModel:
          choice(AppSettings.kGroqAsrModel, groqAsrModels, defaultGroqAsrModel),
      groqAsrPrivacyAcknowledged:
          flag(AppSettings.kGroqAsrPrivacyAcknowledged, false),
      cloudFallbackAuto: flag(AppSettings.kCloudFallbackAuto, false),
      localLlmModelId: optional(AppSettings.kLocalLlmModelId),
      serverUrl: server ?? defaultServerUrl,
      serverModel: optional(AppSettings.kServerModel),
      audioSource:
          choice(AppSettings.kAudioSource, audioSources, audioSourceBoth),
      inputDeviceId: optional(AppSettings.kInputDeviceId),
      farFieldMode: flag(AppSettings.kFarFieldMode, false),
      profilesFeatureAcknowledged:
          flag(AppSettings.kProfilesFeatureAcknowledged, false),
    );
  }

  /// Raw `settings` table values for this snapshot. Null optional fields
  /// are omitted (absent row = default).
  Map<String, String> toMap() => {
        AppSettings.kAsrEngine: asrEngine,
        AppSettings.kWhisperModelId: whisperModelId,
        AppSettings.kSpokenLanguages: encodeSpokenLanguages(spokenLanguages),
        AppSettings.kMeetingDialect: meetingDialect,
        AppSettings.kDialectCorrection: dialectCorrection.toString(),
        AppSettings.kFastLiveDrafts: fastLiveDrafts.toString(),
        AppSettings.kKeepAudio: keepAudio.toString(),
        AppSettings.kMatchThreshold: matchThreshold.toString(),
        AppSettings.kConsentAcknowledged: consentAcknowledged.toString(),
        AppSettings.kMinutesDetail: minutesDetail,
        AppSettings.kMinutesEngine: minutesEngine,
        AppSettings.kGeminiModel: geminiModel,
        AppSettings.kGeminiPrivacyAcknowledged:
            geminiPrivacyAcknowledged.toString(),
        AppSettings.kGroqModel: ?groqModel,
        AppSettings.kGroqPrivacyAcknowledged:
            groqPrivacyAcknowledged.toString(),
        AppSettings.kGroqAsrModel: groqAsrModel,
        AppSettings.kGroqAsrPrivacyAcknowledged:
            groqAsrPrivacyAcknowledged.toString(),
        AppSettings.kCloudFallbackAuto: cloudFallbackAuto.toString(),
        AppSettings.kLocalLlmModelId: ?localLlmModelId,
        AppSettings.kServerUrl: serverUrl,
        AppSettings.kServerModel: ?serverModel,
        AppSettings.kAudioSource: audioSource,
        AppSettings.kInputDeviceId: ?inputDeviceId,
        AppSettings.kFarFieldMode: farFieldMode.toString(),
        AppSettings.kProfilesFeatureAcknowledged:
            profilesFeatureAcknowledged.toString(),
      };

  /// The spoken languages stored in [m] (see [AppSettings.kSpokenLanguages]).
  ///
  /// Migration (v1.2, Arabic-first): without that row the legacy single
  /// language hint applies — a stored language becomes `[that language]`,
  /// and the former automatic detection (no row) becomes `[ar]`; the user
  /// can choose several languages or "any language" afterwards.
  static List<String> spokenLanguagesFrom(Map<String, String> m) {
    final stored = parseSpokenLanguages(m[AppSettings.kSpokenLanguages]);
    if (stored != null) return stored;
    final legacy = normalizeLanguageHint(m[AppSettings.kLanguageHint]);
    final parsed = parseSpokenLanguages(legacy);
    if (parsed != null && parsed.isNotEmpty) return parsed;
    return defaultSpokenLanguages;
  }

  /// Normalises a language hint: trimmed lowercase ISO-639 code, or null for
  /// blank / `auto`.
  static String? normalizeLanguageHint(String? hint) {
    final t = hint?.trim().toLowerCase();
    if (t == null || t.isEmpty || t == 'auto') return null;
    return t;
  }

  /// Normalises a Gemini model id: trimmed, a leading `models/` removed;
  /// null when blank or not a plausible id (letters, digits, `.`, `-`,
  /// `_`).
  static String? normalizeGeminiModel(String? model) {
    var t = model?.trim() ?? '';
    if (t.startsWith('models/')) t = t.substring('models/'.length);
    if (t.isEmpty || !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(t)) return null;
    return t;
  }

  /// Normalises a Groq model id: trimmed; null when blank or not a
  /// plausible id (letters, digits, `.`, `-`, `_`, `/`, `:`), e.g.
  /// `llama-3.3-70b-versatile` or `openai/gpt-oss-120b`.
  static String? normalizeGroqModel(String? model) {
    final t = model?.trim() ?? '';
    if (t.isEmpty || !RegExp(r'^[A-Za-z0-9._/:-]+$').hasMatch(t)) return null;
    return t;
  }

  /// Normalises a local-server URL: trimmed, trailing slashes removed;
  /// null unless it is an absolute `http`/`https` URL with a host.
  static String? normalizeServerUrl(String? url) {
    var t = url?.trim() ?? '';
    while (t.endsWith('/')) {
      t = t.substring(0, t.length - 1);
    }
    final u = Uri.tryParse(t);
    if (u == null ||
        !(u.scheme == 'http' || u.scheme == 'https') ||
        u.host.isEmpty) {
      return null;
    }
    return t;
  }

  /// True for a finite threshold in the open interval (0, 1).
  static bool isValidThreshold(double v) => v.isFinite && v > 0 && v < 1;
}

/// Non-secret preferences persisted in the `settings` table.
class AppSettings {
  /// Creates the store over [db].
  AppSettings(this._db);

  final AppDatabase _db;

  /// Settings-table key for [AppSettingsData.asrEngine].
  static const String kAsrEngine = 'asr_engine';

  /// Settings-table key for [AppSettingsData.whisperModelId].
  static const String kWhisperModelId = 'whisper_model_id';

  /// Settings-table key of the single language hint of versions before
  /// 1.2 (null row = automatic); read once by
  /// [AppSettingsData.spokenLanguagesFrom] and removed by [save].
  static const String kLanguageHint = 'language_hint';

  /// Settings-table key for [AppSettingsData.spokenLanguages] (`ar,en` or
  /// `any`).
  static const String kSpokenLanguages = 'spoken_languages';

  /// Settings-table key for [AppSettingsData.meetingDialect].
  static const String kMeetingDialect = 'meeting_dialect';

  /// Settings-table key for [AppSettingsData.dialectCorrection].
  static const String kDialectCorrection = 'dialect_correction';

  /// Settings-table key for [AppSettingsData.fastLiveDrafts].
  static const String kFastLiveDrafts = 'fast_live_drafts';

  /// Settings-table key for [AppSettingsData.keepAudio].
  static const String kKeepAudio = 'keep_audio';

  /// Settings-table key for [AppSettingsData.matchThreshold].
  static const String kMatchThreshold = 'match_threshold';

  /// Settings-table key for [AppSettingsData.consentAcknowledged].
  static const String kConsentAcknowledged = 'consent_acknowledged';

  /// Settings-table key for [AppSettingsData.minutesDetail].
  static const String kMinutesDetail = 'minutes_detail';

  /// Settings-table key of the Claude model of versions before 1.2 (paid
  /// engine, removed); deleted by [migrateToFreeEngines].
  static const String kLegacyClaudeModel = 'claude_model';

  /// Settings-table key for [AppSettingsData.minutesEngine].
  static const String kMinutesEngine = 'minutes_engine';

  /// Settings-table key for [AppSettingsData.geminiModel].
  static const String kGeminiModel = 'gemini_model';

  /// Settings-table key for [AppSettingsData.geminiPrivacyAcknowledged].
  static const String kGeminiPrivacyAcknowledged =
      'gemini_privacy_acknowledged';

  /// Settings-table key for [AppSettingsData.groqModel].
  static const String kGroqModel = 'groq_model';

  /// Settings-table key for [AppSettingsData.groqPrivacyAcknowledged].
  static const String kGroqPrivacyAcknowledged = 'groq_privacy_acknowledged';

  /// Settings-table key for [AppSettingsData.groqAsrModel].
  static const String kGroqAsrModel = 'groq_asr_model';

  /// Settings-table key for [AppSettingsData.groqAsrPrivacyAcknowledged].
  static const String kGroqAsrPrivacyAcknowledged =
      'groq_asr_privacy_acknowledged';

  /// Settings-table key for [AppSettingsData.cloudFallbackAuto].
  static const String kCloudFallbackAuto = 'cloud_fallback_auto';

  /// Marker row written once [migrateToFreeEngines] completed. Not a
  /// preference: a reset keeps it.
  static const String kFreeEnginesMigrated = 'free_engines_migrated_v1';

  /// Settings-table key for [AppSettingsData.localLlmModelId].
  static const String kLocalLlmModelId = 'local_llm_model_id';

  /// Settings-table key for [AppSettingsData.serverUrl].
  static const String kServerUrl = 'server_url';

  /// Settings-table key for [AppSettingsData.serverModel].
  static const String kServerModel = 'server_model';

  /// Settings-table key for [AppSettingsData.audioSource].
  static const String kAudioSource = 'audio_source';

  /// Settings-table key for [AppSettingsData.inputDeviceId].
  static const String kInputDeviceId = 'input_device_id';

  /// Settings-table key for [AppSettingsData.farFieldMode].
  static const String kFarFieldMode = 'far_field_mode';

  /// Settings-table key for [AppSettingsData.profilesFeatureAcknowledged].
  static const String kProfilesFeatureAcknowledged =
      'profiles_feature_acknowledged';

  /// Keys whose absence means null (removed by [save] when null).
  static const List<String> _optionalKeys = [
    kLanguageHint,
    kGroqModel,
    kLocalLlmModelId,
    kServerModel,
    kInputDeviceId,
  ];

  static AppSettingsData _fromRows(List<SettingRow> rows) =>
      AppSettingsData.fromMap({for (final r in rows) r.key: r.value});

  /// Current settings snapshot.
  Future<AppSettingsData> load() async =>
      _fromRows(await _db.select(_db.settings).get());

  /// Settings snapshots, emitted now and after every distinct change.
  Stream<AppSettingsData> watch() =>
      _db.select(_db.settings).watch().map(_fromRows).distinct();

  /// One-time upgrade step of 1.2 (owner decision: free cloud services
  /// only). Runs until it completed once ([kFreeEnginesMigrated]):
  ///
  /// * minutes engine `claude` (paid, removed) → `gemini`; Gemini's privacy
  ///   notice must still be accepted before anything is sent;
  /// * cloud transcription selected under Deepgram (paid, removed) → stays
  ///   cloud (now Groq Whisper) only if the Groq transcription notice was
  ///   accepted, otherwise on-device;
  /// * the stored Claude model row and the Anthropic / Deepgram API keys
  ///   are deleted.
  ///
  /// v1.0 users never stored an engine (it was Claude): the absent row now
  /// means the default, Gemini. Never throws: when the keystore cannot be
  /// written now (locked device) the marker is not written and the step is
  /// retried at the next launch (it is idempotent).
  Future<void> migrateToFreeEngines(SecureSettings secure) async {
    try {
      final rows = {
        for (final r in await _db.select(_db.settings).get()) r.key: r.value,
      };
      if (rows[kFreeEnginesMigrated] != null) return;
      final asrAcknowledged = switch (rows[kGroqAsrPrivacyAcknowledged]
          ?.trim()) {
        'true' || '1' => true,
        _ => false,
      };
      await _db.transaction(() async {
        if (rows[kMinutesEngine]?.trim() == 'claude') {
          await _put(kMinutesEngine, AppSettingsData.engineGemini);
        }
        if (rows[kAsrEngine]?.trim() == AppSettingsData.asrCloud &&
            !asrAcknowledged) {
          await _put(kAsrEngine, AppSettingsData.asrLocal);
        }
        await _remove(kLegacyClaudeModel);
      });
      await secure.deleteLegacyPaidKeys();
      await _put(kFreeEnginesMigrated, '1');
    } catch (e) {
      debugPrint('migrateToFreeEngines failed: $e');
    }
  }

  /// Persists every field of [data] in one transaction.
  Future<void> save(AppSettingsData data) => _db.transaction(() async {
        final map = data.toMap();
        for (final e in map.entries) {
          await _put(e.key, e.value);
        }
        for (final k in _optionalKeys) {
          if (!map.containsKey(k)) await _remove(k);
        }
      });

  Future<void> _put(String key, String value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  Future<void> _remove(String key) =>
      (_db.delete(_db.settings)..where((s) => s.key.equals(key))).go();

  Future<void> _putOptional(String key, String? value) {
    final t = value?.trim();
    return (t == null || t.isEmpty) ? _remove(key) : _put(key, t);
  }

  /// Selected ASR engine (`'local'` or `'cloud'`).
  Future<String> get asrEngine async => (await load()).asrEngine;

  /// Selects the ASR engine. Throws [ArgumentError] for unknown values.
  Future<void> setAsrEngine(String engine) {
    if (!AppSettingsData.asrEngines.contains(engine)) {
      throw ArgumentError.value(
          engine, 'engine', 'must be local, cloud or gemini');
    }
    return _put(kAsrEngine, engine);
  }

  /// Selected on-device Whisper model id.
  Future<String> get whisperModelId async => (await load()).whisperModelId;

  /// Selects the on-device Whisper model. Throws [ArgumentError] when blank.
  Future<void> setWhisperModelId(String id) {
    final t = id.trim();
    if (t.isEmpty) throw ArgumentError.value(id, 'id', 'must not be blank');
    return _put(kWhisperModelId, t);
  }

  /// ASR language hint: the only spoken language, else null.
  Future<String?> get languageHint async => (await load()).languageHint;

  /// Sets a single spoken language; null, blank or `auto` means "any
  /// language".
  Future<void> setLanguageHint(String? hint) {
    final n = AppSettingsData.normalizeLanguageHint(hint);
    return setSpokenLanguages(n == null ? const [] : [n]);
  }

  /// Sets the spoken languages (ordered, first = primary; empty = any).
  Future<void> setSpokenLanguages(List<String> languages) async {
    await _put(kSpokenLanguages, encodeSpokenLanguages(languages));
    await _remove(kLanguageHint);
  }

  /// Sets the meeting dialect (an `ArabicDialect.code`). Throws
  /// [ArgumentError] for unknown values.
  Future<void> setMeetingDialect(String code) {
    final d = ArabicDialect.tryParse(code);
    if (d == null) throw ArgumentError.value(code, 'code', 'unknown dialect');
    return _put(kMeetingDialect, d.code);
  }

  /// Enables or disables the dialect-aware post-correction.
  Future<void> setDialectCorrection(bool v) =>
      _put(kDialectCorrection, v.toString());

  /// Enables or disables fast live drafts.
  Future<void> setFastLiveDrafts(bool v) => _put(kFastLiveDrafts, v.toString());

  /// Whether recordings are kept after processing.
  Future<bool> get keepAudio async => (await load()).keepAudio;

  /// Sets whether recordings are kept after processing.
  Future<void> setKeepAudio(bool keep) => _put(kKeepAudio, keep.toString());

  /// Voice match threshold (cosine similarity).
  Future<double> get matchThreshold async => (await load()).matchThreshold;

  /// Sets the voice match threshold. Throws [ArgumentError] outside (0, 1).
  Future<void> setMatchThreshold(double v) {
    if (!AppSettingsData.isValidThreshold(v)) {
      throw ArgumentError.value(v, 'v', 'must be in (0, 1)');
    }
    return _put(kMatchThreshold, v.toString());
  }

  /// Whether the recording-consent reminder was acknowledged.
  Future<bool> get consentAcknowledged async =>
      (await load()).consentAcknowledged;

  /// Records whether the recording-consent reminder was acknowledged.
  Future<void> setConsentAcknowledged(bool v) =>
      _put(kConsentAcknowledged, v.toString());

  /// Minutes detail level (`'detailed'` or `'concise'`).
  Future<String> get minutesDetail async => (await load()).minutesDetail;

  /// Sets the minutes detail level. Throws [ArgumentError] for unknown values.
  Future<void> setMinutesDetail(String detail) {
    if (!AppSettingsData.minutesDetails.contains(detail)) {
      throw ArgumentError.value(
          detail, 'detail', 'must be detailed or concise');
    }
    return _put(kMinutesDetail, detail);
  }

  /// Selected minutes engine (see [AppSettingsData.minutesEngines]).
  Future<String> get minutesEngine async => (await load()).minutesEngine;

  /// Selects the minutes engine. Throws [ArgumentError] for unknown values.
  Future<void> setMinutesEngine(String engine) {
    if (!AppSettingsData.minutesEngines.contains(engine)) {
      throw ArgumentError.value(
          engine, 'engine', 'must be gemini, groq, local or server');
    }
    return _put(kMinutesEngine, engine);
  }

  /// Gemini model id.
  Future<String> get geminiModel async => (await load()).geminiModel;

  /// Sets the Gemini model id (a leading `models/` is removed). Throws
  /// [ArgumentError] when blank or malformed.
  Future<void> setGeminiModel(String model) {
    final n = AppSettingsData.normalizeGeminiModel(model);
    if (n == null) {
      throw ArgumentError.value(model, 'model', 'not a Gemini model id');
    }
    return _put(kGeminiModel, n);
  }

  /// Whether the Gemini free-tier data notice was accepted.
  Future<bool> get geminiPrivacyAcknowledged async =>
      (await load()).geminiPrivacyAcknowledged;

  /// Records whether the Gemini free-tier data notice was accepted.
  Future<void> setGeminiPrivacyAcknowledged(bool v) =>
      _put(kGeminiPrivacyAcknowledged, v.toString());

  /// Sets the Groq chat model (null / blank = automatic choice). Throws
  /// [ArgumentError] when malformed.
  Future<void> setGroqModel(String? model) {
    final t = model?.trim() ?? '';
    if (t.isEmpty) return _remove(kGroqModel);
    final n = AppSettingsData.normalizeGroqModel(t);
    if (n == null) {
      throw ArgumentError.value(model, 'model', 'not a Groq model id');
    }
    return _put(kGroqModel, n);
  }

  /// Records whether the Groq data notice (minutes) was accepted.
  Future<void> setGroqPrivacyAcknowledged(bool v) =>
      _put(kGroqPrivacyAcknowledged, v.toString());

  /// Sets the Groq Whisper model. Throws [ArgumentError] for unknown values.
  Future<void> setGroqAsrModel(String model) {
    if (!AppSettingsData.groqAsrModels.contains(model)) {
      throw ArgumentError.value(model, 'model', 'not a Groq Whisper model');
    }
    return _put(kGroqAsrModel, model);
  }

  /// Records whether the cloud-transcription notice (audio to Groq) was
  /// accepted.
  Future<void> setGroqAsrPrivacyAcknowledged(bool v) =>
      _put(kGroqAsrPrivacyAcknowledged, v.toString());

  /// Enables or disables the automatic switch to the other free cloud
  /// engine when the daily quota is used up.
  Future<void> setCloudFallbackAuto(bool v) =>
      _put(kCloudFallbackAuto, v.toString());

  /// Sets the on-device GGUF model id (null / blank = recommended model).
  Future<void> setLocalLlmModelId(String? id) =>
      _putOptional(kLocalLlmModelId, id);

  /// Sets the local-server URL. Throws [ArgumentError] unless it is an
  /// absolute http(s) URL.
  Future<void> setServerUrl(String url) {
    final n = AppSettingsData.normalizeServerUrl(url);
    if (n == null) {
      throw ArgumentError.value(url, 'url', 'must be an http(s) URL');
    }
    return _put(kServerUrl, n);
  }

  /// Sets the local-server model (null / blank = not chosen).
  Future<void> setServerModel(String? model) =>
      _putOptional(kServerModel, model);

  /// Sets the Windows audio source. Throws [ArgumentError] for unknown
  /// values.
  Future<void> setAudioSource(String source) {
    if (!AppSettingsData.audioSources.contains(source)) {
      throw ArgumentError.value(
          source, 'source', 'must be mic, system or both');
    }
    return _put(kAudioSource, source);
  }

  /// Sets the input device (null / blank = system default).
  Future<void> setInputDeviceId(String? id) => _putOptional(kInputDeviceId, id);

  /// Enables or disables the far-field profile.
  Future<void> setFarFieldMode(bool v) => _put(kFarFieldMode, v.toString());

  /// Records whether the speaker-profiles notice was read.
  Future<void> setProfilesFeatureAcknowledged(bool v) =>
      _put(kProfilesFeatureAcknowledged, v.toString());

  /// Preference keys owned by this store. Other modules keep their own rows
  /// in the same table (e.g. the per-meeting voiceprint ledgers), which a
  /// reset must not touch.
  static const List<String> preferenceKeys = [
    kAsrEngine,
    kWhisperModelId,
    kLanguageHint,
    kSpokenLanguages,
    kMeetingDialect,
    kDialectCorrection,
    kFastLiveDrafts,
    kKeepAudio,
    kMatchThreshold,
    kConsentAcknowledged,
    kMinutesDetail,
    kMinutesEngine,
    kGeminiModel,
    kGeminiPrivacyAcknowledged,
    kGroqModel,
    kGroqPrivacyAcknowledged,
    kGroqAsrModel,
    kGroqAsrPrivacyAcknowledged,
    kCloudFallbackAuto,
    kLocalLlmModelId,
    kServerUrl,
    kServerModel,
    kAudioSource,
    kInputDeviceId,
    kFarFieldMode,
    kProfilesFeatureAcknowledged,
  ];

  /// Removes all stored preferences (back to defaults). Other data kept in
  /// the settings table, such as the voiceprint ledgers, is left alone.
  Future<void> resetToDefaults() =>
      (_db.delete(_db.settings)..where((s) => s.key.isIn(preferenceKeys))).go();
}

// ---------------------------------------------------------------------------
// Riverpod providers
// ---------------------------------------------------------------------------

/// Secure API-key storage.
final secureSettingsProvider =
    Provider<SecureSettings>((ref) => SecureSettings());

/// Preference store over [databaseProvider].
final appSettingsProvider =
    Provider<AppSettings>((ref) => AppSettings(ref.watch(databaseProvider)));

/// Live [AppSettingsData] snapshot.
final appSettingsDataProvider = StreamProvider<AppSettingsData>(
    (ref) => ref.watch(appSettingsProvider).watch());
