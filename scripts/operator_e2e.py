#!/usr/bin/env python3
"""End-to-end check of the operator console: attach tapes, BOOT the
diagnostic ROM, feed the echo phase, let the copy run to HLT, then
SHOW and QUIT. Drives the real `ruddy` binary over pipes with timed
writes, the way an interactive operator would.
Usage: operator_e2e.py <path-to-ruddy> <path-to-diag.rom>
Exit 0 on success.
"""
import subprocess, sys, time, os, random

ruddy, rom = sys.argv[1], sys.argv[2]
work = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tapes")
work = os.path.normpath(work)
os.makedirs(work, exist_ok=True)

data = bytes(random.Random(99).randrange(256) for _ in range(300))
data = b"\x00\xff" + data[2:]
with open(os.path.join(work, "e2e-in.foc"), "wb") as f:
    f.write(data)
out_path = os.path.join(work, "e2e-out.foc")
if os.path.exists(out_path):
    os.remove(out_path)

p = subprocess.Popen([ruddy, "--rom", rom, "--tapes", work],
                     stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     stderr=subprocess.STDOUT)
transcript = b""

_mark = 0
def wait_for(marker, timeout=10):
    global transcript, _mark
    end = time.time() + timeout
    while marker not in transcript[_mark:]:
        if time.time() > end:
            raise SystemExit(f"TIMEOUT waiting for {marker!r}; got:\n{transcript!r}")
        chunk = os.read(p.stdout.fileno(), 1)
        if not chunk:
            raise SystemExit(f"EOF waiting for {marker!r}; got:\n{transcript!r}")
        transcript += chunk
    _mark = transcript.index(marker, _mark) + len(marker)

def send(text):
    p.stdin.write(text.encode()); p.stdin.flush()
    time.sleep(0.2)

try:
    wait_for(b"ruddy> ")
    send("attach ptr e2e-in.foc\n")
    wait_for(b"ruddy> ")
    send("attach ptp e2e-out.foc\n")
    wait_for(b"ruddy> ")
    send("boot\n")
    wait_for(b"ECHO: ")
    send("HELLO\r")
    wait_for(b"DONE")
    wait_for(b"Guest halted")
    wait_for(b"ruddy> ")
    send("show ptr\n")
    wait_for(b"ruddy> ")
    assert b"position 300" in transcript, transcript
    assert b"EOF" in transcript, transcript
    send("quit\n")
    p.wait(timeout=5)
finally:
    if p.poll() is None:
        p.kill()

with open(out_path, "rb") as f:
    copied = f.read()
assert copied == data, "operator-run tape copy differs from input"
assert b"ECHO: HELLO" in transcript
print("OPERATOR E2E PASSED: boot, echo, 300-byte copy byte-for-byte, SHOW PTR, quit")
