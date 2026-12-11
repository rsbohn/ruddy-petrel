; YU56 magnetic tape diagnostic ROM.
; Commands (one per line):
;   P hh     set the byte pattern (hex)
;   S hhhh   seek block number (hex)
;   R        read and print one 128-byte block as hex
;   W        write one block filled with the pattern
;   Q        halt
;
; YU56 ports: 20 status, 21 command, 22 data, 23/24 block position low/high.
; Commands: 1 rewind, 2 seek, 3 read, 4 write.

        bits 16
        org 0

start:
        cli
        mov ax, 0xF000
        mov ds, ax
        xor ax, ax
        mov es, ax
        mov ss, ax
        mov sp, 0xFFFE
        push ds
        xor ax, ax
        mov ds, ax
        mov byte [pattern], 0xA5
        pop ds
        mov si, banner
        call puts

main:
        mov si, prompt
        call puts
        call getline
        mov al, [es:0x100]
        and al, 0xDF
        cmp al, 'P'
        je cmd_pattern
        cmp al, 'S'
        je cmd_seek
        cmp al, 'R'
        je cmd_read
        cmp al, 'W'
        je cmd_write
        cmp al, 'Q'
        je done
        mov si, help
        call puts
        jmp main

cmd_pattern:
        mov si, 0x101
        call parse_hex
        mov dl, al
        push ds
        xor ax, ax
        mov ds, ax
        mov [pattern], dl
        pop ds
        mov si, okmsg
        call puts
        jmp main

cmd_seek:
        ; Accept both "S hhhh" and "SEEK hhhh".
        mov si, 0x101
        mov al, [es:0x101]
        and al, 0xDF
        cmp al, 'E'
        jne .parse
        mov si, 0x105
.parse:
        call parse_hex
        mov dl, ah
        out 0x23, al
        mov al, dl
        out 0x24, al
        mov al, 2
        out 0x21, al
        call check_error
        jmp main

cmd_read:
        mov al, 3
        out 0x21, al
        mov cx, 128
read_loop:
        in al, 0x22
        call print_hex
        mov al, ' '
        call putc
        loop read_loop
        mov si, crlf
        call puts
        call check_error
        jmp main

cmd_write:
        mov al, 4
        out 0x21, al
        mov cx, 128
        push ds
        xor ax, ax
        mov ds, ax
        mov al, [pattern]
        pop ds
write_loop:
        out 0x22, al
        loop write_loop
        mov si, okmsg
        call puts
        call check_error
        jmp main

done:
        hlt

; getline: read console input into ES:0100, NUL terminate at CR/LF.
; The first 255 bytes are retained.
getline:
        mov di, 0x100
.line:
        call getc
        cmp al, 0x0D
        je .finish
        cmp al, 0x0A
        je .finish
        stosb
        call putc
        jmp .line
.finish:
        xor al, al
        stosb
        mov si, crlf
        call puts
        ret

; parse_hex: ES:SI points at hex digits; returns AX, stops at the
; first non-hex character. Leading spaces are skipped.
parse_hex:
        xor ax, ax
.skip:
        cmp byte [es:si], ' '
        jne .next
        inc si
        jmp .skip
.next:
        mov dl, [es:si]
        inc si
        cmp dl, '0'
        jb .done
        cmp dl, '9'
        ja .letter
        sub dl, '0'
        jmp .add
.letter:
        and dl, 0xDF
        cmp dl, 'A'
        jb .done
        cmp dl, 'F'
        ja .done
        sub dl, 'A'-10
.add:
        push cx
        mov cl, 4
        shl ax, cl
        pop cx
        xor dh, dh
        add ax, dx
        jmp .next
.done:  ret

check_error:
        in al, 0x20
        test al, 0x80
        jz .ok
        mov si, errmsg
        call puts
.ok:    ret

print_hex:
        push ax
        push cx
        mov ah, al
        mov cl, 4
        shr al, cl
        call hex_digit
        mov al, ah
        and al, 0x0F
        call hex_digit
        pop cx
        pop ax
        ret
hex_digit:
        and al, 0x0F
        cmp al, 10
        jb .number
        add al, 'A'-10
        jmp putc
.number:
        add al, '0'
        jmp putc

getc:
        in al, 0x00
        test al, 1
        jz getc
        in al, 0x01
        ret
putc:
        push ax
.wait:  in al, 0x00
        test al, 2
        jz .wait
        pop ax
        out 0x01, al
        ret
puts:
        lodsb
        test al, al
        jz .done
        call putc
        jmp puts
.done:  ret

pattern equ 0x200
banner:  db "YU56 TAPE DIAG", 0x0D, 0x0A, 0
prompt:  db "> ", 0
help:    db "P hh | S hhhh | R | W | Q", 0x0D, 0x0A, 0
okmsg:   db "OK", 0x0D, 0x0A, 0
errmsg:  db "ERROR", 0x0D, 0x0A, 0
crlf:    db 0x0D, 0x0A, 0

        times 0xFFF0-($-$$) db 0xFF
        db 0xEA
        dw 0x0000
        dw 0xF000
        times 0x10000-($-$$) db 0xFF
