// Recording content types («نوع التسجيل»): not everything recorded is a
// meeting. Each type has its own output (meetings → minutes; a social
// evening → a friendly summary; a lecture → an outline; …), see
// lib/minutes/content_prompt.dart. Official-minutes features (quorum,
// votes, signatures, consistency checks, tasks) exist only for meetings.
//
// Pure Dart.

/// What a recording is.
enum ContentType {
  /// Formal meeting (board, committee, general assembly): official minutes.
  officialMeeting('official_meeting', 'اجتماع رسمي', 'المحضر'),

  /// Team / working meeting: minutes with decisions and tasks.
  teamMeeting('team_meeting', 'اجتماع فريق', 'المحضر'),

  /// Social conversation, evening gathering («سهرة وسمر»).
  conversation('conversation', 'محادثة / سهرة وسمر', 'الملخّص'),

  /// Lecture, lesson, talk.
  lecture('lecture', 'محاضرة / درس', 'ملخّص المحاضرة'),

  /// Interview (journalistic, job, research).
  interview('interview', 'مقابلة', 'ملخّص المقابلة'),

  /// Phone or video call.
  call('call', 'مكالمة', 'ملخّص المكالمة'),

  /// Podcast, video, recorded programme.
  media('media', 'بودكاست / فيديو', 'ملخّص المقطع');

  const ContentType(this.id, this.labelAr, this.outputLabelAr);

  /// Stable id stored in the database.
  final String id;

  /// Arabic name.
  final String labelAr;

  /// Arabic name of the generated document (tab title, export heading).
  final String outputLabelAr;

  /// True for meetings: minutes, decisions, tasks, official features.
  bool get isMeeting => this == officialMeeting || this == teamMeeting;

  /// The type with [id]; null for null / unknown ids.
  static ContentType? tryParse(String? id) {
    if (id == null) return null;
    for (final t in values) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// The effective type of a stored id: unknown / missing = team meeting
  /// (every meeting recorded before content types existed).
  static ContentType effective(String? id) => tryParse(id) ?? teamMeeting;
}

/// Arabic reminder shown for private conversations.
const String kConversationConsentNoticeAr =
    'تسجيل الأحاديث الخاصة يتطلّب موافقة جميع الحاضرين. '
    'تأكّد أن الجميع يعلمون بالتسجيل ويوافقون عليه قبل الحفظ أو المشاركة.';

/// Suggests the type of a recording from its transcript (lower-cased plain
/// text) and the number of speakers. Heuristic and cheap; the user confirms.
ContentType suggestContentType({
  required String transcript,
  required int speakerCount,
  bool officialTemplate = false,
  bool isCall = false,
  bool fromVideo = false,
}) {
  if (officialTemplate) return ContentType.officialMeeting;
  if (isCall) return ContentType.call;
  final t = transcript;
  int hits(List<String> words) {
    var n = 0;
    for (final w in words) {
      if (t.contains(w)) n++;
    }
    return n;
  }

  final formal = hits(const [
    'النصاب', 'جدول الأعمال', 'التصويت', 'قرر المجلس', 'اعتماد المحضر',
    'رئيس الجلسة', 'الجمعية العمومية', 'agenda', 'quorum', 'motion',
  ]);
  final team = hits(const [
    'المهمة', 'الموعد النهائي', 'نتفق', 'اتفقنا', 'المشروع', 'التسليم',
    'deadline', 'sprint', 'action item', 'الأسبوع القادم',
  ]);
  final lecture = hits(const [
    'المحاضرة', 'الدرس', 'الطلاب', 'تعريف', 'نعرّف', 'الفصل', 'المعادلة',
    'سؤال الامتحان', 'lecture', 'definition', 'chapter',
  ]);
  final interview = hits(const [
    'حدثنا عن', 'سؤالي', 'سؤالي التالي', 'المقابلة', 'ضيفنا', 'سيرتك',
    'interview', 'tell me about',
  ]);
  final media = hits(const [
    'مشتركين', 'اشتركوا', 'الحلقة', 'البودكاست', 'المشاهدين', 'المستمعين',
    'subscribe', 'episode', 'podcast', 'channel',
  ]);
  final social = hits(const [
    'ههه', 'هههه', 'تذكرون', 'تذكر لما', 'سالفة', 'نكتة', 'الشاي', 'القهوة',
    'العشاء', 'يا جماعة', 'والله', 'lol', 'haha',
  ]);
  if (formal >= 2) return ContentType.officialMeeting;
  final scores = <ContentType, int>{
    ContentType.teamMeeting: team * 2,
    ContentType.lecture: lecture * 2 + (speakerCount <= 1 ? 1 : 0),
    ContentType.interview: interview * 2 + (speakerCount == 2 ? 1 : 0),
    ContentType.media: media * 2 + (fromVideo ? 2 : 0),
    ContentType.conversation: social * 2,
  };
  var best = ContentType.teamMeeting;
  var bestScore = 0;
  scores.forEach((type, score) {
    if (score > bestScore) {
      best = type;
      bestScore = score;
    }
  });
  // Without any keyword evidence a recording stays a meeting (a meeting
  // whose voices were not told apart must not become a "lecture"); only a
  // video link defaults to the podcast / video output.
  if (bestScore <= 1) return fromVideo ? ContentType.media : ContentType.teamMeeting;
  return best;
}

// ---------------------------------------------------------------------------
// Output of non-meeting types (stored inside `Minutes.sections`).
// ---------------------------------------------------------------------------

/// One entry of a [ContentSection].
class ContentItem {
  /// Creates an item.
  const ContentItem({
    required this.text,
    this.title,
    this.speaker,
    this.atMs,
    this.evidence = const [],
  });

  /// Main text (a point, an answer, a quote, a definition…).
  final String text;

  /// Heading of the item (a topic, a question, a term, a chapter title).
  final String? title;

  /// Who said it, when relevant.
  final String? speaker;

  /// Position in the recording (chapters, quotes), in ms.
  final int? atMs;

  /// Transcript segment ids supporting the item.
  final List<int> evidence;

  /// JSON form.
  Map<String, dynamic> toJson() => {
        'text': text,
        if (title != null) 'title': title,
        if (speaker != null) 'speaker': speaker,
        if (atMs != null) 'at_ms': atMs,
        'evidence': evidence,
      };

  /// Parses [j] (tolerant).
  factory ContentItem.fromJson(Map<String, dynamic> j) {
    String? s(Object? v) =>
        v is String && v.trim().isNotEmpty ? v.trim() : null;
    final ev = j['evidence'];
    return ContentItem(
      text: s(j['text']) ?? '',
      title: s(j['title']),
      speaker: s(j['speaker']),
      atMs: j['at_ms'] is num ? (j['at_ms'] as num).round() : null,
      evidence: ev is List
          ? [
              for (final e in ev)
                if (e is num && e >= 0) e.round(),
            ]
          : const [],
    );
  }
}

/// One titled section of a non-meeting output (e.g. «مواضيع الحديث»).
class ContentSection {
  /// Creates a section.
  const ContentSection({
    required this.key,
    required this.title,
    required this.items,
  });

  /// Stable key (`topics`, `highlights`, `chapters`, …).
  final String key;

  /// Arabic heading.
  final String title;

  /// Entries.
  final List<ContentItem> items;

  /// JSON form.
  Map<String, dynamic> toJson() => {
        'key': key,
        'title': title,
        'items': [for (final i in items) i.toJson()],
      };

  /// Parses [j] (tolerant); items without text are dropped.
  factory ContentSection.fromJson(Map<String, dynamic> j) {
    final items = j['items'];
    return ContentSection(
      key: j['key'] is String ? j['key'] as String : '',
      title: j['title'] is String ? j['title'] as String : '',
      items: items is List
          ? [
              for (final i in items)
                if (i is Map)
                  ContentItem.fromJson(i.cast<String, dynamic>()),
            ].where((i) => i.text.isNotEmpty || i.title != null).toList()
          : const [],
    );
  }
}
