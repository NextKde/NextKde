pragma Singleton
import QtQuick

QtObject {
    readonly property QtObject typography: QtObject {
        function px(base) { return base }
        function extra(base) { return 0 }
    }
}
