; Ruddy Petrel FORTH/86 ROM V0.1
; Bootstrap only: copy the kernel image (forth_kernel.asm, incbin'ed
; below) from ROM to RAM segment 0000 and far-jump to it. The kernel
; never returns to ROM. See docs/forth.md.
        bits 16
        org 0

boot:
        cli
        xor ax,ax
        mov es,ax               ; destination segment 0000
        mov ax,0xF000
        mov ds,ax               ; source segment = ROM
        mov si,kernel_image
        xor di,di
        mov cx,kernel_len
        rep movsb
        db 0xEA                 ; far jump 0000:0000 (kernel cold entry)
        dw 0x0000
        dw 0x0000

kernel_image:
        incbin "forth_kernel.bin"
kernel_image_end:

kernel_len equ kernel_image_end - kernel_image

        times 0xFFF0-($-$$) db 0xFF
        db 0xEA                 ; reset vector: far jump F000:0000
        dw 0x0000
        dw 0xF000
        times 0x10000-($-$$) db 0xFF
