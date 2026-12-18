// Arabic (MSA) strings of v1.2 transcription settings: spoken languages,
// dialect, engines, two-pass drafts, post-correction and re-transcription.

import '../speech/arabic_dialects.dart';

/// Transcription strings.
abstract final class AsrS {
  /// Spoken languages title.
  static const String languagesTitle = 'لغات الكلام';

  /// Spoken languages helper.
  static const String languagesHelper =
      'اختر اللغة أو اللغات التي يُتحدَّث بها فعلاً؛ الأولى هي الأساسية. '
      'لغة واحدة تعطي أعلى دقة. عند اختيار أكثر من لغة يكتشف إنصاتو لغة كل '
      'مقطع ضمن اختيارك فقط، ويعيد التفريغ باللغة الأساسية إن بدا الناتج '
      'خاطئاً. لا يُترجَم الكلام أبداً.';

  /// Primary marker.
  static const String primary = 'الأساسية';

  /// Make primary.
  static const String makePrimary = 'اجعلها الأساسية';

  /// Remove language.
  static const String removeLanguage = 'إزالة اللغة';

  /// Add language label.
  static const String addLanguage = 'إضافة لغة:';

  /// Any language option.
  static const String anyLanguage = 'أي لغة (أقل دقة)';

  /// Any language explanation.
  static const String anyLanguageHelper =
      'يكتشف Whisper اللغة من أول 20–30 ثانية من الكلام ويثبّتها للاجتماع، '
      'ولا يغيّرها إلا إذا تكرّرت لغة أخرى بوضوح. أقل دقة من تحديد اللغة.';

  /// Summary of the languages (settings tile).
  static String languagesSummary(List<String> codes, String Function(String) name) =>
      codes.isEmpty ? anyLanguage : codes.map(name).join('، ');

  /// Dialect title.
  static const String dialectTitle = 'لهجة الاجتماع';

  /// Dialect helper.
  static const String dialectHelper =
      'تساعد اللهجة محركات التفريغ السحابية على كتابة الكلام كما نُطق '
      '(دون تحويله إلى الفصحى أو ترجمته). «تلقائي» يكتشفها من الكلام.';

  /// Follow settings (context page).
  static const String followSettings = 'حسب الإعدادات';

  /// Context page: speech section title.
  static const String contextSpeechTitle = 'لغة الكلام ولهجته لهذا الاجتماع';

  /// Context page: speech override switch.
  static const String contextSpeechOverride = 'تخصيص اللغات لهذا الاجتماع';

  /// Engine: on device.
  static const String engineLocal = 'على الجهاز';

  /// Engine: Groq.
  static const String engineGroq = 'Groq Whisper (مجاني)';

  /// Engine: Gemini.
  static const String engineGemini = 'Gemini (مجاني، الأدق للعربية)';

  /// Engine notes.
  static const String engineLocalNote =
      'خصوصية تامة دون إنترنت باستخدام Whisper. دقته على اللهجات العامية '
      'متوسطة، ويتأثر بالضجيج.';

  /// Groq note.
  static const String engineGroqNote =
      'Whisper الكبير على خوادم Groq: أدق وأسرع من الجهاز، لكن مقاطع الصوت '
      'تُرسَل إلى Groq، والحصة المجانية محدودة.';

  /// Gemini note.
  static const String engineGeminiNote =
      'الأدق للهجات العربية: تظهر مسودة سريعة على الجهاز أثناء الاجتماع، '
      'ثم يستبدلها نص Gemini على دفعات (كل دقيقة تقريباً)، ويُكمَل الباقي بعد '
      'الإيقاف قبل كتابة المحضر. يُرسَل الصوت إلى Google عبر مفتاح Gemini '
      'نفسه المستخدم للمحضر؛ وفي الخطة المجانية قد تستخدم Google البيانات '
      'لتحسين منتجاتها. الحصة المجانية محدودة يومياً؛ عند نفادها يكمل '
      'إنصاتو عبر Groq (إن كان مُعدّاً) أو يُبقي المسودة.';

  /// Gemini setup reminder.
  static const String geminiSetupHint =
      'يتطلب مفتاح Gemini وقبول تنبيه الخصوصية في قسم «محرك المحضر» أعلاه.';

  /// Fast drafts switch.
  static const String fastDrafts = 'مسودة مباشرة سريعة';

  /// Fast drafts helper.
  static const String fastDraftsHelper =
      'أثناء الاجتماع يُستخدم Whisper Small (إن كان مُنزَّلاً) ليواكب الكلام '
      'دون تأخير، ثم يُعاد تفريغ التسجيل بالنموذج المختار الأدق بعد الإيقاف '
      '(أو يستبدله التفريغ السحابي). يتطلب الاحتفاظ بالتسجيل الصوتي.';

  /// Correction switch.
  static const String correction = 'تصحيح أخطاء التفريغ باللهجة';

  /// Correction helper.
  static const String correctionHelper =
      'بعد التفريغ تُرسَل المقاطع المشكوك فيها فقط، مع ما حولها، إلى المحرك '
      'السحابي المجاني الذي وافقت عليه (Gemini أو Groq) لتصحيح الأخطاء '
      'الواضحة باللهجة نفسها دون إعادة صياغة أو تحويل إلى الفصحى. يُحفَظ النص '
      'الأصلي ويمكن التراجع. لا يعمل مع التفريغ على الجهاز فقط.';

  /// Draft marker (semantics / tooltip).
  static const String draft = 'مسودة — بانتظار النص الدقيق';

  /// Re-transcribe action.
  static const String retranscribe = 'إعادة التفريغ بدقة أعلى';

  /// Re-transcribe dialog title.
  static const String retranscribeTitle = 'إعادة التفريغ بدقة أعلى';

  /// Re-transcribe dialog body.
  static const String retranscribeBody =
      'يُعاد تفريغ الاجتماع من التسجيل الصوتي المحفوظ عبر المحرك السحابي '
      'المختار، مع الإبقاء على تعيينات المتحدثين التي ثبّتّها يدوياً. تُفقَد '
      'تعديلاتك اليدوية على النص. يُرسَل الصوت إلى المحرك المختار.';

  /// Re-transcribe: engine label.
  static const String retranscribeEngine = 'المحرك';

  /// Re-transcribe: no engine.
  static const String retranscribeNoEngine =
      'لا يوجد محرك سحابي مُعدّ. أدخل مفتاح Gemini أو Groq واقبل تنبيه '
      'الخصوصية من الإعدادات أولاً.';

  /// Re-transcribe: start.
  static const String retranscribeStart = 'إعادة التفريغ';

  /// Regenerate minutes offer.
  static const String offerMinutesTitle = 'إعادة إنشاء المحضر؟';

  /// Regenerate minutes offer body.
  static const String offerMinutesBody =
      'تغيّر نص الاجتماع. هل تريد إعادة إنشاء المحضر من النص الجديد؟';

  /// Regenerate.
  static const String regenerate = 'إعادة إنشاء المحضر';

  /// Later.
  static const String later = 'لاحقاً';

  /// Correct now action.
  static const String correctNow = 'تصحيح أخطاء التفريغ باللهجة';

  /// Undo correction.
  static const String undoCorrection = 'التراجع عن تصحيح اللهجة';

  /// Backlog ETA.
  static String backlogEta(Duration d) {
    final s = d.inSeconds;
    if (s < 60) return 'يُتوقَّع اللحاق خلال ~$s ث';
    return 'يُتوقَّع اللحاق خلال ~${(s / 60).ceil()} د';
  }

  /// Transcript label of an Arabic segment's dialect.
  static String dialectLabel(ArabicDialect d) => d.labelAr;

  /// The small language label under a transcript segment: the dialect of
  /// Arabic text when known (`ar-egyptian` → «اللهجة المصرية»), nothing for
  /// other Arabic text, the language name otherwise (the label follows the
  /// text's script, so Arabic text is never labelled English).
  static String? segmentLanguageLabel(
    String? tag,
    String? Function(String code) languageName,
  ) {
    if (tag == null || tag.trim().isEmpty) return null;
    final t = tag.trim().toLowerCase();
    if (t == 'ar' || t.startsWith('ar-') || t.startsWith('ar_')) {
      final d = dialectOfTag(t);
      return d?.labelAr;
    }
    return languageName(t);
  }
}
