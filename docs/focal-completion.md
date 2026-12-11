# Finishing FOCAL/86

Ruling, Randall 2026-12-10: "Finish Ruddy FOCAL first, then port
the pair" -- FOCAL and Forth go to Rhys Weatherley's TMS9900
emulator (uebios) only after Ruddy's FOCAL is a language worth
porting. This document is the completion plan. V0.5 was
milestone-complete (paper tape was the last item on its list),
not FOCAL-complete.

## Gaps, verified in the V0.5 source (rom/focal.asm)

- No subscripted variables: 26 single-letter scalars, `SET`
  expects `=` right after the letter. No `X(I)`, no tables.
- No `FITR`, `FSGN`, or `FRAN`. The hard functions are there
  (`FSIN FCOS FATN FEXP FLOG`, series and all); the easy ones
  never landed. No truncation means calendar-style integer
  work has no clean tool.
- No `^` operator: `parse_term` knows `*` and `/` and stops.
- No `COMMENT`, no `MODIFY`: the dispatcher is twelve letters
  (S T A I G D R Q F W E L). A comment line is an error.
- `TYPE` is fixed at four decimal places; no `%` format control.
- `ASK` is bare: one variable, no prompt string, no list.
- Small room: 64 line records of 62 stored characters, a V0.2
  decision never revisited on a 128 KiB machine.
- Invalid-value encoding is still unruled: errors print
  (`?OVF`, `?DIV0`, ...) and abort to the `*` prompt. Leave
  that; it is the established error contract, and new errors
  (`?VAR`) follow it.

The reference for the missing semantics is CVIT FOCAL
(CPU6/Nova), which has subscripts, `FITR`/`FSGN`, and the test
suites, but no transcendentals. Neither FOCAL is the whole
language; finishing Ruddy is mostly importing proven CVIT
semantics, not inventing new ones.

## Milestones

### M6.1 -- room and variables

Room:

- Program area moves from 0x1000 to 0x4000 and grows from 64
  to 256 records. Record shape unchanged: 68 bytes (word line
  key, byte length, 63-byte text area, 62 characters stored).
  256 x 68 = 0x4400, so the program is 0x4000-0x83FF.
- Every hardcoded record count and record size becomes a named
  constant (`prog_records`, `prog_recsize`): store, delete,
  find_next (which also drives WRITE and LIBRARY SAVE), ERASE
  (including the whole-program word count), and LIBRARY LOAD's
  group erase.
- Build-time asserts (`%if` / `%error`) pin the RAM map so
  regions cannot silently overlap. Standing lesson: a
  hardcoded address once stomped the CPU6 variable pool, and
  M5.5 found line scratch inside program records 41+.

Variables, CVIT/dusky semantics:

- A variable is a single letter A-Z with an optional `(expr)`
  subscript. The default subscript is 0, so `X` and `X(0)` are
  the same variable.
- The subscript is truncated toward zero to a signed 16-bit
  key; negatives are ordinary keys. A subscript outside
  int16 is `?OVF`.
- Entries are created zeroed on first reference, reads
  included. The pool is append-only, 512 entries (dusky's
  size) of 8 bytes at 0x8400-0x93FF: word letter (0-25),
  word subscript, 4-byte packed float. A full pool is `?VAR`,
  error code 5 in the existing `fp_err` plumbing, so it
  prints and aborts a running program like every other error.
- One `var_ref` routine serves every site: expression factor,
  `SET`, `ASK`, `FOR`. The letter rides the stack across
  subscript evaluation, so `X(Y(2)+1)` and `X(FABS(-2))` nest.
  `F` stays an ordinary variable: `F(2)` works, and
  `FABS(...)` still dispatches as a function.
- A `FOR` frame stores the resolved value address, not a
  letter offset, so a subscripted loop variable works and
  keeps working while the body creates pool entries (the pool
  is append-only; addresses never move).
- The old 26-scalar array is gone; there is no dual storage.
  The pool count word lives at 0x0300, where the scalars were.
- Lifetime: variables survive `ERASE` (that is program only).
  The firmware clears nothing at startup, so lifetime is the
  machine's: BOOT clears RAM (count and pool together, a cold
  empty pool), RESET preserves RAM (count and pool intact,
  variables and program both survive, as before). The count
  and the pool can never disagree because nothing clears one
  without the other.

RAM map after M6.1 (segment 0; DS is ROM, ES is RAM):

```text
0x0200  input buffer (251 bytes used)
0x0300  variable pool count (word)
0x2200  floating-point and function scratch
0x2400  line/run scratch, call and FOR frame stacks
0x2800  LIBRARY scratch (ld_seen bitmap at 0x2810, 256 bytes)
0x3000  FOR body slots, 8 x 256 = 0x3000-0x37FF
0x4000  program records, 256 x 68 = 0x4000-0x83FF
0x8400  variable pool, 512 x 8 = 0x8400-0x93FF
0xFFFE  stack top (grows down; pool end is asserted clear)
```

### M6.2 -- FITR/FSGN, ^, FRAN

- `FITR` (truncate toward zero) and `FSGN` first: easy, and
  `FITR` unlocks the calendar-style programs. `fp_to_int16`
  from M6.1 is the subscript-sized cousin; `FITR` itself must
  truncate a packed float of any magnitude, not just int16.
- `^` exponentiation. Design questions for Randall: negative
  bases, fractional exponents (via `FEXP`/`FLOG` for positive
  bases? integer exponents by repeated multiplication, exact
  for small cases?), `0^0`, and precedence against unary minus
  and `*`.
- `FRAN`. Design questions: seeding and determinism. A fixed
  seed makes programs reproducible and tests exact; where
  would entropy even come from on this machine, and should
  RESET replay the same sequence?

### M6.3 -- manners

- `COMMENT` (and its abbreviation `C`).
- `ASK` with a prompt string and a variable list.
- `TYPE` `%` format control. Syntax is Randall's call
  (FOCAL-69 `%n.m` as written, or the subset worth having).
- `MODIFY`: in or out is Randall's call. A line editor on a
  teletype contract may not earn its ROM.

### M6.4 -- acceptance

- A table/array program V0.5 could not write at all.
- Calendar-style `FITR` work (after M6.2), dullboy, and the
  full existing batteries still green.
- Docs brought current (`docs/focal.md` still describes V0.5
  limits), and the banner version bump is Randall's decision,
  not a side effect of a milestone.

## Open questions for Randall

1. `MODIFY` in or out?
2. `^` semantics: negative/fractional exponents, `0^0`,
   precedence.
3. `FRAN` seeding: deterministic fixed seed, or something
   else, and what RESET does to the sequence.
4. `TYPE %` syntax: full FOCAL-69 `%n.m`, or a subset?
5. Banner version when this lands (V0.6? V1.0?).

## Standing constraints

- Pure 8086: zero 0F 8x near conditional jumps in the listing.
  M6.1 found this had already slipped: 22 pre-existing 0F 8x
  jumps (post-M5.2, identical in main; the emulator executes
  them, a real 8086 would not). All trampolined, and the source
  now carries `cpu 8086` so NASM refuses a relapse.
- ROM stays exactly 65,536 bytes (the Makefile already checks).
- Commits are Randall's word. The 9900 port does not start
  until he says the language is finished.
