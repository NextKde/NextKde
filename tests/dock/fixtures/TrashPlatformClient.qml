pragma Singleton
import QtQuick

QtObject {
    signal eventReceived(string eventName, var payload)
    signal transportChanged(bool connected)
    property var pending: []

    function request(operation, payload, callback) {
        pending.push({ operation, callback })
    }
}
