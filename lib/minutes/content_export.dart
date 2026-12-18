// Format-neutral layout of non-meeting outputs (v1.2.1 content types),
// rendered by the Markdown, plain-text, PDF and Word exports: a title block
// with the type, the summary, the participants and the type's sections —
// no attendance, decisions, tasks or official wording.
//
// Pure Dart.

import '../core/models.dart';
import '../core/time_format.dart';

/// One block of the layout.
sealed class ContentBlock {
  const ContentBlock();
}

/// Title block.
class ContentTitleBlock extends ContentBlock {
  /// Creates the block.
  const ContentTitleBlock(this.kicker, this.title);

  /// Type label above the title («ملخّص المحاضرة»).
  final String kicker;

  /// Title.
  final String title;
}

/// A label / value line.
class ContentMetaBlock extends ContentBlock {
  /// Creates the block.
  const ContentMetaBlock(this.label, this.value);

  /// Label.
  final String label;

  /// Value.
  final String value;
}

/// A section heading.
class ContentHeadingBlock extends ContentBlock {
  /// Creates the block.
  const ContentHeadingBlock(this.text);

  /// Heading.
  final String text;
}

/// A paragraph.
class ContentParagraphBlock extends ContentBlock {
  /// Creates the block.
  const ContentParagraphBlock(this.text, {this.muted = false});

  /// Text.
  final String text;

  /// A note (e.g. «لا شيء مذكور»).
  final bool muted;
}

/// A list.
class ContentListBlock extends ContentBlock {
  /// Creates the block.
  const ContentListBlock(this.items, {this.numbered = true});

  /// One line per item.
  final List<String> items;

  /// Numbered or bulleted.
  final bool numbered;
}

/// One line of [item]: `[hh:mm:ss] title: text — speaker`.
String contentItemLine(ContentItem item) {
  final b = StringBuffer();
  if (item.atMs != null) b.write('[${formatTimestamp(item.atMs!)}] ');
  final title = item.title;
  if (title != null && title.isNotEmpty) {
    b.write(title);
    if (item.text.isNotEmpty) b.write(': ');
  }
  b.write(item.text);
  if (item.speaker != null) b.write(' — ${item.speaker}');
  return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// The layout of a non-meeting [minutes] of [meeting].
List<ContentBlock> contentOutline(Meeting meeting, Minutes minutes) {
  final type = ContentType.effective(minutes.contentType);
  final title = minutes.title.trim().isEmpty ? meeting.title : minutes.title;
  final out = <ContentBlock>[
    ContentTitleBlock(type.outputLabelAr, title),
    ContentMetaBlock('النوع', type.labelAr),
    ContentMetaBlock('التاريخ', formatArabicDateTime(meeting.createdAt)),
    if (meeting.durationMs > 0)
      ContentMetaBlock('المدة', formatDuration(meeting.durationMs)),
    if (meeting.sourceUrl != null) ContentMetaBlock('المصدر', meeting.sourceUrl!),
    if (minutes.languagesDetected.isNotEmpty)
      ContentMetaBlock('اللغات', minutes.languagesDetected.join('، ')),
    const ContentHeadingBlock('الملخّص'),
    if (minutes.summary.trim().isEmpty)
      const ContentParagraphBlock('لا يوجد ملخّص.', muted: true)
    else
      for (final p in minutes.summary.trim().split(RegExp(r'\n\s*\n')))
        if (p.trim().isNotEmpty) ContentParagraphBlock(p.trim()),
  ];
  if (minutes.attendees.isNotEmpty) {
    out
      ..add(const ContentHeadingBlock('المشاركون'))
      ..add(ContentListBlock(minutes.attendees, numbered: false));
  }
  for (final sec in minutes.sections) {
    out.add(ContentHeadingBlock(sec.title));
    if (sec.items.isEmpty) {
      out.add(const ContentParagraphBlock('لا شيء مذكور.', muted: true));
    } else {
      out.add(ContentListBlock([for (final i in sec.items) contentItemLine(i)]));
    }
  }
  return out;
}

String _md(String s) => s
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAllMapped(RegExp(r'([\\`*_\[\]#|<>])'), (m) => '\\${m[1]}')
    .trim();

/// Markdown of [blocks]; [transcript] is appended when given.
String contentMarkdown(List<ContentBlock> blocks, {String? transcript}) {
  final b = StringBuffer();
  for (final block in blocks) {
    switch (block) {
      case ContentTitleBlock(:final kicker, :final title):
        b
          ..writeln('# ${_md(kicker)}: ${_md(title)}')
          ..writeln();
      case ContentMetaBlock(:final label, :final value):
        b.writeln('- **$label:** ${_md(value)}');
      case ContentHeadingBlock(:final text):
        b
          ..writeln()
          ..writeln('## ${_md(text)}')
          ..writeln();
      case ContentParagraphBlock(:final text, :final muted):
        b
          ..writeln(muted ? '_${_md(text)}_' : _md(text))
          ..writeln();
      case ContentListBlock(:final items, :final numbered):
        for (var i = 0; i < items.length; i++) {
          b.writeln('${numbered ? '${i + 1}.' : '-'} ${_md(items[i])}');
        }
        b.writeln();
    }
  }
  if (transcript != null && transcript.trim().isNotEmpty) {
    b
      ..writeln('## النص الكامل')
      ..writeln()
      ..writeln('```')
      ..writeln(transcript.replaceAll('```', "'''"))
      ..writeln('```');
  }
  return b.toString().trimRight();
}

/// Plain text of [blocks] (share / copy); [transcript] appended when given.
String contentPlainText(List<ContentBlock> blocks, {String? transcript}) {
  final b = StringBuffer();
  for (final block in blocks) {
    switch (block) {
      case ContentTitleBlock(:final kicker, :final title):
        b
          ..writeln('$kicker: $title')
          ..writeln();
      case ContentMetaBlock(:final label, :final value):
        b.writeln('$label: $value');
      case ContentHeadingBlock(:final text):
        b
          ..writeln()
          ..writeln('▪ $text')
          ..writeln();
      case ContentParagraphBlock(:final text):
        b
          ..writeln(text)
          ..writeln();
      case ContentListBlock(:final items, :final numbered):
        for (var i = 0; i < items.length; i++) {
          b.writeln('${numbered ? '${i + 1}.' : '•'} ${items[i]}');
        }
    }
  }
  if (transcript != null && transcript.trim().isNotEmpty) {
    b
      ..writeln()
      ..writeln('▪ النص الكامل')
      ..writeln()
      ..writeln(transcript);
  }
  return b.toString().trimRight();
}
