// Qt reports the Enter key of the number pad as a key of its own. Whoever
// handles Return must handle it too, or it does nothing there.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('../..', import.meta.url));
const files = ['shell/desktop', 'apps', 'shared/qml', 'widgets'].flatMap(directory =>
    readdirSync(repo + directory, { recursive: true })
        .filter(name => name.endsWith('.qml')).map(name => `${directory}/${name}`));
const count = (text, name) => text.split(`Keys.${name}:`).length - 1;
let handlers = 0;
for (const file of files) {
    const text = readFileSync(repo + file, 'utf8');
    handlers += count(text, 'onReturnPressed');
    assert.equal(count(text, 'onEnterPressed'), count(text, 'onReturnPressed'),
        `${file}: Keys.onReturnPressed without Keys.onEnterPressed`);
}
assert.ok(handlers > 10, `${handlers} handlers found`);
console.log(`keypad Enter: ${handlers} handlers ok`);
