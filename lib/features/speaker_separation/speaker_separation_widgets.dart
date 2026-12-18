// Settings tile of the speaker embedding model, and the meeting-menu flow
// of the Gemini speaker-count cross-check.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors.dart';
import '../../core/models.dart';
import '../../speech/model_catalog.dart';
import '../../ui/widgets/common.dart';
import '../../ui/widgets/dialogs.dart';
import 'gemini_speaker_check.dart';
import 'speaker_separation_settings.dart';
import 'strings.dart';

/// Chooses the speaker embedding model (Settings → المتحدثون).
class SpeakerModelTile extends ConsumerWidget {
  /// Creates the tile.
  const SpeakerModelTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(speakerSeparationSettingsProvider).value;
    final models = ModelCatalog.ofKind(ModelKind.speaker);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: DropdownButtonFormField<String?>(
        key: ValueKey('speaker-model-${current?.speakerModelId}'),
        initialValue: current?.speakerModelId,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: SSS.modelLabel,
          helperText: SSS.modelHelper,
          helperMaxLines: 4,
          prefixIcon: Icon(Icons.fingerprint_rounded),
        ),
        items: [
          const DropdownMenuItem<String?>(
            value: null,
            child: Text(SSS.automatic),
          ),
          for (final m in models)
            DropdownMenuItem<String?>(
              value: m.id,
              child: Text(m.displayNameAr, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (id) async {
          await ref.read(speakerSeparationStoreProvider).setSpeakerModelId(id);
          ref.invalidate(speakerSeparationSettingsProvider);
        },
      ),
    );
  }
}

/// Meeting menu: confirm, send, report.
Future<void> geminiSpeakerCheckFlow(
  BuildContext context,
  WidgetRef ref,
  Meeting meeting,
) async {
  final ok = await showConfirmDialog(
    context,
    title: SSS.checkTitle,
    body: SSS.checkBody,
    confirmLabel: SSS.checkConfirm,
    icon: Icons.record_voice_over_rounded,
  );
  if (!ok || !context.mounted) return;
  showSnack(context, SSS.checkRunning);
  try {
    final (outcome, n) = await runGeminiSpeakerCheck(ref, meeting);
    if (!context.mounted) return;
    switch (outcome) {
      case SpeakerCheckOutcome.done:
        showSnack(context, SSS.checkDone(n!));
      case SpeakerCheckOutcome.needsGemini:
        showSnack(context, SSS.needsGemini, error: true);
      case SpeakerCheckOutcome.noAudio:
        showSnack(context, SSS.noAudio, error: true);
      case SpeakerCheckOutcome.nothingHeard:
        showSnack(context, SSS.nothingHeard, error: true);
    }
  } on InsatoException catch (e) {
    if (context.mounted) {
      showSnack(context, SSS.failed(e.messageAr), error: true);
    }
  } catch (_) {
    if (context.mounted) {
      showSnack(context, SSS.failed('خطأ غير متوقع'), error: true);
    }
  }
}
