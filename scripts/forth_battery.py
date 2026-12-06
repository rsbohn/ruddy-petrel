#!/usr/bin/env python3
"""F1 battery for FORTH/86: boot the Forth ROM in the emulator, run a
series of console lines, and check each line's output before the next
OK prompt. Covers the 37 primitives through the interpreter: stack
words, arithmetic, colon definitions, VARIABLE/CONSTANT, DO..LOOP and
+LOOP (including the start==limit skip), HEX/DECIMAL, unknown-word
error, TAPE@ with no tape mounted, and BYE halting the guest.

Usage: forth_battery.py <path-to-ruddy> <path-to-forth.rom>
Exit 0 on success.
"""
import subprocess, sys, time, os

ruddy, rom = sys.argv[1], sys.argv[2]
work = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tapes")
work = os.path.normpath(work)
os.makedirs(work, exist_ok=True)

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
    idx = transcript.index(marker, _mark) + len(marker)
    segment = transcript[_mark:idx]
    _mark = idx
    return segment

def send(text):
    p.stdin.write(text.encode()); p.stdin.flush()
    time.sleep(0.15)

checks = 0
def check(line, expect):
    """Send one Forth line, wait for the next OK, look for expect in between."""
    global checks
    send(line + "\r")
    seg = wait_for(b"OK ")
    assert expect.encode() in seg, \
        f"line {line!r}: expected {expect!r} in output segment {seg!r}"
    checks += 1

try:
    wait_for(b"ruddy> ")
    send("boot\n")
    seg = wait_for(b"OK ")
    assert b"FORTH/86 V0.1" in seg, seg
    checks += 1

    check("1 2 + .", "3 ")
    check("5 DUP * .", "25 ")
    check("2 3 OVER . . .", "2 3 2 ")
    check("10 3 - .", "7 ")
    check("10 3 MOD .", "1 ")
    check("10 3 / .", "3 ")
    check("-42 .", "-42 ")
    check("65535 1 UM+ . .", "1 0 ")
    check("255 0 16 UM/MOD . .", "15 15 ")
    check("1 0< .", "0 ")
    check("-1 0< .", "-1 ")
    check("5 5 = .", "-1 ")
    check("5 6 = .", "0 ")
    check("3 4 < .", "-1 ")
    check("3 4 > .", "0 ")

    check(": DBL DUP + ;", "OK ")
    check("21 DBL .", "42 ")
    check(": SQ DUP * ;", "OK ")
    check("9 SQ .", "81 ")
    check("21 ' DBL EXECUTE .", "42 ")

    check("VARIABLE X", "OK ")
    check("42 X !", "OK ")
    check("X @ .", "42 ")
    check("7 CONSTANT SEVEN", "OK ")
    check("SEVEN .", "7 ")
    check("HERE HERE - .", "0 ")

    check(": COUNT5 5 0 DO I . LOOP ;", "OK ")
    check("COUNT5", "0 1 2 3 4 ")
    check(": SKIP5 5 5 DO I . LOOP 77 ;", "OK ")
    check("SKIP5 .", "77 ")
    check(": SUM10 0 11 1 DO I + LOOP ;", "OK ")
    check("SUM10 .", "55 ")
    check(": PL2 0 10 0 DO I + 2 +LOOP ;", "OK ")
    check("PL2 .", "20 ")

    check("HEX FF .", "FF ")
    check("DECIMAL", "OK ")
    check("255 .", "255 ")
    check("( A COMMENT ) 99 .", "99 ")
    check("72 EMIT 73 EMIT", "HI")
    check("?RX .", "0 ")
    check("TAPE@ .", "0 ")
    check("BOGUS", "BOGUS ?")
    check("WORDS", "DUP")

    send("BYE\r")
    wait_for(b"Guest halted")
    wait_for(b"ruddy> ")
    checks += 1
    send("quit\n")
    p.wait(timeout=5)
finally:
    if p.poll() is None:
        p.kill()

print(f"FORTH F1 BATTERY PASSED: banner, {checks} checks, BYE halt")
