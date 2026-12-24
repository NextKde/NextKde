// The error messages that Settings backends send with a value inside.
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { errorMessage, templates, valuesOf } from "../../pages/ErrorMessages.mjs"
import { catalog as zh } from "../../../../shared/qml/i18n/ZhCatalog.mjs"
import { catalog as pt } from "../../../../shared/qml/i18n/PtBrCatalog.mjs"

const language = catalog => ({ tr: text => catalog[text] ?? text })
const chinese = language(zh), portuguese = language(pt), english = language({})

// Every template has a translation with the same placeholders.
const placeholders = text => (text.match(/%[1-9]/g) || []).sort().join()
for (const template of templates)
    for (const catalog of [zh, pt])
        assert.equal(placeholders(catalog[template] ?? ""), placeholders(template), template)

// The templates follow the messages in the sources: join the string literals
// that are split over lines, then look for the fixed parts of each template.
const read = path => readFileSync(new URL("../../../../" + path, import.meta.url), "utf8")
const agent = read("tools/update/kos-update-agent.py")
const hint = /RECORD_HINT = "([^"]+)"/.exec(agent)[1]
const sources = [agent.replaceAll("{RECORD_HINT}", hint), ...["UpdateController", "WindowSettings",
    "FontSettings"].map(name => read(`apps/settings/src/${name}.cpp`))]
    .join("\n").replace(/"\s*\n\s*f?"/g, "")
for (const template of templates)
    for (const part of template.split(/%[1-9]/))
        assert.ok(sources.includes(part), `no message contains "${part}"`)

const path = "/home/me/$& 100%1 (KOS).json"
assert.equal(errorMessage(chinese, "The configuration file is corrupted; original left untouched: " + path),
    "配置文件已损坏，未改动原文件：" + path, "a path is copied as it is")
assert.equal(errorMessage(chinese, "Update check failed: fatal: unable to access\nsecond line\n"),
    "检查更新失败：fatal: unable to access\nsecond line")
// What to do next is a message of its own.
assert.equal(errorMessage(chinese, "kosctl install failed (exit 2). The source checkout is unchanged."),
    "kosctl install 失败（退出码 2）。源码目录没有变化。")
assert.equal(errorMessage(portuguese, "kosctl install timed out after 1800s. The source checkout is now 1.2.0, "
    + "but the installed copy still runs the previous build. Rerun the update, or run ./tools/kosctl install "
    + "from the checkout. See the log for details."),
    "O kosctl install excedeu o limite de 1800 s. O código-fonte agora está em 1.2.0, mas a cópia instalada "
    + "ainda é a versão anterior. Refaça a atualização ou execute ./tools/kosctl install no diretório do "
    + "código-fonte. Consulte o registro para ver os detalhes.")
assert.equal(errorMessage(chinese, "Unable to apply the theme"), "无法应用该主题")
assert.equal(errorMessage(chinese, "Permission denied"), "Permission denied", "an unknown message is shown as it is")
assert.equal(errorMessage(chinese, undefined), "")
for (const template of templates) {
    const message = template.replace("%1", "one").replace("%2", "two")
    assert.equal(errorMessage(english, message), message, "English stays the same")
    assert.deepEqual(valuesOf(template, message), ["one", "two"].slice(0, placeholders(template).split(",").length))
}
console.log("settings error messages: passed")
