"""Real keyboard and pointer input for tests running in a private KWin.

TestEvent delivers events inside the client, so the compositor never sees them:
popup grabs, keyboard focus and shortcuts stay untested, and Qt refuses to grab
for a client that has had no input at all. This talks to KWin's own
org_kde_kwin_fake_input instead, with nothing but the standard library. KWin
must run with KWIN_WAYLAND_NO_PERMISSION_CHECKS=1; never point this at a user's
session.

A fixture asks for input by logging a line of commands, which drive() replays:

    console.log("INPUT move 200 30 click right key down key enter")
"""
import os
from pathlib import Path
import queue
import re
import socket
import struct
import subprocess
import threading
import time

KEYS = {'escape': 1, 'enter': 28, 'a': 30, 'b': 48, 'space': 57, 'home': 102, 'up': 103,
        'left': 105, 'right': 106, 'end': 107, 'down': 108}
BUTTONS = {'left': 0x110, 'right': 0x111}
INTERFACE = 'org_kde_kwin_fake_input'
DISPLAY = 1


def _string(text):
    data = text.encode() + b'\0'
    return struct.pack('=I', len(data)) + data + b'\0' * (-len(data) % 4)


class FakeInput:
    """Holds the devices for as long as it is open, as KWin drops them with the client."""

    def __init__(self, env):
        self._socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self._socket.settimeout(5)
        self._socket.connect(str(Path(env['XDG_RUNTIME_DIR']) / env['WAYLAND_DISPLAY']))
        self._buffer = b''
        self._last_id = DISPLAY
        self._global = None
        self._registry = self._new_id()
        self._send(DISPLAY, 1, struct.pack('=I', self._registry))
        self._roundtrip()
        if self._global is None:
            raise AssertionError(f'KWin does not offer {INTERFACE}; is KWIN_WAYLAND_NO_PERMISSION_CHECKS set?')
        self._input = self._new_id()
        self._send(self._registry, 0, struct.pack('=I', self._global) + _string(INTERFACE)
                   + struct.pack('=II', 4, self._input))
        self._send(self._input, 0, _string('kos-tests') + _string('regression tests'))
        self._roundtrip()

    def close(self):
        self._socket.close()

    def _new_id(self):
        # The protocol wants ids handed out without gaps.
        self._last_id += 1
        return self._last_id

    def _send(self, target, opcode, payload=b''):
        self._socket.sendall(struct.pack('=II', target, (8 + len(payload)) << 16 | opcode) + payload)

    def _message(self):
        while True:
            if len(self._buffer) >= 8:
                target, word = struct.unpack('=II', self._buffer[:8])
                size = word >> 16
                if len(self._buffer) >= size:
                    payload, self._buffer = self._buffer[8:size], self._buffer[size:]
                    return target, word & 0xffff, payload
            data = self._socket.recv(65536)
            if not data:
                raise AssertionError('KWin closed the fake input connection')
            self._buffer += data

    def _roundtrip(self):
        """Return once KWin has handled everything sent so far."""
        callback = self._new_id()
        self._send(DISPLAY, 0, struct.pack('=I', callback))
        while True:
            target, opcode, payload = self._message()
            if target == callback:
                break
            if target == DISPLAY and opcode == 0:
                raise AssertionError(f'KWin rejected fake input: {payload[12:]!r}')
            if target == self._registry and opcode == 0:
                name, length = struct.unpack('=II', payload[:8])
                if payload[8:8 + length - 1].decode() == INTERFACE:
                    self._global = name

    def move(self, x, y):
        self._send(self._input, 9, struct.pack('=ii', round(float(x) * 256), round(float(y) * 256)))
        self._roundtrip()

    def click(self, button):
        self._press(2, BUTTONS[button])

    def key(self, name):
        self._press(10, KEYS[name])

    def _press(self, opcode, code):
        for state in (1, 0):
            self._send(self._input, opcode, struct.pack('=II', code, state))
            self._roundtrip()
            time.sleep(0.02)

    def replay(self, commands):
        words = iter(commands.split())
        for word in words:
            if word == 'move':
                self.move(next(words), next(words))
            elif word == 'click':
                self.click(next(words))
            elif word in ('down', 'up'):
                # Hold until the fixture observes pressAndHold, independent of
                # the desktop's hold interval or the runner's rendering speed.
                button = BUTTONS[next(words)]
                self._send(self._input, 2, struct.pack('=II', button, int(word == 'down')))
                self._roundtrip()
            elif word == 'key':
                self.key(next(words))
            else:
                raise AssertionError(f'unknown input command {word!r}')


def drive(command, env, timeout):
    """Run a fixture, replaying the input it asks for; return its status and output."""
    devices = FakeInput(env)
    process = subprocess.Popen(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               text=True, errors='replace')
    lines = queue.Queue()

    def read():
        for line in process.stdout:
            lines.put(line)
        lines.put(None)

    threading.Thread(target=read, daemon=True).start()
    output = []
    deadline = time.monotonic() + timeout
    try:
        while True:
            try:
                line = lines.get(timeout=max(0, deadline - time.monotonic()))
            except queue.Empty:
                raise AssertionError(f'fixture timed out after {timeout}s\n' + ''.join(output)) from None
            if line is None:
                return process.wait(timeout=5), ''.join(output)
            output.append(line)
            request = re.search(r'\bINPUT (.+)', line)
            if request:
                devices.replay(request[1])
    finally:
        devices.close()
        if process.poll() is None:
            process.kill()
            process.wait()


def allow_fake_input():
    """Let the private KWin this process is about to start accept fake input."""
    os.environ['KWIN_WAYLAND_NO_PERMISSION_CHECKS'] = '1'
