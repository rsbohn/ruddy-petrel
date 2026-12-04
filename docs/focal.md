# FOCAL/86 firmware

Goal: a ROM-resident implementation of FOCAL-69 on the Ruddy Petrel 8086, with no underlying operating system.

## Architecture

- NASM assembly, restricted to 8086 instructions.
- Firmware initializes the machine and presents the FOCAL `*` prompt.
- Machine services provide polled console and paper tape I/O.
- Sorted variable-length program line records in RAM; symbol table for variables.
- Recursive-descent expression parser and software floating point (no 8087); the M5.1 representation is specified in [floating-point.md](floating-point.md).
- Preserve FOCAL-69 syntax and semantics, including group/step line numbers. The step is a plain integer of up to two digits (ruling, 2026-12-04): `2.5` and `2.05` denote the same line (group 2, step 5), unlike `2.50` (step 50); `1.1` (step 1) differs from `1.10` (step 10). Internally a line number is the key group*100 + step. `DO 2` executes the whole of group 2 and returns at the group boundary; `DO 2.12` executes one line and returns. `WRITE` and `ERASE` accept the same optional group or line argument, and typing a line number alone deletes that line.
- Verify numeric formatting, functions and command semantics against original FOCAL-69 documentation during implementation.

## Functions and errors

`FABS`, `FSQT`, `FSIN`, `FCOS`, `FATN`, `FEXP`, `FLOG` (FOCAL-69 names; trig in radians). Arithmetic and function errors print a message and return to the `*` prompt, aborting any running program: `?OVF` overflow, `?UNF` underflow, `?DIV0` divide by zero, `?DOM` domain error (`FSQT` of a negative, `FLOG` of zero or less). TYPE prints values in bare form with four decimal places, rounded (e.g. `4.0000`); the `=` form shown in early drafts was not adopted.

## Persistence

Machine-specific commands `LIBRARY SAVE` and `LIBRARY LOAD` transfer textual program listings (WRITE format, one numbered line per tape line) through PTP and PTR respectively. The operator mounts tapes independently; the firmware never names host files, so a tape is a plain text file on the host — it can be edited, cut, and spliced with any text editor and loaded back. Rulings (Randall, 2026-12-04): LOAD merges *by group* — the first line seen for a group erases the resident group, then tape lines store over what remains, so a library tape (a group of value generators, say group 27) upgrades its group wholesale and cannot touch other groups; libraries compose as long as group numbers are kept unique. SAVE defaults to the whole program — load a library, write your program around it, and SAVE captures the combined, self-contained whole — and accepts the same optional group or line argument as WRITE and ERASE, for authoring library tapes. Both commands report a line count and print `?` when no tape is mounted. LOAD ends at the reader's end-of-tape status (never a data byte), skips blank lines and lines not starting with a digit (splice comments), uppercases text as the keyboard reader does, and drops a partial line at end of tape. A bare line number on a tape deletes that line, as at the keyboard.

## Milestones

1. Diagnostic ROM: reset, console, tape copy and operator interruption.
2. FOCAL V0.1: prompt, TYPE, SET, expressions. (implemented)
3. V0.2: numbered statements, GO, WRITE, ERASE. (implemented)
4. V0.3: ASK, IF, FOR, GOTO, DO, RETURN, QUIT. (implemented)
5. V0.4: mathematical functions and compatibility tests. (implemented — M5.1 representation, M5.2 arithmetic runtime, M5.3 decimal parser and formatting, M5.4 functions, M5.5 group.step line numbers, compatibility battery, and three latent bugs found and fixed by that battery: bare variable `F` read as 0, `IF` rejecting a space after the comma, and line scratch at 0x1B00 corrupting program records 41+.)
6. V0.5: program saving/loading via paper tape. (implemented — group-merge LOAD, whole/group/line SAVE, line counts; see Persistence.)

## Illustrative session

```text
FOCAL/86 V0.5
*SET A=2+2
*TYPE A,!
4.0000
*
```

A tested transcript: the self-test battery drives the ROM the same way.
