# FOCAL/86 firmware

Goal: a ROM-resident implementation of FOCAL-69 on the Ruddy Petrel 8086, with no underlying operating system.

## Architecture

- NASM assembly, restricted to 8086 instructions.
- Firmware initializes the machine and presents the FOCAL `*` prompt.
- Machine services provide polled console and paper tape I/O.
- Sorted variable-length program line records in RAM; symbol table for variables.
- Recursive-descent expression parser and software floating point (no 8087); the M5.1 representation is specified in [floating-point.md](floating-point.md).
- Preserve FOCAL-69 syntax and semantics, including group/step line numbers: `2.5` and `2.05` denote the same line, unlike `2.50`.
- Verify numeric formatting, functions and command semantics against original FOCAL-69 documentation during implementation.

## Persistence

Proposed machine-specific commands `LIBRARY SAVE` and `LIBRARY LOAD` transfer textual program listings through PTP and PTR respectively. Exact syntax and compatibility remain to be settled. Operator mounts tapes independently; firmware cannot open host filenames. Use an explicit end-of-tape condition for loading, and report device errors. Loading policy (merge versus replace) remains open.

## Milestones

1. Diagnostic ROM: reset, console, tape copy and operator interruption.
2. FOCAL V0.1: prompt, TYPE, SET, expressions. (implemented)
3. V0.2: numbered statements, GO, WRITE, ERASE. (implemented)
4. V0.3: ASK, IF, FOR, GOTO, DO, RETURN, QUIT. (implemented)
5. V0.4: mathematical functions and compatibility tests. M5.1 numeric representation specified; arithmetic implementation pending.
6. V0.5: program saving/loading via paper tape.

## Illustrative session

```text
FOCAL/86 V0.1
*SET A=2+2
*TYPE A,!
=    4.0000
*
```

This is a target interaction, not an implemented or tested transcript.
