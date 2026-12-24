<div dir="rtl">

# إنصاتو — محاضر الاجتماعات بالذكاء الاصطناعي

**إنصاتو** تطبيق Flutter يعمل على **Android وiOS وWindows**. يسجّل كل ما يسمعه
ميكروفون الجهاز **بأي لغة**، ويفرّغه نصياً، ويميّز المتحدثين **بأصواتهم**،
ثم يكتب **محضر اجتماع احترافياً باللغة العربية الفصحى** باستخدام محرك مجاني: Google Gemini (افتراضياً) أو Groq، أو محرك محلي دون إنترنت.

[English below ↓](#insato--ai-meeting-minutes)

## ماذا يفعل إنصاتو؟

1. تضغط «اجتماع جديد» ويبدأ التسجيل؛ يستمر حتى مع إطفاء الشاشة.
2. يكتشف إنصاتو مقاطع الكلام ويتجاهل الصمت، ثم يفرّغ كل مقطع بلغته الأصلية
   (العربية واللهجات والإنجليزية والفرنسية وغيرها، بما في ذلك الخلط بين اللغات
   في الجملة الواحدة).
3. يستخرج **بصمة صوتية** لكل مقطع، ويسمّي المتحدثين تلقائياً «متحدث 1»،
   «متحدث 2»… أثناء الاجتماع.
4. يمكنك إعادة تسمية أي متحدث (مثلاً «متحدث 2» ← «أ. سارة»)؛ يتذكّر إنصاتو
   الصوت ويتعرّف على صاحبه باسمه في الاجتماعات القادمة.
5. عند الانتهاء يُحسِّن إنصاتو توزيع المتحدثين على كامل التسجيل، ثم يكتب المحضر
   بالعربية: الملخص، والحضور، والمحاور، والقرارات، والمهام مع المسؤولين
   والمواعيد، والنقاط المعلّقة.
6. تصدير المحضر PDF (بخط عربي مضمَّن) أو Markdown، ومشاركته مباشرة.

## المزايا

- **تفريغ على الجهاز** دون إنترنت باستخدام Whisper (عبر sherpa-onnx)، يدعم
  نحو 99 لغة.
- **تفريغ سحابي مجاني اختياري** عبر Groq Whisper (`whisper-large-v3` أو
  `whisper-large-v3-turbo`) لمن يقبل إرسال الصوت إلى مزوّد الخدمة؛ وإذا نفدت
  الحصة المجانية أثناء الاجتماع يكمل إنصاتو التفريغ على الجهاز.
- **العربية أولاً (1.2)**: لغة الكلام الافتراضية العربية؛ يمكن اختيار أكثر من
  لغة (الأولى أساسية) فيُقيَّد اكتشاف Whisper بها ويُعاد التفريغ باللغة الأساسية
  إن خرج نص بحروف لاتينية لكلام عربي، أو «أي لغة (أقل دقة)». **لهجة الاجتماع**
  (فلسطينية/غزّية، شامية، مصرية، خليجية، عراقية، يمنية، سودانية، ليبية، تونسية،
  جزائرية، مغربية، أو تلقائي) توجّه التفريغ السحابي، وتظهر في النص بدل وسم لغة خاطئ.
- **تفريغ Gemini المجاني (الأدق للعربية)**: مسودة فورية على الجهاز أثناء
  الاجتماع ثم يستبدلها نص Gemini على دفعات، ويُكمَل الباقي بعد الإيقاف قبل المحضر؛
  و«إعادة التفريغ بدقة أعلى» لاجتماع محفوظ، و«تصحيح أخطاء التفريغ باللهجة»
  الاختياري مع إمكانية التراجع.
- **تمييز المتحدثين بالصوت**: تعيين فوري أثناء التسجيل، ثم تحسين نهائي بعد
  الإيقاف (تجميع هرمي للبصمات).
- **مكتبة أصوات دائمة**: إعادة التسمية والدمج وتصحيح مقطع واحد ونسيان بصمة.
- **محاضر عربية رسمية** بأمانة تامة للنص: لا اختلاق، مع الحفاظ على الأسماء
  والأرقام والمصطلحات، ونسبة كل قول إلى قائله، والإشارة إلى مواضع الشك.
- **إعادة توليد المحضر** بعد تصحيح أسماء المتحدثين.
- **واجهة عربية أولاً** (من اليمين إلى اليسار) بتصميم Material 3، وتخطيط يتكيّف
  مع عرض الشاشة (الهاتف ونافذة Windows الكبيرة).
- **تسجيل طويل موثوق**: خدمة مقدّمة (Foreground Service) على Android، ووضع
  الصوت في الخلفية على iOS، ومنع السكون أثناء التسجيل.

### الجديد في الإصدار 1.1

- **محرك المحضر حسب اختيارك، وكل الخيارات السحابية مجانية**: Google Gemini
  (الافتراضي، الفئة المجانية، نموذج `gemini-flash-lite-latest`)، أو Groq (الخطة
  المجانية، أكبر نموذج Llama / Qwen / gpt-oss متاح تلقائياً، مع تقسيم الاجتماعات
  الطويلة)، ولكلٍّ منهما تنبيه خصوصية يُقبل قبل أول إرسال، مع تبديل اختياري
  تلقائي بينهما عند نفاد الحصة اليومية؛ أو **على الجهاز بالكامل** بنموذج GGUF عبر llama.cpp دون
  إنترنت، أو **خادم محلي** (Ollama / LM Studio). المحرك نفسه يخدم «اسأل
  اجتماعاتك».
- **سياق الاجتماع**: جدول أعمال وحضور متوقعون وملاحظات ومصطلحات خاصة بالاجتماع
  قبل البدء (أو «تخطٍّ وابدأ»)، ويُبلَّغ في المحضر بما نوقش من جدول الأعمال.
- **قاموس المصطلحات**: تهجئات معتمدة للأسماء والجهات والمصطلحات تُرسَل (أهمها)
  إلى التفريغ السحابي وإلى محرك المحضر.
- **ربط كل بند بلحظته**: أزرار ▶ تحت المحاور والقرارات والمهام تشغّل التسجيل من
  لحظة القول وتبرز السطر في النص الكامل.
- **تتبّع المهام**: شاشة للمهام مع التصفية والتعديل، وتحديثات حالة مقترحة من
  الاجتماع التالي تُطبَّق بعد تأكيدك، وتنبيه بالمهام المفتوحة للحضور عند بدء
  التسجيل.
- **اسأل اجتماعاتك**: محادثة تجيب بالعربية مع استشهادات تفتح اللحظة المذكورة.
- **تصدير Word** (DOCX عربي من اليمين إلى اليسار مع جدول المهام وكتلة التوقيع)
  إلى جانب PDF وMarkdown، عبر نافذة المشاركة (والبريد).
- **بصمة صوتية مسبقة** («إضافة شخص بصوته») و«تحسين البصمة».
- **المايكات الخارجية**: اختيار جهاز الإدخال، و«اختبار المايك»، ووضع «اجتماع في
  قاعة»، والتنبيه إلى سماعات البلوتوث.
- **صوت النظام على Windows**: تسجيل صوت Zoom/Teams وحده أو مع الميكروفون.
- **ملف المتحدث** (اختياري لكل متحدث، معطّل افتراضياً): المعارف والمهارات
  الظاهرة في الكلام، واللغات، وأسلوب التواصل، والإسهامات، مع دليل لكل ادعاء
  وضوابط تمنع أي استنتاج حساس.
- **الرموز والشيفرات**: كلام مرمّز أو غير مفهوم (لا يُحذف أبداً)، ومصطلحات
  داخلية، وكود برمجي يُقال شفهياً، وكلام مُلمَّح، وأرقام مرجعية — كلها فرضيات
  موسومة بقائلها ولحظتها.

### الجديد في الإصدار 1.2

- **المحضر الرسمي المعتمد**: قوالب عامة لأي جهة (مجلس إدارة، جمعية عمومية،
  لجنة، اجتماع إداري/حكومي، اجتماع فريق مبسّط) بصياغة رسمية للقرارات
  («قرر المجلس…»، «أوصت اللجنة…») وترقيم وقواعد نصاب وتصويت وتواقيع.
- **قالب Word خاص بجهتك**: ارفع قالبك بصيغة .docx مع حقول مثل
  `{{meeting_number}}` و`{{resolutions}}` و`{{signatures}}`، مع قالب نموذجي
  للتنزيل؛ ويُحتفظ بتنسيق قالبك وخطوطه واتجاهه.
- **بيانات الجهة**: الاسم والشعار والمجالس واللجان، وترقيم تلقائي للاجتماعات
  (مثل 12/1448هـ).
- **التاريخ الهجري (أم القرى) والميلادي** في الترويسة وكل الصادرات.
- **كشف الحضور والنصاب**: حاضر / غائب بعذر / غائب دون عذر / مدعو، مع عبارة
  «اكتمل النصاب / لم يكتمل».
- **رصد التصويت**: موقف كل متحدث من كل قرار (موافق، معترض، ممتنع، لم يصوّت،
  غير واضح) مع الدليل، و«توافق دون تصويت رسمي»، وحساب النتيجة وفق قاعدة
  الأغلبية، وشاشة مراجعة لأمين السر.
- **الاعتماد والتواقيع**: مسودة ← مراجعة ← اعتماد يقفل المحتوى ويطبع رمز
  التحقق SHA-256، وتواقيع بالإصبع أو القلم على الجهاز، وسجل للإصدارات.
- **كاشف التناقضات**: بعد إنشاء المحضر (وعند الطلب من تبويب «التناقضات»)
  تُقارَن قرارات الاجتماع ومهامه بالقرارات المعتمدة والمهام السابقة وببعضها:
  تعارض مع قرار سابق، تكرار مهمة قائمة، تغيير المسؤول أو الموعد، إعادة فتح
  موضوع محسوم، تعارض داخل الاجتماع — مع ذكر الطرفين (الاجتماع ورقمه وتاريخه
  الهجري والميلادي ورقم القرار والدليل) ودرجة الخطورة. تعمل القواعد المحلية
  دون اتصال، ويتحقق محرك المحضر من الحالات الأدق دون أن يُسمح له باختلاق
  مراجع. «تم الإلغاء رسمياً» يضيف تنويهاً إلى القرار السابق في اجتماعه دون
  تعديل محضره المعتمد. وفحص مباشر أثناء التسجيل اختياري (معطّل افتراضياً).
- **اجتماع متعدد الأجهزة**: حتى أربعة هواتف أو حواسيب في القاعة تعمل
  ميكروفوناً واحداً. يعرض جهاز المضيف رمز QR ورمزاً من 12 حرفاً، فينضم الآخرون
  بمسح الرمز (Android وiOS) أو كتابته (ويندوز)، أو باختيار الاجتماع من قائمة
  الاجتماعات القريبة. يُرسل الصوت مشفّراً عبر شبكة Wi-Fi المحلية مباشرةً دون
  إنترنت، وتُزامَن ساعات الأجهزة ثم تُضبط بمقارنة الصوت نفسه إلى أقل من 20
  مللي ثانية، ويُفرَّغ كل مقطع من الجهاز الأقرب إلى المتحدث (أعلى وضوحاً)،
  ويساعد «أقرب جهاز» على تمييز المتحدثين. إن انقطع جهاز يستمر الاجتماع
  ويُسجَّل الانقطاع، ويرى المضيف حالة كل جهاز (الاتصال، البطارية، جودة الشبكة،
  مستوى الصوت) ويستطيع إزالته. من القائمة أعلى قائمة الاجتماعات: «اجتماع متعدد
  الأجهزة» و«الانضمام كجهاز إضافي».
- **استيراد تسجيل**: حوّل تسجيلاً موجوداً — مكالمة هاتفية (تسجيل مكالمات
  iPhone منذ iOS 18.1، أو مسجّل المكالمات في Samsung وXiaomi وPixel)، أو مذكرة
  صوتية، أو تسجيلاً منزّلاً من Zoom — إلى اجتماع يُعالَج تماماً كالاجتماع
  المسجّل: تفريغ بمحرك التفريغ الذي اخترته، وتمييز المتحدثين ببصماتهم، والمحضر
  وكل مزايا 1.1 و1.2. من زر «استيراد تسجيل» أعلى قائمة الاجتماعات (كل
  الأنظمة)، أو بمشاركة الملف إلى إنصاتو من تطبيق آخر (Android: «مشاركة» /
  «فتح باستخدام»؛ iOS: «فتح في إنصاتو» من ورقة المشاركة أو تطبيق الملفات).
  الصيغ: M4A/AAC وMP3 وWAV وAMR وOGG/Opus وFLAC و3GP/MP4 وCAF (بحسب ما يدعمه
  الجهاز). يُفكّ الترميز على الجهاز بمفكّكات النظام نفسه دون أي خدمة مدفوعة،
  وتعمل المعالجة في الخلفية مع شريط تقدّم وزر إلغاء، ويحمل الاجتماع شارة
  «مستورد». تذكير: تختلف قوانين تسجيل المكالمات من بلد إلى آخر، فأبلغ
  المشاركين بالتسجيل.

### الجديد في الإصدار 1.2.1

* **فصل المتحدثين أدقّ:** عتبات معايَرة لكل نموذج بصمة، وتقدير عدد
  المتحدثين في كل تسجيل (مقياس silhouette)، ودمج المقاطع القصيرة
  المتجاورة قبل المقارنة، وقاعدة أشدّ لفتح متحدث جديد أثناء التسجيل،
  وحماية من بصمة محفوظة تجمع أكثر من صوت. خيار «عدد المتحدثين» في صفحة
  السياق، ونموذج بصمة متعدد اللغات (3D-Speaker CAM++) في الإعدادات،
  و«التحقق من عدد المتحدثين عبر Gemini» من قائمة الاجتماع.
* **نوع التسجيل:** اجتماع رسمي، اجتماع فريق، محادثة / سهرة وسمر، محاضرة /
  درس، مقابلة، مكالمة، بودكاست / فيديو. لكل نوع ناتجه: محضر للاجتماعات،
  وملخّص ودّي ومواضيع وطرائف للأحاديث، ومخطط وتعريفات للمحاضرات، وأسئلة
  وأجوبة للمقابلات، وفصول واقتباسات للفيديو. يُقترح النوع من النص ويمكن
  تغييره وإعادة الإنشاء؛ ميزات المحضر الرسمي والمهام والتناقضات للاجتماعات فقط.
* **من رابط أو ملف فيديو:** «من رابط» بجانب «استيراد تسجيل»: روابط الملفات
  المباشرة وروابط مشاركة Google Drive وDropbox وOneDrive تُنزَّل ثم تُفرَّغ؛
  وفيديوهات يوتيوب العامة تُفرَّغ عبر Gemini دون تنزيلها. الاستيراد يقبل
  ملفات الفيديو (mp4، mov، mkv، webm، avi…) ويقرأ صوتها فقط. على أندرويد
  يمكن مشاركة رابط إلى التطبيق.

### روبوت الاجتماع (ويندوز)

الصق رابط Google Meet أو Microsoft Teams أو Zoom أو Webex (أو معرّف اجتماع Zoom
ورمز مروره) فيدخل روبوت إنصاتو الاجتماع باسم واضح، وينتظر سماح المنظّم، ويسجّل
صوت الاجتماع وحده ويكتب المحضر كالمعتاد، ثم يغادر عند انتهاء الاجتماع. مجاني
ودون خادم: يعمل من تطبيق ويندوز عبر متصفح Edge. يمكن جدولة الانضمام ما دام
التطبيق مفتوحاً. التفاصيل في `docs/ARCHITECTURE.md` و`docs/SETUP.md`.
- **وضع المكالمة الهاتفية**: تفريغ مكالمة جوال عادية (لا يحتاج الطرف البعيد
  إلى إنترنت) في أثناء حدوثها حين تجتمع مجموعة حول هاتف واحد بمكبّر الصوت.
  على ويندوز عبر تطبيق Microsoft Phone Link (الطريقة المفضّلة): يُسجَّل صوت
  الطرف البعيد من صوت النظام وصوتك من الميكروفون في قناتين منفصلتين، فيُنسب
  كل مقطع إلى «الطرف البعيد» أو «الطرف المحلي» ويُميَّز المتحدثون داخل كل طرف
  على حدة، ويُتجاهَل صدى السمّاعات الذي يلتقطه الميكروفون (وتُنصح سمّاعات
  الرأس). أو على أي جهاز: المكالمة بمكبّر الصوت على هاتف، وإنصاتو يسجّل على
  جهاز آخر. ملف «صوت الهاتف» يضبط اكتشاف الكلام للصوت ضيّق النطاق، ويحدّ
  مقاطع الطرف البعيد إلى 300–3400 هرتز، ويخفّف عتبة مطابقة البصمات بين
  الميكروفون وخط الهاتف، ويتيح تحديد لغة المكالمة. دليل ربط Phone Link بأندرويد
  والآيفون خطوة بخطوة، وفحص يُظهر مستوى الطرفين قبل البدء، وتنبيه قانوني
  بإبلاغ جميع الأطراف. يذكر المحضر أن جزءاً من الاجتماع كان مكالمة مع مجموعة
  بعيدة. من زر الهاتف أعلى قائمة الاجتماعات.
- **حزمة الاجتماع (دون إنترنت ولا شبكة جوال)**: تسجّل مجموعة بعيدة جزءها من
  الاجتماع على جهاز إنصاتو آخر دون أي اتصال، ثم يُصدَّر من قائمة الاجتماع
  «تصدير حزمة الاجتماع» ملفاً واحداً بامتداد `.insato` يُنقل بأي وسيلة: كابل
  USB، أو بلوتوث / المشاركة القريبة / AirDrop، أو بطاقة ذاكرة، أو البريد عند
  توفر اتصال. يحوي الملف بيانات وصفية والنص بأوقاته والمتحدثين، والتسجيل
  الصوتي والمحضر اختيارياً، ولكل جزء بصمة SHA-256 تكشف أي تلف أو تعديل،
  ويمكن تشفيره بكلمة مرور (AES-256-GCM). **بصمات الصوت لا تُضمَّن إلا إذا
  اخترت ذلك عند التصدير**. على الجهاز الرئيسي: «استيراد حزمة اجتماع» أعلى
  قائمة الاجتماعات (أو فتح الملف بإنصاتو على Android وiOS) لإنشاء اجتماع
  جديد منها أو دمجها في اجتماع موجود؛ يُضبط التوقيت بساعتي الجهازين ثم
  بمطابقة الصوتين حين يكون التسجيلان متداخلين، وتُرتب المقاطع زمنياً مع
  وسم الجهاز، ويُعتمد النص الأوضح لما سمعه الجهازان معاً دون تكرار. تعرض
  معاينة الدمج الجهاز والمدة والتداخل وفرق التوقيت، ويمكن التراجع عن الدمج
  من قائمة الاجتماع، ثم إعادة إنشاء المحضر.

- **مكالمة إنصاتو الحية**: اتصال صوتي عبر الإنترنت بين جهازين عليهما إنصاتو
  (هاتف مع هاتف أو هاتف مع حاسوب) مع تفريغ لحظي لكلام الطرفين ومن حول كل
  جهاز: يفرّغ كل جهاز ميكروفونه محلياً بمقاطع قصيرة (≤ 7 ثوانٍ) ويرسل النص
  وأسماء المتحدثين عبر قناة بيانات WebRTC، فيظهر نص مشترك مرتّب زمنياً على
  الشاشتين خلال ثانية إلى ثلاث، ثم يُحفظ الاجتماع ويُكتب المحضر بالمحرك
  المختار. يبدأ أحدهما المكالمة فيظهر رمز من 12 حرفاً ورمز QR، وينضم الآخر
  بنفسه بكتابة الرمز أو مسحه — لا ردّ تلقائي ولا تشغيل خفي. صوت مشفّر DTLS-SRTP
  مباشرةً بين الجهازين (أو عبر خادم TURN اختياري)، وإعداد الاتصال عبر خادم
  إشارة صغير مجاني تنشره بنفسك (`tools/signaling_server.dart` أو Cloudflare
  Worker في `tools/signaling/`) لا يرى إلا رسائل مشفّرة وموثّقة بمفتاح مشتق من
  الرمز، مع «رمز أمان» يظهر متطابقاً على الشاشتين. مؤشر «يتم البث والتفريغ»
  وزر إيقاف بلمسة واحدة طوال المكالمة (وإشعار دائم على Android)، وسجل للمكالمة
  بأسماء الجهازين ووقتي البدء والإيقاف. من زر «مكالمة إنصاتو الحية» أعلى قائمة
  الاجتماعات؛ الإعداد في «الإعدادات ← إعدادات المكالمة الحية».

## نسخة المتصفح والجوال (الويب)

إنصاتو يعمل أيضاً في متصفح الجوال والحاسوب دون تثبيت:
**https://abdulrahmanahmedelabed-prog.github.io/insato/app/**
(صفحة التعريف تبقى على `/insato/`). صُمِّمت النسخة أولاً للجوال (Chrome على
Android وSafari على iPhone) بالتخطيط نفسه: شريط التنقل السفلي وعمود واحد.

**التثبيت على الشاشة الرئيسية:** Android: زر «تثبيت» في الشريط الذي يظهر أعلى
الصفحة (أو قائمة Chrome ← «تثبيت التطبيق»). iPhone: زر المشاركة في Safari ←
«إضافة إلى الشاشة الرئيسية». بعد الزيارة الأولى تفتح الواجهة دون إنترنت
(التفريغ وكتابة المحضر يحتاجان الإنترنت دائماً لأنهما سحابيان).

**ما يعمل في المتصفح:**
- تسجيل اجتماع من ميكروفون الجوال/الحاسوب (يلزم HTTPS وإذن الميكروفون)، مع كشف
  الكلام على الجهاز (Silero VAD عبر WebAssembly) والتفريغ عبر **Gemini** أو
  **Groq Whisper** المجانيين، ثم المحضر الكامل.
- **استيراد ملف صوت أو فيديو** (MP3، M4A، WAV، OGG، WebM، MP4…): يفكّه المتصفح
  نفسه، ثم يفرّغه Gemini **بطلب واحد سريع مع تمييز المتحدثين** (حتى 15 دقيقة؛
  الأطول يمرّ بالمسار العادي دون فصل المتحدثين).
- **من رابط:** روابط يوتيوب العامة (يفرّغها Gemini مباشرة)، وروابط الملفات
  المباشرة إن سمح موقعها بالتنزيل من صفحات أخرى (CORS).
- المحضر الرسمي، المهام، الرموز، التناقضات، «اسأل»، التصدير إلى Word وPDF
  وMarkdown (يُنزَّل الملف عبر المتصفح)، الطباعة، حزمة الاجتماع، المكالمة الحية.
- كل البيانات تبقى في تخزين المتصفح لهذا الموقع (قاعدة SQLite عبر WebAssembly
  وملفات التسجيل في IndexedDB).

**ما لا يتوفر في المتصفح ولماذا:**
- التفريغ على الجهاز (Whisper): النماذج مئات الميغابايت وتجمّد الصفحة.
- بصمات الصوت والتعرّف على الأشخاص عبر الاجتماعات: مكتبة sherpa-onnx للمتصفح
  لا توفّر استخراج البصمة بعد؛ يُعتمد على تسميات Gemini في الاستيراد.
- صوت النظام في Windows، روبوت الاجتماع، Phone Link، استضافة عدة أجهزة على
  الشبكة المحلية (لا تستطيع صفحة الويب فتح خادم)، ومحرك المحضر المحلي (GGUF).

**تنبيهات الجوال:** يوقف المتصفح الميكروفون إذا قُفلت الشاشة أو انتقلت إلى تطبيق
آخر (خصوصاً Safari على iPhone)؛ يطلب إنصاتو إبقاء الشاشة مضاءة أثناء التسجيل
(Wake Lock) ويعرض تنبيهاً بذلك. قد يحذف متصفح الجوال بيانات المواقع عند امتلاء
الذاكرة؛ يطلب إنصاتو التخزين الدائم، ومع ذلك صدِّر الاجتماعات المهمة.

## البنية باختصار

```
الميكروفون (PCM16، ‏16 kHz، أحادي)
  → كاشف الكلام Silero VAD
  → خيط معالجة منفصل (Isolate): التفريغ (Whisper على الجهاز أو Groq Whisper) + البصمة الصوتية
  → متتبّع المتحدثين (مطابقة فورية مع البصمات المحفوظة)
  → قاعدة البيانات (SQLite عبر drift) والواجهة الحية
  → عند الإيقاف: تحسين التجميع ← محرك المحضر (Gemini / Groq / محلي) ← المحضر ← PDF / Markdown / مشاركة
```

في الاجتماع متعدد الأجهزة يُدمج صوت الأجهزة الإضافية (WebSocket مشفّر على
الشبكة المحلية) مع ميكروفون المضيف قبل كاشف الكلام، ويُفرَّغ كل مقطع من الجهاز
الأوضح صوتاً.

التفاصيل الكاملة في [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## البناء والتشغيل

المتطلبات العامة: Flutter ‏3.50.0 (القناة المستقرة). دليل المطوّر الكامل في
[docs/SETUP.md](docs/SETUP.md).

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # توليد كود drift
flutter test
```

| المنصة | المتطلبات | أمر البناء |
|---|---|---|
| Android | ‏JDK 17، ‏Android SDK 36؛ أدنى إصدار Android 7.0 (API 24) | `flutter build apk --release --split-per-abi` |
| iOS | ‏macOS مع Xcode حديث؛ أدنى إصدار iOS 16.4 (حدّ llama.cpp للمحرك على الجهاز) | `flutter build ios --release` |
| Windows | ‏Visual Studio 2022 مع «Desktop development with C++»؛ ‏Windows 10 (1903) أو أحدث | `flutter build windows --release` |

نسخ الإصدار الجاهزة تُبنى تلقائياً عبر GitHub Actions عند دفع وسم `vX.Y.Z`
(انظر قسم «الإصدار» في docs/SETUP.md).

## التشغيل الأول: تنزيل النماذج

لا تُضمَّن نماذج الذكاء الاصطناعي داخل التطبيق للحفاظ على صغر حجمه؛ يُنزّلها
إنصاتو مرة واحدة من صفحة إصدارات sherpa-onnx الرسمية على GitHub عند التشغيل
الأول (يمكن اختيار النموذج من شاشة «النماذج»):

| النموذج | الغرض | حجم التنزيل التقريبي |
|---|---|---|
| ‏Silero VAD | اكتشاف الكلام (مطلوب دائماً) | ‏2 ميغابايت |
| ‏WeSpeaker ResNet34 | البصمة الصوتية (موصى به) | ‏27 ميغابايت |
| ‏3D-Speaker ERes2Net | بصمة صوتية (بديل) | ‏38 ميغابايت |
| ‏Whisper Turbo | التفريغ — الأعلى دقة (موصى به) | ‏1000 ميغابايت |
| ‏Whisper Medium | التفريغ — متوازن | ‏1800 ميغابايت |
| ‏Whisper Small | التفريغ — الأسرع، للأجهزة الأقدم | ‏610 ميغابايت |

- يُستخرج من أرشيفات Whisper ملفات الأوزان المضغوطة (int8) فقط، لذا تشغل
  مساحة أقل من حجم التنزيل.
- يُفضَّل التنزيل عبر Wi-Fi. يكفي نموذج تفريغ واحد ونموذج بصمة واحد.
- عند اختيار التفريغ السحابي (Groq Whisper) لا يلزم نموذج Whisper، لكنه يُستخدم
  احتياطياً إن نفدت الحصة المجانية أثناء الاجتماع.

## مفاتيح API

تُدخَل المفاتيح من شاشة «الإعدادات» وتُحفظ في المخزن الآمن للنظام
(Android Keystore، ‏iOS Keychain، وتشفير DPAPI لحساب المستخدم على Windows)، ولا تُحفظ في قاعدة
البيانات ولا في الكود.

- **Google Gemini (المحرك الافتراضي للمحضر، مجاني)**: أنشئ مفتاحاً من
  <https://aistudio.google.com/apikey> ووافق على تنبيه الخصوصية في الإعدادات
  (في الفئة المجانية قد تستخدم Google النصوص لتحسين منتجاتها).
- **Groq (محرك مجاني بديل، والتفريغ السحابي المجاني)**: أنشئ مفتاحاً مجانياً من
  <https://console.groq.com/keys>؛ المفتاح نفسه يخدم المحضر والتفريغ السحابي،
  ولكلٍّ منهما تنبيه خصوصية يُقبل قبل أول إرسال. الحدود المجانية منخفضة.
  التسجيل والتفريغ على الجهاز يعملان دون أي مفتاح، لكن المحضر يحتاج مفتاح المحرك
  السحابي المختار (أو محركاً محلياً).
- لا يقدّم إنصاتو أي خدمة مدفوعة. أُزيل محركا Claude وDeepgram في الإصدار 1.2؛
  ومن كان يستخدمهما ينتقل تلقائياً إلى Gemini وإلى التفريغ على الجهاز (أو Groq
  Whisper إن وافق على تنبيهه)، وتُحذف مفاتيحهما المحفوظة.

## الخصوصية باختصار

- التسجيلات والتفريغ والبصمات الصوتية تبقى **على جهازك** (قاعدة بيانات محلية
  ومجلد التطبيق)، ومستثناة من النسخ الاحتياطي السحابي.
- مع التفريغ على الجهاز، لا يُرسَل إلى الإنترنت إلا **نص التفريغ** عند كتابة
  المحضر (إلى Google Gemini أو Groq حسب المحرك المختار).
- مع التفريغ السحابي تُرسَل **مقاطع الصوت** إلى Groq.
- مع محرك «على الجهاز» أو خادم على الجهاز نفسه لا يغادر الجهازَ شيء؛ ملفات
  المتحدثين اختيارية ومحلية وقابلة للحذف.
- في الاجتماع متعدد الأجهزة لا يغادر صوت الأجهزة الإضافية **الشبكة المحلية**:
  يصل مشفّراً إلى جهاز المضيف مباشرةً، ولا يُحفظ على الأجهزة الإضافية.
- لا إعلانات ولا تتبّع ولا تحليلات استخدام.

التفاصيل في [docs/PRIVACY.md](docs/PRIVACY.md).

## تنبيه الموافقة على التسجيل

تسجيل الأشخاص دون علمهم قد يكون مخالفاً للقانون في بلدك أو مكان عملك، والبصمة
الصوتية بيانات حيوية حساسة. **أبلِغ جميع الحاضرين بأن الاجتماع يُسجَّل ويُفرَّغ
ويُحلَّل، واحصل على موافقتهم قبل البدء.** يعرض إنصاتو تذكيراً بذلك قبل أول
تسجيل. أنت المسؤول عن الالتزام بالأنظمة المعمول بها.

## التقنيات المستخدمة

Flutter وDart ·‏ `flutter_riverpod` لإدارة الحالة ·‏ `drift` (SQLite) للتخزين ·‏
`sherpa_onnx` ‏(Silero VAD وWhisper ونماذج البصمة الصوتية، على الجهاز) ·‏ `record`
لالتقاط الصوت ·‏ Gemini API ‏(`gemini-flash-lite-latest`، افتراضي) أو Groq API (مجاني) لكتابة المحضر ·‏ Groq Whisper
(اختياري) ·‏ `pdf` و`printing` و`share_plus` للتصدير ·‏
`flutter_secure_storage` للمفاتيح ·‏ `flutter_foreground_task` و`wakelock_plus`
للتسجيل الطويل ·‏ خطوط Noto Naskh Arabic وNoto Sans (رخصة SIL OFL 1.1، انظر
[assets/fonts/OFL.txt](assets/fonts/OFL.txt)).

## الترخيص

الترخيص: يحدده مالك المستودع.

</div>

---

# Insato — AI meeting minutes

**Insato** (Arabic: إنصاتو, from إنصات "attentive listening") is a Flutter app for **Android, iOS and
Windows**. It records everything the device microphone hears, **in any
language**, transcribes it, identifies speakers **by voice**, and writes
**professional meeting minutes in Modern Standard Arabic** with a free engine: Google Gemini (default) or Groq, or an offline local engine.

## What it does

1. Tap "New meeting" and recording starts; it keeps going with the screen off.
2. Speech segments are detected (silence is skipped) and each one is
   transcribed in its original language — Arabic and its dialects, English,
   French and ~99 others, including code-switching within a sentence.
3. A **voiceprint** is extracted per segment and speakers are labelled
   automatically "متحدث 1", "متحدث 2", … (Speaker 1, Speaker 2) live.
4. Rename any speaker; Insato remembers the voice and recognises that person
   by name in future meetings.
5. On stop, speaker assignment is refined over the whole recording and the
   Arabic minutes are generated: summary, attendees, topics, decisions,
   action items with owners and due dates, open questions.
6. Export the minutes as PDF (embedded Arabic font) or Markdown, or share them.

## Features

- **On-device transcription** (offline) with Whisper via sherpa-onnx.
- **Optional free cloud transcription** with Groq Whisper (`whisper-large-v3`
  or `whisper-large-v3-turbo`), when sending audio to a provider is
  acceptable; if the free quota runs out during a meeting, Insato finishes it
  on the device.
- **Arabic-first (1.2)**: spoken language defaults to Arabic; several
  languages can be selected (first = primary: Whisper's detection is
  restricted to them, and Latin output for Arabic speech is re-decoded), or
  "any language (less accurate)". A **meeting dialect** (Palestinian/Gazan,
  Levantine, Egyptian, Gulf, Iraqi, Yemeni, Sudanese, Libyan, Tunisian,
  Algerian, Moroccan or automatic) steers cloud transcription and is shown in
  the transcript instead of a wrong language label.
- **Free Gemini transcription (most accurate for Arabic)**: a fast on-device
  draft live, replaced batch by batch by Gemini's text, finished after Stop
  before the minutes; "re-transcribe with higher accuracy" for saved
  meetings and an optional dialect-aware post-correction with undo.
- **Voice-based diarization**: online assignment while recording, offline
  agglomerative refinement after stopping.
- **Persistent voice library**: rename, merge, reassign a segment, forget a
  voiceprint.
- **Faithful, official Arabic minutes**: nothing invented; names, numbers and
  terms preserved; every statement attributed; uncertainty marked.
- **Regenerate minutes** after correcting speaker names.
- **Arabic-first RTL UI** (Material 3) with a layout that adapts from phone to
  a large Windows window.
- **Reliable long recordings**: Android foreground service, iOS background
  audio mode, wake lock while recording.

### New in 1.1

- **Choose the minutes engine — every cloud option is free**: Google Gemini
  (default, free tier, `gemini-flash-lite-latest`) or Groq (free plan, the
  largest available Llama / Qwen / gpt-oss model picked automatically, long
  meetings split to fit the free limits), each with a privacy notice accepted
  before the first request and an optional automatic switch between them
  when a daily quota runs out; **fully on-device** with a GGUF model through
  llama.cpp (offline), or a **local server** (Ollama / LM Studio). The same
  engine answers "Ask your meetings".
- **Meeting context**: agenda, expected attendees, notes and meeting-only
  terms before recording (or "skip and start"); the minutes report agenda
  coverage.
- **Custom vocabulary**: canonical spellings sent (the most important ones) to
  cloud transcription and to the minutes engine.
- **Evidence links**: ▶ chips under topics, decisions and action items play
  the recording from that moment and highlight the transcript line.
- **Task tracking**: a tasks screen with filters and editing, status updates
  proposed by the next meeting and applied after your confirmation, and a
  banner of attendees' open tasks when recording starts.
- **Ask your meetings**: chat answered in Arabic with citations that open the
  cited moment.
- **Word export** (RTL Arabic DOCX with the action-items table and a
  signature block) next to PDF and Markdown, through the share sheet (mail).
- **Voice enrollment** ("add a person by voice") and "improve voice".
- **External microphones**: input-device choice, microphone test, the
  "meeting room" far-field profile, Bluetooth warning.
- **Windows system audio**: record Zoom/Teams audio alone or mixed with the
  microphone.
- **Speaker profiles** (opt-in per speaker, off by default): demonstrated
  knowledge, languages, communication style and contributions, every claim
  with evidence and guardrails against sensitive inferences.
- **Codes & jargon**: coded or unintelligible speech (never dropped),
  internal jargon, spoken source code, implied speech and reference numbers,
  as labelled hypotheses with speaker and timestamp.

### New in 1.2

- **Official approved minutes**: generic templates for any institution
  (board, general assembly, committee, administrative/government, simplified
  team meeting) with formal resolution wording, numbering, quorum, majority
  and signature rules.
- **Your own Word template**: upload a .docx with placeholders such as
  `{{meeting_number}}`, `{{resolutions}}`, `{{signatures}}` (a sample
  template is downloadable); its styles, fonts and direction are kept.
- **Entity profile**: name, logo, councils/committees, automatic meeting
  numbers (e.g. 12/1448هـ).
- **Hijri (Umm al-Qura) and Gregorian dates** in the header and all exports.
- **Attendance and quorum**: present / excused / absent / guest, with the
  quorum statement.
- **Vote detection**: each speaker's position per resolution with evidence,
  "consensus without a formal vote", results under the majority rule, and a
  secretary review screen.
- **Approval and signatures**: draft → reviewed → approved locks the
  content and prints its SHA-256; finger/pen signatures on the device;
  version history.
- **Contradiction & consistency checker**: after the minutes are generated
  (and on demand from the «التناقضات» tab) the meeting's decisions and
  action items are compared with approved resolutions, earlier decisions and
  tasks, and with each other: contradicts a resolution, duplicates a task,
  changes an owner or deadline, revisits a closed topic, conflicts within
  the meeting — citing both sides (meeting, number, Hijri and Gregorian
  date, resolution number, evidence) with a severity. Local rules work
  offline; the minutes engine classifies the subtler cases and cannot invent
  references. «تم الإلغاء رسمياً» annotates the earlier resolution on its
  meeting without editing approved minutes. Optional live check while
  recording (off by default).
- **Multi-device recording**: up to four phones or PCs in the room act as
  one microphone. The host shows a QR code and a 12-character code; others
  join by scanning it (Android, iOS), typing it (Windows) or picking the
  meeting from the list of nearby meetings (mDNS). Audio travels encrypted
  over the local Wi-Fi only, no internet needed; clocks are synchronised by
  NTP-style pings and refined by cross-correlating the audio itself to
  under 20 ms; each segment is transcribed from the device nearest the
  talker (best SNR) and "nearest device" helps tell speakers apart. A device
  dropping out does not stop the meeting (the gap is logged); the host sees
  each device's link, battery, network quality and level and can remove it.
  Entries: the devices menu above the meetings list.
- **Import a recording**: turn an existing recording — a phone call (iPhone
  call recording since iOS 18.1, or the Samsung / Xiaomi / Pixel call
  recorder), a voice memo, a Zoom download — into a meeting processed
  exactly like a recorded one: transcription with your chosen ASR engine,
  speaker identification with voiceprints, minutes and every 1.1 / 1.2
  feature. Use «استيراد تسجيل» above the meetings list (all platforms), or
  share the file to Insato from another app (Android "Share" / "Open with";
  iOS "Open in Insato" from the share sheet or Files). Formats: M4A/AAC,
  MP3, WAV, AMR, OGG/Opus, FLAC, 3GP/MP4, CAF (as supported by the device).
  Decoding happens on the device with the OS's own decoders — no paid
  service, no ffmpeg; processing runs in the background with progress and
  cancel, and the meeting carries an «مستورد» badge. Reminder: call
  recording laws vary — inform the participants.

### New in 1.2.1

* **Better speaker separation:** per-model calibrated thresholds, a
  per-recording estimate of the number of speakers (silhouette), short
  neighbouring segments merged before comparison, a stricter live
  new-speaker rule, and a guard against a saved voiceprint that blends
  several voices. Optional "number of speakers" on the context page, a
  multilingual embedding model (3D-Speaker CAM++) in Settings, and
  "check the number of speakers with Gemini" in the meeting menu.
* **Recording type:** formal meeting, team meeting, conversation / social
  evening, lecture, interview, call, podcast / video — each with its own
  output and prompt (minutes; friendly summary, topics and highlights;
  outline and definitions; Q&A; chapters and quotes). Suggested from the
  transcript, editable, regenerated on change; official minutes, tasks and
  consistency checks for meetings only.
* **From a link or a video file:** "من رابط" next to "استيراد تسجيل":
  direct media URLs and public Google Drive / Dropbox / OneDrive links are
  downloaded and imported; public YouTube videos are transcribed by Gemini
  (never downloaded). The import accepts video files (audio track only);
  Android accepts links shared to the app.

### Meeting bot (Windows)

Paste a Google Meet, Microsoft Teams, Zoom or Webex link (or a Zoom meeting
ID and passcode): Insato's bot joins under a clear name, waits to be
admitted, records only the meeting's audio, writes the minutes as usual and
leaves when the meeting ends. Free, no server: it runs from the Windows app
through Microsoft Edge. Joins can be scheduled while the app is open. See
`docs/ARCHITECTURE.md` and `docs/SETUP.md` (verification status).
- **Phone-call mode**: transcribe a regular cellular call live (the remote
  side needs no internet) while a remote group gathers around one phone on
  speaker. On Windows through Microsoft Phone Link (preferred): the remote
  side is captured from system audio and you from the microphone as two
  separate channels, so every segment is attributed to the remote or local
  side and speakers are told apart within each side; speaker echo picked up
  by the microphone is suppressed (headphones recommended). Or on any
  device: the call runs on speaker on one phone and Insato records on
  another. The "telephone audio" profile tunes the VAD for narrowband
  speech, band-limits remote segments to 300–3400 Hz, relaxes voiceprint
  matching between microphone and telephone line, and lets you fix the call
  language. Step-by-step Phone Link pairing guide for Android and iPhone, a
  level check of both sides before recording, and a legal reminder to inform
  every party. The minutes note that part of the meeting was a phone call
  with a remote group. Entry: the phone button above the meetings list.
- **Meeting packages (no internet, no mobile network)**: a remote group
  records its part of the meeting offline on its own Insato device; "تصدير
  حزمة الاجتماع" (meeting menu) writes one `.insato` file to move by any
  means — USB cable, Bluetooth / Nearby Share / AirDrop, SD card, or e-mail
  once a connection appears. It holds a manifest, the timed transcript and
  speakers, optionally the recording and minutes; every entry is listed with
  its SHA-256 (corruption / tampering is detected) and the file can be
  password-encrypted (AES-256-GCM, PBKDF2 key). **Voiceprints are included
  only when the user opts in on export.** On the main device, "استيراد حزمة
  اجتماع" (meetings list) — or opening the file with Insato on Android /
  iOS — creates a new meeting or merges it into an existing one: the wall
  clocks give a first offset, refined by cross-correlating the two
  recordings when they overlap; segments are ordered by aligned time and
  tagged with the source device; what both devices heard is kept once
  (better-SNR text). A preview shows device, duration, overlap and offset;
  the merge can be undone from the meeting menu; minutes can be regenerated.

- **Live Insato call**: an internet voice call between two Insato devices
  (phone↔phone, phone↔PC) with real-time transcription of both sides and of
  the people around each device: each device transcribes its own microphone
  locally in short segments (≤ 7 s) and sends text + speaker labels over a
  WebRTC data channel, so both screens show one time-ordered transcript
  within 1–3 s; afterwards each device saves the meeting and writes the
  minutes with the selected engine. One side starts the call (12-character
  code + QR); the other joins by typing or scanning it — no auto-answer, no
  hidden mode. Audio is DTLS-SRTP peer-to-peer (or through an optional TURN
  server); setup goes through a tiny free signaling relay you deploy
  yourself (`tools/signaling_server.dart`, or the Cloudflare Worker in
  `tools/signaling/`) that only sees messages sealed and authenticated with
  a key derived from the code, and both screens show the same safety code.
  A «يتم البث والتفريغ» indicator with one-tap stop stays on screen
  (ongoing notification on Android); the call log keeps both device names
  and start/stop. Entry: the call button above the meetings list; settings
  under Settings → live call.

## Web & mobile browser version

Insato also runs in a phone or desktop browser, no install needed:
**https://abdulrahmanahmedelabed-prog.github.io/insato/app/** (the landing
page stays at `/insato/`). It is mobile-first (Android Chrome, iPhone
Safari) with the phone layout: bottom navigation bar, single column.

**Install to the home screen:** Android — the «تثبيت» button of the banner
at the top (or Chrome menu → Install app); iPhone — Safari Share → Add to
Home Screen. After the first visit the UI opens offline (transcription and
minutes always need the internet: they are cloud engines).

**Works in the browser:**
- Recording from the phone / computer microphone (HTTPS + microphone
  permission), on-device voice activity detection (Silero VAD in
  WebAssembly) and transcription with the free **Gemini** or **Groq
  Whisper** engines, then full minutes.
- **Importing an audio or video file** (MP3, M4A, WAV, OGG, WebM, MP4, …):
  decoded by the browser itself (Web Audio), then transcribed by Gemini in
  **one fast request with speaker labels** (up to 15 minutes; longer files
  use the regular path without speaker separation).
- **From a link:** public YouTube links (Gemini transcribes them directly),
  and direct file links when the site allows cross-origin downloads (CORS).
- Official minutes, tasks, codes, contradictions, Ask, export to Word / PDF /
  Markdown (downloaded by the browser), printing, meeting packages, live
  call.
- All data stays in this site's browser storage (SQLite in WebAssembly via
  drift; recordings in IndexedDB).

**Not available in the browser, and why:**
- On-device transcription (Whisper): models of hundreds of MB would freeze
  the page.
- Voiceprints / recognising people across meetings: sherpa-onnx's
  WebAssembly build has no speaker-embedding API yet; imports rely on
  Gemini's speaker labels.
- Windows system audio, the meeting bot, Phone Link, multi-device hosting on
  the LAN (a web page cannot open a server socket) and the on-device GGUF
  minutes engine.

**Mobile caveats:** browsers stop the microphone when the screen locks or
you switch apps (Safari on iPhone in particular); Insato requests a screen
wake lock while recording and shows a warning. Mobile browsers may evict
site data under storage pressure; Insato asks for persistent storage, but
export important meetings.

## Architecture summary

```
microphone (PCM16, 16 kHz, mono)
  → Silero VAD speech segmenter
  → worker isolate: ASR (on-device Whisper or Groq Whisper) + speaker embedding
  → speaker tracker (online matching against stored voiceprints)
  → database (SQLite via drift) + live UI
  → on stop: re-clustering → minutes engine (Gemini / Groq / local) → minutes → PDF / Markdown / share
```

In a multi-device meeting the guests' audio (encrypted WebSocket on the LAN)
is aligned and fused with the host microphone before the VAD, and each
segment is transcribed from the clearest device.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the full design.

## Building

Requires Flutter 3.50.0 (stable). Full developer guide:
[docs/SETUP.md](docs/SETUP.md).

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # drift codegen
flutter test
```

| Platform | Requirements | Build command |
|---|---|---|
| Android | JDK 17, Android SDK 36; runs on Android 7.0+ (API 24) | `flutter build apk --release --split-per-abi` |
| iOS | macOS with a recent Xcode; runs on iOS 16.4+ (llama.cpp floor for the on-device engine) | `flutter build ios --release` |
| Windows | Visual Studio 2022 with "Desktop development with C++"; Windows 10 1903+ | `flutter build windows --release` |

Release artifacts are built by GitHub Actions when a `vX.Y.Z` tag is pushed
(see "Releasing" in docs/SETUP.md).

## First run: model download

AI models are not bundled, to keep the app small. On first run Insato
downloads them once from the official sherpa-onnx GitHub releases (choose
models on the "Models" screen):

| Model | Purpose | Approx. download |
|---|---|---|
| Silero VAD | Speech detection (always required) | 2 MB |
| WeSpeaker ResNet34 | Voiceprints (recommended) | 27 MB |
| 3D-Speaker ERes2Net | Voiceprints (alternative) | 38 MB |
| Whisper Turbo | Transcription — most accurate (recommended) | 1000 MB |
| Whisper Medium | Transcription — balanced | 1800 MB |
| Whisper Small | Transcription — fastest, older devices | 610 MB |

- Only the int8 weights are extracted from the Whisper archives, so the
  on-disk size is smaller than the download.
- Wi-Fi is recommended. One transcription model and one voiceprint model are
  enough.
- With cloud transcription (Groq Whisper) no Whisper model is needed, but an
  installed one takes over if the free quota runs out during a meeting.

## API keys

Keys are entered in Settings and stored in the OS secure store (Android
Keystore, iOS Keychain, Windows DPAPI encryption bound to your Windows
user account) — never in the database
or in source code.

- **Google Gemini (default minutes engine, free)**: create a key at
  <https://aistudio.google.com/apikey> and accept the privacy notice in
  Settings (on the free tier Google may use the text to improve its products).
- **Groq (alternative free minutes engine, and free cloud transcription)**:
  create a free key at <https://console.groq.com/keys>; the same key serves
  minutes and transcription, each with its own privacy notice accepted before
  the first request. Free limits are low.
  Recording and on-device transcription work without any key; minutes need
  the key of the selected cloud engine (or a local engine).
- Insato offers no paid service. The Claude and Deepgram engines were removed
  in 1.2; their users are moved to Gemini and to on-device transcription (or
  Groq Whisper if its notice was accepted), and their stored keys are
  deleted.

## Privacy summary

- Recordings, transcripts and voiceprints stay **on your device** (local
  database and app folder) and are excluded from cloud backups.
- With on-device transcription, only the **transcript text** leaves the
  device, sent to Google Gemini or Groq (the selected engine) when
  minutes are generated.
- With cloud transcription, **audio segments** are sent to Groq.
- With the on-device engine (or a server on the same machine) nothing leaves
  the device; speaker profiles are opt-in, local and deletable.
- In a multi-device meeting the extra devices' audio never leaves the
  **local network**: it goes encrypted straight to the host and is not
  stored on the extra devices.
- No ads, no tracking, no usage analytics.

Details: [docs/PRIVACY.md](docs/PRIVACY.md).

## Recording consent

Recording people without their knowledge may be illegal where you live or
work, and voiceprints are sensitive biometric data. **Tell everyone present
that the meeting is being recorded, transcribed and analysed, and obtain
their consent before you start.** Insato shows a reminder before the first
recording. You are responsible for complying with applicable law.

## Tech stack

Flutter / Dart · `flutter_riverpod` (state) · `drift` (SQLite) ·
`sherpa_onnx` (Silero VAD, Whisper, speaker-embedding models, on device) ·
`record` (audio capture) · Gemini API (`gemini-flash-lite-latest`, default) or Groq API (free) for minutes ·
Groq Whisper (optional) · `pdf`, `printing`, `share_plus` (export) ·
`flutter_secure_storage` (API keys) · `flutter_foreground_task`,
`wakelock_plus` (long recordings) · Noto Naskh Arabic and Noto Sans fonts
(SIL OFL 1.1, see [assets/fonts/OFL.txt](assets/fonts/OFL.txt)).

## License

License: to be decided by the repository owner (الترخيص: يحدده مالك المستودع).
