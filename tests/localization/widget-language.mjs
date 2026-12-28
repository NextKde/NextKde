import assert from 'node:assert/strict';
import {readFileSync, readdirSync} from 'node:fs';
import {collectUnavailableDesktopInstances, friendlyReason}
    from '../../shell/desktop/modules/deskcenter/WidgetGalleryDiagnostics.mjs';
import {isChinese, isPortuguese, systemLanguage} from '../../shared/qml/i18n/SystemLanguage.mjs';
import {catalog} from '../../shared/qml/i18n/ZhCatalog.mjs';
import {catalog as portugueseCatalog} from '../../shared/qml/i18n/PtBrCatalog.mjs';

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

// The gallery translates these at display time, so no literal I18n.tr() call
// names them. Read the codes from the source: a new one must be translated too.
const deskcenter = new URL('../../shell/desktop/modules/deskcenter/', import.meta.url);
const codes = [...readFileSync(new URL('WidgetGalleryDiagnostics.mjs', deskcenter), 'utf8')
    .matchAll(/case "([^"]+)":/g)].map(match => match[1]);
assert.ok(codes.length > 0, 'No widget reject codes found; check the extraction pattern');
const unavailable = collectUnavailableDesktopInstances(
    [{id: 'gone#1', packageId: 'gone'}, {id: 'crash#1', packageId: 'crash'}],
    [], 'macos', [], [{id: 'crash'}]);
for (const message of [...codes.map(code => friendlyReason(code, '')), friendlyReason('', ''),
        ...unavailable.map(item => item.summary)]) {
    for (const [name, translations] of [['zh-CN', catalog], ['pt-BR', portugueseCatalog]]) {
        assert.ok(Object.hasOwn(translations, message),
            `WidgetGalleryDiagnostics.mjs: no ${name} text for ${message}`);
    }
}
const gallery = readFileSync(new URL('WidgetGallery.qml', deskcenter), 'utf8');
assert.match(gallery, /I18n\.tr\(WidgetDiagnostics\.friendlyReason\(/);
assert.match(gallery, /I18n\.tr\(String\(modelData\.summary /);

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
