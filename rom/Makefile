diag.rom: diag.asm
	nasm -f bin -o diag.rom diag.asm
	@test $$(stat -c%s diag.rom) -eq 65536 || (echo "diag.rom must be exactly 65536 bytes" && false)

focal.rom: focal.asm
	nasm -f bin -o focal.rom focal.asm
	@test $$(stat -c%s focal.rom) -eq 65536 || (echo "focal.rom must be exactly 65536 bytes" && false)

all: diag.rom focal.rom

clean:
	rm -f diag.rom focal.rom

.PHONY: all clean
