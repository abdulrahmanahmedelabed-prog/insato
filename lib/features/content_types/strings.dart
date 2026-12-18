// Arabic (MSA) strings of the recording content types («نوع التسجيل»).

/// Arabic strings of content types.
abstract final class CTS {
  /// Section header / field label.
  static const String header = 'نوع التسجيل';

  /// Field helper.
  static const String helper =
      'يحدّد شكل الناتج: محضر للاجتماعات، وملخّص ودّي للأحاديث، ومخطط '
      'للمحاضرات، وأسئلة وأجوبة للمقابلات، وفصول للبودكاست والفيديو.';

  /// Automatic choice.
  static const String automatic = 'تلقائي (يُقترح من النص)';

  /// Speaker count field.
  static const String speakersLabel = 'عدد المتحدثين (اختياري)';

  /// Speaker count helper.
  static const String speakersHelper =
      'إن كنت تعرف عدد المتحدثين فاكتبه ليُحسَّن الفصل بين أصواتهم.';

  /// Invalid count.
  static const String speakersInvalid = 'أدخل عدداً بين 1 و30.';

  /// Card: current type.
  static String current(String label) => 'نوع التسجيل: $label';

  /// Change button.
  static const String change = 'تغيير النوع';

  /// Dialog title.
  static const String dialogTitle = 'نوع التسجيل';

  /// Regenerate offer after a change.
  static const String regenerateOffer =
      'تغيّر نوع التسجيل. أتريد إعادة إنشاء الناتج بالشكل المناسب للنوع الجديد؟';

  /// Regenerate.
  static const String regenerate = 'إعادة الإنشاء';

  /// Later.
  static const String later = 'لاحقاً';

  /// Saved.
  static const String saved = 'حُفظ نوع التسجيل.';

  /// Output is of another type.
  static String outputOfOtherType(String label) =>
      'الناتج الحالي كُتب لنوع «$label». أعد إنشاءه ليتوافق مع النوع الجديد.';

  /// Participants heading.
  static const String participants = 'المشاركون';

  /// Summary heading.
  static const String summary = 'الملخّص';

  /// Empty section.
  static const String emptySection = 'لا شيء مذكور.';

  /// Answer missing.
  static const String noAnswer = 'لم تُذكر إجابة.';

  /// Open the video at a time.
  static String openVideoAt(String t) => 'فتح الفيديو عند $t';

  /// Video link.
  static const String sourceVideo = 'المصدر: فيديو على الإنترنت';
}
