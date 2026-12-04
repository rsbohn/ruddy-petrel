# FOCAL/86 software floating point

M5.1 defines the value representation used by the ROM evaluator. Values are stored as a normalized signed 32-bit binary floating-point pair:

```text
+--------+------------------------+
| exponent | signed 24-bit mantissa |
| 8 bits   | 24 bits                |
+--------+------------------------+
```

The numerical value is:

```text
mantissa * 2^exponent
```

The mantissa is two's-complement and is normalized so that its top two bits differ. Zero is represented by both fields being zero. The exponent is signed two's-complement. Exponent overflow and underflow are fatal FOCAL runtime errors: the ROM prints an error message and stops execution rather than wrapping or silently clamping.

## RAM layout

Variables occupy two consecutive words in the existing variable table. The low word contains the low 16 mantissa bits; the high word contains the mantissa high byte and the signed exponent byte. The 26 variables therefore use 104 bytes instead of the current 52 bytes.

Temporary values use a small fixed stack in RAM. Parser routines must preserve the value stack while scanning operators and must never use the host stack as floating-point storage.

## Required invariants

- Normalize after every arithmetic operation.
- Round toward nearest when reducing a product or quotient.
- Preserve signed zero as ordinary zero.
- Detect exponent overflow and underflow.
- Detect division by zero before entering the software division routine.
- Keep line numbers and loop counters as separate integer values.

## Status

The documented format is authoritative. The existing Q8.8 ROM experiment is being replaced and must not be treated as the M5.2 implementation.

## Conversion and display

Integer literals are converted exactly when representable. Decimal literals are deferred to M5.3. `TYPE` converts the value to a signed decimal string with four digits after the decimal point, rounding rather than truncating, unless compatibility testing establishes a different FOCAL convention.

The first implementation target is arithmetic and formatting. Functions will be added only after the representation passes the arithmetic compatibility tests.
