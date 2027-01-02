import QtQuick
import QtQuick.Controls
import QtTest

Item {
    id: harness
    width: 500
    height: 400

    TestCase {
        name: "WidgetLanguage"
        when: windowShown

        function load(path, properties) {
            const url = Qt.resolvedUrl("../../widgets/org.nextkde." + path + ".qml")
            const component = Qt.createComponent(url)
            compare(component.status, Component.Ready, component.errorString())
            const item = createTemporaryObject(component, harness, properties)
            verify(item !== null, path)
            return item
        }

        function widget(path, properties, span) {
            const size = span || [2, 1]
            return load(path, Object.assign({
                widgetSize: size, width: size[0] * 164 - 12, height: size[1] * 164 - 12,
                appearance: {locale: "pt-BR"}
            }, properties))
        }

        function label(item, text) {
            const pending = [item]
            while (pending.length) {
                const child = pending.pop()
                if (!child.visible) continue
                if (child.text === text) return child
                for (const nested of child.children) pending.push(nested)
            }
            fail("Missing visible text: " + text)
        }

        function test_switchLanguage() {
            const sample = {isoDate: "2026-11-26", weekday: 4}
            const clock = widget("widget.clock/ClockContent", {clockData: sample})
            const card = widget("dock.clock/Widget", {snapshot: sample})
            const popup = widget("dock.clock/Popup", {snapshot: sample})
            const calendar = widget("widget.calendar/CalendarContent", {pimData: {today: sample.isoDate}})
            const activity = widget("widget.activity/ActivityContent", {activityData: {}})
            activity.hoveredDay = {key: sample.isoDate, seconds: 8400}
            const music = widget("dock.music/Widget", {height: 44, snapshot: {hasPlayer: true, playing: false}})
            const play = findChild(music, "media.toggle-play-pause")
            verify(play !== null)
            compare(findChild(music, "media.previous").ToolTip.text, "Anterior")
            compare(findChild(music, "media.next").ToolTip.text, "Próxima")
            for (const row of [
                ["en", "Thu", "11/26", "2026-11-26", "2h 20m", "Play"],
                ["pt-BR", "Qui", "26/11", "26/11/2026", "2h 20min", "Reproduzir"],
                ["zh-CN", "周四", "11月26日", "2026-11-26", "2小时20分", "播放"],
                ["fr-FR", "Thu", "11/26", "2026-11-26", "2h 20m", "Play"]
            ]) {
                for (const item of [clock, card, popup, calendar, activity, music])
                    item.appearance = {locale: row[0]}
                compare(clock.weekdayText, row[1])
                compare(calendar.subtitleText, row[1] + " · " + row[2])
                compare(popup.rows[1].value, row[3] + " " + row[1])
                if (row[0] === "pt-BR") compare(card.fullDateText, popup.rows[1].value)
                label(activity, row[3] + " · " + row[4])
                compare(activity.hoveredDay.key, sample.isoDate)
                compare(play.ToolTip.text, row[5])
                compare(play.Accessible.name, row[5])
            }
        }

        function test_scaledPortugueseWidgets() {
            const appearance = {locale: "pt-BR", textScale: 1.5}
            const popup = widget("dock.weather/Popup", {appearance, width: 300,
                snapshot: {locationName: "São José dos Campos", windSpeed: "22.5 km/h"}})
            const city = label(popup, "São José dos Campos")
            const heading = city.parent.children.find(child => child.text === "Clima")
            verify(heading !== undefined)
            compare(heading.font.pixelSize, 21)
            verify(city.x + city.width <= city.parent.width)

            const card = widget("widget.activity/ActivityContent", {appearance,
                activityData: {todayUptimeSeconds: 8400}})
            const empty = label(card, "Nenhum uso de apps ainda")
            verify(empty.contentWidth <= empty.width)
            verify(!label(card, "Ativo: 2h 20min").truncated)
            card.hoveredDay = {key: "2026-11-26", seconds: 8400}
            const date = label(card, "26/11/2026 · 2h 20min")
            compare(date.font.pixelSize, 20)
            compare(date.fontSizeMode, Text.HorizontalFit)
            compare(date.minimumPixelSize, 10)

            const tall = widget("widget.activity/ActivityContent", {appearance,
                activityData: {todayApps: [{name: "Dolphin", seconds: 8400}]}}, [2, 2])
            const duration = label(tall, "2h 20min")
            verify(duration.contentWidth <= duration.width)
        }

        function test_dueDates() {
            const todo = widget("widget.todo/TodoContent", {pimData: {
                ready: true, today: "2026-12-01", pendingTodos: [
                    {title: "Past", due: "2026-11-30T08:00:00"},
                    {title: "Future", due: "2027-01-01"}
                ]
            }})
            compare(label(todo, "30/11/2026").color, todo.overdueInk)
            compare(label(todo, "01/01/2027").color, todo.subtleInk)
            todo.appearance = {locale: "en"}
            label(todo, "2026-11-30")
        }

        function test_system() {
            for (const size of [[2, 1], [2, 2]]) {
                const system = widget("widget.system/SystemContent", {
                    systemData: {diskUsedBytes: 1, diskTotalBytes: 2}
                }, size)
                system.hoveredMetric = 2
                const readout = label(system, "Disco\n50%")
                compare(readout.lineCount, 2)
                verify(readout.contentWidth <= readout.width)
            }
            const dock = widget("dock.system/Widget", {height: 44, host: {isPreview: true, orientation: "horizontal"}})
            label(dock, "Agora")
            label(dock, "Máx.")
            dock.appearance = {locale: "en"}
            label(dock, "Now")
            label(dock, "Max")
            dock.appearance = {locale: "zh-CN"}
            label(dock, "当前")
            label(dock, "最高")
        }

        // Fixed labels are read in full; they get smaller before they are cut off.
        function test_fixedLabels() {
            const appearance = textScale => ({locale: "en", textScale})
            const days = ["Today", "Tomorrow", "Wed", "Thu", "Fri", "Sat", "Sun"]
                .map(label => ({label, symbol: "☀", high: 24, low: 15}))
            const weather = {available: true, status: "ready", locationName: "Berlin", temperatureText: "-27°",
                conditionSymbol: "⛈", conditionText: "Thunderstorm", forecastDays: days}
            for (const span of [[1, 1], [2, 1], [2, 2]]) {
                const card = widget("widget.weather/WeatherContent", {weatherData: weather,
                    host: {isPreview: false}, appearance: appearance(1)}, span)
                for (const text of ["Tomorrow", "Thunderstorm"]) {
                    const item = label(card, text)
                    waitForItemPolished(item)
                    verify(!item.truncated && item.contentWidth <= item.width, text + " in " + span)
                }
                const tomorrow = label(card, "Tomorrow")
                for (const day of [label(card, "Today"), label(card, "Wed")])
                    verify(Math.abs(day.parent.x - tomorrow.parent.x) >= (day.contentWidth + tomorrow.contentWidth) / 2 + 4, "in " + span)
                const condition = label(card, "Thunderstorm")
                const degrees = label(card, "-27°")
                verify(condition.x + condition.width - condition.contentWidth >= degrees.x + degrees.contentWidth, "in " + span)
            }
            for (const row of [["widget.music/macos/CdWidget", "pt-BR", "Clique para abrir o player"],
                    ["widget.music/material/Widget", "en", "Nothing playing"],
                    ["widget.activity/material/ArchWidget", "pt-BR", "Tempo ativo hoje"]]) {
                const card = widget(row[0], {appearance: {locale: row[1], textScale: 1.5}}, [1, 1])
                const item = label(card, row[2])
                waitForItemPolished(item)
                verify(!item.truncated && item.contentWidth <= item.width, row[2])
            }
        }

        function test_weather() {
            const desktop = load("widget.weather/Snapshot", {}).getSnapshot([2, 1])
            const dock = load("dock.weather/Snapshot", {}).getSnapshot([4, 1])
            for (const style of ["macos", "material"]) {
                const card = widget("widget.weather/" + style + "/Widget", {
                    host: {isPreview: true}, snapshot: desktop
                })
                label(card, "Céu limpo")
                for (const day of ["Hoje", "Amanhã", "Sáb", "Dom", "Seg", "Ter", "Qua"]) label(card, day)
                card.appearance = {locale: "en"}
                label(card, "Clear")
                label(card, "Fri")
                card.appearance = {locale: "pt-BR"}
                card.host = {isPreview: false, weather: Object.assign({}, desktop, {
                    conditionText: "Nublado", forecastDays: [{label: "Sex", high: 20, low: 10}]
                })}
                label(card, "Nublado")
                label(card, "Sex")
            }
            const compact = widget("widget.weather/material/Widget", {snapshot: desktop}, [1, 1])
            label(compact, "Céu limpo")
            const tile = widget("dock.weather/Widget", {snapshot: dock, height: 44})
            const popup = widget("dock.weather/Popup", {snapshot: dock})
            label(tile, "Shanghai · Céu limpo")
            compare(popup.rows[0].value, "Céu limpo")
            const live = {isPreview: false, weather: {available: true, conditionText: "Chuva"}}
            for (const item of [compact, tile, popup]) item.host = live
            label(compact, "Chuva")
            label(tile, "Chuva")
            compare(popup.rows[0].value, "Chuva")
        }
    }
}
