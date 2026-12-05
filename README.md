# Ruddy Petrel

A virtual 8086 single-board computer from an alternate 1978, booting directly into FOCAL/86 without an operating system.

Status: **FOCAL/86 V1.0** (2026-12-11) -- the language finished: subscripted variables, semicolon chains, both IF forms, `%` format, no silent wrong answers, SET silent, TYPE in CVIT manners (no final CRLF), bare integers CVIT style (exact; non-integers keep four places, `%` fields untouched). Reference in [docs/focal.md](docs/focal.md); 430 self-test checks, calendar, sieve and Mandelbrot included. A Forth ROM shares the machine ([docs/forth.md](docs/forth.md)).

Proposed repository: `rsbohn/ruddy-petrel`.

## Documentation

- [Hardware](docs/hardware.md)
- [Operator interface](docs/operator.md)
- [FOCAL firmware](docs/focal.md)
- [Finishing FOCAL/86](docs/focal-completion.md)
- [FORTH firmware](docs/forth.md)

## Milestones

### First milestone — DONE (2026-12-03)

Headless emulator and diagnostic ROM, verified: reset-vector execution, console input/output, tape EOF, byte-for-byte tape copying, and Ctrl-E interruption/resumption.

- Emulator: C# (.NET 8), at the repository root — `Ruddy.Core` (8086 CPU core written for this project, machine, console/PTR/PTP devices), `Ruddy` (the `ruddy>` operator console), `Ruddy.SelfTest` (acceptance tests). The 8086tiny candidate was not needed; the CPU core is original, so there is no upstream licensing to preserve.
- ROM: NASM assembly, `rom/diag.asm` → a flat 64 KiB `diag.rom`. It prints a banner, echoes console input until CR/LF, copies PTR to PTP until EOF, prints DONE, and halts.
- Tests: 18/18 in `Ruddy.SelfTest`, plus an operator end-to-end run (`scripts/operator_e2e.py`) that boots the real binary, copies 300 bytes byte-for-byte, and checks `SHOW PTR`.

## Build and run

The repository includes a Nix flake with a development shell. With Nix installed,
enter it before building:

```sh
nix develop
./build.sh                     # ROM + emulator + acceptance tests
./build/ruddy --rom rom/diag.rom --tapes ./tapes
```

The shell provides the .NET 8 SDK, NASM, GNU Make, and Python 3. Without Nix,
the same tools must be installed and available on `PATH`.

Then at the prompt: `ATTACH PTR file`, `ATTACH PTP file`, `BOOT`. Ctrl-E stops the guest and returns to `ruddy>`; `CONTINUE` resumes.

### Second milestone — FOCAL V0.1 (implemented)

`rom/focal.asm` provides the `FOCAL/86` prompt, `SET`, `TYPE`, and expressions with `+`, `-`, `*`, `/`, and parentheses (integer arithmetic at first; software floating point arrived with M5). Values print with four decimal places. Build with `./build.sh`, then run:

```sh
./build/ruddy --rom rom/focal.rom --tapes ./tapes
```

### Third milestone — FOCAL V0.2 (implemented)

The FOCAL ROM now accepts numbered `SET`/`TYPE` statements and implements `GO`, `WRITE`, and `ERASE`. Lines are stored in RAM and executed/displayed in ascending line-number order.

### Fourth milestone — FOCAL V0.3 (implemented)

Added `ASK`, `IF`, `FOR`, `GOTO`, `DO`, `RETURN`, and `QUIT`. `FOR` executes the remainder of its line for each value in the configured range.

### M5 — software floating point, functions, compatibility (implemented, 2026-12-04)

The evaluator uses the packed software-float format specified in [`docs/floating-point.md`](docs/floating-point.md) (24-bit signed mantissa + 8-bit exponent, rounding throughout): full arithmetic (M5.2), decimal literals and fractional expressions (M5.3), and the FOCAL-69 functions `FABS`, `FSQT`, `FSIN`, `FCOS`, `FATN`, `FEXP`, `FLOG` in radians (M5.4). M5.5 added FOCAL-69 group.step line numbers (`2.5` = `2.05`, step 5; `2.50` is step 50) with group `DO`/`WRITE`/`ERASE`, a compatibility battery in the self-test (117 checks, all passing), and these documents. The banner is now `FOCAL/86 V0.4`. Errors print `?OVF`, `?UNF`, `?DIV0`, or `?DOM` and return to the prompt.

### V0.5 — LIBRARY SAVE / LOAD via paper tape (implemented, 2026-12-04)

`LIBRARY SAVE` punches the program as WRITE-format text to the paper tape punch (whole program by default, or one group/line with an argument); `LIBRARY LOAD` reads it back from the reader. Loading merges by group: the first line seen for a group replaces that resident group wholesale, so library tapes compose and upgrade in place (rulings, Randall 2026-12-04). Blank lines and splice comments are skipped, a partial line at end of tape is dropped, and both commands report a line count. The banner is now `FOCAL/86 V0.5`, and the self-test battery covers the round trip, group save, merge, group replace, and splice tolerance (131 checks, all passing).

### M6 -- FOCAL/86 V1.0, the finish (implemented, 2026-12-10/11)

V0.5 was milestone-complete, not FOCAL-complete. M6 finished the language before any port (Randall, 2026-12-10: "Finish Ruddy FOCAL first, then port the pair"), mostly by importing proven CVIT semantics: room and subscripted variables (256 lines, a 512-entry pool, and pure 8086 restored -- 22 pre-existing 0F 8x jumps trampolined, `cpu 8086` standing guard); `FITR`/`FSGN`/`FRAN` and integer `^`; `COMMENT`, richer `ASK`, DEC `TYPE %` format (`MODIFY` ruled out); no silent wrong answers (E literals, brackets, `TYPE $`, `?FUN`, loud garbage everywhere); full semicolons and DEC three-way `IF` beside Ruddy's nonzero form, with CVIT's 90-line calendar running off paper tape as the probe. M6.6 closed it at Randall's rulings of 2026-12-11 -- "SET goes silent, finish with docs and V1.0", then "TYPE goes CVIT manners": every delta verified by whole-transcript capture (SET: 2,047 CRLF pairs deleted and no other byte moved; banner: exactly 7 substitutions; TYPE: exactly 661 CRLF pairs deleted, prompt riding the line as CVIT's does), dullboy, a sieve whose `%` grid holds, and Mandelbrot byte-exact against the Forth battery's host model (full 17x49 grid as a probe, 9x25 in the battery). The banner is `FOCAL/86 V1.0`. CVIT's calendar drew its whole grid, single digits, blank cells and the minus of -45 included; only four decimals still showed -- and Randall ruled those away the same day, after the V1.0 commit ("Bare integers in the language, CVIT style", over adapting the calendar with `%` formats): legacy TYPE prints an exactly integral packed value with no decimal point, non-integers keep four places exactly (`99.99996` is `100.0000`, never an epsilon), `%x.yz` fields untouched, verified the same way (the battery transcript with exactly 790 x `.0000` deleted and no other byte moved; 110 checks moved to the captured bytes, negative ones included, 12 added). The unmodified calendar tape now draws three-character cells, `NOVEMBER 2026`, day number `46350` whole. Banner still V1.0, a bump his call; the interpreter is 11,071 bytes of the 64 KiB ROM; the battery is 430 checks, all passing. Full record, flagged defaults and parked items in [`docs/focal-completion.md`](docs/focal-completion.md); language reference in [`docs/focal.md`](docs/focal.md).
