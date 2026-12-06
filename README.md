# Ruddy Petrel

A virtual 8086 single-board computer from an alternate 1978, booting directly into FOCAL/86 without an operating system.

Proposed repository: `rsbohn/ruddy-petrel`.

## Documentation

- [Hardware](docs/hardware.md)
- [Operator interface](docs/operator.md)
- [FOCAL firmware](docs/focal.md)
- [FORTH firmware](docs/forth.md)

## Milestones

### First milestone — DONE (2026-12-03)

Headless emulator and diagnostic ROM, verified: reset-vector execution, console input/output, tape EOF, byte-for-byte tape copying, and Ctrl-E interruption/resumption.

- Emulator: C# (.NET 8), at the repository root — `Ruddy.Core` (8086 CPU core written for this project, machine, console/PTR/PTP devices), `Ruddy` (the `ruddy>` operator console), `Ruddy.SelfTest` (acceptance tests). The 8086tiny candidate was not needed; the CPU core is original, so there is no upstream licensing to preserve.
- ROM: NASM assembly, `rom/diag.asm` → a flat 64 KiB `diag.rom`. It prints a banner, echoes console input until CR/LF, copies PTR to PTP until EOF, prints DONE, and halts.
- Tests: 18/18 in `Ruddy.SelfTest`, plus an operator end-to-end run (`scripts/operator_e2e.py`) that boots the real binary, copies 300 bytes byte-for-byte, and checks `SHOW PTR`.

## Build and run

Requires the .NET 8 SDK and NASM on PATH.

```sh
./build.sh                     # ROM + emulator + acceptance tests
./build/ruddy --rom rom/diag.rom --tapes ./tapes
```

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

The evaluator uses the packed software-float format specified in [`docs/floating-point.md`](docs/floating-point.md) (24-bit signed mantissa + 8-bit exponent, rounding throughout): full arithmetic (M5.2), decimal literals and fractional expressions (M5.3), and the FOCAL-69 functions `FABS`, `FSQT`, `FSIN`, `FCOS`, `FATN`, `FEXP`, `FLOG` in radians (M5.4). M5.5 added FOCAL-69 group.step line numbers (`2.5` = `2.05`, step 5; `2.50` is step 50) with group `DO`/`WRITE`/`ERASE`, a compatibility battery in the self-test (117 checks, all passing), and these documents. The banner is now `FOCAL/86 V0.4`. Errors print `?OVF`, `?UNF`, `?DIV0`, or `?DOM` and return to the prompt. ### V0.5 — LIBRARY SAVE / LOAD via paper tape (implemented, 2026-12-04)

`LIBRARY SAVE` punches the program as WRITE-format text to the paper tape punch (whole program by default, or one group/line with an argument); `LIBRARY LOAD` reads it back from the reader. Loading merges by group: the first line seen for a group replaces that resident group wholesale, so library tapes compose and upgrade in place (rulings, Randall 2026-12-04). Blank lines and splice comments are skipped, a partial line at end of tape is dropped, and both commands report a line count. The banner is now `FOCAL/86 V0.5`, and the self-test battery covers the round trip, group save, merge, group replace, and splice tolerance (131 checks, all passing).
