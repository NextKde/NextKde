import QtQuick
import QtQuick.Layouts

// Secondary page opened from Theme → Themes & icon packs, mirroring the Fonts
// sub-page. It hosts the installed KDE theme catalog; the catalog itself stays
// in CustomThemeSection so the page contract tests can keep instantiating it
// without the window.
ColumnLayout {
    id: page

    required property var colors
    property bool materialForm: false
    property var bridge: null

    Layout.fillWidth: true
    spacing: 12

    CustomThemeSection {
        colors: page.colors
        materialForm: page.materialForm
        bridge: page.bridge
    }
}
