diag.rom: diag.asm
	nasm -f bin -o diag.rom diag.asm
	@test $$(stat -c%s diag.rom) -eq 65536 || (echo "diag.rom must be exactly 65536 bytes" && false)

tape-diag.rom: tape-diag.asm
	nasm -f bin -o tape-diag.rom tape-diag.asm
	@test $$(stat -c%s tape-diag.rom) -eq 65536 || (echo "tape-diag.rom must be exactly 65536 bytes" && false)

focal.rom: focal.asm
	nasm -f bin -o focal.rom focal.asm
	@test $$(stat -c%s focal.rom) -eq 65536 || (echo "focal.rom must be exactly 65536 bytes" && false)

forth_kernel.bin: forth_kernel.asm
	nasm -f bin -o forth_kernel.bin forth_kernel.asm
	python3 ../scripts/patch_build_id.py forth_kernel.bin

forth.rom: forth.asm forth_kernel.bin
	nasm -f bin -o forth.rom forth.asm
	@test $$(stat -c%s forth.rom) -eq 65536 || (echo "forth.rom must be exactly 65536 bytes" && false)

all: diag.rom tape-diag.rom focal.rom forth.rom

clean:
	rm -f diag.rom focal.rom forth.rom forth_kernel.bin

.PHONY: all clean
