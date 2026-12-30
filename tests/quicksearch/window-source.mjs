import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

export const directory = new URL('../../shell/desktop/modules/quicksearch/', import.meta.url);
const source = readFileSync(new URL('QuickSearchWindow.qml', directory), 'utf8').replaceAll('\r\n', '\n');

export function block(start) {
    const at = source.indexOf(start);
    assert.notEqual(at, -1, start);
    const indent = source.slice(source.lastIndexOf('\n', at) + 1, at);
    const end = source.indexOf(`\n${indent}}`, at);
    assert.notEqual(end, -1, start);
    return source.slice(at, end + indent.length + 2);
}

export const navigation = [block('function composingQuery('), block('function moveInGrid('), block('function select('),
    block('function moveSelection(')].join('\n');
export const keys = block('Keys.onPressed:');
