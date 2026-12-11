using System.Text;
using Ruddy;

// Acceptance tests for Ruddy Petrel milestone 1 (docs/hardware.md):
//   reset-vector execution, console banner + echo, PTR EOF (incl.
//   empty tape), byte-for-byte PTR->PTP copy (00h/FFh included),
//   PTP with no tape mounted, and stop/resume preserving CPU,
//   memory and tape position (the Ctrl-E / CONTINUE contract).
// Usage: Ruddy.SelfTest <path-to-diag.rom> [path-to-focal.rom] [path-to-tape-diag.rom]
// Exit code 0 = all pass.

if (args.Length < 1) { Console.Error.WriteLine("usage: Ruddy.SelfTest <diag.rom> [focal.rom] [tape-diag.rom]"); return 2; }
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


// --- YU56: new host tape, one block write/read round trip ---
{
    string path = Path.Combine(Path.GetTempPath(), $"ruddy-yu56-{Guid.NewGuid():N}.tape");
    byte[] pattern = new byte[YU56Drive.BlockSize];
    for (int i = 0; i < pattern.Length; i++) pattern[i] = (byte)((i * 37) ^ 0xA5);
    var drive = new YU56Drive();
    try
    {
        using (var file = new FileStream(path, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.Read))
        {
            drive.Attach(path, file, writable: true);
            Check(drive.WriteBlock(pattern), "YU56 new tape writes one block");
            Check(drive.BlockPosition == 1 && drive.BlockCount == 1, "YU56 write advances to block 1");
            drive.Rewind();
            byte[] actual = new byte[YU56Drive.BlockSize];
            Check(drive.ReadBlock(actual), "YU56 reads one block after rewind");
            Check(actual.SequenceEqual(pattern), "YU56 readback preserves distinct bit pattern");
            drive.Detach();
        }
        Check(new FileInfo(path).Length == YU56Drive.BlockSize, "YU56 host file contains one block");
    }
    finally
    {
        if (drive.Mounted) drive.Detach();
        File.Delete(path);
    }
}

// Two adjacent blocks retain independent patterns and can be reread by seek.
{
    using var tape = new MemoryStream();
    var drive = new YU56Drive();
    drive.Attach("two-blocks", tape, writable: true);
    byte[] be = Enumerable.Repeat((byte)0xBE, YU56Drive.BlockSize).ToArray();
    byte[] fb = Enumerable.Repeat((byte)0xFB, YU56Drive.BlockSize).ToArray();
    Check(drive.WriteBlock(be), "YU56 writes first adjacent test block");
    drive.SetPositionLow(1); drive.SetPositionHigh(0); drive.Command(2);
    Check(drive.WriteBlock(fb), "YU56 writes second adjacent test block");
    drive.SetPositionLow(0); drive.SetPositionHigh(0); drive.Command(2);
    byte[] got = new byte[YU56Drive.BlockSize];
    Check(drive.ReadBlock(got) && got.SequenceEqual(be), "YU56 rereads first pattern");
    Check(drive.ReadBlock(got) && got.SequenceEqual(fb), "YU56 rereads second pattern");
    drive.Detach();
}

// --- YU56: guest-visible port path ---
{
    var m = new Machine();
    using var tape = new MemoryStream();
    m.Yu56.Attach("port-test", tape, writable: true);
    Check((m.In(0x20) & 0x07) == 0x07, "YU56 ports: mounted, ready, BOT status");

    byte[] pattern = new byte[YU56Drive.BlockSize];
    for (int i = 0; i < pattern.Length; i++) pattern[i] = (byte)(i * 29 + 7);
    m.Out(0x21, 4);
    Check((m.In(0x20) & 0x20) != 0, "YU56 ports: write transfer becomes active");
    foreach (byte b in pattern) m.Out(0x22, b);
    Check(tape.Length == YU56Drive.BlockSize && (m.In(0x20) & 0x80) == 0,
        "YU56 ports: write commits one block without error");

    m.Out(0x23, 0); m.Out(0x24, 0); m.Out(0x21, 2);
    Check((m.In(0x20) & 0x80) == 0 && (m.In(0x20) & 0x04) != 0,
        "YU56 ports: seek returns to BOT");
    m.Out(0x21, 3);
    Check((m.In(0x20) & 0x20) != 0, "YU56 ports: read transfer becomes active");
    byte[] actual = new byte[YU56Drive.BlockSize];
    for (int i = 0; i < actual.Length; i++) actual[i] = m.In(0x22);
    Check(actual.SequenceEqual(pattern), "YU56 ports: block readback is byte-for-byte");
    Check((m.In(0x20) & 0x20) == 0,
        "YU56 ports: read transfer completes");
    m.Yu56.Detach();
}

// --- YU56: diagnostic ROM guest path ---
if (args.Length > 2)
{
    string path = Path.Combine(Path.GetTempPath(), $"ruddy-yu56-guest-{Guid.NewGuid():N}.tape");
    var m = new Machine();
    m.LoadRom(File.ReadAllBytes(args[2]));
    var transcript = new StringBuilder();
    m.Console.Output = b => transcript.Append((char)b);
    try
    {
        using (var file = new FileStream(path, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.Read))
        {
            file.SetLength(11L * YU56Drive.BlockSize);
            m.Yu56.Attach(path, file, writable: true);
            m.Console.FeedInput("P A5\rW\rP 3C\rW\rS 0001\rR\rS 0000\rR\rS 000A\rP 5A\rW\rS 000A\rR\rQ\r");
            RunToHalt(m);
            string repeats(string hex) => string.Join(" ", Enumerable.Repeat(hex, YU56Drive.BlockSize));
            Check(m.Cpu.Halted, "YU56 guest diagnostic halts");
            Check(transcript.ToString().Contains(repeats("3C")),
                "YU56 guest diagnostic reads block 1 pattern 3C");
            Check(transcript.ToString().Contains(repeats("A5")),
                "YU56 guest diagnostic reads block 0 pattern A5");
            Check(transcript.ToString().Contains(repeats("5A")),
                "YU56 guest diagnostic seeks and reads block 000A pattern 5A");
            m.Yu56.Detach();
        }
    }
    finally
    {
        if (m.Yu56.Mounted) m.Yu56.Detach();
        File.Delete(path);
    }
}

// --- M5.4: FOCAL function battery against the live ROM ---
// Drives the FOCAL ROM in the emulator: feeds command lines, waits
// for the '* ' prompt, and compares printed values against the
// double-math oracle within series tolerance (the ROM's packed
// series are not bit-exact; 4-decimal TYPE output quantizes too).
if (args.Length > 1)
{
    byte[] focalRom = File.ReadAllBytes(args[1]);
    var m = new Machine();
    m.LoadRom(focalRom);
    var sb = new StringBuilder();
    m.Console.Output = b => sb.Append((char)b);
    int mark = 0;
    void RunUntilPrompt()
    {
        int steps = 0;
        while (steps < 4_000_000)
        {
            m.Cpu.Run(2000);
            steps += 2000;
            string s = sb.ToString();
            int idx = s.IndexOf("* ", mark, StringComparison.Ordinal);
            if (idx >= 0) { mark = idx + 2; return; }
        }
        throw new InvalidOperationException("FOCAL prompt never returned");
    }
    string Eval(string cmd)
    {
        int start = sb.Length;
        m.Console.FeedInput(cmd + "\r");
        RunUntilPrompt();
        return sb.ToString().Substring(start);
    }
    double EvalNumber(string expr)
    {
        string outp = Eval("TYPE " + expr);
        int nl = outp.IndexOf((char)10);
        if (nl >= 0) outp = outp.Substring(nl + 1); // skip the echoed input line
        var match = System.Text.RegularExpressions.Regex.Match(outp, @"-?\d+\.\d{4}");
        if (!match.Success) throw new InvalidOperationException($"no number in reply to {expr}: {outp}");
        return double.Parse(match.Value, System.Globalization.CultureInfo.InvariantCulture);
    }
    void CheckFn(string expr, double want)
    {
        double got = EvalNumber(expr);
        double tol = 0.00006 + Math.Abs(want) * 1e-5;
        Check(Math.Abs(got - want) <= tol, $"FOCAL {expr} = {got} (want {want})");
    }
    RunUntilPrompt(); // banner + first prompt
    CheckFn("FABS(-3.5)", 3.5);
    CheckFn("FABS(2.25)", 2.25);
    CheckFn("FSQT(2)", Math.Sqrt(2));
    CheckFn("FSQT(0)", 0);
    CheckFn("FSQT(100)", 10);
    CheckFn("FSQT(0.25)", 0.5);
    CheckFn("FSQT(12345)", Math.Sqrt(12345));
    CheckFn("FSIN(0)", 0);
    CheckFn("FSIN(0.5)", Math.Sin(0.5));
    CheckFn("FSIN(1)", Math.Sin(1));
    CheckFn("FSIN(-1)", Math.Sin(-1));
    CheckFn("FSIN(100)", Math.Sin(100));
    CheckFn("FSIN(3)", Math.Sin(3));
    CheckFn("FCOS(0)", 1);
    CheckFn("FCOS(1)", Math.Cos(1));
    CheckFn("FCOS(3.14159265)", -1);
    CheckFn("FCOS(-2)", Math.Cos(-2));
    CheckFn("FCOS(50)", Math.Cos(50));
    CheckFn("FATN(0)", 0);
    CheckFn("FATN(1)", Math.Atan(1));
    CheckFn("FATN(0.5)", Math.Atan(0.5));
    CheckFn("FATN(-2)", Math.Atan(-2));
    CheckFn("FATN(10)", Math.Atan(10));
    CheckFn("FEXP(0)", 1);
    CheckFn("FEXP(1)", Math.E);
    CheckFn("FEXP(-1)", Math.Exp(-1));
    CheckFn("FEXP(0.5)", Math.Exp(0.5));
    CheckFn("FEXP(10)", Math.Exp(10));
    CheckFn("FEXP(-10)", Math.Exp(-10));
    CheckFn("FLOG(1)", 0);
    CheckFn("FLOG(2.718281828)", 1);
    CheckFn("FLOG(10)", Math.Log(10));
    CheckFn("FLOG(0.5)", Math.Log(0.5));
    CheckFn("FLOG(12345)", Math.Log(12345));
    CheckFn("FLOG(0.001)", Math.Log(0.001));
    CheckFn("FSQT(FABS(-16))", 4);
    CheckFn("FSIN(0.5)+FCOS(0.5)", Math.Sin(0.5) + Math.Cos(0.5));
    CheckFn("FLOG(FEXP(2.5))", 2.5);
    Eval("SET A=FSQT(2)");
    CheckFn("A*A", 2);
    Check(Eval("TYPE FSQT(-1)").Contains("?DOM"), "FOCAL FSQT(-1) reports ?DOM");
    Check(Eval("TYPE FLOG(0)").Contains("?DOM"), "FOCAL FLOG(0) reports ?DOM");
    Check(Eval("TYPE FLOG(-2)").Contains("?DOM"), "FOCAL FLOG(-2) reports ?DOM");
    Check(Eval("TYPE FEXP(200)").Contains("?OVF"), "FOCAL FEXP(200) reports ?OVF");
    Eval("10 TYPE FSQT(-1)");
    Eval("20 TYPE 9");
    string goOut = Eval("GO");
    Check(goOut.Contains("?DOM") && !goOut.Contains("9.0000"),
        "FOCAL ?DOM aborts a running program (line 20 never runs)");

    // --- M5.5: compatibility and regression battery ---
    bool Ordered(string text, params string[] parts)
    {
        int pos = 0;
        foreach (var p in parts)
        {
            int i = text.IndexOf(p, pos, StringComparison.Ordinal);
            if (i < 0) return false;
            pos = i + p.Length;
        }
        return true;
    }
    void Feed(params string[] lines)
    {
        foreach (var line in lines) m.Console.FeedInput(line + "\r");
        RunUntilPrompt();
    }

    Eval("ERASE");
    // Arithmetic, precedence, formatting (M5.2/M5.3 regressions).
    CheckFn("(2+3)*4", 20);
    CheckFn("2+3*4", 14);
    CheckFn("-2*-3", 6);
    CheckFn("0.1+0.2", 0.3);
    CheckFn("1/3+1/3+1/3", 1);
    CheckFn("100000*100000", 1e10);
    Check(Eval("TYPE 2/3").Contains("0.6667"),
        "FOCAL TYPE 2/3 prints 0.6667 (rounded four places)");
    Eval("SET F=3");
    CheckFn("F", 3);
    CheckFn("FABS(-2)+F", 5);
    // Error set.
    Check(Eval("TYPE 1/0").Contains("?DIV0"), "FOCAL 1/0 prints ?DIV0");
    Eval("SET A=100000000");
    Check(Eval("TYPE A*A*A*A*A*A").Contains("?OVF"),
        "FOCAL 1e48 prints ?OVF");
    Check(Eval("TYPE 0.0000000001*0.0000000001*0.0000000001*0.0000000001")
        .Contains("?UNF"), "FOCAL 1e-40 prints ?UNF");
    // IF (statement form): execute the rest of the line when nonzero.
    Check(Eval("IF (1), TYPE 5").Contains("5.0000"), "FOCAL IF (1) executes");
    Check(!Eval("IF (0), TYPE 6").Contains("6.0000"), "FOCAL IF (0) skips");
    Check(Eval("IF (-3), TYPE 8").Contains("8.0000"),
        "FOCAL IF (-3) executes (nonzero)");
    Check(!Eval("IF (2-2), TYPE 7").Contains("7.0000"),
        "FOCAL IF (2-2) skips");
    // FOR as a direct command: integer, fractional, and negative steps.
    Check(Ordered(Eval("FOR I=1,1,3 TYPE I"), "1.0000", "2.0000", "3.0000"),
        "FOCAL FOR I=1,1,3 runs the body per value");
    Check(Ordered(Eval("FOR I=0.5,0.5,2 TYPE I"),
        "0.5000", "1.0000", "1.5000", "2.0000"),
        "FOCAL FOR with fractional bounds and step");
    Check(Ordered(Eval("FOR I=3,-1,1 TYPE I"), "3.0000", "2.0000", "1.0000"),
        "FOCAL FOR with negative step");
    // Nested FOR: the inner loop must not clobber the outer loop's
    // variable, step, limit, or body (loop state is a stack).
    Check(Ordered(Eval("FOR I=1,1,3 FOR J=1,1,2 TYPE I*10+J"),
        "11.0000", "12.0000", "21.0000", "22.0000", "31.0000", "32.0000"),
        "FOCAL nested FOR 3x2 runs all six pairs in order");
    Check(Ordered(Eval("FOR I=1,1,2 FOR J=3,-1,2 TYPE J"),
        "3.0000", "2.0000", "3.0000", "2.0000"),
        "FOCAL nested FOR with negative inner step repeats per outer value");
    Eval("SET C=0");
    Eval("FOR I=1,1,2 FOR J=1,1,2 FOR K=1,1,2 SET C=C+1");
    CheckFn("C", 8);
    // After nesting, depth is back to zero: a plain FOR still works.
    Check(Ordered(Eval("FOR I=1,1,2 TYPE I"), "1.0000", "2.0000"),
        "FOCAL plain FOR works after nested FOR (depth balanced)");
    // Nine levels deep exceeds the 8-frame stack: error, no hang,
    // and the stack unwinds so later loops still work.
    Check(Eval("FOR A=1,1,1 FOR B=1,1,1 FOR C=1,1,1 FOR D=1,1,1 FOR E=1,1,1 FOR F=1,1,1 FOR G=1,1,1 FOR H=1,1,1 FOR I=1,1,1 TYPE 1").Contains("?"),
        "FOCAL FOR nested 9 deep prints ? (stack cap is 8)");
    Check(Ordered(Eval("FOR I=1,1,2 TYPE I"), "1.0000", "2.0000"),
        "FOCAL plain FOR works after depth-overflow error");
    // Abbreviated commands and string TYPE, FOCAL style: the
    // first letter dispatches and handlers skip the whole word,
    // so any prefix of a command spelling works.
    Check(Eval("T 5").Contains("5.0000"), "FOCAL T abbreviates TYPE");
    Eval("S V=9");
    CheckFn("V", 9);
    Check(Eval("I (1), T 5").Contains("5.0000"),
        "FOCAL abbreviated IF executes abbreviated TYPE");
    Check(Ordered(Eval("F I=1,1,2 T I"), "1.0000", "2.0000"),
        "FOCAL abbreviated FOR with abbreviated TYPE body");
    Check(Eval("TYPE \"HELLO FOCAL 86\"").Contains("HELLO FOCAL 86"),
        "FOCAL TYPE prints a quoted string literally");
    Check(Ordered(Eval("TYPE \"A=\",2+3,!"), "A=", "5.0000"),
        "FOCAL TYPE mixes string and expression items");
    // The classic one-liner, exactly as typed at a FOCAL prompt.
    Eval("ERASE");
    Eval("10.10 T \"HELLO FOCAL 86\"");
    Check(Eval("GO").Contains("HELLO FOCAL 86"),
        "FOCAL program: 10.10 T \"HELLO FOCAL 86\" runs under GO");
    // G abbreviates GOTO.
    Eval("ERASE");
    Eval("1.10 G 1.30");
    Eval("1.20 TYPE 0,!");
    Eval("1.30 TYPE 7,!");
    string gAbbrev = Eval("GO");
    Check(gAbbrev.Contains("7.0000") && !gAbbrev.Contains("0.0000"),
        "FOCAL program: G 1.30 skips line 1.20");
    // ASK consumes the next input line.
    Feed("ASK B", "7.5");
    CheckFn("B", 7.5);
    // Stored program: factorial via FOR + DO line (group.step numbers).
    Eval("ERASE");
    Eval("1.10 SET F=1");
    Eval("1.20 FOR I=1,5 DO 1.30");
    Eval("1.25 TYPE F,!");
    Eval("1.28 QUIT");
    Eval("1.30 SET F=F*I");
    Eval("1.35 RETURN");
    Check(Eval("GO").Contains("120.0000"),
        "FOCAL program: factorial 5! = 120 via FOR + DO 1.30");
    // DO as a direct command runs the line immediately.
    Eval("SET F=2");
    Eval("SET I=10");
    Eval("DO 1.30");
    CheckFn("F", 20);
    // Nested FOR through a DO group: outer FOR in group 1, inner
    // FOR in the DO'd group 2; the outer loop must survive it.
    Eval("ERASE");
    Eval("1.10 SET C=0");
    Eval("1.20 FOR I=1,1,3 DO 2");
    Eval("1.30 TYPE C,!");
    Eval("1.40 QUIT");
    Eval("2.10 FOR J=1,1,2 SET C=C+1");
    Eval("2.20 RETURN");
    Check(Eval("GO").Contains("6.0000"),
        "FOCAL program: FOR + DO group containing FOR counts 3x2 = 6");
    // DO group: DO 2 runs all of group 2, then returns.
    Eval("ERASE");
    Eval("1.10 DO 2");
    Eval("1.20 TYPE 9,!");
    Eval("1.30 QUIT");
    Eval("2.10 TYPE 1,!");
    Eval("2.20 TYPE 2,!");
    Check(Ordered(Eval("GO"), "1.0000", "2.0000", "9.0000"),
        "FOCAL program: DO 2 runs group 2 and returns");
    // WRITE prints group.step keys (2.5 stored, listed as 2.05).
    Eval("2.5 TYPE 5,!");
    string wall = Eval("WRITE");
    Check(wall.Contains("2.05 TYPE 5,!") && wall.Contains("1.10 DO 2"),
        "FOCAL WRITE lists group.step line numbers (2.5 as 2.05)");
    string wg = Eval("WRITE 2");
    Check(wg.Contains("2.10") && !wg.Contains("1.10"),
        "FOCAL WRITE 2 lists only group 2");
    Eval("ERASE 2");
    string wafter = Eval("WRITE");
    Check(wafter.Contains("1.10") && !wafter.Contains("2.10"),
        "FOCAL ERASE 2 removes only group 2");
    Eval("1.20");
    Check(!Eval("WRITE").Contains("TYPE 9"),
        "FOCAL typing a bare line number deletes the line");
    Eval("ERASE");
    Check(!Eval("WRITE").Contains("TYPE"),
        "FOCAL ERASE removes the whole program");
    // GOTO skips lines.
    Eval("1.10 GO 1.30");
    Eval("1.20 TYPE 0,!");
    Eval("1.30 TYPE 7,!");
    string goGo = Eval("GO");
    Check(goGo.Contains("7.0000") && !goGo.Contains("0.0000"),
        "FOCAL program: GO 1.30 skips line 1.20");
    // GOTO (the full spelling) must land on its target too. It
    // once parsed from buffer+2 regardless, reading "TO 1.30" as
    // line 0 and quietly ending the run; the GO-spelling check
    // above could not see that.
    Eval("ERASE");
    Eval("1.10 GOTO 1.30");
    Eval("1.20 TYPE 0,!");
    Eval("1.30 TYPE 7,!");
    string goGoto = Eval("GO");
    Check(goGoto.Contains("7.0000") && !goGoto.Contains("0.0000"),
        "FOCAL program: GOTO 1.30 skips line 1.20");
    // IF (e), GOTO loop counts down to zero.
    Eval("ERASE");
    Eval("1.10 SET L=3");
    Eval("1.20 SET X=0");
    Eval("1.30 SET X=X+1");
    Eval("1.40 SET L=L-1");
    Eval("1.50 IF (L), GOTO 1.30");
    Eval("1.60 TYPE X,!");
    Check(Eval("GO").Contains("3.0000"),
        "FOCAL program: IF/GOTO loop runs 3 times");
    // The same countdown loop wrapped around a DO group.
    Eval("ERASE");
    Eval("1.10 SET L=3");
    Eval("1.20 SET X=0");
    Eval("1.30 DO 2");
    Eval("1.40 SET L=L-1");
    Eval("1.50 IF (L), GOTO 1.30");
    Eval("1.60 TYPE X,!");
    Eval("2.10 SET X=X+1");
    Check(Eval("GO").Contains("3.0000"),
        "FOCAL program: DO + IF/GOTO loop runs 3 times");
    // 48-line program: probes the parked scratch/program overlap
    // (line_temp and friends sat at 0x1B00, inside program records 41+,
    // until the M5.5 fix moved the scratch block to 0x2400).
    Eval("ERASE");
    for (int i = 1; i <= 48; i++)
    {
        string text = i == 42
            ? "TYPE 111111+222222+333333+444444" : $"TYPE {i}";
        Eval($"1.{i:D2} {text}");
    }
    string w48 = Eval("WRITE");
    Check(w48.Contains("1.42 TYPE 111111+222222+333333+444444"),
        "FOCAL 48-line program: line 1.42 text intact in WRITE");
    Check(w48.Contains("1.48 TYPE 48"),
        "FOCAL 48-line program: line 1.48 stored");
    string go48 = Eval("GO");
    Check(go48.Contains("1111110.0000") && go48.Contains("48.0000"),
        "FOCAL 48-line program runs end to end");

    // --- V0.5 LIBRARY SAVE / LOAD battery (rulings, Randall
    // 2026-12-04: LOAD merges by group, SAVE defaults to the
    // whole program, both take optional group/line arguments,
    // both report a line count) ---
    Eval("ERASE");
    Eval("1.10 SET A=1");
    Eval("1.20 TYPE A,!");
    Eval("27.05 SET G=7");
    Eval("27.10 RETURN");
    var ptp1 = new MemoryStream();
    m.Ptp.Attach("out.foc", ptp1);
    Check(Eval("LIBRARY SAVE").Contains("4 LINES SAVED"),
        "V0.5 SAVE reports 4 lines");
    string tapeText = System.Text.Encoding.ASCII.GetString(ptp1.ToArray());
    Check(tapeText == "1.10 SET A=1\r\n1.20 TYPE A,!\r\n27.05 SET G=7\r\n27.10 RETURN\r\n",
        "V0.5 SAVE tape is WRITE-format text");
    m.Ptp.Detach();
    Eval("ERASE");
    m.Ptr.Attach("in.foc", ptp1.ToArray());
    Check(Eval("LIBRARY LOAD").Contains("4 LINES LOADED"),
        "V0.5 LOAD reports 4 lines");
    string listing = Eval("WRITE");
    Check(listing.Contains("1.10 SET A=1") && listing.Contains("27.10 RETURN"),
        "V0.5 round trip restores the program");
    Check(Eval("DO 1").Contains("1.0000"),
        "V0.5 loaded program runs (DO 1)");
    m.Ptr.Detach();

    // Group save punches just the group.
    var ptp2 = new MemoryStream();
    m.Ptp.Attach("grp.foc", ptp2);
    Check(Eval("LIBRARY SAVE 27").Contains("2 LINES SAVED"),
        "V0.5 SAVE 27 reports 2 lines");
    string grpText = System.Text.Encoding.ASCII.GetString(ptp2.ToArray());
    Check(grpText.Contains("27.05") && !grpText.Contains("1.10"),
        "V0.5 SAVE 27 punches only group 27");
    m.Ptp.Detach();

    // Merge: a library tape adds its group to a resident program.
    Eval("ERASE");
    Eval("1.10 SET A=1");
    m.Ptr.Attach("lib.foc", System.Text.Encoding.ASCII.GetBytes("27.05 SET G=7\r\n27.10 RETURN\r\n"));
    Check(Eval("LIBRARY LOAD").Contains("2 LINES LOADED"),
        "V0.5 merge LOAD reports 2 lines");
    string merged = Eval("WRITE");
    Check(merged.Contains("1.10 SET A=1") && merged.Contains("27.05 SET G=7"),
        "V0.5 merge keeps resident group, adds library group");
    m.Ptr.Detach();

    // Group replace: a stale line in the resident group vanishes
    // when a new version of the group loads over it.
    Eval("27.99 SET G=99");
    m.Ptr.Attach("lib2.foc", System.Text.Encoding.ASCII.GetBytes("27.05 SET G=8\r\n"));
    Eval("LIBRARY LOAD");
    string replaced = Eval("WRITE");
    Check(replaced.Contains("27.05 SET G=8") && !replaced.Contains("27.99"),
        "V0.5 group replace drops stale lines");
    m.Ptr.Detach();

    // Splice tolerance: blank lines, a comment line, LF endings,
    // lowercase text, and a partial line at EOF (dropped).
    Eval("ERASE");
    m.Ptr.Attach("splice.foc", System.Text.Encoding.ASCII.GetBytes("\r\nC SPLICED IN\r\n3.10 set b=2\n3.20 type b,!\n9.99 SET PAR"));
    Check(Eval("LIBRARY LOAD").Contains("2 LINES LOADED"),
        "V0.5 splice tape loads 2 lines");
    string spliced = Eval("WRITE");
    Check(spliced.Contains("3.10 SET B=2") && !spliced.Contains("9.99"),
        "V0.5 splice: blanks/comments skipped, partial line dropped");
    m.Ptr.Detach();

    // No tape mounted is an error, not a hang.
    Check(Eval("LIBRARY LOAD").Contains("?"),
        "V0.5 LOAD with no tape errors");
    Check(Eval("LIBRARY SAVE").Contains("?"),
        "V0.5 SAVE with no tape errors");
}


Console.WriteLine(failures == 0 ? "ALL TESTS PASSED" : $"{failures} TEST(S) FAILED");
return failures == 0 ? 0 : 1;
