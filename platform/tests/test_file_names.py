#!/usr/bin/env python3
"""Names that kos-platform gives to copied, moved and created files."""
import os
from pathlib import Path
import shutil
import sys
import tempfile

from test_file_copy import kill_daemon, request, start_daemon


def main():
    root = Path(tempfile.mkdtemp(prefix='p-', dir='/tmp'))
    process = None
    try:
        desk = root / 'desk'
        other = root / 'other'
        desk.mkdir()
        other.mkdir()
        process, output, ready = start_daemon(os.path.abspath(sys.argv[1]), str(root))
        assert ready, output
        endpoint = str(root / 'kos-platform.sock')

        def call(operation, **payload):
            reply = request(endpoint, operation, operation, payload)
            assert reply['ok'], reply
            return reply['result']

        def transfer(name, mode, destination=desk):
            result = call('file.transfer', paths=[str(desk / name)], destination=str(destination), mode=mode)
            return [Path(path).name for path in result['paths']]

        for name in ('a.txt', 'a.tar.gz', 'B.TAR.GZ', '.bashrc', 'README', 'notes.v2'):
            (desk / name).write_text(name)
        for name in ('v1.0', 'photos.jpg'):
            (desk / name).mkdir()
            (desk / name / 'inside').write_text(name)
        for name, copy in (('a.txt', 'a (copy 1).txt'), ('a.tar.gz', 'a (copy 1).tar.gz'),
                           ('B.TAR.GZ', 'B (copy 1).TAR.GZ'), ('.bashrc', '.bashrc (copy 1)'),
                           ('README', 'README (copy 1)'), ('notes.v2', 'notes (copy 1).v2'),
                           ('v1.0', 'v1.0 (copy 1)'), ('photos.jpg', 'photos.jpg (copy 1)')):
            assert transfer(name, 'copy') == [copy], (name, sorted(os.listdir(desk)))
        assert (desk / 'v1.0 (copy 1)' / 'inside').read_text() == 'v1.0'
        assert transfer('a.txt', 'copy') == ['a (copy 2).txt']

        # Cut and pasted into the folder it is in, a file must keep its name.
        (root / 'link').symlink_to(desk)
        before = sorted(os.listdir(desk))
        assert transfer('a.txt', 'move') == ['a.txt']
        assert transfer('v1.0', 'move', root / 'link') == ['v1.0']
        assert sorted(os.listdir(desk)) == before
        # Into another folder it still moves, past a file with the same name.
        (other / 'a.txt').write_text('other')
        assert transfer('a.txt', 'move', other) == ['a (copy 1).txt']
        assert not (desk / 'a.txt').exists() and (other / 'a.txt').read_text() == 'other'

        def create(kind, **payload):
            path = Path(call('file.create-' + kind, directory=str(other), **payload)['path'])
            assert path.parent == other and (path.is_dir() if kind == 'folder' else path.is_file())
            return path.name

        assert [create('folder') for _ in range(3)] == ['untitled folder', 'untitled folder 2', 'untitled folder 3']
        assert [create('file') for _ in range(2)] == ['untitled file.txt', 'untitled file 2.txt']
        assert [create('folder', name='新建文件夹') for _ in range(2)] == ['新建文件夹', '新建文件夹 2']
        for name in ('../escape', 'a/b', '..'):
            reply = request(endpoint, 'bad', 'file.create-folder', {'directory': str(other), 'name': name})
            assert not reply['ok'] and reply['error']['code'] == 'invalid-path', reply
        print('file names: copies, new files and a paste into the same folder passed')
    finally:
        if process:
            kill_daemon(process)
        shutil.rmtree(root, ignore_errors=True)


if __name__ == '__main__':
    main()
