# Ruddy Petrel

A virtual 8086 single-board computer from an alternate 1978, booting directly into FOCAL/86 without an operating system.

Proposed repository: `rsbohn/ruddy-petrel`.

## Documentation

- [Hardware](docs/hardware.md)
- [Operator interface](docs/operator.md)
- [FOCAL firmware](docs/focal.md)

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

`rom/focal.asm` provides the `FOCAL/86 V0.1` prompt, `SET`, `TYPE`, and signed 16-bit expressions with `+`, `-`, `*`, `/`, and parentheses. Values print with four decimal places. Build with `./build.sh`, then run:

```sh
./build/ruddy --rom rom/focal.rom --tapes ./tapes
```

### Third milestone — FOCAL V0.2 (implemented)

The FOCAL ROM now accepts numbered `SET`/`TYPE` statements and implements `GO`, `WRITE`, and `ERASE`. Lines are stored in RAM and executed/displayed in ascending line-number order.

### Fourth milestone — FOCAL V0.3 (core implemented)

Added `ASK`, `IF`, `FOR`, `GOTO`, `DO`, `RETURN`, and `QUIT`. `FOR` executes the remainder of its line for each value in the configured range.

### M5.1 — floating-point representation specified

The software-floating-point format and RAM layout are documented in [`docs/floating-point.md`](docs/floating-point.md). Runtime arithmetic implementation is the next M5 step.
