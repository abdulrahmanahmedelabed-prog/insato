// Widgets of content types: the type / speaker-count fields of the context
// page, the type card of the minutes tab (change + regenerate, consent
// reminder for private conversations), the list badge, the rendering of
// non-meeting outputs and the evidence links of a YouTube meeting.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart' as ul;

import '../../core/models.dart';
import '../../core/time_format.dart';
import '../../session/providers.dart';
import '../../ui/widgets/common.dart';
import '../link_import/link_classifier.dart';
import 'strings.dart';

/// Icon of a type.
IconData contentTypeIcon(ContentType t) => switch (t) {
  ContentType.officialMeeting => Icons.gavel_rounded,
  ContentType.teamMeeting => Icons.groups_rounded,
  ContentType.conversation => Icons.local_cafe_rounded,
  ContentType.lecture => Icons.school_rounded,
  ContentType.interview => Icons.mic_external_on_rounded,
  ContentType.call => Icons.call_rounded,
  ContentType.media => Icons.smart_display_rounded,
};

/// Dropdown of the content type (null = automatic).
class ContentTypeField extends StatelessWidget {
  /// Creates the field.
  const ContentTypeField({
    super.key,
    required this.value,
    required this.onChanged,
    this.allowAutomatic = true,
  });

  /// Current type id (null = automatic).
  final String? value;

  /// Called with the new id (null = automatic).
  final ValueChanged<String?> onChanged;

  /// Offer «تلقائي».
  final bool allowAutomatic;

  @override
  Widget build(BuildContext context) {
    final current = ContentType.tryParse(value);
    return DropdownButtonFormField<ContentType?>(
      key: const ValueKey('content-type-field'),
      initialValue: current,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: CTS.header,
        helperText: CTS.helper,
        helperMaxLines: 3,
      ),
      items: [
        if (allowAutomatic)
          const DropdownMenuItem<ContentType?>(
            value: null,
            child: Text(CTS.automatic),
          ),
        for (final t in ContentType.values)
          DropdownMenuItem<ContentType?>(
            value: t,
            child: Row(
              children: [
                Icon(contentTypeIcon(t), size: 20),
                const SizedBox(width: 8),
                Flexible(child: Text(t.labelAr, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
      ],
      onChanged: (t) => onChanged(t?.id),
    );
  }
}

/// Reminder shown for private conversations.
class ConversationConsentNotice extends StatelessWidget {
  /// Creates the notice.
  const ConversationConsentNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('conversation-consent'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.privacy_tip_outlined, color: scheme.onTertiaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              kConversationConsentNoticeAr,
              style: TextStyle(color: scheme.onTertiaryContainer),
            ),
          ),
        ],
      ),
    );
  }
}

/// Optional number of speakers (1..30); empty = unknown.
class SpeakerCountField extends StatefulWidget {
  /// Creates the field.
  const SpeakerCountField({
    super.key,
    required this.value,
    required this.onChanged,
  });

  /// Current hint.
  final int? value;

  /// New hint (null = cleared or invalid).
  final ValueChanged<int?> onChanged;

  @override
  State<SpeakerCountField> createState() => _SpeakerCountFieldState();
}

class _SpeakerCountFieldState extends State<SpeakerCountField> {
  late final TextEditingController _c = TextEditingController(
    text: widget.value?.toString() ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const ValueKey('speaker-count-field'),
    controller: _c,
    keyboardType: TextInputType.number,
    decoration: InputDecoration(
      labelText: CTS.speakersLabel,
      helperText: CTS.speakersHelper,
      helperMaxLines: 2,
      errorText: _error,
      prefixIcon: const Icon(Icons.people_alt_outlined),
    ),
    onChanged: (v) {
      final t = v.trim();
      final n = int.tryParse(t);
      final ok = t.isEmpty || (n != null && n >= 1 && n <= 30);
      setState(() => _error = ok ? null : CTS.speakersInvalid);
      widget.onChanged(ok && t.isNotEmpty ? n : null);
    },
  );
}

/// Small type badge (meetings list).
class ContentTypeBadge extends StatelessWidget {
  /// Creates the badge.
  const ContentTypeBadge({super.key, required this.type});

  /// The type.
  final ContentType type;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: CTS.current(type.labelAr),
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(contentTypeIcon(type), size: 14, color: scheme.onSecondaryContainer),
            const SizedBox(width: 4),
            Text(
              type.labelAr,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSecondaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a new type of [meeting], stores it and offers to regenerate.
Future<void> changeContentTypeFlow(
  BuildContext context,
  WidgetRef ref,
  Meeting meeting,
) async {
  final chosen = await showDialog<ContentType>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text(CTS.dialogTitle),
      children: [
        for (final t in ContentType.values)
          SimpleDialogOption(
            key: ValueKey('type-${t.id}'),
            onPressed: () => Navigator.of(ctx).pop(t),
            child: Row(
              children: [
                Icon(contentTypeIcon(t)),
                const SizedBox(width: 12),
                Expanded(child: Text(t.labelAr)),
                if (t == meeting.type) const Icon(Icons.check_rounded),
              ],
            ),
          ),
      ],
    ),
  );
  if (chosen == null || chosen == meeting.type && meeting.context.contentType != null) {
    return;
  }
  await ref.read(meetingRepositoryProvider).setContentType(meeting.id, chosen);
  if (!context.mounted) return;
  if (meeting.minutes == null) {
    showSnack(context, CTS.saved);
    return;
  }
  final again = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: const Text(CTS.regenerateOffer),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text(CTS.later),
        ),
        FilledButton(
          key: const ValueKey('type-regenerate'),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text(CTS.regenerate),
        ),
      ],
    ),
  );
  if (again == true) {
    unawaited(
      ref.read(meetingJobsProvider(meeting.id).notifier).generateMinutes(),
    );
  }
}

/// Type card of the minutes tab.
class ContentTypeCard extends ConsumerWidget {
  /// Creates the card.
  const ContentTypeCard({super.key, required this.meeting});

  /// The meeting.
  final Meeting meeting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = meeting.type;
    final m = meeting.minutes;
    final written = m == null
        ? null
        : ContentType.effective(m.contentType ?? ContentType.teamMeeting.id);
    // Meeting minutes fit both meeting types; any other change needs a
    // new output.
    final mismatch = written != null &&
        written != t &&
        !(written.isMeeting && t.isMeeting);
    return Card(
      key: const ValueKey('content-type-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(contentTypeIcon(t)),
                const SizedBox(width: 8),
                Expanded(child: Text(CTS.current(t.labelAr))),
                TextButton(
                  onPressed: () => changeContentTypeFlow(context, ref, meeting),
                  child: const Text(CTS.change),
                ),
              ],
            ),
            if (mismatch)
              Text(
                CTS.outputOfOtherType(written.labelAr),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (t == ContentType.conversation) const ConversationConsentNotice(),
          ],
        ),
      ),
    );
  }
}

/// Opens [uri] outside the app (overridable in tests).
final urlOpenerProvider = Provider<Future<bool> Function(Uri uri)>(
  (ref) =>
      (uri) => ul.launchUrl(uri, mode: ul.LaunchMode.externalApplication),
);

/// The YouTube link of [meeting], if it came from one.
MediaLink? youtubeLinkOf(Meeting meeting) {
  final url = meeting.sourceUrl;
  if (url == null) return null;
  final link = classifyMediaLink(url).link;
  return link?.kind == MediaLinkKind.youtube ? link : null;
}

/// Evidence of a meeting transcribed from a YouTube video (no audio): each
/// chip opens the video at the cited line's time.
class VideoEvidenceChips extends ConsumerWidget {
  /// Creates the chips.
  const VideoEvidenceChips({
    super.key,
    required this.meeting,
    required this.link,
    required this.evidence,
  });

  /// The meeting.
  final Meeting meeting;

  /// Its video.
  final MediaLink link;

  /// Cited segment indexes.
  final List<int> evidence;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final segs =
        ref.watch(segmentsProvider(meeting.id)).value ??
        const <TranscriptSegment>[];
    final starts = {for (final s in segs) s.index: s.startMs};
    final times = [
      for (final e in evidence)
        if (starts[e] != null) starts[e]!,
    ]..sort();
    if (times.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final ms in times.take(5))
            Tooltip(
              message: CTS.openVideoAt(formatTimestamp(ms)),
              child: ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.smart_display_rounded, size: 18),
                label: Text(
                  formatTimestamp(ms),
                  textDirection: TextDirection.ltr,
                ),
                onPressed: () => ref.read(urlOpenerProvider)(link.youtubeAt(ms)!),
              ),
            ),
        ],
      ),
    );
  }
}

/// Rendering of a non-meeting output ([Minutes.isContentOutput]).
class ContentOutputView extends StatelessWidget {
  /// Creates the view.
  const ContentOutputView({
    super.key,
    required this.meeting,
    required this.minutes,
    this.evidenceBuilder,
  });

  /// The meeting.
  final Meeting meeting;

  /// The output.
  final Minutes minutes;

  /// Evidence links (null: none).
  final Widget Function(List<int> ids)? evidenceBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = minutes;
    final type = ContentType.effective(m.contentType);
    Widget? ev(List<int> ids) =>
        ids.isEmpty || evidenceBuilder == null ? null : evidenceBuilder!(ids);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ContentTypeBadge(type: type),
                const SizedBox(height: 8),
                Text(
                  m.title.isEmpty ? meeting.title : m.title,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  formatArabicDateTime(meeting.createdAt),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (m.summary.trim().isNotEmpty) ...[
          const SectionHeader(CTS.summary, icon: Icons.short_text_rounded),
          Text(m.summary, style: theme.textTheme.bodyLarge),
        ],
        if (m.attendees.isNotEmpty) ...[
          const SectionHeader(CTS.participants, icon: Icons.groups_rounded),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final a in m.attendees) Chip(label: Text(a))],
          ),
        ],
        for (final sec in m.sections) ...[
          SectionHeader(sec.title, icon: Icons.label_outline_rounded),
          if (sec.items.isEmpty)
            Text(CTS.emptySection, style: theme.textTheme.bodyMedium)
          else
            for (var i = 0; i < sec.items.length; i++)
              _ItemCard(item: sec.items[i], number: i + 1, evidence: ev(sec.items[i].evidence)),
        ],
      ],
    );
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({required this.item, required this.number, this.evidence});

  final ContentItem item;
  final int number;
  final Widget? evidence;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final head = [
      if (item.atMs != null) '[${formatTimestamp(item.atMs!)}]',
      ?item.title,
    ].join(' ');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (head.isNotEmpty)
              Text('$number. $head', style: theme.textTheme.titleSmall),
            if (item.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(head.isEmpty ? '$number. ${item.text}' : item.text),
              )
            else if (item.title != null && head.isNotEmpty && item.speaker != null)
              const Text(CTS.noAnswer),
            if (item.speaker != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('— ${item.speaker}', style: theme.textTheme.bodySmall),
              ),
            ?evidence,
          ],
        ),
      ),
    );
  }
}
