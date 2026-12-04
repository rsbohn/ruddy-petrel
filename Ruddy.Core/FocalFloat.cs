namespace Ruddy;

/// <summary>Reference implementation of the M5 software-float format.
/// The ROM version will use the same operations without host floating point.</summary>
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
        int exponent = (int)Math.Floor(Math.Log2(Math.Abs(value))) - 22;
        long mantissa = (long)Math.Round(value / Math.Pow(2, exponent));
        return Normalize(mantissa, exponent);
    }

    public double ToDouble() => Mantissa * Math.Pow(2, Exponent);

    public static FocalFloat operator +(FocalFloat a, FocalFloat b) =>
        Normalize(((long)a.Mantissa << (a.Exponent - Math.Min(a.Exponent, b.Exponent))) +
                  ((long)b.Mantissa << (b.Exponent - Math.Min(a.Exponent, b.Exponent))),
                  Math.Min(a.Exponent, b.Exponent));

    public static FocalFloat operator -(FocalFloat a, FocalFloat b) => a + new FocalFloat(-b.Mantissa, b.Exponent);

    public static FocalFloat operator *(FocalFloat a, FocalFloat b) =>
        Normalize((long)a.Mantissa * b.Mantissa, a.Exponent + b.Exponent);

    public static FocalFloat operator /(FocalFloat a, FocalFloat b)
    {
        if (b.Mantissa == 0) throw new DivideByZeroException();
        long numerator = (long)a.Mantissa << 22;
        return Normalize(numerator / b.Mantissa, a.Exponent - b.Exponent - 22);
    }

    private static FocalFloat Normalize(long mantissa, int exponent)
    {
        if (mantissa == 0) return Zero;
        while (mantissa > 0x3FFFFF || mantissa < -0x400000)
        {
            mantissa = (mantissa + (mantissa >= 0 ? 1 : -1)) >> 1;
            exponent++;
        }
        while (mantissa < 0x200000 && mantissa > -0x200000)
        {
            mantissa <<= 1;
            exponent--;
        }
        if (exponent < sbyte.MinValue)
            throw new OverflowException("FOCAL floating-point underflow");
        if (exponent > sbyte.MaxValue)
            throw new OverflowException("FOCAL floating-point overflow");
        return new FocalFloat((int)mantissa, (sbyte)exponent);
    }

    public bool Equals(FocalFloat other) => Mantissa == other.Mantissa && Exponent == other.Exponent;
    public override bool Equals(object? obj) => obj is FocalFloat other && Equals(other);
    public override int GetHashCode() => HashCode.Combine(Mantissa, Exponent);
    public override string ToString() => ToDouble().ToString("0.0000", System.Globalization.CultureInfo.InvariantCulture);
}
