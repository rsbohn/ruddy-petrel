# FOCAL/86 V1.0

A ROM-resident FOCAL on the Ruddy Petrel 8086, no operating
system underneath. Pure 8086 NASM (`rom/focal.asm`, `cpu 8086`
enforced), software floating point, polled console and paper
tape. This is the language reference as finished 2026-12-11
(M6.6; Randall, same day: "SET goes silent, finish with docs
and V1.0", then "TYPE goes CVIT manners", then, after the
V1.0 commit, "Bare integers in the language, CVIT style" --
the banner still says V1.0; a bump is his call).
How it got here, milestone by milestone, is
[focal-completion.md](focal-completion.md); the float format is
[floating-point.md](floating-point.md), with `FocalFloat.cs` as
the host oracle. Every transcript below was captured from the
ROM in the emulator or is pinned byte-for-byte in
`Ruddy.SelfTest` (430 checks); none is invented. CRLF is shown
as a line break.

```text
FOCAL/86 V1.0
* SET A=2+2
* TYPE A
4* TYPE [1+2]*<3+1>,2^3^2,-2^2,6.02E2
12 512 -4 602* TYPE FITR(-2.99),FSGN(0),FSQT(2),FRAN()
-2 0 1.4142 0.3166*
```

The governing principle, M6.4 onward: **no silent wrong
answers.** Everything typed is either right or errors loudly.
An unrecognized factor, trailing garbage, a bad line number, a
stored line past 62 characters -- all `?`, and every error
aborts a running program back to the `*` prompt. Output already
printed before an error stands; `SET` is atomic (garbage stores
nothing).

## The machine at the prompt

- Input is uppercased as it is read, strings and comments
  included. A direct line holds 250 characters.
- Only the first letter of a command is significant: `S`, `SE`
  and `SET` are one command, and the whole word is skipped.
  The cost, named: misspellings that keep the letter work too
  (`SETX` is `SET`, any C-word is a comment). That is the
  abbreviation dialect itself; catching it wants a word table
  and a ruling.
- A line starting with a digit is stored (or, bare, deletes
  that line). Line entry and `ERASE` each still print a CRLF;
  `SET` no longer does (see Manners).
- `;` chains statements anywhere: direct, stored, in bodies.
  Empty statements are free (`;;`, a trailing `;`), `;` in a
  string is literal, and there is no implicit separation --
  `SET A=1 TYPE A` is `?`. `FOR` and the nonzero `IF` own the
  rest of the line as their body (a full chain); `COMMENT` owns
  it whole, so `COMMENT X;ERASE` erases nothing. A statement
  that jumps (`GO`, a taken three-way `IF`, `RETURN`) makes its
  chain remainder unreachable; an error or `QUIT` stops the
  chain, earlier effects standing.

```text
* SET A=1;TYPE A;TYPE A+1
12*
```

(`TYPE` prints no final CRLF at all, `;` or end of line -- CVIT
manners, below. That is what lets programs build rows, and why
the prompt rides the line above.)

## Lines and program

Group.step numbers, Randall's ruling of 2026-12-04: the step is
a plain integer of up to two digits, so `2.5` and `2.05` are
step 5, `2.50` is step 50, and `1.1` differs from `1.10`. Key =
group*100 + step; `WRITE` prints a two-digit step. Groups
0-255 (`0.10` works, `0` and `0.00` are the empty record and
are `?` except as blank three-way `IF` targets), steps 0-99.
256 records, 62 statement characters each; a 63rd character is
`?` and the old line stands. Lines run in key order; a jump to
a missing line falls to the next line quietly, which is how the
calendar's `G 99.99` exits.

## Commands

| Command | Shape and semantics |
| --- | --- |
| `SET` | `SET V=expr`, `V` a letter with optional `(expr)` subscript. Silent (V1.0). Atomic. |
| `TYPE` | Items below: strings, `%` format, `!`, `#`, `$`, expressions. |
| `ASK` | Prompt strings and variables, commas optional: `A "YEAR "Y`, lists, subscripts. Each variable reads its own line as an expression (`2+3` is an answer; `7;8` is `?`). A string suppresses the default `? ` prompt. Bare `ASK` is `?`. |
| `IF` | Both forms, below. |
| `GO` / `GOTO` | Bare runs from the start; `GO line` or `GO group` jumps, and typed direct it runs the program. Inside a program a bare `GO` is a jump to the start. |
| `DO` | `DO line` executes exactly that line (a jump earlier runs back up to it; nothing past it runs); `DO group` runs the group to its boundary. Missing line or group is a no-op. Synchronous, chains continue after it, 8 deep. |
| `RETURN` | Pops a `DO` frame; falling off the target returns implicitly. No frame is `?`. |
| `QUIT` | Stops the program (and any chain or loop around it). |
| `FOR` | `FOR V=start,limit` or `FOR V=start,step,limit`, body the rest of the line, with or without `;`. Pre-test, below. 8 deep; the loop variable may be subscripted. |
| `WRITE` | Whole program, one group, or one line. A proper chain statement; preserves the running line. |
| `ERASE` | Whole program, group, or line. Variables survive. Prints a CRLF. |
| `COMMENT` | Rest of line ignored, semicolons included. |
| `LIBRARY` | `LIBRARY SAVE [group\|line]`, `LIBRARY LOAD`; paper tape, below. |

### IF, both forms

Ruddy's nonzero form stays: `IF expr, statement` runs the rest
of the line (a full chain) when the value is nonzero and skips
it whole when zero -- a false body is unread until the day it
runs. DEC's three-way joins it: `IF (expr) neg,zero,pos`.
Discrimination is deliberate: after the expression a digit can
only be a target; a comma followed by a letter is the legacy
body; a comma followed by a digit, a comma, `;` or end of line
is a blank first target, DEC's own spelling. So `IF (X) ,,1.30`,
`IF (1),1.10` and all-blank `IF (1),` (a quiet fall-through)
are three-way, and parentheses are not required beyond what
the expression parser wants. Up to three targets, fewer fine,
blanks anywhere, group targets allowed, `0` blank. Every target
is validated before the jump, selected or not. A selected blank
falls through to the `;` remainder; a taken target typed direct
runs the program.

### FOR, pre-test

`FOR I=1,0` runs zero times and leaves `I` at its start. A
positive step exits past the limit, a negative step below it;
normal exit leaves the first value past. Step 0 counts positive,
so an in-range `FOR I=1,0,3` loops until the body moves `I`
(CVIT loops there too). No body is `?`. `GO`, a taken three-way
`IF`, `RETURN`, `QUIT` or an error in a body abandons the loop
at once, nested loops included. Bounds and step are expressions,
evaluated once, fractional bounds included.

## Variables

A single letter A-Z with an optional `(expr)` subscript; the
default subscript is 0, so `X` and `X(0)` are one variable.
The subscript truncates toward zero to a signed 16-bit key
(negatives are ordinary keys; outside int16 is `?OVF`), and
nests: `X(Y(2)+1)`. Entries are created zeroed on first
reference, reads included, in an append-only pool of 512;
a full pool is `?VAR`. Addresses never move, which is why a
`FOR` frame can hold a value address while its body creates
entries. `F` is an ordinary variable (`F`, `F(2)`, `F+1`); a
letter hard after `F` is a function attempt and must match a
known name with `(` against it, or `?FUN`. `E` is a variable
too: `2*E` is arithmetic, but `E` right after digits is always
the exponent marker, so `2E` is `?`.

```text
* SET X(3)=9;SET X(-3)=99
* TYPE $
A=4
X(3)=9
X(-3)=99
```

## Expressions and numbers

Recursive descent over packed software floats: signed 24-bit
mantissa, signed 8-bit exponent, normalized, rounded toward
nearest throughout (not truncated), zero all-zero. Operators
`+ - * / ^`, grouping with `()`, `[]` and `<>` nested and mixed
(each bracket closes with its own kind; subscripts and calls
stay `()` only). `^` is right-associative (`2^3^2 = 512`),
tighter than `*` and `/`, unary minus looser (`-2^2 = -4`),
integer exponent truncated toward zero (`4^0.5 = 1`, as
FOCAL-69 converted the exponent too), `0^0 = 1`, by squaring.
An exponent outside int16 is `?OVF`; a negative exponent
reciprocates the base first, so `2^-1000` is honestly `?UNF`.
Literals: integers full range, decimals (`3.`, `.5`), and
E notation (`6.02E2`, `1E-3`, `1E+3`; `0E999` is zero, huge
exponents error rather than hang or wrap). A bare `.` and unary
`+` are `?`.

Functions, FOCAL-69 names, trig in radians: `FABS`, `FSQT`,
`FSIN`, `FCOS`, `FATN`, `FEXP`, `FLOG` (natural), `FITR`
(truncate toward zero at any magnitude), `FSGN` (-1, 0 or 1;
`FSGN(0)=0`), and `FRAN()` in [0,1) -- xorshift32, argument
tolerated and ignored, the one empty argument in the language.
`FRAN` is deterministic: BOOT replays the same sequence
(0.3166, 0.8757, 0.4833, ...), RESET continues it. Series
functions are checked against host double math in the battery,
not claimed bit-exact.

## TYPE

Items: a double-quoted string, a `%` format, `!` (CRLF), `#`
(CR alone, overprint), `$` (the pool in creation order,
subscripts and retained format included; an empty pool prints
nothing), or an expression. A comma between items prints one
separator space, except around `!`/`#`/`$` and formats;
strings and `!`/`#`/`$` need no comma either side; repeated and
trailing commas are eaten. Anything else unread is `?` after
what already printed. `TYPE` prints no final CRLF, ever
(Randall, 2026-12-11: "TYPE goes CVIT manners" -- CVIT's
`h_type` exactly): `!` is the only newline, a bare `TYPE`, a
format-only line and an empty `$` are silent, a trailing `#`
is CR alone, and a nonempty `$` ends each entry in CRLF. The
prompt prints no CRLF of its own either (CVIT's `main_loop`:
the prompt is just `*`), so after a direct `TYPE 5` the prompt
rides the same line, and a program that ends or `QUIT`s
without `!` hands the prompt its line. The old `TYPE 1,!`
idiom is byte-for-byte itself. Errors kept Ruddy's door, not
CVIT's: CVIT's messages lead with a CRLF, Ruddy's print where
they stand and end in one (`TYPE 1,1/0` is `1 ?DIV0`).

The power-on default is bare, and since Randall's third ruling
of 2026-12-11 ("Bare integers in the language, CVIT style")
that means what CVIT means: an exactly integral value prints
with no decimal point at all (`30`, `2026`, `-45`, `0`), and
everything else keeps four fractional digits, rounded, exactly
as before (`1/3` is `0.3333`, `2.5` is `2.5000`). Integers
only -- CVIT's own printer also trims trailing zeros on
non-integers (six significant digits, automatic E outside a
fixed range); Ruddy was not ruled that, so `2.5000` stands, and
the trim is a flagged option in
[focal-completion.md](focal-completion.md). Not DEC's padded
`%8.04` either, because every Ruddy program before M6.3 relies
on the bare shape.

Integral is exact on the packed value -- zero, a nonnegative
exponent, or a magnitude whose bits below the point are all
clear -- never an epsilon and never the rounded digits. So a
non-integer that rounds onto an integer at four places keeps
its point (`99.99996` is `100.0000`), a small one rounded to
nothing is still `0.0000` (`0.00004`, and `FLOG(1)`, whose
series is not exact zero and does not pretend to be), and
`9999.9999` prints `10000` only because it *is* 10000 in a
24-bit mantissa. There is no -0 to print: zero is stored
all-zero, so `-0`, `-A` for A=0 and `0/5` are all `0`. Large
integers print whole, the exact packed value: `2^40` is
`1099511627776`, `1E30` is `1000000770626103479019923046400` --
no E format is invented to shorten them. `$` follows the
retained format, so a legacy dump mixes `A=30` with `B=2.5000`
and a `%8.04` dump keeps every trailing zero. `TYPE %x.yz` is
DEC 1968: `x` total digits (at most 19), `yz` right of the
point, leading zeros as spaces, trailing zeros kept, a sign
column (space or minus) so columns align, retained until
changed, and `X` in every digit position when the rounded
number is wider than the field. Bad fields (`%20.04`, `%4.05`)
are `?`, not a clamp. `%0` is Ruddy's spelling to restore the
bare default. `%` alone (DEC E format) is `?` -- deferred on
purpose, see below.

```text
* TYPE %6.02,3.5
    3.50* TYPE %4.02,99.999
 XX.XX* TYPE %0,3.5
3.5000*
* FOR I=1,5;TYPE %4.00,I;
    1    2    3    4    5* TYPE %0,!

* TYPE 30,2.5,99.99996,0,!
30 2.5000 100.0000 0
```

## ASK, captured

```text
* ASK "YEAR "Y
YEAR 2026
* TYPE Y+1
2027*
```

## Errors

All print a message, abort any running program, and return to
`*`. There is no invalid-value encoding; this is the contract.

| Message | Meaning |
| --- | --- |
| `?OVF` | Overflow; also subscript or `^` exponent outside int16, huge E literal |
| `?UNF` | Underflow |
| `?DIV0` | Divide by zero, `0^-1` included |
| `?DOM` | `FSQT` of a negative, `FLOG` of zero or less |
| `?VAR` | Variable pool full (512) |
| `?FUN` | Unknown or misshapen F-name (`FZZZ(2)`, `FABS (2)`) |
| `?` | Syntax and shape: garbage, bad lines, unknown command, depth caps, unmounted tape, full program store |

```text
* TYPE 1/0
?DIV0
* TYPE FSQT(-1)
?DOM
* TYPE FZZZ(2)
?FUN
* TYPE 1 2
1?
```

## Paper tape

`LIBRARY SAVE` punches WRITE-format text (whole program by
default, or one group or line); `LIBRARY LOAD` reads it back.
The operator mounts tapes; the firmware never names host files,
so a tape is a plain text file that can be edited, cut and
spliced. LOAD merges by group (Randall, 2026-12-04): the first
line seen for a group erases the resident group, then tape lines
store over what remains, so library tapes compose and upgrade
in place. Blank lines and splice comments (lines not starting
with a digit) are skipped, text is uppercased, a partial line
at end of tape is dropped, a bare number deletes, and a bad
tape line stops the LOAD loudly. Both report a line count;
unmounted is `?` and aborts. Text is the compatibility
contract: V0.5-era tapes load under V1.0 unchanged, and
`tapes/calendar.foc` (CVIT's calendar, 90 lines) is the large
witness in the battery.

## Lifetimes: BOOT and RESET

The firmware clears nothing at startup; lifetime is the
machine's. BOOT clears RAM: empty program and pool, bare TYPE
format, `FRAN` reseeded to its cold sequence. RESET preserves
RAM: program, variables, retained `%` format and the `FRAN`
sequence all survive. `ERASE` is program only.

## Limits

256 lines x 62 statement characters; groups 0-255, steps 0-99;
512 pool entries; subscripts and `^` exponents int16; `DO` and
`FOR` 8 deep each; direct lines 250 characters; `%` fields at
most 19 digits. The interpreter is 11,071 bytes of ROM
(0x0000-0x2B3E, then 54,449 bytes of 0xFF padding and the reset
vector) and lives in the low 64 KiB of the 128 KiB RAM.

## A program: the sieve

Unwritable in V0.5 -- no subscripts, no `FITR`, no `%`, no
chains, no three-way `IF`. Pinned in the battery; because `SET`
is silent and `TYPE` has CVIT manners, the grid holds.

```text
1.10 COMMENT SIEVE OF ERATOSTHENES TO 50
1.20 FOR I=2,50;SET P(I)=1
1.30 FOR I=2,7;DO 2
1.40 SET C=0;FOR I=2,50;DO 3
1.50 TYPE %0,"PRIMES",C,!
1.60 QUIT
2.10 IF (P(I)),FOR J=I*I,I,50;SET P(J)=0
3.10 IF (P(I)),DO 4
4.10 TYPE %4.00,I;SET C=C+1
4.20 IF (C-FITR(C/5)*5) 4.90,4.30,4.90
4.30 TYPE !
4.90 COMMENT
```

```text
* GO
    2    3    5    7   11
   13   17   19   23   29
   31   37   41   43   47
PRIMES 15
```

The other acceptance citizens: dullboy (bounded), CVIT's
calendar off tape, and Mandelbrot on the Forth battery's grid
(scale 64, cap 20), byte-exact against the same host model that
verifies Forth -- the full 17x49 grid as a probe, 9x25 in the
battery. Details in [focal-completion.md](focal-completion.md).

## Manners and dialect, honestly

`SET` went silent in V1.0, and then `TYPE` went CVIT manners
too (both Randall, 2026-12-11; each CRLF since V0.4 unmade
grids a program drew). CVIT's calendar, unmodified but for
line-number spelling, now draws its whole grid: single digits
padded in row by 5.20's end-of-line pad space, October's four
blank cells in the first row, the minus of -45 in place. The
price is the direct-mode feel, CVIT's own: `TYPE 5` and the
prompt share a line unless you ask for `!`. Four decimals were
the last thing showing, and Randall ruled them away the same
day ("Bare integers in the language, CVIT style", chosen over
adapting the calendar with `%` formats): the unmodified tape
now draws the grid in the three-character cells it always
meant, `NOVEMBER 2026`, day number `46350` whole instead of
`4.00006350.0000`, `DIFFERENCE -45 DAYS`. `ERASE` and line entry
still print a CRLF each; only `SET`, `TYPE` and the integers
were ruled.

```text
   NOVEMBER 2026
  S  M  T  W  T  F  S
  1  2  3  4  5  6  7
  8  9 10 11 12 13 14
 15 16 17 18 19 20 21
 22 23 24 25 26 27 28
 29 30
```

| Point | Ruddy V1.0 | Precedent |
| --- | --- | --- |
| `FSGN(0)` | 0 | CVIT and FOCAL-71+, not FOCAL-69's 1 |
| TYPE default | Bare integers, four decimals otherwise, no final CRLF; prompt rides the line | CVIT, ruled 2026-12-11 (DEC padded `%8.04`) |
| Non-integers | Four places always (`2.5000`) | CVIT trims trailing zeros, 6 significant digits, automatic E outside -3..6; not taken, flagged |
| `%0` | Restores bare | Ruddy addition, shipped V1.0 |
| E format (`%` alone) | `?`, deferred | DEC `%` vs CVIT automatic: Randall's pick, manual page first |
| IF | Nonzero and DEC three-way, coexisting | Ruddy's form kept, CVIT/DEC form added M6.5 |
| `SET` | Silent | CVIT, ruled 2026-12-11 |
| Error messages | Where they stand, ending in CRLF | Ruddy's door kept; CVIT messages lead with a CRLF |
| `F` | A variable; bad F-names `?FUN` | CVIT's `?FUN`, adapted to three-letter names |
| Names | Single letter, subscripts | Both of Randall's FOCALs agree; two-letter names ruled no |
| Step parse | Plain (`4.1` is step 1) | Randall 2026-12-04; CVIT reads tens (`4.1` is 4.10) |
| ASK prompt | `? ` | Ruddy's original; CVIT types `:` |
| `^` exponent past int16 | `?OVF` | One error contract; CVIT clamps |
| Negative `^` | Reciprocates the base first | `2^-1000` is `?UNF`, not an overflow on the way up |
| `FRAN` | Named xorshift32, deterministic from BOOT | Not DEC's read-the-interpreter trick |
| Abbreviations | First letter; `SETX` works | The dialect itself; word table parked |

Ruled omissions, not gaps: `MODIFY` out (DEC character editing
earned its keep on a Teletype; retyping a line and splicing a
tape cover it here), no trace feature, no two-letter names, no
line numbers as expressions, no single-quoted strings, no
`FADC`/`FDIS`/`FNEW`/`FCOM` (no such hardware). Parked: E
format, the emulator's 386-style 0F 8x support (the ROM has
none; `cpu 8086` stands guard), invalid-value encoding, and
abbreviation misspellings.

## For the porter

The language is most of `rom/focal.asm`; the board layer a port
replaces is small and named. Line numbers are the bare-integer tree's (banner still V1.0).

- Startup and segments: `start` (27) -- DS = ROM (0xF000),
  ES = SS = 0, SP = 0xFFFE, banner, then `main` (38). All RAM
  access is `[es:...]`; all ROM tables are DS. Reset vector and
  padding at the end (4878): far jump to F000:0000.
- Console: `getc` (3741), `putc` (3747), `puts` (3756) -- ports
  00 (status: bit 0 input, bit 1 output ready) and 01 (data).
  `readline` (63) above them is language manners (echo,
  uppercase, 250 cap), not hardware.
- Tape: PTR status/data 0x10/0x11, PTP 0x18/0x19, touched in
  exactly four places: the mounted tests in `library_save`
  (3457) and `library_load` (3607), `ptp_putc` (3597) and
  `ptr_poll` (3707). EOF is a status bit, never a data byte.
- RAM equates and build-time overlap asserts: 4731 onward.
  Buffer 0x0200; pool count, `FRAN` state, format and chain
  state 0x0300; ASK/DO/LOAD remainder slots 0x0400-0x0DFF;
  float and function scratch 0x2200; line/run scratch and call
  and FOR frames 0x2400; library scratch 0x2800; FOR body slots
  0x3000-0x37FF; program 0x4000-0x83FF (256 x 68); variable pool
  0x8400-0x93FF (512 x 8); stack down from 0xFFFE.
- Language, roughly: `do_set` 92 / `do_type` 166, parser and
  `^` from `parse_expr` 447, `var_ref` 819, number printing
  937 (`print_number` 962; the bare-integer test is in
  `pn_legacy`, exact on the unpacked value), float runtime
  1339, decimal parser `parse_number` 1810, store and line
  numbers `store_line` 2190, chain loop and dispatcher
  `execute_buffer` 2451, `do_ask` 2573, GO/DO/RETURN/QUIT
  (`do_goto` 2676), `do_if` 2903, `do_for` 3056, WRITE
  `write_program` 3232, ERASE 3367, LIBRARY `do_library` 3435,
  strings 3765, functions and their packed constants from 3781. Errors ride one `fp_err` byte
  and one `do_error` door; flow rides `flow`, `running`,
  `program_abort` and `stmt_next`.

A 9900 port should expect the float runtime and the printer to
be the work, the parser and handlers to be transcription, and
the battery -- transcripts, calendar, sieve, Mandelbrot model
-- to be the contract.
