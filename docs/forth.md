# FORTH/86 firmware

Goal: a second firmware for the Ruddy Petrel 8086 — a Forth in the
fig-FORTH tradition, built on the eForth model, with no underlying
operating system. It shares the hardware specification with FOCAL/86
and nothing else; the operator chooses the firmware by choosing the
ROM image (`--rom rom/forth.rom`). FOCAL/86 is unaffected.

Rulings (Randall, 2026-12-05):

- Implementation model is eForth (Muench/Ting): a small primitive
  kernel in assembly, everything else in Forth. We write our own
  kernel from the model; no eForth, fig-FORTH, or CamelForth source
  is transcribed.
- The user-facing word set follows the fig-FORTH glossary (1978–81
  era names and semantics), even where eForth's internal names
  differ.
- Copy-to-RAM boot (below). No ROM-resident dictionary.
- Source is interpreted from paper tape. There are no blocks or
  screens; the machine has no disk.
- Persistence is a binary dictionary image (SAVE/RESTORE, below),
  because a compiled Forth retains no source to punch back out.

## Architecture

- NASM assembly, restricted to 8086 instructions (verified from the
  listing, as with FOCAL: no `0F 8x` near jumps).
- The ROM is a bootstrap plus a stored kernel image. On firmware
  entry it copies the kernel image from ROM to RAM segment 0000,
  far-jumps to the copy, and the kernel cold-starts there. ROM is
  never executed again except through the bootstrap and the BYE
  halt.
- All segment registers are 0000 in the running system (eForth's
  small memory model): one 64 KiB space holds code, dictionary,
  stacks, and buffers. The second 64 KiB bank (physical
  10000–1FFFF) is unallocated in V0.1.
- Register convention (eForth 8086): `SI` = Forth instruction
  pointer, `BP` = return stack pointer, `SP` = data stack pointer,
  `AX` = working register. Top of stack is in memory (no TOS cache
  in V0.1; it keeps NEXT and the primitives minimal and auditable).
- Threading is indirect (ITC). NEXT is:

  ```asm
  lodsw           ; AX = next thread cell, SI advances
  mov bx, ax
  jmp [bx]        ; jump through the code field
  ```

- The built-in high-level word set is assembled into the kernel
  image with NASM header/thread macros (the eForth MASM sources do
  the same with their assembler). Boot is therefore self-contained;
  tape is for user source, not for system bring-up.

## Memory map (segment 0000)

| Offset | Contents |
|---|---|
| 0000 | Kernel image load base (code, headers, built-in threads) |
| KEND | End of kernel image (build-reported); initial `HERE` |
| KEND–BFFF | User dictionary, grows upward; `?FULL` at the limit |
| C000–C0FF | User area (`UP`): user variables, `BASE`, input source state |
| C100–C17F | Terminal input buffer (128 bytes) |
| C180–C1FF | `PAD` and pictured-number `HOLD` area |
| E000 | Return stack top (`RP0`), grows downward |
| F000 | Data stack top (`SP0`), grows downward |

`COLD` resets `HERE` and `LATEST` to the empty dictionary and
reinitialises the user area. A warm entry point preserves the
dictionary if the RAM signature word at a fixed location still
holds its magic; otherwise it falls back to `COLD`. (Ctrl-E +
CONTINUE resumes the CPU directly and needs neither.)

## Primitives

The 31 eForth primitives, implemented in NASM from the model:
`BYE ?RX TX! !IO doLIT doLIST next ?branch branch EXECUTE EXIT`
`! @ C! C@ RP@ RP! R> R@ >R SP@ SP! DROP DUP SWAP OVER`
`0< AND OR XOR UM+`.

Additions for this machine and the fig surface (6):

| Primitive | Purpose |
|---|---|
| `P@` ( port -- byte ) | Read an I/O port (console/tape status and data) |
| `P!` ( byte port -- ) | Write an I/O port |
| `TAPE@` ( -- c true \| false ) | Next PTR byte, or false at EOF / no tape |
| `TAPE!` ( c -- ) | Write one byte to PTP; `?TAPE` if not ready/mounted |
| `(DO)` | Runtime for `DO … LOOP` |
| `(+LOOP)` | Runtime for `+LOOP` (`LOOP` compiles a literal 1) |

37 primitives total. Everything else — arithmetic beyond `UM+`
(including `UM/MOD`, built the eForth way), division, pictured
output, the compiler, control structures — is high-level Forth
assembled into the image.

## Surface word set (fig-FORTH glossary)

Core: `DUP DROP SWAP OVER ROT -ROT ?DUP >R R> R@`, `+ - * / MOD
/MOD */ UM* U* U/ AND OR XOR NOT 1+ 1- 2+ 2-`, `= < > 0= 0< 0>`
`@ ! C@ C! +! CMOVE FILL`, `HERE ALLOT , C, CREATE VARIABLE
CONSTANT`, `: ; IMMEDIATE [ ]`, `IF ELSE THEN BEGIN UNTIL AGAIN
WHILE REPEAT DO LOOP +LOOP LEAVE I J`, `WORD FIND ' EXECUTE
FORGET WORDS`, `KEY EMIT ?TERMINAL TYPE ." .( CR SPACE SPACES
U. . DUMP`, `DECIMAL HEX BASE`, `LOAD SAVE RESTORE` (below),
`ABORT QUIT BYE`.

Internal eForth names stay in the source as the primitives'
implementation labels; where a primitive is itself a classic word
(`DUP`, `@`, …) the fig name is the dictionary name. `KEY` and
`EMIT` are high-level words over `?RX`/`TX!`, as in eForth.

Out of V0.1 scope: `DOES>` and vocabularies beyond the single
`FORTH` vocabulary (candidates for a later milestone), a resident
editor (tapes are edited on the host, exactly as FOCAL listings
are), and an in-Forth assembler (the classic next party trick;
candidate milestone F5).

## Console and errors

Banner `FORTH/86 V0.1`, prompt is fig's `OK`. Errors print and
abort to `QUIT`, FOCAL-style in spirit: an unknown word echoes the
word followed by ` ?`; `?STACK` (underflow), `?FULL` (dictionary
limit), `?TAPE` (no tape, or punch not ready), `?VER` (SAVE image
mismatch, below). An error while interpreting tape aborts the
`LOAD`, reports the tape line number, and returns input to the
console.

`BYE` halts the CPU. The operator regains control with Ctrl-E, as
with the diagnostic ROM.

## Tape source: LOAD

`LOAD` switches the interpreter's input source from the console to
PTR and interprets until the reader's end-of-tape status bit —
never a data byte — then restores console input. It prints `?TAPE`
when no tape is mounted. Line counting runs during `LOAD` for
error reporting only; tape text needs no line numbers, and splice
comments are just `\` or `(` comments in the source. Nesting
`LOAD` inside a tape is out of scope for V0.1 (single input-source
slot, saved and restored once).

## Binary persistence: SAVE / RESTORE

`SAVE` punches the user dictionary to PTP as one binary image;
`RESTORE` reads one back from PTR. Image format (all values
little-endian 16-bit):

| Offset | Field |
|---|---|
| 0 | Magic, 4 bytes: `RPF1` |
| 4 | Kernel build ID: CRC-16 of the kernel image, stored in the kernel |
| 6 | Origin: dictionary start offset (= initial `HERE` of that build) |
| 8 | Length: dictionary bytes saved (`HERE` − origin) |
| 10 | `LATEST`: name-field address of the newest word |
| 12 | Checksum: CRC-16 over header bytes 6–13 followed by the payload |
| 14 | Reserved, zero |
| 16 | Payload: dictionary bytes, origin to `HERE` |

Semantics:

- Both words print `?TAPE` when their tape is not mounted, and
  report the byte count on success.
- RESTORE validates magic, build ID, origin, and length against
  the running kernel *before* writing any payload byte. Mismatch
  prints `?VER` and changes nothing.
- Payload then streams directly into the dictionary region. This
  is safe because the image covers only memory above the kernel:
  the running system is never overwritten. If the final CRC fails,
  RESTORE prints `?TAPE` and resets to the empty dictionary; the
  kernel is intact and the machine is never left unbootable.
- On success RESTORE sets `HERE` = origin + length and `LATEST`
  from the header, and the restored words are immediately usable.
- RESTORE is a prompt-level operation: it first performs the
  `ABORT` stack reset. Restoring from inside a running definition
  is not supported.
- An image is position- and build-dependent, as every fig-era
  system save was: it restores only onto the kernel build that
  produced it. The build ID check turns a version skew into
  `?VER` instead of a crash. Source tapes remain the portable
  medium; images are the fast one.

## Milestones

1. **F1 — kernel.** Bootstrap copy, NEXT, the 37 primitives,
   `QUIT` loop, banner, number in/out. Battery part 1: primitives
   exercised through test definitions at the console.
2. **F2 — compiler and word set.** `: ;`, control structures,
   `DO … LOOP`, pictured output, the full surface glossary.
   Battery part 2: glossary checks in the FOCAL battery style.
3. **F3 — tape.** `LOAD`, `P@`/`P!`, `TAPE@`/`TAPE!`, line-numbered
   tape errors. Test: a source tape defining a program, loaded and
   run; byte counts checked host-side.
4. **F4 — persistence.** SAVE/RESTORE with the format above.
   Tests: round-trip — define words, SAVE, COLD, RESTORE, re-run;
   host-side byte comparison of an image re-punched after restore;
   `?VER` on a tampered header; CRC failure leaves a bootable,
   empty system. Integer Mandelbrot as the closing benchmark
   against FOCAL's 16.4 s.

## Illustrative session

```text
FORTH/86 V0.1
: SQ DUP * ;
OK
5 SQ .
25 OK
SAVE
48 BYTES OK
```
