import "../components" as SettingsControls
import "../../../shared/qml/foundation" as Foundation
import "../../../shared/qml/i18n"
import QtQuick
import QtQuick.Layouts

// The two pictures of the day and night schedule. One of them is selected and
// receives the next picture chosen from the gallery below.
RowLayout {
    id: section

    required property var colors
    property string dayImage: ""
    property string nightImage: ""
    property string dayStart: "07:00"
    property string nightStart: "19:00"
    property string selectedSlot: "day"
    signal timeChosen(string slot, string time)

    // Every half hour is enough for a wallpaper and still fits a menu.
    readonly property var times: Array.from({ length: 48 }, (_, index) =>
        String(index >> 1).padStart(2, "0") + (index % 2 ? ":30" : ":00"))

    spacing: 12

    Repeater {
        model: ["day", "night"]
        delegate: ColumnLayout {
            id: card
            required property string modelData
            readonly property bool isDay: modelData === "day"
            readonly property string image: isDay ? section.dayImage : section.nightImage
            readonly property string start: isDay ? section.dayStart : section.nightStart
            readonly property bool selected: section.selectedSlot === modelData
            readonly property string title: isDay ? I18n.tr("Daytime") : I18n.tr("Nighttime")

            Layout.fillWidth: true
            Layout.preferredWidth: 1
            spacing: 8

            Rectangle {
                objectName: card.modelData + "WallpaperSlot"
                Layout.fillWidth: true
                Layout.preferredHeight: width * 9 / 16
                radius: 14
                color: "transparent"
                border.width: card.selected ? 3 : 1
                border.color: card.selected || activeFocus ? section.colors.accent : section.colors.divider
                activeFocusOnTab: true
                Keys.onSpacePressed: section.selectedSlot = card.modelData
                Keys.onReturnPressed: section.selectedSlot = card.modelData
                Accessible.role: Accessible.RadioButton
                Accessible.name: card.title
                Accessible.checked: card.selected
                Accessible.onPressAction: section.selectedSlot = card.modelData

                WallpaperThumbnail {
                    anchors { fill: parent; margins: 4 }
                    imagePath: card.image
                    surroundingColor: section.colors.card
                }
                Text {
                    anchors.centerIn: parent
                    width: parent.width - 24
                    visible: card.image.length === 0
                    text: I18n.tr("Choose an image below")
                    color: section.colors.secondaryText
                    font.pixelSize: Foundation.AppTheme.px(12)
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: section.selectedSlot = card.modelData
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Text {
                    Layout.fillWidth: true
                    text: card.title
                    color: section.colors.primaryText
                    font.pixelSize: Foundation.AppTheme.px(13)
                    elide: Text.ElideRight
                }
                Text {
                    visible: card.width >= 260
                    text: I18n.tr("Starts at")
                    color: section.colors.secondaryText
                    font.pixelSize: Foundation.AppTheme.px(12)
                }
                SettingsControls.SettingsSelect {
                    objectName: card.modelData + "WallpaperStart"
                    colors: section.colors
                    accentColor: section.colors.accent
                    model: section.times
                    currentIndex: section.times.indexOf(card.start)
                    onActivated: function (index) {
                        section.timeChosen(card.modelData, section.times[index]);
                    }
                }
            }
        }
    }
}
