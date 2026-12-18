// «إعادة التفريغ بدقة أعلى» (v1.2): re-transcribes a meeting from its kept
// audio with a free cloud engine (Gemini or Groq Whisper) and a chosen
// language set / dialect, keeping user-locked speaker assignments, then
// offers to regenerate the minutes. Also the dialect post-correction and
// its undo. Every flow reports through the meeting's job state and never
// throws.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../data/meeting_speech_prefs.dart';
import '../data/secure_settings.dart';
import '../session/providers.dart';
import '../session/transcription_services.dart';
import '../speech/arabic_dialects.dart';
import 'transcription_strings.dart';
import 'widgets/common.dart';
import 'widgets/dialogs.dart';
import 'widgets/speech_settings.dart';

/// The choice made in the re-transcription dialog.
class RetranscribeChoice {
  /// Creates a choice.
  const RetranscribeChoice({
    required this.engine,
    required this.languages,
    required this.dialect,
  });

  /// `AppSettingsData.asrGemini` or `asrCloud`.
  final String engine;

  /// Spoken languages (ordered; empty = any).
  final List<String> languages;

  /// Dialect.
  final ArabicDialect dialect;
}

/// Runs the whole flow for [meeting].
Future<void> retranscribeFlow(
  BuildContext context,
  WidgetRef ref,
  Meeting meeting,
) async {
  final AppSettingsData settings;
  final List<String> engines;
  MeetingSpeechOverride speech;
  try {
    settings = await ref.read(appSettingsProvider).load();
    engines = await availableRetranscribeEngines(
      ref.read(secureSettingsProvider),
      settings,
    );
    speech = await ref.read(meetingSpeechPrefsProvider).get(meeting.id);
  } catch (_) {
    if (context.mounted) {
      showSnack(context, AsrS.retranscribeNoEngine, error: true);
    }
    return;
  }
  if (!context.mounted) return;
  if (engines.isEmpty) {
    showSnack(context, AsrS.retranscribeNoEngine, error: true);
    return;
  }
  final choice = await showDialog<RetranscribeChoice>(
    context: context,
    builder: (_) => RetranscribeDialog(
      engines: engines,
      languages: speech.languagesFor(settings),
      dialect: speech.dialectFor(settings),
    ),
  );
  if (choice == null || !context.mounted) return;
  final jobs = ref.read(meetingJobsProvider(meeting.id).notifier);
  final ok = await jobs.retranscribe(
    asrEngine: choice.engine,
    spokenLanguages: choice.languages,
    dialect: choice.dialect,
  );
  if (!ok || !context.mounted) return;
  await offerMinutesRegeneration(context, ref, meeting.id);
}

/// Asks whether to regenerate the minutes after the transcript changed.
Future<void> offerMinutesRegeneration(
  BuildContext context,
  WidgetRef ref,
  String meetingId,
) async {
  final regenerate = await showConfirmDialog(
    context,
    title: AsrS.offerMinutesTitle,
    body: AsrS.offerMinutesBody,
    confirmLabel: AsrS.regenerate,
    icon: Icons.auto_awesome,
  );
  if (regenerate) {
    unawaited(ref.read(meetingJobsProvider(meetingId).notifier).generateMinutes());
  }
}

/// The dialect post-correction of [meeting], then the minutes offer.
Future<void> correctTranscriptFlow(
  BuildContext context,
  WidgetRef ref,
  Meeting meeting,
) async {
  final ok = await ref
      .read(meetingJobsProvider(meeting.id).notifier)
      .correctTranscript();
  if (ok && context.mounted) {
    await offerMinutesRegeneration(context, ref, meeting.id);
  }
}

/// Dialog: engine, spoken languages and dialect of a re-transcription.
class RetranscribeDialog extends StatefulWidget {
  /// Creates the dialog.
  const RetranscribeDialog({
    super.key,
    required this.engines,
    required this.languages,
    required this.dialect,
  });

  /// Available cloud engines (most accurate first).
  final List<String> engines;

  /// Initial languages.
  final List<String> languages;

  /// Initial dialect.
  final ArabicDialect dialect;

  @override
  State<RetranscribeDialog> createState() => _RetranscribeDialogState();
}

class _RetranscribeDialogState extends State<RetranscribeDialog> {
  late String _engine = widget.engines.first;
  late List<String> _languages = List.of(widget.languages);
  late ArabicDialect _dialect = widget.dialect;

  static String _engineName(String e) =>
      e == AppSettingsData.asrGemini ? AsrS.engineGemini : AsrS.engineGroq;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text(AsrS.retranscribeTitle),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(AsrS.retranscribeBody, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
              Text(AsrS.retranscribeEngine, style: theme.textTheme.titleSmall),
              for (final e in widget.engines)
                ListTile(
                  key: ValueKey('retranscribe-$e'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    e == _engine
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: e == _engine ? theme.colorScheme.primary : null,
                  ),
                  title: Text(_engineName(e)),
                  onTap: () => setState(() => _engine = e),
                ),
              const SizedBox(height: 8),
              Text(AsrS.languagesTitle, style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              SpokenLanguagesSelector(
                selected: _languages,
                onChanged: (v) => setState(() => _languages = v),
              ),
              const SizedBox(height: 12),
              DialectPicker(
                value: _dialect,
                onChanged: (d) =>
                    setState(() => _dialect = d ?? ArabicDialect.auto),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(AsrS.later),
        ),
        FilledButton(
          key: const ValueKey('retranscribe-start'),
          onPressed: () => Navigator.of(context).pop(
            RetranscribeChoice(
              engine: _engine,
              languages: _languages,
              dialect: _dialect,
            ),
          ),
          child: const Text(AsrS.retranscribeStart),
        ),
      ],
    );
  }
}
