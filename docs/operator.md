# Operator interface — V0.1

The emulator starts at a `ruddy>` prompt. Proposed invocation:

```sh
ruddy --rom focal.rom --tapes ./tapes
```

Ctrl-E stops guest execution and enters the operator console, following SIMH convention. It is intercepted by the host and not delivered to the guest. CONTINUE resumes without resetting registers, memory or devices. The host terminal should be restored on exit.

## Commands

Commands and device names are case-insensitive; filenames preserve case.

| Command | Action |
|---|---|
| ATTACH PTR filename | Mount an existing file read-only, at position zero |
| ATTACH PTP filename | Create and mount a new output file |
| DETACH PTR | Close and remove reader tape |
| DETACH PTP | Flush, close and remove punch tape |
| REWIND PTR | Return reader to byte zero |
| SHOW PTR | Report mounted file, byte position, EOF and errors |
| SHOW PTP | Report mounted file, byte position and errors |
| SHOW TAPES | List available files in the tape directory |
| RESET | Reset CPU; remain stopped |
| BOOT | Cold start firmware and run |
| CONTINUE | Resume execution |
| HELP | List commands |
| QUIT | Flush/close devices and exit |

Proposed distinction: RESET preserves RAM; BOOT clears RAM and resets CPU. Neither operation rewinds or ejects tapes. Mounting never starts a transfer. Attaching to an already mounted device is rejected until detached. Existing output files are never overwritten by default.

## Tape directory

All tape filenames are relative to the configured directory. Reject absolute paths, traversal, and symlink escapes. For V0.1, accept simple filenames only. Guest software sees bytes and device status, never host paths. Report host I/O errors rather than silently losing data. Flush punched data on detach and exit.

## Example session

Illustrative, not captured from a working emulator:

```text
Ruddy Petrel Simulator V0.1
ruddy> attach ptr primes.foc
ruddy> boot
FOCAL/86 V0.1
*
[Ctrl-E]
Simulation stopped
ruddy> show ptr
PTR: primes.foc, position 0, read only
ruddy> attach ptp output.foc
ruddy> continue
*
```

Future debugging commands: EXAMINE, DEPOSIT, STEP, BREAK. Optional tape speed throttling is deferred.
