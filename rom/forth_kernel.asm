; Ruddy Petrel FORTH/86 kernel V0.1 (milestones F1 + F2 + F3 + F4)
; eForth model, fig-FORTH surface. See docs/forth.md.
; Assembled standalone with org 0 and incbin'ed into forth.rom by
; rom/forth.asm; the ROM bootstrap copies this image to RAM segment
; 0000 and far-jumps to offset 0. All segments are 0000 at run time.
;
; Registers: SI = Forth IP, BP = return stack pointer, SP = data
; stack pointer, AX = working register. TOS is in memory.
;
; Implementation notes (deviations of means, not of surface):
; - The compiler (: ; CREATE VARIABLE CONSTANT DO LOOP +LOOP [ ]
;   IMMEDIATE ') and the F2 control structures are code words;
;   the rest of the surface glossary is threaded Forth assembled
;   into the image, per the spec's architecture.
; - UM* and UM/MOD are code words (the 8086 has MUL/DIV; several
;   eForth ports do the same). - 1+ 1- NEGATE INVERT * are threaded.
; - = < > 0= are code words.
; - F3 adds LOAD: a tape line reader feeding TIB, reusing interp_line,
;   with V_TLINE counting lines for error reports (abort_to_quit).
; - F4 adds SAVE/RESTORE: the RPF1 binary dictionary image of
;   docs/forth.md, punched to PTP / read from PTR. Both the kernel
;   build ID and the image checksum are CRC-16/CCITT-FALSE
;   (poly 0x1021, init 0xFFFF, no reflection, no final XOR). The
;   build ID is the CRC of the whole kernel image with the two
;   build-ID bytes themselves taken as zero; it is patched into
;   the assembled binary at build time by
;   scripts/patch_build_id.py (see rom/Makefile). The image
;   checksum is the CRC over header bytes 6-13 with the checksum
;   field itself (bytes 12-13) taken as zero, then the payload.
; - F2 adds ?STACK (line-end stack/return-stack balance check in
;   the interpreter) and ?FULL (pre-write dictionary room check,
;   dp_room, on every compile/store path).
        bits 16
        org 0

; ---- user area and buffers (segment 0000) ----
V_DP     equ 0xC000        ; dictionary pointer (HERE)
V_LATEST equ 0xC002        ; newest header link-field address
V_STATE  equ 0xC004        ; 0 interpret, 1 compile
V_BASE   equ 0xC006
V_TOIN   equ 0xC008        ; >IN, offset into TIB
V_TIBLEN equ 0xC00A
V_SRC    equ 0xC00C        ; input source: 0 console, 1 tape (F3 LOAD)
V_HLD    equ 0xC00E        ; pictured-output pointer
V_SAVESI equ 0xC010        ; SI save for parsing/compiling words
V_RAMSIG equ 0xC012        ; warm-start signature
V_LEAVE  equ 0xC014        ; LEAVE chain head while compiling a DO loop
V_TLINE  equ 0xC016        ; F3: current tape line number (LOAD)
V_TFLAGS equ 0xC018        ; F3: tape reader flags, bit0 = skip LF after CR
V_CRC    equ 0xC01A        ; F4: CRC accumulator (SAVE/RESTORE)
V_CKSUM  equ 0xC01C        ; F4: expected image checksum (RESTORE)
HDRBUF   equ 0xC040        ; F4: 16-byte RPF1 image header buffer
TIB      equ 0xC100        ; 128 bytes
WORDBUF  equ 0xC180        ; counted word being parsed/found/created
HOLDEND  equ 0xC200        ; pictured digits grow down from here
RP0      equ 0xE000        ; return stack top
SP0      equ 0xF000        ; data stack top
RAMSIG   equ 0x5250        ; 'RP'

; ---- entry points: 0 = cold, 3 = warm ----
        jmp cold
        jmp warm

; ---- kernel build ID (F4) ----
; Patched at build time by scripts/patch_build_id.py: the word
; between the BID> and <BID sentinels holds CRC-16/CCITT-FALSE of
; the entire kernel image, computed with these two bytes zeroed.
; The sentinels let the patch script find the field at any offset.
        db "BID>"
kernel_build_id: dw 0
        db "<BID"

cold:
        cli
        cld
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
        mov word [V_LEAVE],0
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

defcode "LOAD", W_LOAD
        cmp word [V_SRC],0
        jne load_busy           ; nested LOAD: out of scope, ignore
        in al,0x10
        test al,0x02            ; PTR mounted?
        jz tape_error           ; no: ?TAPE
        mov word [V_SRC],1
        mov word [V_TLINE],0
        mov word [V_TFLAGS],0
        jmp load_next_line
load_busy:
        jmp next

; ================= binary persistence (F4) =================
; SAVE punches the user dictionary to PTP as one RPF1 image;
; RESTORE reads one back from PTR. Format and semantics are in
; docs/forth.md. CRC-16/CCITT-FALSE throughout (see header note).

; crc16_byte: AX = CRC, DL = byte -> AX = new CRC. Clobbers CX, DL.
crc16_byte:
        xor ah,dl
        mov cx,8
.cb:    shl ax,1
        jnc .cn
        xor ax,0x1021
.cn:    loop .cb
        ret

; crc16_range: SI = address, BX = count, AX = initial CRC ->
; AX = final CRC. Clobbers CX, DL; preserves SI end state not used.
crc16_range:
        test bx,bx
        jz .cd
        mov dl,[si]             ; not lodsb: AL is the CRC low byte
        inc si
        push bx
        push si
        call crc16_byte
        pop si
        pop bx
        dec bx
        jmp crc16_range
.cd:    ret

; punch_byte: AL = byte to PTP (mounted/ready checked by caller).
; Preserves AX, BX, CX, SI, DI.
punch_byte:
.pb:    push ax
        in al,0x18
        test al,0x01
        pop ax
        jz .pb
        out 0x19,al
        ret

; tape_byte: -> AL = next PTR byte, carry clear; carry set at end
; of tape. Clobbers AX only.
tape_byte:
.tb:    in al,0x10
        test al,0x04
        jnz .te
        test al,0x01
        jz .tb
        in al,0x11
        clc
        ret
.te:    stc
        ret

; print_dec_ax: print AX as unsigned decimal. Clobbers AX, BX, CX, DX.
print_dec_ax:
        xor cx,cx
        mov bx,10
.pd:    xor dx,dx
        div bx
        push dx
        inc cx
        test ax,ax
        jnz .pd
.po:    pop ax
        add al,48
        call emit_al
        dec cx
        jnz .po
        ret
bytesstr: db " BYTES",0

err_ver:
        mov si,verq
        call puts
        jmp abort_to_quit
verq:   db "?VER",13,10,0
defcode "SAVE", W_SAVE
        push si                 ; code words must preserve SI (IP)
        cmp word [V_SRC],0
        je .sv1
        jmp tape_error          ; SAVE while LOADing: ?TAPE
.sv1:   in al,0x18
        test al,0x02            ; PTP mounted?
        jnz .sv2
        jmp tape_error
.sv2:   test al,0x01            ; PTP ready?
        jnz .sv3
        jmp tape_error
.sv3:
        mov di,HDRBUF
        mov word [di],0x5052    ; "RP"
        mov word [di+2],0x3146  ; "F1"
        mov ax,[kernel_build_id]
        mov [di+4],ax
        mov word [di+6],kernel_end
        mov ax,[V_DP]
        sub ax,kernel_end
        mov [di+8],ax           ; length
        mov ax,[V_LATEST]
        mov [di+10],ax
        mov word [di+12],0      ; checksum: zero while computing
        mov word [di+14],0      ; reserved
        mov si,HDRBUF+6
        mov bx,8
        mov ax,0xFFFF
        call crc16_range        ; header bytes 6-13 (12-13 zero)
        mov si,kernel_end
        mov bx,[HDRBUF+8]
        call crc16_range        ; payload
        mov [HDRBUF+12],ax
        mov si,HDRBUF
        mov cx,16
.hl:    lodsb
        call punch_byte
        dec cx
        jnz .hl
        mov si,kernel_end
        mov cx,[HDRBUF+8]
        test cx,cx
        jz .cnt
.pl:    lodsb
        call punch_byte
        dec cx
        jnz .pl
.cnt:   mov ax,[HDRBUF+8]
        add ax,16
        call print_dec_ax
        mov si,bytesstr
        call puts
        pop si
        jmp next
.srcbad: jmp tape_error
defcode "RESTORE", W_RESTORE
        mov sp,SP0              ; prompt-level: ABORT stack reset
        mov bp,RP0
        push si                 ; code words must preserve SI (IP)
        cmp word [V_SRC],0
        je .rs1
        jmp tape_error          ; RESTORE while LOADing: ?TAPE
.rs1:   in al,0x10
        test al,0x02            ; PTR mounted?
        jnz .rs2
        jmp tape_error
.rs2:
        mov di,HDRBUF
        mov cx,16
.hl:    call tape_byte
        jnc .rs3
        jmp tape_error          ; EOF in header: ?TAPE, no change
.rs3:
        mov [di],al
        inc di
        dec cx
        jnz .hl
        cmp word [HDRBUF],0x5052
        je .rv1
        jmp err_ver
.rv1:
        cmp word [HDRBUF+2],0x3146
        je .rv2
        jmp err_ver
.rv2:
        mov ax,[HDRBUF+4]
        cmp ax,[kernel_build_id]
        je .rv3
        jmp err_ver
.rv3:
        cmp word [HDRBUF+6],kernel_end
        je .rv4
        jmp err_ver
.rv4:
        mov ax,[HDRBUF+8]       ; length: origin+length must fit
        add ax,kernel_end
        jnc .rv5
        jmp err_ver
.rv5:   cmp ax,0xC000
        jbe .rv6
        jmp err_ver
.rv6:
        mov ax,[HDRBUF+12]
        mov [V_CKSUM],ax
        mov si,HDRBUF+6
        mov bx,6
        mov ax,0xFFFF
        call crc16_range        ; header bytes 6-11
        mov dl,0
        call crc16_byte         ; checksum field as zero (12)
        mov dl,0
        call crc16_byte         ; (13)
        mov [V_CRC],ax
        mov di,kernel_end
        mov cx,[HDRBUF+8]
        test cx,cx
        jz .fin
.pl:    call tape_byte
        jc .crcfail             ; EOF mid-payload
        mov [di],al
        inc di
        push cx
        push di
        mov dl,al
        mov ax,[V_CRC]
        call crc16_byte
        mov [V_CRC],ax
        pop di
        pop cx
        dec cx
        jnz .pl
.fin:   mov ax,[V_CRC]
        cmp ax,[V_CKSUM]
        jne .crcfail
        mov ax,[HDRBUF+6]
        add ax,[HDRBUF+8]
        mov [V_DP],ax
        mov ax,[HDRBUF+10]
        mov [V_LATEST],ax
        mov ax,[HDRBUF+8]
        add ax,16
        call print_dec_ax
        mov si,bytesstr
        call puts
        pop si
        jmp next
.crcfail:
        mov word [V_DP],kernel_end
        mov word [V_LATEST],LATEST0
        jmp tape_error          ; ?TAPE, dictionary reset to empty
.srcbad: jmp tape_error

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
        xor dx,dx               ; sign-extend AX into DX by hand:
        test ax,ax              ; the emulator CWD also ORs in the
        jns .sgn                ; stale SF flag, so / MOD /MOD must
        dec dx                  ; not use it (real 8086 CWD is fine)
.sgn:   idiv bx
        push ax
        jmp next

defcode "MOD", W_MOD
        pop bx
        pop ax
        xor dx,dx               ; sign-extend AX into DX by hand:
        test ax,ax              ; the emulator CWD also ORs in the
        jns .sgn                ; stale SF flag, so / MOD /MOD must
        dec dx                  ; not use it (real 8086 CWD is fine)
.sgn:   idiv bx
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
        mov cx,ax
        call dp_room
        add [V_DP],cx
        jmp next

defcode ",", W_COMMA
        pop ax
        push ax
        mov cx,2
        call dp_room
        pop ax
        mov di,[V_DP]
        mov [di],ax
        add word [V_DP],2
        jmp next

defcode "C,", W_CCOMMA
        pop ax
        push ax
        mov cx,1
        call dp_room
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

; ================= F2: compiler helpers =================

; compile_cell: AX = value, append one cell at DP. Clobbers DI.
compile_cell:
        push ax
        mov cx,2
        call dp_room
        pop ax
        mov di,[V_DP]
        mov [di],ax
        add di,2
        mov [V_DP],di
        ret

; patch_cell: AX = address of a cell; store current DP into it.
patch_cell:
        mov di,ax
        mov ax,[V_DP]
        mov [di],ax
        ret

; ================= F2: control structures (immediate) =================

defcode "IF", W_IFW, 0x80
        mov ax,W_QBRANCH
        call compile_cell
        push word [V_DP]
        mov ax,0
        call compile_cell
        jmp next

defcode "ELSE", W_ELSEW, 0x80
        mov ax,W_BRANCH
        call compile_cell
        push word [V_DP]
        mov ax,0
        call compile_cell
        pop ax                  ; new placeholder (TOS)
        pop bx                  ; IF's placeholder
        push ax
        mov ax,bx
        call patch_cell
        jmp next

defcode "THEN", W_THENW, 0x80
        pop ax
        call patch_cell
        jmp next

defcode "BEGIN", W_BEGINW, 0x80
        push word [V_DP]
        jmp next

defcode "UNTIL", W_UNTILW, 0x80
        mov ax,W_QBRANCH
        call compile_cell
        pop ax
        call compile_cell
        jmp next

defcode "AGAIN", W_AGAINW, 0x80
        mov ax,W_BRANCH
        call compile_cell
        pop ax
        call compile_cell
        jmp next

defcode "WHILE", W_WHILEW, 0x80
        mov ax,W_QBRANCH
        call compile_cell
        push word [V_DP]
        mov ax,0
        call compile_cell
        jmp next

defcode "REPEAT", W_REPEATW, 0x80
        mov ax,W_BRANCH
        call compile_cell
        pop bx                  ; WHILE placeholder
        pop ax                  ; BEGIN address
        call compile_cell
        mov ax,bx
        call patch_cell
        jmp next

defcode "LEAVE", W_LEAVEW, 0x80
        mov ax,W_LEAVE_RT
        call compile_cell
        mov bx,[V_DP]           ; the chain cell's own address
        mov ax,[V_LEAVE]
        call compile_cell
        mov [V_LEAVE],bx
        jmp next

defcode "(LEAVE)", W_LEAVE_RT
        add bp,4                ; drop loop index and limit
        mov si,[si]             ; jump to the patched exit address
        jmp next

; ================= F2: more code words =================

defcode "ROT", W_ROT
        pop ax                  ; c
        pop bx                  ; b
        pop dx                  ; a
        push bx
        push ax
        push dx
        jmp next

defcode "-ROT", W_NROT
        pop ax                  ; c
        pop bx                  ; b
        pop dx                  ; a
        push ax
        push dx
        push bx
        jmp next

defcode "/MOD", W_DIVMOD
        pop bx
        pop ax
        xor dx,dx               ; sign-extend AX into DX by hand:
        test ax,ax              ; the emulator CWD also ORs in the
        jns .sgn                ; stale SF flag, so / MOD /MOD must
        dec dx                  ; not use it (real 8086 CWD is fine)
.sgn:   idiv bx
        push dx
        push ax
        jmp next

defcode "*/", W_MULDIV
        pop cx
        pop bx
        pop ax
        imul bx                 ; DX:AX = n1 * n2
        idiv cx
        push ax
        jmp next

defcode "*/MOD", W_MULDIVMOD
        pop cx
        pop bx
        pop ax
        imul bx
        idiv cx
        push dx
        push ax
        jmp next

defcode "U<", W_ULESS
        pop ax
        pop bx
        cmp bx,ax
        mov ax,0
        jnb .done
        dec ax
.done:  push ax
        jmp next

defcode "U>", W_UGREATER
        pop ax
        pop bx
        cmp bx,ax
        mov ax,0
        jbe .done
        dec ax
.done:  push ax
        jmp next

defcode "+!", W_PLUSSTORE
        pop di
        pop ax
        add [di],ax
        jmp next

defcode "CMOVE", W_CMOVE
        mov [V_SAVESI],si
        pop cx
        pop di
        pop si
        cld
        rep movsb
        mov si,[V_SAVESI]
        jmp next

defcode "FILL", W_FILL
        pop ax                  ; byte
        pop cx                  ; count
        pop di                  ; address
        cld
        rep stosb
        jmp next

defcode "BASE", W_BASEW
        mov ax,V_BASE
        push ax
        jmp next

defcode "WORD", W_WORDW
        mov [V_SAVESI],si
        mov cx,130
        call dp_room
        pop dx                  ; delimiter in DL
        mov di,TIB
        add di,[V_TOIN]
        mov cx,[V_TIBLEN]
        sub cx,[V_TOIN]
        mov bx,[V_DP]
        inc bx                  ; dest = DP+1
        xor si,si               ; count (SI is saved above)
.skip:  test cx,cx
        jz .fin
        cmp byte [di],dl
        jne .collect
        inc di
        dec cx
        jmp .skip
.collect:
        test cx,cx
        jz .fin
        mov al,[di]
        cmp al,dl
        je .fin
        mov [bx],al
        inc bx
        inc si
        inc di
        dec cx
        jmp .collect
.fin:   mov bx,[V_DP]
        mov ax,si
        mov [bx],al
        sub di,TIB
        mov [V_TOIN],di
        push word [V_DP]
        mov si,[V_SAVESI]
        jmp next

defcode "FIND", W_FINDW
        mov [V_SAVESI],si
        pop di                  ; counted-string address
        mov dx,di               ; kept for the not-found return
        cld
        mov cl,[di]
        xor ch,ch
        mov [WORDBUF],cl
        lea si,[di+1]
        mov di,WORDBUF+1
        rep movsb
        call find_word          ; BX = CFA, AL = header flags
        test bx,bx
        jz .nf
        push bx
        test al,0x80
        jz .norm
        mov ax,1
        push ax
        jmp .out
.norm:  mov ax,-1
        push ax
        jmp .out
.nf:    push dx
        push word [zero_word]
.out:   mov si,[V_SAVESI]
        jmp next

defcode "FORGET", W_FORGET
        mov [V_SAVESI],si
        call parse_word
        cmp byte [WORDBUF],0
        jne .have
        jmp err_generic
.have:  call find_word
        test bx,bx
        jnz .found
        jmp err_abort
.found: mov cl,[WORDBUF]
        xor ch,ch
        mov ax,bx
        sub ax,3
        sub ax,cx               ; AX = header address
        cmp ax,kernel_end
        jae .ok
        jmp err_abort           ; built-ins are fenced off
.ok:    mov bx,ax
        mov ax,[bx]
        mov [V_LATEST],ax
        mov [V_DP],bx
        mov si,[V_SAVESI]
        jmp next

; ---- DUMP and its hex helpers ----
hexdig:                         ; AL nibble -> AL ascii
        add al,'0'
        cmp al,'9'
        jbe .ok
        add al,7
.ok:    ret

print_hb:                       ; print AL as two hex digits
        push ax
        shr al,1
        shr al,1
        shr al,1
        shr al,1
        call hexdig
        call emit_al
        pop ax
        and al,0x0F
        call hexdig
        call emit_al
        ret

print_hw:                       ; print AX as four hex digits
        push ax
        mov al,ah
        call print_hb
        pop ax
        call print_hb
        ret

defcode "DUMP", W_DUMP
        pop cx                  ; length
        pop di                  ; address
.line:  test cx,cx
        jnz .body
        jmp .done
.body:
        mov [dump_ptr],di
        mov ax,di
        call print_hw
        mov al,':'
        call emit_al
        mov al,' '
        call emit_al
        xor bx,bx               ; bytes on this line
.bytes: cmp bx,16
        jae .ascii
        test cx,cx
        jz .ascii
        mov al,[di]
        call print_hb
        mov al,' '
        call emit_al
        inc di
        dec cx
        inc bx
        jmp .bytes
.ascii: mov al,' '
        call emit_al
        mov di,[dump_ptr]
        mov dx,bx
.aloop: test dx,dx
        jz .adone
        mov al,[di]
        cmp al,32
        jb .dot
        cmp al,126
        ja .dot
        jmp .emit
.dot:   mov al,'.'
.emit:  call emit_al
        inc di
        dec dx
        jmp .aloop
.adone: mov al,13
        call emit_al
        mov al,10
        call emit_al
        jmp .line
.done:  jmp next

dump_ptr: dw 0

; ---- string words ----
defcode '(.")', W_DOTQRT       ; runtime for ."
        lodsb                   ; AL = count, SI -> first char
        mov cl,al
        xor ch,ch
        jcxz .align
.loop:  lodsb
        call emit_al
        loop .loop
.align: test si,1               ; thread cells are even-aligned
        jz .done
        inc si
.done:  jmp next

defcode '."', W_DOTQ, 0x80
        mov [V_SAVESI],si
        mov di,TIB
        add di,[V_TOIN]
        cmp byte [di],' '
        jne .scan
        inc di                  ; skip the one delimiter space
.scan:  cmp word [V_STATE],0
        jne .compile
        jmp .interp
.compile:
        mov cx,132
        call dp_room
        mov ax,W_DOTQRT
        call compile_cell       ; clobbers DI: rescan the source
        mov di,TIB
        add di,[V_TOIN]
        cmp byte [di],' '
        jne .cscan
        inc di                  ; skip the one delimiter space
.cscan: mov si,[V_DP]
        inc si                  ; dest = DP+1 (count byte at DP)
        xor cx,cx               ; count
.cloop: mov ax,di
        sub ax,TIB
        cmp ax,[V_TIBLEN]
        jae .cdone
        mov al,[di]
        cmp al,'"'
        je .cdone
        mov [si],al
        inc si
        inc di
        inc cx
        jmp .cloop
.cdone: mov bx,[V_DP]
        mov [bx],cl
        mov ax,si
        mov [V_DP],ax
        test ax,1
        jz .cal
        inc word [V_DP]
.cal:   mov ax,di
        sub ax,TIB
        cmp ax,[V_TIBLEN]
        jae .cset
        inc di                  ; step past the closing quote
.cset:  sub di,TIB
        mov [V_TOIN],di
        mov si,[V_SAVESI]
        jmp next
.interp:                        ; interpreting: print it now
.iloop: mov ax,di
        sub ax,TIB
        cmp ax,[V_TIBLEN]
        jae .idone
        mov al,[di]
        cmp al,'"'
        je .idone
        call emit_al
        inc di
        jmp .iloop
.idone: mov ax,di
        sub ax,TIB
        cmp ax,[V_TIBLEN]
        jae .iset
        inc di
.iset:  sub di,TIB
        mov [V_TOIN],di
        mov si,[V_SAVESI]
        jmp next

defcode ".(", W_DOTPAREN, 0x80
        mov [V_SAVESI],si
        mov di,TIB
        add di,[V_TOIN]
        cmp byte [di],' '
        jne .loop
        inc di
.loop:  mov ax,di
        sub ax,TIB
        cmp ax,[V_TIBLEN]
        jae .done
        mov al,[di]
        cmp al,')'
        je .done
        call emit_al
        inc di
        jmp .loop
.done:  mov ax,di
        sub ax,TIB
        cmp ax,[V_TIBLEN]
        jae .set
        inc di
.set:   sub di,TIB
        mov [V_TOIN],di
        mov si,[V_SAVESI]
        jmp next

; ================= F2: threaded glossary =================

defcolon "?DUP", W_QDUP
        dw W_DUP, W_QBRANCH, qd_L, W_DUP
qd_L:   dw W_EXIT

defcolon "2DUP", W_TWODUP
        dw W_OVER, W_OVER, W_EXIT

defcolon "2DROP", W_TWDROP
        dw W_DROP, W_DROP, W_EXIT

defcolon "2SWAP", W_TWSWAP
        dw W_ROT, W_TOR, W_ROT, W_FROMR, W_EXIT

defcolon "NOT", W_NOT
        dw W_ZEQUAL, W_EXIT

defcolon "0>", W_ZGREATER
        dw W_DOLIT, 0, W_SWAP, W_LESS, W_EXIT

defcolon "2+", W_TWOPLUS
        dw W_DOLIT, 2, W_PLUS, W_EXIT

defcolon "2-", W_TWOMINUS
        dw W_DOLIT, 2, W_MINUS, W_EXIT

defcolon "ABS", W_ABS
        dw W_DUP, W_ZLESS, W_QBRANCH, abs_L, W_NEGATE
abs_L:  dw W_EXIT

defcolon "MIN", W_MIN
        dw W_OVER, W_OVER, W_GREATER, W_QBRANCH, min_L, W_SWAP
min_L:  dw W_DROP, W_EXIT

defcolon "MAX", W_MAX
        dw W_OVER, W_OVER, W_LESS, W_QBRANCH, max_L, W_SWAP
max_L:  dw W_DROP, W_EXIT

defcolon "U*", W_USTAR
        dw W_UMSTAR, W_EXIT

defcolon "U/", W_USLASH
        dw W_UMMOD, W_SWAP, W_DROP, W_EXIT

defcolon "COUNT", W_COUNT
        dw W_DUP, W_ONEPLUS, W_SWAP, W_CFETCH, W_EXIT

defcolon "TYPE", W_TYPE
        dw W_OVER, W_PLUS, W_SWAP, W_DO, type_exit
type_body:
        dw W_I, W_CFETCH, W_EMIT, W_DOLIT, 1, W_PLOOP, type_body
type_exit:
        dw W_EXIT

defcolon "SPACES", W_SPACES
        dw W_DOLIT, 0, W_DO, spaces_exit
spaces_body:
        dw W_SPACE, W_DOLIT, 1, W_PLOOP, spaces_body
spaces_exit:
        dw W_EXIT

; ---- pictured numeric output ----
defcolon "HOLD", W_HOLD
        dw W_DOLIT, V_HLD, W_FETCH, W_ONEMINUS, W_DUP
        dw W_DOLIT, V_HLD, W_STORE, W_CSTORE, W_EXIT

defcolon "<#", W_LTDIG
        dw W_DOLIT, HOLDEND, W_DOLIT, V_HLD, W_STORE, W_EXIT

defcolon "#", W_HASH
        dw W_SWAP, W_TOR, W_DOLIT, 0, W_DOLIT, V_BASE, W_FETCH, W_UMMOD
        dw W_FROMR, W_ROT, W_DOLIT, V_BASE, W_FETCH, W_UMMOD, W_SWAP
        dw W_DOLIT, 9, W_OVER, W_LESS, W_QBRANCH, hash_L
        dw W_DOLIT, 7, W_PLUS
hash_L: dw W_DOLIT, 48, W_PLUS, W_HOLD, W_SWAP, W_EXIT

defcolon "#S", W_HASHS
has_L:  dw W_HASH, W_TWODUP, W_OR, W_ZEQUAL, W_QBRANCH, has_L, W_EXIT

defcolon "SIGN", W_SIGN
        dw W_ZLESS, W_QBRANCH, sign_L, W_DOLIT, 45, W_HOLD
sign_L: dw W_EXIT

defcolon "#>", W_GTDIG
        dw W_DROP, W_DROP, W_DOLIT, V_HLD, W_FETCH
        dw W_DOLIT, HOLDEND, W_OVER, W_MINUS, W_EXIT

defcolon "U.", W_UDOT
        dw W_DOLIT, 0, W_LTDIG, W_HASHS, W_GTDIG, W_TYPE, W_SPACE, W_EXIT

defcolon ".", W_DOT
        dw W_DUP, W_TOR, W_ABS, W_DOLIT, 0, W_LTDIG, W_HASHS
        dw W_FROMR, W_SIGN, W_GTDIG, W_TYPE, W_SPACE, W_EXIT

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
        mov cx,2
        call dp_room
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
        mov cx,2
        call dp_room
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

defcode "'", W_TICK, 0x80       ; immediate + state-smart: at compile
                                ; time it compiles DOLIT + the CFA
        mov [V_SAVESI],si
        call parse_word
        call find_word
        test bx,bx
        jnz tramp7
        jmp err_abort
tramp7:
        cmp word [V_STATE],0
        je .pushit
        mov ax,W_DOLIT          ; compiling: compile DOLIT + CFA
        call compile_cell
        mov ax,bx
        call compile_cell
        mov si,[V_SAVESI]
        jmp next
.pushit:
        push bx
        mov si,[V_SAVESI]
        jmp next

defcode "DO", W_DOW, 0x80
        mov cx,4
        call dp_room
        push word [V_LEAVE]     ; saved LEAVE chain head (deepest)
        mov ax,W_DO
        call compile_cell
        push word [V_DP]        ; placeholder cell
        mov ax,0
        call compile_cell
        push word [V_DP]        ; body start (TOS)
        mov word [V_LEAVE],0
        jmp next

defcode "LOOP", W_LOOPW, 0x80
        mov ax,W_DOLIT
        call compile_cell
        mov ax,1
        call compile_cell
        jmp loop_finish

defcode "+LOOP", W_PLOOPW, 0x80
        jmp loop_finish

loop_finish:                    ; ( savedhead ph body -- )
        pop bx                  ; body start
        pop dx                  ; placeholder cell
        pop ax                  ; saved LEAVE chain head
        mov [leave_save],ax
        mov ax,W_PLOOP
        call compile_cell
        mov ax,bx
        call compile_cell       ; loop-back target = body start
        mov ax,[V_DP]           ; exit address
        mov di,dx
        mov [di],ax             ; patch DO's skip cell
        mov bx,[V_LEAVE]        ; patch every LEAVE in this loop
.chain: test bx,bx
        jz .rest
        mov di,bx
        mov bx,[bx]
        mov [di],ax
        jmp .chain
.rest:  mov ax,[leave_save]
        mov [V_LEAVE],ax
        jmp next

leave_save: dw 0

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
        push cx                 ; preserve flags in CL
        push ax
        mov cl,[WORDBUF]
        xor ch,ch
        add cx,5                ; link + len + name + CFA cell
        call dp_room
        pop ax
        pop cx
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
        mov word [V_LEAVE],0
.line:  mov si,okstr
        call puts
        call read_line
        jmp interp_line         ; not a call: the data stack is the
                                ; machine stack, so a return address
                                ; there would be user data's neighbour

abort_to_quit:
        mov sp,SP0
        cmp word [V_SRC],0
        je .srcok
        call print_tape_line    ; error on tape: report its line
        mov word [V_SRC],0
.srcok: jmp quit_loop

err_full:
        mov si,fullq
        call puts
        jmp abort_to_quit
fullq:  db "?FULL",13,10,0

err_stack:
        mov si,stackq
        call puts
        jmp abort_to_quit
stackq: db "?STACK",13,10,0

; dp_room: CX = bytes about to be added at DP. Errors ?FULL (no
; return) if they would pass the dictionary limit. Clobbers AX.
dp_room:
        mov ax,[V_DP]
        add ax,cx
        cmp ax,0xC000
        ja err_full
        ret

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
        jne .notdone
        jmp interp_done
.notdone:
        call find_word
        test bx,bx
        jnz interp_found
        call parse_number
        jc tramp8
        jmp err_abort
tramp8:
        cmp word [V_STATE],0
        je interp_pushnum
        push ax
        mov cx,4
        call dp_room
        pop ax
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
        mov cx,2
        call dp_room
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
        ; line-end balance check: SP must not be above SP0 (a word
        ; popped more than the stack held), must not be absurdly
        ; deep (overflow), and the return stack must be back at
        ; RP0 (no leaked >R or loop frames). Leftover values are
        ; legitimate and persist to the next line.
        cmp sp,SP0
        ja .bad
        cmp sp,SP0-1024
        jb .bad
        cmp bp,RP0
        jne .bad
        cmp word [V_SRC],0
        jne load_next_line      ; F3: tape source, fetch next line
        jmp quit_loop.line
.bad:   jmp err_stack

; ================= tape LOAD (F3) =================
; load_next_line is jumped to (never called) from W_LOAD, and from
; interp_done while V_SRC=1. tape_read_line returns before any
; interpreting starts, so no return address ever sits on the data
; stack while Forth runs (the F2 quit_loop rule).
load_next_line:
        call tape_read_line
        test ax,ax
        jnz load_eof
        jmp interp_line
load_eof:
        mov word [V_SRC],0
        jmp quit_loop.line

; tape_read_line: fill TIB with one line from PTR. A line ends at CR,
; LF, CRLF, or the end-of-tape status bit (EOF is never a data byte);
; a final unterminated line is still delivered. Tabs become spaces
; and a-z uppercases, matching the console reader. Increments
; V_TLINE per line delivered. Returns AX=0 with a line ready, AX=1
; at end of tape with no line. Clobbers BX,CX,DI.
tape_read_line:
        mov di,TIB
        xor bx,bx
.trl:   in al,0x10
        test al,0x04            ; end of tape?
        jnz .eof
        test al,0x01            ; byte available?
        jz .trl
        in al,0x11
        test byte [V_TFLAGS],1  ; swallow the LF of a CRLF pair
        jz .char
        and byte [V_TFLAGS],0xFE
        cmp al,10
        je .trl
.char:  cmp al,13
        je .cr
        cmp al,10
        je .fin
        cmp al,9
        jne .up
        mov al,32
.up:    cmp al,97
        jb .store
        cmp al,122
        ja .store
        sub al,32
.store: cmp bx,127
        jae .trl                ; overlong line: discard to its end
        mov [di],al
        inc di
        inc bx
        jmp .trl
.cr:    or byte [V_TFLAGS],1
.fin:   mov byte [di],0
        mov [V_TIBLEN],bx
        mov word [V_TOIN],0
        inc word [V_TLINE]
        xor ax,ax
        ret
.eof:   test bx,bx
        jnz .fin                ; deliver the partial last line
        mov ax,1
        ret

; print_tape_line: print TAPE LINE + V_TLINE in decimal + CRLF.
; Called from abort_to_quit with SP already reset.
print_tape_line:
        mov si,tapelinestr
        call puts
        mov ax,[V_TLINE]
        xor cx,cx
        mov bx,10
.div:   xor dx,dx
        div bx
        push dx
        inc cx
        test ax,ax
        jnz .div
.out:   pop ax
        add al,48
        call emit_al
        dec cx
        jnz .out
        mov al,13
        call emit_al
        mov al,10
        call emit_al
        ret
tapelinestr: db "TAPE LINE ",0

exec_cell:
        dw 0
        dw W_EXITINT

zero_word: dw 0

LATEST0 equ LINK

        align 2
kernel_end:

