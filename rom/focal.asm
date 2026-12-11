; Ruddy Petrel FOCAL/86 V1.0 (M6.6, 2026-12-11; Randall: "SET
; goes silent, finish with docs and V1.0"; then, same day,
; "TYPE goes CVIT manners" -- no final CRLF)
; The finished language: group.step program lines (256 x 62),
; subscripted variables in a 512-entry pool, semicolon chains,
; both IF forms (Ruddy nonzero and DEC three-way), pre-test FOR,
; DO line/group, ASK prompts and lists, TYPE with % format, !
; # and $, COMMENT, LIBRARY SAVE/LOAD paper tape, and the
; functions FABS FSQT FSIN FCOS FATN FEXP FLOG FITR FSGN FRAN
; with ^, E literals and []/<> grouping. No silent wrong answers:
; everything typed is right or errors loudly (?OVF ?UNF ?DIV0
; ?DOM ?VAR ?FUN ?). Values are packed software floats (24-bit
; mantissa + 8-bit exponent), rounded throughout; TYPE defaults
; to bare integers, CVIT style (Randall, 2026-12-11, after the
; V1.0 commit, banner unchanged: "Bare integers in the language,
; CVIT style") and four decimal places for everything else.
; Reference: docs/focal.md; how it got
; here: docs/focal-completion.md; float oracle: FocalFloat.cs.
        bits 16
        cpu 8086                ; pure 8086, enforced: M6.1 found
                                ; 22 pre-existing 0F 8x near jumps
                                ; (post-M5.2; the emulator runs
                                ; them, a real 8086 would not) and
                                ; trampolined them all
        org 0

start:
        cli
        mov ax,0xF000
        mov ds,ax
        xor ax,ax
        mov es,ax
        mov ss,ax
        mov sp,0xFFFE
        mov si,banner
        call puts

main:
        mov byte [es:program_abort],0
        mov byte [es:call_depth],0
        mov byte [es:for_depth],0
        mov byte [es:running],0
        mov byte [es:flow],0
        mov si,prompt
        call puts
        call readline
        cmp byte [es:buffer],0
        je main
        mov al,[es:buffer]
        cmp al,'0'
        jb not_numbered
        cmp al,'9'
        ja not_numbered
        call store_line
        mov si,crlf
        call puts
        jmp main
not_numbered:
        call execute_buffer
        jmp main

; Read one command line, echoing input. Store uppercase bytes.
readline:
        mov di,buffer
read_loop:
        call getc
        cmp al,0x0D
        je read_done
        cmp al,0x0A
        je read_done
        cmp al,0x08
        je read_loop
        cmp al,'a'
        jb not_lower
        cmp al,'z'
        ja not_lower
        sub al,32
not_lower:
        cmp di,buffer+250
        jae read_loop
        mov [es:di],al
        inc di
        call putc
        jmp read_loop
read_done:
        mov byte [es:di],0
        mov si,crlf
        call puts
        ret

; SET X=expression, or SET X(expr)=expression
 do_set:
        mov si,buffer
        call skip_cmdword
        call skip_spaces
        mov al,[es:si]
        cmp al,'A'
        jb set_error
        cmp al,'Z'
        ja set_error
        call var_ref
        cmp byte [es:fp_err],0
        jne set_fp_error
        call skip_spaces
        cmp byte [es:si],'='
        jne set_error
        inc si
        push bx
        call parse_expr
        pop bx
        cmp byte [es:fp_err],0
        jne set_fp_error
        call check_eos          ; M6.5: ; ends the statement; M6.4's
        jnc set_store           ; atomicity stands: garbage stores nothing
        jmp set_error
 set_store:
        mov ax,[es:fp_a]
        mov [es:bx],ax
        mov ax,[es:fp_a+2]
        mov [es:bx+2],ax
        ret                     ; M6.6, ruling Randall 2026-12-11:
                                ; SET is silent, CVIT manners. The
                                ; ok_msg CRLF it printed since V0.4
                                ; unmade every grid a program drew
                                ; (the M6.5 calendar: each cell on
                                ; its own line). Direct mode loses
                                ; nothing: readline echoed the CRLF
                                ; already, the prompt follows.
set_fp_error:
        call fp_report_error
        ret
set_error:
        jmp do_error

; TYPE items: a double-quoted string (printed literally,
; FOCAL style), a % format spec (M6.3, below), ! (CRLF), #
; (CR alone), $ (the symbol dump, below), or an expression.
; ! and # are CVIT's h_type items (M6.4; Ruddy used to know
; ! only after a comma at the very end, read TYPE ! as 0.0000,
; and lose the 2 in TYPE 1!,2). Ruling, Randall 2026-12-11:
; "TYPE goes CVIT manners" -- no final CRLF, ever, exactly
; CVIT's h_type (biscvit scripts/focal.py: bare TYPE and a
; trailing % print nothing, ! is the only newline, # CR
; alone). The prompt is CVIT's too: main prints "* " with no
; CRLF of its own, so after a direct TYPE 5 the prompt rides
; the same line (5* , bare since the third ruling that day), and a program that ends without
; ! hands the prompt its line. TYPE 1,! is exactly what it
; always was but for the bare integer, TYPE ! is one blank line, !!!! is four, and
; TYPE 1#,2 overprints. Errors keep Ruddy's door, not CVIT's
; (CVIT's messages lead with CRLF; Ruddy's ?DIV0 and kin print
; where they stand and end in CRLF) -- only TYPE was ruled. A comma
; between items prints one separator space, except before
; !/#/$ and after !/#/$, where a space would be noise; !/#/$
; need no comma before or after them, repeated and trailing
; commas are eaten (CVIT manners), and anything else unread
; -- TYPE 1 2, a stray ) -- is ? after what
; already printed, aborting a running program. A format spec
; prints nothing itself, so its comma prints no space either,
; and a bare format line (TYPE %6.02) prints no blank line;
; the comma after a format is optional (DEC samples show both
; TYPE %6.01,A and T %1.0 FSGN(2.78)). A bare TYPE, an empty
; $ dump and a format-only line are all silent now. An
; unterminated string is ? too, after the text it managed to
; print. M6.5: ';' ends the statement (type_semi), and strings
; joined !/#/$ as adjacent items, no comma owed either side.
 do_type:
        mov si,buffer
        call skip_cmdword
        mov byte [es:type_bang],0
 type_next:
        call skip_spaces
        cmp byte [es:si],0
        jne tn_1
        jmp type_end
 tn_1:
        cmp byte [es:si],';'
        je type_semi
        cmp byte [es:si],'"'
        jne tn_2
        jmp type_string
 tn_2:
        cmp byte [es:si],'%'
        jne tn_3
        jmp type_format
 tn_3:
        cmp byte [es:si],'!'
        je type_bang_item
        cmp byte [es:si],'#'
        je type_hash
        cmp byte [es:si],'$'
        je type_dollar
        call parse_expr
        cmp byte [es:fp_err],0
        je tn_print
        jmp type_error
 tn_print:
        call print_number
        mov byte [es:type_bang],0
        jmp type_join
 type_bang_item:
        inc si
        push si
        mov si,crlf
        call puts
        pop si
        mov byte [es:type_bang],1
        jmp type_join
 type_hash:
        inc si
        mov al,0x0D             ; CR alone: overprint, CVIT's #
        call putc
        mov byte [es:type_bang],2
        jmp type_join
 type_dollar:
        inc si
        call type_dump          ; sets type_bang itself
        jmp type_join
 type_join:
        call skip_spaces
        cmp byte [es:si],0
        je type_end
        cmp byte [es:si],';'
        je type_semi
        cmp byte [es:si],','
        je tj_comma
        cmp byte [es:si],'"'
        je tj_next              ; M6.5: a string needs no comma
        cmp byte [es:si],'!'
        je tj_next
        cmp byte [es:si],'#'
        je tj_next
        cmp byte [es:si],'$'
        je tj_next
        cmp byte [es:type_bang],0
        jne tj_next             ; after !/#/string no comma is owed
        jmp do_error            ; unread text is ?, not dropped
 tj_next:
        jmp type_next
 tj_comma:
        inc si
        call skip_spaces
        cmp byte [es:si],','
        je tj_comma             ; repeats eaten, CVIT manners
        cmp byte [es:si],0
        je type_end             ; trailing comma likewise
        cmp byte [es:si],';'
        je type_semi
        cmp byte [es:type_bang],1
        je tj_next              ; !/$/#: no separator space; a
        cmp byte [es:type_bang],2
        je tj_next              ; string (3) keeps its old space
        cmp byte [es:si],'!'
        je tj_next
        cmp byte [es:si],'#'
        je tj_next
        cmp byte [es:si],'$'
        je tj_next
        mov al,' '
        call putc
        jmp type_next
 type_semi:                     ; M6.5: ; follows; hand the chain
        inc si                  ; loop the rest of the line
        mov [es:stmt_next],si
        ret
 type_end:                      ; CVIT manners, ruled 2026-12-11:
        ret                     ; no final CRLF. ! is the newline.
 type_error:
        call fp_report_error
        ret
 type_format:
        call parse_format
        jnc tf_ok
        jmp do_error
 tf_ok:
        call skip_spaces
        cmp byte [es:si],0
        jne tf_1
        ret                     ; bare format change: no output
 tf_1:
        cmp byte [es:si],','
        jne tf_next
        inc si
 tf_next:
        jmp type_next
 type_string:
        inc si
 ts_loop:
        mov al,[es:si]
        cmp al,0
        jne ts_char
        jmp do_error            ; unterminated: ?, not a shrug
 ts_char:
        cmp al,'"'
        je ts_done
        call putc
        inc si
        jmp ts_loop
 ts_done:
        inc si
        mov byte [es:type_bang],3       ; M6.5: string: next item
                                        ; may stand right against it
        jmp type_join

; type_dump: TYPE $ (M6.4; DEC's symbol dump, absent in CVIT
; too, and a silent 0.0000 here before). Walks the M6.1 pool
; in creation order, one line per entry: letter, (subscript)
; when the subscript is nonzero -- negatives included -- =,
; and the value in the retained format. X=1, X(3)=9,
; X(-3)=99 in legacy; a % field keeps its zeros. An empty pool prints nothing at all; a
; nonempty one ends each entry, the last included, in CRLF,
; so it counts as a ! for separator spaces. $ is an ordinary
; item, so TYPE "VARS",!,$ and TYPE $,9 both work; SI and the
; format state survive.
type_dump:
        push si
        mov di,var_pool
        mov cx,[es:var_count]
        jcxz td_empty
        mov byte [es:type_bang],1
td_loop:
        push cx
        push di
        mov ax,[es:di]
        add al,'A'
        call putc
        pop di
        push di
        mov ax,[es:di+2]
        test ax,ax
        jz td_eq
        push ax
        mov al,'('
        call putc
        pop ax
        test ax,ax
        jns td_pos
        push ax
        mov al,'-'
        call putc
        pop ax
        neg ax                  ; -32768 stays 32768 unsigned
td_pos:
        call print_integer
        mov al,')'
        call putc
td_eq:
        mov al,'='
        call putc
        pop di
        push di
        mov ax,[es:di+4]
        mov [es:fp_a],ax
        mov ax,[es:di+6]
        mov [es:fp_a+2],ax
        call print_number
        mov si,crlf
        call puts
        pop di
        pop cx
        add di,var_entsize
        dec cx
        jz td_done
        jmp td_loop
td_empty:
        mov byte [es:type_bang],0
td_done:
        pop si
        ret

; parse_format: SI at '%' -> retained format state, CF=1 if bad.
; DEC (1968 manual, DEC-08-AJAB-D): %x.yz, x = TOTAL digits
; output, yz = digits right of the point (written two digits,
; %8.04; %1.0 also seen, so one digit is fine), x <= 19,
; leading zeros as spaces, trailing zeros included, format
; retained until changed, Xs when the number is wider than
; the field (Tech Specs).  Ruddy one flagged addition: %0
; restores the bare legacy format (unbounded integer part,
; bare integers, four fractional digits otherwise) that is the power-on default -- the
; default itself does NOT become DEC padded %8.04, because
; every program and battery check before M6.3 relies on bare
; output.  Randall to ratify the %0 spelling.  % alone (DEC
; E format) is bad here for now; see docs/focal-completion.md.
parse_format:
        inc si                  ; past the %
        call fmt_int
        test di,di
        jz fmt_bad              ; % alone: E format, not yet
        push ax
        xor bx,bx               ; fractional digits, if a point
        cmp byte [es:si],'.'
        jne fmt_have
        inc si
        call fmt_int
        mov bx,ax
 fmt_have:
        pop ax
        test ax,ax
        jnz fmt_field
        mov byte [es:fmt_total],0       ; %0: bare legacy again
        clc
        ret
 fmt_field:
        cmp ax,19
        ja fmt_bad
        cmp bx,ax
        ja fmt_bad              ; more fractional than total
        mov [es:fmt_total],al
        mov ax,bx
        mov [es:fmt_frac],al
        clc
        ret
 fmt_bad:
        stc
        ret

; fmt_int: unsigned decimal at [es:si] -> AX (saturating past
; 100, so a huge field is simply bad), DI = digits read.
fmt_int:
        xor ax,ax
        xor di,di
 fmt_i_loop:
        mov cl,[es:si]
        cmp cl,'0'
        jb fmt_i_done
        cmp cl,'9'
        ja fmt_i_done
        cmp ax,100
        jae fmt_i_skip
        push cx
        mov bx,10
        mul bx
        pop cx
        sub cl,'0'
        xor ch,ch
        add ax,cx
 fmt_i_skip:
        inc si
        inc di
        jmp fmt_i_loop
 fmt_i_done:
        ret

; Recursive descent parser. The value of an expression is left in fp_a
; (packed float) and SI advances through the input. On an arithmetic
; error the fp package sets fp_err and the parser unwinds at once;
; statement handlers report the error and nothing is stored.
parse_expr:
        call parse_term
expr_loop:
        cmp byte [es:fp_err],0
        jne expr_ret
        call skip_spaces
        cmp byte [es:si],'+'
        je expr_add
        cmp byte [es:si],'-'
        je expr_sub
expr_ret:
        ret
expr_add:
        inc si
        mov ax,[es:fp_a+2]
        push ax
        mov ax,[es:fp_a]
        push ax
        call parse_term
        pop ax
        mov [es:fp_b],ax
        pop ax
        mov [es:fp_b+2],ax
        cmp byte [es:fp_err],0
        jne expr_ret
        call fp_add
        jmp expr_loop
expr_sub:
        inc si
        mov ax,[es:fp_a+2]
        push ax
        mov ax,[es:fp_a]
        push ax
        call parse_term
        pop ax
        mov [es:fp_b],ax
        pop ax
        mov [es:fp_b+2],ax
        cmp byte [es:fp_err],0
        jne expr_ret
        call fp_swap
        call fp_sub
        jmp expr_loop

parse_term:
        call parse_power
term_loop:
        cmp byte [es:fp_err],0
        jne expr_ret
        call skip_spaces
        cmp byte [es:si],'*'
        je term_mul
        cmp byte [es:si],'/'
        je term_div
        ret
term_mul:
        inc si
        mov ax,[es:fp_a+2]
        push ax
        mov ax,[es:fp_a]
        push ax
        call parse_power
        pop ax
        mov [es:fp_b],ax
        pop ax
        mov [es:fp_b+2],ax
        cmp byte [es:fp_err],0
        je tr_a1
        jmp expr_ret
tr_a1:
        call fp_mul
        jmp term_loop
term_div:
        inc si
        mov ax,[es:fp_a+2]
        push ax
        mov ax,[es:fp_a]
        push ax
        call parse_power
        pop ax
        mov [es:fp_b],ax
        pop ax
        mov [es:fp_b+2],ax
        cmp byte [es:fp_err],0
        je tr_a2
        jmp expr_ret
tr_a2:
        call fp_swap
        call fp_div
        jmp term_loop

parse_factor:
        call skip_spaces
        cmp byte [es:fp_err],0
        je tr_a3
        jmp expr_ret
tr_a3:
        mov al,[es:si]
        cmp al,'('
        je factor_paren
        cmp al,'['
        je factor_paren
        cmp al,'<'
        je factor_paren
        cmp al,'-'
        je factor_neg
        cmp al,0x2E
        je factor_number
        cmp al,0x30
        jb factor_variable
        cmp al,0x39
        ja factor_variable
factor_number:
        call parse_number
        ret
factor_variable:
        cmp al,'F'
        jne factor_var_real
        jmp factor_try_func
factor_var_real:
        cmp al,'A'
        jb factor_bad
        cmp al,'Z'
        ja factor_bad
        call var_ref
        cmp byte [es:fp_err],0
        jne fvr_ret
        mov ax,[es:bx]
        mov [es:fp_a],ax
        mov ax,[es:bx+2]
        mov [es:fp_a+2],ax
fvr_ret:
        ret
; M6.4, root fix one: an unrecognized factor used to be a
; silent zero ([1+2] was 0, 2+*3 was 2, an empty expression
; was 0). Now it is fp_err 6, the plain ?, through the same
; plumbing as ?OVF -- reported by the handler, aborting any
; running program. FRAN() is special-cased where it lives;
; nothing else legitimately parsed a bare ) as a value.
factor_bad:
        mov byte [es:fp_err],6
        ret
; DEC grouping: (), [] and <> all group, nest and mix, but a
; bracket must close with its own kind -- [1+2) and a missing
; close are ?, not a guess. Subscripts and function calls
; stay () only; X[2] leaves the [ unread and the statement's
; end-of-line check (root fix two) says ? about it.
factor_paren:
        mov ah,')'
        cmp al,'('
        je fg_go
        mov ah,']'
        cmp al,'['
        je fg_go
        mov ah,'>'
fg_go:
        inc si
        push ax                 ; AH = the close this open wants
        call parse_expr
        pop ax
        cmp byte [es:fp_err],0
        jne factor_done
        call skip_spaces
        cmp [es:si],ah
        jne factor_bad
        inc si
factor_done:
        ret
factor_neg:
        inc si
        call parse_power        ; CVIT shape: -2^2 is -(2^2), not (-2)^2
        call fp_negate
        ret

; parse_power: right-associative ^, tighter than * and /, looser
; than nothing else (CVIT eval_power, docs/focal-completion.md).
; FOCAL-69 and CVIT agree the exponent is an integer: it is
; truncated toward zero through fp_to_int16. Ruddy differs from
; CVIT in one flagged way: an exponent outside int16 is ?OVF
; (M6.1's subscript contract), where CVIT clamps to +-32767.
; The base rides the stack across the exponent parse, so the
; fixed pw_ scratch is only ever live during one computation:
; an inner power finishes before an outer one starts computing.
parse_power:
        call parse_factor
        cmp byte [es:fp_err],0
        jne pp_ret
        call skip_spaces
        cmp byte [es:si],'^'
        je pp_go
pp_ret:
        ret
pp_go:
        inc si
        mov ax,[es:fp_a+2]
        push ax
        mov ax,[es:fp_a]
        push ax
        call parse_power        ; right-associative: 2^3^2 is 2^(3^2)
        cmp byte [es:fp_err],0
        jne pp_drop
        call fp_to_int16
        cmp byte [es:fp_err],0
        jne pp_drop
        mov [es:pw_exp],ax
        pop ax
        mov [es:pw_base],ax
        pop ax
        mov [es:pw_base+2],ax
        jmp fp_power
pp_drop:
        pop ax
        pop ax
        ret

; fp_power: fp_a = pw_base ^ pw_exp, by squaring. A negative
; exponent reciprocates the BASE first (flagged deviation from
; CVIT, which reciprocates the result): 0^-1 is ?DIV0 either
; way, but 2^-1000 is honestly ?UNF here instead of overflowing
; on the way up, and 0.5^-1000 is ?OVF. 0^0 is 1, as in CVIT.
; Errors ride the fp_err plumbing and abort like all the rest.
fp_power:
        mov ax,[es:pw_exp]
        test ax,ax
        jns fpw_pos
        neg ax                  ; -32768 stays 0x8000: 32768 unsigned
        mov [es:pw_exp],ax
        mov di,pw_base
        call fn_ldb
        mov bx,fnc_one
        call fn_ldca
        call fp_div             ; 1/base; zero base sets ?DIV0
        cmp byte [es:fp_err],0
        jne fpw_ret
        mov di,pw_base
        call fn_sta
fpw_pos:
        mov bx,fnc_one
        call fn_ldca
        mov di,pw_res
        call fn_sta
fpw_loop:
        cmp word [es:pw_exp],0
        je fpw_done
        test word [es:pw_exp],1
        jz fpw_square
        mov di,pw_res
        call fn_lda
        mov di,pw_base
        call fn_ldb
        call fp_mul
        cmp byte [es:fp_err],0
        jne fpw_ret
        mov di,pw_res
        call fn_sta
fpw_square:
        shr word [es:pw_exp],1
        cmp word [es:pw_exp],0
        je fpw_done             ; no gratuitous last squaring to overflow
        mov di,pw_base
        call fn_lda
        mov di,pw_base
        call fn_ldb
        call fp_mul
        cmp byte [es:fp_err],0
        jne fpw_ret
        mov di,pw_base
        call fn_sta
        jmp fpw_loop
fpw_done:
        mov di,pw_res
        jmp fn_lda
fpw_ret:
        ret

skip_spaces:
        cmp byte [es:si],' '
        jne skip_done
        inc si
        jmp skip_spaces
skip_done:
        ret

; M6.4, root fix two: trailing text. Handlers used to ignore
; whatever they had not read (SET A=1;TYPE A dropped the TYPE,
; GO 1.10 XYZ jumped anyway). check_eol: CF=1 if anything but
; spaces remains at [es:si]. Statements whose rest of line is
; legitimately theirs (COMMENT, FOR and IF bodies, strings)
; do not call it; their bodies are statements and check
; themselves when they run.
check_eol:
        call skip_spaces
        cmp byte [es:si],0
        je ce_ok
        stc
        ret
ce_ok:
        clc
        ret

; M6.5: check_eos is check_eol grown a semicolon. A statement
; ends at NUL or ';' and nowhere else -- no CVIT-style implicit
; separation, so M6.4's loud garbage stays loud (SET A=1 TYPE A
; is still ?). CF=0 at a clean end; a ';' leaves stmt_next
; pointing at the remainder for execute_buffer's chain loop.
; Preserves AX, like check_eol. check_eol itself survives for
; the one place a semicolon must NOT end anything: an ASK
; answer is one expression, whole line.
check_eos:
        call skip_spaces
        cmp byte [es:si],0
        je ce_ok
        cmp byte [es:si],';'
        jne ces_bad
        inc si
        mov [es:stmt_next],si
        clc
        ret
ces_bad:
        stc
        ret

; copy_z: NUL-terminated string at [es:si] to [es:di], NUL
; included. Forward copy, so shifting a remainder down to
; buffer[0] (destination at or below source) is safe.
copy_z:
        mov al,[es:si]
        mov [es:di],al
        inc si
        inc di
        test al,al
        jnz copy_z
        ret

; parse_line_arg: a required line-number argument, whole statement.
; CF=1 if no digit, a bad number (ln_bad), or trailing text.
; AX = key on success, as parse_line_number left it.
parse_line_arg:
        call skip_spaces
        mov al,[es:si]
        cmp al,'0'
        jb pla_bad
        cmp al,'9'
        ja pla_bad
        call parse_line_number
        cmp byte [es:ln_bad],0
        jne pla_bad
        jmp check_eos           ; preserves AX; ; may follow
pla_bad:
        stc
        ret

; ------------------------------------------------------------------
; Variables (M6.1, CVIT/dusky semantics): a single letter A-Z
; with an optional (expr) subscript, default 0, so X and X(0)
; are the same variable. The subscript is truncated toward
; zero to a signed 16-bit key; negatives are ordinary keys.
; Entries are created zeroed on first reference, reads
; included, in an append-only pool (var_pool, var_max entries
; of 8 bytes: word letter 0-25, word subscript, 4-byte packed
; float). Addresses never move, so a resolved address stays
; good while other entries are created. A full pool sets
; fp_err 5 (?VAR) and the statement handler reports it, like
; every other error. The count word (var_count) and the pool
; are both plain RAM and the firmware clears neither: BOOT
; clears both together, RESET preserves both.
;
; var_ref: SI -> letter (caller has checked A-Z). Returns
; BX = value address and SI past the reference; on error
; fp_err is set and BX is undefined. The letter rides the
; stack across subscript evaluation, so X(Y(2)+1) and
; X(FABS(-2)) nest safely.
var_ref:
        mov al,[es:si]
        sub al,'A'
        xor ah,ah
        inc si
        push ax                 ; letter, safe from parse_expr
        call skip_spaces
        cmp byte [es:si],'('
        jne vr_zero
        inc si
        call parse_expr
        cmp byte [es:fp_err],0
        je vr_close
        pop dx
        ret
vr_close:
        call skip_spaces
        cmp byte [es:si],')'
        je vr_closed
        mov byte [es:fp_err],6  ; X(2 and X(2] are ?, not X(2)
        pop dx
        ret
vr_closed:
        inc si
vr_convert:
        call fp_to_int16        ; AX = subscript, or fp_err
        cmp byte [es:fp_err],0
        je vr_lookup
        pop dx
        ret
vr_zero:
        xor ax,ax               ; no subscript: key 0
vr_lookup:
        pop dx                  ; DX = letter, AX = subscript
        mov di,var_pool
        mov cx,[es:var_count]
        jcxz vr_create
vr_scan:
        cmp [es:di],dx
        jne vr_next
        cmp [es:di+2],ax
        je vr_found
vr_next:
        add di,var_entsize
        loop vr_scan
vr_create:
        cmp word [es:var_count],var_max
        jae vr_full
        mov [es:di],dx
        mov [es:di+2],ax
        mov word [es:di+4],0
        mov word [es:di+6],0
        inc word [es:var_count]
vr_found:
        lea bx,[di+4]
        ret
vr_full:
        mov byte [es:fp_err],5
        ret

; fp_to_int16: AX = fp_a truncated toward zero. A magnitude
; outside int16 sets fp_err 1 (?OVF). Preserves SI. The
; magnitude is shifted as a 48-bit integer by the exponent,
; so truncation is toward zero for both signs.
fp_to_int16:
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov ax,[es:wa]
        or ax,[es:wa+2]
        or ax,[es:wa+4]
        jnz fti_nonzero
        ret                     ; zero, AX already 0
fti_nonzero:
        mov cx,[es:wa+6]        ; exponent
        cmp cx,0
        je fti_check
        jg fti_left
        neg cx
        cmp cx,48
        jb fti_rloop
        xor ax,ax               ; underflows to zero
        ret
fti_rloop:
        shr word [es:wa+4],1
        rcr word [es:wa+2],1
        rcr word [es:wa],1
        loop fti_rloop
        jmp fti_check
fti_left:
        cmp cx,48
        jae fti_ovf
fti_lloop:
        shl word [es:wa],1
        rcl word [es:wa+2],1
        rcl word [es:wa+4],1
        jc fti_ovf
        loop fti_lloop
fti_check:
        mov ax,[es:wa+2]
        or ax,[es:wa+4]
        jnz fti_ovf
        mov ax,[es:wa]
        cmp byte [es:wa+8],0
        jne fti_neg
        cmp ax,32767
        ja fti_ovf
        ret
fti_neg:
        cmp ax,32768
        ja fti_ovf
        neg ax
        ret
fti_ovf:
        mov byte [es:fp_err],1
        xor ax,ax
        ret

; Print fp_a in the retained format (M6.3).  Legacy (fmt_total
; 0, the power-on and %0 state): bare, unbounded integer part,
; minus only, and -- Randall, 2026-12-11, "Bare integers in
; the language, CVIT style" -- an exactly integral value with
; no decimal point at all (30, 2026, -45, 0), four fractional
; digits for everything else (1/3 is 0.3333, 2.5 is 2.5000:
; integers only, no trailing-zero trim).  Integral is exact on
; the packed value, never an epsilon and never the rounded
; digits: 99.99996 rounds to 100.0000 and keeps its point,
; 0.00004 keeps 0.0000, and 9999.9999 goes bare only because
; it IS 10000 in a 24-bit mantissa.  DEC field mode (%x.yz):
; a sign column (space or
; minus; Ruddy keeps minus-only, no DEC plus), x-yz integer
; digits with leading zeros as spaces, the point if yz > 0,
; yz fractional digits trailing zeros included, and X in
; every digit position (point kept) when the rounded number
; is wider than the field.  S = round(|value| * 10^yz) is
; computed exactly as a bignum in pr_arr either way: magnitude
; times 10^yz, then the binary exponent shift with a half-ulp
; rounding add when shifting right, so a value that rounds UP
; across a field boundary is decided by the rounded digits,
; not discovered later.  SI is preserved: the old printer
; clobbered it, so TYPE 1,2 quietly lost everything after the
; first number (strings first happened to work; no check had
; a number first).  Pinned in the battery now.
print_number:
        push si
        push bp                 ; bignum helpers use BP=10; DO
                                ; keeps its frame in BP
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov al,[es:wa+8]
        mov [es:pr_sign],al
        mov al,4
        cmp byte [es:fmt_total],0
        je pn_frac_n
        mov al,[es:fmt_frac]
 pn_frac_n:
        mov [es:pr_frac],al
        mov di,pr_arr
        xor ax,ax
        mov cx,16
pn_zero:
        mov [es:di],ax
        add di,2
        loop pn_zero
        mov ax,[es:wa]
        mov [es:pr_arr],ax
        mov ax,[es:wa+2]
        mov [es:pr_arr+2],ax
        mov ax,[es:wa+4]
        mov [es:pr_arr+4],ax
        xor cx,cx
        mov cl,[es:pr_frac]
        jcxz pn_shift
pn_mul:
        call pr_mul10
        loop pn_mul
 pn_shift:
        mov ax,[es:wa+6]
        test ax,ax              ; mov sets no flags; the old
                                ; add ax,4 did, by accident
        jns pn_shift_left
        neg ax
        push ax
        dec ax
        mov bx,ax
        shr bx,1
        shr bx,1
        shr bx,1
        and ax,7
        mov cl,al
        mov al,1
        shl al,cl
        mov di,pr_arr
        add di,bx
        add [es:di],al
        jnc pn_added
pn_propagate:
        inc di
        add byte [es:di],1
        jc pn_propagate
pn_added:
        pop cx
pn_shr:
        call pr_shr1
        loop pn_shr
        jmp pn_digits
pn_shift_left:
        mov cx,ax
        jcxz pn_digits
pn_shl:
        call pr_shl1
        loop pn_shl
pn_digits:
        mov byte [es:pr_cnt],0
        mov di,pr_dig
pn_gen:
        call pr_iszero
        je pn_print
        call pr_div10
        cmp byte [es:pr_cnt],64 ; pr_dig room; count stays true
        jae pn_nostore          ; (a huge field-mode value is Xs)
        mov [es:di],al
        inc di
 pn_nostore:
        inc byte [es:pr_cnt]
        jmp pn_gen
pn_print:
        cmp byte [es:fmt_total],0
        je pn_legacy
        jmp pn_field
pn_legacy:
        ; Bare-integer test, exact on the unpacked packed value
        ; in wa (magnitude, signed exponent), which the bignum
        ; work above never touched.  Zero is integral (and its
        ; sign byte is 0: fp_pack stores zero all-zero, so no
        ; -0 exists to print); exponent >= 0 is integral;
        ; exponent -n is integral exactly when the magnitude's
        ; low n bits are all clear, and n >= 24 with a nonzero
        ; 24-bit magnitude never is.  The rounded digits are
        ; not consulted, so a non-integer that rounds onto an
        ; integer at four places keeps its ".0000".
        mov byte [es:pr_bare],0
        mov ax,[es:wa]
        or ax,[es:wa+2]
        or ax,[es:wa+4]
        jz pn_bare_yes
        mov ax,[es:wa+6]
        test ax,ax
        jns pn_bare_yes
        neg ax
        cmp ax,24
        jae pn_bare_no
        mov cx,ax
        mov bx,[es:wa]
        mov dx,[es:wa+2]
 pn_bare_bits:
        shr dx,1
        rcr bx,1
        jc pn_bare_no           ; a set bit below the point
        loop pn_bare_bits
 pn_bare_yes:
        mov byte [es:pr_bare],1
 pn_bare_no:
        cmp byte [es:pr_sign],0
        je pn_lpos
        mov al,'-'
        call putc
 pn_lpos:
        cmp byte [es:pr_cnt],0
        jne pn_have
        mov al,'0'
        call putc
        cmp byte [es:pr_bare],0
        jne pr_ret              ; exact zero: 0, not 0.0000.  A
                                ; small non-integer rounded to
                                ; nothing still says 0.0000 below
        mov si,fraction
        call puts
        jmp pr_ret
pn_have:
        cmp byte [es:pr_cnt],4
        jbe pn_small
        xor ax,ax
        mov al,[es:pr_cnt]
        dec ax
        mov si,pr_dig
        add si,ax
pn_int:
        mov al,[es:si]
        add al,'0'
        call putc
        dec si
        cmp si,pr_dig+3
        ja pn_int
        cmp byte [es:pr_bare],0
        jne pr_ret              ; integral: the four digits left
                                ; in pr_dig are .0000 by
                                ; construction, and stay unprinted
        mov al,'.'
        call putc
        jmp pn_fracd
pn_small:
        mov al,'0'
        call putc
        mov al,'.'
        call putc
        mov al,4
        sub al,[es:pr_cnt]
        mov cl,al
        xor ch,ch
        jcxz pn_fracdigits
pn_zeros:
        mov al,'0'
        call putc
        loop pn_zeros
pn_fracdigits:
        xor ax,ax
        mov al,[es:pr_cnt]
        dec ax
        mov si,pr_dig
        add si,ax
pn_fd:
        mov al,[es:si]
        add al,'0'
        call putc
        dec si
        cmp si,pr_dig
        jae pn_fd
        jmp pr_ret
pn_fracd:
        mov al,[es:si]
        add al,'0'
        call putc
        dec si
        cmp si,pr_dig
        jae pn_fracd
pr_ret:
        pop bp
        pop si
        ret

; DEC field mode.  pr_need = integer digits the rounded value
; actually needs (0 below 1); pr_intf = x-yz positions for them.
pn_field:
        mov al,[es:fmt_total]
        sub al,[es:pr_frac]
        mov [es:pr_intf],al
        mov byte [es:pr_need],0
        mov al,[es:pr_cnt]
        cmp al,[es:pr_frac]
        jbe pf_sign
        sub al,[es:pr_frac]
        mov [es:pr_need],al
 pf_sign:
        mov al,' '
        cmp byte [es:pr_sign],0
        je pf_sp
        mov al,'-'
 pf_sp:
        call putc
        mov al,[es:pr_need]
        cmp al,[es:pr_intf]
        jbe pf_fits
        xor cx,cx               ; wider than the field: Xs, DEC style
        mov cl,[es:pr_intf]
        mov al,'X'
        call pr_repeat
        cmp byte [es:pr_frac],0
        je pf_over_done
        mov al,'.'
        call putc
        xor cx,cx
        mov cl,[es:pr_frac]
        mov al,'X'
        call pr_repeat
 pf_over_done:
        jmp pr_ret
 pf_fits:
        mov al,[es:pr_intf]
        sub al,[es:pr_need]
        cmp byte [es:pr_need],0
        jne pf_pad
        cmp byte [es:pr_intf],0
        je pf_pad
        dec al                  ; the printed zero below the point
 pf_pad:
        xor cx,cx
        mov cl,al
        mov al,' '
        call pr_repeat
        cmp byte [es:pr_intf],0
        je pf_fracpart
        cmp byte [es:pr_need],0
        jne pf_intdigits
        mov al,'0'
        call putc
        jmp pf_fracpart
 pf_intdigits:
        xor ax,ax
        mov al,[es:pr_cnt]
        dec ax
        mov si,pr_dig
        add si,ax
        xor cx,cx
        mov cl,[es:pr_need]
 pf_id:
        mov al,[es:si]
        add al,'0'
        call putc
        dec si
        loop pf_id
 pf_fracpart:
        cmp byte [es:pr_frac],0
        jne pf_point
        jmp pr_ret
 pf_point:
        mov al,'.'
        call putc
        xor bx,bx
        mov bl,[es:pr_frac]
        dec bx                  ; digit index, high to low
 pf_fd:
        xor al,al
        cmp bl,[es:pr_cnt]
        jae pf_fz               ; past the generated digits: zero
        mov si,pr_dig
        add si,bx
        mov al,[es:si]
 pf_fz:
        add al,'0'
        call putc
        dec bx
        jns pf_fd
        jmp pr_ret

; pr_repeat: AL, CX times (CX may be 0).  putc preserves AX.
pr_repeat:
        jcxz pr_r_done
 pr_r_loop:
        call putc
        loop pr_r_loop
 pr_r_done:
        ret

; pr_mul10: pr_arr *= 10 (32 bytes).  Preserves CX for the caller.
pr_mul10:
        push cx
        mov di,pr_arr
        mov cx,32
        xor bx,bx               ; carry
        mov bp,10
 pr_m10_l:
        mov al,[es:di]
        xor ah,ah
        mul bp
        add ax,bx
        mov [es:di],al
        mov bl,ah
        xor bh,bh
        inc di
        loop pr_m10_l
        pop cx
        ret

; Bignum helpers for pr_arr (32 bytes, little-endian).
pr_shl1:
        push cx
        mov di,pr_arr
        mov cx,32
        clc
pr_shl1_l:
        rcl byte [es:di],1
        inc di
        loop pr_shl1_l
        pop cx
        ret
pr_shr1:
        push cx
        mov di,pr_arr+31
        mov cx,32
        clc
pr_shr1_l:
        rcr byte [es:di],1
        dec di
        loop pr_shr1_l
        pop cx
        ret
pr_iszero:
        push di
        mov di,pr_arr
        mov cx,32
        xor al,al
pr_iz_l:
        or al,[es:di]
        inc di
        loop pr_iz_l
        test al,al
        pop di
        ret
pr_div10:
        push di
        mov bp,10
        mov di,pr_arr+31
        mov cx,32
        xor bx,bx
pr_d10_l:
        mov ah,bl
        mov al,[es:di]
        xor dx,dx
        div bp
        mov [es:di],al
        mov bx,dx
        dec di
        loop pr_d10_l
        mov al,bl
        pop di
        ret

; ------------------------------------------------------------------
; Software floating point, mirroring FocalFloat.cs exactly.
; Packed: 24-bit two's-complement mantissa (3 bytes, little-endian)
; followed by an 8-bit two's-complement exponent. Working values are
; unpacked into wa/wb: magnitude words at +0,+2,+4 (48-bit),
; exponent (signed word) at +6, sign (0/1) at +8.
; Errors set fp_err (1 overflow, 2 underflow, 3 divide-by-zero,
; 4 domain, 5 variable pool full) and
; leave fp_a alone; statement handlers report them.

; fp_unpack: BX -> packed (ES), DI -> working (ES). Preserves SI.
fp_unpack:
        mov ax,[es:bx]
        mov [es:di],ax
        mov al,[es:bx+2]
        xor ah,ah
        mov [es:di+2],ax
        xor ax,ax
        mov [es:di+4],ax
        mov byte [es:di+8],0
        test byte [es:bx+2],0x80
        jz fp_unpack_exp
        mov byte [es:di+8],1
        xor ax,ax
        sub ax,[es:di]
        mov [es:di],ax
        mov al,0
        sbb al,[es:di+2]
        mov [es:di+2],al
fp_unpack_exp:
        mov al,[es:bx+3]
        cbw
        mov [es:di+6],ax
        ret

; fp_pack: normalize wa and store the packed result in fp_a.
fp_pack:
        mov ax,[es:wa]
        or ax,[es:wa+2]
        or ax,[es:wa+4]
        jnz fp_pack_nz
        xor ax,ax
        mov [es:fp_a],ax
        mov [es:fp_a+2],ax
        ret
fp_pack_nz:
        mov ax,0x003F
        cmp byte [es:wa+8],0
        je fp_pack_lim
        mov ax,0x0040
fp_pack_lim:
        mov [es:fp_lim],ax
        mov ax,[es:wa]
        mov [es:fp_t],ax
        mov ax,[es:wa+2]
        mov [es:fp_t+2],ax
        mov ax,[es:wa+4]
        mov [es:fp_t+4],ax
        xor dx,dx
fp_pack_count:
        mov ax,[es:fp_t+4]
        test ax,ax
        jnz fp_pack_shift1
        mov ax,[es:fp_t+2]
        cmp ax,[es:fp_lim]
        ja fp_pack_shift1
        jb fp_pack_round
        cmp byte [es:wa+8],0
        je fp_pack_round
        cmp word [es:fp_t],0
        jne fp_pack_shift1
        jmp fp_pack_round
fp_pack_shift1:
        shr word [es:fp_t+4],1
        rcr word [es:fp_t+2],1
        rcr word [es:fp_t],1
        inc dx
        jmp fp_pack_count
fp_pack_round:
        test dx,dx
        jne tr_b1
        jmp fp_pack_left
tr_b1:
        mov [es:fp_sh],dx
        dec dx
        jz fp_pack_lastbit
fp_pack_shloop:
        shr word [es:wa+4],1
        rcr word [es:wa+2],1
        rcr word [es:wa],1
        dec dx
        jnz fp_pack_shloop
fp_pack_lastbit:
        mov cl,[es:wa]
        and cl,1
        shr word [es:wa+4],1
        rcr word [es:wa+2],1
        rcr word [es:wa],1
        test cl,cl
        jz fp_pack_adj
        add word [es:wa],1
        adc word [es:wa+2],0
        adc word [es:wa+4],0
fp_pack_adj:
        mov ax,[es:fp_sh]
        add [es:wa+6],ax
        mov ax,[es:wa+4]
        test ax,ax
        jnz fp_pack_over1
        mov ax,[es:wa+2]
        cmp ax,[es:fp_lim]
        ja fp_pack_over1
        jb fp_pack_left
        cmp byte [es:wa+8],0
        je fp_pack_left
        cmp word [es:wa],0
        je fp_pack_left
fp_pack_over1:
        shr word [es:wa+4],1
        rcr word [es:wa+2],1
        rcr word [es:wa],1
        inc word [es:wa+6]
fp_pack_left:
        mov ax,[es:wa+4]
        test ax,ax
        jnz fp_pack_range
        mov ax,[es:wa+2]
        cmp ax,0x0020
        jae fp_pack_range
        shl word [es:wa],1
        rcl word [es:wa+2],1
        rcl word [es:wa+4],1
        dec word [es:wa+6]
        jmp fp_pack_left
fp_pack_range:
        mov ax,[es:wa+6]
        cmp ax,127
        jg fp_pack_ovf
        cmp ax,-128
        jl fp_pack_unf
        cmp byte [es:wa+8],0
        je fp_pack_store
        xor ax,ax
        sub ax,[es:wa]
        mov [es:wa],ax
        mov al,0
        sbb al,[es:wa+2]
        mov [es:wa+2],al
fp_pack_store:
        mov ax,[es:wa]
        mov [es:fp_a],ax
        mov al,[es:wa+2]
        mov [es:fp_a+2],al
        mov al,[es:wa+6]
        mov [es:fp_a+3],al
        ret
fp_pack_ovf:
        mov byte [es:fp_err],1
        ret
fp_pack_unf:
        mov byte [es:fp_err],2
        ret

; fp_add / fp_sub: fp_a = fp_a + fp_b, fp_a = fp_a - fp_b.
fp_add:
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov bx,fp_b
        mov di,wb
        call fp_unpack
        jmp fp_add_core
fp_sub:
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov bx,fp_b
        mov di,wb
        call fp_unpack
        xor byte [es:wb+8],1
        jmp fp_add_core
fp_add_core:
        mov ax,[es:wa]
        or ax,[es:wa+2]
        or ax,[es:wa+4]
        jnz fp_add_a_nz
        mov ax,[es:wb]
        mov [es:wa],ax
        mov ax,[es:wb+2]
        mov [es:wa+2],ax
        mov ax,[es:wb+4]
        mov [es:wa+4],ax
        mov ax,[es:wb+6]
        mov [es:wa+6],ax
        mov al,[es:wb+8]
        mov [es:wa+8],al
        jmp fp_pack
fp_add_a_nz:
        mov ax,[es:wb]
        or ax,[es:wb+2]
        or ax,[es:wb+4]
        jne tr_c1
        jmp fp_pack
tr_c1:
        mov ax,[es:wa+6]
        cmp ax,[es:wb+6]
        jge fp_add_ordered
        mov ax,[es:wa]
        mov [es:fp_t],ax
        mov ax,[es:wa+2]
        mov [es:fp_t+2],ax
        mov ax,[es:wa+4]
        mov [es:fp_t+4],ax
        mov ax,[es:wa+6]
        mov [es:fp_t+6],ax
        mov al,[es:wa+8]
        mov [es:fp_t+8],al
        mov ax,[es:wb]
        mov [es:wa],ax
        mov ax,[es:wb+2]
        mov [es:wa+2],ax
        mov ax,[es:wb+4]
        mov [es:wa+4],ax
        mov ax,[es:wb+6]
        mov [es:wa+6],ax
        mov al,[es:wb+8]
        mov [es:wa+8],al
        mov ax,[es:fp_t]
        mov [es:wb],ax
        mov ax,[es:fp_t+2]
        mov [es:wb+2],ax
        mov ax,[es:fp_t+4]
        mov [es:wb+4],ax
        mov ax,[es:fp_t+6]
        mov [es:wb+6],ax
        mov al,[es:fp_t+8]
        mov [es:wb+8],al
fp_add_ordered:
        mov ax,[es:wa+6]
        sub ax,[es:wb+6]
        cmp ax,24
        jle tr_c2
        jmp fp_pack
tr_c2:
        mov cx,ax
        jcxz fp_add_aligned
fp_add_shl:
        shl word [es:wa],1
        rcl word [es:wa+2],1
        rcl word [es:wa+4],1
        loop fp_add_shl
fp_add_aligned:
        mov ax,[es:wb+6]
        mov [es:wa+6],ax
        mov al,[es:wa+8]
        cmp al,[es:wb+8]
        jne fp_add_diff
        mov ax,[es:wb]
        add [es:wa],ax
        mov ax,[es:wb+2]
        adc [es:wa+2],ax
        mov ax,[es:wb+4]
        adc [es:wa+4],ax
        jmp fp_pack
fp_add_diff:
        mov ax,[es:wa+4]
        cmp ax,[es:wb+4]
        ja fp_add_sub_b
        jb fp_add_sub_a
        mov ax,[es:wa+2]
        cmp ax,[es:wb+2]
        ja fp_add_sub_b
        jb fp_add_sub_a
        mov ax,[es:wa]
        cmp ax,[es:wb]
        ja fp_add_sub_b
        jb fp_add_sub_a
        xor ax,ax
        mov [es:wa],ax
        mov [es:wa+2],ax
        mov [es:wa+4],ax
        jmp fp_pack
fp_add_sub_b:
        mov ax,[es:wb]
        sub [es:wa],ax
        mov ax,[es:wb+2]
        sbb [es:wa+2],ax
        mov ax,[es:wb+4]
        sbb [es:wa+4],ax
        jmp fp_pack
fp_add_sub_a:
        mov ax,[es:wa]
        sub [es:wb],ax
        mov ax,[es:wa+2]
        sbb [es:wb+2],ax
        mov ax,[es:wa+4]
        sbb [es:wb+4],ax
        mov ax,[es:wb]
        mov [es:wa],ax
        mov ax,[es:wb+2]
        mov [es:wa+2],ax
        mov ax,[es:wb+4]
        mov [es:wa+4],ax
        mov al,[es:wb+8]
        mov [es:wa+8],al
        jmp fp_pack

; fp_mul: fp_a = fp_a * fp_b.
fp_mul:
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov bx,fp_b
        mov di,wb
        call fp_unpack
        mov ax,[es:wa]
        or ax,[es:wa+2]
        or ax,[es:wa+4]
        jz fp_mul_zero
        mov ax,[es:wb]
        or ax,[es:wb+2]
        or ax,[es:wb+4]
        jnz fp_mul_go
fp_mul_zero:
        xor ax,ax
        mov [es:wa],ax
        mov [es:wa+2],ax
        mov [es:wa+4],ax
        jmp fp_pack
fp_mul_go:
        mov al,[es:wa+8]
        xor al,[es:wb+8]
        mov [es:wa+8],al
        mov ax,[es:wb+6]
        add [es:wa+6],ax
        xor ax,ax
        mov [es:fp_t],ax
        mov [es:fp_t+2],ax
        mov [es:fp_t+4],ax
        mov ax,[es:wa]
        mov bx,[es:wb]
        mul bx
        mov [es:fp_t],ax
        mov [es:fp_t+2],dx
        mov ax,[es:wa]
        mov bx,[es:wb+2]
        mul bx
        add [es:fp_t+2],ax
        adc [es:fp_t+4],dx
        mov ax,[es:wa+2]
        mov bx,[es:wb]
        mul bx
        add [es:fp_t+2],ax
        adc [es:fp_t+4],dx
        mov ax,[es:wa+2]
        mov bx,[es:wb+2]
        mul bx
        add [es:fp_t+4],ax
        mov ax,[es:fp_t]
        mov [es:wa],ax
        mov ax,[es:fp_t+2]
        mov [es:wa+2],ax
        mov ax,[es:fp_t+4]
        mov [es:wa+4],ax
        jmp fp_pack

; fp_div: fp_a = fp_a / fp_b, quotient rounded (never truncated).
fp_div:
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov bx,fp_b
        mov di,wb
        call fp_unpack
        mov ax,[es:wb]
        or ax,[es:wb+2]
        or ax,[es:wb+4]
        jnz fp_div_nz
        mov byte [es:fp_err],3
        ret
fp_div_nz:
        mov ax,[es:wa]
        or ax,[es:wa+2]
        or ax,[es:wa+4]
        jne tr_c3
        jmp fp_pack
tr_c3:
        mov al,[es:wa+8]
        xor al,[es:wb+8]
        mov [es:wa+8],al
        mov ax,[es:wa+6]
        sub ax,[es:wb+6]
        sub ax,22
        mov [es:wa+6],ax
        mov ax,[es:wa]
        mov [es:fp_num],ax
        mov ax,[es:wa+2]
        mov [es:fp_num+2],ax
        mov ax,[es:wa+4]
        mov [es:fp_num+4],ax
        mov cx,22
fp_div_shl:
        shl word [es:fp_num],1
        rcl word [es:fp_num+2],1
        rcl word [es:fp_num+4],1
        loop fp_div_shl
        xor ax,ax
        mov [es:fp_rem],ax
        mov [es:fp_rem+2],ax
        mov [es:fp_quo],ax
        mov [es:fp_quo+2],ax
        mov cx,48
fp_div_loop:
        shl word [es:fp_num],1
        rcl word [es:fp_num+2],1
        rcl word [es:fp_num+4],1
        rcl word [es:fp_rem],1
        rcl word [es:fp_rem+2],1
        shl word [es:fp_quo],1
        rcl word [es:fp_quo+2],1
        mov ax,[es:fp_rem+2]
        cmp ax,[es:wb+2]
        ja fp_div_sub
        jb fp_div_next
        mov ax,[es:fp_rem]
        cmp ax,[es:wb]
        jb fp_div_next
fp_div_sub:
        mov ax,[es:wb]
        sub [es:fp_rem],ax
        mov ax,[es:wb+2]
        sbb [es:fp_rem+2],ax
        or word [es:fp_quo],1
fp_div_next:
        loop fp_div_loop
        mov ax,[es:fp_rem]
        mov bx,[es:fp_rem+2]
        shl ax,1
        rcl bx,1
        jc fp_div_roundup
        cmp bx,[es:wb+2]
        ja fp_div_roundup
        jb fp_div_noround
        cmp ax,[es:wb]
        jb fp_div_noround
fp_div_roundup:
        add word [es:fp_quo],1
        adc word [es:fp_quo+2],0
fp_div_noround:
        mov ax,[es:fp_quo]
        mov [es:wa],ax
        mov ax,[es:fp_quo+2]
        mov [es:wa+2],ax
        xor ax,ax
        mov [es:wa+4],ax
        jmp fp_pack

; parse_number: decimal literal at [es:si] -> fp_a; si ends past it.
; Digits accumulate into a 48-bit integer (num_acc, at most 14
; significant digits) with a decimal exponent (num_e10); the value
; is packed once, then scaled by 10^e10 one power at a time.
; Mirrors FocalFloat.FromDecimal in the C# oracle. M6.4: an
; E exponent (6.02E2, 1E-3, 1E+3, .5E2 -- CVIT has these;
; Ruddy read 1E2 as 1 and dropped the rest) folds straight
; into num_e10, so overflow and underflow are the scaling
; loop's own ?OVF/?UNF and 0E999 is plain zero. E right after
; digits is ALWAYS the exponent marker: 2E and 2E+ are ?,
; never 2 and never 2 times the variable (2*E is that, and E
; alone is still a variable). A point with no digits at all
; is ? too. The exponent saturates while reading, so 1E9999
; neither hangs nor wraps: the scale loop errors in dozens
; of steps, long before the count runs out.
parse_number:
        xor ax,ax
        mov [es:num_acc],ax
        mov [es:num_acc+2],ax
        mov [es:num_acc+4],ax
        mov [es:num_e10],ax
        mov byte [es:num_started],0
        mov byte [es:num_sig],0
        mov byte [es:num_digits],0
pn_int_loop:
        mov al,[es:si]
        cmp al,0x2E
        je pn_point
        cmp al,0x30
        jb pn_maybe_e
        cmp al,0x39
        ja pn_maybe_e
        call pn_take
        jc pn_int_extra
        jmp pn_int_next
pn_int_extra:
        inc word [es:num_e10]
pn_int_next:
        inc si
        jmp pn_int_loop
pn_point:
        inc si
pn_frac_loop:
        mov al,[es:si]
        cmp al,0x30
        jb pn_maybe_e
        cmp al,0x39
        ja pn_maybe_e
        call pn_take
        jc pn_frac_next
        dec word [es:num_e10]
pn_frac_next:
        inc si
        jmp pn_frac_loop
pn_maybe_e:
        cmp byte [es:num_digits],0
        je pn_bad               ; a bare . is not zero any more
        cmp byte [es:si],'E'
        jne pn_convert
        inc si
        mov byte [es:num_esign],0
        cmp byte [es:si],'-'
        jne pn_e_plus
        mov byte [es:num_esign],1
        inc si
        jmp pn_e_digits
pn_e_plus:
        cmp byte [es:si],'+'
        jne pn_e_digits
        inc si
pn_e_digits:
        xor ax,ax               ; exponent, saturating
        xor cx,cx               ; digits read
pn_e_loop:
        mov dl,[es:si]
        cmp dl,'0'
        jb pn_e_done
        cmp dl,'9'
        ja pn_e_done
        inc cx
        inc si
        cmp ax,2000
        jae pn_e_loop           ; big enough: eat, do not wrap
        sub dl,'0'
        xor dh,dh
        push dx
        mov bx,10
        mul bx
        pop dx
        add ax,dx
        jmp pn_e_loop
pn_e_done:
        jcxz pn_bad             ; 2E, 2E+, 2E- : no digits, ?
        cmp byte [es:num_esign],0
        je pn_e_add
        neg ax
pn_e_add:
        add [es:num_e10],ax
        jmp pn_convert
pn_bad:
        mov byte [es:fp_err],6
        ret
pn_convert:
        mov ax,[es:num_acc]
        or ax,[es:num_acc+2]
        or ax,[es:num_acc+4]
        jnz pn_nonzero
        xor ax,ax
        mov [es:fp_a],ax
        mov [es:fp_a+2],ax
        ret
pn_nonzero:
        mov ax,10
        call fp_from_int
        mov ax,[es:fp_a]
        mov [es:fp_ten],ax
        mov ax,[es:fp_a+2]
        mov [es:fp_ten+2],ax
        mov ax,[es:num_acc]
        mov [es:wa],ax
        mov ax,[es:num_acc+2]
        mov [es:wa+2],ax
        mov ax,[es:num_acc+4]
        mov [es:wa+4],ax
        xor ax,ax
        mov [es:wa+6],ax
        mov byte [es:wa+8],0
        call fp_pack
        cmp byte [es:fp_err],0
        jne pn_ret
        cmp word [es:num_e10],0
        je pn_ret
        jg pn_scale_up
pn_scale_down:
        mov ax,[es:fp_ten]
        mov [es:fp_b],ax
        mov ax,[es:fp_ten+2]
        mov [es:fp_b+2],ax
        call fp_div
        cmp byte [es:fp_err],0
        jne pn_ret
        inc word [es:num_e10]
        jnz pn_scale_down
        ret
pn_scale_up:
        mov ax,[es:fp_ten]
        mov [es:fp_b],ax
        mov ax,[es:fp_ten+2]
        mov [es:fp_b+2],ax
        call fp_mul
        cmp byte [es:fp_err],0
        jne pn_ret
        dec word [es:num_e10]
        jnz pn_scale_up
pn_ret:
        ret

; pn_take: accumulate the ASCII digit in AL into num_acc if the
; significant-digit budget (14) allows. CF=1 when the budget is spent.
pn_take:
        inc byte [es:num_digits]
        cmp byte [es:num_sig],14
        jae pn_take_full
        sub al,0x30
        xor ah,ah
        push ax
        call pn_mul10
        pop ax
        add [es:num_acc],ax
        adc word [es:num_acc+2],0
        adc word [es:num_acc+4],0
        cmp byte [es:num_started],0
        jne pn_take_sig
        mov ax,[es:num_acc]
        or ax,[es:num_acc+2]
        or ax,[es:num_acc+4]
        jz pn_take_ok
        mov byte [es:num_started],1
pn_take_sig:
        inc byte [es:num_sig]
pn_take_ok:
        clc
        ret
pn_take_full:
        stc
        ret

; pn_mul10: num_acc *= 10 (48-bit).
pn_mul10:
        mov ax,[es:num_acc]
        mov bx,10
        mul bx
        mov [es:num_acc],ax
        mov cx,dx
        mov ax,[es:num_acc+2]
        mul bx
        add ax,cx
        adc dx,0
        mov [es:num_acc+2],ax
        mov cx,dx
        mov ax,[es:num_acc+4]
        mul bx
        add ax,cx
        adc dx,0
        mov [es:num_acc+4],ax
        ret

; fp_from_int: signed AX -> fp_a.
fp_from_int:
        mov byte [es:wa+8],0
        test ax,ax
        jns fp_fi_pos
        mov byte [es:wa+8],1
        neg ax
fp_fi_pos:
        mov [es:wa],ax
        xor ax,ax
        mov [es:wa+2],ax
        mov [es:wa+4],ax
        mov [es:wa+6],ax
        jmp fp_pack

; fp_negate: fp_a = -fp_a, in place on the packed form.
fp_negate:
        mov al,[es:fp_a]
        or al,[es:fp_a+1]
        or al,[es:fp_a+2]
        jz fp_neg_ret
        xor ax,ax
        sub ax,[es:fp_a]
        mov [es:fp_a],ax
        mov al,0
        sbb al,[es:fp_a+2]
        mov [es:fp_a+2],al
fp_neg_ret:
        ret

; fp_swap: exchange fp_a and fp_b.
fp_swap:
        mov ax,[es:fp_a]
        mov [es:fp_tmp],ax
        mov ax,[es:fp_a+2]
        mov [es:fp_tmp+2],ax
        mov ax,[es:fp_b]
        mov [es:fp_a],ax
        mov ax,[es:fp_b+2]
        mov [es:fp_a+2],ax
        mov ax,[es:fp_tmp]
        mov [es:fp_b],ax
        mov ax,[es:fp_tmp+2]
        mov [es:fp_b+2],ax
        ret

; fp_sign: AX = -1, 0 or +1, the FOCAL-69 classification of fp_a.
fp_sign:
        mov al,[es:fp_a]
        or al,[es:fp_a+1]
        or al,[es:fp_a+2]
        jz fp_sign_zero
        test byte [es:fp_a+2],0x80
        jnz fp_sign_neg
        mov ax,1
        ret
fp_sign_neg:
        mov ax,-1
        ret
fp_sign_zero:
        xor ax,ax
        ret

; fp_cmp: AX = -1, 0 or +1 for fp_a below, equal to, or above fp_b.
fp_cmp:
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov bx,fp_b
        mov di,wb
        call fp_unpack
        mov ax,[es:wa]
        or ax,[es:wa+2]
        or ax,[es:wa+4]
        jnz fp_cmp_a_nz
        mov ax,[es:wb]
        or ax,[es:wb+2]
        or ax,[es:wb+4]
        jnz fp_cmp_a_zero
        xor ax,ax
        ret
fp_cmp_a_zero:
        cmp byte [es:wb+8],0
        jne fp_cmp_pos1
        mov ax,-1
        ret
fp_cmp_pos1:
        mov ax,1
        ret
fp_cmp_a_nz:
        mov ax,[es:wb]
        or ax,[es:wb+2]
        or ax,[es:wb+4]
        jnz fp_cmp_both
        cmp byte [es:wa+8],0
        jne fp_cmp_neg1
        mov ax,1
        ret
fp_cmp_neg1:
        mov ax,-1
        ret
fp_cmp_both:
        mov al,[es:wa+8]
        cmp al,[es:wb+8]
        je fp_cmp_same
        cmp byte [es:wa+8],0
        jne fp_cmp_neg1
        mov ax,1
        ret
fp_cmp_same:
        mov ax,[es:wa+6]
        cmp ax,[es:wb+6]
        jg fp_cmp_gt
        jl fp_cmp_lt
        mov ax,[es:wa+4]
        cmp ax,[es:wb+4]
        ja fp_cmp_gt
        jb fp_cmp_lt
        mov ax,[es:wa+2]
        cmp ax,[es:wb+2]
        ja fp_cmp_gt
        jb fp_cmp_lt
        mov ax,[es:wa]
        cmp ax,[es:wb]
        ja fp_cmp_gt
        jb fp_cmp_lt
        xor ax,ax
        ret
fp_cmp_gt:
        mov ax,1
        jmp fp_cmp_sign
fp_cmp_lt:
        mov ax,-1
fp_cmp_sign:
        cmp byte [es:wa+8],0
        je fp_cmp_ret
        neg ax
fp_cmp_ret:
        ret

; fp_report_error: print the message for fp_err, clear it, and abort
; any running program (the ruling: errors return to the * prompt).
fp_report_error:
        mov al,[es:fp_err]
        cmp al,1
        je fp_err_ovf
        cmp al,2
        je fp_err_unf
        cmp al,3
        je fp_err_div0
        cmp al,4
        je fp_err_dom
        cmp al,5
        je fp_err_var
        cmp al,6
        je fp_err_syn
        cmp al,7
        je fp_err_fun
        ret
fp_err_ovf:
        mov si,ovf_msg
        jmp fp_err_print
fp_err_unf:
        mov si,unf_msg
        jmp fp_err_print
fp_err_div0:
        mov si,divzero_msg
        jmp fp_err_print
fp_err_dom:
        mov si,dom_msg
        jmp fp_err_print
fp_err_var:
        mov si,var_msg
        jmp fp_err_print
fp_err_syn:                     ; M6.4: syntax, the plain ?
        mov si,err_msg
        jmp fp_err_print
fp_err_fun:                     ; M6.4: unknown F-name, CVIT's ?FUN
        mov si,fun_msg
fp_err_print:
        call puts
        mov byte [es:fp_err],0
        mov byte [es:program_abort],1
        ret

; Store or replace a numbered line. Records are fixed-size
; (prog_recsize bytes, prog_records of them at program): word
; line number, byte length, then 63 bytes of statement text.
store_line:
        mov byte [es:store_ok],1
        mov si,buffer
        call parse_line_number
        cmp byte [es:ln_bad],0
        je store_shape
        jmp store_bad
 store_shape:
        mov [es:line_temp],ax
        call skip_spaces
        cmp byte [es:si],0
        je store_delete
        mov bx,si               ; M6.4: past 62 characters is
        xor dx,dx               ; ?, not a quiet truncation;
 store_len:                     ; the old line, if any, stands
        cmp byte [es:bx],0
        je store_fits
        inc bx
        inc dx
        cmp dx,62
        jbe store_len
        jmp store_bad
 store_fits:
        mov di,program
        mov cx,prog_records
store_scan:
        mov ax,[es:di]
        cmp ax,[es:line_temp]
        je store_here
        cmp ax,0
        je store_here
        add di,prog_recsize
        loop store_scan
        mov byte [es:store_ok],0
        mov si,err_msg
        call puts
        ret
store_here:
        mov ax,[es:line_temp]
        mov [es:di],ax
        lea bx,[di+3]
        xor dx,dx
store_copy:
        mov al,[es:si]
        cmp al,0
        je store_end
        cmp dx,62
        jae store_end
        mov [es:bx],al
        inc si
        inc bx
        inc dx
        jmp store_copy
store_end:
        mov byte [es:bx],0
        mov [es:di+2],dl
store_done:
        ret
store_bad:
        mov byte [es:store_ok],0
        mov si,err_msg
        call puts
        ret

store_delete:
        mov di,program
        mov cx,prog_records
sd_scan:
        mov ax,[es:di]
        cmp ax,[es:line_temp]
        je sd_found
        add di,prog_recsize
        loop sd_scan
        ret
sd_found:
        mov word [es:di],0
        mov byte [es:di+2],0
        ret

; parse_line_number: group[.step] at [es:si] -> AX = key.
; Step parse (ruling, Randall 2026-12-04): the step is a plain
; integer of up to two digits -- 2.5 and 2.05 are step 5 (key 205),
; 2.50 is step 50 (key 250), and 1.1 (step 1) differs from 1.10
; (step 10). Key = group*100 + step. A bare group leaves
; ln_hasdot = 0 and key = group*100.
; M6.4: ln_bad marks a number out of shape -- group past 255
; (the DO frame holds a byte; the group saturates while
; reading so 99999.10 cannot wrap into a real line), a point
; with no step digits, a third step digit (1.123 used to store
; the text "3 ..."), or key zero (0 and 0.00 are the empty
; record, so 0 TYPE 1 used to vanish). Group 0 with a step
; (0.10) still works. Callers decide what bad means: ? at the
; keyboard, a stopped LOAD on tape.
parse_line_number:
        mov byte [es:ln_bad],0
        call skip_spaces
        xor ax,ax
pln_group:
        mov dl,[es:si]
        cmp dl,'0'
        jb pln_have_group
        cmp dl,'9'
        ja pln_have_group
        cmp ax,1000
        jae pln_gskip           ; saturate: eat, do not wrap
        sub dl,'0'
        xor dh,dh
        push dx
        mov bx,10
        mul bx
        pop dx
        add ax,dx
 pln_gskip:
        inc si
        jmp pln_group
pln_have_group:
        mov [es:ln_group],ax
        mov bx,100
        mul bx
        mov [es:ln_key],ax
        mov byte [es:ln_hasdot],0
        cmp byte [es:si],'.'
        jne pln_done
        inc si
        mov byte [es:ln_hasdot],1
        xor dx,dx
        xor cx,cx
pln_step:
        cmp cx,2
        jae pln_have_step
        mov al,[es:si]
        cmp al,'0'
        jb pln_have_step
        cmp al,'9'
        ja pln_have_step
        sub al,'0'
        xor ah,ah
        push ax
        mov ax,dx
        mov bx,10
        mul bx
        mov dx,ax
        pop ax
        add dx,ax
        inc si
        inc cx
        jmp pln_step
pln_have_step:
        test cx,cx
        jnz pln_step_digits
        mov byte [es:ln_bad],1  ; 1. with no step
 pln_step_digits:
        mov al,[es:si]
        cmp al,'0'
        jb pln_step_ok
        cmp al,'9'
        ja pln_step_ok
        mov byte [es:ln_bad],1  ; a third step digit
 pln_step_ok:
        mov ax,[es:ln_key]
        add ax,dx
        mov [es:ln_key],ax
pln_done:
        cmp word [es:ln_group],255
        jbe pln_range_ok
        mov byte [es:ln_bad],1
 pln_range_ok:
        mov ax,[es:ln_key]
        test ax,ax
        jnz pln_ret
        cmp byte [es:ln_bad],0
        jne pln_ret
        mov byte [es:ln_bad],2  ; key zero is the empty record;
                                ; 2, not 1: M6.5's three-way IF
                                ; alone may take 0 as blank
 pln_ret:
        ret

; Execute stored lines in increasing line-number order from
; just past current_line (M6.5: run_core, so a direct GO line
; or a taken direct three-way IF can start here too, not only
; bare GO). running counts live program loops -- this one and
; DO's -- and is how GO/IF know a jump is theirs to make by
; setting current_line, versus starting a run from the prompt.
; Depths are NOT reset: a direct GO inside a direct FOR body
; shares the frame stacks (and their caps) with the program,
; and main clears everything at the prompt regardless.
run_core:
        inc byte [es:running]
run_next:
        cmp byte [es:program_abort],0
        jne run_done
        call find_next
        cmp word [es:best_addr],0
        je run_done
        mov ax,[es:best_line]
        mov [es:current_line],ax
        mov di,[es:best_addr]
        lea si,[di+3]
        mov di,buffer
        xor cx,cx
        mov cl,[es:si-1]
        jcxz run_exec
run_copy:
        mov al,[es:si]
        mov [es:di],al
        inc si
        inc di
        loop run_copy
run_exec:
        mov byte [es:di],0
        call execute_buffer
        jmp run_next
run_done:
        dec byte [es:running]
        mov byte [es:flow],0
        ret

find_next:
        mov word [es:best_addr],0
        mov word [es:best_line],0xFFFF
        mov di,program
        mov cx,prog_records
find_loop:
        mov ax,[es:di]
        cmp ax,0
        je find_skip
        cmp ax,[es:current_line]
        jbe find_skip
        cmp ax,[es:best_line]
        jae find_skip
        mov [es:best_line],ax
        mov [es:best_addr],di
find_skip:
        add di,prog_recsize
        loop find_loop
        ret

; Command dispatch, FOCAL style: only the first letter is
; significant (SET, SE, and S are one command), and each handler
; skips the whole command word before reading its arguments, so
; any prefix of the full spelling works. The first letters of
; the command set are all distinct.
; M6.5, full semicolons: execute_buffer is a chain loop over
; the old one-statement dispatcher (execute_one). The contract:
; a statement ends at NUL or ';' only; check_eos (or TYPE/ASK
; themselves) leaves stmt_next at the remainder, which is
; shifted down to buffer[0] and dispatched fresh, so no handler
; signature changed -- every handler still reads its statement
; from buffer[0] and owns it. Empty statements are free, CVIT
; manners: leading ;;, trailing ;, spaces anywhere between.
; FOR and nonzero IF own the rest of the line as their body
; (a full chain), COMMENT owns it whole, semicolons inside
; strings are literal. flow=1 means a statement moved
; current_line (GO, a taken three-way IF, RETURN): the chain
; remainder is unreachable and a FOR body abandons its loop;
; the program loop above (run or DO) follows current_line.
; QUIT and every error ride program_abort as always: the chain
; stops, earlier statements' effects stand. DO, ASK and
; LIBRARY LOAD destroy buffer, so each parks its remainder
; first and restores it to buffer[0] with stmt_next aimed at it.
execute_buffer:
        mov byte [es:flow],0
 chain_loop:
        mov word [es:stmt_next],0
        mov si,buffer
 ch_strip:
        call skip_spaces
        cmp byte [es:si],';'
        jne ch_have
        inc si                  ; empty statement: free
        jmp ch_strip
 ch_have:
        cmp byte [es:si],0
        je ch_done
        mov di,buffer
        call copy_z             ; statement to buffer[0]
        call execute_one
        cmp byte [es:program_abort],0
        jne ch_done
        cmp byte [es:flow],0
        jne ch_done             ; jumped: remainder unreachable
        mov si,[es:stmt_next]
        test si,si
        jz ch_done
        mov di,buffer
        call copy_z
        jmp chain_loop
 ch_done:
        ret
execute_one:
        cmp byte [es:buffer],'S'
        jne execute_type
        call do_set
        ret
execute_type:
        cmp byte [es:buffer],'T'
        jne execute_ask
        call do_type
        ret
execute_ask:
        cmp byte [es:buffer],'A'
        jne execute_if
        call do_ask
        ret
execute_if:
        cmp byte [es:buffer],'I'
        jne execute_go
        call do_if
        ret
execute_go:
        cmp byte [es:buffer],'G'
        jne execute_do
        call do_goto
        ret
execute_do:
        cmp byte [es:buffer],'D'
        jne execute_return
        call do_do
        ret
execute_return:
        cmp byte [es:buffer],'R'
        jne execute_quit
        call do_return
        ret
execute_quit:
        cmp byte [es:buffer],'Q'
        jne execute_for
        call do_quit
        ret
execute_for:
        cmp byte [es:buffer],'F'
        jne execute_write
        call do_for
        ret
execute_write:
        cmp byte [es:buffer],'W'
        jne execute_erase
        call write_program
        ret
execute_erase:
        cmp byte [es:buffer],'E'
        jne execute_library
        call erase_program
        ret
execute_library:
        cmp byte [es:buffer],'L'
        jne execute_comment
        call do_library
        ret
execute_comment:
        cmp byte [es:buffer],'C'
        jne execute_error
        ret                     ; COMMENT: rest of line ignored
                                ; (CVIT h_comment skip_eol; here
                                ; the rest of the line is its, so
                                ; returning IS skipping it -- direct,
                                ; stored, DO group, FOR body alike)
execute_error:
        jmp do_error            ; unknown letter: ?, and abort

; skip_cmdword: advance SI past the A-Z command word at [es:si].
skip_cmdword:
        mov al,[es:si]
        cmp al,'A'
        jb scw_done
        cmp al,'Z'
        ja scw_done
        inc si
        jmp skip_cmdword
scw_done:
        ret

; ASK prompt strings and variables, CVIT h_ask shape (M6.3).
; Commas optional everywhere -- DEC comma-less A "YEAR "Y and
; ASK "YEAR ",Y both work.  A string suppresses the default
; prompt for the next variable; with no string the prompt is
; the old '? ' (CVIT types ':'; bare ASK X behaves exactly as
; it always has).  Each variable reads its own line and parses
; an EXPRESSION, as before, so answering 2+3 still works;
; targets go through var_ref, so subscripts work.  The ASK line
; is copied to ask_line first: readline overwrites buffer,
; which is why the old ASK could only ever ask once.
do_ask:
        mov si,buffer
        mov di,ask_line
 ask_copy:
        mov al,[es:si]
        mov [es:di],al
        inc si
        inc di
        test al,al
        jnz ask_copy
        mov si,ask_line
        call skip_cmdword
        call skip_spaces
        cmp byte [es:si],0
        je ask_bare
        cmp byte [es:si],';'
        jne ask_have
 ask_bare:
        jmp do_error            ; M6.4: bare ASK asks nothing: ?
 ask_have:
        mov byte [es:ask_str],0
 ask_loop:
        call skip_spaces
        cmp byte [es:si],0
        je ask_done
        cmp byte [es:si],';'
        jne ask_nosemi
        jmp ask_semi            ; M6.5: chain remainder below
 ask_nosemi:
        cmp byte [es:si],','
        jne ask_item
        inc si
        jmp ask_loop
 ask_item:
        cmp byte [es:si],'"'
        jne ask_var_item
        inc si
 ask_sloop:
        mov al,[es:si]
        test al,al
        jnz ask_schar
        jmp do_error            ; unterminated prompt string
 ask_schar:
        cmp al,'"'
        je ask_sclose
        call putc
        inc si
        jmp ask_sloop
 ask_sclose:
        inc si
 ask_sdone:
        mov byte [es:ask_str],1
        jmp ask_loop
 ask_var_item:
        mov al,[es:si]
        cmp al,'A'
        jb ask_bad
        cmp al,'Z'
        ja ask_bad
        call var_ref
        cmp byte [es:fp_err],0
        jne ask_fp_error
        mov [es:ask_var],bx
        mov [es:ask_ptr],si
        cmp byte [es:ask_str],0
        jne ask_read
        mov si,ask_prompt
        call puts
 ask_read:
        mov byte [es:ask_str],0
        call readline
        mov si,buffer
        call parse_expr
        cmp byte [es:fp_err],0
        jne ask_fp_error
        call check_eol          ; M6.4: an answer is one
        jnc ask_store           ; expression, whole line;
        jmp do_error            ; 7 GARBAGE stores nothing
 ask_store:
        mov bx,[es:ask_var]
        mov ax,[es:fp_a]
        mov [es:bx],ax
        mov ax,[es:fp_a+2]
        mov [es:bx+2],ax
        mov si,[es:ask_ptr]
        jmp ask_loop
 ask_semi:
        inc si                  ; remainder is in ask_line;
        mov di,buffer           ; the chain loop reads buffer
        call copy_z
        mov word [es:stmt_next],buffer
        ret
 ask_done:
        ret
ask_fp_error:
        call fp_report_error
        ret
ask_bad:
        jmp do_error


; GO, GOTO, and G all land here: skip the command word, then a
; bare command runs the program and a line number jumps to it.
do_goto:
        mov si,buffer
        call skip_cmdword
        call check_eos
        jnc dg_bare             ; GO, or GO; (remainder below)
        call parse_line_arg     ; M6.4: GO XYZ used to jump to
        jnc dg_jump             ; line -1 and say nothing
        jmp do_error
 dg_jump:
        dec ax                  ; find_next wants strictly
        mov [es:current_line],ax        ; greater; a missing line
        jmp dg_go               ; falls to the next, quietly
 dg_bare:                       ; (the calendar's G 99.99 exit)
        mov word [es:current_line],0
 dg_go:
        cmp byte [es:running],0
        jne dg_flow             ; a program loop is live: it
        call run_core           ; follows current_line. At the
 dg_flow:                       ; prompt GO line RUNS the program
        mov byte [es:flow],1    ; now (M6.4 residual, CVIT
        ret                     ; manners); a ; remainder after
                                ; GO is unreachable either way,
                                ; its shape already validated

; DO line executes that line and returns; DO group executes the
; whole group and returns at the group boundary (or when the
; program ends). Execution is synchronous: the subroutine runs
; inside this call, so DO also works inside a FOR body and as a
; direct command. RETURN pops the frame (do_return); falling off
; the end of the target is an implicit return.
do_do:
        mov si,buffer
        call skip_cmdword
        call parse_line_arg     ; M6.4: DO alone / DO 1.10 XYZ: ?
        jnc dd_have
        jmp do_error
 dd_have:
        mov bl,[es:call_depth]
        cmp bl,8
        jb tr_p1            ; 8086 trampoline: jae do_error is out of short range
        jmp do_error
tr_p1:
        xor bh,bh
        shl bx,1
        mov ax,[es:current_line]
        mov [es:call_stack+bx],ax
        mov ax,[es:ln_key]
        mov [es:call_hi+bx],ax  ; M6.5: DO line is EXACTLY that
                                ; line (below); it used to run
                                ; that line and everything after
        mov bl,[es:call_depth]  ; park the ; remainder: the
        mov bh,bl               ; subroutine owns buffer, and a
        xor bl,bl               ; nested DO parks its own depth's
        mov di,bx
        add di,do_slots
        mov si,[es:stmt_next]
        test si,si
        jnz dd_park
        mov byte [es:di],0
        jmp dd_parked
 dd_park:
        call copy_z
 dd_parked:
        mov word [es:stmt_next],0
        mov bl,[es:call_depth]
        xor bh,bh
        cmp byte [es:ln_hasdot],0
        je dd_group
        mov byte [es:call_kind+bx],0
        jmp dd_run
dd_group:
        mov byte [es:call_kind+bx],1
        mov ax,[es:ln_group]
        mov [es:call_grp+bx],al
dd_run:
        inc byte [es:call_depth]
        mov ax,[es:ln_key]
        dec ax
        mov [es:current_line],ax
        push bp
        mov bp,sp
        mov al,[es:call_depth]
        xor ah,ah
        push ax
        inc byte [es:running]   ; M6.5: GO/IF inside jump by
                                ; current_line, never nest a run
dd_loop:
        cmp byte [es:program_abort],0
        jne dd_done
        mov ax,[bp-2]
        cmp [es:call_depth],al
        jb dd_done
        call find_next
        cmp word [es:best_addr],0
        je dd_implicit
        mov bl,[es:call_depth]
        dec bl
        xor bh,bh
        cmp byte [es:call_kind+bx],0
        je dd_line
        mov ax,[es:best_line]
        xor dx,dx
        mov bx,100
        div bx
        mov bl,[es:call_depth]
        dec bl
        xor bh,bh
        mov cl,[es:call_grp+bx]
        xor ch,ch
        cmp ax,cx
        jne dd_implicit         ; group boundary -- a GO or IF
        jmp dd_exec             ; out of the group ends the DO,
                                ; one inside it just jumps
dd_line:                        ; M6.5 exact line, CVIT's one-
        mov bl,[es:call_depth]  ; sided HI: nothing past the
        dec bl                  ; named key runs, so a missing
        xor bh,bh               ; line is a no-op and a jump
        shl bx,1                ; past it ends the DO; a jump
        mov ax,[es:best_line]   ; EARLIER runs back up to it
        cmp ax,[es:call_hi+bx]  ; (the user's loop to make)
        jbe dd_exec
        jmp dd_implicit
dd_exec:
        mov ax,[es:best_line]
        mov [es:current_line],ax
        mov di,[es:best_addr]
        lea si,[di+3]
        mov di,buffer
        xor cx,cx
        mov cl,[es:si-1]
        jcxz dd_go
dd_copy:
        mov al,[es:si]
        mov [es:di],al
        inc si
        inc di
        loop dd_copy
dd_go:
        mov byte [es:di],0
        call execute_buffer
        jmp dd_loop
dd_implicit:
        call return_core        ; buffer holds the last line run,
dd_done:
        dec byte [es:running]
        mov byte [es:flow],0    ; DO is an ordinary statement:
        mov ax,[bp-2]           ; the chain continues after it
        dec ax                  ; (QUIT/abort inside still stop
        mov bh,al               ; everything, via program_abort)
        xor bl,bl
        mov si,bx
        add si,do_slots
        cmp byte [es:si],0
        je dd_norem
        mov di,buffer
        call copy_z
        mov word [es:stmt_next],buffer
        jmp dd_out
 dd_norem:
        mov word [es:stmt_next],0
 dd_out:
        pop ax
        pop bp
        ret
; The plain ?, one door (M6.4): it aborts a running program
; like every fp_err always has. Before, a ? in a stored line
; printed and execution carried on into the next line, which
; is a silent wrong answer with a question mark on it.
do_error:
        mov si,err_msg
        call puts
        mov byte [es:program_abort],1
        ret

do_return:
        mov si,buffer
        call skip_cmdword
        call check_eos          ; M6.5: ; remainder unreachable
        jnc dr_ok
        jmp do_error
 dr_ok:                         ; not a RETURN: only the typed
return_core:                    ; statement validates its line
        cmp byte [es:call_depth],0
        je do_error
        dec byte [es:call_depth]
        mov bl,[es:call_depth]
        xor bh,bh
        shl bx,1
        mov ax,[es:call_stack+bx]
        mov [es:current_line],ax
        mov byte [es:flow],1    ; M6.5: chain and FOR stop here
        ret

do_quit:
        mov si,buffer
        call skip_cmdword
        call check_eos
        jnc dq_ok
        jmp do_error            ; QUIT XYZ: ?, which aborts anyway
 dq_ok:
        mov byte [es:program_abort],1
        ret

; IF, both forms (M6.5). Ruddy's own nonzero form, IF expr,
; statement, stays: the body is the rest of the line, a full
; ; chain, run when the value is nonzero and skipped whole
; when zero. DEC's three-way, IF (expr) neg,zero,pos, joins it
; -- CVIT's form, and the calendar's spine. Discrimination,
; deliberate: after the expression a digit can only be a
; target; a comma followed (past spaces) by a LETTER is the
; legacy body, and a comma followed by a digit, a comma, ';'
; or end of line is a blank first target, which is exactly
; DEC's spelling -- so IF (X) ,,1.30 and IF (1),1.10 (M6.4's ?)
; are three-way now, and IF (1), is all-blank, a fall-through.
; Parentheses are not required beyond what the expression
; parser wants: IF X,TYPE X and IF X 1.10,,1.30 both work.
; Targets: up to three, fewer is fine, blanks anywhere, a
; trailing comma, group targets (first line of the group), 0
; and 0.00 blank (ln_bad 2), a missing line falls to the next
; quietly like GO. Every target and the end of statement are
; validated BEFORE the jump, selected or not -- M6.4 honesty:
; IF (1) 999.10,1.10 is ? even though 1.10 was the pick. A
; selected blank falls through to the ; remainder; a taken
; jump makes the remainder unreachable, runs the program when
; typed direct, and inside a DO group jumps within it (out of
; the group ends the DO, as GO does). IF with neither comma
; nor target -- IF (X), IF (X);, IF (X) TYPE 5 -- is ?.
do_if:
        mov si,buffer
        call skip_cmdword
        call parse_expr
        cmp byte [es:fp_err],0
        je if_signed
        jmp if_fp_error
 if_signed:
        call fp_sign            ; FOCAL-69 classification
        mov [es:if_sign],al
        call skip_spaces
        mov al,[es:si]
        cmp al,'0'
        jb if_notdigit
        cmp al,'9'
        ja if_notdigit
        jmp if_three
 if_notdigit:
        cmp al,','
        je if_comma
        jmp do_error
 if_comma:
        mov bx,si               ; peek past the comma
        inc bx
 if_peek:
        cmp byte [es:bx],' '
        jne if_peeked
        inc bx
        jmp if_peek
 if_peeked:
        mov al,[es:bx]
        cmp al,'A'
        jb if_blank1
        cmp al,'Z'
        ja if_blank1
        inc si                  ; legacy: comma, then a command
        call skip_spaces
        cmp byte [es:if_sign],0
        je do_if_done           ; false: rest of line unread
        mov di,buffer
        call copy_z
        call execute_buffer     ; the body is a full chain
        ret
 if_blank1:
        jmp if_three
 if_three:
        mov word [es:if_tgt],0
        mov word [es:if_tgt+2],0
        mov word [es:if_tgt+4],0
        mov byte [es:if_idx],0
 if_tloop:
        call skip_spaces
        mov al,[es:si]
        cmp al,'0'
        jb if_tsep
        cmp al,'9'
        ja if_tsep
        call parse_line_number
        cmp byte [es:ln_bad],0
        je if_tstore
        cmp byte [es:ln_bad],2
        je if_tsep              ; 0 / 0.00: blank, stays 0
        jmp do_error            ; bad target, selected or not
 if_tstore:
        mov bl,[es:if_idx]
        xor bh,bh
        shl bx,1
        mov ax,[es:ln_key]
        mov [es:if_tgt+bx],ax
 if_tsep:
        call skip_spaces
        cmp byte [es:si],','
        jne if_tend
        inc si
        cmp byte [es:if_idx],2
        jae if_tend             ; trailing comma: EOS or ?
        inc byte [es:if_idx]
        jmp if_tloop
 if_tend:
        call check_eos          ; a fourth target lands here
        jnc if_tsel             ; and is ?, never dropped
        jmp do_error
 if_tsel:
        mov bl,[es:if_sign]
        inc bl                  ; -1,0,+1 -> 0,1,2
        xor bh,bh
        shl bx,1
        mov ax,[es:if_tgt+bx]
        test ax,ax
        jz do_if_done           ; blank: fall through to the ;
        dec ax
        mov [es:current_line],ax
        cmp byte [es:running],0
        jne if_flow
        call run_core           ; direct: a taken IF runs it
 if_flow:
        mov byte [es:flow],1
        ret
if_fp_error:
        call fp_report_error
        ret
do_if_done:
        ret

; FOR A=start,increment,limit statement
; Execute the remainder of the command once per loop value.
;
; Nested FOR (2026-12-04): loop state lives on a stack of frames
; (for_stack, 8 frames of 16 bytes: +0 variable value address,
; +2 increment,
; +6 limit, packed floats) with one 256-byte body slot per frame
; in for_bodies. for_depth counts live frames. A frame is only
; ever touched while it is the top frame -- a nested FOR pushes
; its own frame, runs, and pops it before the outer frame is
; used again -- so helpers recompute the top frame pointer from
; for_depth-1 at each use instead of holding it in a register
; across execute_buffer. Every exit from do_for after entry pops
; exactly one frame: for_done, for_loop_fp_error, and the two
; header-error shims below (the header is parsed into the frame,
; so even a bad header must pop).

for_top:                        ; -> DI = top frame; clobbers BX
        mov bl,[es:for_depth]
        xor bh,bh
        dec bx
        shl bx,1
        shl bx,1
        shl bx,1
        shl bx,1
        mov di,bx
        add di,for_stack
        ret
for_body_top:                   ; -> DI = top frame's body slot; clobbers BX
        mov bl,[es:for_depth]
        xor bh,bh
        dec bx
        mov bh,bl
        xor bl,bl
        mov di,bx
        add di,for_bodies
        ret
for_hdr_error:                  ; header failed: pop, then the shared error
        dec byte [es:for_depth]
        jmp do_error
for_hdr_fp_error:               ; header arithmetic failed: pop, then report
        dec byte [es:for_depth]
        jmp for_fp_error
for_loop_fp_error:              ; loop arithmetic failed: pop, then report
        dec byte [es:for_depth]
        jmp for_fp_error
for_full:                       ; depth cap: trampoline (do_error is out of
        jmp do_error            ; short-jump range from do_for itself)

do_for:
        cmp byte [es:for_depth],8
        jae for_full
        inc byte [es:for_depth]
        mov si,buffer
        call skip_cmdword
        call skip_spaces
        mov al,[es:si]
        cmp al,'A'
        jb for_hdr_error
        cmp al,'Z'
        ja for_hdr_error
        call var_ref
        cmp byte [es:fp_err],0
        je tr_e0
        jmp for_hdr_fp_error
tr_e0:
        mov ax,bx               ; for_top clobbers BX
        call for_top
        mov [es:di],ax          ; frame holds the value address,
                                ; so FOR X(2)=... works and the
                                ; body may create pool entries
        call skip_spaces
        cmp byte [es:si],'='
        je tr_e1
        jmp for_hdr_error
tr_e1:
        inc si
        call parse_expr
        cmp byte [es:fp_err],0
        je tr_e2
        jmp for_hdr_fp_error
tr_e2:
        call for_top
        mov bx,[es:di]
        mov ax,[es:fp_a]
        mov [es:bx],ax
        mov ax,[es:fp_a+2]
        mov [es:bx+2],ax
        call skip_spaces
        cmp byte [es:si],','
        je tr_e3
        jmp for_hdr_error
tr_e3:
        inc si
        call parse_expr
        cmp byte [es:fp_err],0
        je tr_e4
        jmp for_hdr_fp_error
tr_e4:
        call for_top
        mov ax,[es:fp_a]
        mov [es:di+2],ax
        mov ax,[es:fp_a+2]
        mov [es:di+4],ax
        call skip_spaces
        cmp byte [es:si],','
        je for_three_args
        call for_top
        mov ax,[es:di+2]
        mov [es:di+6],ax
        mov ax,[es:di+4]
        mov [es:di+8],ax
        mov ax,1
        call fp_from_int
        call for_top
        mov ax,[es:fp_a]
        mov [es:di+2],ax
        mov ax,[es:fp_a+2]
        mov [es:di+4],ax
        jmp for_args_done
for_three_args:
        inc si
        call parse_expr
        cmp byte [es:fp_err],0
        je tr_e5
        jmp for_hdr_fp_error
tr_e5:
        call for_top
        mov ax,[es:fp_a]
        mov [es:di+6],ax
        mov ax,[es:fp_a+2]
        mov [es:di+8],ax
for_args_done:
        call skip_spaces
        cmp byte [es:si],';'
        jne fa_body
        inc si                  ; M6.4: FOR I=1,3;TYPE I, the
        call skip_spaces       ; CVIT/DEC spelling; the plain
 fa_body:                       ; space form works as always. A
        cmp byte [es:si],0      ; further ; in the body is the
        jne tr_e6               ; body chain's own (M6.5): FOR owns
        jmp for_hdr_error       ; the rest of the line whole; no
tr_e6:                       ; body at all is still ?
        call for_body_top
for_copy:
        mov al,[es:si]
        mov [es:di],al
        inc si
        inc di
        cmp al,0
        jne for_copy
for_loop:                       ; M6.5 PRE-TEST, CVIT/DEC: the
        call for_top            ; range is checked before the
        mov ax,[es:di+2]        ; body, so FOR I=1,W with W=0
        mov [es:fp_a],ax        ; runs zero times and leaves I
        mov ax,[es:di+4]        ; at its start (the calendar's
        mov [es:fp_a+2],ax      ; November 2026, 1st a Sunday).
        call fp_sign            ; Ruddy always ran once before;
        push ax                 ; that M6.4 residual is retired.
        call for_top            ; Positive step exits past the
        mov bx,[es:di]          ; limit, negative below it;
        mov ax,[es:bx]          ; step 0 counts positive, so an
        mov [es:fp_a],ax        ; in-range FOR I=1,0,3 loops
        mov ax,[es:bx+2]        ; until the body moves I -- CVIT
        mov [es:fp_a+2],ax      ; loops forever there too, and
        mov ax,[es:di+6]        ; the battery tests the body-
        mov [es:fp_b],ax        ; moves-it case, never the hang.
        mov ax,[es:di+8]
        mov [es:fp_b+2],ax
        call fp_cmp
        pop bx
        cmp bx,0
        jl for_neg
        cmp ax,0
        jle for_body
        jmp for_done
 for_neg:
        cmp ax,0
        jge for_body
        jmp for_done
 for_body:
        call for_body_top
        mov si,di
        mov di,buffer
        call copy_z
        call execute_buffer     ; the body is a full ; chain;
        cmp byte [es:program_abort],0
        je for_noabort          ; a nested FOR eats the rest
        jmp for_done
 for_noabort:
        cmp byte [es:flow],0
        je for_step             ; GO, a taken IF, RETURN in the
        jmp for_done            ; body abandon the loop at once
 for_step:
        call for_top
        mov bx,[es:di]
        mov ax,[es:bx]
        mov [es:fp_a],ax
        mov ax,[es:bx+2]
        mov [es:fp_a+2],ax
        mov ax,[es:di+2]
        mov [es:fp_b],ax
        mov ax,[es:di+4]
        mov [es:fp_b+2],ax
        call fp_add
        cmp byte [es:fp_err],0
        je for_stored
        jmp for_loop_fp_error
 for_stored:
        call for_top
        mov bx,[es:di]
        mov ax,[es:fp_a]
        mov [es:bx],ax
        mov ax,[es:fp_a+2]
        mov [es:bx+2],ax
        jmp for_loop
for_done:
        dec byte [es:for_depth]
        ret
for_fp_error:
        call fp_report_error
        ret

; WRITE [group.step | group]: no argument lists the whole
; program. Line numbers print as group.step with a two-digit step.
write_program:
        mov si,buffer
wp_skipword:
        mov al,[es:si]
        cmp al,'A'
        jb wp_word_done
        cmp al,'Z'
        ja wp_word_done
        inc si
        jmp wp_skipword
wp_word_done:
        call check_eos
        jnc wp_all              ; bare, or WRITE;chain
        call parse_line_arg     ; M6.4: whole line or ?
        jnc wp_have
        jmp do_error
 wp_have:
        cmp byte [es:ln_hasdot],0
        je wp_group
        mov byte [es:w_mode],2
        mov ax,[es:ln_key]
        mov [es:w_target],ax
        jmp wp_begin
wp_group:
        mov byte [es:w_mode],1
        mov ax,[es:ln_group]
        mov [es:w_target],ax
        jmp wp_begin
wp_all:
        mov byte [es:w_mode],0
wp_begin:
        mov ax,[es:current_line]
        mov [es:w_saved],ax     ; M6.5: find_next walks
        mov word [es:current_line],0    ; current_line; give it back
wp_next:
        call find_next
        cmp word [es:best_addr],0
        je wp_done
        cmp byte [es:w_mode],0
        je wp_print
        cmp byte [es:w_mode],2
        je wp_line
        mov ax,[es:best_line]
        xor dx,dx
        mov bx,100
        div bx
        cmp ax,[es:w_target]
        jb wp_skip
        ja wp_done_far
        jmp wp_print
wp_line:
        mov ax,[es:best_line]
        cmp ax,[es:w_target]
        jb wp_skip
        ja wp_done_far
        call wp_print_line
        jmp wp_done
wp_done_far:
        jmp wp_done
wp_skip:
        mov ax,[es:best_line]
        mov [es:current_line],ax
        jmp wp_next
wp_print:
        call wp_print_line
        mov ax,[es:best_line]
        mov [es:current_line],ax
        jmp wp_next
wp_done:
        mov ax,[es:w_saved]
        mov [es:current_line],ax
        ret
wp_print_line:
        mov ax,[es:best_line]
        xor dx,dx
        mov bx,100
        div bx
        push dx
        call print_integer
        mov al,'.'
        call putc
        pop ax
        xor dx,dx
        mov bx,10
        div bx
        push dx
        add al,'0'
        call putc
        pop ax
        add al,'0'
        call putc
        mov al,' '
        call putc
        mov di,[es:best_addr]
        mov si,di
        add si,3
        xor cx,cx
        mov cl,[es:si-1]
wp_chars:
        jcxz wp_line_done
        mov al,[es:si]
        call putc
        inc si
        loop wp_chars
wp_line_done:
        mov si,crlf
        call puts
        ret

print_integer:
        cmp ax,0
        jne pi_nonzero
        mov al,'0'
        call putc
        ret
pi_nonzero:
        xor cx,cx
        mov bx,10
pi_digits:
        xor dx,dx
        div bx
        push dx
        inc cx
        cmp ax,0
        jne pi_digits
pi_loop:
        pop dx
        add dl,'0'
        mov al,dl
        call putc
        loop pi_loop
        ret

; ERASE [group.step | group]: no argument erases the whole
; program (all prog_records records).
erase_program:
        mov si,buffer
ep_skipword:
        mov al,[es:si]
        cmp al,'A'
        jb ep_word_done
        cmp al,'Z'
        ja ep_word_done
        inc si
        jmp ep_skipword
ep_word_done:
        call check_eos
        jnc ep_all
        call parse_line_arg     ; M6.4: whole line or ?
        jnc ep_have
        jmp do_error
 ep_have:
        mov di,program
        mov cx,prog_records
ep_scan:
        mov ax,[es:di]
        cmp ax,0
        je ep_next
        cmp byte [es:ln_hasdot],0
        je ep_group_match
        cmp ax,[es:ln_key]
        jne ep_next
        jmp ep_clear
ep_group_match:
        xor dx,dx
        mov bx,100
        div bx
        cmp ax,[es:ln_group]
        jne ep_next
ep_clear:
        mov word [es:di],0
        mov byte [es:di+2],0
ep_next:
        add di,prog_recsize
        loop ep_scan
        mov si,crlf
        call puts
        ret
ep_all:
        mov di,program
        xor ax,ax
        mov cx,prog_records*prog_recsize/2
        rep stosw
        mov si,crlf
        call puts
        ret

; ------------------------------------------------------------------
; V0.5 LIBRARY SAVE / LOAD via paper tape (rulings, Randall
; 2026-12-04). A tape carries program text in WRITE format, one
; numbered line per tape line; the operator mounts tapes, the
; firmware never names files. LOAD merges by group: the first
; line seen for a group erases the resident group, then tape
; lines store over what remains -- a library tape (group 27,
; say) upgrades its group wholesale and cannot touch other
; groups, so libraries compose as long as group numbers are
; kept unique. SAVE punches the whole program, or one group or
; line with an argument, ready to be cut, spliced, or edited
; as a text file and loaded back. Both report a line count.
; LOAD skips blank lines and lines not starting with a digit
; (splice comments); a partial line at EOF is dropped. A bare
; number on a tape deletes that line, as at the keyboard.

do_library:
        mov si,buffer
dl_skipword:
        mov al,[es:si]
        cmp al,'A'
        jb dl_word_done
        cmp al,'Z'
        ja dl_word_done
        inc si
        jmp dl_skipword
dl_word_done:
        call skip_spaces
        cmp byte [es:si],'S'
        je dl_save
        cmp byte [es:si],'L'
        je dl_load
        jmp execute_error
dl_save:
        jmp library_save
dl_load:
        jmp library_load

library_save:
        call skip_cmdword       ; step past SAVE (or just S)
        call check_eos
        jnc ls_all
        call parse_line_arg     ; M6.4: whole line or ?
        jnc ls_have
        jmp do_error
 ls_have:
        cmp byte [es:ln_hasdot],0
        je ls_group
        mov byte [es:w_mode],2
        mov ax,[es:ln_key]
        mov [es:w_target],ax
        jmp ls_begin
ls_group:
        mov byte [es:w_mode],1
        mov ax,[es:ln_group]
        mov [es:w_target],ax
        jmp ls_begin
ls_all:
        mov byte [es:w_mode],0
ls_begin:
        in al,0x18              ; PTP status: bit 1 = mounted
        test al,0x02
        jnz ls_mounted
        jmp do_error            ; M6.5: unmounted ? aborts
ls_mounted:
        mov word [es:ld_count],0
        mov ax,[es:current_line]
        mov [es:w_saved],ax
        mov word [es:current_line],0
ls_next:
        call find_next
        cmp word [es:best_addr],0
        je ls_done
        cmp byte [es:w_mode],0
        je ls_emit
        cmp byte [es:w_mode],2
        je ls_line
        mov ax,[es:best_line]
        xor dx,dx
        mov bx,100
        div bx
        cmp ax,[es:w_target]
        jb ls_skip
        ja ls_done_far
        jmp ls_emit
ls_line:
        mov ax,[es:best_line]
        cmp ax,[es:w_target]
        jb ls_skip
        ja ls_done_far
        call ls_emit_line
        jmp ls_done
ls_done_far:
        jmp ls_done
ls_skip:
        mov ax,[es:best_line]
        mov [es:current_line],ax
        jmp ls_next
ls_emit:
        call ls_emit_line
        mov ax,[es:best_line]
        mov [es:current_line],ax
        jmp ls_next
ls_done:
        mov ax,[es:ld_count]
        call print_integer
        mov si,saved_msg
        call puts
        mov ax,[es:w_saved]
        mov [es:current_line],ax
        ret

ls_emit_line:
        mov ax,[es:best_line]
        xor dx,dx
        mov bx,100
        div bx
        push dx
        call pi_tape
        mov al,'.'
        call ptp_putc
        pop ax
        xor dx,dx
        mov bx,10
        div bx
        push dx
        add al,'0'
        call ptp_putc
        pop ax
        add al,'0'
        call ptp_putc
        mov al,' '
        call ptp_putc
        mov di,[es:best_addr]
        mov si,di
        add si,3
        xor cx,cx
        mov cl,[es:si-1]
ls_chars:
        jcxz ls_line_done
        mov al,[es:si]
        call ptp_putc
        inc si
        loop ls_chars
ls_line_done:
        mov al,0x0D
        call ptp_putc
        mov al,0x0A
        call ptp_putc
        inc word [es:ld_count]
        ret

; pi_tape: print_integer for the punch (AX, unsigned).
pi_tape:
        cmp ax,0
        jne pit_nonzero
        mov al,'0'
        call ptp_putc
        ret
pit_nonzero:
        xor cx,cx
        mov bx,10
pit_digits:
        xor dx,dx
        div bx
        push dx
        inc cx
        cmp ax,0
        jne pit_digits
pit_loop:
        pop dx
        add dl,'0'
        mov al,dl
        call ptp_putc
        loop pit_loop
        ret

; ptp_putc: punch AL, waiting for the punch to be ready.
ptp_putc:
        push ax
ptp_wait:
        in al,0x18
        test al,0x01
        jz ptp_wait
        pop ax
        out 0x19,al
        ret

library_load:
        call skip_cmdword       ; step past LOAD (or just L)
        call check_eos
        jnc ll_ok
        jmp do_error            ; M6.4: LIBRARY LOAD XYZ is ?
 ll_ok:
        mov di,load_slot        ; M6.5: tape lines own buffer;
        mov si,[es:stmt_next]   ; park the ; remainder first
        test si,si              ; (one slot: LOAD runs no code)
        jnz ll_park
        mov byte [es:di],0
        jmp ll_parked
 ll_park:
        call copy_z
 ll_parked:
        mov word [es:stmt_next],0
        in al,0x10              ; PTR status: bit 1 = mounted
        test al,0x02
        jnz ll_mounted
        jmp do_error            ; M6.5: unmounted ? aborts
ll_mounted:
        mov word [es:ld_count],0
        mov di,ld_seen          ; groups seen on this tape: none yet
        xor ax,ax
        mov cx,256
        rep stosb
ll_line:
        mov di,buffer
ll_char:
        call ptr_poll
        jc ll_done              ; EOF: any partial line is dropped
        cmp al,0x0D
        je ll_have_line
        cmp al,0x0A
        je ll_have_line
        cmp al,'a'
        jb ll_notlower
        cmp al,'z'
        ja ll_notlower
        sub al,32
ll_notlower:
        cmp di,buffer+250
        jae ll_char
        mov [es:di],al
        inc di
        jmp ll_char
ll_have_line:
        mov byte [es:di],0
        cmp byte [es:buffer],0
        je ll_line              ; blank line (or the LF of a CRLF)
        mov al,[es:buffer]
        cmp al,'0'
        jb ll_line              ; splice comment: skip
        cmp al,'9'
        ja ll_line
        mov si,buffer
        call parse_line_number
        cmp byte [es:ln_bad],0
        je ll_shape
        mov si,err_msg          ; M6.4: a bad line number on
        call puts               ; tape stops the LOAD loudly
        mov byte [es:program_abort],1   ; M6.5: and the chain/program
        jmp ll_done             ; with it, count still printed             ; (9999.10 used to index the
 ll_shape:                      ; seen-bitmap into other RAM)
        mov ax,[es:ln_group]
        mov bx,ax
        mov cl,3
        shr bx,cl               ; bitmap byte = group / 8
        mov cl,al
        and cl,7                ; bitmap bit = group mod 8
        mov dl,1
        shl dl,cl
        test byte [es:bx+ld_seen],dl
        jnz ll_store
        or byte [es:bx+ld_seen],dl
        call erase_group_ax     ; first sight: group replaced whole
ll_store:
        call store_line
        cmp byte [es:store_ok],0
        jne ll_stored
        mov byte [es:program_abort],1   ; store full/bad: '?' already
        jmp ll_done             ; printed, M6.5 aborts with it
 ll_stored:
        inc word [es:ld_count]
        jmp ll_line
ll_done:
        mov ax,[es:ld_count]
        call print_integer
        mov si,loaded_msg
        call puts
        mov si,load_slot
        cmp byte [es:si],0
        je ll_norem
        mov di,buffer
        call copy_z
        mov word [es:stmt_next],buffer
 ll_norem:
        ret

; ptr_poll: next PTR byte in AL; carry set at end of tape.
ptr_poll:
        in al,0x10
        test al,0x04            ; EOF bit
        jnz pp_eof
        test al,0x01            ; character available
        jz ptr_poll
        in al,0x11
        clc
        ret
pp_eof:
        stc
        ret

; erase_group_ax: erase every record whose key/100 == AX.
erase_group_ax:
        mov [es:ld_group],ax
        mov di,program
        mov cx,prog_records
ega_scan:
        mov ax,[es:di]
        cmp ax,0
        je ega_next
        xor dx,dx
        mov bx,100
        div bx
        cmp ax,[es:ld_group]
        jne ega_next
        mov word [es:di],0
        mov byte [es:di+2],0
ega_next:
        add di,prog_recsize
        loop ega_scan
        ret

getc:
        in al,0
        test al,1
        jz getc
        in al,1
        ret
putc:
        push ax
putc_wait:
        in al,0
        test al,2
        jz putc_wait
        pop ax
        out 1,al
        ret
puts:
        lodsb
        test al,al
        jz puts_done
        call putc
        jmp puts
puts_done:
        ret

banner:   db 'FOCAL/86 V1.0',0x0D,0x0A,0
prompt:   db '* ',0
crlf:     db 0x0D,0x0A,0
fraction: db '.0000',0
ask_prompt: db '? ',0
err_msg:  db '?',0x0D,0x0A,0
divzero_msg: db '?DIV0',0x0D,0x0A,0
ovf_msg:  db '?OVF',0x0D,0x0A,0
unf_msg:  db '?UNF',0x0D,0x0A,0
dom_msg:  db '?DOM',0x0D,0x0A,0
var_msg:  db '?VAR',0x0D,0x0A,0
fun_msg:  db '?FUN',0x0D,0x0A,0
saved_msg:  db ' LINES SAVED',0x0D,0x0A,0
loaded_msg: db ' LINES LOADED',0x0D,0x0A,0

; ------------------------------------------------------------------
; M5.4 math functions (rulings, Randall 2026-12-04: FOCAL-69 names,
; radians, domain errors follow the M5.2 pattern -- print an error
; and return to the * prompt, aborting any running program).
; Error code 4 is ?DOM (FSQT of a negative, FLOG of zero or less).
; Packed constants, computed from the FocalFloat format.
fnc_half: db 0x00,0x00,0x20,0xEA
fnc_one:  db 0x00,0x00,0x20,0xEB
fnc_two:  db 0x00,0x00,0x20,0xEC
fnc_pi:   db 0xF7,0x43,0x32,0xEC
fnc_pi2:  db 0xF7,0x43,0x32,0xEB
fnc_2pi:  db 0xF7,0x43,0x32,0xED
fnc_ln2:  db 0x86,0x5C,0x2C,0xEA
fn_names: db 'ABS','SQT','SIN','COS','ATN','EXP','LOG','ITR','SGN','RAN'
sin_divs: dw 6,20,42,72,110,156
cos_divs: dw 2,12,30,56,90,132

; factor_try_func: SI -> 'F' in the input. M6.4 rule, adapted
; from CVIT (F plus two or more letters and a ( routes to its
; function table and validates, ?FUN on a miss): Ruddy's names
; are three letters, so a letter right after the F is a function
; attempt, full stop -- it must name a known function with (
; hard against it, or it is ?FUN (fp_err 7). FZZZ(2), FAB(2),
; FABSX(2) and FABS (2) are all ?FUN; the M6.2 battery check
; that pinned FZZZ(2) as variable F pinned the bug. No letter
; after the F is the variable: F, F(2), F+1 as always. A missing
; ) is ?, and FRAN() -- the one empty argument in the language,
; which used to ride on a bare ) parsing as a silent zero -- is
; special-cased here, spaces included; FABS() is ?.
factor_try_func:
        mov al,[es:si+1]
        cmp al,'A'
        jb ftf_var
        cmp al,'Z'
        ja ftf_var
        xor dx,dx
ftf_loop:
        mov bx,dx
        shl bx,1
        add bx,dx
        add bx,fn_names
        mov al,[es:si+1]
        cmp al,[bx]
        jne ftf_next
        mov al,[es:si+2]
        cmp al,[bx+1]
        jne ftf_next
        mov al,[es:si+3]
        cmp al,[bx+2]
        jne ftf_next
        cmp byte [es:si+4],'('
        jne ftf_fun
        add si,5
        call skip_spaces
        cmp byte [es:si],')'
        jne ftf_arg
        cmp dx,9
        jne ftf_arg             ; only FRAN takes no argument;
        inc si                  ; FABS() falls into the parser
        xor ax,ax               ; and earns its ? there
        mov [es:fp_a],ax
        mov [es:fp_a+2],ax
        mov [es:fn_id],dl
        jmp ftf_call
 ftf_arg:
        push dx
        call parse_expr
        pop dx
        mov [es:fn_id],dl
        cmp byte [es:fp_err],0
        jne ftf_call
        call skip_spaces
        cmp byte [es:si],')'
        je ftf_closed
        mov byte [es:fp_err],6  ; FABS(2 and FABS(2] are ?
        jmp ftf_call
 ftf_closed:
        inc si
ftf_call:
        cmp byte [es:fp_err],0
        jne ftf_ret
        mov al,[es:fn_id]
        cmp al,0
        jne ftf_1
        jmp fn_abs
ftf_1:
        cmp al,1
        jne ftf_2
        jmp fn_sqrt
ftf_2:
        cmp al,2
        jne ftf_3
        jmp fn_sin
ftf_3:
        cmp al,3
        jne ftf_4
        jmp fn_cos
ftf_4:
        cmp al,4
        jne ftf_5
        jmp fn_atan
ftf_5:
        cmp al,5
        jne ftf_6
        jmp fn_exp
ftf_6:
        cmp al,6
        jne ftf_7
        jmp fn_log
ftf_7:
        cmp al,7
        jne ftf_8
        jmp fn_itr
ftf_8:
        cmp al,8
        jne ftf_9
        jmp fn_sgn
ftf_9:
        jmp fn_ran
ftf_ret:
        ret
ftf_next:
        inc dx
        cmp dx,10
        jae tr_p3            ; 8086 trampoline: jb ftf_loop is out of short range
        jmp ftf_loop
tr_p3:
        jmp ftf_fun
ftf_fun:
        mov byte [es:fp_err],7
        ret
ftf_var:
        mov al,'F'
        jmp factor_var_real

; Packed-slot helpers. DI = RAM offset of the source/destination.
fn_sta:
        mov ax,[es:fp_a]
        mov [es:di],ax
        mov ax,[es:fp_a+2]
        mov [es:di+2],ax
        ret
fn_lda:
        mov ax,[es:di]
        mov [es:fp_a],ax
        mov ax,[es:di+2]
        mov [es:fp_a+2],ax
        ret
fn_ldb:
        mov ax,[es:di]
        mov [es:fp_b],ax
        mov ax,[es:di+2]
        mov [es:fp_b+2],ax
        ret
; ROM-constant helpers. BX = ROM offset of the constant (DS).
fn_ldca:
        mov ax,[bx]
        mov [es:fp_a],ax
        mov ax,[bx+2]
        mov [es:fp_a+2],ax
        ret
fn_ldcb:
        mov ax,[bx]
        mov [es:fp_b],ax
        mov ax,[bx+2]
        mov [es:fp_b+2],ax
        ret

; fn_to_int: AX = trunc(fp_a) toward zero, clamped to +/-30000.
fn_to_int:
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov ax,[es:wa]
        or ax,[es:wa+2]
        or ax,[es:wa+4]
        jnz fti_nz
        xor ax,ax
        ret
fti_nz:
        mov ax,[es:wa]
        mov dx,[es:wa+2]
        mov cx,[es:wa+6]
        cmp cx,0
        je fti_apply
        jl fti_right
        cmp cx,8
        jg fti_clamp
fti_shl:
        shl ax,1
        rcl dx,1
        loop fti_shl
        jmp fti_apply
fti_right:
        neg cx
        cmp cx,31
        ja fti_zero
fti_shr:
        shr dx,1
        rcr ax,1
        loop fti_shr
fti_apply:
        test dx,dx
        jnz fti_clamp
        cmp ax,30000
        ja fti_clamp
        jmp fti_sign
fti_clamp:
        mov ax,30000
fti_sign:
        cmp byte [es:wa+8],0
        je fti_ret
        neg ax
fti_ret:
        ret
fti_zero:
        xor ax,ax
        ret

fn_abs:
        test byte [es:fp_a+2],0x80
        jz fn_abs_ret
        jmp fp_negate
fn_abs_ret:
        ret

; fn_itr: FITR, truncation toward zero at any magnitude (CVIT
; fp_trunc's contract; fp_to_int16 is only the int16 cousin).
; The value is magnitude * 2^E: E >= 0 is already an integer
; and returns untouched, E < 0 shifts the magnitude right by
; -E -- toward zero for both signs, since the sign rides
; separately -- and repacks at exponent 0. |x| < 1 falls out
; as zero. No rounding can sneak in: the shifted magnitude is
; smaller than the normalized one fp_pack already accepted.
fn_itr:
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov cx,[es:wa+6]
        test cx,cx
        jns fn_itr_ret
        neg cx
fn_itr_shr:
        shr word [es:wa+4],1
        rcr word [es:wa+2],1
        rcr word [es:wa],1
        loop fn_itr_shr
        mov word [es:wa+6],0
        jmp fp_pack
fn_itr_ret:
        ret

; fn_sgn: FSGN is -1, 0 or 1. CVIT precedent, read from its
; source: f_sgn returns zero for zero (FOCAL-71+ manners, not
; FOCAL-69's FSGN(0)=1). Randall's own FOCAL outranks DEC here.
fn_sgn:
        call fp_sign
        jmp fp_from_int

; fn_ran: FRAN(), a noise generator in [0,1). Not DEC's trick
; of reading the interpreter as a table of random numbers: a
; named PRNG, xorshift32 (Marsaglia: x ^= x<<13, x ^= x>>17,
; x ^= x<<5), state in RAM at ran_state. The machine has no
; entropy and the firmware clears nothing, so lifetime is the
; machine's, as with the variable pool: BOOT clears RAM, a zero
; state self-seeds to 0x9E3779B9 on first call, and every cold
; start replays the same sequence (programs reproducible,
; tests exact); RESET preserves RAM, so the sequence continues
; where it left off. Flagged for Randall in the completion
; spec. The argument is ignored: FRAN(), FRAN(0) and FRAN(123)
; all work, empty parens because a bare ')' already parses as
; a zero factor without advancing. Output is the top 22 bits
; of the state over 2^22 -- the mantissa's honest resolution.
fn_ran:
        mov ax,[es:ran_state]
        or ax,[es:ran_state+2]
        jnz fn_ran_go
        mov word [es:ran_state],0x79B9
        mov word [es:ran_state+2],0x9E37
fn_ran_go:
        mov ax,[es:ran_state]   ; x ^= x << 13
        mov dx,[es:ran_state+2]
        mov bx,ax
        mov cl,3
        shr bx,cl
        mov cl,13
        shl dx,cl
        or dx,bx
        shl ax,cl
        xor [es:ran_state],ax
        xor [es:ran_state+2],dx
        mov ax,[es:ran_state+2] ; x ^= x >> 17 (high word only moves down)
        shr ax,1
        xor [es:ran_state],ax
        mov ax,[es:ran_state]   ; x ^= x << 5
        mov dx,[es:ran_state+2]
        mov bx,ax
        mov cl,11
        shr bx,cl
        mov cl,5
        shl dx,cl
        or dx,bx
        shl ax,cl
        xor [es:ran_state],ax
        xor [es:ran_state+2],dx
        mov ax,[es:ran_state]   ; magnitude = state >> 10, value = M * 2^-22
        mov dx,[es:ran_state+2]
        mov bx,dx
        mov cl,6
        shl bx,cl
        mov cl,10
        shr ax,cl
        or ax,bx
        mov [es:wa],ax
        shr dx,cl
        mov [es:wa+2],dx
        xor ax,ax
        mov [es:wa+4],ax
        mov word [es:wa+6],-22
        mov byte [es:wa+8],0
        jmp fp_pack

fn_sqrt:
        call fp_sign
        cmp ax,0
        jl fsq_dom
        je fsq_ret
        jmp fn_sqrt_core
fsq_dom:
        mov byte [es:fp_err],4
fsq_ret:
        ret

; fn_sqrt_core: fp_a = sqrt(fp_a), argument known >= 0.
; Newton iteration from a halved-exponent first guess.
fn_sqrt_core:
        mov di,sq_x
        call fn_sta
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov ax,[es:wa+6]
        sar ax,1
        mov [es:wa+6],ax
        call fp_pack
        cmp byte [es:fp_err],0
        jne fsq_cret
        mov di,sq_y
        call fn_sta
        mov byte [es:sq_cnt],24
fsq_loop:
        mov di,sq_x
        call fn_lda
        mov di,sq_y
        call fn_ldb
        call fp_div
        cmp byte [es:fp_err],0
        jne fsq_cret
        mov di,fn_t
        call fn_sta
        mov di,fn_t
        call fn_lda
        mov di,sq_y
        call fn_ldb
        call fp_add
        cmp byte [es:fp_err],0
        jne fsq_cret
        mov bx,fnc_half
        call fn_ldcb
        call fp_mul
        cmp byte [es:fp_err],0
        jne fsq_cret
        mov ax,[es:fp_a]
        cmp ax,[es:sq_y]
        jne fsq_next
        mov ax,[es:fp_a+2]
        cmp ax,[es:sq_y+2]
        je fsq_cret
fsq_next:
        mov di,sq_y
        call fn_sta
        dec byte [es:sq_cnt]
        jz fsq_cret
        jmp fsq_loop
fsq_cret:
        ret

; FLOG: natural log. x = f * 2^E with f in [0.5,1); ln x = E*ln2 +
; 2*(z + z^3/3 + z^5/5 + ...), z = (f-1)/(f+1), |z| <= 1/3.
fn_log:
        call fp_sign
        cmp ax,0
        jg flg_ok
        mov byte [es:fp_err],4
        ret
flg_ok:
        mov bx,fp_a
        mov di,wa
        call fp_unpack
        mov ax,[es:wa+6]
        add ax,22
        mov [es:fn_k],ax
        mov word [es:wa+6],-22
        call fp_pack
        mov di,fn_x
        call fn_sta
        mov di,fn_x
        call fn_lda
        mov bx,fnc_one
        call fn_ldcb
        call fp_add
        mov di,fn_t
        call fn_sta
        mov di,fn_x
        call fn_lda
        mov bx,fnc_one
        call fn_ldcb
        call fp_sub
        mov di,fn_s
        call fn_sta
        mov di,fn_s
        call fn_lda
        mov di,fn_t
        call fn_ldb
        call fp_div
        cmp byte [es:fp_err],0
        je tr_p4            ; 8086 trampoline: jne flg_ret is out of short range
        jmp flg_ret
tr_p4:
        mov di,fn_y
        call fn_sta
        mov di,fn_t
        call fn_sta
        mov di,fn_s
        call fn_sta
        mov di,fn_y
        call fn_lda
        mov di,fn_y
        call fn_ldb
        call fp_mul
        cmp byte [es:fp_err],0
        je tr_p5            ; 8086 trampoline: jne flg_ret is out of short range
        jmp flg_ret
tr_p5:
        mov di,fn_u
        call fn_sta
        mov word [es:fn_n],3
flg_loop:
        mov di,fn_t
        call fn_lda
        mov di,fn_u
        call fn_ldb
        call fp_mul
        cmp byte [es:fp_err],0
        je tr_p6            ; 8086 trampoline: jne flg_ret is out of short range
        jmp flg_ret
tr_p6:
        mov di,fn_t
        call fn_sta
        mov ax,[es:fn_n]
        call fp_from_int
        mov di,fn_y
        call fn_sta
        mov di,fn_t
        call fn_lda
        mov di,fn_y
        call fn_ldb
        call fp_div
        cmp byte [es:fp_err],0
        jne flg_ret
        mov di,fn_y
        call fn_sta
        mov di,fn_s
        call fn_lda
        mov di,fn_y
        call fn_ldb
        call fp_add
        cmp byte [es:fp_err],0
        jne flg_ret
        mov di,fn_s
        call fn_sta
        add word [es:fn_n],2
        cmp word [es:fn_n],17
        jg flg_tail
        jmp flg_loop
flg_tail:
        mov di,fn_s
        call fn_lda
        mov bx,fnc_two
        call fn_ldcb
        call fp_mul
        mov di,fn_s
        call fn_sta
        mov ax,[es:fn_k]
        call fp_from_int
        mov bx,fnc_ln2
        call fn_ldcb
        call fp_mul
        cmp byte [es:fp_err],0
        jne flg_ret
        mov di,fn_t
        call fn_sta
        mov di,fn_s
        call fn_lda
        mov di,fn_t
        call fn_ldb
        call fp_add
flg_ret:
        ret

; FEXP: e^x. k = round(x/ln2), r = x - k*ln2 (|r| <= 0.35), Taylor
; series for e^r, then scale by 2^k through the exponent.
fn_exp:
        mov di,fn_x
        call fn_sta
        mov bx,fnc_ln2
        call fn_ldcb
        call fp_div
        cmp byte [es:fp_err],0
        je tr_p7            ; 8086 trampoline: jne fex_ret is out of short range
        jmp fex_ret
tr_p7:
        call fp_sign
        cmp ax,0
        jl fex_neg
        mov bx,fnc_half
        call fn_ldcb
        call fp_add
        jmp fex_k
fex_neg:
        mov bx,fnc_half
        call fn_ldcb
        call fp_sub
fex_k:
        cmp byte [es:fp_err],0
        je tr_p8            ; 8086 trampoline: jne fex_ret is out of short range
        jmp fex_ret
tr_p8:
        call fn_to_int
        mov [es:fn_k],ax
        mov ax,[es:fn_k]
        call fp_from_int
        mov bx,fnc_ln2
        call fn_ldcb
        call fp_mul
        cmp byte [es:fp_err],0
        je tr_p9            ; 8086 trampoline: jne fex_ret is out of short range
        jmp fex_ret
tr_p9:
        mov di,fn_t
        call fn_sta
        mov di,fn_x
        call fn_lda
        mov di,fn_t
        call fn_ldb
        call fp_sub
        cmp byte [es:fp_err],0
        je tr_p10            ; 8086 trampoline: jne fex_ret is out of short range
        jmp fex_ret
tr_p10:
        mov di,fn_x
        call fn_sta
        mov bx,fnc_one
        call fn_ldca
        mov di,fn_s
        call fn_sta
        mov di,fn_t
        call fn_sta
        mov word [es:fn_n],1
fex_loop:
        mov di,fn_t
        call fn_lda
        mov di,fn_x
        call fn_ldb
        call fp_mul
        cmp byte [es:fp_err],0
        jne fex_ret
        mov di,fn_t
        call fn_sta
        mov ax,[es:fn_n]
        call fp_from_int
        mov di,fn_y
        call fn_sta
        mov di,fn_t
        call fn_lda
        mov di,fn_y
        call fn_ldb
        call fp_div
        cmp byte [es:fp_err],0
        jne fex_ret
        mov di,fn_t
        call fn_sta
        mov di,fn_s
        call fn_lda
        mov di,fn_t
        call fn_ldb
        call fp_add
        cmp byte [es:fp_err],0
        jne fex_ret
        mov di,fn_s
        call fn_sta
        inc word [es:fn_n]
        cmp word [es:fn_n],13
        jg fex_scale
        jmp fex_loop
fex_scale:
        mov bx,fn_s
        mov di,wa
        call fp_unpack
        mov ax,[es:fn_k]
        add [es:wa+6],ax
        call fp_pack
fex_ret:
        ret

fn_sin:
        mov byte [es:fn_mode],0
        jmp fn_trig
fn_cos:
        mov byte [es:fn_mode],1
        jmp fn_trig

; FSIN/FCOS: reduce mod 2pi, fold into [0, pi/2] tracking the sign,
; then the Taylor series (radians, per the ruling).
fn_trig:
        mov byte [es:fn_sign],0
        cmp byte [es:fn_mode],0
        jne ftr_abs
        call fp_sign
        cmp ax,0
        jge ftr_abs
        mov byte [es:fn_sign],1
ftr_abs:
        test byte [es:fp_a+2],0x80
        jz ftr_save
        call fp_negate
ftr_save:
        mov di,fn_x
        call fn_sta
        mov bx,fnc_2pi
        call fn_ldcb
        call fp_div
        cmp byte [es:fp_err],0
        je tr_p11            ; 8086 trampoline: jne ftr_ret is out of short range
        jmp ftr_ret
tr_p11:
        call fn_to_int
        mov [es:fn_k],ax
        mov ax,[es:fn_k]
        call fp_from_int
        mov bx,fnc_2pi
        call fn_ldcb
        call fp_mul
        cmp byte [es:fp_err],0
        je tr_p12            ; 8086 trampoline: jne ftr_ret is out of short range
        jmp ftr_ret
tr_p12:
        mov di,fn_t
        call fn_sta
        mov di,fn_x
        call fn_lda
        mov di,fn_t
        call fn_ldb
        call fp_sub
        cmp byte [es:fp_err],0
        je tr_p13            ; 8086 trampoline: jne ftr_ret is out of short range
        jmp ftr_ret
tr_p13:
        mov di,fn_x
        call fn_sta
        mov byte [es:fn_flip],0
        mov di,fn_x
        call fn_lda
        mov bx,fnc_pi
        call fn_ldcb
        call fp_cmp
        cmp ax,0
        jle ftr_q
        call fp_sub
        mov di,fn_x
        call fn_sta
        mov byte [es:fn_flip],1
ftr_q:
        mov di,fn_x
        call fn_lda
        mov bx,fnc_pi2
        call fn_ldcb
        call fp_cmp
        cmp ax,0
        jle ftr_series
        mov di,fn_x
        call fn_ldb
        mov bx,fnc_pi
        call fn_ldca
        call fp_sub
        mov di,fn_x
        call fn_sta
        cmp byte [es:fn_mode],1
        jne ftr_series
        xor byte [es:fn_flip],1
ftr_series:
        mov di,fn_x
        call fn_lda
        mov di,fn_x
        call fn_ldb
        call fp_mul
        cmp byte [es:fp_err],0
        je tr_p14            ; 8086 trampoline: jne ftr_ret is out of short range
        jmp ftr_ret
tr_p14:
        mov di,fn_u
        call fn_sta
        cmp byte [es:fn_mode],0
        jne ftr_cos_init
        mov di,fn_x
        call fn_lda
        mov di,fn_s
        call fn_sta
        mov di,fn_t
        call fn_sta
        mov bx,sin_divs
        jmp ftr_loop_init
ftr_cos_init:
        mov bx,fnc_one
        call fn_ldca
        mov di,fn_s
        call fn_sta
        mov di,fn_t
        call fn_sta
        mov bx,cos_divs
ftr_loop_init:
        mov [es:fn_tab],bx
        mov byte [es:fn_cnt],6
ftr_loop:
        mov bx,[es:fn_tab]
        mov ax,[bx]
        call fp_from_int
        mov di,fn_y
        call fn_sta
        add word [es:fn_tab],2
        mov di,fn_t
        call fn_lda
        mov di,fn_u
        call fn_ldb
        call fp_mul
        cmp byte [es:fp_err],0
        jne ftr_ret
        call fp_negate
        mov di,fn_y
        call fn_ldb
        call fp_div
        cmp byte [es:fp_err],0
        jne ftr_ret
        mov di,fn_t
        call fn_sta
        mov di,fn_s
        call fn_lda
        mov di,fn_t
        call fn_ldb
        call fp_add
        cmp byte [es:fp_err],0
        jne ftr_ret
        mov di,fn_s
        call fn_sta
        dec byte [es:fn_cnt]
        jz ftr_apply
        jmp ftr_loop
ftr_apply:
        mov di,fn_s
        call fn_lda
        mov al,[es:fn_sign]
        xor al,[es:fn_flip]
        jz ftr_ret
        call fp_negate
ftr_ret:
        ret

; FATN: sign out, reciprocal reduction for x > 1, two half-angle
; steps atan(a) = 2*atan(a/(1+sqrt(1+a^2))), then the Taylor series.
fn_atan:
        mov byte [es:fn_sign],0
        call fp_sign
        cmp ax,0
        jge fat_save
        mov byte [es:fn_sign],1
        call fp_negate
fat_save:
        mov di,fn_x
        call fn_sta
        mov byte [es:fn_flip],0
        mov bx,fnc_one
        call fn_ldcb
        call fp_cmp
        cmp ax,0
        jle fat_reduce
        mov bx,fnc_one
        call fn_ldca
        mov di,fn_x
        call fn_ldb
        call fp_div
        cmp byte [es:fp_err],0
        je tr_p15            ; 8086 trampoline: jne fat_ret is out of short range
        jmp fat_ret
tr_p15:
        mov di,fn_x
        call fn_sta
        mov byte [es:fn_flip],1
fat_reduce:
        mov byte [es:fn_cnt],2
fat_ha:
        mov di,fn_x
        call fn_lda
        mov di,fn_x
        call fn_ldb
        call fp_mul
        cmp byte [es:fp_err],0
        je tr_p16            ; 8086 trampoline: jne fat_ret is out of short range
        jmp fat_ret
tr_p16:
        mov di,fn_u
        call fn_sta
        mov bx,fnc_one
        call fn_ldca
        mov di,fn_u
        call fn_ldb
        call fp_add
        cmp byte [es:fp_err],0
        je tr_p17            ; 8086 trampoline: jne fat_ret is out of short range
        jmp fat_ret
tr_p17:
        call fn_sqrt_core
        cmp byte [es:fp_err],0
        je tr_p18            ; 8086 trampoline: jne fat_ret is out of short range
        jmp fat_ret
tr_p18:
        mov di,fn_t
        call fn_sta
        mov bx,fnc_one
        call fn_ldcb
        call fp_add
        cmp byte [es:fp_err],0
        je tr_p19            ; 8086 trampoline: jne fat_ret is out of short range
        jmp fat_ret
tr_p19:
        mov di,fn_t
        call fn_sta
        mov di,fn_x
        call fn_lda
        mov di,fn_t
        call fn_ldb
        call fp_div
        cmp byte [es:fp_err],0
        je tr_p20            ; 8086 trampoline: jne fat_ret is out of short range
        jmp fat_ret
tr_p20:
        mov di,fn_x
        call fn_sta
        dec byte [es:fn_cnt]
        jz fat_series
        jmp fat_ha
fat_series:
        mov byte [es:fn_mode],1
        mov di,fn_x
        call fn_lda
        mov di,fn_x
        call fn_ldb
        call fp_mul
        mov di,fn_u
        call fn_sta
        mov di,fn_x
        call fn_lda
        mov di,fn_s
        call fn_sta
        mov di,fn_t
        call fn_sta
        mov word [es:fn_n],3
        mov byte [es:fn_cnt],5
fat_sloop:
        mov di,fn_t
        call fn_lda
        mov di,fn_u
        call fn_ldb
        call fp_mul
        cmp byte [es:fp_err],0
        je tr_p21            ; 8086 trampoline: jne fat_ret is out of short range
        jmp fat_ret
tr_p21:
        mov di,fn_t
        call fn_sta
        mov ax,[es:fn_n]
        call fp_from_int
        mov di,fn_y
        call fn_sta
        mov di,fn_t
        call fn_lda
        mov di,fn_y
        call fn_ldb
        call fp_div
        cmp byte [es:fp_err],0
        je tr_p22            ; 8086 trampoline: jne fat_ret is out of short range
        jmp fat_ret
tr_p22:
        mov di,fn_y
        call fn_sta
        mov di,fn_s
        call fn_lda
        mov di,fn_y
        call fn_ldb
        cmp byte [es:fn_mode],0
        jne fat_sub
        call fp_add
        jmp fat_snext
fat_sub:
        call fp_sub
fat_snext:
        cmp byte [es:fp_err],0
        jne fat_ret
        mov di,fn_s
        call fn_sta
        xor byte [es:fn_mode],1
        add word [es:fn_n],2
        dec byte [es:fn_cnt]
        jz fat_scale
        jmp fat_sloop
fat_scale:
        mov di,fn_s
        call fn_lda
        mov bx,fnc_two
        call fn_ldcb
        call fp_mul
        call fp_mul
        cmp byte [es:fp_err],0
        jne fat_ret
        cmp byte [es:fn_flip],0
        je fat_sign
        mov di,fn_t
        call fn_sta
        mov bx,fnc_pi2
        call fn_ldca
        mov di,fn_t
        call fn_ldb
        call fp_sub
        cmp byte [es:fp_err],0
        jne fat_ret
fat_sign:
        cmp byte [es:fn_sign],0
        je fat_ret
        call fp_negate
fat_ret:
        ret

; RAM addresses (DS is ROM; ES is zero/RAM).
; M6.1 map (docs/focal-completion.md): scratch low, then the
; program and the variable pool, stack at the top. The asserts
; after the last equate pin the regions apart -- line scratch
; once lived inside program records 41+ (found in M5.5), and a
; hardcoded address once stomped the CPU6 pool. Never again
; silently.
buffer       equ 0x0200
var_count    equ 0x0300         ; word; the old 26 scalars lived here
ran_state    equ 0x0302         ; dword xorshift32 state; 0 = unseeded (BOOT)
fmt_total    equ 0x0306         ; byte; 0 = bare legacy TYPE, else DEC %x
fmt_frac     equ 0x0307         ; byte; DEC % fractional digits (yz)
ask_ptr      equ 0x0308         ; word; ASK list position across readline
ask_str      equ 0x030A         ; byte; a prompt string was just printed
pr_frac      equ 0x030B         ; printer scratch: fractional digits
pr_sign      equ 0x030C         ; printer scratch: sign
pr_intf      equ 0x030D         ; printer scratch: integer field width
pr_need      equ 0x030E         ; printer scratch: integer digits needed
type_bang    equ 0x030F         ; byte; TYPE: 1 !/$, 2 #, 3 string
stmt_next    equ 0x0310         ; word; M6.5 chain remainder, 0 = none
flow         equ 0x0312         ; byte; 1 = GO/IF/RETURN moved current_line
running      equ 0x0313         ; byte; live program loops (run + DO)
if_sign      equ 0x0314         ; byte; three-way IF: -1, 0 or +1
if_idx       equ 0x0315         ; byte; three-way IF target being read
if_tgt       equ 0x0316         ; 3 words; targets, 0 = blank
call_hi      equ 0x0320         ; 8 words; DO line frames: exact key
w_saved      equ 0x0330         ; word; WRITE/SAVE park current_line here
ask_line     equ 0x0400         ; 256 bytes; ASK line copy (readline eats buffer)
do_slots     equ 0x0500         ; 8 x 256; M6.5 DO chain remainders, per depth
load_slot    equ 0x0D00         ; 256 bytes; LIBRARY LOAD chain remainder
prog_records equ 256
prog_recsize equ 68
program      equ 0x4000
program_end  equ program+prog_records*prog_recsize   ; 0x8400
var_max      equ 512
var_entsize  equ 8
var_pool     equ 0x8400
var_pool_end equ var_pool+var_max*var_entsize         ; 0x9400
line_temp    equ 0x2400
current_line equ 0x2402
best_line    equ 0x2404
best_addr    equ 0x2406
ask_var      equ 0x2408
program_abort equ 0x240A
call_depth   equ 0x240B
call_stack   equ 0x240C
for_depth    equ 0x241C
for_stack    equ 0x2420
for_bodies   equ 0x3000
fp_a         equ 0x2200
fp_b         equ 0x2204
fp_err       equ 0x2208
fp_sh        equ 0x220A
fp_tmp       equ 0x220C
fp_lim       equ 0x2210
wa           equ 0x2220
wb           equ 0x2230
fp_t         equ 0x2240
fp_num       equ 0x2250
fp_rem       equ 0x2258
fp_quo       equ 0x2260
pr_arr       equ 0x2270
pr_dig       equ 0x22A0
pr_cnt       equ 0x22E0
pr_bare      equ 0x22E1         ; byte; legacy TYPE: value exactly integral
num_acc      equ 0x2310
num_e10      equ 0x2316
num_started  equ 0x2318
num_sig      equ 0x2319
num_digits   equ 0x231A         ; byte; mantissa digits seen (M6.4)
num_esign    equ 0x231B         ; byte; E exponent sign (M6.4)
fp_ten       equ 0x2320
fn_x         equ 0x2330
fn_y         equ 0x2334
fn_t         equ 0x2338
fn_s         equ 0x233C
fn_u         equ 0x2340
fn_k         equ 0x2344
fn_sign      equ 0x2346
fn_id        equ 0x2347
fn_cnt       equ 0x2348
fn_flip      equ 0x2349
fn_mode      equ 0x234A
fn_n         equ 0x234C
fn_tab       equ 0x2350
sq_x         equ 0x2360
sq_y         equ 0x2364
sq_cnt       equ 0x2368
ln_key       equ 0x2380
ln_group     equ 0x2382
ln_hasdot    equ 0x2384
ln_bad       equ 0x2385         ; byte; line number out of shape (M6.4)
call_grp     equ 0x2386
call_kind    equ 0x238E
w_mode       equ 0x2396
w_target     equ 0x2398
pw_base      equ 0x23A0         ; ^ computation scratch, one at a time
pw_res       equ 0x23A4
pw_exp       equ 0x23A8         ; word; unsigned once the sign is spent
store_ok     equ 0x2800
ld_count     equ 0x2802
ld_group     equ 0x2804
ld_seen      equ 0x2810

%if prog_recsize != 68
%error "record layout code (key, length, 62 chars) assumes 68 bytes"
%endif
%if ran_state+4 > fmt_total
%error "ran_state overlaps format state"
%endif
%if ask_line+256 > do_slots
%error "ask_line overlaps DO remainder slots"
%endif
%if do_slots+8*256 > load_slot
%error "DO remainder slots overlap the LOAD slot"
%endif
%if load_slot+256 > 0x2200
%error "LOAD remainder slot overlaps floating-point scratch"
%endif
%if call_hi+16 > w_saved
%error "call_hi overlaps w_saved"
%endif
%if pr_dig+64 > pr_cnt
%error "printer digits overlap pr_cnt"
%endif
%if pr_bare+1 > num_acc
%error "printer scratch overlaps number parser"
%endif
%if pw_exp+2 > line_temp
%error "power scratch overlaps line/run scratch"
%endif
%if buffer+251 > var_count
%error "input buffer overlaps var_count"
%endif
%if ld_seen+256 > for_bodies
%error "ld_seen bitmap overlaps FOR body slots"
%endif
%if for_bodies+8*256 > program
%error "FOR body slots overlap the program"
%endif
%if program_end > var_pool
%error "program records overlap the variable pool"
%endif
%if var_pool_end > 0xF000
%error "variable pool crowds the stack at 0xFFFE"
%endif

times 0xFFF0-($-$$) db 0xFF
        db 0xEA
        dw 0x0000
        dw 0xF000
times 0x10000-($-$$) db 0xFF
