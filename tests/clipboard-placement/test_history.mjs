import assert from 'node:assert/strict';
import { clearAction, parseHistory } from '../../shell/desktop/modules/quicksearch/ClipboardHistory.mjs';

const rows = Array.from({ length: 60 }, (_, i) => `${60 - i}\tentry ${i}\n`);
const full = parseHistory(rows.slice(0, 50).join(''), 50);
assert.equal(full.entries.length, 50);
assert.equal(full.truncated, false);
assert.deepEqual(parseHistory(rows.join(''), 50), { entries: full.entries, truncated: true });
assert.equal(parseHistory(rows.join(''), 100).truncated, false);
assert.deepEqual(parseHistory('', 50), { entries: [], truncated: false });
assert.equal(parseHistory('3\t  \n2\tshown\n', 50).truncated, true);

const image = '2\t[[ binary data 123 KiB png 1920x1080 ]]';
const text = '1\t screenshot.png ';
assert.deepEqual(parseHistory(`${image}\n${text}\n`, 2).entries, [
    { id: '2', preview: image.slice(2), record: image, isImage: true },
    { id: '1', preview: 'screenshot.png', record: text, isImage: false },
]);

for (const truncated of [true, false]) {
    for (const query of ['', ' \t ']) {
        assert.equal(clearAction('clipboard', 50, false, query, truncated), truncated ? 'confirm' : 'clear');
        assert.equal(clearAction('clipboard', 1, true, query, truncated), 'hidden');
    }
    assert.equal(clearAction('clipboard', 1, false, ' entry ', truncated), 'hidden');
    assert.equal(clearAction('clipboard', 0, false, '', truncated), 'hidden');
    for (const mode of ['app', 'window'])
        assert.equal(clearAction(mode, 1, false, '', truncated), 'hidden');
}
