# Insato (إنصاتو) — Architecture

Insato turns everything the device microphone hears — in any language — into
**Arabic meeting minutes**, identifies speakers by **voice**, labels them
`متحدث 1`, `متحدث 2`, … and lets the user rename them. A rename is remembered
through a persistent *voiceprint*, so the same person is recognised by name in
future meetings.

Targets: **Android, iOS, Windows** from one Flutter codebase.

## Pipeline

```
 mic (16 kHz mono PCM16)                       ┌──────────── worker isolate ────────────┐
   │  record package stream                    │                                        │
   ▼                                           │  SpeechSegment (Float32 samples)       │
 AudioCaptureService ──► WAV archive file      │     │                                  │
   │                                           │     ├─► AsrEngine.transcribe()         │
   ▼                                           │     │     (sherpa-onnx Whisper, or     │
 VadSegmenter (silero VAD, sherpa-onnx)  ────► │     │      Groq Whisper, free)         │
   speech segments 0.4 s … 30 s                │     └─► SpeakerEmbedder.embed()        │
                                               │           (sherpa-onnx speaker model)  │
                                               └───────────────┬────────────────────────┘
                                                               ▼
                                   SpeakerTracker (online assignment against
                                   global voiceprints + meeting-local clusters)
                                                               ▼
                                   TranscriptSegment → DB → live UI
                                                               ▼  (stop)
                                   Offline refinement: agglomerative re-clustering
                                   of all segment embeddings → relabel → update voiceprints
                                                               ▼
                                   StructuredMinutesEngine → MinutesBackend
                                   (Gemini by default / Groq / local, structured
                                   JSON, Arabic) → Minutes (+ tasks, codes, notes)
                                   → DB → PDF / Markdown / share
```

## Key decisions

| Concern | Decision | Why |
|---|---|---|
| UI | Flutter, Material 3, Arabic-first RTL | One codebase for Android/iOS/Windows |
| State | `flutter_riverpod` | Testable, no codegen required |
| Storage | `drift` (SQLite) | Typed queries, migrations, works on all 3 platforms |
| Secrets | `flutter_secure_storage` | API keys never stored in plain DB |
| Capture | `record` streaming PCM16 16 kHz mono | Supported on Android/iOS/Windows |
| VAD / ASR / speaker embeddings | `sherpa_onnx` (on-device, FFI) | Offline, private; Whisper is multilingual (99 languages, code-switching) |
| Cloud ASR (optional) | Groq Whisper (`whisper-large-v3` / `-turbo`, free plan), multipart `verbose_json`; on-device fallback when the quota runs out | Free (owner decision: free services only); accuracy where privacy policy allows |
| Diarization | VAD segments → embeddings → online cosine assignment + offline agglomerative refinement | Real-time labels during the meeting, corrected labels after |
| Voiceprints | Global `speakers` table; centroid embedding + count, updated on confirmed segments | Renames persist across meetings |
| Minutes | `MinutesBackend` chosen in Settings: **Google Gemini** (default, free tier, `gemini-flash-lite-latest`, `responseJsonSchema` with fallbacks) or **Groq** (free plan, OpenAI-compatible, reuses the F14 server client and map-reduce); on-device / local-server engines (F14); optional automatic switch between the two free cloud engines on a daily quota | Free only (owner decision, 1.2: Claude and Deepgram removed); faithful, structured Arabic minutes from multilingual transcript |
| Export | PDF (`pdf` + bundled Arabic font), Word, Markdown, plain-text share; v1.2 official layout and uploaded Word templates | Official, printable minutes |
| Multi-device (v1.2 C) | LAN WebSocket (dart:io) + ChaCha20-Poly1305 (package:cryptography), mDNS (bonsoir), QR (qr / mobile_scanner), pure-Dart clock sync, cross-correlation and fusion | No internet, no server; works on Android, iOS and Windows; fully unit-tested on localhost |
| Phone-call mode | Windows: microphone + WASAPI loopback as two aligned channels, side per segment by activity with echo suppression; elsewhere bandwidth of the speakerphone audio; hard diarization partition per side; telephone audio profile | Remote and local voices never mixed; no internet on the remote side, no telephony API |
| Live call (v1.2) | flutter_webrtc 1.6 (audio + data channel, DTLS-SRTP, STUN / optional TURN); signaling over a configurable WebSocket relay we do not operate (`tools/signaling_server.dart` or the Cloudflare Worker), sealed with a key from the call code | Internet calls between two devices with no Insato server; the relay can neither read nor impersonate |
| Database | drift schema v7 (v1.2: `official_records`, `minutes_versions`, `minutes_signatures`; v1.2 D: `consistency_findings`, `resolution_annotations`; v1.2.1: `meetings.content_type`, `expected_speakers`, `source_url`), migrations tested from v1–v6 snapshots (real v5 / v6 data upgraded in `test/data/migration_test.dart`) | Upgrades keep all data |

## Module layout (`lib/`)

```
lib/
  main.dart                      bootstrap (bindings, DB, ProviderScope)
  app.dart                       MaterialApp, theme, RTL, routes
  core/
    models.dart                  pure domain models (no Flutter imports)  ← CONTRACT
    hijri.dart                   Umm al-Qura ⇄ Gregorian (v1.2)
    interfaces.dart              engine interfaces                         ← CONTRACT
    errors.dart                  InsatoException hierarchy
    time_format.dart             mm:ss / hh:mm:ss helpers (Arabic digits optional)
  data/
    database.dart                drift schema + DAO-style methods
    repositories.dart            MeetingRepository, SpeakerRepository (domain ⇄ rows)
    secure_settings.dart         API keys (secure storage) + AppSettings (prefs table)
  audio/
    audio_capture_service.dart   record stream → Float32 frames + level meter + WAV writer
    wav_writer.dart              streaming RIFF/WAV writer (pure Dart)
    pcm.dart                     PCM16 ⇄ Float32, resample helpers (pure Dart)
  speech/
    model_catalog.dart           downloadable model definitions (URLs, sizes, files)
    model_manager.dart           download + verify + extract (.tar.bz2) + status
    vad_segmenter.dart           sherpa-onnx silero VAD wrapper → SpeechSegment
    sherpa_asr_engine.dart       AsrEngine via sherpa-onnx Whisper
    cloud_asr_engine.dart        AsrEngine via Groq Whisper (free plan, multipart)
    sherpa_speaker_embedder.dart SpeakerEmbedder via sherpa-onnx
    processing_isolate.dart      long-lived worker isolate running ASR + embedding
  diarization/
    vector_math.dart             cosine, normalize, mean (pure Dart)
    speaker_tracker.dart         online assignment (pure Dart, unit-tested)
    clustering.dart              agglomerative clustering (pure Dart, unit-tested)
  minutes/
    http_support.dart            SSE parser, Retry-After parsing (shared)
    gemini_client.dart           Gemini API client + GeminiMinutesBackend
    minutes_backend.dart         MinutesBackend contract
    minutes_prompt.dart          system prompt + transcript rendering + JSON schema
    minutes_generator.dart       StructuredMinutesEngine: backend call → Minutes
    export_service.dart          Minutes → Markdown / PDF / share text (official layout when given)
  session/
    meeting_session_controller.dart  orchestrates a live recording session
    minutes_engines.dart         engine selection (Gemini / Groq / local / server),
                                 free-cloud quota fallback, one-job engine override
    post_processor.dart          refinement, voiceprint learning, minutes + artifacts
    providers.dart               Riverpod wiring of the whole app
  features/                      v1.1 / v1.2 features (one folder each, see below; v1.2: official/, consistency/, multi_device/, groq/, import_audio/, meeting_bot/, phone_call/, meeting_package/, live_call/)
  ui/
    theme.dart, strings_ar.dart, navigation.dart, actions.dart
    screens/ home, recording, meeting_detail (+ tabs), speakers, settings, models
    widgets/ level_meter, transcript_view, speaker_chip, minutes_view, …
```

## v1.1 features and where they are wired

Each feature lives in `lib/features/<name>/` with its own Arabic strings and
tests (`docs/V11-CONTRACTS.md` lists the shared contracts). The shared
layers wire them in:

| Feature | Folder | Wired in |
|---|---|---|
| F1 voice enrollment, F18 microphones | `voice/` | Voice library FAB «إضافة شخص بصوته» and «تحسين البصمة» menus (library, meeting speakers tab); Settings «الميكروفون» (device, far field, mic test); microphone chip on the context form and recording screen; `sessionAudioSourceProvider` → device-aware source; far field → `SessionEngineRequest.farField` → `vadConfigFor`; `Meeting.inputDevice` from `sessionInputDeviceProvider`; voiceprints learned on another microphone match with `knownSpeakerThresholdFor` (`SpeakerTracker.knownSpeakerThresholdOf`) and are re-tagged with `voiceDeviceAfterLearning` after learning |
| F2 glossary, F3 context | `context/` | «اجتماع جديد» (`startNewMeeting` → `startNewMeetingWithContext`: consent, context form with «تخطٍّ وابدأ»); context card + edit on the minutes tab and in the meeting menu; Settings → «قاموس المصطلحات»; cloud-ASR vocabulary (Groq Whisper `prompt`, ≤ 180 characters) via `resolveSessionKeyterms` (includes the upcoming meeting's terms and attendees) |
| F5 evidence | `evidence/` | `EvidenceScope` around the meeting tabs (docked player); `EvidenceChips` under agenda items, topics, decisions and action items (`MinutesView.evidenceBuilder`), tasks and pending updates; `EvidenceTranscriptTab` as the transcript tab |
| F8 ask | `ask/` | Shell destination «اسأل» (`AskMeetingsScreen(embedded: true)`) |
| F9 tasks | `tasks/` | Shell destination «المهام»; meeting tab «المهام» (`MeetingTasksPanel` with pending updates to confirm); `OpenTasksBanner` on the recording screen |
| F12 Word | `export_docx/` | Meeting menu «تصدير المحضر ومشاركته» → `ExportShareSheet` (Word / PDF / Markdown / print) |
| F13 system audio | `system_audio/` + `windows/runner/` | `sessionAudioSourceProvider` → `mixedSessionAudioSourceProvider` (Windows: mic / system / both; elsewhere the microphone); `AudioSourceSelector` in Settings and on the context form (renders nothing off Windows) |
| F14 local engines | `local_llm/` | Settings engine selector (builders from `local_minutes_backends.dart`); GGUF downloads in Settings and on the models screen |
| F16 profiles | `profiles/` | «ملف المتحدث» from the voice library and the meeting speakers tab; `PostProcessor.onMinutesSaved` → `SpeakerProfileService.updateAfterMeeting` after every saved minutes |
| F17 codes | `codes/` | Meeting tab «الرموز والشيفرات»; codes section in Markdown / text exports (`renderCodesSection`) |

## v1.2 official minutes (A) and vote detection (B)

`lib/features/official/` (strings `OS`), wired by the integrator:

| Piece | File | Notes |
|---|---|---|
| Umm al-Qura calendar | `lib/core/hijri.dart` | Table of month lengths 1356–1500 AH (van Gent data set), `UmmAlQura.fromGregorian / toGregorian`, unit-tested against published anchors |
| Vote models | `lib/core/models_v12.dart` | `MinutesDecision.formalText`, `MinutesDecision.vote` (`MinutesVote{mode, positions, announcedResult, evidence}`), `MinutesStyleHint` (`MinutesInputs.style`) |
| Built-in templates | `official_templates.dart` | Generic: team (default), board, general assembly, committee, administrative; sections, numbering, wording, `QuorumRule`, `MajorityRule`, signatories |
| Records & profile | `official_models.dart`, `lib/data/official_repository.dart` | `OfficialRecord` (number, header, attendance, rule overrides, vote reviews, lifecycle) in `official_records`; approved snapshots in `minutes_versions`; vector signatures in `minutes_signatures` (schema v5); `EntityProfile` and uploaded `CustomTemplate`s as JSON settings |
| Pure logic | `official_logic.dart` | Attendance pre-fill, quorum, `tallyVote` / `decideVote`, meeting numbers, canonical content + SHA-256 |
| Render model | `official_document.dart`, `official_outline.dart` | One `OfficialDocument` (+ format-neutral outline following the template's sections) rendered by PDF, Word, Markdown and share text |
| Word templates | `docx_template.dart`, `template_placeholders.dart` | OOXML filling with package:archive + package:xml (split runs, blocks, repeated rows, images), placeholder catalogue, sample template |
| Service | `official_service.dart` | `ensureRecord`, review gate, `approve`, `startNewVersion`, `onMinutesChanged`, `sign`, logo / template files (`AppPaths.brandingDir / templatesDir`) |
| Screens | `official_minutes_screen.dart`, `attendance_screen.dart`, `vote_review_screen.dart`, `signature_pad.dart`, `versions_screen.dart`, `entity_settings_screen.dart`, `template_picker.dart`, `official_summary_card.dart` | Meeting menu «المحضر الرسمي»; card on the minutes tab; template on the context page; Settings «الجهة والقوالب» |

Flow: the template id lives in `MeetingContext.template` (`board`, …, or
`custom:<id>`). `PostProcessor.minutesInputsFor` adds the template's
`MinutesStyleHint` (body, «قرر المجلس …») to the prompt's
`<minutes_template>` block; the schema asks every engine for `formal_text`
and `vote` per decision; `sanitizeVote` drops positions of speakers not in
the transcript, unknown segment ids, downgrades unsupported positions to
«غير واضح», and turns an unsupported voting moment into "none". The app,
never the engine, computes the result under the majority rule. Approval
hashes the canonical content (sorted-key JSON of the minutes without
speaker notes / codes, header, attendance, rules and reviews); regenerating
minutes, changing the template or editing after approval starts a new draft
version (`onMinutesSaved` / context flow). Exports take an optional
`OfficialDocument`; Word uses the meeting's uploaded template when there is
one (PDF keeps the built-in official layout with that template's rules).

## v1.2 contradiction & consistency checker (D)

`lib/features/consistency/` (strings `DS`), storage in
`lib/data/consistency_repository.dart` (schema v6):

| Piece | File | Notes |
|---|---|---|
| Models | `consistency_models.dart` | `FindingKind` (contradicts_resolution, duplicates_task, changes_owner, changes_deadline, revisits_closed_topic, internal_conflict), `FindingSeverity`, `FindingStatus`, `FindingSide` (snapshot of one side: meeting id / title / date / number, item index + key, resolution label, text, owner, due, task id / status, evidence), `ConsistencyFinding`, `ResolutionAnnotation` |
| Memory & heuristics | `consistency_logic.dart` | `buildInstitutionalMemory` (earlier meetings only: approved resolutions ×1.0, other decisions ×0.6, tasks ×0.8 / ×0.5 when closed; superseded resolutions skipped), `newItemsOf` (`D1…`, `A1…`), `retrieveCandidates` (F8 `Bm25Index` + `analyzeSearchText`, ≥ 2 shared terms, top 4), `heuristicFindings` (negation / cancellation words, changed numbers, `similarTaskText` + `personNamesMatch`), `mergeFindings` (a pair found by a rule keeps the rule's finding) |
| Engine request | `consistency_prompt.dart` | `kConsistencySystemPrompt`, strict `consistencyAnswerSchema` (every object closed, all keys required, `prior_ref` nullable, `no_issue` allowed), `buildConsistencyPlan` (budget = `askPromptCharBudget(engine)`; items with candidates first; ≤ 2 evidence lines per item), `parseConsistencyAnswer` (keeps only candidate pairs given in the request, kinds that fit the sides, existing segments; drops findings whose explanation cites unknown `[R7]`, `#44` or resolution numbers; replaces refs by labels), `buildLivePlan` |
| Service | `consistency_service.dart` | `check` (heuristics → engine when there are candidates or ≥ 2 items; engine errors keep the heuristic findings with a notice), `confirm` (decision findings: annotation of the earlier resolution in the same transaction), `dismiss`, `reopen`, `liveCheck` (cloud engines only, nothing stored) |
| Wiring | `consistency_providers.dart` | `consistencyServiceProvider` (engine = `minutesBackendFactoryProvider`), `consistencyCheckProvider(meetingId)` (one run at a time, not auto-disposed), `startAutomaticConsistencyCheck` (called by `MeetingJobsController.generateMinutes` after minutes were saved), `liveConsistencyProvider` |
| UI | `consistency_widgets.dart` | `ConsistencyTab` (6th meeting tab, `ConsistencyTabLabel` badge), `FindingCard` / `FindingSideView` (this meeting: `EvidenceChips`; earlier meeting: `openAskCitation` → source sheet → open meeting), `SupersededResolutionsCard` (earlier meeting's minutes tab and official screen), `LiveConsistencyBanner` (recording screen), `ConsistencyLiveSettingTile` (Settings) |

Approval locks: confirming «تم الإلغاء رسمياً» never edits minutes; it adds
a `resolution_annotations` row keyed by the decision index and
`decisionKeyOf` (shown only while the decision still exists). Approved
minutes therefore keep their content, version and SHA-256; the annotation
is displayed next to them. Re-checks replace only *open* findings; the
`finding_key` (kind + both sides) keeps dismissed / confirmed decisions.
Deleting the checked meeting deletes its findings and annotations; deleting
the earlier meeting nulls `prior_meeting_id` (the snapshot stays readable).

## v1.2 multi-device recording (C)

`lib/features/multi_device/` (strings `MS`). Several phones / PCs in the room
act as one microphone array; everything stays on the LAN.

```
 guest device                                   host device
 mic → GuestAudioFramer (sample index →         MultiDeviceHost (HttpServer + WebSocket)
       CPU time, sliding minimum)                 │ ping/pong every 1 s ──► ClockSyncEstimator (per guest, in MultiDeviceHub)
     → PCM16 + delta/Rice → ChaCha20-Poly1305 ──► │ audio frames (seq, start index, capture µs)
                                                  ▼
 host mic / system audio (mixed source) ─────► FusionEngine
                                                  • guest frame → host clock (NTP offset + drift)
                                                    → host sample index (host CaptureTimestamper)
                                                    + AlignmentTracker correction (envelope xcorr)
                                                  • one ring buffer per device on the host timeline
                                                  • VAD stream = SNR-weighted, gain-matched mix,
                                                    600 ms behind the host capture (archived)
                                                  ▼
                                   VadSegmenter → MeetingSessionController._onSegment
                                                  → SessionSegmentFuser.fuseSegment: best-SNR device's
                                                    samples + ChannelProfile (SNR per device)
                                                  → SessionPipeline.submit(channels:) → SpeakerTracker
                                   stop → finishTake (MultiDeviceMeetingLog) → PostProcessor.refine
                                          (channelProfilesOf → refineSpeakers(channelProfiles))
```

| Piece | File | Notes |
|---|---|---|
| Wire protocol | `protocol.dart` | QR payload `insato://join?v=1&s=&a=&p=&k=&n=`, 12-char Crockford pairing code, message types (hello / welcome / reject / ready / audio / control JSON), `runInSocketZone` (late dart:io socket errors) |
| Security | `secure_channel.dart` | K = PBKDF2-HMAC-SHA256(code, 60 000 it., background isolate); per connection HKDF(K, cn‖sn) → c2s / s2c keys; ChaCha20-Poly1305 frames `[phase][nonce][ct+tag]`; handshake AAD names the direction; session nonces are strictly increasing counters |
| Host server | `host_server.dart` | Admission: authenticated hello (else closed silently), fresh client nonce, version, not removed, ≤ 4 guests; `ready` proves the connection key; a returning guest replaces its old link; idle timeout 6 s; `setState` (lobby / recording / paused / ended), `remove` |
| Guest client | `guest_client.dart` | Tries every host address, answers pings (t2 at arrival, t3 at send), streams `sendAudio`, reports `GuestStatus`; `JoinFailure` → Arabic messages |
| Clocks | `clock_sync.dart` | `MonotonicClock`, `CaptureTimestamper`, `ClockSyncEstimator` (min-RTT filter, least-squares drift over 2 min, ±500 ppm cap) |
| Alignment | `alignment.dart` | Log-envelope onsets at 1 ms, normalised xcorr ±300 ms with parabolic peak; accept peak ≥ 0.35 and ratio ≥ 1.15; apply when two estimates agree within 3 ms |
| Fusion | `fusion_engine.dart` | `ChannelRing` (48 s per device, 10 ms validity blocks), elastic placement (contiguous frames within 3 ms stay contiguous), min-statistics noise floors, mix weights ∝ SNR power (50 ms smoothing), `fuseSegment`, `DeviceTimelineEvent`s |
| Session source | `multi_device_source.dart` | Wraps the normal session source when a hub is open (`sessionAudioSourceProvider` → `multiDeviceAwareSource`); implements `SessionSegmentFuser`; forwards pause / resume / stop to guests |
| Hub & views | `hub.dart` | Per-guest clock, battery, level, loss, `networkQualityOf`, alignment feedback; views throttled to 4 Hz |
| Log | `meeting_log.dart` | `multi_device_log:<meeting id>` in the settings table (devices, events, per-segment profiles); deleted with the meeting (`MeetingRepository.delete`) |
| Providers | `multi_device_providers.dart` | `MultiDeviceHostController` (lobby; closes itself after a meeting that reached recording ends), hub holder (no dependency cycle with the session), `GuestSessionController` (capture via `guestAudioSourceProvider` + `SessionPlatformHooks`, reconnects every 2 s for 3 min) |
| Discovery / battery | `discovery.dart`, `battery.dart` | bonsoir `_insato._tcp`; MethodChannel `insato/battery` (MainActivity.kt, AppDelegate.swift, windows/runner/battery_channel.cpp) |
| UI | `host_lobby_screen.dart`, `guest_screens.dart`, `widgets.dart` | Lobby, join (QR / nearby / manual), guest screen, `GuestTile`, `MultiDeviceRecordingCard` (recording screen), `MultiDeviceLogCard` (minutes tab), `MultiDeviceMenuButton` (meetings app bar) |

Single-device meetings are untouched: without an open hub the session source
is the usual one; a segment without a `ChannelProfile` leaves the tracker
and the refinement exactly as before.

## Recording import («استيراد تسجيل»)

`lib/features/import_audio/` (strings `IS`). An existing audio file (phone
call, voice memo, Zoom download) becomes a meeting processed by the same
pipeline as a recording.

```
 file chooser (file_selector)        OS share / "Open in" → native copy into the cache
        │                                   │  MethodChannel insato/shared_audio (takePending / onShared)
        └──────────────► ImportJobController (one job, progress, cancel) ◄── SharedAudioListener (shell)
                                   │
                         RecordingImporter.importFile
   size ≤ 2 GiB, magic bytes (audio_formats) → SessionEnginesFactory.ensureReady
   → ImportAudioDecoder: WAV in pure Dart (readWavChunks) │ else MethodChannel insato/audio_decoder
       (Android MediaExtractor+MediaCodec, iOS AVAssetReader, Windows IMFSourceReader → PCM16)
       → pcmChunksToMono (PcmStreamConverter: downmix + StreamingResampler → 16 kHz mono)
   → meeting (status processing, title/date from container metadata or file name,
     inputDevice = kImportedInputDevice) → recordings/<id>.wav (WavWriter)
   → PostProcessor.reprocessFromAudio(isCancelled:) (VAD → ASR + embeddings → SpeakerTracker
     → refinement → voiceprints) → WAV dropped when "keep audio" is off
   → MeetingJobsController.generateMinutes(automatic: true) (tasks, codes, official, consistency)
```

| Piece | File | Notes |
|---|---|---|
| Formats & limits | `audio_formats.dart` | `AudioContainer` (wav, mp3, aac, mp4/m4a, 3gp, amr-nb/wb, ogg, opus, flac, caf, aiff, webm, wma), `sniffAudioHeader` (magic bytes win; PDF/ZIP/images refused), `kMaxImportBytes` 2 GiB, `kMaxImportDuration` 8 h, `kImportedInputDevice` |
| Decoding | `audio_decoder.dart` | Pull protocol `open → read* → close` (PCM16 at the file's own rate; a chunk never mixes formats, a later chunk may change format, e.g. HE-AAC), `pcmChunksToMono`, `ImportException` / `ImportFailure` with Arabic messages; WAV that Dart cannot read (µ-law, ADPCM) goes to the platform |
| Metadata | `import_metadata.dart` | `parseContainerDate` (ISO 8601, Android `yyyyMMddTHHmmss.SSSZ`; dates before 2000 or in the future ignored), `dateFromFileName` (Samsung `yyMMdd_HHmmss`, Xiaomi / Pixel `yyyyMMdd[_]HHmmss`, `yyyy-MM-dd HH.mm`), `suggestImportTitle` («مكالمة: الاسم» for call recordings) |
| Service | `recording_importer.dart` | Cancel / decode failure deletes the new meeting and its WAV; a transcription failure keeps the meeting (status failed, audio kept) for «إعادة المعالجة» |
| Store | `import_store.dart` | `import_info:<id>` in the settings table (file name, format, codec, rate, size, call / share flags), deleted by `MeetingRepository.delete`; the badge reads `Meeting.inputDevice` |
| Jobs & UI | `import_controller.dart`, `import_ui.dart` | One import at a time, refused during a live recording; confirmation with the legal reminder (checkbox); `ImportProgressCard` (meetings screen), `ImportedBadge` (list and detail), `SharedAudioListener` (shell) |
| Native | `AudioDecoderChannel.kt`, `SharedAudioChannel.kt` (+ `MainActivity.kt`, manifest SEND / SEND_MULTIPLE / VIEW `audio/*`); `AppDelegate.swift` (`AudioDecoderChannel`, `SharedAudioInbox` as a `FlutterSceneLifeCycleDelegate`, `CFBundleDocumentTypes`); `windows/runner/audio_decoder_channel.cpp` (mfplat / mfreadwrite / mfuuid) | No ffmpeg (retired), no paid service. Windows has no share target (picker only) |

Imported meetings use the device key `unknown|imported`: voiceprints learned
on the device microphone are matched against a phone-call recording with the
relaxed cross-device threshold (`knownSpeakerThresholdFor`), and voiceprints
learned mostly from imports are tagged with that key.

receive_sharing_intent was not used: on iOS it needs a Share Extension target
with an App Group (new Xcode target, entitlements, signing — not creatable or
verifiable without Xcode), whereas document types reach the app through the
scene's `openURLContexts` with no extension; the Android side is a few lines
of intent handling.

## v1.2 meeting packages — «حزمة الاجتماع» (offline export / import / merge)

`lib/features/meeting_package/` (strings `PS`), undo storage in
`lib/data/meeting_package_store.dart`. For sites with no internet and no
mobile network: a remote group records on its own device; the recording is
moved as one `.insato` file by any means and merged into the main meeting.

| Piece | File | Notes |
|---|---|---|
| Format | `package_format.dart` | ZIP: `manifest.json` (format / app / schema version, device name + platform, export wall clock + monotonic µs, meeting id / title / start wall clock (`started_at_ms`, time 0 of segments and of `audio.wav`) / duration / context, `includes`, `entries` = SHA-256 + size of every other entry), `transcript.json` (times, text, language, kind, confidences, lock, local speaker key, per-segment SNR, embedding only with voiceprints), `speakers.json` (name, colour, named-by-user, centroid only with voiceprints), optional `minutes.json`, optional `audio.wav` (stored, not deflated) |
| Encryption | `package_crypto.dart` | Optional password: `envelope.json` (PBKDF2-HMAC-SHA256, 150 000 iterations, 16-byte salt; AES-256-GCM) + every entry as `<name>.enc`, encrypted in 1 MiB chunks (nonce = 8 random bytes ‖ chunk index, AAD = entry name ‖ index ‖ last flag: no swapping, reordering or truncation). Pure Dart (`DartAesGcm` / `DartPbkdf2`), run in an isolate |
| Codec | `package_codec.dart` | `encodeMeetingPackage` (recomputes the entry table), `peekMeetingPackage` (encrypted? manifest), `decodeMeetingPackage` verifies every listed entry's size and SHA-256 → `PackageException(tampered / corrupt / notAPackage / unsupportedVersion / passwordRequired / wrongPassword)` |
| Audio | `package_audio.dart` | `WavFileAlignmentAudio` (20 ms profile in one streaming pass, random-access windows), `segmentSnrDb` (90th-percentile level over the 10th-percentile noise floor), `alignRecordings`: wall-clock offset → coarse log-onset xcorr of a busy ≤ 60 s excerpt over ±5 min → fine `estimateLag` (multi-device aligner, 1 ms, ±300 ms) with `AlignmentTracker` thresholds; falls back to the wall clock (different rooms / no audio). `writeMergedWav` (same room: main audio, remote fills gaps; different rooms: mix) |
| Merge rules | `merge_planner.dart` | `planMerge`: main timeline shifted when the remote started earlier; remote segments placed at offset; a duplicate = ≥ 50 % overlap of the shorter segment and similar text (bigram Dice ≥ 0.45), or ≥ 80 % overlap in a same-room recording → the better-SNR text is kept (replaces the main text or is dropped); chronological renumbering. `mapRemoteSpeakers`: voiceprint match (≥ match threshold + 0.05, each library voice once), same user-given name, else new `متحدث N (جهاز: …)`. `remapEvidenceJson` rewrites segment-index references |
| Service | `package_service.dart` | `export` (SNR per segment from the recording, even without the audio), `open`, `importAsNewMeeting`, `previewMerge`, `merge` (snapshot → merged WAV `<id>-merged-<ms>.wav` → segment updates / inserts, minutes + tasks / pending updates / code findings / speaker notes / official record references renumbered, in one transaction → `PostProcessor.refine`), `undoLastMerge`. Segments without embeddings keep the remote attribution (locked) so refinement never treats their speaker as a disposable live label |
| Undo | `lib/data/meeting_package_store.dart` | `meeting_package_undo:<meeting id>` (settings, stack of ≤ 5): meeting fields, all segment fields but embeddings, the voice library rows, the meeting's voiceprint ledger and the renumbered references; restoring re-inserts removed speakers, restores voiceprints, deletes merge-only speakers once unused. `MeetingRepository.delete` → `deleteForMeeting` removes the stack and the pre-merge recordings it kept |
| UI | `package_ui.dart`, `package_providers.dart` | Meeting menu «تصدير حزمة الاجتماع» (options: recording, minutes, voiceprints — off, biometric warning — password), «دمج حزمة اجتماع هنا», «التراجع عن دمج الحزمة»; meetings app bar «استيراد حزمة اجتماع» (summary → new meeting / merge → meeting choice → `MergePreviewDialog` → progress → regenerate minutes?). `PackageFiles` seam: file_selector (any file on Android, `insato` on Windows, UTIs on iOS); export = share sheet on mobile, save dialog on Windows. `IncomingPackageListener` (home shell): Android `insato/open_file` MethodChannel (MainActivity copies VIEW / SEND content to the cache; intent filters for `.insato`, `application/x-insato-package`, zip and octet-stream), iOS document type `app.insato.meeting-package` (copied into `Documents/Inbox`, polled at start / resume) |

Limitations: alignment uses one offset per package (a recording paused on
either device shifts the later part by the pause; such segments fall back
to the order of the clocks); Windows has no file association (use the
import button).

Sharing with the recording import: on Android `MainActivity.isAudioShare`
sends audio types (and SEND_MULTIPLE) to `SharedAudioChannel` and everything
else (`.insato`, the package / zip / octet-stream types) to
`insato/open_file`; on iOS `SharedAudioInbox` ignores `.insato` URLs and
leaves them in `Documents/Inbox` for the package poller.

Navigation (D1): the same five destinations on every platform — meetings,
tasks, ask, voice library, settings (`ShellTab`) — in a bottom
`NavigationBar` on phones and a `NavigationRail` with list / detail panes
from 840 px.

## v1.2 live call («مكالمة إنصاتو الحية»)

`lib/features/live_call/` (strings `LCS`). Two devices on the internet:
a WebRTC voice call, each device transcribing its own microphone, the text
exchanged live, one merged meeting saved on each device.

```
 device A (caller)                 relay (wss, free; we run nothing)          device B (callee)
 «بدء مكالمة» → code + QR                                                     «الانضمام» → code / QR
 K = PBKDF2(code); K_call, room = HKDF(K)   ← same on both sides, code never sent →
 join(room) ───────────────────────► pairs ≤ 2 sockets ◄─────────────────── join(room)
      ◄──── sealed hello / welcome / ready (ChaCha20-Poly1305, K_call, then per-connection keys) ────►
      ──── sealed offer (SDP + DTLS fingerprint) ────►   ◄──── sealed answer ────   ⇄ sealed ICE
 ═══════════════════ WebRTC: audio (AEC/NS/AGC) + data channel, DTLS-SRTP, P2P or TURN ═══════════════════
 data channel: auth = MAC(K_call, role ‖ own fp ‖ peer fp) both ways → active; safety code on both screens
 mic → CallTranscriber (VAD ≤ 7 s → Whisper / cloud ASR + embedding → SpeakerTracker)
        → pend / seg / drop ─────────────────── data channel ───────────────────► remote lines
 ping / pong (1 Hz) → ClockSyncEstimator (multi_device) → remote times on the local timeline
 LiveTranscriptBook (both screens) · echo retraction · CallMeetingWriter (rows live, ordered at the end)
 stop → drain → retime → reorder by time → call log → refine → minutes (selected engine)
```

| Piece | File | Notes |
|---|---|---|
| Code, invite, keys | `call_code.dart` | 12-char Crockford code (multi_device helpers), QR `insato://call?v=1&k=&u=&n=`, K_call / room id by HKDF over the multi_device PBKDF2 key (domain-separated), signaling URL normalisation |
| Signaling protocol | `signaling_protocol.dart` | Relay frames (join / joined / peer / relay / ping / error), sealed call messages, SDP fingerprint parsing, fingerprint MACs, six-digit safety code |
| Signaling client | `signaling_client.dart` | `RelaySocket` (dart:io WebSocket; `?room=` added for sharded relays), `CallSignaling`: callee hello → caller welcome → callee ready (reuses multi_device `SecureChannel`: handshake under K_call, per-connection keys, strict counters), refuses a second hello while a callee is connected, frames processed strictly in order |
| Reference relay | `tools/signaling_server.dart`, `tools/signaling/{worker.js,wrangler.toml,Dockerfile}` | Self-contained dart:io relay (≤ 2 per room, size / rate / join / idle limits, logs counts only); Cloudflare Worker + Durable Object per room with the same protocol; Docker image for free container hosts |
| Peer link | `peer_transport.dart`, `webrtc_peer_transport.dart` | `PeerTransport` seam (fake in tests); flutter_webrtc: `getUserMedia` with echoCancellation / noiseSuppression / autoGainControl, negotiated data channel id 0, unified plan, max-bundle, STUN `stun.l.google.com:19302` + optional TURN / relay-only, W3C stats → RTT, loss, jitter, relayed |
| Data channel | `data_messages.dart` | auth, ping / pong, pend, seg (text, language, kind, confidence, speaker id + name), drop, act (speaking / level), mute, bye |
| State machine | `call_engine.dart` | `LiveCallEngine`: idle → preparing → waitingForPeer / connecting → active ⇄ reconnecting → ended / failed; timeouts (caller wait, callee find, handshake, media, auth, reconnect); end reasons; events serialised; clock sync; echo rules; `CallSnapshot` for the UI |
| Merge | `transcript_merge.dart` | `LiveTranscriptBook` ordered by local time, pending → final, provisional remote times fixed once the clock estimate is ready, echo = similar text (≥ 3 words, bigram Dice ≥ 0.75) within 4 s and not earlier (ties: the callee's line) |
| Local transcription | `call_transcriber.dart` | Normal engines with `SessionEngineRequest.maxSegmentSeconds = 7` (`cappedVadConfig`), `SessionPipeline` with a sink that asks the engine first (echo → not stored), pending ids reused as row ids, mute = silence to the VAD |
| Meeting | `call_meeting_writer.dart` | Remote rows `speakerLocked` (no embedding, refinement never moves them), remote speakers by name or «متحدث N (<device>)», deletions for retractions, final renumbering by start time |
| Log, settings, platform | `call_log.dart`, `call_settings.dart`, `call_platform.dart` | `live_call_log:<meeting id>` (deleted with the meeting); `live_call_settings` (relay URL, TURN URL / user, relay-only, device name, consent) + TURN credential in secure storage, `--dart-define=INSATO_SIGNALING_URL` default; Android FGS microphone + mediaPlayback with a «إيقاف البث» button (communication port), wakelock |
| UI | `live_call_screens.dart`, `live_call_settings_screen.dart`, `widgets.dart` | Entry button on the meetings app bar, start / join (QR scan on Android / iOS), consent notice, call screen (code + QR, indicator with one-tap stop, quality, safety code, live transcript, mute, stop; cannot be left while streaming), outcome + open meeting, settings tile, `LiveCallLogCard` on the minutes tab |

Why this signaling. Requirement: free, no server operated by us, no manual
offer/answer copying. Options checked: manual / QR SDP exchange (rejected
for usability: two large blobs each way, and trickle ICE impossible);
public third-party brokers (PeerJS cloud, public MQTT, ntfy) — free but
outside our control, with message-size and rate limits that SDPs hit, and
their availability is not ours to promise; Firebase-style services need an
account and an SDK per platform. Chosen: a configurable WebSocket URL with
a ~250-line reference relay in the repo that anyone deploys once for free
(Cloudflare Workers free plan, or the Docker image on a free container
host), and that is *untrusted by design*: it relays sealed blobs between
the two sockets of a room id, so a malicious or compromised relay can only
deny service. A distributor can bake the URL in with `--dart-define`.

Raw remote audio. flutter_webrtc exposes no remote PCM to Dart on any
platform (audio is rendered natively; `MediaRecorder` writes an AAC file of
the playout on Android and needs a video track on iOS; nothing on Windows).
So each device archives only its own microphone; the other side's speech is
in the meeting as the transcript that device produced (its microphone is
archived there). With speakers instead of headphones the remote voice is
also faintly present in the local recording.

Microphone sharing. WebRTC and the transcription each open the microphone:
Android uses the `voiceCommunication` source for the transcription capture
(platform AEC), iOS gives the audio session to WebRTC
(`AudioRecorder.ios.manageAudioSession(false)`), Windows allows shared
capture. To verify on devices (see the report).

Pure-Dart modules (`core/`, `audio/pcm.dart`, `audio/wav_writer.dart`,
`diarization/`, `minutes/minutes_prompt.dart`, `minutes/http_support.dart`,
`features/groq/groq_api.dart`) are covered by unit tests in `test/`.

## Arabic-first transcription (v1.2)

* **Spoken languages** (`AppSettingsData.spokenLanguages`, row
  `spoken_languages`, per-meeting override `meeting_speech:<id>` via
  `MeetingSpeechPrefs`): one language is forced; several go through
  `RestrictedLanguageProcessor` (`lib/session/language_processor.dart`,
  `LanguageRestriction` in `lib/speech/language_policy.dart`): Whisper
  detects, but a detection outside the set, low confidence, or a script that
  contradicts the language is re-decoded forced to the preferred language
  (previous segments' one, else the primary), then the others; the best by
  `scoreTranscript` wins. "Any language" uses `LockedLanguageProcessor`:
  detection once over the first 20–30 s (segments concatenated up to
  Whisper's window), locked, switched only by two consecutive confident ≥ 4 s
  detections whose locked re-decode fails. Migration: no row → legacy
  `language_hint` (single language → `[it]`, automatic → `[ar]`).
* Labels follow the text's script (`resolveSegmentLanguage`); Latin-only
  output while decoding Arabic is `AsrRejection.filtered` (kept as
  unintelligible). Whisper's task is always `transcribe`.
* **Dialects** (`lib/speech/arabic_dialects.dart`): stored on a segment as
  `ar-<dialect>`; Groq gets a dialect primer as `prompt` (≤ 180 chars with
  the glossary) and `language` when a single language is set.
* **Gemini transcription** (`lib/speech/gemini_asr_engine.dart`): per window
  of 45–110 s, one `generateContent` request with an interleaved text label
  + `inlineData` (`audio/wav`, base64) per segment, `responseJsonSchema`
  answer `{segments:[{index,text,unintelligible,language,dialect}]}`,
  validated by `parseGeminiTranscription`. Own `GeminiRateGate`; a daily quota
  → `CloudAsrQuotaExhaustedException`.
* **Two-pass** (`lib/speech/final_pass.dart`): `SessionPipeline.onStored`
  feeds stored drafts + audio to `FinalTranscriptionPass` (chain Gemini →
  Groq; failures keep drafts), the UI dims `SessionState.draftSegmentIds`,
  `stop()` finishes the pass before refinement and minutes.
* **Fast live drafts**: with `fastLiveDrafts` (and the recording kept) the
  live model is Whisper Small when installed (`pickFastDraftModelId`); the
  selected model re-transcribes the archive after Stop
  (`SessionEngines.accurateModelId`). Thread count follows physical cores on
  desktops (`recommendedThreadCount`). The shipped sherpa-onnx 2.0.1 binaries
  are CPU builds (no CUDA / DirectML / CoreML provider libraries), so the
  provider stays `cpu`.
* **Re-transcribe** (`MeetingJobsController.retranscribe` →
  `PostProcessor.reprocessFromAudio(asrEngine:, spokenLanguages:, dialect:)`)
  keeps user-locked speakers (`carryOverLocks`); **post-correction**
  (`lib/speech/dialect_correction.dart`) sends suspicious segments with
  context to Gemini / Groq chat, validates per-segment JSON and keeps the
  originals under `asr_correction_undo:<id>`.
## v1.2.1 speaker separation fixes

Field report: several voices (a video played aloud, people in the room)
all labelled «متحدث 1». Causes and fixes (`lib/diarization/`):

| Cause | Fix | Where |
|---|---|---|
| One threshold for every model; ResNet34 puts different voices through one loudspeaker at 0.5–0.65 | `SpeakerModelCalibration` per model (match / refine / link, bounds, `minEmbedMs` 1.5 s, unnamed-voiceprint penalty, consistency drop); a customised Settings value shifts them all | `speaker_calibration.dart` |
| Fixed offline cut (0.5) | `estimateSpeakerClustering`: full average-linkage dendrogram of the long items, weighted silhouette for 2…12 clusters, threshold between the chosen merges, clamped to the model's bounds; no structure → calibrated threshold; `MeetingContext.expectedSpeakers` (context page) or a Gemini cross-check forces the count | `speaker_count.dart` |
| Short / noisy embeddings | `mergeShortNeighbours`: consecutive segments < 1.5 s of one live speaker / call side (gap ≤ 600 ms, never locked ones) clustered as one duration-weighted item, expanded back after | `speaker_count.dart` |
| An automatic voiceprint learned from a collapsed meeting = the average of everybody, matched everyone | `blendedVoiceprints` (reaches its link threshold for ≥ 2 estimated clusters about equally); excluded from linking (unnamed) and never merges clusters (`refineSpeakers(mergeVoiceprintIds:, linkThresholdOf:)`); `PostProcessor` forgets blended unnamed voiceprints | `speaker_count.dart`, `clustering.dart`, `post_processor.dart` |
| Live centroid drift / permissive joins | `SpeakerTracker(consistencyDrop:)`: a long segment joins a cluster only if its similarity to the cluster's own speech (no voiceprint prior) reaches the pairwise threshold grown for the centroid size (√(n/(1+(n−1)·0.7)), ≤ 1.15×) and the cluster's usual self-similarity − drop; unnamed voiceprints need +0.08 | `speaker_tracker.dart`, session / reprocess wiring |

`refineSpeakersAdaptive` wraps `refineSpeakers`; `PostProcessor(adaptiveDiarization: true)` in production (tests of the fixed path keep the default `false`). Model choice: `SpeakerSeparationStore` (`speaker_model_id`, `speaker_hint:<meeting>`), `SherpaSessionEnginesFactory(preferredSpeakerModel:)` → `SessionEngines.speakerModelId` → calibration; the catalog adds `3dspeaker-campplus-zh-en`. Gemini cross-check (`features/speaker_separation/gemini_speaker_check.dart`): ≤ 12 min at 8 kHz inline → transcript with speaker labels → distinct voices (≥ 3 s) → hint → refinement. Synthetic reproductions: `test/diarization/speaker_separation_test.dart`, `test/session/adaptive_refinement_test.dart`.

## v1.2.1 content types («نوع التسجيل»)

`ContentType` (`lib/core/content_type.dart`): official / team meeting, conversation, lecture, interview, call, media. Stored in `meetings.content_type` (schema v7, with `expected_speakers` and `source_url`; `MeetingContext.contentType / expectedSpeakers`, `Meeting.sourceUrl`). Null = team meeting (all earlier meetings). `suggestContentType` (keywords, call / video hints; no evidence → meeting) runs before automatic minutes when no type was chosen.

Non-meeting types: `lib/minutes/content_prompt.dart` — `ContentSpec` (role, tone, sections of shapes point / titled / qa / chapter / quote / term), strict `contentJsonSchema`, `contentSystemPrompt`, `buildContentUserMessage`, `parseContentAnswer` (unknown evidence dropped, chapter times parsed or taken from the first evidence line). `StructuredMinutesEngine` branches on `meeting.type`; the answer is a `Minutes` with `contentType` + `sections` (meeting minutes keep their exact v1.2 JSON, so approval hashes are unchanged). UI: `features/content_types/` (type field + speaker count on the context page, `ContentTypeCard` with change → regenerate, consent reminder for conversations, list badge, `ContentOutputView`, `VideoEvidenceChips`). Meeting-only: official card and menu, superseded resolutions, tasks and consistency tabs, automatic consistency check. Exports: `lib/minutes/content_export.dart` (one outline → Markdown, text, PDF, Word).

## v1.2.1 link and video import («من رابط»)

`lib/features/link_import/`: `classifyMediaLink` (YouTube forms → video id; Drive → `drive.usercontent.google.com/download?…&confirm=t`; Dropbox `dl=1`; OneDrive shares API `u!base64url`; SharePoint `download=1`; private / local addresses refused), `downloadMedia` (streamed to the temp folder, progress, cancel, 1 GiB limit, HTML / non-media refused by content, name from Content-Disposition, extension from magic bytes) → `ImportJobController` (`ImportRequest.sourceUrl / context`). YouTube is never downloaded: with Gemini set up and accepted, `transcribeWithGemini` sends `file_data.file_uri` (public video URL, before the text part, `mediaResolution` low) with a strict transcript schema → `createMeetingFromTranscript` (one automatic speaker per label, no audio, `sourceUrl`, type media) → automatic output; evidence opens the video at `&t=Ns` (url_launcher). `GeminiClient.generateStructured(mediaParts:, extraConfig:)` is the only, additive change to the client. Video containers: `m4v`, `mkv`, `wmv` / `asf`, `avi` (RIFF AVI magic) added to `audio_formats.dart`; Android intent filters `video/*` and SEND `text/plain` (`insato/shared_link`), iOS document types `public.movie`. iOS has no share target for text (needs a share extension): paste the link.

## Free cloud transcription (Groq Whisper)

`GroqAsrEngine` (`lib/speech/cloud_asr_engine.dart`) sends each VAD segment
(prepared like on-device Whisper: quiet audio amplified, short segments
centred in 1 s) as a WAV file: `POST /openai/v1/audio/transcriptions`,
multipart `file`, `model` (`whisper-large-v3` default, or `-turbo`),
`response_format=verbose_json`, `temperature=0`, optional `language` and a
short `prompt` of glossary terms. `parseGroqTranscription` runs the
on-device hallucination filter (`WhisperOutputFilter`), derives confidence
from the segments' `avg_logprob`, and keeps empty / filtered / no-speech
output as unintelligible (F17). Requests are queued under 18 per minute; a
short 429 is waited out, a daily or long refusal raises
`CloudAsrQuotaExhaustedException`: `IsolateSegmentProcessor` then replaces
its embedding-only worker by an on-device ASR worker (when the Whisper model
is installed) for the rest of the meeting and shows an Arabic notice
(`SessionEngines.notices` → session warning).

## Meeting bot (Windows)

`lib/features/meeting_bot/` (strings `BotStrings`). The user pastes a Google
Meet, Microsoft Teams, Zoom or Cisco Webex link (or a Zoom meeting ID and
passcode); Insato starts a dedicated browser that joins as a clearly named
guest («إنصاتو — كاتب المحضر», editable), waits until the organiser admits
it, keeps its microphone and camera off, records the meeting through the
normal pipeline and leaves when the meeting ends. Free, no server.

```
 MeetingBotScreen ─► MeetingBotController (Riverpod, not auto-disposed: schedules run while the app runs)
                         │
                         ▼
                   MeetingBotRunner (pure state machine, 1 s ticks)
   idle → scheduled → launching → joining → waitingAdmission → recording → leaving → ended / failed
          │                │           │              │               │
          │   ChromiumBotBrowserDriver │   page script (bot_scripts.dart, versioned data:
          │   msedge.exe / chrome.exe  │   texts, CSS, button labels per service) via
          │   --remote-debugging-port=0│   Runtime.evaluate over CdpConnection (dart:io WebSocket)
          │   throw-away profile       │
          ▼                            ▼
   SessionBotRecorder: botCaptureTargetProvider = {pid, mode}
     → sessionAudioSourceProvider → meetingBotAwareSource → system-only MixedSessionAudioSource
         over ProcessLoopbackAudioPlatform(pid)  (insato/meeting_bot_audio, windows/runner/bot_audio_*)
         or the F13 system loopback (fallback, warned)
     → MeetingSessionController.start / stop (transcription, speakers, minutes as usual)
```

| Piece | File | Notes |
|---|---|---|
| Links | `meeting_link.dart` | Meet codes, Teams meetup-join / meet / launcher / teams.live.com / teams.cloud.microsoft, Zoom j / w / wc / zoommtg → `app.zoom.us/wc/join/<id>?pwd=` (vanity hosts kept), typed Zoom ID + passcode ("Meeting ID: … Passcode: …", Arabic labels too), Webex meet / join / j.php; Outlook safe links and Google redirects unwrapped |
| Join flows | `bot_scripts.dart` | One versioned file (`kBotScriptsVersion`): per service the page states (unknown, launcher, prejoin, lobby, not_started, verification, in_call, lobby_timeout, denied, removed, ended, invalid, blocked) and action groups (launcher, prejoin, in_call, leave); a fixed ES5 interpreter (`kBotPageScript`). Final states are checked before "in call". Never "end for everyone" |
| DevTools | `cdp.dart` | Commands with ids / replies / errors / timeouts, events, flattened sessions, `DevToolsActivePort` parsing |
| Browser | `browser_driver.dart` | Edge first (Program Files (x86), Program Files, LocalAppData), Chrome fallback; `--lang=en-US`, autoplay allowed, no background throttling, silent fake microphone (`--use-file-for-fake-audio-capture` with a generated WAV of zeros); permissions: microphone granted (the silent file), camera and notifications denied; window minimised unless shown; profile deleted after the run |
| State machine | `bot_runner.dart` | Timeouts: join 2 min, lobby 15 min, host not started 60 min, human check 5 min (window shown, never solved by the bot), alone 2 min, silence 30 min, call missing 2 min, 20 failed probes. Recording starts only when admitted and stops before leaving |
| Audio | `bot_audio.dart` | `chooseBotCaptureMode`; `ProcessLoopbackAudioPlatform` (same events as F13); fallback to system loopback when unsupported or when activation is refused |
| Native | `windows/runner/bot_audio_capture.*`, `bot_audio_channel.*` | `ActivateAudioInterfaceAsync("VAD\Process_Loopback", PROCESS_LOOPBACK, INCLUDE_TARGET_PROCESS_TREE)` resolved from Mmdevapi.dll at run time; 48 kHz stereo PCM16 with AUTOCONVERTPCM; `start` returns only after activation |
| UI | `meeting_bot_screen.dart` | App-bar button on the meetings list (all platforms; phones see why it is Windows-only), tile on the new-meeting form (Windows), link / name / passcode (Zoom) / time / window / consent, live status with stop |

Why a separate browser and not an embedded WebView2 (`webview_windows`):
the bot's audio must come from its own process tree for process-loopback
capture (an embedded WebView2 runs under Insato's own process), no new
plugin or build-time NuGet download is needed, each run gets a throw-away
guest profile, and closing the process ends everything. Edge is the same
engine as the WebView2 runtime and ships with Windows 10 / 11.

## Phone-call mode (وضع المكالمة الهاتفية)

`lib/features/phone_call/` (strings `PCS`). A regular cellular call is
transcribed live while a remote group gathers around one phone on speaker.

```
 Phone Link (Windows)                          speakerphone (any platform)
 mic ──┐ (clock)          loopback ──┐         mic (device-aware source)
       ▼                             ▼                 │
 PhoneLinkSessionAudioSource: per mic frame take the   │
 same number of loopback samples (80 ms pre-roll,      │
 200 ms bound) → localRing / remoteRing (90 s, one     │
 timeline) + noise floors; VAD feed & archive = mix    │
       ▼                                               ▼
 VadSegmenter (telephone VAD: TelephoneAudioProfile.vadFor)
       ▼  MeetingSessionController._onSegment → SessionSegmentFuser.fuseSegment
 attributeCallSegment(local, remote)               classifyBandwidth(samples)
 (10 ms energies, envelope xcorr ±300 ms → echo    (> 4.2 kHz vs 300–3400 Hz:
 gain p25, local = mic ≥ echo + 6 dB)              ≤ −32 dB remote, ≥ −20 dB local)
       ▼                                               ▼
 samples of that side's channel only (remote band-limited 300–3400 Hz)
 + ChannelProfile(partition: local | remote)
       ▼
 SpeakerTracker: candidates / continuity per partition; voiceprint threshold
 per side (knownSpeakerThresholdIn → TelephoneAudioProfile.knownSpeakerThreshold)
       ▼ stop → finishTake → PhoneCallLogStore (`phone_call_log:<id>`)
 PostProcessor.refine (channelProfilesOf ⊃ partitions → refineSpeakers runs
 each side separately), learnFromCorrections (segmentVoiceDevicesOf →
 `telephone|call` tag), minutesInputsFor (callHintOf → MinutesCallHint →
 "Phone call: …" metadata line, remote speakers marked)
```

| Piece | File | Notes |
|---|---|---|
| Models | `phone_call_models.dart` | `PhoneCallMode` (phoneLink / speakerphone), `CallSide` (= partition), `kTelephoneVoiceDeviceKey` |
| Telephone profile | `telephone_profile.dart` | VAD per mode, `TelephoneBandLimiter` (4th-order Butterworth HP 300 Hz × LP 3400 Hz), `measureBandwidth` / `classifyBandwidth`, `knownSpeakerThreshold` (same channel: base; telephone ↔ microphone: −0.10, floor 0.38; two microphones: F18 rule), `resolveCallLanguageHint` (sherpa-onnx Whisper takes no prompt: the language tag is the hint) |
| Attribution | `channel_attribution.dart` | `attributeCallSegment` (bleed suppression, overlap → dominant side), `NoiseFloorTracker` |
| Sources | `phone_link_source.dart`, `speakerphone_source.dart`, `call_session_audio.dart` | `SessionAudioSource` + `SessionInputDeviceReporter` + `SessionSegmentFuser` + `CallSessionAudio` (per-side levels, `CallLiveStats`); `onTakeEnded` disarms the setup after the take |
| Log | `phone_call_log.dart` | `PhoneCallLog` (mode, side per stored segment, echo / overlap / unattributed counters); deleted with the meeting (`kPhoneCallLogKeyPrefix`) |
| Providers | `phone_call_providers.dart` | `phoneCallSetupProvider` (armed for the next recording), `phoneCallSessionPlanProvider` (read by `MeetingSessionController.start`: `adjustRequest` → `SessionEngineRequest.vadConfig` / language), `phoneCallAwareSource` (in `sessionAudioSourceProvider`; while armed it replaces the mixed / multi-device chain), `phoneCallProbeFactoryProvider` |
| UI | `phone_call_setup_screen.dart`, `phone_call_guide.dart`, `phone_call_check.dart`, `phone_call_widgets.dart` | `PhoneCallMenuButton` (meetings app bar) → setup (mode, language, legal consent, Android / iPhone guide, level check) → `startNewMeetingWithContext`; `PhoneCallRecordingCard` (recording screen); `PhoneCallMeetingCard` (minutes tab) |

Shared-layer hooks (all no-ops without a call): `ChannelProfile.partition`,
`SpeakerTracker.knownSpeakerThresholdIn`, `refineSpeakers` partitions,
`SessionEngineRequest.vadConfig` / `withOverrides`, `MinutesInputs.call`,
`PostProcessor(callHintOf:, segmentVoiceDevicesOf:)`. Limitations: the VAD
runs on the mix, so overlapping speech of both sides becomes one segment of
the dominant side; the archive is the mono mix, so re-processing from audio
loses the side attribution; a call is not combined with a multi-device hub.

## Speaker identification details

* Embeddings are L2-normalised; similarity = cosine.
* **Online** (`SpeakerTracker`): for each segment ≥ 1.5 s (v1.2.1,
  calibration `minEmbedMs`), compare to meeting-local clusters first, then to
  global voiceprints. Accept best match if `sim ≥ matchThreshold` (per-model
  calibration, v1.2.1; 0.62 for ResNet34) and the stricter consistency rule
  holds (see "v1.2.1 speaker separation fixes"). Otherwise open a new local cluster,
  labelled `متحدث N`. Segments < 1.0 s inherit the previous speaker if the gap is
  < 1.5 s, else are assigned by best match without creating clusters.
* **Offline refinement** on stop: average-linkage agglomerative clustering over
  all embeddings (v1.2.1: threshold estimated per meeting, see
  `refineSpeakersAdaptive`; the fixed 0.5 remains only for `adaptiveDiarization: false`); clusters are mapped
  back to global speakers by centroid similarity (≥ `enrollThreshold` 0.6 links
  to an existing voiceprint, else a new speaker record is created).
* Voiceprint update: `centroid = normalize((c·n + Σe) / (n + k))`, capped `n`
  at 200 so voices can drift slowly.
* User actions: rename (updates global speaker → all meetings), merge two
  speakers, reassign a single segment, “not a voiceprint” (forget voice),
  delete a speaker.
* Learning from corrections is idempotent through a per-meeting ledger
  (`segment id → speaker id` in the `settings` table, prefix
  `voiceprint_ledger:`). Forgetting a voice, or a merge that drops one side's
  centroid, turns entries into tombstones (`!<speaker id>`): such a segment
  is never learned again while it stays with that speaker, and moving it away
  unlearns nothing. `SpeakerRepository.merge`, `forgetVoice` and `delete`
  rewrite the ledgers of all meetings in their own transaction, so merges
  must go through `PostProcessor.mergeSpeakers` / the repository, never raw
  SQL.
* Live session: renaming the meeting being recorded goes through
  `MeetingSessionController.renameMeeting`, which also updates the session
  title and the Android recording notification
  (`SessionPlatformHooks.onTitleChanged`). While stopping, the user can
  choose “finish later” (`finishLater()`): the remaining queue is dropped and
  the meeting is marked for re-processing from the archived audio.

## Minutes generation

* Transcript is rendered one line per segment with its id,
  `[#42 hh:mm:ss] <speaker name> (<lang>): text`; unintelligible segments
  (F17) appear as `[غير مفهوم — مقطع #n، m ث]`. Evidence arrays in the answer
  cite these ids (see docs/V11-CONTRACTS.md).
* System prompt (Arabic + English rules): faithful, no invention, Modern
  Standard Arabic, preserve names/numbers/terms (original in parentheses when
  useful), attribute statements to speakers, mark uncertainty.
* Output is constrained by a JSON schema (see `minutes_prompt.dart`) → `Minutes`.
* Gemini (default): `POST …/v1beta/models/{model}:streamGenerateContent?alt=sse`
  with `x-goog-api-key`, `systemInstruction`, `generationConfig.responseMimeType
  = application/json` and `responseJsonSchema` (fallback `responseSchema`, then
  plain JSON mode + tolerant repair). `finishReason` / `promptFeedback` are
  checked; 429s are waited out once when short and never hammered
  (`GeminiRateGate`). A missing model triggers `models.list` discovery.
* Groq (free plan, `lib/features/groq/`): `POST
  https://api.groq.com/openai/v1/chat/completions` with `Authorization:
  Bearer`, through `LlmServerClient` (the F14 local-server client with an API
  key, non-streaming requests and provider options). `response_format:
  json_schema` for models that support it (strict for gpt-oss), otherwise
  `json_object` with the schema in the system prompt; a
  `json_validate_failed` refusal hands `failed_generation` to the tolerant
  parser / repair pass. The model is configurable; by default the largest
  Llama / Qwen / gpt-oss model of the key's live list (`GET
  /openai/v1/models`). Free limits are per minute (requests, tokens) and per
  day: the per-minute token limit is learned from `x-ratelimit-limit-tokens`
  and "request too large" refusals; a request that does not fit is processed
  map-reduce (`LocalLlmMinutesBackend`), and an automatically chosen model
  whose limit is too small for the minutes prompt is replaced by the next
  one. A per-minute 429 is waited out (Retry-After ≤ 65 s,
  `waitingForQuota`); a daily limit fails with an Arabic message and blocks
  further requests (`GroqRateGate`).
* Free-cloud fallback: `QuotaFallbackMinutesBackend` wraps Gemini / Groq. On
  a daily-quota refusal, if the other free cloud engine has a key and an
  accepted notice, it is used (setting `cloudFallbackAuto`) or offered
  (`MinutesQuotaExhaustedException` → the minutes tab's «اكتب المحضر بـ …»,
  which runs that job once through `runWithMinutesEngine`).
* The answer is validated (`sanitizeMinutes`: evidence ids, agenda order,
  known task ids, opted-in speakers only) and its tasks / pending task
  updates / speaker notes / code findings are stored with the minutes
  (`MinutesArtifactsWriter`).
* The user can regenerate minutes after renaming speakers.

## Web build (browser / phone PWA)

The same codebase compiles to the web (`flutter build web --release
--base-href /insato/app/ --no-web-resources-cdn`), published on GitHub Pages
at `/insato/app/` by `.github/workflows/pages.yml` (landing page at
`/insato/`). Mobile-first PWA: `web/manifest.json` (standalone, `dir: rtl`,
`lang: ar`, maskable icons rendered from `assets/brand`), `web/index.html`
(RTL loading screen, `viewport-fit=cover`, iOS meta tags, install hint via
`beforeinstallprompt` / Safari instructions) and `web/sw.js` (network-first
service worker with cache fallback, so the shell opens offline).

| Concern | Native | Web |
|---|---|---|
| `dart:io` | `dart:io` | `lib/platform/io.dart` exports `dart:io` natively and `io_web.dart` on the web: `File`, `Directory`, `RandomAccessFile`, `IOSink`, `Platform` (all `is*` false), a browser `WebSocket`, and stubs (`Process`, `HttpServer`, `NetworkInterface`) that throw `UnsupportedError`. Files live in an in-memory file system persisted to IndexedDB (`insato-files`) in 1 MiB chunks; only dirty chunks are rewritten, `/tmp` is not persisted; `navigator.storage.persist()` is requested |
| path_provider | plugin | `lib/platform/path_provider.dart` → fixed virtual dirs `/insato/{documents,support,cache}`, `/tmp/insato` |
| Isolates | `Isolate.run`, worker isolate | `lib/platform/isolates.dart` runs inline; `ProcessingIsolate._inline` runs the engines on the page thread with the same ordering / error semantics |
| Database | drift native SQLite | drift `WasmDatabase` (`web/sqlite3.wasm` from sqlite3 3.9.1, `web/drift_worker.js` from drift 2.35.4); OPFS where available, else IndexedDB (GitHub Pages cannot send COOP/COEP headers, so usually `sharedIndexedDb`) |
| API keys | flutter_secure_storage (Keychain / Keystore / DPAPI) | flutter_secure_storage web (WebCrypto-encrypted values in localStorage; the key is in the same origin, so this is not real protection — said in Settings → Privacy) |
| Microphone | `record` PCM16 stream | `record_web` PCM16 stream through its AudioWorklet (resampled to 16 kHz; `PcmStreamConverter` still converts whatever format is delivered); wakelock_plus keeps the screen on |
| VAD | sherpa-onnx FFI | sherpa-onnx WebAssembly (`sherpa_onnx_web` assets); `speech/sherpa_runtime_web.dart` loads the module and copies the model from the virtual file system into Emscripten's FS. The model is served by the site (`web/models/silero_vad.onnx`, fetched at build time by `tools/fetch_web_models.sh`, because GitHub release downloads send no CORS headers) and installed automatically |
| ASR | Whisper on-device, Groq, Gemini | Gemini (default) or Groq only; `asrLocal` maps to Gemini; Whisper hidden (`ModelCatalog.webModels` = VAD only) |
| Voiceprints | sherpa-onnx speaker embeddings | none (`NoVoiceprintEmbedder`: the WASM build has no embedding API). Imports ≤ 15 min use `GeminiDirectImport` (one inline 8 kHz request with speaker labels) |
| Import decoding | MethodChannel decoders | Web Audio `decodeAudioData` in an `OfflineAudioContext` at 16 kHz (`web_audio_decoder.dart`), also for the audio track of MP4 / WebM video |
| Files out | share sheet / exports folder | browser download (`platform/browser_download.dart`) |
| Playback | `DeviceFileSource` | `BytesSource` from the virtual file system (`platform/audio_source.dart`) |
| Hidden | — | meeting bot, multi-device host/guest, Windows system audio / Phone Link, local GGUF engine, Whisper models, voiceprint settings |

CORS: `generativelanguage.googleapis.com` answers browser preflights for any
origin (checked from the build environment); Groq's OpenAI-compatible API is
used from browsers by its own SDK, but could not be checked from the build
environment. A local Ollama / LM Studio server must allow the Pages origin
(`OLLAMA_ORIGINS`). Direct file links in «من رابط» usually fail (sites send
no CORS headers); YouTube links work because Gemini fetches them.

Tests: `test/platform/web_support_test.dart` (VM: native behaviour is
unchanged) and `test/platform/web_io_test.dart` (`flutter test --platform
chrome`: the virtual file system).

## Privacy

* Recordings, transcripts and voiceprints are stored only on device (cloud
  ASR sends audio segments to Groq, see below). Data root
  (`AppPaths`): the app documents directory on Android/iOS (excluded from
  backups); `%LOCALAPPDATA%\Insato\Insato` on Windows (never Documents, which
  is shared and often OneDrive-synced; v1 data is migrated from there at
  start-up, before the database opens). `Meeting.audioPath` stores only the
  file name; readers resolve it with `AppPaths.resolveRecording`, and
  `MeetingRepository.delete` removes the file from the current recordings
  directory (`recordingsDirProvider`) as well as a legacy absolute path.
* With on-device ASR only the *text transcript* is sent to the selected
  minutes engine (Google Gemini by default — on its free tier Google may use
  the content to improve its products, which Settings states and the user
  accepts before the first request — or Groq, whose stated policy is not to
  train on API data, also behind an accepted notice; nothing with a local
  engine). With cloud ASR, audio segments go to Groq (Whisper) after the user
  accepted its own notice. All of this is explained in Settings and in the
  consent reminder. 1.2 removed the paid engines (Claude, Deepgram):
  `AppSettings.migrateToFreeEngines` moves their users to Gemini / on-device
  (or Groq Whisper with its notice accepted) and deletes their stored keys.
* API keys live only in flutter_secure_storage. On iOS the keychain items
  use `AfterFirstUnlockThisDeviceOnly` (readable while locked during a
  background recording; never migrated to another device); `main()` calls
  `SecureSettings.migrateAccessibility()` once in the foreground to rewrite
  keys stored with the old class. A keystore read failure raises
  `SecureStorageUnavailableException`, which is never treated as "no key":
  cloud ASR keeps the key read earlier in the session (or fails the segment
  as transient), automatic minutes are postponed
  (`MinutesOutcome.postponedKeyUnavailable`), and Settings shows the key
  state as unknown.
* A recording-consent reminder is shown before the first recording.
* Phone-call mode: Insato only records the PC speakers (loopback) and the
  microphone; it never touches the phone network or Phone Link. The setup
  screen requires confirming that every party is informed (call-recording
  laws). The call log (mode, side per segment) is deleted with the meeting.
* Multi-device meetings (v1.2 C): guest audio goes only to the host over the
  LAN, encrypted and authenticated with a key derived from the join code
  (never transmitted); guests store nothing; the host advertises only its
  device name and session id over mDNS while the lobby is open.
* Meeting packages: a `.insato` file leaves the device only when the user
  shares or saves it. It contains the transcript, speaker names, the device
  name and, as chosen on export, the recording and minutes; voiceprints
  (speaker centroids and segment embeddings) only when the user opts in on
  that export (never remembered). A password encrypts every entry
  (AES-256-GCM); without one the file is readable by whoever holds it.
* Live call (v1.2): started by a person on each device (consent notice
  before the first call); audio DTLS-SRTP peer-to-peer or via the user's
  TURN; the signaling relay only sees a room id, IP addresses and sealed,
  authenticated setup messages; text and speaker names cross the encrypted
  data channel, voiceprints never; each device stores its own microphone,
  the merged transcript and the call log; persistent indicator + one-tap
  stop, Android ongoing notification; the call ends with the app.
