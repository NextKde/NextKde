import QtQuick

// Stands in for Plasma's type and records what the menu asks for.
QtObject {
    enum ConfirmationMode { Default, Skip, ForcePrompt }

    property bool canSwitchUser: true
    property bool canSuspend: true
    property bool canHibernate: true
    property bool canLogout: true
    property bool canReboot: true
    property bool canShutdown: true
    property var calls: []

    function record(name, mode) { calls = calls.concat([mode === undefined ? name : name + ":" + mode]) }
    function switchUser() { record("switchUser") }
    function suspend() { record("suspend") }
    function hibernate() { record("hibernate") }
    function requestLogout(mode = SessionManagement.Default) { record("logout", mode) }
    function requestReboot(mode = SessionManagement.Default) { record("reboot", mode) }
    function requestShutdown(mode = SessionManagement.Default) { record("shutdown", mode) }
}
