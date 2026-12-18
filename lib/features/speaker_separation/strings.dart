// Arabic (MSA) strings of speaker separation settings and checks.

/// Arabic strings of speaker separation.
abstract final class SSS {
  /// Settings field.
  static const String modelLabel = 'نموذج البصمة الصوتية';

  /// Automatic.
  static const String automatic = 'تلقائي (الموصى به أو المثبَّت)';

  /// Helper.
  static const String modelHelper =
      'النموذج متعدد اللغات يفصل الأصوات المتقاربة أفضل. نزّله من صفحة '
      '«النماذج» أولاً. عند تغيير النموذج تُتعلَّم البصمات المحفوظة من جديد '
      'تدريجياً، وقد لا يُتعرَّف على الأسماء في الاجتماعات القليلة الأولى.';

  /// Menu item.
  static const String checkAction = 'التحقق من عدد المتحدثين عبر Gemini';

  /// Confirm title.
  static const String checkTitle = 'التحقق من المتحدثين';

  /// Confirm body.
  static const String checkBody =
      'ستُرسَل الدقائق الأولى من التسجيل (حتى 12 دقيقة، بجودة منخفضة) إلى '
      'Gemini ليعدّ الأصوات المختلفة، ثم يُعاد فصل المتحدثين بهذا العدد. '
      'يخضع الإرسال لشروط Google.';

  /// Confirm.
  static const String checkConfirm = 'إرسال والتحقق';

  /// Running.
  static const String checkRunning = 'يستمع Gemini إلى التسجيل…';

  /// Done.
  static String checkDone(int n) =>
      'سمع Gemini $n ${n == 1 ? 'متحدثاً' : 'متحدثين'}، وأُعيد فصل الأصوات.';

  /// Needs Gemini.
  static const String needsGemini =
      'أضف مفتاح Gemini المجاني ووافق على تنبيه الخصوصية في الإعدادات أولاً.';

  /// No audio.
  static const String noAudio = 'لا يوجد تسجيل صوتي محفوظ لهذا الاجتماع.';

  /// Nothing heard.
  static const String nothingHeard = 'لم يسمع Gemini كلاماً في التسجيل.';

  /// Failure.
  static String failed(String reason) => 'تعذّر التحقق: $reason';
}
