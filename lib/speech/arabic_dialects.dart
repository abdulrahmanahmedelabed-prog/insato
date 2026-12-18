// Spoken Arabic dialects (owner requirement: understand every colloquial
// dialect — Palestinian/Gazan and Levantine, Egyptian, Gulf/Saudi, Iraqi,
// Yemeni, Sudanese, Libyan, Tunisian, Algerian, Moroccan).
//
// The dialect of a meeting (Settings «لهجة الاجتماع», overridable per
// meeting on the context page) steers transcription:
//
// * Gemini transcription: the prompt names the dialect and its markers and
//   demands verbatim dialect text (never normalised to MSA, never
//   translated) — see `gemini_asr_engine.dart`;
// * Groq Whisper: a short dialect-typical primer sentence is sent as the
//   Whisper `prompt` (it biases spelling and vocabulary), followed by
//   glossary terms, at most [kMaxCloudAsrPromptChars] characters;
// * on-device Whisper: the language is forced to Arabic (`ar`).
//
// The dialect of an Arabic segment is stored in its language tag
// (`ar-egyptian`), so no schema change is needed; every reader that only
// wants the language takes the primary subtag (`ar`).
//
// Pure Dart, unit-tested.

/// A spoken variety of Arabic.
enum ArabicDialect {
  /// Detect from the speech (default).
  auto('auto', 'تلقائي', null),

  /// Modern Standard Arabic.
  msa('msa', 'الفصحى', 'نبدأ الآن الاجتماع، ونناقش البنود المدرجة في جدول '
      'الأعمال.'),

  /// Palestinian, including Gaza.
  palestinian('palestinian', 'الفلسطينية (ومنها الغزّية)',
      'هلقيت بدنا نحكي عن الشغل، شو رأيك؟ إحنا مش جاهزين لسّا.'),

  /// Levantine (Syrian, Lebanese, Jordanian).
  levantine('levantine', 'الشامية (سوريا ولبنان والأردن)',
      'هلّق رح نحكي بالموضوع، شو بدّك؟ ما في مشكلة.'),

  /// Egyptian.
  egyptian('egyptian', 'المصرية',
      'إحنا عايزين نخلّص الموضوع ده النهارده، مش كده؟ ماشي.'),

  /// Gulf, including Saudi.
  gulf('gulf', 'الخليجية (ومنها السعودية)',
      'الحين نبغى نخلّص الشغل، وش رايك؟ ما عليه، زين.'),

  /// Iraqi.
  iraqi('iraqi', 'العراقية', 'هسّه نريد نخلّص الشغل، شنو رأيك؟ ماكو مشكلة.'),

  /// Yemeni.
  yemeni('yemeni', 'اليمنية', 'الحين نشتي نكمّل الشغل، ايش رأيك؟ قد هو جاهز.'),

  /// Sudanese.
  sudanese('sudanese', 'السودانية',
      'هسّي دايرين نكمّل الشغل ده، شنو رأيك؟ ما في مشكلة.'),

  /// Libyan.
  libyan('libyan', 'الليبية', 'توّا نبّوا نكمّلوا الخدمة، شن رايك؟ باهي.'),

  /// Tunisian.
  tunisian('tunisian', 'التونسية',
      'توّا نحبّوا نكمّلوا الخدمة، شنوّة رأيك؟ باهي برشا.'),

  /// Algerian.
  algerian('algerian', 'الجزائرية',
      'دُرك حابّين نكمّلو الخدمة، واش راك تشوف؟ ماكانش مشكل.'),

  /// Moroccan.
  moroccan('moroccan', 'المغربية',
      'دابا بغينا نكمّلو الخدمة، شنو رأيك؟ ماشي مشكل، مزيان.');

  const ArabicDialect(this.code, this.nameAr, this.primerAr);

  /// Stable id (settings value, language-tag subtag).
  final String code;

  /// Arabic name (without the word «اللهجة»).
  final String nameAr;

  /// A short sentence typical of the dialect, used as Whisper's `prompt`
  /// (null for [auto]).
  final String? primerAr;

  /// True for a concrete dialect (not [auto]).
  bool get isConcrete => this != auto;

  /// Label for settings / transcript, e.g. «اللهجة المصرية».
  String get labelAr => this == auto
      ? 'تلقائي (يُكتشف من الكلام)'
      : (this == msa ? 'العربية الفصحى' : 'اللهجة $nameAr');

  /// The dialect with [code] (case-insensitive), or null.
  static ArabicDialect? tryParse(String? code) {
    final c = code?.trim().toLowerCase();
    if (c == null || c.isEmpty) return null;
    for (final d in values) {
      if (d.code == c) return d;
    }
    return null;
  }

  /// Dialects a user can pick, in display order ([auto] first).
  static const List<ArabicDialect> choices = values;
}

/// Short English description of each dialect's typical markers, for the
/// Gemini transcription prompt (so the model keeps dialect forms instead of
/// "correcting" them to MSA).
const Map<ArabicDialect, String> kDialectMarkers = {
  ArabicDialect.palestinian:
      'Palestinian/Gazan: هلقيت/هلأ، بدّي/بدنا، مش، إشي، كمان، هيك، منيح، '
      'ليش، وين، ق often pronounced as ء or ك (Gaza: ج as in "جاي"), '
      'negation ما…ش (ما بعرفش)',
  ArabicDialect.levantine:
      'Levantine: هلّق، شو، بدّي، رح، ما في، هيك، كتير، منيح، لسّا، عم + verb',
  ArabicDialect.egyptian:
      'Egyptian: عايز/عاوز، ده/دي/دول، إزاي، فين، إمتى، مش، ماشي، كده، '
      'خلاص، negation ما…ش (مابعرفش/مش عارف), ج pronounced g',
  ArabicDialect.gulf:
      'Gulf/Saudi: أبغى/نبغى، وش/ايش، الحين، زين، مو، ما عليه، هذولا، '
      'وايد، چ for ك in some words (چذي), يبي',
  ArabicDialect.iraqi:
      'Iraqi: شنو، هسّه، ماكو/أكو، أريد، شلون، وين، چ and گ letters, '
      'هواية (a lot), مو',
  ArabicDialect.yemeni:
      'Yemeni: أشتي/نشتي، ايش، قد (already), ذلحين، مُش، با + verb (future)',
  ArabicDialect.sudanese:
      'Sudanese: داير/دايرين، شنو، هسّي، ياخ، كدي، زول، ما في',
  ArabicDialect.libyan:
      'Libyan: توّا، نبّي/نبّوا، شن، باهي، هلبة، مش، وين',
  ArabicDialect.tunisian:
      'Tunisian: توّا، نحبّ، شنوّة، برشا، باهي، موش، ڤ letter (ڤاع), '
      'French code-switching (normal, ça va, déjà)',
  ArabicDialect.algerian:
      'Algerian: دُرك، واش، بزاف، ماكانش، راني/راك، حاب، ڨ letter, '
      'French code-switching',
  ArabicDialect.moroccan:
      'Moroccan Darija: دابا، بغيت، شنو/أش، بزاف، مزيان، ماشي، والو، ڭ letter, '
      'French/Spanish code-switching',
};

/// Language tag stored on a transcript segment: `ar-<dialect>` for Arabic
/// text whose dialect is known (not auto / unknown), else [language]
/// itself (normalised to lower case). Null when [language] is null.
String? dialectLanguageTag(String? language, ArabicDialect? dialect) {
  final l = language?.trim().toLowerCase();
  if (l == null || l.isEmpty) return null;
  final primary = l.split(RegExp('[-_]')).first;
  if (primary != 'ar' || dialect == null || !dialect.isConcrete) return l;
  return 'ar-${dialect.code}';
}

/// The dialect encoded in a segment language tag (`ar-egyptian`), or null.
ArabicDialect? dialectOfTag(String? tag) {
  final t = tag?.trim().toLowerCase();
  if (t == null || !t.startsWith('ar-') && !t.startsWith('ar_')) return null;
  final d = ArabicDialect.tryParse(t.substring(3));
  return d != null && d.isConcrete ? d : null;
}

/// Whisper `prompt` for cloud transcription: the [dialect]'s primer
/// sentence (when concrete and [language] is Arabic or unknown) followed by
/// glossary [terms] joined with «، », within [maxChars] characters. Null
/// when nothing fits.
String? buildDialectWhisperPrompt({
  required ArabicDialect dialect,
  String? language,
  List<String> terms = const [],
  int maxChars = 180,
  int maxTerms = 50,
}) {
  final out = StringBuffer();
  final lang = language?.trim().toLowerCase();
  final arabic = lang == null || lang.isEmpty || lang.startsWith('ar');
  final primer = dialect.primerAr;
  if (arabic && primer != null && primer.length <= maxChars) {
    out.write(primer);
  }
  final primerWritten = out.isNotEmpty;
  final seen = <String>{};
  var first = true;
  for (final raw in terms.take(maxTerms)) {
    final t = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty || !seen.add(t.toLowerCase())) continue;
    final sep = out.isEmpty ? '' : (first && primerWritten ? ' ' : '، ');
    final add = '$sep$t';
    if (out.length + add.length > maxChars) continue;
    out.write(add);
    first = false;
  }
  return out.isEmpty ? null : out.toString();
}
