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
        function publish(temperature, generatedAt, language) {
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
                + `    property string language: "${language || ""}"\n`
                + `    property double generatedAt: ${generatedAt}\n}\n`)
            tryVerify(() => request.readyState === XMLHttpRequest.DONE)
        }

        function load(directory) {
            const component = Qt.createComponent((directory || "lockscreen") + "/LockWidgets.qml")
            compare(component.status, Component.Ready, component.errorString())
            return createTemporaryObject(component, scene)
        }

        function fiveMinutesPass(widgets) {
            widgets.feedReadAt -= 5 * scene.minute
            widgets.tick()
        }

        function test_shippedSampleIsNotReported() {
            const widgets = load("shipped")
            compare(widgets.hasWeather, false)
            compare(widgets.feedCity, "")
        }

        function test_clockRollbackReadsNewFeed() {
            const widgets = load()
            publish("0°", Date.now())
            widgets.feedReadAt = Date.now() + 120 * scene.minute
            widgets.tick()
            compare(widgets.feedTemperature, "0°")
            verify(widgets.feedReadAt <= Date.now())
        }

        function test_hiddenWidgetsCatchUpOnShow() {
            const widgets = load()
            widgets.visible = false
            publish("7°", Date.now())
            const previousRead = Date.now() - 10 * scene.minute
            widgets.feedReadAt = previousRead
            widgets.tick()
            compare(widgets.feedReadAt, previousRead)
            widgets.visible = true
            tryCompare(widgets, "feedTemperature", "7°")
        }

        function test_legacyPlaceholderReplacesRealWeather() {
            const widgets = load()
            publish("11°", Date.now())
            fiveMinutesPass(widgets)
            verify(widgets.hasWeather)
            publish("--°", Date.now())
            fiveMinutesPass(widgets)
            compare(widgets.hasWeather, false)
            compare(widgets.feedTemperature, "")
            compare(widgets.feedHumidity, "")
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

        function test_twoScreensFollowRepeatedUpdates() {
            const first = load()
            const second = load()
            publish("6°", Date.now())
            for (let i = 0; i < 288; ++i) {
                if (i === 144)
                    publish("18°", Date.now())
                fiveMinutesPass(first)
                fiveMinutesPass(second)
                compare(first.feedTemperature, i < 144 ? "6°" : "18°")
                compare(second.feedTemperature, first.feedTemperature)
                if (i % 12 === 0)
                    wait(1)
            }
        }

        // The language comes from the same file, but unlike the weather it does
        // not expire.
        function test_languageOutlivesTheWeather() {
            const widgets = load()
            publish("14°", Date.now(), "pt-BR")
            fiveMinutesPass(widgets)
            compare(widgets.language, "pt-BR")
            publish("14°", Date.now() - 61 * scene.minute, "zh-CN")
            fiveMinutesPass(widgets)
            compare(widgets.hasWeather, false)
            compare(widgets.language, "zh-CN")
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
