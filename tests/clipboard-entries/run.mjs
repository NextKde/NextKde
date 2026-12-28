// The clipboard service against a daemon that only exists here: what the panel
// shows and asks for when entries look alike or have no preview.
import assert from 'node:assert/strict';
import { copyFileSync, mkdtempSync, rmSync, symlinkSync } from 'node:fs';
import { createServer } from 'node:net';
import { spawn } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('../..', import.meta.url));
const dir = mkdtempSync(join(tmpdir(), 'kos-clip-'));

// Two full-screen screenshots: cliphist describes both in the same words.
const same = '[[ binary data 2 MiB png 1920x1080 ]]';
const history = [`9\t${same}`, `8\t${same}`, '7\t[[ binary data 9 KiB webp 64x64 ]]',
    '6\t[[ binary data 7 KiB png 64x64 ]]', '5\t[[ binary data 5 KiB png 32x32 ]]', '4\tplain text'];
const pinOf = record => record.split('\t')[0].padStart(16, '0');
let pinned = [{ pinId: pinOf(history[1]), isImage: true, preview: same, thumbnailPath: '' }];
const asked = [];
const answers = {
    'clipboard.history.list': () => ({ stdout: history.join('\n') + '\n' }),
    'clipboard.pinned.list': () => ({ items: pinned }),
    'clipboard.pinned.id': ({ record }) => ({ pinId: pinOf(record) }),
    'clipboard.pinned.add': ({ record, preview }) => {
        pinned = [...pinned, { pinId: pinOf(record), isImage: true, preview, thumbnailPath: '' }];
        return {};
    },
    'clipboard.pinned.remove': ({ pinId }) => {
        pinned = pinned.filter(item => item.pinId !== pinId);
        return {};
    },
    // The webp picture cannot be drawn.
    'clipboard.thumb': ({ record }) => record === history[2] ? null
        : { path: `/thumb/${record.split('\t')[0]}.png` },
    'clipboard.history.copy': () => ({}),
    'clipboard.pinned.copy': () => ({}),
};
const server = createServer(socket => {
    let buffer = '';
    socket.on('error', () => {});
    socket.on('data', data => {
        buffer += data;
        const lines = buffer.split('\n');
        buffer = lines.pop();
        for (const line of lines.filter(Boolean)) {
            const { requestId, operation, payload } = JSON.parse(line);
            asked.push([operation, payload]);
            const result = answers[operation]?.(payload ?? {});
            const answer = result ? { ok: true, result }
                : { ok: false, error: { code: 'unavailable', message: '', retryable: false } };
            setTimeout(() => socket.write(JSON.stringify({ version: 1, requestId, ...answer }) + '\n'), 5);
        }
    });
});

try {
    copyFileSync(new URL('shell.qml', import.meta.url), join(dir, 'shell.qml'));
    for (const part of ['desktop', 'shared', 'Kos'])
        symlinkSync(join(repo, 'shell', part), join(dir, part), 'dir');
    const socket = join(dir, 'platform.sock');
    await new Promise(resolve => server.listen(socket, resolve));
    const shell = spawn(process.argv[2] || 'quickshell', ['-p', dir], {
        timeout: 15000,
        env: { ...process.env, QT_QPA_PLATFORM: 'offscreen', QT_QUICK_BACKEND: 'software',
            XDG_CONFIG_HOME: join(dir, 'config'), XDG_STATE_HOME: join(dir, 'state'),
            KOS_PLATFORM_SOCKET: socket, KOS_DATA_SOCKET: join(dir, 'absent-data.sock') },
    });
    let output = '';
    shell.stdout.on('data', data => output += data);
    shell.stderr.on('data', data => output += data);
    await new Promise(resolve => shell.on('close', resolve));
    assert.doesNotMatch(output, /FAIL |ReferenceError|TypeError|Binding loop/, output);
    assert.match(output, /CLIPBOARD_ENTRIES_PASS/, output);
    const of = operation => asked.filter(([name]) => name === operation).map(([, payload]) => payload);
    assert.deepEqual(of('clipboard.history.copy'), [{ record: history[0] }],
        'a history entry is copied from the history');
    console.log('Clipboard entries: look-alikes and previews passed');
} finally {
    server.close();
    rmSync(dir, { recursive: true, force: true });
}
