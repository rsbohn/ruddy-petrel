; Ruddy Petrel FOCAL/86 V0.1
; Prompt, SET, TYPE, and integer expressions (+ - * /, parentheses).
; Values are 16-bit signed integers and are displayed with four decimal places.
        bits 16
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

; SET X=expression
 do_set:
        mov si,buffer+4
        call skip_spaces
        mov al,[es:si]
        cmp al,'A'
        jb set_error
        cmp al,'Z'
        ja set_error
        sub al,'A'
        xor ah,ah
        shl ax,1
        mov bx,ax
        inc si
        call skip_spaces
        cmp byte [es:si],'='
        jne set_error
        inc si
        push bx
        call parse_expr
        pop bx
        mov [es:vars+bx],ax
        mov si,ok_msg
        call puts
        ret
set_error:
        mov si,err_msg
        call puts
        ret

; TYPE expression[,expression...][,!]
 do_type:
        mov si,buffer+5
 type_next:
        call skip_spaces
        cmp byte [es:si],0
        je type_done
        call parse_expr
        call print_number
        call skip_spaces
        cmp byte [es:si],','
        jne type_done
        inc si
        cmp byte [es:si],'!'
        je type_newline
        mov al,' '
        call putc
        jmp type_next
 type_newline:
        inc si
        mov si,crlf
        call puts
        ret
 type_done:
        mov si,crlf
        call puts
        ret

; Recursive descent parser. Returns signed integer in AX, advances SI.
parse_expr:
        call parse_term
expr_loop:
        push ax
        call skip_spaces
        cmp byte [es:si],'+'
        je expr_add
        cmp byte [es:si],'-'
        je expr_sub
        pop ax
        ret
expr_add:
        inc si
        call parse_term
        pop bx
        add ax,bx
        jmp expr_loop
expr_sub:
        inc si
        call parse_term
        pop bx
        xchg ax,bx
        sub ax,bx
        jmp expr_loop

parse_term:
        call parse_factor
term_loop:
        push ax
        call skip_spaces
        cmp byte [es:si],'*'
        je term_mul
        cmp byte [es:si],'/'
        je term_div
        pop ax
        ret
term_mul:
        inc si
        call parse_factor
        pop bx
        imul bx
        mov cx,ax
        mov ax,dx
        shl ax,8
        shr cx,8
        or ax,cx
        jmp term_loop
term_div:
        inc si
        call parse_factor
        cmp ax,0
        jne term_divide
        pop bx
        mov si,divzero_msg
        call puts
        xor ax,ax
        ret
term_divide:
        mov cx,ax
        pop bx
        mov ax,bx
        cwd
        mov bx,cx
        shl ax,1
        rcl dx,1
        shl ax,1
        rcl dx,1
        shl ax,1
        rcl dx,1
        shl ax,1
        rcl dx,1
        shl ax,1
        rcl dx,1
        shl ax,1
        rcl dx,1
        shl ax,1
        rcl dx,1
        shl ax,1
        rcl dx,1
        idiv bx
        jmp term_loop

parse_factor:
        call skip_spaces
        mov al,[es:si]
        cmp al,'('
        je factor_paren
        cmp al,'-'
        je factor_neg
        cmp al,'0'
        jb factor_variable
        cmp al,'9'
        ja factor_variable
        xor dx,dx
number_loop:
        mov al,[es:si]
        cmp al,'0'
        jb number_done
        cmp al,'9'
        ja number_done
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
        jmp number_loop
number_done:
        mov ax,dx
        shl ax,8
        ret
factor_variable:
        cmp al,'A'
        jb factor_zero
        cmp al,'Z'
        ja factor_zero
        sub al,'A'
        xor ah,ah
        shl ax,1
        mov bx,ax
        mov ax,[es:vars+bx]
        inc si
        ret
factor_zero:
        xor ax,ax
        ret
factor_paren:
        inc si
        call parse_expr
        call skip_spaces
        cmp byte [es:si],')'
        jne factor_done
        inc si
factor_done:
        ret
factor_neg:
        inc si
        call parse_factor
        neg ax
        ret

skip_spaces:
        cmp byte [es:si],' '
        jne skip_done
        inc si
        jmp skip_spaces
skip_done:
        ret

; Print signed Q8.8 AX as decimal with four fractional digits.
print_number:
        cmp ax,0
        jns print_fixed_positive
        push ax
        mov al,'-'
        call putc
        pop ax
        neg ax
print_fixed_positive:
        mov bx,ax
        and bx,0x00FF
        mov cx,8
print_shift:
        shr ax,1
        loop print_shift
        push bx
        call print_integer
        pop bx
        mov al,'.'
        call putc
        mov ax,bx
        mov dx,10000
        mul dx
        mov bx,256
        div bx
        mov bx,1000
        xor dx,dx
        div bx
        add al,'0'
        call putc
        mov ax,dx
        mov bx,100
        xor dx,dx
        div bx
        add al,'0'
        call putc
        mov ax,dx
        mov bx,10
        xor dx,dx
        div bx
        add al,'0'
        call putc
        add dl,'0'
        mov al,dl
        call putc
        ret

; Store or replace a numbered line. Records are fixed-size for V0.2:
; word line number, byte length, then 63 bytes of statement text.
store_line:
        mov si,buffer
        call parse_line_number
        mov [es:line_temp],ax
        call skip_spaces
        cmp byte [es:si],0
        je store_done
        mov di,program
        mov cx,64
store_scan:
        mov ax,[es:di]
        cmp ax,[es:line_temp]
        je store_here
        cmp ax,0
        je store_here
        add di,68
        loop store_scan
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
        mov si,crlf
        call puts
store_done:
        ret

parse_line_number:
        xor ax,ax
line_digits:
        mov dl,[es:si]
        cmp dl,'0'
        jb line_done
        cmp dl,'9'
        ja line_done
        sub dl,'0'
        xor dh,dh
        push dx
        mov bx,10
        mul bx
        pop dx
        add ax,dx
        inc si
        jmp line_digits
line_done:
        ret

; Execute all stored lines in increasing line-number order.
run_program:
        mov byte [es:program_abort],0
        mov byte [es:call_depth],0
        mov word [es:current_line],0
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
        ret

find_next:
        mov word [es:best_addr],0
        mov word [es:best_line],0xFFFF
        mov di,program
        mov cx,64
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
        add di,68
        loop find_loop
        ret

execute_buffer:
        cmp byte [es:buffer],'S'
        jne execute_type
        cmp byte [es:buffer+1],'E'
        jne execute_error
        cmp byte [es:buffer+2],'T'
        jne execute_error
        call do_set
        ret
execute_type:
        cmp byte [es:buffer],'T'
        jne execute_ask
        cmp byte [es:buffer+1],'Y'
        jne execute_error
        cmp byte [es:buffer+2],'P'
        jne execute_error
        call do_type
        ret
execute_ask:
        cmp byte [es:buffer],'A'
        jne execute_if
        cmp byte [es:buffer+1],'S'
        jne execute_error
        cmp byte [es:buffer+2],'K'
        jne execute_error
        call do_ask
        ret
execute_if:
        cmp byte [es:buffer],'I'
        jne execute_go
        cmp byte [es:buffer+1],'F'
        jne execute_error
        call do_if
        ret
execute_go:
        cmp byte [es:buffer],'G'
        jne execute_do
        cmp byte [es:buffer+1],'O'
        jne execute_error
        cmp byte [es:buffer+2],0
        je execute_run
        call do_goto
        ret
execute_run:
        call run_program
        ret
execute_do:
        cmp byte [es:buffer],'D'
        jne execute_return
        cmp byte [es:buffer+1],'O'
        jne execute_error
        call do_do
        ret
execute_return:
        cmp byte [es:buffer],'R'
        jne execute_quit
        cmp byte [es:buffer+1],'E'
        jne execute_error
        call do_return
        ret
execute_quit:
        cmp byte [es:buffer],'Q'
        jne execute_for
        cmp byte [es:buffer+1],'U'
        jne execute_error
        call do_quit
        ret
execute_for:
        cmp byte [es:buffer],'F'
        jne execute_write
        cmp byte [es:buffer+1],'O'
        jne execute_error
        call do_for
        ret
execute_write:
        cmp byte [es:buffer],'W'
        jne execute_erase
        cmp byte [es:buffer+1],'R'
        jne execute_error
        call write_program
        ret
execute_erase:
        cmp byte [es:buffer],'E'
        jne execute_error
        cmp byte [es:buffer+1],'R'
        jne execute_error
        call erase_program
        ret
execute_error:
        mov si,err_msg
        call puts
        ret

do_ask:
        mov si,buffer+3
        call skip_spaces
        mov al,[es:si]
        sub al,'A'
        xor ah,ah
        shl ax,1
        mov [es:ask_var],ax
        mov si,ask_prompt
        call puts
        call readline
        mov si,buffer
        call parse_expr
        mov bx,[es:ask_var]
        mov [es:vars+bx],ax
        ret

do_goto:
        mov si,buffer+2
        call parse_line_number
        dec ax
        mov [es:current_line],ax
        ret

do_do:
        mov si,buffer+2
        call parse_line_number
        mov bl,[es:call_depth]
        xor bh,bh
        shl bx,1
        cmp bl,8
        jae do_error
        mov ax,[es:current_line]
        mov [es:call_stack+bx],ax
        inc byte [es:call_depth]
        dec ax
        mov [es:current_line],ax
        ret
do_error:
        mov si,err_msg
        call puts
        ret

do_return:
        cmp byte [es:call_depth],0
        je do_error
        dec byte [es:call_depth]
        mov bl,[es:call_depth]
        xor bh,bh
        shl bx,1
        mov ax,[es:call_stack+bx]
        mov [es:current_line],ax
        ret

do_quit:
        mov byte [es:program_abort],1
        ret

do_if:
        mov si,buffer+2
        call parse_expr
        call skip_spaces
        cmp ax,0
        je do_if_done
        cmp byte [es:si],','
        jne do_if_done
        inc si
        mov di,buffer
if_copy:
        mov al,[es:si]
        mov [es:di],al
        inc si
        inc di
        cmp al,0
        jne if_copy
        call execute_buffer
do_if_done:
        ret

; FOR A=start,increment,limit statement
; Execute the remainder of the command once per loop value.
do_for:
        mov si,buffer+3
        call skip_spaces
        mov al,[es:si]
        cmp al,'A'
        jb do_error
        cmp al,'Z'
        ja do_error
        sub al,'A'
        xor ah,ah
        shl ax,1
        mov [es:for_var],ax
        mov bx,ax
        inc si
        call skip_spaces
        cmp byte [es:si],'='
        jne do_error
        inc si
        call parse_expr
        mov bx,[es:for_var]
        mov [es:vars+bx],ax
        call skip_spaces
        cmp byte [es:si],','
        jne do_error
        inc si
        call parse_expr
        mov [es:for_inc],ax
        call skip_spaces
        cmp byte [es:si],','
        je for_three_args
        ; Two-argument form: FOR A=start,limit (increment defaults to 1).
        mov ax,[es:for_inc]
        mov [es:for_limit],ax
        mov word [es:for_inc],256
        jmp for_args_done
for_three_args:
        inc si
        call parse_expr
        mov [es:for_limit],ax
for_args_done:
        call skip_spaces
        cmp byte [es:si],0
        je for_done
        mov di,for_body
for_copy:
        mov al,[es:si]
        mov [es:di],al
        inc si
        inc di
        cmp al,0
        jne for_copy
for_loop:
        mov si,for_body
        mov di,buffer
for_load:
        mov al,[es:si]
        mov [es:di],al
        inc si
        inc di
        cmp al,0
        jne for_load
        call execute_buffer
        cmp byte [es:program_abort],0
        jne for_done
        mov bx,[es:for_var]
        mov ax,[es:vars+bx]
        add ax,[es:for_inc]
        mov [es:vars+bx],ax
        cmp word [es:for_inc],0
        je for_done
        jg for_positive
        cmp ax,[es:for_limit]
        jge for_loop
        jmp for_done
for_positive:
        cmp ax,[es:for_limit]
        jle for_loop
for_done:
        ret

write_program:
        mov word [es:current_line],0
write_next:
        call find_next
        cmp word [es:best_addr],0
        je write_done
        mov ax,[es:best_line]
        call print_integer
        mov al,' '
        call putc
        mov di,[es:best_addr]
        mov si,di
        add si,3
        xor cx,cx
        mov cl,[es:si-1]
write_chars:
        jcxz write_line_done
        mov al,[es:si]
        call putc
        inc si
        loop write_chars
write_line_done:
        mov si,crlf
        call puts
        mov ax,[es:best_line]
        mov [es:current_line],ax
        jmp write_next
write_done:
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

erase_program:
        mov di,program
        xor ax,ax
        mov cx,1088
        rep stosw
        mov si,crlf
        call puts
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

banner:   db 'FOCAL/86 V0.1',0x0D,0x0A,0
prompt:   db '* ',0
crlf:     db 0x0D,0x0A,0
fraction: db '.0000',0
ask_prompt: db '? ',0
ok_msg:   db 0x0D,0x0A,0
err_msg:  db '?',0x0D,0x0A,0
divzero_msg: db '?DIV0',0x0D,0x0A,0

; RAM addresses (DS is ROM; ES is zero/RAM).
buffer       equ 0x0200
vars         equ 0x0300
program      equ 0x1000
line_temp    equ 0x1B00
current_line equ 0x1B02
best_line    equ 0x1B04
best_addr    equ 0x1B06
ask_var      equ 0x1B08
program_abort equ 0x1B0A
call_depth   equ 0x1B0B
call_stack   equ 0x1B0C
for_var      equ 0x1B1C
for_inc      equ 0x1B1E
for_limit    equ 0x1B20
for_body     equ 0x1B30

times 0xFFF0-($-$$) db 0xFF
        db 0xEA
        dw 0x0000
        dw 0xF000
times 0x10000-($-$$) db 0xFF
