; Ruddy Petrel FORTH/86 kernel V0.1 (milestone F1)
; eForth model, fig-FORTH surface. See docs/forth.md.
; Assembled standalone with org 0 and incbin'ed into forth.rom by
; rom/forth.asm; the ROM bootstrap copies this image to RAM segment
; 0000 and far-jumps to offset 0. All segments are 0000 at run time.
;
; Registers: SI = Forth IP, BP = return stack pointer, SP = data
; stack pointer, AX = working register. TOS is in memory.
;
; F1 implementation notes (deviations of means, not of surface):
; - The minimal compiler (: ; CREATE VARIABLE CONSTANT DO LOOP
;   +LOOP [ ] IMMEDIATE ') is implemented as code words so the
;   kernel is testable end to end at F1; F2 re-expresses the
;   high-level word set in Forth per the spec.
; - UM* and UM/MOD are code words (the 8086 has MUL/DIV; several
;   eForth ports do the same). - 1+ 1- NEGATE INVERT * are threaded.
; - = < > 0= are code words in F1.
        bits 16
        org 0

; ---- user area and buffers (segment 0000) ----
V_DP     equ 0xC000        ; dictionary pointer (HERE)
V_LATEST equ 0xC002        ; newest header link-field address
V_STATE  equ 0xC004        ; 0 interpret, 1 compile
V_BASE   equ 0xC006
V_TOIN   equ 0xC008        ; >IN, offset into TIB
V_TIBLEN equ 0xC00A
V_SRC    equ 0xC00C        ; input source: 0 console (tape is F3)
V_HLD    equ 0xC00E        ; pictured-output pointer
V_SAVESI equ 0xC010        ; SI save for parsing/compiling words
V_RAMSIG equ 0xC012        ; warm-start signature
TIB      equ 0xC100        ; 128 bytes
WORDBUF  equ 0xC180        ; counted word being parsed/found/created
HOLDEND  equ 0xC200        ; pictured digits grow down from here
RP0      equ 0xE000        ; return stack top
SP0      equ 0xF000        ; data stack top
RAMSIG   equ 0x5250        ; 'RP'

; ---- entry points: 0 = cold, 3 = warm ----
        jmp cold
        jmp warm

cold:
        cli
        xor ax,ax
        mov ds,ax
        mov es,ax
        mov ss,ax
        mov sp,SP0
        mov bp,RP0
        mov word [V_DP],kernel_end
        mov word [V_LATEST],LATEST0
        mov word [V_BASE],10
        mov word [V_STATE],0
        mov word [V_SRC],0
        mov word [V_RAMSIG],RAMSIG
        mov si,banner
        call puts
        jmp quit_loop

warm:   ; preserve dictionary if the RAM signature survived
        cli
        xor ax,ax
        mov ds,ax
        mov es,ax
        mov ss,ax
        mov sp,SP0
        mov bp,RP0
        cmp word [V_RAMSIG],RAMSIG
        jne cold
        cmp word [V_DP],kernel_end
        jb cold
        cmp word [V_DP],0xC000
        jae cold
        mov word [V_STATE],0
        mov word [V_SRC],0
        jmp quit_loop

banner: db "FORTH/86 V0.1",13,10,0
okstr:  db 13,10,"OK ",0
qstr:   db " ?",13,10,0

; ---- console primitives (internal) ----
; emit_al: output AL to console, clobbers AX only via stack save
emit_al:
        push ax
.wait:  in al,0
        test al,0x02
        jz .wait
        pop ax
        out 1,al
        ret
; key_al: return AL = next console char
key_al:
.wait:  in al,0
        test al,0x01
        jz .wait
        in al,1
        ret
; puts: print zero-terminated string at DS:SI, preserves SI via stack
puts:
        push si
        push ax
.loop:  lodsb
        test al,al
        jz .done
        call emit_al
        jmp .loop
.done:  pop ax
        pop si
        ret

; ---- the inner interpreter ----
next:
        lodsw
        mov bx,ax
        jmp [bx]

docol:  ; BX = CFA of the colon word; push IP, IP = PFA
        sub bp,2
        mov [bp+0],si
        lea si,[bx+2]
        jmp next

dovar:  ; CREATE word: push PFA
        lea ax,[bx+2]
        push ax
        jmp next

docon:  ; CONSTANT word: push value stored at PFA
        mov ax,[bx+2]
        push ax
        jmp next

; ---- dictionary header macros ----
%define LINK 0
%macro defcode 2-3 0
%%head: dw LINK
        %xdefine LINK %%head
        db %3 + %strlen(%1)
        db %1
%2:     dw %%code
%%code:
%endmacro
%macro defcolon 2-3 0
%%head: dw LINK
        %xdefine LINK %%head
        db %3 + %strlen(%1)
        db %1
%2:     dw docol
%endmacro

; ================= primitives (spec: 31 eForth + 6) =================

defcode "BYE", W_BYE
        cli
.halt:  hlt
        jmp .halt

defcode "?RX", W_QRX
        in al,0
        test al,0x01
        jz .none
        in al,1
        xor ah,ah
        push ax
        mov ax,0xFFFF
        push ax
        jmp next
.none:  push word [zero_word]
        jmp next

defcode "TX!", W_TXS
        pop ax
        call emit_al
        jmp next

defcode "!IO", W_IOINIT
        jmp next

defcode "DOLIT", W_DOLIT
        lodsw
        push ax
        jmp next

; DOLIST is docol above (internal, no dictionary entry, as in eForth)

defcode "NEXT", W_NEXTW         ; eForth FOR..NEXT runtime
        dec word [bp+0]
        jns .take
        add bp,2
        add si,2
        jmp next
.take:  mov si,[si]
        jmp next

defcode "?BRANCH", W_QBRANCH
        pop ax
        test ax,ax
        jz .take
        add si,2
        jmp next
.take:  mov si,[si]
        jmp next

defcode "BRANCH", W_BRANCH
        mov si,[si]
        jmp next

defcode "EXECUTE", W_EXECUTE
        pop bx
        jmp [bx]

defcode "EXIT", W_EXIT
        mov si,[bp+0]
        add bp,2
        jmp next

defcode "!", W_STORE
        pop di
        pop ax
        mov [di],ax
        jmp next

defcode "@", W_FETCH
        pop di
        push word [di]
        jmp next

defcode "C!", W_CSTORE
        pop di
        pop ax
        mov [di],al
        jmp next

defcode "C@", W_CFETCH
        pop di
        xor ax,ax
        mov al,[di]
        push ax
        jmp next

defcode "RP@", W_RPFETCH
        push bp
        jmp next

defcode "RP!", W_RPSTORE
        pop bp
        jmp next

defcode "R>", W_FROMR
        mov ax,[bp+0]
        add bp,2
        push ax
        jmp next

defcode "R@", W_RFETCH
        push word [bp+0]
        jmp next

defcode ">R", W_TOR
        pop ax
        sub bp,2
        mov [bp+0],ax
        jmp next

defcode "SP@", W_SPFETCH
        mov ax,sp
        push ax
        jmp next

defcode "SP!", W_SPSTORE
        pop ax
        mov sp,ax
        jmp next

defcode "DROP", W_DROP
        pop ax
        jmp next

defcode "DUP", W_DUP
        pop ax
        push ax
        push ax
        jmp next

defcode "SWAP", W_SWAP
        pop ax
        pop bx
        push ax
        push bx
        jmp next

defcode "OVER", W_OVER
        pop ax                  ; b
        pop bx                  ; a
        push bx
        push ax
        push bx
        jmp next

defcode "0<", W_ZLESS
        pop ax
        test ax,ax
        mov ax,0
        jns .done
        dec ax
.done:  push ax
        jmp next

defcode "AND", W_AND
        pop ax
        pop bx
        and ax,bx
        push ax
        jmp next

defcode "OR", W_OR
        pop ax
        pop bx
        or ax,bx
        push ax
        jmp next

defcode "XOR", W_XOR
        pop ax
        pop bx
        xor ax,bx
        push ax
        jmp next

defcode "UM+", W_UMPLUS
        pop bx
        pop ax
        add ax,bx
        push ax
        mov ax,0
        adc ax,0
        push ax
        jmp next

; ---- the six additions ----
defcode "P@", W_PIN
        pop dx
        in al,dx
        xor ah,ah
        push ax
        jmp next

defcode "P!", W_POUT
        pop dx
        pop ax
        out dx,al
        jmp next

defcode "TAPE@", W_TAPEIN
        in al,0x10
        test al,0x04            ; EOF
        jnz .none
        test al,0x01            ; byte available
        jz .none
        in al,0x11
        xor ah,ah
        push ax
        mov ax,0xFFFF
        push ax
        jmp next
.none:  push word [zero_word]
        jmp next

defcode "TAPE!", W_TAPEOUT
        in al,0x18
        test al,0x01            ; ready
        jz tape_error
        test al,0x02            ; mounted
        jz tape_error
        pop ax
        out 0x19,al
        jmp next

defcode "(DO)", W_DO
        pop ax                  ; start (TOS)
        pop bx                  ; limit
        sub bp,4
        mov [bp+0],ax             ; index at [BP]
        mov [bp+2],bx           ; limit at [BP+2]
        cmp ax,bx
        je .skip
        add si,2
        jmp next
.skip:  add bp,4
        mov si,[si]
        jmp next

defcode "(+LOOP)", W_PLOOP
        pop ax                  ; increment
        add [bp+0],ax
        test ax,ax
        jns .pos
        mov bx,[bp+2]
        cmp word [bp+0],bx
        jl .exit
        mov si,[si]
        jmp next
.pos:   mov bx,[bp+2]
        cmp word [bp+0],bx
        jge .exit
        mov si,[si]
        jmp next
.exit:  add bp,4
        add si,2
        jmp next

tape_error:
        mov si,tapeq
        call puts
        jmp abort_to_quit
tapeq:  db "?TAPE",13,10,0

; ================= F1 code-word helpers =================

defcode "UM*", W_UMSTAR
        pop ax
        pop bx
        mul bx                  ; DX:AX = AX * BX
        push ax
        push dx
        jmp next

defcode "UM/MOD", W_UMMOD
        pop bx                  ; divisor
        pop dx                  ; high
        pop ax                  ; low
        div bx                  ; AX = quot, DX = rem
        push dx
        push ax
        jmp next

defcode "NEGATE", W_NEGATE
        pop ax
        neg ax
        push ax
        jmp next

defcode "-", W_MINUS
        pop bx
        pop ax
        sub ax,bx
        push ax
        jmp next

defcode "/", W_DIVIDE
        pop bx
        pop ax
        cwd
        idiv bx
        push ax
        jmp next

defcode "MOD", W_MOD
        pop bx
        pop ax
        cwd
        idiv bx
        push dx
        jmp next

defcode "=", W_EQUAL
        pop ax
        pop bx
        cmp bx,ax
        mov ax,0
        jne .done
        dec ax
.done:  push ax
        jmp next

defcode "<", W_LESS
        pop ax
        pop bx
        cmp bx,ax
        mov ax,0
        jge .done
        dec ax
.done:  push ax
        jmp next

defcode ">", W_GREATER
        pop ax
        pop bx
        cmp bx,ax
        mov ax,0
        jle .done
        dec ax
.done:  push ax
        jmp next

defcode "0=", W_ZEQUAL
        pop ax
        test ax,ax
        mov ax,0
        jnz .done
        dec ax
.done:  push ax
        jmp next

defcode "I", W_I
        push word [bp+0]
        jmp next

defcode "J", W_J
        push word [bp+4]
        jmp next

defcode "?TERMINAL", W_QTERM
        in al,0
        test al,0x01
        mov ax,0
        jz .done
        dec ax
.done:  push ax
        jmp next

; print unsigned AX in current BASE, then a space; internal, AX clobbered
uprint_ax:
        mov bx,[V_BASE]
        mov di,HOLDEND
.dig:   xor dx,dx
        div bx
        add dl,'0'
        cmp dl,'9'
        jbe .ok
        add dl,7
.ok:    dec di
        mov [di],dl
        test ax,ax
        jnz .dig
.out:   cmp di,HOLDEND
        jae .sp
        mov al,[di]
        call emit_al
        inc di
        jmp .out
.sp:    mov al,' '
        call emit_al
        ret

defcode "U.", W_UDOT
        pop ax
        call uprint_ax
        jmp next

defcode ".", W_DOT
        pop ax
        test ax,ax
        jns .pos
        push ax
        mov al,'-'
        call emit_al
        pop ax
        neg ax
.pos:   call uprint_ax
        jmp next

defcode "WORDS", W_WORDS
        mov bx,[V_LATEST]
.loop:  test bx,bx
        jz .done
        mov cl,[bx+2]
        and cx,0x3F
        lea di,[bx+3]
.ch:    test cx,cx
        jz .sp
        mov al,[di]
        call emit_al
        inc di
        dec cx
        jmp .ch
.sp:    mov al,' '
        call emit_al
        mov bx,[bx]
        jmp .loop
.done:  jmp next

defcode "HERE", W_HERE
        push word [V_DP]
        jmp next

defcode "ALLOT", W_ALLOT
        pop ax
        add [V_DP],ax
        jmp next

defcode ",", W_COMMA
        pop ax
        mov di,[V_DP]
        mov [di],ax
        add word [V_DP],2
        jmp next

defcode "C,", W_CCOMMA
        pop ax
        mov di,[V_DP]
        mov [di],al
        add word [V_DP],1
        jmp next

defcode "DECIMAL", W_DECIMAL
        mov word [V_BASE],10
        jmp next

defcode "HEX", W_HEX
        mov word [V_BASE],16
        jmp next

defcode "ABORT", W_ABORT
        mov sp,SP0
        jmp quit_loop

defcode "QUIT", W_QUIT
        jmp quit_loop

; ================= threaded words =================

defcolon "KEY", W_KEY
key_body:
        dw W_QRX, W_QBRANCH, key_body, W_EXIT

defcolon "EMIT", W_EMIT
        dw W_TXS, W_EXIT

defcolon "CR", W_CR
        dw W_DOLIT, 13, W_EMIT, W_DOLIT, 10, W_EMIT, W_EXIT

defcolon "SPACE", W_SPACE
        dw W_DOLIT, 32, W_EMIT, W_EXIT

defcolon "BL", W_BL
        dw W_DOLIT, 32, W_EXIT

defcolon "INVERT", W_INVERT
        dw W_DOLIT, -1, W_XOR, W_EXIT

defcolon "+", W_PLUS
        dw W_UMPLUS, W_DROP, W_EXIT

defcolon "1+", W_ONEPLUS
        dw W_DOLIT, 1, W_PLUS, W_EXIT

defcolon "1-", W_ONEMINUS
        dw W_DOLIT, 1, W_MINUS, W_EXIT

defcolon "*", W_STAR
        dw W_UMSTAR, W_DROP, W_EXIT

; ================= parsing / compiling words =================

defcode "EXITINT", W_EXITINT    ; internal: returns EXECUTE trampoline
        jmp interp_after

defcode ":", W_COLON
        mov [V_SAVESI],si
        cmp word [V_STATE],0
        je tramp1
        jmp err_generic
tramp1:
        call parse_word
        cmp byte [WORDBUF],0
        jne tramp2
        jmp err_generic
tramp2:
        mov cl,0x40
        mov ax,docol
        call create_header
        mov word [V_STATE],1
        mov si,[V_SAVESI]
        jmp next

defcode ";", W_SEMI, 0x80
        mov [V_SAVESI],si
        cmp word [V_STATE],0
        jne tramp3
        jmp err_generic
tramp3:
        mov di,[V_DP]
        mov word [di],W_EXIT
        add di,2
        mov [V_DP],di
        mov bx,[V_LATEST]
        and byte [bx+2],0xBF
        mov word [V_STATE],0
        mov si,[V_SAVESI]
        jmp next

defcode "CREATE", W_CREATE
        mov [V_SAVESI],si
        call parse_word
        cmp byte [WORDBUF],0
        jne tramp4
        jmp err_generic
tramp4:
        mov cl,0
        mov ax,dovar
        call create_header
        mov si,[V_SAVESI]
        jmp next

defcode "VARIABLE", W_VARIABLE
        mov [V_SAVESI],si
        call parse_word
        cmp byte [WORDBUF],0
        jne tramp5
        jmp err_generic
tramp5:
        mov cl,0
        mov ax,dovar
        call create_header
        mov di,[V_DP]
        mov word [di],0
        add di,2
        mov [V_DP],di
        mov si,[V_SAVESI]
        jmp next

defcode "CONSTANT", W_CONSTANT
        mov [V_SAVESI],si
        call parse_word
        cmp byte [WORDBUF],0
        jne tramp6
        jmp err_generic
tramp6:
        mov cl,0
        mov ax,docon
        call create_header
        pop ax
        mov di,[V_DP]
        mov [di],ax
        add di,2
        mov [V_DP],di
        mov si,[V_SAVESI]
        jmp next

defcode "IMMEDIATE", W_IMMEDIATE
        mov bx,[V_LATEST]
        or byte [bx+2],0x80
        jmp next

defcode "[", W_LBRACKET, 0x80
        mov word [V_STATE],0
        jmp next

defcode "]", W_RBRACKET
        mov word [V_STATE],1
        jmp next

defcode "'", W_TICK
        mov [V_SAVESI],si
        call parse_word
        call find_word
        test bx,bx
        jnz tramp7
        jmp err_abort
tramp7:
        push bx
        mov si,[V_SAVESI]
        jmp next

defcode "DO", W_DOW, 0x80
        mov di,[V_DP]
        mov word [di],W_DO
        add di,2
        mov bx,di
        mov word [di],0
        add di,2
        mov [V_DP],di
        push bx                 ; placeholder cell (deeper)
        push di                 ; body start (TOS)
        jmp next

defcode "LOOP", W_LOOPW, 0x80
        mov di,[V_DP]
        mov word [di],W_DOLIT
        add di,2
        mov word [di],1
        add di,2
        mov [V_DP],di
        jmp loop_finish

defcode "+LOOP", W_PLOOPW, 0x80
        jmp loop_finish

loop_finish:                    ; ( ph body -- ) patch and compile
        pop bx                  ; body start
        pop cx                  ; placeholder cell
        mov di,[V_DP]
        mov word [di],W_PLOOP
        add di,2
        mov [di],bx
        add di,2
        mov [V_DP],di
        mov di,cx
        mov ax,[V_DP]
        mov [di],ax
        jmp next

defcode "(", W_PAREN, 0x80
        mov [V_SAVESI],si
        mov di,TIB
        add di,[V_TOIN]
        mov cx,[V_TIBLEN]
        sub cx,[V_TOIN]
.loop:  test cx,cx
        jz .done
        cmp byte [di],')'
        je .eat
        inc di
        dec cx
        jmp .loop
.eat:   inc di
.done:  sub di,TIB
        mov [V_TOIN],di
        mov si,[V_SAVESI]
        jmp next

defcode "\", W_BSLASH, 0x80
        mov ax,[V_TIBLEN]
        mov [V_TOIN],ax
        jmp next

; ================= internal: parse, find, number, create =================

; parse_word: next word from TIB at >IN into WORDBUF (counted).
; Clobbers AX,BX,CX,DX,DI. Does not touch SI.
parse_word:
        mov di,TIB
        add di,[V_TOIN]
        mov cx,[V_TIBLEN]
        sub cx,[V_TOIN]
.skip:  test cx,cx
        jz .empty
        cmp byte [di],' '
        jne .take
        inc di
        dec cx
        jmp .skip
.take:  mov bx,WORDBUF+1
        xor dx,dx
.collect:
        test cx,cx
        jz .fin
        mov al,[di]
        cmp al,' '
        je .fin
        mov [bx],al
        inc bx
        inc dx
        inc di
        dec cx
        jmp .collect
.fin:   mov [WORDBUF],dl
        sub di,TIB
        mov [V_TOIN],di
        ret
.empty: mov byte [WORDBUF],0
        sub di,TIB
        mov [V_TOIN],di
        ret

; find_word: WORDBUF -> BX = CFA (0 if not found), AL = header flags byte
find_word:
        mov bx,[V_LATEST]
.loop:  test bx,bx
        jz .nf
        mov al,[bx+2]
        test al,0x40
        jnz .next
        mov ah,al
        and al,0x3F
        cmp al,[WORDBUF]
        jne .next
        push bx
        lea si,[bx+3]
        mov di,WORDBUF+1
        mov cl,al
        xor ch,ch
        repe cmpsb
        pop bx
        jne .next
        lea bx,[bx+3]
        mov cl,[WORDBUF]
        xor ch,ch
        add bx,cx
        mov al,ah
        ret
.next:  mov bx,[bx]
        jmp .loop
.nf:    xor bx,bx
        ret

; parse_number: WORDBUF -> AX, CF=1 on success. Clobbers SI,CX,DX,DI.
parse_number:
        mov si,WORDBUF+1
        mov cl,[WORDBUF]
        xor ch,ch
        test cx,cx
        jz .fail
        xor di,di
        xor dx,dx               ; DL = sign flag
        cmp byte [si],'-'
        jne .digits
        mov dl,1
        inc si
        dec cx
        test cx,cx
        jz .fail
.digits:
        mov al,[si]
        cmp al,'0'
        jb .fail
        cmp al,'9'
        jbe .num
        cmp al,'A'
        jb .fail
        cmp al,'F'
        ja .fail
        sub al,'A'-10
        jmp .have
.num:   sub al,'0'
.have:  xor ah,ah
        cmp ax,[V_BASE]
        jae .fail
        push dx
        push ax
        mov ax,di
        mul word [V_BASE]
        mov di,ax
        pop ax
        pop dx
        add di,ax
        inc si
        dec cx
        jnz .digits
        mov ax,di
        test dl,dl
        jz .ok
        neg ax
.ok:    stc
        ret
.fail:  clc
        ret

; create_header: CL = flags (0x40 smudge for colon), AX = CFA code addr
create_header:
        mov di,[V_DP]
        mov bx,di
        mov dx,[V_LATEST]
        mov [di],dx
        add di,2
        mov dl,[WORDBUF]        ; DL, not AL: AX carries the code address
        or dl,cl
        mov [di],dl
        inc di
        mov si,WORDBUF+1
        mov cl,[WORDBUF]
        xor ch,ch
        rep movsb
        mov [di],ax
        add di,2
        mov [V_DP],di
        mov [V_LATEST],bx
        ret

; ================= the interpreter =================

quit_loop:
        mov bp,RP0
        mov word [V_STATE],0
.line:  mov si,okstr
        call puts
        call read_line
        call interp_line
        jmp .line

abort_to_quit:
        mov sp,SP0
        mov word [V_SRC],0
        jmp quit_loop

err_generic:
        mov si,qstr
        call puts
        jmp abort_to_quit

err_abort:                      ; print WORDBUF then " ?"
        mov cl,[WORDBUF]
        xor ch,ch
        mov di,WORDBUF+1
.ch:    test cx,cx
        jz .q
        mov al,[di]
        call emit_al
        inc di
        dec cx
        jmp .ch
.q:     mov si,qstr
        call puts
        jmp abort_to_quit

read_line:
        mov di,TIB
        xor bx,bx
.loop:  call key_al
        cmp al,13
        je .done
        cmp al,10
        je .done
        cmp al,8
        je .bs
        cmp al,127
        je .bs
        cmp al,'a'
        jb .store
        cmp al,'z'
        ja .store
        sub al,32
.store: cmp bx,127
        jae .loop
        mov [di],al
        inc di
        inc bx
        call emit_al
        jmp .loop
.bs:    test bx,bx
        jz .loop
        dec di
        dec bx
        push bx
        push di
        mov al,8
        call emit_al
        mov al,' '
        call emit_al
        mov al,8
        call emit_al
        pop di
        pop bx
        jmp .loop
.done:  mov byte [di],0
        mov [V_TIBLEN],bx
        mov word [V_TOIN],0
        mov al,13
        call emit_al
        mov al,10
        call emit_al
        ret

interp_line:
interp_nextword:
        call parse_word
        cmp byte [WORDBUF],0
        je interp_done
        call find_word
        test bx,bx
        jnz interp_found
        call parse_number
        jc tramp8
        jmp err_abort
tramp8:
        cmp word [V_STATE],0
        je interp_pushnum
        mov di,[V_DP]
        mov word [di],W_DOLIT
        mov [di+2],ax
        add di,4
        mov [V_DP],di
        jmp interp_nextword
interp_pushnum:
        push ax
        jmp interp_nextword
interp_found:
        cmp word [V_STATE],0
        je interp_exec
        test al,0x80
        jnz interp_exec
        mov di,[V_DP]
        mov [di],bx
        add di,2
        mov [V_DP],di
        jmp interp_nextword
interp_exec:
        mov [exec_cell],bx
        mov si,exec_cell
        jmp next
interp_after:
        jmp interp_nextword
interp_done:
        ret

exec_cell:
        dw 0
        dw W_EXITINT

zero_word: dw 0

LATEST0 equ LINK

        align 2
kernel_end:

