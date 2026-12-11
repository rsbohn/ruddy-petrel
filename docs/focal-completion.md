# Finishing FOCAL/86

Ruling, Randall 2026-12-10: "Finish Ruddy FOCAL first, then port
the pair" -- FOCAL and Forth go to Rhys Weatherley's TMS9900
emulator (uebios) only after Ruddy's FOCAL is a language worth
porting. This document is the completion plan. V0.5 was
milestone-complete (paper tape was the last item on its list),
not FOCAL-complete. Done 2026-12-11: M6.1-M6.6 below,
banner FOCAL/86 V1.0, 418 checks; reference in docs/focal.md.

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

### M6.5 -- full semicolons + DEC three-way IF, calendar probe (done 2026-12-11, uncommitted)

Both forms of IF, chains everywhere, and CVIT's calendar as the
acceptance probe. The mechanism is small on purpose:
execute_buffer became a chain loop in front of the old
one-statement dispatcher. A statement ends at NUL or `;` and
nowhere else (no CVIT implicit separation -- M6.4's loud
garbage stays loud); check_eos is check_eol grown a semicolon
and leaves stmt_next at the remainder, which is shifted to
buffer[0] and dispatched fresh, so no handler signature
changed. One flow byte says "a statement moved current_line"
(GO, taken three-way IF, RETURN): the chain remainder is
unreachable, a FOR body abandons its loop, and the program
loop above follows current_line. QUIT and every error ride
program_abort as always. A running depth counts live program
loops (run + DO), which is how GO/IF know a jump is theirs to
make versus a run to start from the prompt. DO, ASK and
LIBRARY LOAD destroy the buffer, so each parks its remainder
first (DO per depth, 8 x 256 at 0x0500; LOAD one slot, it runs
no code; ASK's already lives in ask_line).

Decisions, CVIT precedent unless flagged:

- Empty statements are free: leading `;;`, trailing `;`,
  spaces between. FOR owns the rest of the line as a full
  chain (a nested FOR eats the rest), nonzero IF likewise
  (false skips all of it, still shape-unchecked), COMMENT
  owns it whole -- `COMMENT X;ERASE` erases nothing, tested
  in that exact shape -- and `;` in strings is literal.
- FOR is PRE-TEST now, CVIT/DEC, retiring the M6.4 residual:
  FOR I=1,0 runs zero times and leaves I at its start (the
  calendar's November 2026, 1st a Sunday, W=0, is exactly
  this). Positive step exits past the limit, negative below;
  normal exit leaves the first value past. Step 0 counts
  positive, so an in-range FOR I=1,0,3 loops until the body
  moves I -- CVIT loops forever there too; the battery tests
  the body-moves-it case, never the hang. No body is still ?.
  GO / taken IF / RETURN / QUIT / error in a body abandon the
  loop immediately, nested loops included.
- Three-way IF coexists with Ruddy's nonzero form.
  Discrimination, deliberate: after the expression a digit
  can only be a target; a comma followed past spaces by a
  LETTER is the legacy body; a comma followed by a digit, a
  comma, `;` or end of line is a blank first target, which is
  DEC's own spelling. So `IF (X) ,,1.30` works, `IF (1),1.10`
  (M6.4's ?) is blank-negative three-way, and `IF (1),` is
  all-blank fall-through -- flagged: that last one was ? in
  M6.4 and is a quiet no-op now, because it IS a legal target
  list. Parentheses are not required beyond the expression
  parser: `IF X,TYPE X` and `IF X 1.20,,1.40` both work.
  Up to three targets, fewer fine, blanks anywhere, trailing
  comma, group targets (first line of the group), 0 and 0.00
  blank (a new ln_bad 2: key zero and nothing else wrong, so
  0.123 is still bad), missing line falls to the next quietly
  like GO. Every target and the end of statement are validated
  before the jump, selected or not: `IF (1) 999.10,1.10,1.10`,
  a fourth target, and trailing garbage are ?. A selected
  blank falls through to the `;` remainder. `IF (X)`, `IF (X);`
  and `IF (X) TYPE 5` are ?.
- Flow: GO / taken three-way / RETURN / QUIT remainders are
  unreachable (shape validated, remainder unparsed). An error
  mid-chain aborts; earlier effects stand. DO is synchronous
  and the chain continues after it; QUIT or an error inside
  stops everything. Direct GO line and a taken direct
  three-way IF RUN the program (M6.4 residual retired, CVIT
  manners); GO to a missing line falls to the next, `G 99.99`
  exits quietly, DO of a missing line or group is a no-op.
  Flagged changes riding along: a stored bare GO is now a
  jump to the start (current_line = 0), where before it
  nested a whole run_program that reset the call and FOR
  depths under its caller; inside a DO group a bare GO will
  therefore usually end the DO at the group check. A direct
  GO inside a direct FOR body shares the frame stacks and
  their caps with the program it runs.
- DO line is EXACTLY that line. It had no boundary at all --
  that line and everything after -- and no check had ever
  noticed, because the factorial test put a RETURN right
  after its target. Now CVIT's one-sided HI: nothing past the
  named key runs, a missing line is a no-op, a jump past the
  key ends the DO, a jump earlier runs back up to it (tested:
  a DO line that loops through its predecessor). DO group
  keeps its boundary; IF inside a group jumps within it,
  which is the calendar's month-name spine.
- WRITE / ERASE / LIBRARY SAVE / LOAD are proper chain
  statements that return to the loop, NOT CVIT's silent eat of
  the rest of the line. WRITE and SAVE park current_line and
  give it back -- the M6.4 residual, fixed cheaply without a
  ruling, flagged here as a deviation taken. Unmounted
  LIBRARY ? aborts chain and program (it printed ? and carried
  on); a bad tape line or a full store during LOAD aborts too,
  count still printed.
- TYPE suppresses its statement-final CRLF when `;` follows
  and is byte-for-byte itself at end of line; a bare % format
  in a chain prints no blank line, % retained. Strings joined
  !/#/$ as adjacent items (the calendar's `T " "Y!` and
  `T " "D", "Y!`); `TYPE 1 2` is still ?. A comma after a
  string keeps its old separator space. ASK chains; its answer
  stays one expression, whole line (`7;8` is ?). RETURN and
  QUIT take end-of-statement only, M6.4 validation standing.

The calendar: CVIT's fd/calendar.fo, 90 lines, in
tapes/calendar.foc with ONE mechanical adaptation -- CVIT
reads a one-digit step as tens (4.1 is 4.10), Ruddy's ruled
parse reads it plain (4.1 is step 1), so 55 one-digit-step
targets on 29 lines gained their zero; max statement 56 of 62
characters. Nothing else touched, biscvit not edited. Loaded
by LIBRARY tape in the battery (90 LINES LOADED; the first
probe said 91, because a splice-comment header line began
with a digit and stored a garbage 4.01 -- header reworded,
lesson in the tape). Arithmetic all correct, in the battery:
November 2026 has 30 days, zero blank cells, week breaks
after Saturdays 7/14/21/28; October 2026 has 31, four blank
cells, break after the 3rd; 2026-11-26 is THURSDAY, day
number 46350; 2026-10-12 to 2026-11-26 is 45 days and -45
reversed; month 13 is refused back to the menu; the whole
year prints twelve months in order (FOR M=1,12;D 10); 0 says
BYE through G 99.99.

Layout deltas, precise and deliberately not papered over --
no TYPE default was changed for the probe:

- SET prints a CRLF (ok_msg, since V0.4). The calendar sets
  variables constantly, so the transcript carries dozens of
  blank lines and every calendar cell lands on its own line
  (5.30 is `T J;S X=W+J;...`, and the SET ends the cell's
  line). This, not TYPE, is what unmakes the grid. Whether
  SET should be silent like CVIT's is a ruling worth having
  before the 9900 port; it would move many battery bytes.
- Four decimals everywhere: NOVEMBER 2026.0000, cells
  1.0000, and day number 46350 prints `4.00006350.0000`
  (H then R, no separator, as written). % format could fix a
  Ruddy-native calendar; this tape is CVIT's text verbatim.
- End-of-line TYPE still ends its line: 5.20's pad space,
  6.50's R, 7.12 DECEMBER, 8.07 SATURDAY, the blank cells
  (`   ` and CRLF, four of them in October, which is how the
  battery counts them), and 14.80's minus sign on its own
  line before 45.0000. The `;` suppression does its half:
  two-digit cells keep their leading space, prompts and
  month names sit where they should.

Residuals, named: command-word abbreviations still swallow
misspellings (SETX, any C-word); a false legacy IF body is
unread until the day it runs; SET/ERASE CRLFs above; E format
and the %0 / banner / M6.2-defaults rulings below, untouched.
Flow residuals from M6.4 are all taken: direct GO, GO/DO
missing, WRITE/SAVE current_line, FOR always-once, DO line.

Battery 336 -> 404 PASS / 0 FAIL on quack. Checks changed,
only the interim ones: SET A=1;TYPE A and the second-`;` FOR
body (were ?), three-way IF exists / IF (1), shapes, TYPE
1;TYPE 2 left the loud sweep (41 -> 40 cases), and the stored
syntax-abort line became SET A=1 XYZ. Nothing else broke --
pre-test FOR and exact DO line broke no check that pinned the
old bugs, because none did: the factorial's RETURN had been
covering for DO all along. One bug caught by the battery
during the work: a comment edit ate FOR's no-body `jmp
for_hdr_error`, and M6.4's check said so immediately. ROM
65,536 bytes, rebuild byte-identical, zero 0F 8x in the
listing's emitted bytes, cpu 8086 standing guard, code ends
near 0x2AF6 with some 54 KB of padding still free.

### M6.6 -- the finish: SET silent, TYPE CVIT manners, acceptance, docs, V1.0 (done 2026-12-11, uncommitted)

Rulings, Randall 2026-12-11: "SET goes silent, finish with docs
and V1.0" -- and, on seeing the calendar half-hold, "TYPE goes
CVIT manners, then commit V1.0." M6.1-M6.5 are committed on focal-complete (a89e546,
73d4175, 132346e, 1eeea37, cea92a7; the "uncommitted" in their
headings was true when written). This milestone is not, pending
his word, as always.

SET silent, with diff discipline rather than re-blessing. The
whole FOCAL console transcript of the battery was captured raw
before and after each change, SET and banner separately:

- Baseline (cea92a7, 404 PASS): 35,668 transcript bytes.
- SET only (ok_msg and its print removed, nothing else):
  31,574 bytes, and a state-set alignment proves the new
  transcript is the old with exactly 2,047 whole CRLF pairs
  deleted -- zero insertions, substitutions or other
  deletions. Errors from SET are therefore unchanged by
  construction, and a battery check pins ?DIV0 and ? besides.
  Exactly three checks moved: the M6.5 SET-chain byte check and
  the two calendar layout checks, updated to the captured
  bytes. Direct mode loses nothing: readline echoed the CRLF,
  the prompt follows (`SET A=5` replies with just `* `).
- Banner only (FOCAL/86 V1.0, source header rewritten from its
  stale V0.4): the transcript is exactly the SET transcript
  with 7 banner substitutions, no other byte moved. The battery
  had never pinned the banner; it does now.

ERASE and stored-line entry still print a CRLF each; those are
named manners in docs/focal.md.

TYPE goes CVIT manners, same discipline, precedent read first.
CVIT (biscvit scripts/focal.py) is unambiguous: h_type just
returns -- bare TYPE silent, ! the only newline, # CR alone, a
trailing % prints nothing -- and main_loop prints the prompt
("*", no CRLF, no trailing space) with nothing before it, so
the prompt rides the line after a direct TYPE. Ruddy mirrors
that exactly, prompt included ("* " keeps its space); a
program that ends or QUITs without ! hands the prompt its
line. Two places Ruddy deliberately does not follow: $ is
DEC's, absent in CVIT (empty pool now silent, nonempty ends
each entry in CRLF), and errors keep Ruddy's door -- CVIT's
messages lead with a CRLF, Ruddy's print where they stand and
end in one (TYPE 1,1/0 is `1.0000 ?DIV0`), because only TYPE
was ruled. Implementation is type_end becoming a bare ret;
the ROM shrank 14 bytes.

- Before (the 412-PASS tree above): 33,604 transcript bytes.
- TYPE only: 32,282 bytes, and the state-set alignment proves
  exactly 661 whole CRLF pairs deleted -- zero insertions
  (the prompt grew nothing), substitutions or other deletions.
  28 checks moved, all to the captured bytes: 14 direct-mode
  %/list checks whose expected final CRLF became the riding
  prompt, 10 byte-exact !/#/chain/IF/$ checks, the SET-chain
  check, and the three calendar layout checks (November,
  October, between). Sieve, dullboy and Mandelbrot bytes are
  unchanged block-for-block in the transcript -- they already
  chained or asked for !. Six checks added pinning the new
  manners: direct TYPE 5, TYPE 5!, bare TYPE and format-only
  silence, trailing #, error mid-TYPE, and stored TYPEs
  continuing a line across lines to QUIT.

The calendar, the picture. November 2026 after both rulings,
verbatim from the machine (CRLF as line breaks, spaces as
printed; the full session also carries the menu, prompts and
BYE, and the battery pins the rows):

```text
   NOVEMBER 2026.0000
  S  M  T  W  T  F  S
  1.0000  2.0000  3.0000  4.0000  5.0000  6.0000  7.0000
  8.0000  9.0000 10.0000 11.0000 12.0000 13.0000 14.0000
 15.0000 16.0000 17.0000 18.0000 19.0000 20.0000 21.0000
 22.0000 23.0000 24.0000 25.0000 26.0000 27.0000 28.0000
 29.0000 30.0000
```

Honest reading: the grid holds, whole. Silent SET fixed 5.30
(`T J;S X=...`); CVIT TYPE manners fixed 5.20, whose end-of-line
pad space now pads instead of breaking. October's four blank
cells sit in its first row (14 spaces, then the 1st, a
Thursday), 31 days, every row clean; the minus of -45 is in
place (`DIFFERENCE -45.0000 DAYS`); DATE still THURSDAY,
NOVEMBER 26, day number 46350; month 13 refused; the whole
year twelve months in order; 0 says BYE and exits through
G 99.99. What still shows is only four decimals, the bare
default: `NOVEMBER 2026.0000`, 46350 as `4.00006350.0000`.
The price, named: direct mode feels like CVIT now -- TYPE 5
and the prompt share a line unless you ask for !. (The grid
above is M6.6 as committed, edfbdb1. Randall ruled the four
decimals away the same day; the replaced grid is in the
bare-integers section below.)

Acceptance citizens, small:

- Dullboy, bounded: five lines of ALL WORK AND NO PLAY MAKE
  JACK A DULL BOY. (readline uppercases, as always), QUIT
  keeping GO out of the subroutine group. Exact count pinned.
- The sieve to 50, the table program V0.5 could not write:
  subscripted pool as the table, FOR with a computed step
  (`FOR J=I*I,I,50`), legacy IF bodies, a three-way IF for row
  breaks, %4.00 fields. 15 primes in three clean rows, pinned
  byte-for-byte; listing in docs/focal.md.
- Mandelbrot on the Forth battery's own ground
  (scripts/forth_battery.py: fixed point scale 64, cap 20, same
  escape test, same character map; XR -128..64 step 4, YR
  64..-64 step -8). The December same-grid attempt failed on
  V0.5 quirks; the finished language did not quirk once --
  chains, three-way IF blanks, FITR and silent SET are the
  whole program. Integers sit well inside the 24-bit mantissa
  and the divisions are by 32 and 64, so this is exact, not
  approximate: the full 17x49 grid matched the host model (the
  same model that verifies Forth, transcribed; the Forth
  battery itself was not rerun for this) byte for byte, grid
  sha256 37069daddeb559a3012dd5a5f7d9312af86e0feb4c640e5c5adf0d18e61ac7cf.
  Cost: about 205M emulator steps for GO, some 11 s wall against
  a 2 s battery -- disproportionate per build, so the full grid
  is a probe recorded here and the battery runs the identical
  program at double step (9x25, about 56M steps), verified
  against the model computed in the test, not eyeballed.

```text
     ................:::::::--**#::::............
    ...............::::::::-*+#+=-:::::..........
   ..............::::::----=#####---::::.........
  ............:::::::-=##+#########=+=+::........
  .........:::::::---=+###############=-::.......
 .....:::::-+---=---=##################+:::......
 .::::::::--=######+###################=:::......
 :::::----=+###########################-:::......
#####################################=--:::......
 :::::----=+###########################-:::......
 .::::::::--=######+###################=:::......
 .....:::::-+---=---=##################+:::......
  .........:::::::---=+###############=-::.......
  ............:::::::-=##+#########=+=+::........
   ..............::::::----=#####---::::.........
    ...............::::::::-*+#+=-:::::..........
     ................:::::::--**#::::............
```

- A V0.5-format text tape still loads and runs; the calendar
  tape is the large witness. Text was the right contract.

Docs that tell the truth: docs/focal.md rewritten as the V1.0
language reference a 9900 porter needs (commands, chains, both
IF forms, pool, functions, TYPE and %, limits, errors,
lifetimes, dialect table, board layer with label names and line
ranges; every transcript captured from the ROM or pinned in the
battery). README status and M6 section; the calendar tape's
splice header no longer claims SET blank lines. Historical
banners stay historical: operator.md's V0.1 session is labelled
illustrative, README's milestone sections say what the banner
was then, focal.asm keeps its V0.5 LIBRARY comment.

Battery 404 -> 418 PASS / 0 FAIL on quack (412 after SET and
acceptance, 6 more pinning TYPE manners). ROM exactly 65,536
bytes; interpreter 0x0000-0x2AEC, 10,989 bytes, then 54,531
bytes of 0xFF padding and the reset vector. Zero 0F at opcode
position in the listing (3,592 emitting lines parsed, prefixes
skipped; 21 lines carry a 0F operand byte, displacements and
type_bang's address, none an instruction), `cpu 8086` standing
guard. RAM: scratch and state low (0x0200 buffer, 0x0300 pool
count/FRAN/format/chain, 0x0400-0x0DFF remainder slots, 0x2200
float scratch, 0x2400 frames, 0x2800 library, 0x3000 FOR
bodies), program 0x4000-0x83FF, pool 0x8400-0x93FF, stack from
0xFFFE; asserts pin the regions apart.

### Bare integers, CVIT style (done 2026-12-11, uncommitted)

Ruling, Randall 2026-12-11, third of the day and after the V1.0
commit (edfbdb1): "Bare integers in the language, CVIT style" --
chosen over adapting the calendar with `%` formats. The banner
stays `FOCAL/86 V1.0`; whether this earns a version bump is his
call, flagged below. Uncommitted, pending his word, as always.

Precedent checked first, in CVIT's own printer (biscvit
`scripts/cpu6_float.py`, `fp_print`, called from `focal.py`'s
`h_type`; read-only). CVIT is decimal floating point and prints
six significant digits, rounded, with trailing zeros TRIMMED
(last-nonzero digit), fixed notation for decimal exponents
-3..6 and Nova-style `0.ddddddE+XX` outside it; zero is `0`,
negatives a leading minus. So CVIT's non-integers are trimmed
too -- `2.5`, not `2.5000`. Randall was briefed integers bare,
non-integers keeping Ruddy's four places, and that is what was
built: integers only, no silent trim. The full CVIT manner
(trim, six digits, automatic E) is a flagged option below, and
it is entangled with the parked E-format question.

The rule as built, in `pn_legacy` and nowhere else: legacy TYPE
(power-on / `%0`, `$` included, both callers of `print_number`)
prints an exactly integral value with no decimal point; every
non-integer keeps four fractional digits byte for byte;
`%x.yz` fields are untouched, explicit format always honored
(`%8.04,30` is still `   30.0000`, Xs and sign column included).
Integral is exact on the unpacked packed value in `wa`, which
the bignum printer never touches: zero (all-zero, so no -0
exists), exponent >= 0, or exponent -n with the 24-bit
magnitude's low n bits all clear (n >= 24 nonzero never). No
epsilon, and the rounded digits are not consulted. The edges,
all pinned: `0 -0 30 2026 -45 46350`; `1/3,2.5,0.5,-2.5,1E-3`
four places; `0.00004` and `-0.00004` still `0.0000`/`-0.0000`;
`99.99996` and `9.99996` round onto `100.0000`/`10.0000` and
keep the point, while `9999.9999` is bare `10000` only because
it is 10000 in 24 bits (spacing there is coarser than the
spelling; `(9999.9999-10000)*1000000` is 0); `FLOG(1)` and
`FEXP(-10)` are `0.0000`, series results not pretending to be
exact; `2^40` = `1099511627776`, `1E30` =
`1000000770626103479019923046400`, `1E38` likewise whole, the
exact packed values with no E format invented; mantissa edges
8388608 / -8388608 / 16777216, `123456789` as `123456800`,
`1000000.5` non-integral; FITR/FSGN/`FSQT(100)`/`FCOS(0)` bare;
FRAN decimals; `$` mixed in legacy and in `%8.04`; no -0 by
negation, multiplication or division. One new scratch byte,
`pr_bare` at 0x22E1, with overlap asserts proven to fire.

Verification, M6.6 discipline, not re-blessing. The whole FOCAL
console transcript of the 418-check battery was captured raw on
both ROMs with one scratch harness (two harness-only changes,
console bytes unaffected: EvalNumber's regex admits a bare
integer, and `&&`/`||` became non-short-circuit, because a
failing old expectation otherwise skips a side-effectful Eval
on its right and the transcript diverges by harness, not ROM --
found exactly there, at a skipped WRITE):

- edfbdb1: 32,521 bytes, 418 PASS. Bare: 28,571 bytes. A
  state-set alignment proves the new transcript is the old with
  exactly 790 x `.0000` (each after a digit) deleted -- zero
  insertions, substitutions or other deletions. The 9 `.0000`
  remaining account for themselves: three legacy series
  non-integers (`FEXP(-10)`, `FLOG(1)`, `FLOG(2.718281828)` as
  `1.0000`), four echoed inputs, two `%8.04` fields. Sieve
  `%4.00` rows, dullboy and the Mandelbrot grid are in that
  transcript, unchanged by construction; only `PRIMES 15`
  lost its point.
- 95 checks failed their old expectations; 110 check sites
  moved in all, because the 15 negative checks (`!Contains
  "99.0000"` and kin) would have passed vacuously forever.
  Every moved expectation is the captured bytes, and bare
  digits are matched with their context (CRLF, prompt, `!`, or
  the whole `Out` string), never alone -- the echo contains
  digits too. Several checks got stronger: exact `Out` strings
  where Ordered/Contains used to do. 12 checks added, the
  edges above. EvalNumber in the repo battery admits the bare
  form now, with the reason in a comment.

The calendar, the picture, replaced. `tapes/calendar.foc`
unmodified (sha256 unchanged), November 2026 verbatim from the
machine -- the three-character cells the program always meant:

```text
   NOVEMBER 2026
  S  M  T  W  T  F  S
  1  2  3  4  5  6  7
  8  9 10 11 12 13 14
 15 16 17 18 19 20 21
 22 23 24 25 26 27 28
 29 30
```

October holds too (four blank cells, 14 spaces, then `1  2  3`;
31 days); DATE is `THURSDAY, NOVEMBER 26, 2026` and
`DAY NUMBER 46350` whole -- the thousands and the rest simply
meet, no `%` anywhere; BETWEEN `DIFFERENCE 45 DAYS` and
`DIFFERENCE -45 DAYS`; the whole year twelve months in order,
February 28, December ending `27 28 29 30 31`, not one `.0000`
in the session; 0 says BYE. Month 13 still refused, in the
battery.

Battery 418 -> 430 PASS / 0 FAIL on quack. ROM exactly 65,536
bytes; interpreter 0x0000-0x2B3E, 11,071 bytes (+82 for the
exact test and its two exits), then 54,449 bytes of 0xFF
padding and the reset vector; rebuild from source
byte-identical. Zero 0F at opcode position in the listing
(3,615 emitting lines parsed, prefixes skipped; 20 lines carry
a 0F operand byte), `cpu 8086` standing guard. Docs
re-captured: focal.md transcripts, dialect table (non-integers
are a row now), limits and porter line numbers; README status.

## Shipped in V1.0, Randall can overturn

The flagged defaults, consolidated. Each was named in its
milestone; none was ratified one by one, and V1.0 ships them:

- `^` exponent outside int16 is `?OVF` (CVIT clamps to +-32767).
- A negative `^` exponent reciprocates the base first
  (`2^-1000` is `?UNF`, `0.5^-1000` is `?OVF`).
- `FRAN` replays its cold sequence from BOOT and continues
  across RESET; argument ignored.
- `%0` restores the bare legacy TYPE default; the power-on
  default is bare, not DEC padded `%8.04`.
- `IF (1),` is all-blank three-way fall-through, a quiet no-op,
  because it is a legal target list. Blank targets, group
  targets and `0` as blank likewise.
- WRITE and LIBRARY SAVE preserve current_line (taken in M6.5
  without a ruling); unmounted LIBRARY `?` aborts.
- A stored bare `GO` is a jump to the start, not a nested run;
  direct `GO` line and taken direct three-way `IF` run the
  program; missing lines fall to the next, missing `DO` is a
  no-op.
- E right after digits is always the exponent marker; brackets
  close with their own kind; subscripts and calls stay `()`;
  plain `?` for syntax, `?FUN` the only new message.
- `FSGN(0)=0`, `0^0=1`, step-0 FOR counts positive, ERASE and
  line entry still print a CRLF.

## Parked, named

- E format (`%` alone): wants the manual page and the
  DEC-vs-CVIT pick (DEC `%`, CVIT automatic, or neither). `?`
  until then, pinned. CVIT's full print manner rides with it:
  trailing zeros trimmed on non-integers too, six significant
  digits, automatic E outside decimal exponents -3..6
  (biscvit `fp_print`). Bare integers took only the integers,
  as briefed; the trim is Randall's to rule, and large integers
  print whole until then (`1E38` is 39 digits).
- A version bump for bare integers: the banner still says
  V1.0, taken without a ruling either way.
- The emulator still executes 386-style 0F 8x; removing it
  makes the next relapse fail loudly. The ROM has none.
- Invalid-value encoding: unruled, and errors as messages that
  abort is the established contract.
- Abbreviation misspellings (`SETX`, any C-word): a word table
  and a ruling on legal prefixes, if ever wanted.
- A false legacy IF body is unread until it runs; garbage in a
  stored line that never executes likewise. Partial output
  before a `?` stands. MODIFY, trace and two-letter names are
  ruled out, not parked.

## Open questions for Randall

1. E format: DEC `%` alone, CVIT automatic, or neither? And
   with it, CVIT's trailing-zero trim on non-integers
   (`2.5` for `2.5000`), or four places stand?
2. Remove the emulator's 0F 8x support?
3. Anything in "shipped, can overturn" to overturn?
4. ~~SET's CRLF, banner version, TYPE's final CRLF~~ -- ruled
   2026-12-11: SET silent, V1.0, TYPE goes CVIT manners (prompt
   rides the line, CVIT's own feel; overturnable if direct mode
   wants a fresh-line prompt). Same day, after the commit:
   "Bare integers in the language, CVIT style" -- built and
   verified above, uncommitted. The language is finished; the
   9900 port starts when he says so.
5. Does bare integers earn a banner bump (V1.1), or is it
   V1.0 as finished?

## Standing constraints

- Pure 8086: zero 0F 8x near conditional jumps in the listing.
  M6.1 found this had already slipped: 22 pre-existing 0F 8x
  jumps (post-M5.2, identical in main; the emulator executes
  them, a real 8086 would not). All trampolined, and the source
  now carries `cpu 8086` so NASM refuses a relapse.
- ROM stays exactly 65,536 bytes (the Makefile already checks).
- Commits are Randall's word. The 9900 port does not start
  until he says the language is finished.
