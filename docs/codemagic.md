# بناء تطبيقات Apple على Codemagic

الملف `codemagic.yaml` في جذر المشروع يبني نسختين **غير موقّعتين** (نفس خطوات GitHub السابقة):

| اسم البناء | الناتج |
|---|---|
| `ios-unsigned` | `FzyTV-iOS.ipa` (آيفون + آيباد) |
| `tvos-unsigned` | `FzyTvOS.ipa` (Apple TV) |

البناء **يدوي فقط** (لا يبدأ تلقائياً عند الرفع) لتوفير الدقائق المجانية. أقصى مدة للبناء 60 دقيقة.

## خطوات الإعداد (مرة واحدة)

1. ادخل إلى https://codemagic.io وسجّل الدخول.
2. حساب GitHub موقوف، لذلك ارفع المستودع إلى مكان آخر يصل إليه Codemagic: **GitLab** أو **Bitbucket**، أو أي رابط Git عادي.
3. في Codemagic اضغط **Add application**، ثم اختر مزوّد المستودع (أو **Other** والصق رابط Git)، ثم اختر مستودع FzyTV.
4. عند سؤالك عن نوع المشروع اختر **Other** (وليس Flutter)، لأن الإعدادات في الملف `codemagic.yaml`.
5. تأكد أن الفرع `main` يحتوي على الملف `codemagic.yaml`.

## تشغيل بناء

1. افتح التطبيق في Codemagic واضغط **Start new build**.
2. اختر الفرع `main`.
3. اختر سير العمل: `ios-unsigned` أو `tvos-unsigned`.
4. (اختياري) لتغيير الرقم الذي يظهر في التطبيق: افتح **Environment variables** في نافذة البدء وأضف `APP_VERSION` بقيمة مثل `1.4-beta1`. الافتراضي `1.4-dev`. رقم البناء الداخلي يأتي من رقم بناء Codemagic.
5. اضغط **Start new build**.
6. بعد النجاح حمّل ملف `.ipa` من قسم **Artifacts** في صفحة البناء. ستجد بجانبه ملف السجل (`build-ios.log` أو `build-tv.log`) لمعرفة سبب أي فشل.

## ملاحظات

- الملفات غير موقّعة: تُثبّت بأدوات مثل Sideloadly أو AltStore كما كان سابقاً.
- النشر الموقّع على App Store وTestFlight موجود كقسم معطّل (تعليق) في آخر `codemagic.yaml`. يحتاج حساب Apple Developer مدفوعاً ومفتاح App Store Connect API يُضاف في Codemagic من **Team settings > Integrations > Developer Portal**. لا يوضع أي مفتاح أو شهادة داخل الملف.
