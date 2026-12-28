import QtQuick

// Request scalable text during motion, including transforms on a parent.
// kos-shell.service disables Qt's distance-field cache, so the scene graph
// falls back to native glyphs even when the QML property reads QtRendering.
Text {
    id: root

    // Titles, names and messages come from windows, web pages and networks.
    // Guessing the format would let them load pictures and hide their text.
    textFormat: Text.PlainText

    // Hosts using a Scale/Rotation in their transform list can opt in too.
    property bool scalableRendering: false
    readonly property bool transformed: {
        let item = root;
        while (item) {
            if (item.scale !== 1 || item.rotation !== 0)
                return true;
            item = item.parent;
        }
        return false;
    }

    renderType: scalableRendering || transformed
        ? Text.QtRendering : Text.NativeRendering
}
