# Hardware specification — V0.1

Status: proposed design; detailed device bits below are provisional.

## Processor and memory

Intel 8086, 20-bit physical addressing, no 8087 required. Nominal 5 MHz; cycle-accurate timing is not required initially.

| Physical range (hex) | Purpose |
|---|---|
| 00000–1FFFF | 128 KiB RAM |
| 20000–EFFFF | Unmapped |
| F0000–FFFFF | 64 KiB ROM |

The reset vector is physical FFFF0 (CS:IP = FFFF:0000). Place a far jump to firmware initialization there. ROM is read-only. Firmware initializes segments, stack and any interrupt vectors it uses. No PC BIOS, DOS, video, DMA or disk controller is required.

## Devices

The console keyboard, printer, paper tape reader (PTR) and punch (PTP) are independently accessible through polled byte-wide I/O. The host terminal supplies keyboard and printer. PTR and PTP access files mounted by the operator, not named by guest software.

### Proposed port map

| Port (hex) | Direction | Function |
|---|---|---|
| 00 | IN | Console status |
| 01 | IN/OUT | Console character |
| 10 | IN | PTR status |
| 11 | IN | PTR character |
| 12 | OUT | PTR control (reserved initially) |
| 18 | IN | PTP status |
| 19 | OUT | PTP character |
| 1A | OUT | PTP control (reserved initially) |

Provisional status bits (1 = asserted):

| Bit | Console | PTR | PTP |
|---|---|---|---|
| 0 | Input available | Character available | Ready |
| 1 | Output ready | Mounted | Mounted |
| 2 | Reserved | End of tape | Reserved |
| 7 | Error | Error | Error |

Other bits read zero. Reading status never consumes input. Reading PTR data when available consumes exactly one byte. A read with no available byte returns zero without advancing; software must check status. EOF is distinct from a zero byte. Writing PTP data when ready appends one byte; a write when not ready is discarded and sets error. Detach/attach clears tape errors; rewind clears reader EOF and error on success. Reserved control writes have no effect in V0.1.

Tape transfers are instantaneous initially; optional rate limiting is a later enhancement. Files are treated as byte streams without newline conversion, allowing exact copies of ASCII text files. No guest filesystem is exposed.

## Acceptance tests

- Reset executes firmware from ROM.
- Console echoes input and prints a banner.
- PTR reports availability, returns bytes in order, and reports EOF (including empty files).
- PTP writes bytes in order and reports unavailable media.
- Copy a mounted input tape to a fresh output tape; compare files byte for byte.
- Ctrl-E and CONTINUE preserve CPU, memory and tape position.
