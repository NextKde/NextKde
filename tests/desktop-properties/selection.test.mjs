import assert from 'node:assert/strict';
import {targets} from '../../shell/desktop/modules/deskcenter/DesktopProperties.mjs';

const first = {path: '/桌面/中文 #1.txt'};
const second = {path: '/桌面/Folder'};
const launcher = {path: '/桌面/App.desktop'};
assert.deepEqual(targets(first, [], '/桌面'), [first.path]);
assert.deepEqual(targets(first, [first, second], '/桌面'), [first.path, second.path]);
assert.deepEqual(targets(launcher, [first, second], '/桌面'), [launcher.path]);
assert.deepEqual(targets(first, [first, first, null, {}], '/桌面'), [first.path]);
assert.deepEqual(targets(null, [first], '/桌面'), ['/桌面']);
assert.deepEqual(targets(null, [], ''), []);
const selected = [first, second];
const snapshot = targets(first, selected, '/桌面');
selected.splice(0, 2, launcher);
first.path = '/桌面/replaced.txt';
assert.deepEqual(snapshot, ['/桌面/中文 #1.txt', '/桌面/Folder']);
console.log('Desktop properties: clicked item, multi-selection, background and immutable targets passed');
