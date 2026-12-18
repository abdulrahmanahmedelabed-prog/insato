// Meeting minutes as a right-to-left Word document (.docx), with the same
// sections and wording as the PDF / Markdown exports of ExportService plus
// the agenda coverage and a signature block.

import 'dart:typed_data';

import '../../core/models.dart';
import '../../core/time_format.dart';
import '../../minutes/content_export.dart';
import '../../minutes/export_service.dart';
import '../../minutes/minutes_prompt.dart';
import '../official/docx_template.dart';
import '../official/official_document.dart';
import '../official/official_outline.dart';
import '../official/signature_raster.dart';
import '../official/template_placeholders.dart';
import 'docx_writer.dart';
import 'strings.dart';

/// Collapses line breaks into single spaces.
String oneLine(String s) => s.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();

/// Paragraphs of [text] split at blank lines.
List<String> paragraphsOf(String text) => text
    .trim()
    .split(RegExp(r'\n\s*\n'))
    .map((p) => p.trim())
    .where((p) => p.isNotEmpty)
    .toList();

/// Title of the exported minutes: the minutes' own title, else the meeting's.
String minutesTitle(Meeting meeting, Minutes? minutes) {
  final t = minutes?.title.trim() ?? '';
  return oneLine(t.isEmpty ? meeting.title : t);
}

/// Attendees as in the other exports: the minutes' list, else the named
/// speakers heard in [segments].
List<String> minutesAttendees(
  Minutes minutes,
  Map<String, Speaker> speakersById,
  List<TranscriptSegment> segments,
) {
  if (minutes.attendees.isNotEmpty) {
    return [
      for (final a in minutes.attendees)
        if (oneLine(a).isNotEmpty) oneLine(a),
    ];
  }
  return speakerStats(
    segments,
    speakersById,
  ).where((s) => s.name != kUnknownSpeakerName).map((s) => s.name).toList();
}

/// Duration text, e.g. `01:02:03 (ساعة ودقيقتان)`.
String meetingDurationText(Meeting meeting) => meeting.durationMs > 0
    ? '${formatDuration(meeting.durationMs, alwaysHours: true)} '
          '(${formatDurationWords(meeting.durationMs)})'
    : XS.unknownDuration;

/// Composes the minutes document.
class MinutesDocxComposer {
  /// Creates the composer.
  const MinutesDocxComposer();

  /// Body rows of the action-items table (`#`, task, owner, due).
  static List<List<String>> actionRows(List<ActionItem> items) => [
    for (var i = 0; i < items.length; i++)
      [
        '${i + 1}',
        oneLine(items[i].task),
        _cell(items[i].owner),
        _cell(items[i].dueDate),
      ],
  ];

  static String _cell(String? s) =>
      s == null || s.trim().isEmpty ? XS.emptyCell : oneLine(s);

  /// Fills a [DocxBuilder] with the minutes.
  /// Word layout of a non-meeting output (v1.2.1 content types).
  DocxBuilder _composeContent(
    Meeting meeting,
    Minutes minutes, {
    String? transcript,
  }) {
    final blocks = contentOutline(meeting, minutes);
    final head = blocks.whereType<ContentTitleBlock>().first;
    final d = DocxBuilder(
      footerText: '${head.kicker}: ${head.title}',
      pageLabel: XS.page,
      ofLabel: XS.of,
    );
    for (final b in blocks) {
      switch (b) {
        case ContentTitleBlock(:final kicker, :final title):
          d
            ..subtitle(kicker)
            ..title(title);
        case ContentMetaBlock(:final label, :final value):
          d.labelValue(label, value);
        case ContentHeadingBlock(:final text):
          d.heading(text);
        case ContentParagraphBlock(:final text, :final muted):
          if (muted) {
            d.note(text);
          } else {
            d.paragraph(text);
          }
        case ContentListBlock(:final items, :final numbered):
          if (numbered) {
            d.numbered(items);
          } else {
            d.bullets(items);
          }
      }
    }
    if (transcript != null && transcript.trim().isNotEmpty) {
      d.heading('النص الكامل');
      for (final line in transcript.split('\n')) {
        if (line.trim().isNotEmpty) d.paragraph(line, align: DocxAlign.start);
      }
    }
    return d;
  }

  DocxBuilder compose(
    Meeting meeting,
    Minutes minutes,
    Map<String, Speaker> speakersById, {
    List<TranscriptSegment> segments = const [],
    bool includeTranscript = false,
  }) {
    if (minutes.isContentOutput) {
      return _composeContent(
        meeting,
        minutes,
        transcript: includeTranscript
            ? renderTranscript(segments, speakersById, includeLanguage: false)
            : null,
      );
    }
    final d = DocxBuilder(
      footerText: '${XS.docKicker}: ${minutesTitle(meeting, minutes)}',
      pageLabel: XS.page,
      ofLabel: XS.of,
    );
    const w = DocxBuilder.textWidth;

    // Title and metadata.
    d
      ..subtitle(XS.docKicker)
      ..title(minutesTitle(meeting, minutes))
      ..labelValue(XS.date, formatArabicDateTime(meeting.createdAt))
      ..labelValue(XS.duration, meetingDurationText(meeting));
    if (minutes.languagesDetected.isNotEmpty) {
      d.labelValue(XS.languages, minutes.languagesDetected.join('، '));
    }

    // Summary.
    d.heading(XS.summary);
    final summary = paragraphsOf(minutes.summary);
    if (summary.isEmpty) {
      d.note(XS.noSummary);
    } else {
      summary.forEach(d.paragraph);
    }

    // Attendees.
    final attendees = minutesAttendees(minutes, speakersById, segments);
    d.heading(XS.attendees);
    if (attendees.isEmpty) {
      d.note(XS.noAttendees);
    } else {
      d.bullets(attendees);
    }

    // Agenda coverage.
    if (minutes.agendaCoverage.isNotEmpty) {
      d
        ..heading(XS.agenda)
        ..table(
          DocxTable(
            header: const [XS.agendaItem, XS.agendaStatus, XS.agendaNote],
            rows: [
              for (final a in minutes.agendaCoverage)
                [
                  oneLine(a.item),
                  XS.agendaStatusLabel(a.status),
                  _cell(a.note),
                ],
            ],
            columnWidths: const [w * 4 ~/ 10, w * 2 ~/ 10, w * 4 ~/ 10],
          ),
        );
    }

    // Topics.
    if (minutes.topics.isNotEmpty) {
      d.heading(XS.topics);
      for (var i = 0; i < minutes.topics.length; i++) {
        final t = minutes.topics[i];
        d.heading('${i + 1}. ${oneLine(t.title)}', level: 2);
        paragraphsOf(t.discussion).forEach(d.paragraph);
        if (t.speakerNames.isNotEmpty) {
          d.note(XS.topicSpeakers(t.speakerNames.join('، ')));
        }
      }
    }

    // Decisions.
    d.heading(XS.decisions);
    if (minutes.decisions.isEmpty) {
      d.note(XS.noDecisions);
    } else {
      d.numberedRuns([
        for (final dec in minutes.decisions)
          [
            DocxRun(oneLine(dec.text)),
            if (dec.proposedBy != null && dec.proposedBy!.trim().isNotEmpty)
              DocxRun(XS.proposedBy(oneLine(dec.proposedBy!)), color: '5F6B7A'),
          ],
      ]);
    }

    // Action items.
    d.heading(XS.actionItems);
    if (minutes.actionItems.isEmpty) {
      d.note(XS.noActionItems);
    } else {
      d.table(
        DocxTable(
          header: const [XS.colNumber, XS.colTask, XS.colOwner, XS.colDue],
          rows: actionRows(minutes.actionItems),
          columnWidths: const [
            500,
            (w - 500) * 5 ~/ 9,
            (w - 500) * 2 ~/ 9,
            (w - 500) * 2 ~/ 9,
          ],
        ),
      );
    }

    // Open questions, next meeting, notes.
    if (minutes.openQuestions.isNotEmpty) {
      d
        ..heading(XS.openQuestions)
        ..bullets([for (final q in minutes.openQuestions) oneLine(q)]);
    }
    final next = minutes.nextMeeting?.trim() ?? '';
    if (next.isNotEmpty) {
      d
        ..heading(XS.nextMeeting)
        ..paragraph(next);
    }
    final notes = paragraphsOf(minutes.notes ?? '');
    if (notes.isNotEmpty) {
      d.heading(XS.notes);
      notes.forEach(d.paragraph);
    }

    // Signature block.
    final signers = attendees.isEmpty ? const ['', '', ''] : attendees;
    d
      ..heading(XS.signatures)
      ..table(
        DocxTable(
          header: const [XS.sigName, XS.sigSignature, XS.sigDate],
          rows: [
            for (final s in signers) [s, '', ''],
          ],
          columnWidths: const [w * 4 ~/ 10, w * 4 ~/ 10, w * 2 ~/ 10],
          minRowHeight: 680,
        ),
      )
      ..note(
        XS.generatedBy(
          ExportService.appName,
          minutes.model,
          formatArabicDateTime(minutes.generatedAt),
        ),
      );

    // Transcript appendix.
    if (includeTranscript && segments.isNotEmpty) {
      d
        ..pageBreak()
        ..heading(XS.transcriptAppendix);
      for (final block in buildTranscriptBlocks(segments, speakersById)) {
        d.runs([
          DocxRun(
            '[${formatTimestamp(block.startMs)}] ',
            color: '5F6B7A',
            sizeHalfPoints: 18,
          ),
          DocxRun('${block.speakerName}: ', bold: true, sizeHalfPoints: 20),
          DocxRun(block.text, sizeHalfPoints: 20),
        ], align: DocxAlign.justify);
      }
    }
    return d;
  }

  /// The .docx bytes of official minutes (v1.2): the user's uploaded Word
  /// template filled with the placeholders when [templateBytes] is given,
  /// else the built-in official layout (header with logo, both dates,
  /// attendance, quorum, numbered resolutions with votes, signatures with
  /// their images, status and hash).
  Uint8List buildOfficial(
    OfficialDocument doc,
    Minutes minutes,
    Map<String, Speaker> speakersById, {
    List<TranscriptSegment> segments = const [],
    bool includeTranscript = false,
    DateTime? created,
    Uint8List? templateBytes,
  }) {
    if (templateBytes != null) {
      return fillDocxTemplate(templateBytes, templateDataFor(doc, minutes));
    }
    const w = DocxBuilder.textWidth;
    final images = <String, Object?>{};
    final footer = [
      doc.documentTitle,
      if (doc.isApproved) 'SHA-256: ${doc.contentHash}',
    ].join(' — ');
    final d = DocxBuilder(
      footerText: footer,
      pageLabel: XS.page,
      ofLabel: XS.of,
    );
    if (doc.logo != null) {
      final logo = docxImageOf(doc.logo!, maxWidthCm: 3, maxHeightCm: 3);
      if (logo != null) {
        images['insato_img_logo'] = logo;
        d.runs([const DocxRun('{{insato_img_logo}}')], align: DocxAlign.center);
      }
    }
    if (doc.entityName.isNotEmpty) {
      d.runs([
        DocxRun(doc.entityName, bold: true, sizeHalfPoints: 28),
      ], align: DocxAlign.center);
    }
    d
      ..subtitle(doc.templateName)
      ..title(doc.documentTitle)
      ..labelValue('الموضوع', doc.minutesTitle);
    for (final (label, value) in doc.infoRows) {
      d.labelValue(label, value);
    }
    for (final block in officialOutline(doc, minutes)) {
      switch (block) {
        case OutlineHeading(:final text):
          d.heading(text);
        case OutlineParagraph(:final text, :final muted, :final bold):
          if (muted) {
            d.note(text);
          } else if (bold) {
            d.runs([DocxRun(text, bold: true)], align: DocxAlign.justify);
          } else {
            d.paragraph(text);
          }
        case OutlineLabelValues(:final rows):
          for (final (label, value) in rows) {
            d.labelValue(label, value);
          }
        case OutlineList(:final items, :final numbered):
          if (numbered) {
            d.numbered(items);
          } else {
            d.bullets(items);
          }
        case OutlineTable(:final header, :final rows, :final flex):
          final total = flex.isEmpty
              ? header.length
              : flex.fold(0, (a, b) => a + b);
          d.table(
            DocxTable(
              header: header,
              rows: rows,
              columnWidths: [
                for (var i = 0; i < header.length; i++)
                  w * (flex.isEmpty ? 1 : flex[i]) ~/ total,
              ],
            ),
          );
        case OutlineResolution():
          d.runs([
            DocxRun('${block.label} ', bold: true),
            DocxRun(oneLine(block.text)),
          ], align: DocxAlign.justify);
          for (final line in block.voteLines) {
            d.runs([DocxRun(line, color: '5F6B7A', sizeHalfPoints: 20)]);
          }
        case OutlineSignatures(:final signatories):
          final rows = <List<String>>[];
          for (var i = 0; i < signatories.length; i++) {
            final s = signatories[i];
            var sigCell = '';
            final sig = s.signature;
            if (sig != null && !sig.isEmpty) {
              final image = docxImageOf(
                signaturePng(sig),
                maxWidthCm: 4.5,
                maxHeightCm: 1.6,
              );
              if (image != null) {
                images['insato_img_sig$i'] = image;
                sigCell = '{{insato_img_sig$i}}\n${signatureStateText(s)}';
              }
            }
            rows.add([s.role, s.name, sigCell]);
          }
          d.table(
            DocxTable(
              header: const ['الصفة', 'الاسم', XS.sigSignature],
              rows: rows,
              columnWidths: const [w * 2 ~/ 10, w * 4 ~/ 10, w * 4 ~/ 10],
              minRowHeight: 900,
            ),
          );
      }
    }
    for (final line in officialFooterLines(doc)) {
      d.note(line);
    }
    d.note(
      XS.generatedBy(
        ExportService.appName,
        minutes.model,
        formatArabicDateTime(minutes.generatedAt),
      ),
    );
    if (includeTranscript && segments.isNotEmpty) {
      d
        ..pageBreak()
        ..heading(XS.transcriptAppendix);
      for (final block in buildTranscriptBlocks(segments, speakersById)) {
        d.runs([
          DocxRun(
            '[${formatTimestamp(block.startMs)}] ',
            color: '5F6B7A',
            sizeHalfPoints: 18,
          ),
          DocxRun('${block.speakerName}: ', bold: true, sizeHalfPoints: 20),
          DocxRun(block.text, sizeHalfPoints: 20),
        ], align: DocxAlign.justify);
      }
    }
    final bytes = d.build(
      DocxMetadata(
        title: doc.documentTitle,
        subject: doc.minutesTitle,
        creator: ExportService.appName,
        application: ExportService.appName,
        created: created ?? minutes.generatedAt,
      ),
    );
    return images.isEmpty
        ? bytes
        : fillDocxTemplate(bytes, DocxTemplateData(values: images));
  }

  /// The .docx bytes of the minutes.
  Uint8List build(
    Meeting meeting,
    Minutes minutes,
    Map<String, Speaker> speakersById, {
    List<TranscriptSegment> segments = const [],
    bool includeTranscript = false,
    DateTime? created,
  }) {
    final builder = compose(
      meeting,
      minutes,
      speakersById,
      segments: segments,
      includeTranscript: includeTranscript,
    );
    return builder.build(
      DocxMetadata(
        title: XS.shareSubject(minutesTitle(meeting, minutes)),
        subject: formatArabicDateTime(meeting.createdAt),
        creator: ExportService.appName,
        application: ExportService.appName,
        created: created ?? minutes.generatedAt,
      ),
    );
  }
}
