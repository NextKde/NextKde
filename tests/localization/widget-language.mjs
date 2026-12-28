import assert from 'node:assert/strict';
import {readFileSync, readdirSync} from 'node:fs';
import {isChinese, isPortuguese, systemLanguage} from '../../shared/qml/i18n/SystemLanguage.mjs';
import {catalog} from '../../shared/qml/i18n/ZhCatalog.mjs';
import {catalog as portugueseCatalog} from '../../shared/qml/i18n/PtBrCatalog.mjs';
import {catalogs as lockCatalogs, resolveLanguage, tr as lockTr}
    from '../../apps/lockscreen/contents/lockscreen/LockStrings.mjs';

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

// The lock screen cannot import the shared module, so it carries its own copy
// of the policy and its own catalogs. The copy must not drift, and unlike the
// Shell it has few enough strings that both catalogs have to be complete.
for (const value of ['zh', 'zh_TW', 'ZH-SG', 'pt', 'pt_PT', 'PT-br', 'en-US', 'fr-FR', 'zho', 'por', 'C', '']) {
    const languages = [value, 'zh-CN'];
    assert.equal(resolveLanguage('', languages), systemLanguage(languages), `lock screen: ${value}`);
}
assert.equal(resolveLanguage('', []), 'en');
for (const selected of ['zh-CN', 'pt-BR', 'en'])
    assert.equal(resolveLanguage(selected, ['fr-FR']), selected);
for (const unknown of [undefined, 'auto', 'fr', 'toString'])
    assert.equal(resolveLanguage(unknown, ['pt-BR']), 'pt-BR', `lock screen: ${unknown}`);
assert.equal(lockTr('en', 'Sleep'), 'Sleep');

const lockSources = new Set();
for (const path of qmlFiles(new URL('../../apps/lockscreen/contents/lockscreen/', import.meta.url))) {
    const source = readFileSync(path, 'utf8');
    assert.doesNotMatch(source, /qsTr\(/, `${path.pathname}: the package ships no Qt translations, use Strings.tr`);
    for (const match of source.matchAll(/Strings\.tr\([\w.]+,\s*("(?:[^"\\]|\\.)*")/g))
        lockSources.add(JSON.parse(match[1]));
}
assert.ok(lockSources.size > 0, 'No lock screen translation calls found; check the extraction pattern');
for (const language of ['zh-CN', 'pt-BR']) {
    assert.deepEqual(Object.keys(lockCatalogs[language]).sort(), [...lockSources].sort(), `lock screen: ${language}`);
    for (const [key, value] of Object.entries(lockCatalogs[language])) {
        assert.ok(value.length > 0, key);
        assert.deepEqual(placeholders(value), placeholders(key), `lock screen ${language}: ${key}`);
    }
}
const untranslated = Object.keys(catalog).filter(key => !Object.hasOwn(portugueseCatalog, key)).length;
console.log(`PASS: primary-language policy and ${checked} UI translation calls (${untranslated} untranslated in pt-BR)`);
