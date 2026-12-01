import QtQuick
import QtQuick.Shapes

// Framework7 filled media glyphs, extracted unchanged from the pinned
// shared/Icons/NextKdeIcons.ttf. Source font SHA256:
// e7576ee0b083b1e42270f0be62fdd7004f1d85a37911f3b0493ccc1be4c1689c
// See LICENSE.Framework7. Outline rendering prevents system/emoji fallback
// while keeping standalone widget packages independent of Shell singletons.
Item {
    id: root
    property string name: "play"
    property color color: "white"
    implicitWidth: 18
    implicitHeight: 18
    Accessible.ignored: true
    readonly property var paths: {
        "play": "M120 437Q108 437 101.0 429.0Q94 421 94 407V105Q94 91 101.0 83.0Q108 75 120 75Q130 75 144 83L394 227Q418 241 418.0 255.5Q418 270 394 285L144 429Q130 437 120 437Z",
        "pause": "M154 431Q125 431 125 402V110Q125 81 154 81H203Q231 81 231 110V402Q231 431 203 431ZM309 431Q281 431 281 402V110Q281 81 309 81H358Q387 81 387 110V402Q387 431 358 431Z",
        "previous": "M84 431Q55 431 55 402V110Q55 81 84 81H132Q161 81 161 110V248Q160 252 160 256Q160 260 161 264V402Q161 431 132 431ZM424 424Q413 424 400 416L181 288Q165 278 161 264V248Q165 234 181 224L400 95Q413 87 424 87Q438 87 446.5 97.0Q455 107 455 124V387Q455 405 446.5 414.5Q438 424 424 424Z",
        "next": "M86 424Q73 424 64.0 414.5Q55 405 55 387V124Q55 107 64.0 97.0Q73 87 86 87Q97 87 110 95L329 224Q346 234 349 248V110Q349 81 378 81H427Q455 81 455 110V402Q455 431 427 431H378Q349 431 349 402V264Q346 278 329 288L110 416Q97 424 86 424Z"
}
    Shape {
        width: 512; height: 512
        scale: Math.min(root.width, root.height) / 512
        transformOrigin: Item.TopLeft
        x: (root.width - width * scale) / 2
        y: (root.height - height * scale) / 2
        ShapePath {
            strokeWidth: -1
            fillColor: root.color
            PathSvg { path: root.paths[root.name] || "" }
        }
    }
}
