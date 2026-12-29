import QtQuick
import ".." as Shared

Item {
    id: root
    property var snapshot: null
    required property var widgetSize
    required property var appearance
    property var host: null

    function beginRename(path) {
        impl.beginRename(path)
    }

    Shared.GroupsWidget {
        id: impl
        anchors.fill: parent
        variant: "compact"
        snapshot: root.snapshot
        widgetSize: root.widgetSize
        appearance: root.appearance
        host: root.host
    }
}
