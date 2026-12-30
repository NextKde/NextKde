import QtQuick
import "../../../pages" as Settings
import "../../../../../shared/qml/i18n"

Rectangle {
    width: 860
    height: 664
    color: "#f4f5f6"
    Component.onCompleted: I18n.language = "zh-CN"

    Settings.ServicesSettingsPage {
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.topMargin: 18
        width: parent.width - 52
        height: implicitHeight
        selectedCategory: 0
        store: storeUnderTest
        colors: ({card:"#ffffff", primaryText:"#1c1c1e", secondaryText:"#6d6d72",
                  dark:false, accent:Qt.rgba(0, 122/255, 1, 1)})
    }
}
