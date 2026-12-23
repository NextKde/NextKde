/*
    SPDX-FileCopyrightText: 2026 KOS
    SPDX-License-Identifier: GPL-2.0-or-later
*/

import QtQuick
import QtTest

// The whole screen has to switch together, driven only by the language the
// desktop publishes next to the weather.
Item {
    id: scene
    width: 1200
    height: 800

    // Injected by the greeter; the theme refers to them unqualified.
    property AuthenticatorStub authenticator: AuthenticatorStub {}
    property QtObject config: QtObject {}
    property var wallpaper: null

    Loader {
        id: screen
        anchors.fill: parent
        active: false
        source: "../../contents/lockscreen/LockScreen.qml"
    }

    TestCase {
        name: "LockScreenLanguage"
        when: windowShown

        function init() {
            screen.active = true
            tryCompare(screen, "status", Loader.Ready)
            screen.item.now = new Date(2026, 8, 17, 9, 41)
        }

        function cleanup() {
            screen.active = false
            wait(0)
        }

        function find(item, accept) {
            if (accept(item))
                return item
            for (let i = 0; i < item.children.length; ++i) {
                const found = find(item.children[i], accept)
                if (found)
                    return found
            }
            return null
        }

        function hasText(value) {
            return find(screen.item, item => item.text === value || item.label === value) !== null
        }

        function widgets() {
            const item = find(screen.item, item => item.feedLanguage !== undefined)
            verify(item !== null)
            return item
        }

        function test_followsTheDesktop_data() {
            return [
                {
                    tag: "zh-CN", date: "星期四 9月17日", field: "输入密码", failed: "密码错误",
                    header: "一二三四五六日", idle: "已暂停",
                    texts: ["显示密码", "已开启大写锁定", "体感 21°", "湿度 40%",
                        "切换用户", "睡眠", "休眠", "注销", "重启", "关机"]
                },
                {
                    tag: "pt-BR", date: "quinta-feira, 17 de setembro", field: "Digite a senha",
                    failed: "Senha incorreta", header: "STQQSSD", idle: "Pausado",
                    texts: ["Mostrar senha", "Caps Lock ativado", "Sensação de 21°", "Umidade 40%",
                        "Trocar de usuário", "Suspender", "Hibernar", "Encerrar sessão",
                        "Reiniciar", "Desligar"]
                },
                {
                    tag: "en", date: "Thursday, September 17", field: "Enter password",
                    failed: "Incorrect password", header: "MTWTFSS", idle: "Paused",
                    texts: ["Show password", "Caps Lock is on", "Feels like 21°", "Humidity 40%",
                        "Switch User", "Sleep", "Hibernate", "Log Out", "Restart", "Shut Down"]
                },
            ]
        }

        function test_followsTheDesktop(data) {
            const rail = widgets()
            rail.feedTemperature = "20°"
            rail.feedApparent = "21°"
            rail.feedHumidity = "40%"
            rail.feedLanguage = data.tag

            compare(screen.item.language, data.tag)
            compare(findChild(screen.item, "clockDateText").text, data.date)
            compare(findChild(screen.item, "passwordField").placeholderText, data.field)
            compare(rail.weekdayHeader.join(""), data.header)
            for (const text of data.texts)
                verify(hasText(text), text)

            const lyrics = findChild(screen.item, "lockLyrics")
            verify(lyrics !== null)
            compare(lyrics.statusText, data.idle)

            authenticator.failed(0, null)
            compare(screen.item.notification, data.failed)
        }

        // A feed from before the desktop published a language, or none at all.
        function test_fallsBackToTheSystem() {
            const system = screen.item.language
            const rail = widgets()
            rail.feedLanguage = system === "en" ? "zh-CN" : "en"
            verify(screen.item.language !== system)
            rail.feedLanguage = ""
            compare(screen.item.language, system)
            rail.feedLanguage = "xx"
            compare(screen.item.language, system)
        }
    }
}
