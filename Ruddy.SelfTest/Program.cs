using System.Text;
using Ruddy;

// Acceptance tests for Ruddy Petrel milestone 1 (docs/hardware.md):
//   reset-vector execution, console banner + echo, PTR EOF (incl.
//   empty tape), byte-for-byte PTR->PTP copy (00h/FFh included),
//   PTP with no tape mounted, and stop/resume preserving CPU,
//   memory and tape position (the Ctrl-E / CONTINUE contract).
// Usage: Ruddy.SelfTest <path-to-diag.rom>
// Exit code 0 = all pass.

if (args.Length < 1) { Console.Error.WriteLine("usage: Ruddy.SelfTest <diag.rom>"); return 2; }
byte[] rom = File.ReadAllBytes(args[0]);
int failures = 0;
void Check(bool ok, string name)
{
    Console.WriteLine($"{(ok ? "PASS" : "FAIL")}  {name}");
    if (!ok) failures++;
}

// M5.2 reference arithmetic checks. The reference is the ROM's spec;
// the C# double sweep below is its second witness (ruling, 2026-12-04).
{
    FocalFloat F(int n) => FocalFloat.FromInt(n);
    var half = F(1) / F(2);
    Check(Math.Abs(half.ToDouble() - 0.5) < 0.00001, "FocalFloat division 1/2");
    Check(FocalFloat.Unpack(half.Pack()).Equals(half), "FocalFloat packed representation round-trip");
    Check(Math.Abs(((F(1) / F(2)) + (F(1) / F(4))).ToDouble() - 0.75) < 0.00001, "FocalFloat add 1/2+1/4");
    Check(Math.Abs((F(3) * F(7)).ToDouble() - 21) < 0.00001, "FocalFloat multiplication");
    Check((F(1) / F(3)).Equals(FocalFloat.FromDouble(1.0 / 3.0)), "FocalFloat division rounds 1/3");
    Check((F(2) / F(3)).Equals(FocalFloat.FromDouble(2.0 / 3.0)), "FocalFloat division rounds 2/3");
    Check((F(5) / F(7)).Equals(FocalFloat.FromDouble(5.0 / 7.0)), "FocalFloat division rounds 5/7");
    var big = FocalFloat.FromDouble(Math.Pow(2, 100));
    var small = FocalFloat.FromDouble(Math.Pow(2, -100));
    Check((big + small).Equals(big), "FocalFloat absorption 2^100 + 2^-100");
    Check((big - small).Equals(big), "FocalFloat absorption 2^100 - 2^-100");
    Check(F(0).Sign == 0 && F(7).Sign == 1 && (F(0) - F(7)).Sign == -1, "FocalFloat sign classification");
    bool overflow = false;
    try { _ = FocalFloat.FromDouble(double.MaxValue); } catch (OverflowException) { overflow = true; }
    Check(overflow, "FocalFloat overflow is reported");
    bool divZero = false;
    try { _ = F(1) / F(0); } catch (DivideByZeroException) { divZero = true; }
    Check(divZero, "FocalFloat divide-by-zero is reported");
    bool mulOverflow = false;
    try { _ = big * big; } catch (OverflowException) { mulOverflow = true; }
    Check(mulOverflow, "FocalFloat multiply overflow is reported");
    var rng = new Random(20261204);
    int sweepFailures = 0;
    for (int i = 0; i < 2000; i++)
    {
        double x = (rng.NextDouble() * 2 - 1) * Math.Pow(10, rng.Next(-12, 13));
        double y = (rng.NextDouble() * 2 - 1) * Math.Pow(10, rng.Next(-12, 13));
        if (x == 0 || y == 0) continue;
        var fx = FocalFloat.FromDouble(x);
        var fy = FocalFloat.FromDouble(y);
        // Add/sub tolerance scales with the operands: cancellation makes
        // the difference far smaller than the values that produced it.
        (FocalFloat r, double want, double scale)[] cases =
        {
            (fx + fy, x + y, Math.Max(Math.Abs(x), Math.Abs(y))),
            (fx - fy, x - y, Math.Max(Math.Abs(x), Math.Abs(y))),
            (fx * fy, x * y, Math.Abs(x * y)),
            (fx / fy, x / y, Math.Abs(x / y)),
        };
        foreach (var (r, want, scale) in cases)
        {
            double got = r.ToDouble();
            double tol = scale * 1e-6 + 1e-30;
            if (Math.Abs(got - want) > tol) sweepFailures++;
        }
        if (!FocalFloat.Unpack(fx.Pack()).Equals(fx)) sweepFailures++;
    }
    Check(sweepFailures == 0, "FocalFloat double-witness sweep (2000 pairs, 4 ops + pack round-trips)");
    // Decimal literals (M5.3): exact for binary fractions, within a
    // few ulp of the double parse elsewhere.
    Check(FocalFloat.FromDecimal("0.5").Equals(FocalFloat.FromDouble(0.5)), "FromDecimal 0.5 exact");
    Check(FocalFloat.FromDecimal("3.25").Equals(FocalFloat.FromDouble(3.25)), "FromDecimal 3.25 exact");
    Check(FocalFloat.FromDecimal("1024.0625").Equals(FocalFloat.FromDouble(1024.0625)), "FromDecimal 1024.0625 exact");
    Check(FocalFloat.FromDecimal(".5").Equals(FocalFloat.FromDecimal("0.5")), "FromDecimal leading point");
    Check(FocalFloat.FromDecimal("3.").Equals(F(3)), "FromDecimal trailing point");
    Check(FocalFloat.FromDecimal("65535").Equals(FocalFloat.FromDouble(65535.0)), "FromDecimal 65535 full range");
    string[] decCases = { "0.1", "123.456", "2.675", "0.000001", "99999999999999", "3.14159265", "100000.25" };
    int decFailures = 0;
    foreach (var s in decCases)
    {
        double want = double.Parse(s, System.Globalization.CultureInfo.InvariantCulture);
        double got = FocalFloat.FromDecimal(s).ToDouble();
        if (Math.Abs(got - want) > Math.Abs(want) * 0.000004) decFailures++;
    }
    Check(decFailures == 0, "FromDecimal close to double parse (7 cases)");
    Check(FocalFloat.FromDecimal("2.675").ToString() == "2.6750", "FromDecimal 2.675 formats as 2.6750");
    Check(FocalFloat.FromDecimal("123.456").ToString() == "123.4560", "FromDecimal 123.456 formats as 123.4560");
}


(Machine m, StringBuilder transcript, MemoryStream ptpOut) NewMachine(byte[] tape, string consoleInput)
{
    var m = new Machine();
    m.LoadRom(rom);
    var sb = new StringBuilder();
    m.Console.Output = b => sb.Append((char)b);
    m.Console.FeedInput(consoleInput);
    m.Ptr.Attach("input.foc", tape);
    var ms = new MemoryStream();
    m.Ptp.Attach("output.foc", ms);
    return (m, sb, ms);
}

int RunToHalt(Machine m, int budget = 5_000_000)
{
    int steps = 0;
    while (!m.Cpu.Halted && steps < budget) steps += m.Cpu.Run(10_000) + 1;
    return steps;
}

// --- Test 1: full run, byte-for-byte copy ---
{
    byte[] tape = new byte[512];
    new Random(42).NextBytes(tape);
    tape[0] = 0x00; tape[1] = 0xFF; tape[511] = 0x00; // zero/FF must copy as data
    var (m, transcript, ptpOut) = NewMachine(tape, "HELLO\r");
    RunToHalt(m);
    Check(m.Cpu.Halted, "guest reaches HLT");
    Check(transcript.ToString().StartsWith("RUDDY PETREL DIAG V0.1"), "banner printed (reset vector executed)");
    Check(transcript.ToString().Contains("ECHO: HELLO"), "console echo phase echoes input");
    Check(transcript.ToString().Contains("DONE"), "copy phase reports DONE");
    Check(ptpOut.ToArray().SequenceEqual(tape), "tape copied byte-for-byte (512 bytes incl. 00h/FFh)");
    Check(m.Ptr.Eof && m.Ptr.Position == tape.Length, "PTR at EOF, position = tape length");
}

// --- Test 2: empty tape ---
{
    var (m, transcript, ptpOut) = NewMachine(Array.Empty<byte>(), "X\r");
    RunToHalt(m);
    Check(m.Cpu.Halted && transcript.ToString().Contains("DONE"), "empty tape: EOF reported immediately, run completes");
    Check(ptpOut.Length == 0, "empty tape: PTP output is empty");
    Check((m.Ptr.Status & 0x04) != 0, "empty tape: PTR status shows EOF bit");
}

// --- Test 3: stop/resume mid-copy preserves state (Ctrl-E contract) ---
{
    byte[] tape = new byte[4096];
    new Random(7).NextBytes(tape);
    var (m, transcript, ptpOut) = NewMachine(tape, "GO\r");
    // Run until the copy is under way, then "Ctrl-E": stop stepping.
    while (m.Ptr.Position == 0 && !m.Cpu.Halted) m.Cpu.Run(1000);
    m.Cpu.Run(200);
    int posAtStop = m.Ptr.Position;
    ushort ipAtStop = m.Cpu.IP, axAtStop = m.Cpu.AX;
    byte ramSample = m.ReadByte(0x100);
    Check(posAtStop > 0 && posAtStop < tape.Length, $"stop happens mid-copy (position {posAtStop})");
    // Resume: nothing was reset, so these must still hold.
    Check(m.Cpu.IP == ipAtStop && m.Cpu.AX == axAtStop && m.Ptr.Position == posAtStop
          && m.ReadByte(0x100) == ramSample, "stop preserves CPU, memory and tape position");
    RunToHalt(m);
    Check(ptpOut.ToArray().SequenceEqual(tape), "resumed copy still byte-for-byte");
}

// --- Test 4: PTP not mounted ---
{
    var m = new Machine();
    m.LoadRom(rom);
    var sb = new StringBuilder();
    m.Console.Output = b => sb.Append((char)b);
    m.Console.FeedInput("A\r");
    m.Ptr.Attach("in.foc", new byte[] { 1, 2, 3 });
    // No PTP attached: writes are discarded, error bit sets (spec).
    RunToHalt(m);
    Check(m.Cpu.Halted && sb.ToString().Contains("DONE"), "unmounted PTP: run still completes");
    Check(m.Ptp.Error, "unmounted PTP: write sets error bit");
    Check((m.Ptp.Status & 0x01) == 0, "unmounted PTP: ready bit clear");
}

// --- Test 5: RESET preserves RAM, BOOT (ClearRam) does not ---
{
    var (m, _, _) = NewMachine(new byte[] { 9 }, "B\r");
    RunToHalt(m);
    m.WriteByte(0x1234, 0xAB);
    m.Cpu.Reset();
    Check(m.ReadByte(0x1234) == 0xAB, "RESET preserves RAM");
    Check(m.Cpu.CS == 0xFFFF && m.Cpu.IP == 0, "RESET returns CPU to reset vector");
    m.ClearRam();
    Check(m.ReadByte(0x1234) == 0, "BOOT clears RAM");
}

Console.WriteLine(failures == 0 ? "ALL TESTS PASSED" : $"{failures} TEST(S) FAILED");
return failures == 0 ? 0 : 1;
