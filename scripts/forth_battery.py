#!/usr/bin/env python3
"""FORTH/86 battery (F1+F2+F3+F4): boot the Forth ROM in the emulator, run a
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

    # ---- F2: stack and arithmetic glossary ----
    def check_out(line, expect):
        """Like check, but ignores the echoed input line itself, so
        expected text that also appears in the source cannot pass."""
        global checks
        send(line + "\r")
        seg = wait_for(b"OK ")
        body = seg.split(b"\r\n", 1)[1] if b"\r\n" in seg else seg
        assert expect.encode() in body, \
            f"line {line!r}: expected {expect!r} in output {body!r}"
        checks += 1

    check("1 2 3 ROT . . .", "1 3 2 ")
    check("1 2 3 -ROT . . .", "2 1 3 ")
    check("5 ?DUP . .", "5 5 ")
    check("0 ?DUP .", "0 ")
    check("3 4 2DUP . . . .", "4 3 4 3 ")
    check("1 2 3 4 2DROP . .", "2 1 ")
    check("1 2 3 4 2SWAP . . . .", "2 1 4 3 ")
    check("0 NOT .", "-1 ")
    check("5 NOT .", "0 ")
    check("5 0> .", "-1 ")
    check("-5 0> .", "0 ")
    check("10 2+ .", "12 ")
    check("10 2- .", "8 ")
    check("-7 ABS .", "7 ")
    check("7 ABS .", "7 ")
    check("3 9 MIN .", "3 ")
    check("9 3 MIN .", "3 ")
    check("3 9 MAX .", "9 ")
    check("9 3 MAX .", "9 ")
    check("17 5 /MOD . .", "3 2 ")
    check("6 7 2 */ .", "21 ")
    check("17 3 2 */MOD . .", "25 1 ")
    check("1 -1 U< .", "-1 ")
    check("-1 1 U< .", "0 ")
    check("-1 1 U> .", "-1 ")
    check("3 4 U* . .", "0 12 ")
    check("100 0 7 U/ .", "14 ")
    check("VARIABLE V2", "OK ")
    check("10 V2 ! 5 V2 +! V2 @ .", "15 ")
    check("BASE @ .", "10 ")
    check("HEX BASE @ DECIMAL .", "16 ")

    # ---- F2: memory and string words ----
    check("HERE 65 C, HERE 66 C, HERE 67 C,", "OK ")
    check("HERE 3 - HERE 20 + 3 CMOVE", "OK ")
    check_out("HERE 20 + 3 TYPE", "ABC")
    check("HERE 4 + 3 88 FILL HERE 4 + 3 TYPE", "XXX")
    check("HERE 3 C, HERE 65 C, HERE 66 C, HERE 67 C,", "OK ")
    check_out("HERE 4 - COUNT TYPE", "ABC")
    check_out("65 EMIT 3 SPACES 66 EMIT", "A   B")
    check_out("32 WORD HELLO COUNT TYPE", "HELLO")
    check("32 WORD DUP FIND SWAP DROP .", "-1 ")
    check("32 WORD ZZZQQ FIND . .", "0 ")

    # ---- F2: pictured output ----
    check_out("200 55 + 0 <# #S #> TYPE", "255")
    check_out("20 8 + 0 <# # #> TYPE", "8")
    check_out("99 1+ 0 <# #S #> TYPE", "100")
    check("-255 .", "-255 ")
    check("200 55 + HEX 0 <# #S #> TYPE DECIMAL", "FF")

    # ---- F2: control structures ----
    check(": SIGNUM DUP 0< IF DROP -1 ELSE DUP 0> IF DROP 1 ELSE DROP 0 THEN THEN ;", "OK ")
    check("-5 SIGNUM .", "-1 ")
    check("5 SIGNUM .", "1 ")
    check("0 SIGNUM .", "0 ")
    check(": ABS2 DUP 0< IF NEGATE THEN ;", "OK ")
    check("-9 ABS2 .", "9 ")
    check(": CDOWN BEGIN DUP . 1- DUP 0= UNTIL DROP ;", "OK ")
    check("3 CDOWN", "3 2 1 ")
    check(": WTEST BEGIN DUP 0> WHILE DUP . 1- REPEAT DROP ;", "OK ")
    check("3 WTEST", "3 2 1 ")
    check(": ATEST 0 BEGIN 1+ DUP . DUP 3 = IF EXIT THEN AGAIN ;", "OK ")
    check("ATEST", "1 2 3 ")
    check(".", "3 ")
    check(": LTEST 10 0 DO I . I 3 = IF LEAVE THEN LOOP 99 ;", "OK ")
    check("LTEST .", "0 1 2 3 99 ")
    check(": NEST 3 0 DO 5 0 DO I 2 = IF LEAVE THEN I . LOOP 77 . LOOP ;", "OK ")
    check("NEST", "0 1 77 0 1 77 0 1 77 ")
    check(": JTEST 3 0 DO 2 0 DO J . LOOP LOOP ;", "OK ")
    check("JTEST", "0 0 1 1 2 2 ")

    # ---- F2: strings, tick, forget, dump ----
    check_out('." HELLO"', "HELLO")
    check(': GREET ." HI THERE" ;', "OK ")
    check("GREET", "HI THERE")
    check_out(".( NOTE)", "NOTE")
    check(": TICKTEST ' DBL ;", "OK ")
    check("21 TICKTEST EXECUTE .", "42 ")
    check(": TEMPW 123 ;", "OK ")
    check("TEMPW .", "123 ")
    check("FORGET TEMPW", "OK ")
    check("TEMPW", "TEMPW ?")
    check(": TEMPW 456 ;", "OK ")
    check("TEMPW .", "456 ")
    check("HERE 171 C, HERE 1- 1 DUMP", "AB")

    # ---- F2: error checks (?STACK / ?FULL recover) ----
    check(". . . . . . . . . . . .", "?STACK")
    check("1 2 + .", "3 ")
    check("HERE 50000 ALLOT", "?FULL")
    check("1 2 + .", "3 ")

    # ---- F3: tape LOAD ----
    def op_stop():
        send("\x05")
        wait_for(b"ruddy> ")

    def op_cmd(cmd):
        send(cmd + "\n")
        return wait_for(b"ruddy> ")

    def op_resume():
        send("continue\n")
        time.sleep(1.0)

    def attach_ptr(name):
        op_stop(); op_cmd("attach ptr " + name); op_resume()

    def detach_ptr():
        op_stop(); op_cmd("detach ptr"); op_resume()

    def show_ptr_eof(expect_pos):
        global checks
        op_stop()
        seg = op_cmd("show ptr")
        assert ("position " + str(expect_pos)).encode() in seg, seg
        assert b"EOF" in seg, seg
        checks += 1
        op_resume()

    check("LOAD", "?TAPE")
    check("65 TAPE!", "?TAPE")
    check("16 P@ .", "0 ")
    check("24 P@ .", "0 ")

    prog = b"\\ F3 SOURCE TAPE\r\n: CUBE DUP DUP * * ;\n( PAREN COMMENT ) : SEVEN 7 ;\r\n: BIG\n DUP * ( SQUARE IT )\n 10 * ;\n: GREET .\" LOADED\" ;\nGREET\n"
    with open(os.path.join(work, "forth_prog.tape"), "wb") as f:
        f.write(prog)
    attach_ptr("forth_prog.tape")
    check("16 P@ .", "3 ")
    send("LOAD\r")
    seg = wait_for(b"OK ")
    assert b"LOADED" in seg, seg
    checks += 1
    show_ptr_eof(len(prog))
    check("5 CUBE .", "125 ")
    check("SEVEN .", "7 ")
    check("5 BIG .", "250 ")
    check("GREET", "LOADED")
    detach_ptr()

    errt = b": OKW 111 ;\nOKW .\nNOSUCHWORD\n: LATE 222 ;\n"
    err_pos = len(b": OKW 111 ;\nOKW .\nNOSUCHWORD\n")
    with open(os.path.join(work, "forth_err.tape"), "wb") as f:
        f.write(errt)
    attach_ptr("forth_err.tape")
    send("LOAD\r")
    seg = wait_for(b"OK ")
    assert b"111 " in seg, seg
    assert b"NOSUCHWORD ?" in seg, seg
    assert b"TAPE LINE 3" in seg, seg
    checks += 1
    op_stop()
    seg = op_cmd("show ptr")
    assert ("position " + str(err_pos)).encode() in seg, seg
    checks += 1
    op_resume()
    check("OKW .", "111 ")
    check("LATE", "LATE ?")
    check("1 2 + .", "3 ")
    detach_ptr()
    check("LOAD", "?TAPE")

    # ---- F4: binary SAVE / RESTORE ----
    import binascii, re, struct
    def attach_ptp(name):
        path = os.path.join(work, name)
        if os.path.exists(path):
            os.remove(path)
        op_stop(); op_cmd("attach ptp " + name); op_resume()
    def detach_ptp():
        op_stop(); op_cmd("detach ptp"); op_resume()
    def show_ptp_pos(expect_pos):
        global checks
        op_stop()
        seg = op_cmd("show ptp")
        assert ("position " + str(expect_pos)).encode() in seg, seg
        checks += 1
        op_resume()
    def run_save():
        send("SAVE\r")
        seg = wait_for(b"OK ")
        m = re.search(rb"(\d+) BYTES", seg)
        assert m, seg
        return int(m.group(1))
    def run_restore(expect):
        global checks
        send("RESTORE\r")
        seg = wait_for(b"OK ")
        assert expect.encode() in seg, seg
        checks += 1
        return seg

    check("SAVE", "?TAPE")
    check("RESTORE", "?TAPE")
    check(": SQ DUP * ;", "OK ")
    check(": ANSWER 42 ;", "OK ")
    check("VARIABLE CNT", "OK ")
    check("7 CNT !", "OK ")
    attach_ptp("forth_img1.tape")
    total1 = run_save(); checks += 1
    show_ptp_pos(total1)
    detach_ptp()
    img1 = open(os.path.join(work, "forth_img1.tape"), "rb").read()
    assert len(img1) == total1, (len(img1), total1)
    checks += 1
    assert img1[:4] == b"RPF1", img1[:4]
    bid, origin, length, latest, cksum = struct.unpack("<HHHHH", img1[4:14])
    assert length == len(img1) - 16
    assert cksum == binascii.crc_hqx(img1[6:12] + b"\0\0" + img1[16:], 0xFFFF)
    checks += 1
    rombytes = open(rom, "rb").read()
    koff = rombytes.find(b"BID>")
    assert koff >= 0
    rom_bid = rombytes[koff + 4] | (rombytes[koff + 5] << 8)
    assert bid == rom_bid, (bid, rom_bid)
    checks += 1
    # reboot to an empty dictionary, RESTORE, re-run
    op_stop()
    send("boot\n")
    seg = wait_for(b"OK ")
    assert b"FORTH/86 V0.1" in seg, seg
    checks += 1
    check("SQ", "SQ ?")
    attach_ptr("forth_img1.tape")
    run_restore(f"{total1} BYTES")
    check("5 SQ .", "25 ")
    check("ANSWER .", "42 ")
    check("CNT @ .", "7 ")
    # re-punch after restore: byte-identical image
    attach_ptp("forth_img2.tape")
    total2 = run_save(); checks += 1
    assert total2 == total1, (total2, total1)
    detach_ptp()
    img2 = open(os.path.join(work, "forth_img2.tape"), "rb").read()
    assert img2 == img1
    checks += 1
    detach_ptr()
    # ?VER on tampered headers; dictionary must be unchanged
    for name, off in (("forth_bad_magic.tape", 0),
                      ("forth_bad_bid.tape", 4),
                      ("forth_bad_origin.tape", 6)):
        bad = bytearray(img1)
        bad[off] ^= 0xFF
        with open(os.path.join(work, name), "wb") as f:
            f.write(bytes(bad))
        attach_ptr(name)
        run_restore("?VER")
        check("5 SQ .", "25 ")
        detach_ptr()
    # CRC failure: flipped payload byte -> ?TAPE, empty dictionary,
    # kernel intact and console still working
    bad = bytearray(img1)
    bad[-1] ^= 0xFF
    with open(os.path.join(work, "forth_bad_crc.tape"), "wb") as f:
        f.write(bytes(bad))
    attach_ptr("forth_bad_crc.tape")
    run_restore("?TAPE")
    check("SQ", "SQ ?")
    check("1 2 + .", "3 ")
    detach_ptr()
    check("RESTORE", "?TAPE")
    check("SAVE", "?TAPE")
    # ---- F4: integer Mandelbrot benchmark (scale 64, cap 20) ----
    msrc = (
        "\\ MANDELBROT, FIXED POINT SCALE 64\n"
        "VARIABLE XR VARIABLE YR VARIABLE ZR VARIABLE ZI VARIABLE NN\n"
        ": ESC ZR @ ABS 128 > ZI @ ABS 128 > OR\n"
        " ZR @ DUP * ZI @ DUP * + 16384 U> OR ;\n"
        ": MAND 0 ZR ! 0 ZI ! 0 NN !\n"
        " BEGIN ESC NN @ 20 = OR 0= WHILE\n"
        " ZR @ ZI @ * 32 / YR @ +\n"
        " ZR @ DUP * ZI @ DUP * - 64 / XR @ +\n"
        " ZR ! ZI ! 1 NN +! REPEAT NN @ ;\n"
        ": MCH DUP 20 = IF DROP 35 EMIT EXIT THEN\n"
        " DUP 2 < IF DROP 32 EMIT EXIT THEN\n"
        " DUP 4 < IF DROP 46 EMIT EXIT THEN\n"
        " DUP 6 < IF DROP 58 EMIT EXIT THEN\n"
        " DUP 9 < IF DROP 45 EMIT EXIT THEN\n"
        " DUP 12 < IF DROP 61 EMIT EXIT THEN\n"
        " DUP 16 < IF DROP 43 EMIT EXIT THEN\n"
        " DROP 42 EMIT ;\n"
        ": MANDEL -64 64 DO I YR !\n"
        " 65 -128 DO I XR ! MAND MCH 4 +LOOP CR\n"
        " -8 +LOOP ;\n"
    )
    with open(os.path.join(work, "forth_mandel.tape"), "wb") as f:
        f.write(msrc.encode())
    attach_ptr("forth_mandel.tape")
    send("LOAD\r")
    seg = wait_for(b"OK ")
    assert b"TAPE LINE" not in seg, seg
    checks += 1
    detach_ptr()
    def tdiv(a, b):
        q = abs(a) // abs(b)
        return q if (a < 0) == (b < 0) else -q
    def mcount(cr, ci):
        zr = zi = n = 0
        while True:
            esc = abs(zr) > 128 or abs(zi) > 128 or zr * zr + zi * zi > 16384
            if esc or n == 20:
                return n
            nzi = tdiv(zr * zi, 32) + ci
            nzr = tdiv(zr * zr - zi * zi, 64) + cr
            zr, zi = nzr, nzi
            n += 1
    def mch(n):
        if n == 20: return "#"
        if n < 2: return " "
        if n < 4: return "."
        if n < 6: return ":"
        if n < 9: return "-"
        if n < 12: return "="
        if n < 16: return "+"
        return "*"
    rows = []
    ci = 64
    while ci >= -64:
        rows.append("".join(mch(mcount(cr, ci)) for cr in range(-128, 65, 4)))
        ci -= 8
    expected = ("\r\n".join(rows) + "\r\n").encode()
    t0 = time.time()
    send("MANDEL\r")
    seg = wait_for(b"OK ", timeout=300)
    mandel_secs = time.time() - t0
    body = seg.split(b"\r\n", 1)[1] if b"\r\n" in seg else seg
    assert expected in body, f"mandelbrot mismatch:\n{body!r}\nexpected:\n{expected!r}"
    checks += 1
    print(f"MANDELBROT: output verified ({len(rows)}x{len(rows[0])}), "
          f"{mandel_secs:.2f}s wall host-side (send -> OK)")

    send("BYE\r")
    wait_for(b"Guest halted")
    wait_for(b"ruddy> ")
    checks += 1
    send("quit\n")
    p.wait(timeout=5)
finally:
    if p.poll() is None:
        p.kill()

print(f"FORTH BATTERY PASSED: banner, {checks} checks, BYE halt")
