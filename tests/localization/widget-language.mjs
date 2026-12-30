import assert from 'node:assert/strict';
import {readFileSync, readdirSync} from 'node:fs';
import {isChinese, isPortuguese, systemLanguage} from '../../shared/qml/i18n/SystemLanguage.mjs';
import {catalog} from '../../shared/qml/i18n/ZhCatalog.mjs';
import {catalog as portugueseCatalog} from '../../shared/qml/i18n/PtBrCatalog.mjs';
import {catalog as russianCatalog} from '../../shared/qml/i18n/RuCatalog.mjs';

for (const value of ['ru', 'ru-RU', 'RU_ru', 'ru-KZ']) {
    assert.equal(systemLanguage([value, 'en-US']), 'ru-RU', value);
}
for (const value of ['en-US', 'rus', 'C', '']) {
    assert.equal(systemLanguage([value, 'ru-RU']), 'en', value);
}
for (const value of ['zh', 'zh-CN', 'zh_TW', 'zh-Hant-HK', 'ZH-SG']) {
    assert.equal(isChinese([value, 'en-US']), true, value);
    assert.equal(systemLanguage([value, 'en-US']), 'zh-CN', value);
}
for (const value of ['en-US', 'fr-FR', 'ja-JP', 'C', '', 'zho']) {
    assert.equal(isChinese([value, 'zh-CN']), false, value);
    assert.equal(systemLanguage([value, 'zh-CN']), 'en', value);
}
for (const value of ['pt', 'pt-BR', 'pt_PT', 'PT-br']) {
    assert.equal(isPortuguese([value, 'en-US']), true, value);
    assert.equal(systemLanguage([value, 'zh-CN']), 'pt-BR', value);
}
for (const value of ['en-US', 'es-ES', 'C', '', 'por']) {
    assert.equal(isPortuguese([value, 'pt-BR']), false, value);
    assert.equal(systemLanguage([value, 'pt-BR']), 'en', value);
}
assert.equal(isChinese([]), false);
assert.equal(isPortuguese([]), false);
assert.equal(systemLanguage([]), 'en');

// pt-BR may lag behind the Chinese catalog (missing keys fall back to
// English), but every entry it has must belong to a current source string
// and keep the same placeholders.
const placeholders = text => (text.match(/%(?:L?\d+|L?n)/g) || []).sort();
for (const [key, value] of Object.entries(portugueseCatalog)) {
    assert.ok(Object.hasOwn(catalog, key), `PtBrCatalog: stale key ${key}`);
    assert.equal(typeof value, 'string', key);
    assert.ok(value.length > 0, key);
    assert.deepEqual(placeholders(value), placeholders(key), `PtBrCatalog: ${key}`);
}

for (const [key, value] of Object.entries(russianCatalog)) {
    assert.ok(Object.hasOwn(catalog, key), `RuCatalog: stale key ${key}`);
    assert.equal(typeof value, 'string', key);
    assert.ok(value.trim().length > 0, key);
    assert.deepEqual(placeholders(value), placeholders(key), `RuCatalog: ${key}`);
}

function* qmlFiles(directory) {
    for (const entry of readdirSync(directory, {withFileTypes: true})) {
        const path = new URL(entry.name, directory);
        if (entry.isDirectory()) yield* qmlFiles(new URL(entry.name + '/', directory));
        else if (entry.isFile() && entry.name.endsWith('.qml')) yield path;
    }
}

// Widget packages carry their own texts instead of using the catalogs. A
// choice between Chinese and English leaves out Portuguese. The dock eyes
// widget has not been translated yet.
let widgetTexts = 0;
for (const path of qmlFiles(new URL('../../widgets/', import.meta.url))) {
    if (path.pathname.includes('/org.nextkde.dock.eyes/')) continue;
    const source = readFileSync(path, 'utf8');
    const untranslated = source.match(/isZh\s*\?\s*(?:"[^"]*"|\[[^\]]*\])\s*:\s*["[].*/);
    assert.equal(untranslated?.[0], undefined, `${path.pathname}: a text has no Portuguese version`);
    assert.equal((source.match(/const zh = \[/g) || []).length, (source.match(/const pt = \[/g) || []).length,
        `${path.pathname}: a list has no Portuguese version`);
    widgetTexts += (source.match(/isPt\s*\?/g) || []).length;
}
assert.ok(widgetTexts > 0, 'No widget texts found; check the extraction pattern');

let checked = 0;
const missingTranslations = [];
for (const directory of ['../../shell/desktop/', '../../apps/settings/']) {
    for (const path of qmlFiles(new URL(directory, import.meta.url))) {
        const source = readFileSync(path, 'utf8');
        if (path.pathname.includes('/apps/settings/') && source.includes('I18n.')) {
            assert.match(source, /^import\s+"[^"\n]*\/i18n"\s*$/m,
                `${path.pathname}: I18n calls require an explicit import`);
        }
        // Literal calls can be checked without evaluating any QML or launching
        // the shell. Dynamic messages are checked by their producing code.
        for (const match of source.matchAll(/I18n\.(?:tr|trPattern)\(\s*("(?:[^"\\]|\\.)*")/g)) {
            const key = JSON.parse(match[1]);
            if (!Object.hasOwn(catalog, key)) {
                missingTranslations.push(`${path.pathname}: missing ${key}`);
                continue;
            }
            assert.equal(typeof catalog[key], 'string', key);
            assert.ok(catalog[key].length > 0, key);
            assert.deepEqual(placeholders(catalog[key]), placeholders(key), key);
            checked++;
        }
    }
}
assert.equal(missingTranslations.length, 0, missingTranslations.join('\n'));
assert.ok(checked > 0, 'No translation calls found; check the extraction pattern');
const untranslated = Object.keys(catalog).filter(key => !Object.hasOwn(portugueseCatalog, key)).length;
console.log(`PASS: primary-language policy and ${checked} UI translation calls (${untranslated} untranslated in pt-BR)`);
