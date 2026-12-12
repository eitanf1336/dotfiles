#!/usr/bin/env python3
"""Paste text into a Claude bg session via `claude attach <id>` and press Enter, then detach.
usage: inject.py <session-id-prefix> <text-file>"""
import os, pty, sys, time, select, signal
sid, path = sys.argv[1], sys.argv[2]
text = open(path).read().replace('\r', '')
pid, fd = pty.fork()
if pid == 0:
    os.environ['TERM'] = 'xterm-256color'
    os.execvp('claude', ['claude', 'attach', sid])
def drain(t):
    end = time.time() + t
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: os.read(fd, 65536)
            except OSError: return
drain(4)
os.write(fd, b'\x1b[200~' + text.encode() + b'\x1b[201~')
drain(1.5)
os.write(fd, b'\r')
drain(2)
os.kill(pid, signal.SIGTERM)
