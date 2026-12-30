import assert from 'node:assert/strict';
import { keyOf, rankLocal, merge } from '../../shell/desktop/modules/quicksearch/SearchRanking.mjs';

const app = (title, desktopId) => ({ kind: 'app', title, desktopId });
const win = (title, windowId, lastActive, subtitle = '') =>
    ({ kind: 'window', title, windowId, lastActive, subtitle });
const file = (path, score) => ({ kind: 'file', path, title: path.split('/').pop(), score });
const titles = rows => rows.map(row => row.title);
const apps = [
    app('Barcode', 'org.reader.desktop'),
    app('Visual Studio Code', 'com.microsoft.code.desktop'),
    app('Editor', 'code-editor.desktop'),
    app('Codecs', 'org.media.desktop'),
    app('Code', 'org.ide.desktop')
];
const windows = [win('Z', 1, 0), win('B', 2, 40), win('A', 3, 40), win('C', 4, 70)];
const mostUsed = { [keyOf(windows[0])]: { count: 100, last: 300 },
    [keyOf(apps[1])]: { count: 99, last: 500 } };

assert.deepEqual(titles(rankLocal(windows, [], ' ', mostUsed)), ['C', 'B', 'A', 'Z']);
assert.deepEqual(rankLocal([], apps, '', mostUsed), apps);
assert.deepEqual(titles(rankLocal([], apps, '  CoDE ', mostUsed)),
    ['Code', 'Codecs', 'Visual Studio Code', 'Editor', 'Barcode']);
assert.deepEqual(titles(rankLocal([], apps, 'code  visual')), ['Visual Studio Code']);
assert.deepEqual(titles(rankLocal([], apps, 'ORG.IDE')), ['Code']);
assert.deepEqual(titles(rankLocal([], apps, 'com.microsoft.code.desktop')), ['Visual Studio Code']);
assert.deepEqual(titles(rankLocal([], apps, 'code.desktop')), ['Visual Studio Code']);
assert.deepEqual(rankLocal([], apps, 'desktop'), []);
const doc = win('项目总结 — 2026', 'w1', 90, '文档编辑器');
assert.deepEqual(titles(rankLocal([doc], [], '编辑  项目')), [doc.title]);
assert.deepEqual(rankLocal([doc], [], '项目 缺失'), []);
assert.equal(keyOf(doc), keyOf({ ...doc, title: '已重命名' }));
assert.notEqual(keyOf(doc), keyOf(app(doc.title, doc.windowId)));
assert.deepEqual(rankLocal([doc, { ...doc, windowId: 'w2', lastActive: 100 }], [], '项目')
    .map(row => row.windowId), ['w2', 'w1']);

const files = [
    file('/Desktop/code', 980),
    file('/Desktop/code.pdf', 830),
    file('/Documents/code.pdf', 830),
    file('/Pictures/code.png', 822),
    file('/Other/barcode.png', 580),
    file('/code/a.txt', 380)
];
const picks = { [keyOf(files[3])]: { count: 5, last: 40 },
    [keyOf(files[4])]: { count: 1000, last: 50 } };
assert.notEqual(keyOf(files[1]), keyOf(files[2]));
assert.deepEqual(merge([], files, {}), files);
assert.deepEqual(merge([], files, picks), [files[0], files[3], files[1], files[2], files[4], files[5]]);
const local = rankLocal([win('Code', 'code', 70)], apps, 'code', mostUsed);
const combined = merge(local, files, mostUsed);
assert.deepEqual(combined.slice(0, 3).map(row => row.kind), ['window', 'app', 'file']);
assert.equal(combined[combined.length - 1].path, '/code/a.txt');
assert.deepEqual(merge(local, files, mostUsed), combined);
assert.equal(apps[0].score, undefined);
assert.equal(files[3].score, 822);
const lastPick = { [keyOf(files[1])]: { count: 1, last: 10 },
    [keyOf(files[2])]: { count: 1, last: 20 } };
assert.equal(merge([], files, lastPick)[1], files[2]);
console.log('PASS: search match tiers, multi-word queries, recent windows, stable IDs and session choices');
