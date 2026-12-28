import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { catalog as zh } from "../../../../shared/qml/i18n/ZhCatalog.mjs";
import { catalog as pt } from "../../../../shared/qml/i18n/PtBrCatalog.mjs";
import { errorText, stageText } from "./SpatialMessages.mjs";

const language = (name, catalog = {}) => ({ language: name, tr: text => catalog[text] ?? text });
const [english, chinese, portuguese] = [language("en"), language("zh-CN", zh), language("pt-BR", pt)];
const isChinese = text => /[\u4e00-\u9fff]/.test(text);
const read = path => readFileSync(new URL(`../../../../${path}`, import.meta.url), "utf8");
const sources = ["services/ai/worker/", "services/ai/src/"].flatMap(folder =>
    readdirSync(new URL(`../../../../${folder}`, import.meta.url))
        .filter(name => name.endsWith(".cpp")).map(name => read(folder + name)))
    .concat(read("platform/src/ai/AiWorkerClient.cpp"), read("platform/src/daemon/PlatformServerWallpaper.cpp"))
    .join("\n");

// Every step the worker reports has words of its own.
const stages = [...sources.matchAll(/progress\("([^"]+)"/g)].map(match => match[1]);
assert.ok(stages.length >= 4, `${stages.length} steps found`);
for (const stage of stages) {
    assert.notEqual(stageText(english, stage), "Preparing…", stage);
    assert.equal(stageText(chinese, stage), stage);
    assert.ok(!isChinese(stageText(portuguese, stage)) && stageText(portuguese, stage) !== stageText(english, stage), stage);
}
for (const stage of ["", undefined, "正在准备资源"])
    assert.equal(stageText(english, stage), "Preparing…");
assert.equal(stageText(english, "Loading…"), "Loading…");

// The messages listed are the ones the C++ code sends.
const listed = [...read("shell/desktop/modules/wallpaper/SpatialMessages.mjs").matchAll(/case "([^"]+)"/g)];
assert.ok(listed.length > 8);
for (const [, message] of listed)
    assert.ok(sources.includes(`"${message}"`), `no longer sent: ${message}`);

const general = "The spatial wallpaper service could not complete the operation. Please try again.";
assert.equal(errorText(english, "图片像素数超过上限"), "The picture is too large");
assert.equal(errorText(english, "模型输出包含无效深度值"), general);
assert.equal(errorText(portuguese, "模型输出包含无效深度值"), pt[general]);
assert.equal(errorText(chinese, "模型输出包含无效深度值"), "模型输出包含无效深度值");
assert.equal(errorText(english, "platform daemon disconnected"), "platform daemon disconnected");
assert.equal(errorText(english, undefined), "");
console.log("Spatial wallpaper: steps and failures are in the language of the interface");
