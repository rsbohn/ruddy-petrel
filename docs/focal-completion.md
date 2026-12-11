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

### M6.2 -- FITR/FSGN, ^, FRAN (done 2026-12-10, uncommitted)

Precedent first, as planned: CVIT (biscvit scripts/focal.py,
docs/focal.md) had already decided most of it, and DEC canon
agreed where it mattered.

- `FITR` truncates toward zero at any magnitude (CVIT
  `fp_trunc`; FOCAL-71's sample `FITR(-2.99) = -2`). In
  Ruddy's format that is nearly free: value is magnitude x
  2^E, so E >= 0 returns untouched and E < 0 shifts the
  magnitude right by -E and repacks. Differential table
  against host truncation in the battery, plus 2^24, 2^30,
  and 2^40 edges.
- `FSGN` is -1, 0 or 1. CVIT's `f_sgn` returns zero for zero
  (FOCAL-71+ manners, not FOCAL-69's `FSGN(0)=1`); Randall's
  own FOCAL outranks DEC, so Ruddy matches CVIT.
- `^` is CVIT's `eval_power` shape: right-associative
  (`2^3^2 = 512`), tighter than `*` and `/`, unary minus
  looser (`-2^2 = -4`, `(-2)^2 = 4`), integer exponent
  truncated toward zero (FOCAL-69 converted the exponent to
  an integer too, so `4^0.5 = 1` and there is no FEXP/FLOG
  route to argue about), `0^0 = 1`, by squaring. Errors ride
  `fp_err`: `0^-1` is `?DIV0`, `2^1000` `?OVF`, and a power
  error aborts a running program like every other error.
  Two flagged deviations from CVIT, Randall to ratify:
  1. An exponent outside int16 is `?OVF`, where CVIT clamps
     to +-32767. Ruddy's M6.1 subscript contract is `?OVF`,
     and one error contract beats two.
  2. A negative exponent reciprocates the base first, where
     CVIT reciprocates the result. Same answers at TYPE
     precision, but `2^-1000` is honestly `?UNF` instead of
     overflowing on the way up, and `0.5^-1000` is `?OVF`.
- `FRAN()` is in [0,1), a named PRNG rather than DEC's trick
  of reading the interpreter as a table of random numbers:
  xorshift32 (x ^= x<<13, x ^= x>>17, x ^= x<<5), state in
  RAM at 0x0302, output the top 22 bits over 2^22. The
  argument is ignored (`FRAN()`, `FRAN(0)`, `FRAN(123)` all
  work; empty parens because a bare `)` already parses as a
  zero factor). Lifetime is the machine's, as with the pool,
  and is a proposed default for Randall to ratify: BOOT
  clears RAM, a zero state self-seeds to 0x9E3779B9, every
  cold start replays the same sequence (0.3166, 0.8757,
  0.4833, 0.0059, 0.8992, ... -- programs reproducible,
  tests exact); RESET preserves RAM, so the sequence
  continues. Battery: 200 calls in [0,1), 195 distinct at
  TYPE precision, mean 0.510, and ten cold-start dice
  (`FITR(FRAN()*6)+1`) summing to exactly 44.
- Unknown F-names keep their old behaviour, now pinned by a
  check: variable F, the rest of the word unread (`FZZZ(2)`
  with F=3 is 3). CVIT gives `?FUN`; changing Ruddy to match
  is a separate ruling, not a side effect.

Battery 183 -> 243 PASS / 0 FAIL on quack; ROM 65,536 bytes;
zero 0F 8x in the listing, `cpu 8086` still standing guard.

### M6.3 -- manners (done 2026-12-10, uncommitted)

Rulings, Randall 2026-12-10: MODIFY is OUT (DEC character-
editing earned its keep on a Teletype; retyping a line and
splicing a tape cover it here -- a ruled omission, not a gap),
DEC % format in.  CVIT precedent read first: h_comment is
skip_eol, h_ask is a comma-optional string/variable loop,
TYPE % and TYPE $ were still open there, so % is DEC-led.

- COMMENT (C, any prefix): rest of line ignored, direct,
  stored, DO group, FOR body; text survives WRITE and LIBRARY
  tape.  Readline still uppercases comments and strings.
- ASK, CVIT h_ask shape: prompt strings and variable lists,
  commas optional everywhere (DEC comma-less A "YEAR "Y
  works), subscripted targets, each variable its own line
  parsed as an expression (2+3 is an answer).  A string
  suppresses the default prompt; bare ASK X keeps the old
  '? ' exactly (CVIT types ':').  The line is copied to
  ask_line at 0x0400 first -- readline overwrites buffer,
  which is why the old ASK could only ever ask once.
- TYPE %x.yz, DEC 1968: x total digits (<= 19), yz right of
  the point, leading zeros as spaces, trailing zeros kept,
  retained until changed, X in every digit position (point
  kept) when the ROUNDED number is wider than the field --
  99.999 in %4.02 is XX.XX, 9.999 is 10.00.  Sign column is
  space or minus (Ruddy minus-only, no DEC plus), so columns
  align.  Mid-list, comma-less, and bare format lines work;
  a bare format line prints no blank line.  Bad fields
  (%20.04, %4.05) are '?', not a clamp.
- Compatibility, the one real design decision, flagged:
  power-on default stays bare legacy (unbounded integer
  part, four fractional digits), NOT DEC padded %8.04 --
  243 checks and every earlier program rely on it.  %0 is
  the spelling that restores legacy from field mode.
  Randall to ratify %0.  Format state at 0x0306 is RAM:
  RESET preserves, BOOT restores legacy, both tested.
- E format (% alone) is DEFERRED, named here rather than
  half-built: the canon available tonight was OCR-imperfect
  on exactly its details (%.0x spellings, mantissa digits,
  exponent width), and guessing DEC surface is worse than
  '?' -- which is what % alone prints now, pinned by a check.
  The printer already generates exact decimal digits, so
  the work is normalization and manners, not arithmetic;
  it wants the manual page, not more code.  CVIT instead
  prints Nova-style E automatically outside a range, which
  is a third possible answer for Randall to pick from.
- Bug smoked out: print_number clobbered SI, so TYPE 1,2
  quietly lost everything after the first number.  Strings
  first happened to work and no check had a number first.
  SI preserved, list pinned.  (And a near-repeat caught in
  the act: mov sets no flags; the old add ax,4 had been
  setting the sign flag the shift branch relied on.)

Battery 243 -> 276 PASS / 0 FAIL on quack; ROM 65,536 bytes,
listing byte-identical, zero 0F 8x.

### Audit, 2026-12-10: what the original gap list missed

Checked Ruddy source and behaviour against DEC and CVIT.
Several absences are SILENT wrong answers, which is worse
than missing: the expression parser reads an unknown factor
as zero and stops, and handlers ignore trailing text.

| Feature | Ruddy | CVIT | Cost | Recommendation |
| --- | --- | --- | --- | --- |
| E-notation literals 6.02E2 | absent, silent: 1E2 is 1 | yes | cheap (num_e10 already exists) | M6.4, first |
| IF three-way IF (e) a,b,c | different: IF (e), stmt runs stmt if nonzero only | DEC three-way | medium; Ruddy programs use the nonzero form | Randall rules: both forms, or DEC only |
| Semicolons, several statements/line | absent, silent: rest of line unread; FOR I=1,3;TYPE I errors per iteration | yes, incl. FOR ; body | medium-large (handlers assume whole buffer); FOR ';' skip alone is cheap | FOR ';' in M6.4; full ';' is its own milestone if wanted |
| ! and # as TYPE/ASK items | ! only after comma at end; TYPE ! and TYPE # silently print 0.0000; TYPE 1!,2 loses the 2 | ! CRLF and # CR as items | cheap | M6.4 |
| TYPE $ symbol dump | absent, silent 0.0000 | not yet | cheap-medium (walk the pool) | nice M6.4 citizen, Randall's call |
| Brackets [] and <> | absent, silent: [1+2] is 0 | absent, parked | cheap in factor | only if Randall wants DEC flavour; silent zero is the argument |
| Two-letter variable names | single letter | single letter | medium, F-name collisions | no: dialect decision, both FOCALs agree |
| Trace feature | absent | absent | medium | no, unless debugging the 9900 port wants it |
| FADC/FDIS/FNEW/FCOM | absent | absent | n/a | out: hardware and user functions, no such hardware |
| E format, % alone | '?' (M6.3, above) | automatic Nova-style E | medium, spec first | pick DEC % or CVIT automatic, then build |
| Line numbers as expressions (DO X) | literal only | literal only | medium | no precedent in either FOCAL; skip |
| Single-quoted strings | no | no | cheap | no: DEC text is double-quoted |

So M6.4 is not acceptance-only if Randall wants the silent
wrong answers gone: E literals, !/# items, and the FOR ';'
are cheap; IF form and full semicolons are rulings.

### M6.4 -- no silent wrong answers (done 2026-12-11, uncommitted)

Ruling, Randall: this over full semicolons + three-way IF.
Principle: everything typed is either right or errors loudly.
The two roots from the audit are fixed, plus a third found on
the way in:

1. An unrecognized factor was zero. Now fp_err 6, the plain
   `?`, through the ?OVF plumbing. FRAN() -- the one empty
   argument, which rode on a bare `)` as zero -- is
   special-cased in factor_try_func; FABS() is `?`.
2. Trailing text was unread. check_eol / parse_line_arg:
   SET (before storing), TYPE items, ASK answers, GO, DO,
   RETURN, QUIT, WRITE, ERASE, LIBRARY SAVE/LOAD all consume
   their whole line or say `?`. COMMENT, FOR/IF bodies and
   strings own their rest-of-line legitimately; bodies are
   statements and check themselves when they run, which is
   why a second `;` in a FOR body is the body's own `?`.
3. A `?` did not abort a running program (fp_err always did).
   One do_error door now sets program_abort: unknown command,
   syntax and shape errors stop the program. Found by
   consequence: DO's implicit return called do_return with the
   last line run still in the buffer, so validation split from
   return_core.

Instances, CVIT read first (h_type/h_ask/h_if in biscvit):

- E literals: 6.02E2, 1E-3, 1E+3, .5E2 fold into num_e10;
  ?OVF/?UNF are the scale loop's own, 0E999 is zero, the
  exponent saturates so 1E9999 neither hangs nor wraps.
  Flagged: E right after digits is ALWAYS the marker -- 2E
  and 2E+ are `?`, 2*E and bare E are the variable. A bare
  `.` and unary `+` are `?` too.
- ! (CRLF) and # (CR) are TYPE items, CVIT's; h_ask has
  neither, so ASK ! is `?`. CVIT prints no final CRLF; Ruddy
  keeps its own, suppressed only when ! or $ was last, so
  `TYPE 1,!` is byte-for-byte what it always was, `TYPE !` is
  one blank line, `!!!!` four, `TYPE 1#,2` overprints. One
  separator space per comma except around !/#/$; repeated and
  trailing commas eaten (CVIT manners). Unterminated strings
  are `?` after the text printed.
- [], <> group with (), nested and mixed; flagged: a bracket
  must close with its own kind ([1+2) is `?`), and subscripts
  and calls stay () only -- X[2] is caught by the line check.
- TYPE $ walks the pool in creation order, `X=1.0000`,
  `X(3)=9.0000`, `X(-3)=99.0000`, retained % format, ordinary
  item in a list, empty pool prints nothing. Reads create
  entries (M6.1), so $ honestly shows touched zeros.
- ?FUN (fp_err 7), adapted from CVIT's F+letters+( rule to
  three-letter names: a letter right after F is a function
  attempt and must match with `(` hard against it. FZZZ(2),
  FAB(2), FABSX(2), FABS (2) are ?FUN; F, F(2), F+1 stand.
  The M6.2 check pinning FZZZ(2)=F pinned the bug; updated.
- FOR `;` body separator, with or without spaces, nested;
  the space form unchanged; no body is `?` (was a quiet
  one-assignment no-op).
- Semicolons elsewhere are `?` and store nothing: SET A=1;TYPE
  A leaves A alone. TYPE prints what preceded the `;`, then ?.
- DEC three-way IF (X) 1.1,1.2,1.3 IS cleanly distinguishable:
  Ruddy's shape is IF expr, statement, and the comma is now
  required before the value is consulted, so three-way is `?`
  for negative, zero and positive alike (was: silent no-op).
  IF (1),1.10 hits the dispatcher as a digit: `?`. Not built.
- Sweep, all loud now (41-case table in the battery): 1.2.3,
  12A, 2**3, 2+*3, trailing operator, empty expression, SET
  without =, stray ), TYPE 1 2, garbage after every handler,
  ASK bare/garbage/empty answers, bad line numbers (group
  past 255 with saturation, 1.123, 1., 0, 0.00; 0.10 and
  255.99 fine), LIBRARY FROB. Two silent corruptions beyond
  the brief: a stored line past 62 characters truncated
  quietly (now `?`, old line stands), and 9999.10 on tape
  indexed LOAD's seen-bitmap into other RAM (now `?`, LOAD
  stops). Error surface flagged: plain `?` for syntax/shape,
  ?FUN the only new message.

Residual silent cases, named honestly:

- Command words: first-letter dispatch plus skip-the-word
  means SETX, TYPEX, QUITX work as SET/TYPE/QUIT, and any
  C-word is a comment. That is the abbreviation dialect
  itself; catching misspellings wants a word table and a
  ruling on which prefixes are legal.
- A false IF body is shape-checked only: IF (0),XYZ is quiet
  until the day it runs. Same for garbage in a stored line
  that never executes, and a FOR body when... (FOR always
  runs its body at least once here, even step 0 or an empty
  range, so bodies do get checked -- pre-existing semantics,
  flagged, not changed).
- Direct GO with a line number sets current_line and returns
  to the prompt without running; GO/DO to a line that does
  not exist fall to the next line or the end, quietly.
  WRITE and LIBRARY SAVE inside a program clobber current_line
  (pre-existing). These are flow semantics, not parsing;
  they want a ruling, not a side effect.
- Partial output before a `?`: TYPE items before the error
  printed, a % format before trailing garbage is retained,
  ASK variables before a bad answer stored. SET is atomic.
- readline drops characters past 250 in one direct line;
  ASK "prompt" with no variable just prints the prompt.

Battery 276 -> 336 PASS / 0 FAIL on quack (one check updated:
FZZZ); ROM 65,536 bytes, rebuild byte-identical, zero 0F 8x
in the listing, cpu 8086 standing guard.

### M6.5 -- acceptance, and what is left to rule

- A table/array program V0.5 could not write at all.
- Calendar-style `FITR` work (after M6.2), dullboy, and the
  full existing batteries still green.
- Docs brought current (`docs/focal.md` still describes V0.5
  limits), and the banner version bump is Randall's decision,
  not a side effect of a milestone.
- If wanted, full semicolons + DEC three-way IF, estimated
  from M6.4's insides: three-way is the small half (the shape
  is already distinguished at the comma; parse up to three
  line numbers CVIT-style and set current_line, plus a ruling
  on missing targets and direct mode). Full semicolons are
  the real work: every handler assumes the whole buffer, and
  M6.4's check_eol sites are exactly the seams -- each becomes
  "end of statement: 0 or ;", execute_buffer gains a loop that
  re-dispatches the remainder, and FOR/IF/COMMENT/string/ASK
  (readline eats the buffer; ask_line is the precedent) each
  need their boundary argued. A milestone of its own, roughly
  M6.4-sized, mostly boundary tests. E format still wants the
  manual page and the DEC-vs-CVIT pick; banner still Randall's.

## Open questions for Randall

1. Ratify `%0` as the restore-legacy spelling, and pick E
   format: DEC `%` alone, CVIT automatic, or neither?
2. Audit rulings: IF form (both, or DEC three-way only),
   full semicolons as their own milestone or not, TYPE $
   and brackets in or out?
3. Banner version when this lands (V0.6? V1.0?).
4. Ratify or overturn M6.2's flagged defaults: exponent
   past int16 is `?OVF` (CVIT clamps), negative exponent
   reciprocates the base first, FRAN replays from BOOT and
   continues across RESET, unknown F-names stay variable F
   (CVIT: `?FUN`).
5. Remove the emulator's 386-style 0F 8x support, so the
   next relapse fails loudly instead of running?

## Standing constraints

- Pure 8086: zero 0F 8x near conditional jumps in the listing.
  M6.1 found this had already slipped: 22 pre-existing 0F 8x
  jumps (post-M5.2, identical in main; the emulator executes
  them, a real 8086 would not). All trampolined, and the source
  now carries `cpu 8086` so NASM refuses a relapse.
- ROM stays exactly 65,536 bytes (the Makefile already checks).
- Commits are Randall's word. The 9900 port does not start
  until he says the language is finished.
