#!/usr/bin/env python3
"""Click the input method button and its menu while a stand-in daemon answers like Fcitx with Rime."""
import json
from pathlib import Path
import socketserver
import sys
import threading

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'support'))
from input_fixture import main  # noqa: E402

operations = []


def entry(name, label, menu=False):
    return {'id': '/Fcitx/' + name, 'label': label, 'shortText': '', 'icon': '', 'isMenu': menu}


KEYBOARD = {'imLabel': 'en', 'imName': 'Keyboard - English (US)', 'properties': []}
RIME = {'imLabel': '朙', 'imName': '中州韵 · 朙月拼音', 'properties': [
    entry('im', '朙月拼音', True), entry('fcitx-rime-im', '朙月拼音', True),
    entry('fcitx-rime-full_shape', '半角')]}
SCHEMAS = [{'id': '/Fcitx/' + name, 'text': text, 'icon': '', 'isMenu': False}
           for name, text in [('fcitx-rime-schema-luna', '朙月拼音 简化字'), ('fcitx-rime-deploy', '重新部署')]]


class Daemon(socketserver.StreamRequestHandler):
    def send(self, **message):
        self.wfile.write(json.dumps(message).encode() + b'\n')

    def state(self, values):
        self.send(event='inputmethod.state', payload={'userEnabled': True, 'enabled': True, **values})

    def handle(self):
        for line in self.rfile:
            request = json.loads(line)
            operation, payload = request['operation'], request.get('payload') or {}
            self.send(version=1, requestId=request['requestId'], ok=True, result={})
            if operation == 'inputmethod.subscribe':
                self.state(KEYBOARD)
            elif operation == 'inputmethod.toggle':
                operations.append('toggle')
                self.state(RIME)
            elif operation == 'inputmethod.trigger-property':
                operations.append(payload['property'])
                if payload['property'] == '/Fcitx/fcitx-rime-im':
                    self.send(event='inputmethod.menu', payload={'items': SCHEMAS})


def serve(path):
    server = socketserver.ThreadingUnixStreamServer(path, Daemon)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()


if __name__ == '__main__':
    main(__file__, 'INPUT_METHOD_BADGE_PASS', serve)
    if operations:  # Only the run inside the private compositor has a daemon.
        assert operations == ['toggle', '/Fcitx/fcitx-rime-im', '/Fcitx/fcitx-rime-deploy',
                              '/Fcitx/fcitx-rime-full_shape'], operations
