#pragma once

#include <QFont>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QQmlComponent>
#include <QQuickWindow>
#include <QScopedPointer>

namespace Kos::App {

inline void initializePlasmaTheme(QQmlEngine &engine)
{
    QQmlComponent component(&engine);
    component.setData(R"(
        import QtQuick
        import org.kde.kirigami as Kirigami

        Item { readonly property color themeTextColor: Kirigami.Theme.textColor }
    )", QUrl());
    if (!component.isReady())
        return;

    const QScopedPointer<QObject> item(component.create());
    if (item)
        (void)item->property("themeTextColor");
}

// Prefer the native faces when installed, with explicit Latin/CJK fallbacks.
// Keep this opt-in: application typography must not change the desktop font.
inline void applyDesktopTypography(QGuiApplication &application, QQmlEngine &engine)
{
    const QStringList available = QFontDatabase::families();
    QStringList families;
    for (const QString &candidate : {QStringLiteral("SF Pro Text"),
             QStringLiteral("SF Pro"), QStringLiteral("Inter"),
             QStringLiteral("PingFang SC"), QStringLiteral("Noto Sans CJK SC"),
             QStringLiteral("Source Han Sans CN")}) {
        if (available.contains(candidate, Qt::CaseInsensitive))
            families.append(candidate);
    }
    QFont font = application.font();
    if (!families.isEmpty())
        font.setFamilies(families);
    font.setPixelSize(13);
    font.setWeight(QFont::Normal);
    application.setFont(font);

    initializePlasmaTheme(engine);
    // Rasterize small Settings labels natively and let TextPixelSnap place
    // them on the device grid. At fractional ratios Qt's native glyph cache
    // uses a scaled transform, so FreeType disables hinting; this deliberately
    // overrides Plasma's fractional-scale QtTextRendering choice because the
    // snap removes the fractional sampling blur. See AppearanceArchitecture.
    QQuickWindow::setTextRenderType(QQuickWindow::NativeTextRendering);
}

} // namespace Kos::App
