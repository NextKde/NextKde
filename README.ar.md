<div dir="rtl">

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/nextkde-logo-dark.svg">
    <img src="docs/images/nextkde-logo.svg" width="80" height="80" alt="شعار NextKDE">
  </picture>
</p>

<h1 align="center">NextKDE</h1>

<p align="center"><strong>سطح مكتب مبني على Quickshell لبيئة KDE Plasma.</strong><br>
زجاج سائل، وشريط إرساء عائم، ومساحة عمل تشكّلها على ذوقك.</p>

<p align="center">
  <a href="#ابدأ-الآن">ابدأ الآن</a> ·
  <a href="#سطح-المكتب">استكشف</a> ·
  <a href="docs/Development.md">التطوير</a>
</p>

<p align="center" dir="ltr">
  <a href="README.md">English</a> ·
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="README.es.md">Español</a> ·
  <strong>العربية</strong>
</p>

<p align="center" dir="ltr"><code>Plasma 6 / Wayland</code> &nbsp; <code>Quickshell 0.3.x</code> &nbsp; <code>Qt 6</code></p>

![سطح مكتب NextKDE مع الشريط العلوي وشريط الإرساء العائم وأدوات استخدام التطبيقات والتذكيرات والطقس والتقويم](docs/images/desktop.webp)

<p align="center"><sub>سطح مكتب NextKDE · أدوات سطح المكتب · شريط الإرساء العائم</sub></p>

تمتد تجربة سطح المكتب في NextKDE إلى مجموعة متنامية من التطبيقات المرافقة:
فالتقويم (بما فيه المهام) والطقس والآلة الحاسبة متاحة كتطبيقات اختيارية، بينما
يضيف [KMusic](https://github.com/NextKde/NkMusic) تجربة الموسيقى.

![حزمة تطبيقات NextKDE: التقويم وKMusic والطقس داخل إطارات لوحية نحيفة](docs/images/apps-showcase.webp)

---

## سطح المكتب

تجمع واجهة **KOS Desktop Shell** في NextKDE بين الشريط العلوي وشريط الإرساء
ومشغّل التطبيقات والبحث والإشعارات والإعدادات على KDE Plasma 6 Wayland، وتعمل
مع KWin وNetworkManager وPipeWire وBlueZ وsystemd.

| مساحة عمل بنظرة واحدة | سطح مكتب نابض بالحركة | المظهر الذي تختاره |
| --- | --- | --- |
| الساعة والطقس والتقويم ومقاييس النظام واستخدام التطبيقات وأدوات الوسائط. | شريط إرساء عائم، ومعاينات للنوافذ، وبحث عن التطبيقات، ومشغّل بملء الشاشة. | زجاج سائل، أو خامات الإضاءة الناعمة والزجاج المصنفر، أو واجهة Material Design بألوان متدرجة. |

- **الشريط العلوي وقائمة النظام** — قوائم التطبيقات، وحالة النظام، وقائمة شعار NextKDE للوصول إلى الإعدادات وإجراءات الجلسة.
- **مركز التحكم** — Wi-Fi وBluetooth ومستوى الصوت والسطوع ولقطات الشاشة ووضع «عدم الإزعاج».
- **ملفات سطح المكتب** — فتح الملفات وإعادة تسميتها ونسخها ونقلها وحذفها واختيار التطبيق المناسب لها.
- **الإعدادات والحركة** — تخصيص الشريط العلوي وشريط الإرساء والمشغّل والاختصارات وزخرفة النوافذ والرسوم المتحركة.

التقويم (بما فيه المهام) والآلة الحاسبة والطقس متاحة بوصفها
[تطبيقات مستقلة اختيارية](apps/README.md). يستخدم الأمر
`./tools/kosctl install apps` حزم Flatpak المنشورة في GitHub Releases. يدعم
الفهرس الرسمي الموقّع تطبيقات من أطراف ثالثة وإشعارات التحديث التلقائية.
التحقق من SHA-256 للحزم إلزامي، ويلزم أيضًا توقيع المطوّر عند تحديد `publisher`. ويتطلب توفّر التطبيقات عميلًا متوافقًا وإصدارًا منشورًا فعليًا للتطبيق.
راجع [دليل الفهرس الموقّع](docs/app-store/SignedCatalog.md) و
[إرشادات إرسال التطبيقات وبيئة تشغيل Qt](https://github.com/NextKde/appCatalog).
يتطلب البناء من المصدر بالطريقة القديمة تحديد `--backend=source` صراحةً،
ويتطلب تثبيت ListenFree الأمر
`./tools/kosctl install apps --with-listenfree`.

## ابدأ الآن

استخدم جلسة **KDE Plasma 6 Wayland** مع **KWin 6.6+** و**Quickshell 0.3.x**
و**Qt 6.6+**. تبني عملية التثبيت خدمة المنصة وتطبيق الإعدادات وتأثيرات KWin
وزخرفة النوافذ.

تدعم إعدادات الخطوط المدمجة إصدارات Plasma من **6.6 إلى 6.8**؛ راجع
[الإصدارات المشمولة وحدود التحقق](docs/AppearanceArchitecture.md#font-backend-compatibility).

### 1. جهّز المتطلبات

يتطلب اختيار الشيفرة المصدرية أيضًا **Git** و**Python 3.9+**. اتبع دليل توزيعتك
قبل تنفيذ أوامر التثبيت:

| التوزيعة | دليل التثبيت |
| --- | --- |
| Arch Linux | [المتطلبات والإعداد](docs/GettingStarted.md#1-install-requirements) |
| Debian 13 | [المثبّت والإعداد اليدوي](docs/GettingStarted.md#debian-13-trixie) |
| Ubuntu 26.04 | [الحزم والإعداد](docs/GettingStarted.md#ubuntu-2604-resolute) |
| Fedora 44 | [الحزم والإعداد](docs/GettingStarted.md#fedora-44-community-contributed) |
| Fedora 45 | [مستودع COPR لـ Quickshell والحزم والإعداد](docs/GettingStarted.md#fedora-45-community-contributed) |
| openSUSE Tumbleweed | [حزم zypper والإعداد](docs/GettingStarted.md#opensuse-tumbleweed-community-contributed) |
| NixOS | [البدء السريع باستخدام Flake](docs/nixos-quickstart.md) |

### 2. اختر إصدارًا وثبّته

على NixOS، اتبع دليل Flake أعلاه. أما في التوزيعات الأخرى، فثبّت المتطلبات أولًا. نظرًا إلى حجم سجل المستودع، نوصي باستنساخ سطحي (`--depth 1`) لتنزيل الشفرة المصدرية كاملة لآخر تعديل فقط.

<div dir="ltr">

```sh
git clone --depth 1 https://github.com/NextKde/NextKde.git
cd NextKde
./tools/kosctl update &&
./tools/kosctl doctor &&
./tools/kosctl install &&
./tools/kosctl start
```

</div>

يختار `update` الشيفرة المصدرية، ويفحص `doctor` المتطلبات، وينشر `install` سطح
المكتب، ويشغّل `start` خدماته أو يعيد تشغيلها. اختيار المصدر وحده لا يثبّت سطح
المكتب ولا يعيد تشغيله.

### اختيار الإصدار

افتراضيًا، يختار `update`
[أحدث إصدار رسمي](https://github.com/NextKde/NextKde/releases/latest)، ويتوقف
إن لم يجد إصدارًا متاحًا. لا يُصان سوى أحدث إصدار رسمي؛ راجع
[سياسة الإصدارات](docs/Releasing.md).

لتجربة فرع التطوير، استخدم `./tools/kosctl update main`
(أو `--version main` مع مثبّت Debian). ويعرض `./tools/kosctl version` إصدار
الملفات المثبّتة وإصدار المصدر كلًّا على حدة.

اقرأ [دليل التثبيت](docs/GettingStarted.md) لمعرفة كيفية تولّي NextKDE إدارة سطح
المكتب، والإعداد الاختياري لشاشة القفل، وملاحظات أول تسجيل دخول، والتحديث، وإلغاء
التثبيت.

<details>
<summary><strong>أوامر الاستخدام اليومي</strong></summary>

التحديث والتطبيق:

<div dir="ltr">

```sh
./tools/kosctl update &&
./tools/kosctl install &&
./tools/kosctl start
```

</div>

فحص الخدمات:

<div dir="ltr">

```sh
systemctl --user status kos-platform.service kos-data.service kos-shell.service
```

</div>

إلغاء التثبيت:

<div dir="ltr">

```sh
./tools/kosctl uninstall
```

</div>

تُحمَّل الملفات الثنائية المحدَّثة لتأثيرات KWin بعد تسجيل الخروج ثم الدخول من
جديد، أو بعد إعادة التشغيل. راجع
[دليل الاستخدام اليومي](docs/GettingStarted.md#daily-use) للتفاصيل.

</details>

اطّلع على [فهرس التوثيق](docs/README.md) للأدلة المعتمدة ومراجع المساهمين من
وكلاء الذكاء الاصطناعي.

## تحت الغطاء

<div dir="ltr">

```text
Quickshell Shell ──► kos-platform ──────► KWin / network / audio / Bluetooth
                 └─► kos-data-service ─► metrics / desktop data / weather
```

</div>

| استكشف المشروع | الدليل |
| --- | --- |
| كيف تترابط المكوّنات | [بنية المشروع](docs/ProjectArchitecture.md) |
| الزجاج والألوان والمظهر | [بنية المظهر](docs/AppearanceArchitecture.md) |
| سلوك شريط الإرساء وإعداداته | [بنية شريط الإرساء](docs/DockArchitecture.md) |
| ترتيب أيقونات سطح المكتب | [أيقونات سطح المكتب](docs/DesktopIcons.md) |
| الخلفيات المجسّمة | [محرّك العمق](docs/DepthEngine.md) |
| جلسات المصدر والبناء وتتبّع الأخطاء | [دليل التطوير](docs/Development.md) |
| بناء أدوات خارجية لسطح المكتب وشريط الإرساء | [حزمة تطوير الأدوات (بالصينية)](docs/plugins/WidgetSDK.zh-CN.md) · [حزمة تطوير أدوات شريط الإرساء (بالصينية)](docs/plugins/DockWidgetSDK.zh-CN.md) |
| التغييرات وطلبات الدمج | [المساهمة](CONTRIBUTING.md) |

تشمل الخطوات القادمة تخطيطات مستقلة لكل شاشة، وأدوات متسقة عبر الشاشات،
وتوسيع الإعدادات والتطبيقات، وتحسين التنقل بلوحة المفاتيح وإمكانية الوصول.

---

## المساهمون

شكرًا لكل من يساهم في NextKDE!

<a href="https://github.com/NextKde/NextKde/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=NextKde/NextKde&amp;max=1000" alt="صور المساهمين في NextKDE" />
</a>

تُنشأ هذه القائمة تلقائيًا من مساهمات GitHub بواسطة [contrib.rocks](https://contrib.rocks).

## الترخيص

راجع ملف [LICENSE](LICENSE) للاطلاع على ترخيص المشروع.

</div>
