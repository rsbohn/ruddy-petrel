; Ruddy Petrel diagnostic ROM — NASM, 8086 instructions only.
; Built as a flat 64 KiB ROM image loaded at F0000-FFFFF.
; Reset vector at physical FFFF0 (offset FFF0 in this image) far-jumps
; to `start`.
;
; Behaviour (docs/hardware.md acceptance tests):
;   1. Print banner on the console.
;   2. Echo console input back until CR or LF ("ECHO: " phase).
;   3. Copy PTR to PTP byte-for-byte until PTR EOF, then print DONE.
;      Bytes are moved as raw bytes: 00h and FFh copy like any other;
;      EOF is the PTR status bit 2, never a data value.
;   4. HLT. The operator regains control; registers/memory/tape
;      positions are whatever the run left behind.
;
; Ports: console status 00h, console data 01h,
;        PTR status 10h, PTR data 11h, PTP status 18h, PTP data 19h.

        bits 16
        org 0

start:
        cli
        mov ax, 0xF000
        mov ds, ax              ; strings live in ROM at F000:xxxx
        xor ax, ax
        mov es, ax
        mov ss, ax
        mov sp, 0xFFFE          ; stack at top of first 64 KiB of RAM

        mov si, banner
        call puts

        ; --- echo phase: echo until CR or LF ---
        mov si, echo_prompt
        call puts
echo_loop:
        call getc               ; -> AL
        cmp al, 0x0D
        je echo_done
        cmp al, 0x0A
        je echo_done
        call putc
        jmp echo_loop
echo_done:
        mov si, crlf
        call puts

        ; --- copy phase: PTR -> PTP until EOF ---
        mov si, copy_msg
        call puts
copy_loop:
        in al, 0x10             ; PTR status
        test al, 0x04           ; EOF?
        jnz copy_done
        test al, 0x01           ; character available?
        jz copy_loop
        in al, 0x11             ; PTR data (consumes one byte)
        mov bl, al
ptp_wait:
        in al, 0x18             ; PTP status
        test al, 0x02           ; mounted?
        jz ptp_write            ; no: write anyway — the device discards
                                ; it and sets its error bit, per spec
        test al, 0x01           ; ready?
        jz ptp_wait
ptp_write:
        mov al, bl
        out 0x19, al            ; PTP data
        jmp copy_loop
copy_done:
        mov si, done_msg
        call puts
        hlt

; getc: wait for a console character, return it in AL.
getc:
        in al, 0x00
        test al, 0x01
        jz getc
        in al, 0x01
        ret

; putc: write AL to the console, waiting until output is ready.
putc:
        push ax
putc_wait:
        in al, 0x00
        test al, 0x02
        jz putc_wait
        pop ax
        out 0x01, al
        ret

; puts: print the NUL-terminated string at DS:SI.
puts:
        lodsb
        test al, al
        jz puts_done
        call putc
        jmp puts
puts_done:
        ret

banner:      db "RUDDY PETREL DIAG V0.1", 0x0D, 0x0A, 0
echo_prompt: db "ECHO: ", 0
crlf:        db 0x0D, 0x0A, 0
copy_msg:    db "COPY", 0x0D, 0x0A, 0
done_msg:    db "DONE", 0x0D, 0x0A, 0

        ; Pad to the reset vector at offset FFF0h.
        times 0xFFF0-($-$$) db 0xFF
reset_vector:
        db 0xEA                 ; JMP far ptr16:16
        dw 0x0000               ;   IP = 0000
        dw 0xF000               ;   CS = F000 (code is at F000:0000)

        times 0x10000-($-$$) db 0xFF
