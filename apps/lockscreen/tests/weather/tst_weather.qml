/*
    SPDX-FileCopyrightText: 2026 KOS
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtTest

// Run through run.sh: it copies the theme aside, because these tests play the
// desktop and overwrite LockFeed.qml.
Item {
    id: scene
    width: 900
    height: 400

    readonly property url feedUrl: Qt.resolvedUrl("lockscreen/LockFeed.qml")
    readonly property int minute: 60 * 1000

    TestCase {
        name: "LockScreenWeather"
        when: windowShown

        // The same members PlatformServerState.cpp writes.
        function publish(temperature, generatedAt) {
            const known = temperature !== "--°"
            const request = new XMLHttpRequest()
            request.open("PUT", scene.feedUrl)
            request.send("import QtQuick\nQtObject {\n"
                + `    property string weatherSymbol: "${known ? "☀" : ""}"\n`
                + `    property string weatherTemperature: "${temperature}"\n`
                + `    property string weatherCity: "${known ? "Porto" : ""}"\n`
                + `    property string weatherCondition: "${known ? "Clear" : ""}"\n`
                + `    property string weatherApparent: "${temperature}"\n`
                + `    property string weatherHumidity: "${known ? "71%" : "--"}"\n`
                + `    property double generatedAt: ${generatedAt}\n}\n`)
            tryVerify(() => request.readyState === XMLHttpRequest.DONE)
        }

        function load() {
            const component = Qt.createComponent("lockscreen/LockWidgets.qml")
            compare(component.status, Component.Ready, component.errorString())
            return createTemporaryObject(component, scene)
        }

        function fiveMinutesPass(widgets) {
            widgets.feedReadAt -= 5 * scene.minute
            widgets.tick()
        }

        function test_shippedSampleIsNotReported() {
            const widgets = load()
            compare(widgets.hasWeather, false)
            compare(widgets.feedCity, "")
        }

        function test_weatherFollowsTheDesktopWhileLocked() {
            const widgets = load()
            publish("14°", Date.now())
            fiveMinutesPass(widgets)
            compare(widgets.feedTemperature, "14°")
            compare(widgets.feedCity, "Porto")
            compare(widgets.feedHumidity, "71%")
            compare(widgets.hasWeather, true)

            publish("9°", Date.now())
            widgets.tick()
            compare(widgets.feedTemperature, "14°")
            fiveMinutesPass(widgets)
            compare(widgets.feedTemperature, "9°")
        }

        function test_placeholdersAreNotReported() {
            const widgets = load()
            publish("--°", 0)
            fiveMinutesPass(widgets)
            compare(widgets.hasWeather, false)
            compare(widgets.feedApparent, "")
        }

        function test_abandonedWeatherIsNotReported() {
            const widgets = load()
            publish("30°", Date.now() - 59 * scene.minute)
            fiveMinutesPass(widgets)
            compare(widgets.feedTemperature, "30°")
            publish("30°", Date.now() - 61 * scene.minute)
            fiveMinutesPass(widgets)
            compare(widgets.hasWeather, false)
        }
    }
}
