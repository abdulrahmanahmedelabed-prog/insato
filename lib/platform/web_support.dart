// What the browser build can and cannot do, in one place.
//
// The web version (GitHub Pages, `/insato/app/`) runs the same app with
// these differences (docs/ARCHITECTURE.md, «نسخة المتصفح»):
//
// * storage: the database (drift WebAssembly SQLite) and the files
//   (recordings, logo, templates; `io_web.dart`) stay in this browser's
//   storage for this site; API keys are kept in browser storage too, which
//   is not as protected as the phone / Windows key store;
// * transcription: the free cloud engines only (Gemini, Groq Whisper);
//   on-device Whisper models are hundreds of MB and would block the page;
//   voice activity detection and voiceprints run on-device in WebAssembly
//   (sherpa-onnx) with small models served by the site itself;
// * not available: Windows system audio, the meeting bot, Phone Link,
//   multi-device hosting (a page cannot open a server socket), the
//   on-device minutes engine (GGUF) and QR scanning of a host.

import 'web_support_native.dart'
    if (dart.library.js_interop) 'web_support_web.dart'
    as impl;

/// True in the browser build (pure Dart; same value as Flutter's kIsWeb).
const bool kIsWebBuild = bool.fromEnvironment('dart.library.js_interop');

/// Prepares platform storage before the app starts (web: loads the index
/// of the files kept in the browser). Never throws.
Future<void> initPlatformStorage() => impl.initPlatformStorage();

/// Bytes the app keeps in browser storage for its files (0 on native).
int get webStoredFileBytes => impl.webStoredFileBytes;

/// Arabic explanation shown in place of a feature the browser cannot offer.
const String kWebUnavailableAr =
    'هذه الميزة غير متاحة في نسخة المتصفح؛ استخدم تطبيق إنصاتو على Android '
    'أو iOS أو Windows.';

/// Why on-device transcription is off in the browser.
const String kWebOnDeviceAsrAr =
    'التفريغ على الجهاز (نماذج Whisper) غير متاح في نسخة المتصفح: حجم النماذج '
    'مئات الميغابايت وتشغيلها يجمّد الصفحة. تستخدم نسخة المتصفح محركات '
    'التفريغ السحابية المجانية (Gemini أو Groq Whisper)، بينما يعمل كشف '
    'الكلام وبصمة الصوت داخل المتصفح.';

/// Privacy note about keys and data in the browser (Settings).
const String kWebStorageNoticeAr =
    'نسخة المتصفح: الاجتماعات والتسجيلات ومفاتيح الخدمات تُحفظ في تخزين هذا '
    'المتصفح لهذا الموقع فقط ولا تُرسل إلى أي خادم لإنصاتو. تخزين المتصفح أقل '
    'حماية من مخزن المفاتيح في الهاتف أو Windows؛ لا تستخدم نسخة المتصفح على '
    'جهاز مشترك، ومسح بيانات الموقع يحذف كل شيء. قد يحذف متصفح الجوال بيانات '
    'المواقع عند امتلاء الذاكرة؛ صدِّر الاجتماعات المهمة (Word أو PDF أو حزمة '
    'اجتماع) واحتفظ بها.';

/// Why voiceprints are off in the browser (Settings → speakers).
const String kWebVoiceprintsAr =
    'بصمات الصوت غير متاحة في نسخة المتصفح: مكتبة sherpa-onnx في المتصفح '
    '(WebAssembly) لا توفّر استخراج البصمة الصوتية بعد. يُميَّز المتحدثون في '
    'التسجيلات المستوردة عبر تسميات Gemini عند توفّر مفتاحه، ويمكنك دائماً '
    'تسمية المتحدثين يدوياً.';

/// Link downloads blocked by the site in the browser (CORS).
const String kWebLinkDownloadAr =
    'تعذّر تنزيل الملف من المتصفح: معظم المواقع لا تسمح للصفحات الأخرى بتنزيل '
    'ملفاتها (CORS). نزّل الملف على جهازك ثم استخدم «استيراد تسجيل»، أو '
    'استخدم رابط يوتيوب العام ليفرّغه Gemini مباشرة.';

/// Recording in a phone browser (Android): keep the page in front.
const String kWebKeepOpenAr =
    'أبقِ هذه الصفحة مفتوحة والشاشة مضاءة أثناء التسجيل؛ يوقف المتصفح '
    'الميكروفون إذا انتقلت إلى تطبيق آخر.';

/// Recording in Safari on iPhone / iPad.
const String kWebKeepOpenIosAr =
    'على iPhone: أبقِ Safari في المقدمة والشاشة مضاءة طوال التسجيل؛ يتوقف '
    'الميكروفون عند قفل الشاشة أو الانتقال إلى تطبيق آخر. وصّل الشاحن في '
    'الاجتماعات الطويلة.';
