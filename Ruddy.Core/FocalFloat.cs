namespace Ruddy;

/// <summary>Reference implementation of the M5 software-float format.
/// The ROM version will use the same operations without host floating point.
/// Semantics ruled by Randall, 2026-12-04: rounding (never truncation),
/// overflow/underflow/divide-by-zero are fatal errors, comparison is the
/// FOCAL-69 sign classification, and addition absorbs the smaller operand
/// when the exponent gap exceeds the 24-bit mantissa width.</summary>
public readonly struct FocalFloat : IEquatable<FocalFloat>
{
    public int Mantissa { get; }
    public sbyte Exponent { get; }

    private FocalFloat(int mantissa, sbyte exponent)
    {
        Mantissa = mantissa;
        Exponent = exponent;
    }

    public static FocalFloat Zero => new(0, 0);

    /// <summary>FOCAL-69 comparison: -1, 0 or +1 from the sign of the value.</summary>
    public int Sign => Mantissa < 0 ? -1 : Mantissa > 0 ? 1 : 0;

    /// <summary>Pack as three little-endian mantissa bytes followed by exponent.</summary>
    public uint Pack() => (uint)(Mantissa & 0x00FFFFFF) | ((uint)(byte)Exponent << 24);

    public static FocalFloat Unpack(uint packed)
    {
        int mantissa = (int)(packed & 0x00FFFFFF);
        if ((mantissa & 0x00800000) != 0) mantissa |= unchecked((int)0xFF000000);
        return Normalize(mantissa, (sbyte)(packed >> 24));
    }

    public static FocalFloat FromInt(int value) => Normalize((long)value, 0);

    public static FocalFloat FromDouble(double value)
    {
        if (double.IsNaN(value) || double.IsInfinity(value))
            throw new OverflowException("FOCAL floating-point overflow");
        if (value == 0) return Zero;
        int exponent = (int)Math.Floor(Math.Log2(Math.Abs(value))) - 21;
        long mantissa = (long)Math.Round(value / Math.Pow(2, exponent));
        return Normalize(mantissa, exponent);
    }

    // Decimal literal conversion, mirroring the ROM parse_number
    // exactly: digits accumulate into a 48-bit integer (at most 14
    // significant digits), then the packed value is scaled by 10^e10
    // with the float operators, one power at a time.
    public static FocalFloat FromDecimal(string text)
    {
        ulong acc = 0;
        int sig = 0;
        bool started = false;
        int e10 = 0;
        int i = 0;
        while (i < text.Length && text[i] >= 48 && text[i] <= 57)
        {
            int d = text[i] - 48;
            if (sig < 14)
            {
                acc = acc * 10 + (ulong)d;
                if (!started && acc != 0) started = true;
                if (started) sig++;
            }
            else e10++;
            i++;
        }
        if (i < text.Length && text[i] == 46)
        {
            i++;
            while (i < text.Length && text[i] >= 48 && text[i] <= 57)
            {
                int d = text[i] - 48;
                if (sig < 14)
                {
                    acc = acc * 10 + (ulong)d;
                    if (!started && acc != 0) started = true;
                    if (started) sig++;
                    e10--;
                }
                i++;
            }
        }
        if (acc == 0) return Zero;
        var value = Normalize((long)acc, 0);
        var ten = FromInt(10);
        while (e10 > 0) { value = value * ten; e10--; }
        while (e10 < 0) { value = value / ten; e10++; }
        return value;
    }

    public double ToDouble() => Mantissa * Math.Pow(2, Exponent);

    // Normalization rounds once: the wide mantissa is shifted right in a
    // single step and the dropped bits are compared against one half, so
    // rounding never compounds across shifts. The 8086 routines mirror
    // this exactly: magnitude, shift count, one comparison, one increment.
    private static FocalFloat Normalize(long mantissa, int exponent)
    {
        if (mantissa == 0) return Zero;
        bool negative = mantissa < 0;
        long mag = negative ? -mantissa : mantissa;
        int shift = 0;
        long t = mag;
        while (t > 0x3FFFFF) { t >>= 1; shift++; }
        if (shift > 0)
        {
            long kept = mag >> shift;
            long dropped = mag - (kept << shift);
            if (dropped >= (1L << (shift - 1))) kept++;
            exponent += shift;
            if (kept > 0x3FFFFF) { kept >>= 1; exponent++; }
            mag = kept;
        }
        while (mag < 0x200000)
        {
            mag <<= 1;
            exponent--;
        }
        if (exponent < sbyte.MinValue)
            throw new OverflowException("FOCAL floating-point underflow");
        if (exponent > sbyte.MaxValue)
            throw new OverflowException("FOCAL floating-point overflow");
        return new FocalFloat((int)(negative ? -mag : mag), (sbyte)exponent);
    }

    public static FocalFloat operator +(FocalFloat a, FocalFloat b)
    {
        if (a.Mantissa == 0) return b;
        if (b.Mantissa == 0) return a;
        if (a.Exponent < b.Exponent) (a, b) = (b, a);
        int gap = a.Exponent - b.Exponent;
        if (gap > 24) return a; // absorbed: the smaller operand cannot move the sum
        long sum = ((long)a.Mantissa << gap) + b.Mantissa;
        return Normalize(sum, b.Exponent);
    }

    public static FocalFloat operator -(FocalFloat a, FocalFloat b) => a + new FocalFloat(-b.Mantissa, b.Exponent);

    public static FocalFloat operator *(FocalFloat a, FocalFloat b) =>
        Normalize((long)a.Mantissa * b.Mantissa, a.Exponent + b.Exponent);

    public static FocalFloat operator /(FocalFloat a, FocalFloat b)
    {
        if (b.Mantissa == 0) throw new DivideByZeroException();
        if (a.Mantissa == 0) return Zero;
        long num = Math.Abs((long)a.Mantissa) << 22;
        long den = Math.Abs((long)b.Mantissa);
        long q = num / den;
        long r = num % den;
        if (2 * r >= den) q++; // round, never truncate
        if ((a.Mantissa < 0) != (b.Mantissa < 0)) q = -q;
        return Normalize(q, a.Exponent - b.Exponent - 22);
    }

    public bool Equals(FocalFloat other) => Mantissa == other.Mantissa && Exponent == other.Exponent;
    public override bool Equals(object? obj) => obj is FocalFloat other && Equals(other);
    public override int GetHashCode() => HashCode.Combine(Mantissa, Exponent);
    // M5.4 function oracle: double math rounded into the format,
    // the reference the ROM series implementations are checked
    // against (within series tolerance, never bit-exact).
    public static FocalFloat Abs(FocalFloat x) =>
        x.Mantissa < 0 ? new FocalFloat(-x.Mantissa, x.Exponent) : x;
    public static FocalFloat Sqrt(FocalFloat x) => FromDouble(Math.Sqrt(x.ToDouble()));
    public static FocalFloat Sin(FocalFloat x) => FromDouble(Math.Sin(x.ToDouble()));
    public static FocalFloat Cos(FocalFloat x) => FromDouble(Math.Cos(x.ToDouble()));
    public static FocalFloat Atan(FocalFloat x) => FromDouble(Math.Atan(x.ToDouble()));
    public static FocalFloat Exp(FocalFloat x) => FromDouble(Math.Exp(x.ToDouble()));
    public static FocalFloat Log(FocalFloat x) => FromDouble(Math.Log(x.ToDouble()));

    public override string ToString() => ToDouble().ToString("0.0000", System.Globalization.CultureInfo.InvariantCulture);
}
