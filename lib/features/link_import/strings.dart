// Arabic (MSA) strings of the link import («من رابط»).

/// Arabic strings of the link import.
abstract final class LS {
  /// Menu / button label.
  static const String action = 'من رابط';

  /// Tooltip.
  static const String tooltip = 'محضر من رابط صوت أو فيديو';

  /// Dialog title.
  static const String dialogTitle = 'محضر من رابط';

  /// Dialog intro.
  static const String dialogBody =
      'الصق رابط ملف صوتي أو مرئي، أو رابط مشاركة عام من Google Drive أو '
      'Dropbox أو OneDrive، أو رابط فيديو عام على يوتيوب.';

  /// Link field label.
  static const String linkLabel = 'الرابط';

  /// Link field hint.
  static const String linkHint = 'https://…';

  /// Paste button.
  static const String paste = 'لصق';

  /// Title field.
  static const String titleLabel = 'العنوان (اختياري)';

  /// Start button.
  static const String start = 'ابدأ';

  /// Legal confirmation.
  static const String legal =
      'أؤكّد أن لي حق استخدام هذا المحتوى وأن المتحدثين فيه يعلمون بتسجيله '
      'أو أنه منشور للعامة.';

  /// No URL.
  static const String noUrl = 'لم يُعثر على رابط صالح في النص.';

  /// Not http(s).
  static const String badScheme = 'يُقبل فقط الروابط التي تبدأ بـ https:// أو http://.';

  /// Local address.
  static const String localAddress =
      'لا يمكن استخدام عناوين الشبكة المحلية أو عنوان هذا الجهاز.';

  /// Kind descriptions.
  static const String kindYoutube =
      'فيديو يوتيوب: سيُرسل رابط الفيديو العام إلى Gemini ليكتب نصه مع تمييز '
      'المتحدثين. لا يُنزَّل الفيديو.';

  /// Drive.
  static const String kindDrive = 'ملف على Google Drive: سيُنزَّل ثم يُفرَّغ.';

  /// Dropbox.
  static const String kindDropbox = 'ملف على Dropbox: سيُنزَّل ثم يُفرَّغ.';

  /// OneDrive.
  static const String kindOneDrive = 'ملف على OneDrive: سيُنزَّل ثم يُفرَّغ.';

  /// Direct.
  static const String kindDirect =
      'رابط ملف: سيُنزَّل ثم يُفرَّغ على هذا الجهاز كأي تسجيل مستورد.';

  /// YouTube without Gemini.
  static const String youtubeNeedsGemini =
      'لا ينزّل إنصاتو فيديوهات يوتيوب احتراماً لشروط استخدامها. لتفريغ فيديو '
      'يوتيوب عام، أضف مفتاح Gemini المجاني في الإعدادات ووافق على تنبيه '
      'الخصوصية، فيُرسَل رابط الفيديو إلى Gemini ليكتب نصه. يمكنك بدلاً من '
      'ذلك استيراد ملف صوتي أو مرئي تملكه.';

  /// Open settings.
  static const String openSettings = 'فتح الإعدادات';

  /// Progress title.
  static const String progressTitle = 'محضر من رابط';

  /// Downloading.
  static String downloading(int received, int? total) {
    String mb(int b) => (b / (1024 * 1024)).toStringAsFixed(1);
    return total == null || total <= 0
        ? 'جارٍ التنزيل… (${mb(received)} م.ب)'
        : 'جارٍ التنزيل… (${mb(received)} من ${mb(total)} م.ب)';
  }

  /// Transcribing with Gemini.
  static const String transcribing =
      'يكتب Gemini نص الفيديو ويميّز المتحدثين… قد يستغرق ذلك بضع دقائق '
      'للفيديوهات الطويلة.';

  /// Transcribing progress.
  static String transcribingChars(int chars) =>
      'يكتب Gemini نص الفيديو… ($chars حرفاً)';

  /// Import started.
  static const String handedToImport =
      'اكتمل التنزيل، وبدأ تفريغ الملف (انظر بطاقة الاستيراد).';

  /// Meeting created.
  static const String done = 'اكتمل النص، وبدأ إعداد الملخّص.';

  /// Open meeting.
  static const String openMeeting = 'فتح';

  /// Cancel.
  static const String cancel = 'إلغاء';

  /// Cancelled.
  static const String cancelled = 'أُلغي.';

  /// Busy.
  static const String busy = 'يجري إنشاء محضر من رابط آخر الآن.';

  /// Gemini returned nothing.
  static const String emptyTranscript =
      'لم يُعِد Gemini أي كلام من هذا الفيديو. تأكّد أن الفيديو عام وأن فيه '
      'كلاماً مسموعاً.';

  /// Gemini refused / failed.
  static String geminiFailed(String reason) =>
      'تعذّر تفريغ الفيديو عبر Gemini: $reason';

  /// Download errors.
  static const String downloadNetwork =
      'تعذّر تنزيل الملف: تحقّق من الاتصال بالإنترنت ثم أعد المحاولة.';

  /// 401/403.
  static const String downloadPrivate =
      'الملف غير متاح للعامة. اجعل رابط المشاركة «لأي شخص لديه الرابط» ثم أعد '
      'المحاولة.';

  /// 404.
  static const String downloadNotFound = 'الملف غير موجود على هذا الرابط.';

  /// Other HTTP.
  static String downloadHttp(int code) =>
      'رفض الخادم تنزيل الملف (رمز $code).';

  /// Too large.
  static const String downloadTooLarge =
      'الملف أكبر من الحد المسموح للتنزيل (1 غيغابايت).';

  /// HTML page.
  static const String downloadWebPage =
      'الرابط يفتح صفحة ويب وليس ملفاً صوتياً أو مرئياً. استخدم رابط الملف '
      'نفسه أو رابط مشاركة عاماً.';

  /// Not media.
  static const String downloadNotMedia =
      'الملف المنزَّل ليس صوتاً ولا فيديو.';

  /// Empty.
  static const String downloadEmpty = 'الملف المنزَّل فارغ.';

  /// Shared link offer.
  static const String sharedLinkTitle = 'رابط مُشارَك';
}
