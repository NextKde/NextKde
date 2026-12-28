<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/nextkde-logo-dark.svg">
    <img src="docs/images/nextkde-logo.svg" width="80" height="80" alt="شعار NextKDE">
  </picture>
</p>

<h1 align="center">NextKDE</h1>

<p align="center"><strong>سطح مكتب Quickshell لبيئة KDE Plasma.</strong><br>
زجاج سائل، وشريط إرساء عائم، ومساحة عمل يمكنك تخصيصها كما تشاء.</p>

<p align="center">
  <a href="#البدء">البدء</a> ·
  <a href="#سطح-المكتب">استكشاف</a> ·
  <a href="docs/Development.md">التطوير</a>
</p>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="README.es.md">Español</a> ·
  <strong>العربية</strong>
</p>

<p align="center"><code>Plasma 6 / Wayland</code> &nbsp; <code>Quickshell 0.3.x</code> &nbsp; <code>Qt 6</code></p>

![سطح مكتب NextKDE يظهر شريطًا علويًا وشريط إرساء عائمًا وودجات لاستخدام التطبيقات والتذكيرات والطقس والتقويم](docs/images/desktop.webp)

<p align="center"><sub>سطح مكتب NextKDE · ودجات سطح المكتب · شريط الإرساء العائم</sub></p>

تمتد تجربة سطح مكتب NextKDE إلى مجموعة متنامية من التطبيقات المصاحبة:
تتوفر تطبيقات التقويم (شاملًا المهام) والطقس والآلة الحاسبة كتطبيقات اختيارية،
بينما يضيف [KMusic](https://github.com/NextKde/NkMusic) تشغيل الموسيقى إلى التجربة.
كما يُخطَّط مستقبلًا لإضافة تطبيقَي البريد ومدير الملفات.

![مجموعة تطبيقات NextKDE: التقويم وKMusic والطقس داخل إطارات أجهزة لوحية نحيفة](docs/images/apps-showcase.webp)

---

## سطح المكتب

تجمع واجهة **KOS Desktop Shell** في NextKDE بين الشريط العلوي وشريط الإرساء ومُطلِق التطبيقات
والبحث والإشعارات والإعدادات على بيئة KDE Plasma 6 Wayland، وتعمل بالتكامل مع
KWin وNetworkManager وPipeWire وBlueZ وsystemd.

| مساحة عمل بنظرة واحدة | سطح مكتب نابض بالحركة | المظهر الذي تختاره |
| :--- | :--- | :--- |
| الساعة، والطقس، والتقويم، ومقاييس النظام، واستخدام التطبيقات، وودجات الوسائط. | شريط إرساء عائم، ومعاينات للنوافذ، وبحث في التطبيقات، ومُطلِق بملء الشاشة. | زجاج سائل، وخامات ذات إضاءة ناعمة ومُثلَّجة، أو واجهة Material Design بدرجات لونية هادئة. |

- **الشريط العلوي وقائمة النظام** — قوائم التطبيقات، وحالة النظام، وقائمة شعار NextKDE للوصول إلى الإعدادات وإجراءات الجلسة.
- **مركز التحكم** — Wi-Fi وBluetooth ومستوى الصوت والسطوع ولقطات الشاشة ووضع عدم الإزعاج.
- **ملفات سطح المكتب** — الفتح، وإعادة التسمية، والنسخ، والنقل، والحذف، واختيار التطبيق.
- **الإعدادات والحركة** — تخصيص الشريط العلوي وشريط الإرساء ومُطلِق التطبيقات والاختصارات وإطار النوافذ والحركات.

تتوفر تطبيقات التقويم (شاملًا المهام) والآلة الحاسبة والطقس كـ[تطبيقات مستقلة اختيارية](apps/README.md).
يستخدم الأمر `./tools/kosctl install apps` حزم Flatpak المنشورة في إصدارات GitHub Releases.
يضيف تكامل الفهرس قوائم تطبيقات موقَّعة وقابلة للتحديث، ومصادر من جهات خارجية، وإشعارات تحديث تلقائية؛
ويُشترط توفر تجزئة SHA-256 للحزمة بينما تبقى توقيعات المطوّرين اختيارية.
يتطلب ذلك عميلًا متوافقًا وإصدارًا فعليًا للتطبيق.
راجع [دليل الفهرس الموقَّع](docs/app-store/SignedCatalog.md)
و[إرشادات إرسال تطبيق وبيئة تشغيل Qt](https://github.com/NextKde/appCatalog).
تتطلب عمليات البناء القديمة من الشيفرة المصدرية تمرير `--backend=source` صراحةً، كما يتطلب
ListenFree تنفيذ `./tools/kosctl install apps --with-listenfree`.

## البدء

استخدم جلسة **KDE Plasma 6 Wayland** مع **KWin 6.6+** و**Quickshell 0.3.x** و**Qt 6.6+**.
يقوم التثبيت ببناء خدمة المنصة، والإعدادات، وتأثيرات KWin، وتزيين النوافذ.

تدعم إعدادات الخطوط المدمجة إصدارات Plasma **6.6–6.8**؛ راجع
[تغطية الإصدارات وحدود التحقق](docs/AppearanceArchitecture.md#font-backend-compatibility).

### 1. تجهيز المتطلبات

يتطلب اختيار الشيفرة المصدرية أيضًا **Git** و**Python 3.9+**.
اتبع الدليل الخاص بتوزيعتك قبل تشغيل أوامر التثبيت:

| التوزيعة | دليل التثبيت |
| :--- | :--- |
| Arch Linux | [المتطلبات والإعداد](docs/GettingStarted.md#1-install-requirements) |
| Debian 13 | [المثبّت والإعداد اليدوي](docs/GettingStarted.md#debian-13-trixie) |
| Ubuntu 26.04 | [الحزم والإعداد](docs/GettingStarted.md#ubuntu-2604-resolute) |
| Fedora 44 | [الحزم والإعداد](docs/GettingStarted.md#fedora-44-community-contributed) |
| Fedora 45 | [مستودع Quickshell COPR والحزم والإعداد](docs/GettingStarted.md#fedora-45-community-contributed) |
| openSUSE Tumbleweed | [حزم zypper والإعداد](docs/GettingStarted.md#opensuse-tumbleweed-community-contributed) |
| NixOS | [البدء السريع عبر Flake](docs/nixos-quickstart.md) |

### 2. اختيار إصدار والتثبيت

لمستخدمي NixOS، اتبع دليل Flake أعلاه. وبالنسبة لبقية التوزيعات، بعد تجهيز المتطلبات:

```sh
git clone --depth 1 https://github.com/SuceV587/NextKde.git
cd NextKde
./tools/kosctl update &&
./tools/kosctl doctor &&
./tools/kosctl install &&
./tools/kosctl start
```

يقوم `update` باختيار الشيفرة المصدرية، ويفحص `doctor` المتطلبات، وينشر `install` سطح المكتب،
ويشغّل `start` خدماته أو يعيد تشغيلها. اختيار الشيفرة المصدرية وحده لا يثبّت سطح المكتب ولا يعيد تشغيله.

### اختيار الإصدار

بشكل افتراضي، يختار `update` [أحدث إصدار رسمي](https://github.com/SuceV587/NextKde/releases/latest)
ويتوقف إذا لم يتوفر أي إصدار. لا تتم صيانة سوى أحدث إصدار رسمي؛ راجع [سياسة الإصدارات](docs/Releasing.md).

لتجربة فرع التطوير، استخدم `./tools/kosctl update main`
(أو `--version main` مع مثبّت Debian). يعرض `./tools/kosctl version` الملفات المثبّتة والشيفرة المصدرية كلًّا على حدة.

اقرأ [دليل التثبيت](docs/GettingStarted.md) لمعرفة تفاصيل استبدال سطح المكتب،
وإعداد شاشة القفل الاختيارية، وملاحظات أول تسجيل دخول، والتحديث، وإزالة التثبيت.

<details>
<summary><strong>الأوامر اليومية</strong></summary>

التحديث والتطبيق:

```sh
./tools/kosctl update &&
./tools/kosctl install &&
./tools/kosctl start
```

فحص الخدمات:

```sh
systemctl --user status kos-platform.service kos-data.service kos-shell.service
```

إزالة التثبيت:

```sh
./tools/kosctl uninstall
```

تُحمَّل الملفات التنفيذية المحدَّثة لتأثيرات KWin بعد تسجيل الخروج ثم الدخول مجددًا أو إعادة تشغيل الجهاز.
راجع [دليل الاستخدام اليومي](docs/GettingStarted.md#daily-use) لمزيد من التفاصيل.

</details>

اقرأ [فهرس التوثيق](docs/README.md) للاطلاع على الأدلة المعتمدة ومراجع المساهمين بالذكاء الاصطناعي.

## تحت السطح

```text
Quickshell Shell ──► kos-platform ──────► KWin / network / audio / Bluetooth
                 └─► kos-data-service ─► metrics / desktop data / weather
```

| استكشف المشروع | الدليل |
| :--- | :--- |
| كيف تترابط المكونات | [معمارية المشروع](docs/ProjectArchitecture.md) |
| الزجاج والألوان والمظهر | [معمارية المظهر](docs/AppearanceArchitecture.md) |
| سلوك شريط الإرساء وإعداداته | [معمارية شريط الإرساء](docs/DockArchitecture.md) |
| ترتيب أيقونات سطح المكتب | [أيقونات سطح المكتب](docs/DesktopIcons.md) |
| الخلفيات المكانية | [محرّك العمق](docs/DepthEngine.md) |
| جلسات المصدر والبناء والتصحيح | [دليل التطوير](docs/Development.md) |
| بناء ودجات سطح مكتب وشريط إرساء خارجية | [حزمة Widget SDK (zh-CN)](docs/plugins/WidgetSDK.zh-CN.md) · [حزمة Dock Widget SDK (zh-CN)](docs/plugins/DockWidgetSDK.zh-CN.md) |
| التعديلات وطلبات السحب | [المساهمة](CONTRIBUTING.md) |

تشمل الخطوات القادمة تخطيطات مستقلة لكل شاشة، وتناسق الودجات عبر الشاشات المتعددة،
وتوسيع الإعدادات والتطبيقات، وتحسين التنقل بلوحة المفاتيح وإمكانية الوصول.

---

## المساهمون

شكرًا لكل من يساهم في NextKDE!

<a href="https://github.com/NextKde/NextKde/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=NextKde/NextKde&amp;max=1000" alt="صور المساهمين في NextKDE" />
</a>

تم الإنشاء تلقائيًا من مساهمات GitHub باستخدام [contrib.rocks](https://contrib.rocks).

## الترخيص

راجع [LICENSE](LICENSE) للاطلاع على ترخيص المشروع.
