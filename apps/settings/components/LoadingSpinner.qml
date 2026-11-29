import QtQuick

Item {
    id: spinner
    property real size: 12
    property color color: "#0a84ff"
    property bool running: true
    property real strokeWidth: 1.6

    implicitWidth: size
    implicitHeight: size
    width: size
    height: size

    Item {
        id: rotor
        anchors.fill: parent

        Repeater {
            model: 8
            delegate: Item {
                required property int index
                anchors.fill: parent
                rotation: index * 45

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 0
                    width: Math.max(1.5, spinner.strokeWidth)
                    height: Math.max(3, spinner.size * 0.28)
                    radius: width / 2
                    color: spinner.color
                    opacity: 0.2 + (index / 7) * 0.8
                    antialiasing: true
                }
            }
        }

        RotationAnimation {
            target: rotor
            from: 0
            to: 360
            duration: 800
            loops: Animation.Infinite
            running: spinner.running && spinner.visible
        }
    }
}
