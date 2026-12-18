// UI of «من رابط»: the dialog (paste a link, see what will happen, legal
// confirmation), the button of the meeting-sources bar, the progress card
// and the listener of links shared to the app (Android "Share" of text).

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/navigation.dart';
import '../../ui/widgets/common.dart';
import 'link_classifier.dart';
import 'link_import_controller.dart';
import 'strings.dart';

/// Arabic description of what happens with [link].
String describeLink(MediaLink link) => switch (link.kind) {
  MediaLinkKind.youtube => LS.kindYoutube,
  MediaLinkKind.googleDrive => LS.kindDrive,
  MediaLinkKind.dropbox => LS.kindDropbox,
  MediaLinkKind.oneDrive => LS.kindOneDrive,
  MediaLinkKind.direct => LS.kindDirect,
};

/// «من رابط»: asks for the link and starts the job.
Future<void> linkImportFlow(
  BuildContext context,
  WidgetRef ref, {
  String? initialText,
}) async {
  final result = await showDialog<LinkRequest>(
    context: context,
    builder: (_) => LinkImportDialog(initialText: initialText),
  );
  if (result == null || !context.mounted) return;
  final id = await ref.read(linkImportProvider.notifier).start(result);
  if (!context.mounted) return;
  final s = ref.read(linkImportProvider);
  if (s.phase == LinkPhase.failed && s.errorAr != null) {
    showSnack(context, s.errorAr!, error: true);
  } else if (id != null) {
    unawaited(openMeeting(context, ref, id));
  }
}

/// The dialog.
class LinkImportDialog extends StatefulWidget {
  /// Creates the dialog.
  const LinkImportDialog({super.key, this.initialText});

  /// Text to prefill (a shared link).
  final String? initialText;

  @override
  State<LinkImportDialog> createState() => _LinkImportDialogState();
}

class _LinkImportDialogState extends State<LinkImportDialog> {
  late final TextEditingController _link = TextEditingController(
    text: widget.initialText ?? '',
  );
  final TextEditingController _title = TextEditingController();
  bool _confirmed = false;

  @override
  void dispose() {
    _link.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text;
    if (t != null && mounted) setState(() => _link.text = t.trim());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = _link.text.trim().isEmpty ? null : classifyMediaLink(_link.text);
    final link = c?.link;
    final problem = c?.problem;
    return AlertDialog(
      icon: const Icon(Icons.link_rounded),
      title: const Text(LS.dialogTitle),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(LS.dialogBody),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('link-input'),
            controller: _link,
            keyboardType: TextInputType.url,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: LS.linkLabel,
              hintText: LS.linkHint,
              border: const OutlineInputBorder(),
              errorText: switch (problem) {
                null => null,
                LinkProblem.noUrl => LS.noUrl,
                LinkProblem.unsupportedScheme => LS.badScheme,
                LinkProblem.localAddress => LS.localAddress,
              },
              suffixIcon: IconButton(
                tooltip: LS.paste,
                icon: const Icon(Icons.content_paste_rounded),
                onPressed: _paste,
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (link != null) ...[
            const SizedBox(height: 8),
            Text(
              describeLink(link),
              key: const ValueKey('link-kind'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('link-title'),
            controller: _title,
            decoration: const InputDecoration(
              labelText: LS.titleLabel,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const ValueKey('link-legal'),
            value: _confirmed,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(LS.legal, style: theme.textTheme.bodySmall),
            onChanged: (v) => setState(() => _confirmed = v ?? false),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(LS.cancel),
        ),
        FilledButton(
          key: const ValueKey('link-start'),
          onPressed: link != null && _confirmed
              ? () => Navigator.of(context).pop(
                  LinkRequest(text: _link.text, title: _title.text),
                )
              : null,
          child: const Text(LS.start),
        ),
      ],
    );
  }
}

/// The «من رابط» button of the meeting-sources bar.
class LinkImportButton extends ConsumerWidget {
  /// Creates the button.
  const LinkImportButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    tooltip: LS.tooltip,
    icon: const Icon(Icons.add_link_rounded),
    onPressed: () => linkImportFlow(context, ref),
  );
}

/// Progress / result of the link job (meetings screen).
class LinkImportProgressCard extends ConsumerWidget {
  /// Creates the card.
  const LinkImportProgressCard({
    super.key,
    required this.onOpen,
    this.padding = EdgeInsets.zero,
  });

  /// Opens a meeting.
  final ValueChanged<String> onOpen;

  /// Outer padding.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(linkImportProvider);
    if (s.phase == LinkPhase.idle) return const SizedBox.shrink();
    final ctrl = ref.read(linkImportProvider.notifier);
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Card(
        key: const ValueKey('link-progress'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.link_rounded),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      LS.progressTitle,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  if (s.isRunning)
                    TextButton(onPressed: ctrl.cancel, child: const Text(LS.cancel))
                  else ...[
                    if (s.meetingId != null)
                      TextButton(
                        onPressed: () => onOpen(s.meetingId!),
                        child: const Text(LS.openMeeting),
                      ),
                    if (s.needsGemini)
                      TextButton(
                        onPressed: () => openSettingsScreen(context),
                        child: const Text(LS.openSettings),
                      ),
                    IconButton(
                      tooltip: LS.cancel,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: ctrl.clear,
                    ),
                  ],
                ],
              ),
              Text(
                s.errorAr ?? s.statusAr ?? '',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: s.errorAr != null ? theme.colorScheme.error : null,
                ),
              ),
              if (s.isRunning) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(value: s.progress),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Channel of links shared to the app (Android).
const MethodChannel kSharedLinkChannel = MethodChannel('insato/shared_link');

/// Offers links shared to the app (Android "Share" of a text / URL) for
/// «من رابط». iOS needs a share extension for text and is not covered
/// (paste the link instead).
class SharedLinkListener extends ConsumerStatefulWidget {
  /// Creates the listener.
  const SharedLinkListener({super.key, required this.child, this.onShared});

  /// The shell.
  final Widget child;

  /// Called when a link arrives (e.g. to show the meetings tab).
  final VoidCallback? onShared;

  @override
  ConsumerState<SharedLinkListener> createState() => _SharedLinkListenerState();
}

class _SharedLinkListenerState extends ConsumerState<SharedLinkListener> {
  @override
  void initState() {
    super.initState();
    if (!isAndroidPlatform()) return;
    kSharedLinkChannel.setMethodCallHandler((call) async {
      if (call.method == 'shared' && call.arguments is String) {
        _offer(call.arguments as String);
      }
      return null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final t = await kSharedLinkChannel.invokeMethod<String>('initial');
        if (t != null) _offer(t);
      } catch (_) {
        // No native side (tests, other platforms).
      }
    });
  }

  @override
  void dispose() {
    if (isAndroidPlatform()) kSharedLinkChannel.setMethodCallHandler(null);
    super.dispose();
  }

  void _offer(String text) {
    if (!mounted) return;
    if (classifyMediaLink(text).link == null) {
      showSnack(context, LS.noUrl, error: true);
      return;
    }
    widget.onShared?.call();
    unawaited(linkImportFlow(context, ref, initialText: text));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// True on Android (a seam: false in widget tests on the host).
bool isAndroidPlatform() =>
    !kIsWebPlatform && defaultTargetPlatform == TargetPlatform.android;

/// Never web here (Insato has no web build).
const bool kIsWebPlatform = false;
