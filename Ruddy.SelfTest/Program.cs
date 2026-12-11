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
        // Bare integers (Randall, 2026-12-11): an exactly integral
        // legacy value has no point, so the fraction is optional.
        // Checks below that once matched "5.0000" now match the
        // captured bytes around the bare digit (CRLF, prompt, !),
        // never the digit alone -- the echo contains digits too,
        // and a negative check must still be able to fail.
        var match = System.Text.RegularExpressions.Regex.Match(outp, @"-?\d+(\.\d{4})?");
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
    Check(goOut.Contains("?DOM") && !goOut.Contains("\r\n9"),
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
    Check(Eval("IF (1), TYPE 5").Contains("\r\n5* "), "FOCAL IF (1) executes");
    Check(!Eval("IF (0), TYPE 6").Contains("\r\n6"), "FOCAL IF (0) skips");
    Check(Eval("IF (-3), TYPE 8").Contains("\r\n8* "),
        "FOCAL IF (-3) executes (nonzero)");
    Check(!Eval("IF (2-2), TYPE 7").Contains("\r\n7"),
        "FOCAL IF (2-2) skips");
    // FOR as a direct command: integer, fractional, and negative steps.
    Check(Eval("FOR I=1,1,3 TYPE I").Contains("\r\n123* "),
        "FOCAL FOR I=1,1,3 runs the body per value");
    Check(Eval("FOR I=0.5,0.5,2 TYPE I").Contains("\r\n0.500011.50002* "),
        "FOCAL FOR with fractional bounds and step");
    Check(Eval("FOR I=3,-1,1 TYPE I").Contains("\r\n321* "),
        "FOCAL FOR with negative step");
    // Nested FOR: the inner loop must not clobber the outer loop's
    // variable, step, limit, or body (loop state is a stack).
    Check(Eval("FOR I=1,1,3 FOR J=1,1,2 TYPE I*10+J").Contains("\r\n111221223132* "),
        "FOCAL nested FOR 3x2 runs all six pairs in order");
    Check(Eval("FOR I=1,1,2 FOR J=3,-1,2 TYPE J").Contains("\r\n3232* "),
        "FOCAL nested FOR with negative inner step repeats per outer value");
    Eval("SET C=0");
    Eval("FOR I=1,1,2 FOR J=1,1,2 FOR K=1,1,2 SET C=C+1");
    CheckFn("C", 8);
    // After nesting, depth is back to zero: a plain FOR still works.
    Check(Eval("FOR I=1,1,2 TYPE I").Contains("\r\n12* "),
        "FOCAL plain FOR works after nested FOR (depth balanced)");
    // Nine levels deep exceeds the 8-frame stack: error, no hang,
    // and the stack unwinds so later loops still work.
    Check(Eval("FOR A=1,1,1 FOR B=1,1,1 FOR C=1,1,1 FOR D=1,1,1 FOR E=1,1,1 FOR F=1,1,1 FOR G=1,1,1 FOR H=1,1,1 FOR I=1,1,1 TYPE 1").Contains("?"),
        "FOCAL FOR nested 9 deep prints ? (stack cap is 8)");
    Check(Eval("FOR I=1,1,2 TYPE I").Contains("\r\n12* "),
        "FOCAL plain FOR works after depth-overflow error");
    // Abbreviated commands and string TYPE, FOCAL style: the
    // first letter dispatches and handlers skip the whole word,
    // so any prefix of a command spelling works.
    Check(Eval("T 5").Contains("\r\n5* "), "FOCAL T abbreviates TYPE");
    Eval("S V=9");
    CheckFn("V", 9);
    Check(Eval("I (1), T 5").Contains("\r\n5* "),
        "FOCAL abbreviated IF executes abbreviated TYPE");
    Check(Eval("F I=1,1,2 T I").Contains("\r\n12* "),
        "FOCAL abbreviated FOR with abbreviated TYPE body");
    Check(Eval("TYPE \"HELLO FOCAL 86\"").Contains("HELLO FOCAL 86"),
        "FOCAL TYPE prints a quoted string literally");
    Check(Eval("TYPE \"A=\",2+3,!").Contains("\r\nA= 5\r\n"),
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
    Check(gAbbrev.Contains("\r\n7\r\n") && !gAbbrev.Contains("\r\n0\r\n"),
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
    Check(Eval("GO").Contains("\r\n120\r\n"),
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
    Check(Eval("GO").Contains("\r\n6\r\n"),
        "FOCAL program: FOR + DO group containing FOR counts 3x2 = 6");
    // DO group: DO 2 runs all of group 2, then returns.
    Eval("ERASE");
    Eval("1.10 DO 2");
    Eval("1.20 TYPE 9,!");
    Eval("1.30 QUIT");
    Eval("2.10 TYPE 1,!");
    Eval("2.20 TYPE 2,!");
    Check(Ordered(Eval("GO"), "\r\n1\r\n", "2\r\n", "9\r\n"),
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
    Check(goGo.Contains("\r\n7\r\n") && !goGo.Contains("\r\n0\r\n"),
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
    Check(goGoto.Contains("\r\n7\r\n") && !goGoto.Contains("\r\n0\r\n"),
        "FOCAL program: GOTO 1.30 skips line 1.20");
    // IF (e), GOTO loop counts down to zero.
    Eval("ERASE");
    Eval("1.10 SET L=3");
    Eval("1.20 SET X=0");
    Eval("1.30 SET X=X+1");
    Eval("1.40 SET L=L-1");
    Eval("1.50 IF (L), GOTO 1.30");
    Eval("1.60 TYPE X,!");
    Check(Eval("GO").Contains("\r\n3\r\n"),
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
    Check(Eval("GO").Contains("\r\n3\r\n"),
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
    Check(go48.Contains("40411111110434445464748* "),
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
    Check(Eval("DO 1").Contains("\r\n1\r\n"),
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

    // --- M6.1: room and subscripted variables
    // (docs/focal-completion.md; CVIT/dusky semantics) ---
    Eval("ERASE");
    Eval("SET X=10");
    CheckFn("X(0)", 10);            // X and X(0) are one variable
    Eval("SET X(0)=11");
    CheckFn("X", 11);
    // A table, built and summed through FOR: unwritable in V0.5.
    Eval("FOR I=1,1,5 SET X(I)=I*I");
    CheckFn("X(4)", 16);
    Eval("SET S=0");
    Eval("FOR I=1,1,5 SET S=S+X(I)");
    CheckFn("S", 55);
    // Nested subscripts and a function inside a subscript: the
    // letter rides the stack across the inner evaluation.
    Eval("SET Y(2)=3");
    CheckFn("X(Y(2)+1)", 16);
    CheckFn("X(FABS(-2))", 4);
    // Negatives are ordinary keys, distinct from positives.
    Eval("SET X(-3)=99");
    CheckFn("X(-3)", 99);
    CheckFn("X(3)", 9);
    // Truncation is toward zero for both signs.
    Eval("SET X(2.9)=22");
    CheckFn("X(2)", 22);
    Eval("SET X(-2.9)=33");
    CheckFn("X(-2)", 33);
    // F is an ordinary variable next to the F-names.
    Eval("SET F=3");
    Eval("SET F(2)=7");
    CheckFn("F(2)+FABS(-2)", 9);
    CheckFn("F", 3);
    // A subscripted FOR variable: the frame holds the resolved
    // address, and the loop leaves it one step past the limit.
    Eval("SET T=0");
    Eval("FOR X(9)=1,1,4 SET T=T+X(9)");
    CheckFn("T", 10);
    CheckFn("X(9)", 5);
    // ASK into a subscript (the address survives the readline).
    Feed("ASK Q(3)", "42");
    CheckFn("Q(3)", 42);
    // A read creates a zeroed entry, exactly once. White-box:
    // the pool count word is at 0x0300 (docs/focal-completion.md).
    int PoolCount() => m.ReadByte(0x0300) | (m.ReadByte(0x0301) << 8);
    int before = PoolCount();
    CheckFn("W(1234)", 0);
    Check(PoolCount() == before + 1, "M6.1 read creates one pool entry");
    Eval("TYPE W(1234)");
    Check(PoolCount() == before + 1, "M6.1 second read creates nothing");
    // Subscript range: int16 edges work, beyond is ?OVF.
    CheckFn("X(32767)", 0);
    CheckFn("X(-32768)", 0);
    Check(Eval("TYPE X(100000)").Contains("?OVF"),
        "M6.1 subscript past int16 reports ?OVF");
    // ERASE is program only.
    Eval("ERASE");
    CheckFn("X(4)", 16);

    // Room: 101 lines stored, run, and round-tripped through
    // paper tape (V0.5 stopped at 64 records).
    Eval("SET N=0");
    for (int i = 1; i <= 99; i++) Eval($"1.{i:00} SET N=N+1");
    Eval("2.01 SET N=N+1");
    Eval("2.02 TYPE N,!");
    Check(Eval("GO").Contains("\r\n100\r\n"),
        "M6.1 101-line program runs end to end");
    var ptp3 = new MemoryStream();
    m.Ptp.Attach("big.foc", ptp3);
    Check(Eval("LIBRARY SAVE").Contains("101 LINES SAVED"),
        "M6.1 SAVE reports 101 lines");
    m.Ptp.Detach();
    Eval("ERASE");
    m.Ptr.Attach("big.foc", ptp3.ToArray());
    Check(Eval("LIBRARY LOAD").Contains("101 LINES LOADED"),
        "M6.1 LOAD reports 101 lines");
    m.Ptr.Detach();
    Eval("SET N=0");
    Check(Eval("GO").Contains("\r\n100\r\n"),
        "M6.1 round-tripped 101-line program runs");

    // Pool full is ?VAR, last because it fills the pool: the
    // FOR aborts to the prompt, old variables still read, and
    // even a creating read is refused cleanly.
    Check(Eval("FOR I=1,1,600 SET P(I)=I").Contains("?VAR"),
        "M6.1 full variable pool reports ?VAR");
    Check(PoolCount() == 512, "M6.1 pool stops at 512 entries");
    CheckFn("X(4)", 16);
    Check(Eval("TYPE P(6000)").Contains("?VAR"),
        "M6.1 creating read on a full pool reports ?VAR");

    // Lifetime is the machine's: the firmware clears neither
    // count nor pool, so RESET keeps both and BOOT empties both.
    m.Cpu.Reset();
    RunUntilPrompt();
    CheckFn("X(4)", 16);
    Check(PoolCount() == 512, "M6.1 RESET preserves pool and count");
    m.ClearRam();
    m.Cpu.Reset();
    RunUntilPrompt();
    Check(PoolCount() == 0, "M6.1 BOOT empties the pool");
    CheckFn("X(4)", 0);

    // --- M6.2: FITR/FSGN, ^, FRAN (docs/focal-completion.md;
    // CVIT precedent where Randall's FOCALs already decided) ---
    // FRAN first, while the machine is still cold from the BOOT
    // above: xorshift32 self-seeded to 0x9E3779B9 replays the
    // same sequence every cold start, so these are exact.
    CheckFn("FRAN()", 0.3166);
    CheckFn("FRAN()", 0.8757);
    CheckFn("FRAN(0)", 0.4833);     // argument tolerated, ignored
    CheckFn("FRAN()", 0.0059);
    CheckFn("FRAN()", 0.8992);
    // RESET preserves RAM, so the sequence continues, not replays.
    m.Cpu.Reset();
    RunUntilPrompt();
    CheckFn("FRAN()", 0.9748);
    // Distribution sanity: 200 more, all in [0,1), essentially
    // all distinct at TYPE precision, mean near a half.
    var ranSeen = new System.Collections.Generic.HashSet<double>();
    double ranSum = 0; int ranOut = 0;
    for (int i = 0; i < 200; i++)
    {
        double r = EvalNumber("FRAN()");
        if (r < 0 || r >= 1) ranOut++;
        ranSeen.Add(r); ranSum += r;
    }
    Check(ranOut == 0, "M6.2 FRAN stays in [0,1) for 200 calls");
    Check(ranSeen.Count >= 180, $"M6.2 FRAN is not stuck ({ranSeen.Count} distinct of 200)");
    Check(ranSum / 200 > 0.4 && ranSum / 200 < 0.6, $"M6.2 FRAN mean near a half ({ranSum / 200})");

    // FITR: toward zero, full range, no int16 anywhere near it.
    CheckFn("FITR(0)", 0);
    CheckFn("FITR(0.9999)", 0);
    CheckFn("FITR(-0.9999)", 0);
    CheckFn("FITR(2.99)", 2);
    CheckFn("FITR(-2.99)", -2);      // FOCAL-71's own sample
    CheckFn("FITR(-2)", -2);
    CheckFn("FITR(123456.75)", 123456);
    CheckFn("FITR(1048576.75)", 1048576);
    CheckFn("FITR(16777216)", 16777216);       // 2^24, mantissa's edge
    CheckFn("FITR(1073741824)", 1073741824);   // 2^30, already integral
    CheckFn("FITR(-1073741824)", -1073741824);
    CheckFn("FITR(2^40)", Math.Pow(2, 40));
    // A differential table against the host's truncation.
    string[] itrCases = { "3.14159", "-3.14159", "99.5", "-99.5", "0.5", "-0.5",
        "1234.5678", "-1234.5678", "65535.9", "-65535.9", "7", "-7", "100000.25" };
    int itrFailures = 0;
    foreach (var c in itrCases)
    {
        double want = Math.Truncate(double.Parse(c, System.Globalization.CultureInfo.InvariantCulture));
        if (Math.Abs(EvalNumber($"FITR({c})") - want) > 0.0001) itrFailures++;
    }
    Check(itrFailures == 0, "M6.2 FITR differential table (13 cases vs host truncation)");

    // FSGN: CVIT's f_sgn, zero for zero -- not FOCAL-69's 1.
    CheckFn("FSGN(0)", 0);
    CheckFn("FSGN(-5)", -1);
    CheckFn("FSGN(0.001)", 1);
    CheckFn("FSGN(FITR(-0.5))", 0);

    // ^: CVIT's shape. Right-associative, tighter than * and /,
    // unary minus looser, integer exponent truncated toward zero.
    CheckFn("2^10", 1024);
    CheckFn("2^3^2", 512);           // 2^(3^2), not (2^3)^2
    CheckFn("(2^3)^2", 64);
    CheckFn("-2^2", -4);             // -(2^2)
    CheckFn("(-2)^2", 4);
    CheckFn("(-2)^3", -8);
    CheckFn("2*3^2", 18);
    CheckFn("2^3*4", 32);
    CheckFn("2^-2", 0.25);
    CheckFn("2^2.9", 4);             // exponent truncates, FOCAL-69 style
    CheckFn("2^-2.9", 0.25);
    CheckFn("4^0.5", 1);             // no fractional exponents: 4^0
    CheckFn("0^0", 1);
    CheckFn("0^5", 0);
    CheckFn("5^0", 1);
    CheckFn("1^32767", 1);           // by squaring, not by patience
    CheckFn("(-1)^32767", -1);
    CheckFn("2^30", 1073741824);
    CheckFn("10^9", 1000000000);
    CheckFn("3^-2", 1.0 / 9);
    CheckFn("FABS(-2)^2", 4);        // CVIT's verified probe
    Eval("SET X(2)=3");
    CheckFn("X(2)^3", 27);
    CheckFn("2^X(2)", 8);
    // Error paths ride the plumbing and abort a running program.
    Check(Eval("TYPE 0^-1").Contains("?DIV0"), "M6.2 0^-1 reports ?DIV0");
    Check(Eval("TYPE 2^1000").Contains("?OVF"), "M6.2 2^1000 reports ?OVF");
    Check(Eval("TYPE 2^-1000").Contains("?UNF"), "M6.2 2^-1000 reports ?UNF, not ?OVF on the way up");
    Check(Eval("TYPE 0.5^-1000").Contains("?OVF"), "M6.2 0.5^-1000 reports ?OVF");
    Check(Eval("TYPE 2^100000").Contains("?OVF"), "M6.2 exponent past int16 reports ?OVF (CVIT clamps; flagged)");
    Check(Eval("TYPE 2^-32768").Contains("?UNF"), "M6.2 exponent -32768 works as 32768 unsigned");
    Eval("ERASE");
    Eval("1.10 TYPE 1,!");
    Eval("1.20 TYPE 0^-1,!");
    Eval("1.30 TYPE 99,!");
    string abortRun = Eval("GO");
    Check(abortRun.Contains("?DIV0") && !abortRun.Contains("\r\n99\r\n"),
        "M6.2 power error aborts a running program");
    // Unknown F-names: M6.2 pinned the old behaviour (variable
    // F, rest unread); M6.4 ruled that a silent wrong answer, so
    // the pin now holds CVIT's ?FUN. The old expectation was the
    // bug, not a contract.
    Eval("SET F=3");
    Check(Eval("TYPE FZZZ(2)").Contains("?FUN"),
        "M6.4 FZZZ(2) is ?FUN, not variable F (M6.2 pin updated)");
    Eval("SET F(2)=7");
    CheckFn("F(2)+FITR(2.9)+FSGN(-1)", 8);

    // The new pieces together: a table of cubes through
    // subscripts and ^, summed. Unwritable two milestones ago.
    Eval("ERASE");
    Eval("1.10 FOR I=1,1,5 SET X(I)=I^3");
    Eval("1.20 SET S=0");
    Eval("1.30 FOR I=1,1,5 SET S=S+X(I)");
    Eval("1.40 TYPE S,!");
    Check(Eval("GO").Contains("\r\n225\r\n"), "M6.2 cubes table sums to 225");

    // Dice from a cold start: FITR(FRAN()*6)+1 ten times is a
    // known sequence (2 6 3 1 6 6 5 6 4 5), so the program's
    // answer is exact, and BOOT replaying the sequence is the
    // point being tested.
    m.ClearRam();
    m.Cpu.Reset();
    RunUntilPrompt();
    Eval("1.10 SET S=0");
    Eval("1.20 FOR I=1,1,10 SET S=S+FITR(FRAN()*6)+1");
    Eval("1.30 TYPE S,!");
    Check(Eval("GO").Contains("\r\n44\r\n"), "M6.2 cold-start dice: ten rolls sum to 44");
    // --- M6.3: COMMENT, richer ASK, DEC TYPE % format.
    // MODIFY is out by Randall's ruling (docs/focal-completion.md).
    string FeedOut(params string[] lines)
    {
        int st = sb.Length; Feed(lines);
        return sb.ToString().Substring(st);
    }
    // The bug M6.3 smoked out: print_number clobbered SI, so a
    // number first in a TYPE list lost the rest of the line.
    Check(Eval("TYPE 1,2,3").Contains("\r\n1 2 3* "),
        "M6.3 TYPE list with a number first prints every item");
    Check(!Eval("COMMENT HELLO THERE").Contains("?"), "M6.3 COMMENT direct is silent");
    Check(!Eval("C SHORTHAND").Contains("?"), "M6.3 C abbreviation works");
    Eval("ERASE");
    Eval("1.10 COMMENT TABLE OF NOTHING");
    Eval("1.20 FOR I=1,1,3 COMMENT BODY");
    Eval("1.30 DO 2");
    Eval("1.40 TYPE 9,!");
    Eval("1.50 QUIT");
    Eval("2.10 C IN GROUP");
    Eval("2.20 TYPE 2,!");
    Check(Ordered(Eval("GO"), "\r\n2\r\n", "9\r\n"),
        "M6.3 comments in FOR body and DO group do not break flow");
    Check(Eval("WRITE").Contains("1.10 COMMENT TABLE OF NOTHING"),
        "M6.3 comment text survives WRITE");
    var ptpC = new MemoryStream();
    m.Ptp.Attach("c.foc", ptpC);
    Eval("LIBRARY SAVE");
    m.Ptp.Detach();
    Eval("ERASE");
    m.Ptr.Attach("c.foc", ptpC.ToArray());
    Eval("LIBRARY LOAD");
    m.Ptr.Detach();
    Check(Eval("WRITE").Contains("COMMENT TABLE OF NOTHING"),
        "M6.3 comment text survives LIBRARY tape round trip");
    string askOut = FeedOut("ASK \"YEAR \",Y,\"MONTH \",M(2)", "2026", "2+3");
    Check(askOut.Contains("YEAR 2026") && askOut.Contains("MONTH 2+3"),
        "M6.3 ASK prompt strings print, no default prompt");
    CheckFn("Y", 2026);
    CheckFn("M(2)", 5);
    Feed("A \"N \"N", "7");
    CheckFn("N", 7);
    string bareAsk = FeedOut("ASK B", "7.5");
    Check(bareAsk.Contains("? 7.5"), "M6.3 bare ASK keeps the old ? prompt");
    CheckFn("B", 7.5);
    Feed("ASK P,Q,R", "1", "2", "3");
    CheckFn("P*100+Q*10+R", 123);
    Eval("ERASE");
    Eval("1.10 ASK X");
    Eval("1.20 TYPE 99,!");
    string askAbort = FeedOut("GO", "1/0");
    Check(askAbort.Contains("?DIV0") && !askAbort.Contains("\r\n99\r\n"),
        "M6.3 ASK expression error aborts the program");
    Check(Eval("TYPE %8.04,3.5").Contains("\r\n    3.5000* "),
        "M6.3 %8.04 pads four left, four right");
    Check(Eval("TYPE -3.5").Contains("\r\n-   3.5000* "),
        "M6.3 format retained across commands, minus in sign column");
    Check(Eval("TYPE %6.02,123.456").Contains("\r\n  123.46* "),
        "M6.3 %6.02 rounds at the last printed digit");
    Check(Eval("TYPE %4.02,9.999").Contains("\r\n 10.00* "),
        "M6.3 rounding up across a digit boundary fits");
    Check(Eval("TYPE %4.02,99.999").Contains("\r\n XX.XX* "),
        "M6.3 rounding up past the field is Xs, not truncation");
    Check(Eval("TYPE %8.04,2^60").Contains("\r\n XXXX.XXXX* "),
        "M6.3 huge value in a small field is Xs");
    Check(Eval("TYPE %8.04,-(2^60)").Contains("\r\n-XXXX.XXXX* "),
        "M6.3 negative overflow keeps its sign");
    Check(Eval("T %1.0 FSGN(2.78)").Contains("\r\n 1* "),
        "M6.3 DEC comma-less format, %1.0, no point");
    Check(Eval("TYPE %4.04,0.5").Contains("\r\n .5000* "),
        "M6.3 all-fraction field has no integer digit");
    Check(Eval("TYPE %8.04,0").Contains("\r\n    0.0000* "),
        "M6.3 zero keeps one integer digit and trailing zeros");
    Check(Eval("TYPE %6.02,1,%8.04,2,!").Contains("    1.00     2.0000"),
        "M6.3 format can change mid-list");
    Check(Eval("TYPE %20.04,1").Contains("\r\n?\r\n"),
        "M6.3 field past DEC 19 is an error");
    Check(Eval("TYPE %4.05,1").Contains("\r\n?\r\n"),
        "M6.3 more fractional digits than total is an error");
    Check(Eval("TYPE %,1").Contains("\r\n?\r\n"),
        "M6.3 % alone (DEC E format) is not yet, and says so");
    Eval("TYPE %6.02");
    Eval("ERASE");
    Eval("1.10 TYPE 3.5,!");
    Check(Eval("GO").Contains("\r\n    3.50\r\n"),
        "M6.3 bare format line is retained into GO");
    Eval("ERASE");
    Eval("1.10 COMMENT N AND N SQUARED, ALIGNED");
    Eval("1.20 FOR I=1,1,3 TYPE %3.00,I,%5.00,I^2,!");
    string table = Eval("GO");
    Check(table.Contains("\r\n   1      1\r\n") && table.Contains("\r\n   3      9\r\n"),
        "M6.3 % table columns align");
    Check(Eval("TYPE %0,3.5").Contains("\r\n3.5000* "),
        "M6.3 %0 restores bare legacy format");
    Eval("TYPE %6.02");
    m.Cpu.Reset();
    RunUntilPrompt();
    Check(Eval("TYPE 3.5").Contains("\r\n    3.50* "),
        "M6.3 RESET preserves the retained format");
    m.ClearRam();
    m.Cpu.Reset();
    RunUntilPrompt();
    Check(Eval("TYPE 3.5").Contains("\r\n3.5000* "),
        "M6.3 BOOT restores bare legacy, not DEC %8.04");

    // --- M6.4: no silent wrong answers (Randall's choice over
    // full semicolons + three-way IF). Roots: an unknown factor
    // was zero, trailing text was unread, and a ? did not abort
    // a running program. RAM was just cleared above: empty pool,
    // legacy format, FRAN unseeded.
    string Out(string cmd)
    {
        string r = Eval(cmd);
        int i = r.IndexOf('\n');
        return i >= 0 ? r.Substring(i + 1) : r; // past the echo
    }
    bool Err(string cmd) => Out(cmd).Contains("?");
    // TYPE $: empty, then creation order, subscripts, format.
    Check(Out("TYPE $") == "* ", "M6.6 (M6.4 check, CVIT manners) TYPE $ on an empty pool prints nothing at all");
    Eval("SET X=1");
    Eval("SET X(3)=9");
    Eval("SET X(-3)=99");
    Eval("SET A=2.5");
    Check(Out("TYPE $") == "X=1\r\nX(3)=9\r\nX(-3)=99\r\nA=2.5000\r\n* ",
        "M6.4 TYPE $ dumps the pool in creation order, negative subscript and all");
    Check(Out("TYPE $,7").EndsWith("A=2.5000\r\n7* "),
        "M6.4 $ is an ordinary TYPE item");
    Check(Out("TYPE %6.02,$").Contains("X=    1.00\r\n"),
        "M6.4 TYPE $ values use the retained % format");
    Eval("TYPE %0");
    // FRAN() survived the death of the silent zero factor, cold
    // sequence exact; FABS() did not.
    Check(Out("TYPE FRAN()").Contains("0.3166"), "M6.4 FRAN() empty parens, cold value");
    Check(Out("TYPE FRAN( )").Contains("0.8757"), "M6.4 FRAN( ) with spaces");
    Check(Err("TYPE FABS()"), "M6.4 FABS() is ?, only FRAN takes no argument");
    // E literals, and E the variable.
    CheckFn("1E2", 100);
    CheckFn("6.02E2", 602);
    CheckFn(".5E2", 50);
    CheckFn("1E+3", 1000);
    CheckFn("15E-1", 1.5);
    CheckFn("1E-3", 0.001);
    CheckFn("2.5E2+50", 300);
    CheckFn("0E999", 0);
    Eval("SET E=5");
    CheckFn("E", 5);
    CheckFn("2*E", 10);
    Check(Err("TYPE 2E") && Err("TYPE 2E+") && Err("TYPE 1E2E3"),
        "M6.4 2E / 2E+ / 1E2E3 are ?, E after digits is the exponent");
    Check(Out("TYPE 1E999").Contains("?OVF") && Out("TYPE 1E9999").Contains("?OVF"),
        "M6.4 huge E exponent is ?OVF, no hang, no wrap");
    Check(Out("TYPE 1E-999").Contains("?UNF"), "M6.4 1E-999 is ?UNF");
    // ! and # as items, byte-exact; the old ,! unchanged.
    Check(Out("TYPE 1,!") == "1\r\n* ", "M6.4 TYPE 1,! (bare integer since 2026-12-11; the ,! bytes themselves unchanged)");
    Check(Out("TYPE !") == "\r\n* ", "M6.4 TYPE ! is one blank line");
    Check(Out("TYPE !!!!") == "\r\n\r\n\r\n\r\n* ", "M6.4 !!!! is four");
    Check(Out("TYPE 1!,2") == "1\r\n2* ", "M6.4 TYPE 1!,2 keeps the 2");
    Check(Out("TYPE 1#,2") == "1\r2* ", "M6.4 # is CR alone, overprint");
    Check(Out("TYPE \"A\",!,\"B\"") == "A\r\nB* ", "M6.4 ! between strings");
    Check(Out("FOR I=1,3;TYPE I,!") == "1\r\n2\r\n3\r\n* ",
        "M6.4 FOR semicolon body, ,! inside it");
    // Brackets: matched, nested, mixed; mismatched is ?.
    CheckFn("[1+2]*<3+1>", 12);
    CheckFn("([<2>]+3)", 5);
    CheckFn("FABS([0-3])", 3);
    CheckFn("-[2]^2", -4);
    Check(Err("TYPE [1+2)") && Err("TYPE <1+2]") && Err("TYPE [1+2") && Err("TYPE X[2]"),
        "M6.4 mismatched/missing brackets and X[2] are ? (subscripts stay ())");
    // ?FUN and the variable F beside it.
    Eval("SET F=3");
    Eval("SET F(2)=7");
    Check(Out("TYPE FAB(2)").Contains("?FUN") && Out("TYPE FABSX(2)").Contains("?FUN")
        && Out("TYPE FABS (2)").Contains("?FUN"),
        "M6.4 FAB / FABSX / FABS (2) are ?FUN");
    CheckFn("F+F(2)+FABS(-2)", 12);

    // Semicolons: FOR's body separator only. Everywhere else the
    // rest of the line is ?, never dropped, and nothing stores.
    Check(Eval("FOR I=1,1,3; TYPE I").Contains("\r\n123* "),
        "M6.4 FOR three args, semicolon and space");
    Eval("SET C=0");
    Eval("FOR I=1,2;FOR J=1,2;SET C=C+1");
    CheckFn("C", 4);
    Eval("SET A=41");
    // M6.5 updated the next two: full semicolons are built, so
    // what M6.4 pinned as loud ? is now the language working.
    Check(Out("SET A=1;TYPE A") == "1* ",
        "M6.6 (was M6.4 ?, M6.5 CRLFs) SET A=1;TYPE A: SET silent, TYPE no final CRLF (rulings 2026-12-11)");
    CheckFn("A", 1);
    Check(Eval("FOR I=1,3;SET A=I;TYPE A").Contains("\r\n123* "),
        "M6.5 (was M6.4 ?) a second ; in a FOR body is the body chain's");
    Check(Err("FOR I=1,3") && Err("FOR I=1,3;"), "M6.4 FOR with no body is ?");
    // DEC three-way IF was distinguishable by the missing comma
    // and ? in M6.4; M6.5 built it (the real checks are below).
    // Empty program: taken direct jumps run nothing, quietly.
    Eval("ERASE");
    Check(!Err("IF (1) 1.10,1.20,1.30") && !Err("IF (0) 1.10,1.20,1.30") && !Err("IF (-1) 1.10,1.20,1.30"),
        "M6.5 (was M6.4 ?) DEC three-way IF exists; missing lines are quiet");
    Check(Err("IF (1) TYPE 5") && !Err("IF (1),") && !Err("IF (1),1.10"),
        "M6.5 IF (1) TYPE 5 still ?; IF (1), is all-blank, ,1.10 a blank first target");
    Check(Out("IF (0), TYPE 6") == "* ", "M6.4 false IF still skips quietly");
    // The sweep: every one of these used to print or store
    // something plausible, or nothing at all.
    string[] loud = {
        "TYPE 1.2.3", "TYPE 12A", "TYPE 2**3", "TYPE 2+*3", "TYPE 2+",
        "SET A=", "SET A 5", "SET 1=5", "TYPE (1+2))", "TYPE 1 2",
        "TYPE \"OPEN", "TYPE .", "TYPE +5", "TYPE 2(3)", "TYPE X(2",
        "TYPE FABS(2", "TYPE ]", "TYPE 1,;2", "XYZ", // M6.5: TYPE 1;TYPE 2 left the sweep, it is legal now
        "GO XYZ", "GO 1.10 XYZ", "DO", "DO 1.10 XYZ", "WRITE XYZ",
        "WRITE 1 XYZ", "ERASE 1 XYZ", "LIBRARY LOAD XYZ", "LIBRARY SAVE 1 XYZ",
        "LIBRARY FROB", "RETURN XYZ", "QUIT XYZ", "ASK", "ASK !",
        "FOR I=1 3 TYPE I", "1.123 TYPE 1", "0 TYPE 1", "0.00 TYPE 1",
        "999.10 TYPE 1", "1. TYPE 1", "TYPE %6.02;5",
    };
    var quiet = new List<string>();
    foreach (string cmd in loud) if (!Err(cmd)) quiet.Add(cmd);
    Check(quiet.Count == 0,
        $"M6.4 sweep: {loud.Length} silent cases are all loud" + (quiet.Count > 0 ? " (still quiet: " + string.Join(" | ", quiet) + ")" : ""));
    Eval("TYPE %0"); // the sweep's %6.02;5 retained its format before the ?
    // ASK answers are one expression, whole line.
    Eval("SET B=41");
    Check(FeedOut("ASK B", "7 GARBAGE").Contains("\r\n?\r\n"),
        "M6.4 ASK answer with trailing garbage is ?");
    CheckFn("B", 41);
    FeedOut("ASK B", "");
    CheckFn("B", 41);
    // Overlong stored lines: ? and nothing stored; 62 fits.
    Eval("ERASE");
    Check(Err("1.10 COMMENT " + new string('X', 60)), "M6.4 line past 62 characters is ?");
    Check(!Eval("WRITE").Contains("COMMENT"), "M6.4 overlong line stored nothing");
    Eval("1.10 COMMENT " + new string('X', 54));
    Check(Eval("WRITE").Contains("1.10 COMMENT"), "M6.4 exactly 62 characters stores");
    // A ? in a stored line aborts the program, like ?OVF always did.
    Eval("ERASE");
    Eval("1.10 TYPE 1,!");
    Eval("1.20 SET A=1 XYZ"); // M6.5: was SET A=1;TYPE 2, which is legal now
    Eval("1.30 TYPE 99,!");
    string synAbort = Eval("GO");
    Check(synAbort.Contains("?") && !synAbort.Contains("\r\n99\r\n"),
        "M6.4 syntax ? aborts a running program");
    Eval("1.20 XYZ");
    string unkAbort = Eval("GO");
    Check(unkAbort.Contains("?") && !unkAbort.Contains("\r\n99\r\n"),
        "M6.4 unknown command aborts a running program");
    Eval("1.20 TYPE FZZZ(2),!");
    string funAbort = Eval("GO");
    Check(funAbort.Contains("?FUN") && !funAbort.Contains("\r\n99\r\n"),
        "M6.4 ?FUN aborts a running program");
    // A bad line number on tape stops the LOAD (it used to index
    // the seen-bitmap into other RAM).
    Eval("ERASE");
    m.Ptr.Attach("bad.foc", System.Text.Encoding.ASCII.GetBytes("9999.10 SET A=1\r\n1.10 SET A=2\r\n"));
    string badTape = Eval("LIBRARY LOAD");
    Check(badTape.Contains("?") && badTape.Contains("0 LINES LOADED"),
        "M6.4 bad line number on tape stops LOAD loudly");
    m.Ptr.Detach();
    // Good citizen: E literals, brackets, FOR ;, %, $ together.
    Eval("ERASE");
    Eval("1.10 FOR I=1,4;SET X(I)=[I+1]*1.5E1");
    Eval("1.20 SET S=0");
    Eval("1.30 FOR I=1,4;SET S=S+<X(I)>");
    Eval("1.40 TYPE %8.02,S,!");
    Eval("1.50 TYPE %0,$");
    string citizen = Eval("GO");
    Check(citizen.Contains("210.00") && citizen.Contains("S=210\r\n") && citizen.Contains("X(4)=75\r\n"),
        "M6.4 E literals + brackets + FOR ; + % + $ in one program");

    Check(Out("TYPE 1,,2,") == "1 2* ",
        "M6.4 repeated/trailing TYPE commas eaten, CVIT manners");
    Check(!Err("COMMENT SEMICOLONS; AND [BRACKETS) ARE FINE HERE"),
        "M6.4 COMMENT still owns its whole line");
    Check(Eval("IF (1),FOR I=1,2;TYPE I").Contains("\r\n12* "),
        "M6.4 FOR ; body inside an IF body");
    Eval("ERASE");
    Eval("255.99 TYPE 1,!");
    Eval("0.10 TYPE 2,!");
    Check(Eval("WRITE").Contains("255.99") && Eval("WRITE 0.10").Contains("0.10"),
        "M6.4 group 255 and 0.10 are in shape");
    Check(Out("TYPE 1E30/1E28") == "100* ", "M6.4 E literals at range");
    // --- M6.5: full semicolons + DEC three-way IF, calendar as
    // the acceptance probe. Precedent is CVIT (biscvit) unless a
    // check says otherwise; decisions in docs/focal-completion.md.
    // A statement ends at NUL or ';' only -- no implicit
    // separation, so M6.4's loud garbage stays loud.
    int Count(string t, string p)
    {
        int n = 0, i = 0;
        while ((i = t.IndexOf(p, i, StringComparison.Ordinal)) >= 0) { n++; i += p.Length; }
        return n;
    }
    Eval("ERASE"); Eval("TYPE %0");
    Check(Out("TYPE 1;TYPE 2;TYPE 3") == "123* ",
        "M6.6 (M6.5 chain, CVIT manners) TYPE prints no final CRLF, ; or end of line alike; the prompt rides");
    Check(Out(";; TYPE 4 ; ;") == "4* ",
        "M6.5 empty statements are free: leading ;;, trailing ;, spaces (CVIT)");
    Check(Out("TYPE \"A;B\";TYPE 5") == "A;B5* ",
        "M6.5 a semicolon inside a string is literal");
    Check(Err("SET A=1 TYPE A") && Err("TYPE 1 2;TYPE 3") && Err("SET A=1;2"),
        "M6.5 no implicit separation: M6.4 garbage is still ? inside a chain");
    Eval("SET B=0");
    Check(Out("SET B=1;TYPE 1/0;SET B=2").Contains("?DIV0"),
        "M6.5 an error mid-chain aborts the chain");
    CheckFn("B", 1); // earlier effects stand, later ones never ran
    Eval("1.10 SET A=2;SET A=A*3;TYPE A,!");
    Eval("1.20 COMMENT HARMLESS;ERASE");
    Eval("1.30 TYPE 7,!");
    string chainRun = Eval("GO");
    Check(Ordered(chainRun, "\r\n6\r\n", "7\r\n") && Eval("WRITE").Contains("1.30"),
        "M6.5 stored chain runs; COMMENT owns its semicolons (the ;ERASE hazard, exact shape)");
    Check(FeedOut("ASK \"N \"N;TYPE N*2", "21").Contains("\r\n42* "),
        "M6.5 ASK in a chain, remainder handed back from ask_line");
    string strictAns = FeedOut("ASK N;TYPE 9", "7;8");
    Check(strictAns.Contains("?") && !strictAns.Contains("9* "),
        "M6.5 an ASK answer is still one expression, whole line: 7;8 is ?");
    Check(Out("TYPE %6.02;TYPE 3.5") == "    3.50* ",
        "M6.5 bare % format in a chain: retained, no blank line");
    Eval("TYPE %0"); Eval("SET Y=2026"); Eval("SET D=26");
    Check(Out("TYPE \" \"D\", \"Y!") == " 26, 2026\r\n* ",
        "M6.5 TYPE adjacency: strings against variables, the calendar's T \" \"D\", \"Y!");
    Check(Ordered(Out("WRITE;TYPE 8"), "1.10", "\r\n8* "),
        "M6.5 WRITE is a proper chain statement, not CVIT's silent eat");
    Check(Out("ERASE 1;TYPE 8").Contains("8* ") && !Eval("WRITE").Contains("1.10"),
        "M6.5 ERASE chains too");
    m.Ptr.Detach(); m.Ptp.Detach();
    string unmL = Out("LIBRARY LOAD;TYPE 8");
    string unmS = Out("LIBRARY SAVE;TYPE 8");
    Check(unmL.Contains("?") && !unmL.Contains("8* ") && unmS.Contains("?") && !unmS.Contains("8* "),
        "M6.5 unmounted LIBRARY ? aborts the chain (it used to carry on)");
    m.Ptr.Attach("t.foc", System.Text.Encoding.ASCII.GetBytes("1.10 TYPE 3,!\r\n"));
    Check(Ordered(Out("LIBRARY LOAD;TYPE 8"), "1 LINES LOADED\r\n8* "),
        "M6.5 LOAD chains: remainder parked while tape lines own the buffer");
    m.Ptr.Detach();
    m.Ptr.Attach("bad.foc", System.Text.Encoding.ASCII.GetBytes("9999.10 SET A=1\r\n"));
    string badChain = Out("LIBRARY LOAD;TYPE 8");
    Check(badChain.Contains("?") && !badChain.Contains("8* "),
        "M6.5 a bad tape line aborts the LOAD chain too, not just the LOAD");
    m.Ptr.Detach();
    var saveMs = new MemoryStream(); m.Ptp.Attach("t.foc", saveMs);
    Check(Ordered(Out("LIBRARY SAVE;TYPE 8"), "1 LINES SAVED\r\n8* "),
        "M6.5 SAVE chains");
    // WRITE and SAVE inside a program give current_line back
    // (M6.4 residual; without the fix line 1.20 never runs).
    Eval("ERASE");
    Eval("1.10 WRITE"); Eval("1.20 TYPE 9,!"); Eval("2.10 TYPE 0,!");
    Check(Ordered(Eval("GO"), "\r\n9\r\n", "0\r\n"),
        "M6.5 WRITE inside a program preserves current_line");
    Eval("1.10 LIBRARY SAVE");
    Check(Ordered(Eval("GO"), "LINES SAVED", "\r\n9\r\n", "0\r\n"),
        "M6.5 LIBRARY SAVE inside a program preserves current_line");
    m.Ptp.Detach();

    // DO: exact line, remainders per depth, missing is a no-op.
    Eval("ERASE");
    Eval("2.10 TYPE 1,!"); Eval("2.20 TYPE 2,!"); Eval("2.30 TYPE 3,!");
    string doLine = Out("DO 2.20;TYPE 8");
    Check(doLine == "2\r\n8* ",
        "M6.5 DO line is EXACTLY that line (was: that line and everything after), chain continues");
    Check(Out("DO 2.25;TYPE 8") == "8* " && Out("DO 9;TYPE 8") == "8* ",
        "M6.5 DO of a missing line or group is a quiet no-op");
    Eval("ERASE");
    Eval("2.10 DO 3.10;TYPE 2,!"); Eval("3.10 TYPE 1,!");
    Check(Out("DO 2.10;TYPE 3") == "1\r\n2\r\n3* ",
        "M6.5 nested DO remainders: each depth parks its own");
    Eval("2.10 QUIT");
    Check(!Out("DO 2.10;TYPE 8").Contains("8* "),
        "M6.5 QUIT inside a DO stops the outer chain");
    Eval("2.10 RETURN;TYPE 0,!");
    string retRem = Out("DO 2.10;TYPE 8");
    Check(retRem == "8* ",
        "M6.5 RETURN's own remainder is unreachable; the caller's chain runs");
    Eval("ERASE");
    Eval("2.10 GO 2.30"); Eval("2.20 TYPE 0,!"); Eval("2.30 TYPE 3,!");
    string doPast = Out("DO 2.10;TYPE 8");
    Check(doPast == "8* ",
        "M6.5 a jump past a DO line's key ends the DO (CVIT one-sided HI)");
    Eval("ERASE"); Eval("SET A=0");
    Eval("2.10 SET A=A+1"); Eval("2.20 I (A-3) 2.10;R");
    Eval("DO 2.20");
    CheckFn("A", 3); // a jump earlier runs back up to the key
    // IF inside a DO group: the calendar's month-name shape.
    Eval("ERASE"); Eval("SET M=2");
    Eval("1.10 DO 7;TYPE 9,!"); Eval("1.20 QUIT");
    Eval("7.01 I (1-M) 7.02;T \"JAN\";R");
    Eval("7.02 I (2-M) 7.03;T \"FEB\";R");
    Eval("7.03 T \"MAR\"");
    string grpIf = Eval("GO");
    Check(grpIf.Contains("FEB") && grpIf.Contains("FEB9\r\n") && !grpIf.Contains("JAN") && !grpIf.Contains("MAR"),
        "M6.5 three-way IF inside a DO group, RETURN in a chain, caller continues");

    // GO and flow.
    Eval("ERASE");
    Eval("1.10 TYPE 0,!"); Eval("1.20 TYPE 7,!");
    string goDirect = Out("GO 1.20");
    Check(goDirect == "7\r\n* ",
        "M6.5 direct GO line RUNS the program (M6.4 residual, CVIT manners)");
    Check(Out("GO 1.15") == "7\r\n* " && !Err("GO 99.99"),
        "M6.5 GO to a missing line falls to the next; G 99.99 exits quietly");
    Eval("1.10 GO 1.30;TYPE 0,!"); Eval("1.30 TYPE 7,!"); Eval("1.20 TYPE 0,!");
    string goRem = Eval("GO");
    Check(goRem.Contains("\r\n7\r\n") && !goRem.Contains("\r\n0\r\n"),
        "M6.5 GO's ; remainder is unreachable");
    Check(!Out("QUIT;TYPE 8").Contains("8* "),
        "M6.5 QUIT's remainder is unreachable");
    Eval("ERASE");
    Eval("1.10 FOR I=1,9;TYPE I,!;GO 1.30");
    Eval("1.20 TYPE 0,!"); Eval("1.30 TYPE 7,!");
    string forGo = Eval("GO");
    Check(forGo.Contains("\r\n1\r\n7\r\n* "),
        "M6.5 GO in a FOR body abandons the loop at once");
    Eval("ERASE");
    Eval("1.10 DO 2;TYPE 9,!"); Eval("1.20 QUIT");
    Eval("2.10 FOR I=1,9;TYPE I,!;RETURN");
    string forRet = Eval("GO");
    Check(forRet.Contains("\r\n1\r\n9\r\n* "),
        "M6.5 RETURN in a FOR body abandons loop and group together");

    // FOR: pre-test zero-trip (CVIT/DEC), body a full chain.
    Eval("ERASE");
    Check(Eval("FOR I=1,3;SET A=I*10;TYPE A,!").Contains("\r\n10\r\n20\r\n30\r\n* "),
        "M6.5 FOR body is a multi-statement chain");
    Eval("SET C=0"); Eval("SET D=0");
    Eval("FOR I=1,2;FOR J=1,2;SET C=C+1;SET D=D+1");
    CheckFn("C+D", 8); // nested FOR eats the rest, chain and all
    Eval("SET I=99");
    Check(!Out("FOR I=1,0;TYPE 8").Contains("8* "),
        "M6.5 zero-trip FOR: FOR I=1,0 runs no body (November 2026 needs it)");
    CheckFn("I", 1); // left at its start
    Check(!Out("FOR I=1,-1,3;TYPE 8").Contains("8* "),
        "M6.5 zero-trip with a negative step too");
    Eval("FOR I=1,3;SET A=I");
    CheckFn("I", 4); // normal exit: first value past the limit
    Check(Count(Out("FOR I=1,1,1;TYPE I,!"), "1\r\n") == 1,
        "M6.5 FOR I=1,1,1 still runs exactly once");
    Eval("SET C=0");
    Eval("FOR I=1,0,3;SET C=C+1;SET I=I+1");
    CheckFn("C", 3); // step 0 loops until the body moves I (CVIT; the hang is not tested)
    Check(Count(Out("FOR I=1,9;TYPE 1/0"), "?DIV0") == 1,
        "M6.5 an error in a FOR body abandons the loop, once");

    // IF, legacy nonzero form beside the new one.
    Check(Out("IF (1),TYPE 1;TYPE 2") == "12* ",
        "M6.5 nonzero IF body is the rest of the line, a full chain");
    Check(Out("IF (0),TYPE 1;TYPE 2") == "* ",
        "M6.5 false IF skips the whole rest of the line");
    Eval("SET X=1");
    Check(Out("IF X,TYPE 5") == "5* ",
        "M6.5 IF X,TYPE 5: parentheses not required, legacy shape intact");

    // Three-way IF.
    Eval("ERASE");
    Eval("1.10 IF (X) 1.20,1.30,1.40");
    Eval("1.15 TYPE 0,!;QUIT");
    Eval("1.20 TYPE 1,!;QUIT");
    Eval("1.30 TYPE 2,!;QUIT");
    Eval("1.40 TYPE 3,!;QUIT");
    Eval("SET X=-5"); string ifNeg = Eval("GO");
    Eval("SET X=0"); string ifZero = Eval("GO");
    Eval("SET X=5"); string ifPos = Eval("GO");
    Check(ifNeg.Contains("\r\n1\r\n* ") && ifZero.Contains("\r\n2\r\n* ") && ifPos.Contains("\r\n3\r\n* "),
        "M6.5 three-way IF: negative, zero, positive each take their line");
    Eval("1.10 I (X) 1.20,1.30;TYPE 8,!;QUIT");
    Eval("SET X=5");
    Check(Eval("GO").Contains("\r\n8\r\n"),
        "M6.5 fewer targets: a positive with no third falls through to the chain");
    Eval("1.10 I (X) ,,1.40;TYPE 8,!;QUIT");
    string blankLead = Eval("GO");
    Eval("SET X=-5"); string blankFall = Eval("GO");
    Check(blankLead.Contains("\r\n3\r\n") && blankFall.Contains("\r\n8\r\n"),
        "M6.5 blank leading targets ,,1.40, and a selected blank falls through");
    Eval("1.10 I (X) 0,1.30,;TYPE 8,!;QUIT");
    string zeroTgt = Eval("GO");
    Eval("SET X=0"); string zeroSel = Eval("GO");
    Check(zeroTgt.Contains("\r\n8\r\n") && zeroSel.Contains("\r\n2\r\n"),
        "M6.5 0 is a blank target; a trailing comma is fine");
    Eval("1.10 I (1) ,,2"); Eval("2.10 TYPE 7,!;QUIT"); Eval("2.20 TYPE 0,!");
    Check(Eval("GO").Contains("\r\n7\r\n"),
        "M6.5 group target lands on the group's first line");
    Eval("1.10 I (1) ,,1.35;TYPE 0,!");
    string ifMiss = Eval("GO");
    Check(ifMiss.Contains("\r\n3\r\n") && !ifMiss.Contains("\r\n0\r\n"),
        "M6.5 missing target line falls to the next, quietly; taken remainder unreachable");
    Check(Out("IF (1) ,,1.40") == "3\r\n* ",
        "M6.5 a taken direct three-way IF runs the program");
    Check(Out("IF (0) 1.20,,1.40;TYPE 8") == "8* ",
        "M6.5 direct fall-through continues the chain");
    Eval("SET X=5");
    Check(Out("IF X 1.20,,1.40") == "3\r\n* ",
        "M6.5 three-way without parentheses: IF X 1.20,,1.40");
    Check(Err("IF (1) 999.10,1.10,1.10") && Err("IF (1) 1.10,1.20,1.30,1.40")
        && Err("IF (1) 1.10 XYZ") && Err("IF (1);TYPE 5") && Err("IF (1)") && Err("IF (1) 1.123"),
        "M6.5 every target validated before the jump; a fourth, garbage, or none is ?");
    Eval("ERASE");
    Eval("1.10 FOR I=1,9;TYPE I,!;I (I-2) ,,1.30");
    Eval("1.20 TYPE 0,!"); Eval("1.30 TYPE 7,!");
    string forIf = Eval("GO");
    Check(forIf.Contains("\r\n1\r\n2\r\n3\r\n7\r\n* "),
        "M6.5 a taken three-way IF in a FOR body abandons the loop; blanks fall through it");

    Eval("ERASE"); Eval("SET A=0");
    Eval("2.10 SET A=A+1");
    Eval("FOR I=1,3;DO 2.10;SET A=A+10");
    CheckFn("A", 33); // DO remainder parked and restored every iteration
    Eval("ERASE");
    Eval("1.10 IF (1),GO 1.30;TYPE 0,!");
    Eval("1.20 TYPE 0,!"); Eval("1.30 TYPE 7,!");
    string ifGo = Eval("GO");
    Check(ifGo.Contains("\r\n7\r\n") && !ifGo.Contains("\r\n0\r\n"),
        "M6.5 flow out of a legacy IF body: the chain after GO never runs");
    Eval("ERASE");
    Eval("1.10 TYPE 0,!"); Eval("1.20 TYPE 7,!;QUIT");
    string forDirect = Out("FOR I=1,9;GO 1.20");
    Check(forDirect == "7\r\n* " && Count(forDirect, "7\r\n") == 1,
        "M6.5 GO in a direct FOR body runs the program once and abandons the loop");
    Eval("ERASE");
    Eval("2.10 ASK \"N \"N;TYPE N+1,!");
    Check(FeedOut("DO 2.10;TYPE 8", "41").Contains("\r\n42\r\n8* "),
        "M6.5 ASK chain inside a DO, caller remainder intact after it");

    // The calendar, CVIT's fd/calendar.fo via tapes/calendar.foc:
    // one mechanical adaptation (55 one-digit-step targets gained
    // their zero; Ruddy reads 4.1 as step 1 by Randall's ruling,
    // CVIT as 4.10), nothing else. M6.6, Randall's two rulings of
    // 2026-12-11: SET went silent, then "TYPE goes CVIT manners"
    // (no final CRLF) -- so 5.20's end-of-line pad space pads
    // instead of breaking, and the whole grid holds. His third
    // ruling that day, after the V1.0 commit -- "Bare integers
    // in the language, CVIT style" -- took the last delta: the
    // cells are the three characters the program always meant,
    // and day number 46350 is 46350, not 4.00006350.0000.
    // Pinned row by row, captured bytes.
    string FeedBig(params string[] lines)
    {
        int st = sb.Length;
        foreach (var line in lines) m.Console.FeedInput(line + "\r");
        int steps = 0;
        while (steps < 80_000_000)
        {
            m.Cpu.Run(10000); steps += 10000;
            string t = sb.ToString();
            int idx = t.IndexOf("* ", mark, StringComparison.Ordinal);
            if (idx >= 0) { mark = idx + 2; break; }
        }
        return sb.ToString().Substring(st);
    }
    string calPath = File.Exists("tapes/calendar.foc") ? "tapes/calendar.foc"
        : Path.Combine(Path.GetDirectoryName(Path.GetFullPath(args[1]))!, "..", "tapes", "calendar.foc");
    Eval("ERASE");
    m.Ptr.Attach("calendar.foc", File.ReadAllBytes(calPath));
    Check(Eval("LIBRARY LOAD").Contains("90 LINES LOADED"),
        "M6.5 calendar tape loads whole: 90 lines, splice header skipped");
    m.Ptr.Detach();
    string nov = FeedBig("GO", "1", "2026", "11", "0");
    Check(nov.Contains("   NOVEMBER 2026\r\n") && nov.Contains(" 29 30\r\n") && !nov.Contains(" 31")
        && Count(nov, "   \r\n") == 0,
        "M6.5 calendar November 2026: 30 days, the 1st a Sunday, zero blank cells (zero-trip FOR)");
    Check(nov.Contains("  1  2  3  4  5  6  7\r\n")
        && nov.Contains("  8  9 10 11 12 13 14\r\n")
        && nov.Contains(" 15 16 17 18 19 20 21\r\n")
        && nov.Contains(" 22 23 24 25 26 27 28\r\n")
        && nov.Contains(" 29 30\r\n") && nov.Contains("BYE"),
        "M6.6 calendar November, CVIT TYPE manners: the whole grid holds, single digits padded in row; 0 says BYE");
    string oct = FeedBig("GO", "1", "2026", "10", "0");
    Check(oct.Contains("   OCTOBER 2026\r\n")
        && oct.Contains("              1  2  3\r\n")
        && oct.Contains("  4  5  6  7  8  9 10\r\n")
        && oct.Contains(" 11 12 13 14 15 16 17\r\n")
        && oct.Contains(" 25 26 27 28 29 30 31\r\n"),
        "M6.6 calendar October 2026, CVIT manners: 31 days, the 1st a Thursday, four blank cells in the first row (14 spaces), every row holds");
    string date = FeedBig("GO", "3", "2026", "11", "26", "0");
    Check(date.Contains("THURSDAY, NOVEMBER 26, 2026\r\n")
        && date.Contains("DAY NUMBER 46350\r\n"),
        "M6.5 calendar date: Thursday, November 26, 2026, day number 46350 whole (bare integers, 2026-12-11)");
    string diff = FeedBig("GO", "4", "2026", "10", "12", "2026", "11", "26", "0");
    string rev = FeedBig("GO", "4", "2026", "11", "26", "2026", "10", "12", "0");
    Check(diff.Contains("DIFFERENCE 45 DAYS\r\n") && rev.Contains("DIFFERENCE -45 DAYS\r\n"),
        "M6.6 calendar between: 45 days, and -45 reversed with the minus in place (CVIT manners)");
    Check(FeedBig("GO", "3", "2026", "13", "0").Contains("?BAD DATE"),
        "M6.5 calendar refuses month 13 and returns to the menu");
    string year = FeedBig("GO", "2", "2026", "0");
    Check(Ordered(year, "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE", "JULY",
            "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER")
        && year.Contains("   DECEMBER 2026\r\n") && year.Contains(" 27 28 29 30 31\r\n") && year.Contains("BYE"),
        "M6.5 calendar whole year: FOR M=1,12;D 10, twelve months in order");

    // --- M6.6: the finish (Randall, 2026-12-11: "SET goes
    // silent, finish with docs and V1.0"). The SET delta was
    // verified by whole-transcript capture, not by re-blessing
    // checks: the post-SET battery transcript is the baseline
    // with exactly 2047 CRLF pairs deleted and no other byte
    // moved, and the banner delta is exactly 7 substitutions of
    // FOCAL/86 V0.5 -> V1.0 (docs/focal-completion.md). Three
    // checks moved, above. What is new here is acceptance:
    // programs the finished language should simply carry.
    Check(sb.ToString().StartsWith("FOCAL/86 V1.0\r\n* "),
        "M6.6 banner is FOCAL/86 V1.0");
    Check(Out("SET A=5") == "* ",
        "M6.6 direct SET is silent: readline's CRLF, then the prompt");
    Check(Out("SET A=1/0").Contains("?DIV0") && Err("SET A=1 XYZ"),
        "M6.6 SET errors are unchanged by the silence: ?DIV0, and ? for garbage");
    CheckFn("A", 5); // neither error stored anything

    // TYPE goes CVIT manners (Randall, 2026-12-11, second ruling
    // of the day): no final CRLF, and the prompt prints no CRLF
    // of its own either -- CVIT's main_loop exactly (biscvit
    // scripts/focal.py: s_prompt is "*", h_type just returns).
    // Whole-transcript proof, like SET: the post-TYPE battery
    // transcript is the 412-PASS one with exactly 661 CRLF pairs
    // deleted and no other byte moved (docs/focal-completion.md).
    // 28 checks moved, above. Errors keep Ruddy's door (no
    // leading CRLF; CVIT's messages lead with one) -- pinned.
    Check(Out("TYPE 5") == "5* ",
        "M6.6 direct TYPE 5: no final CRLF, the prompt rides the line (CVIT)");
    Check(Out("TYPE 5!") == "5\r\n* ",
        "M6.6 TYPE 5! is the newline, asked for");
    Check(Out("TYPE") == "* " && Out("TYPE %6.02") == "* ",
        "M6.6 bare TYPE and a format-only line are silent (CVIT)");
    Eval("TYPE %0");
    Check(Out("TYPE 1#") == "1\r* ",
        "M6.6 trailing # is CR alone, no CRLF after it");
    Check(Out("TYPE 1,1/0") == "1 ?DIV0\r\n* "
        && Out("TYPE 1 2") == "1?\r\n* ",
        "M6.6 error mid-TYPE: partial output stands, ? where it fell, error ends in CRLF (Ruddy's door, not CVIT's leading CRLF)");
    Eval("ERASE");
    Eval("1.10 TYPE 1");
    Eval("1.20 TYPE 2");
    Eval("1.30 TYPE \" END\"");
    Eval("1.40 QUIT");
    Check(Out("GO") == "12 END* ",
        "M6.6 stored TYPEs without ! continue the line across lines; QUIT hands the prompt the line");

    // Dullboy, the flock hello-world, bounded: five lines, not
    // the full haunting. Readline uppercases, as it always has.
    Eval("ERASE");
    Eval("1.10 COMMENT DULLBOY, BOUNDED FOR THE BATTERY");
    Eval("1.20 FOR I=1,5;DO 2");
    Eval("1.30 QUIT");
    Eval("2.10 TYPE \"ALL WORK AND NO PLAY MAKE JACK A DULL BOY.\",!");
    Check(Count(Eval("GO"), "ALL WORK AND NO PLAY MAKE JACK A DULL BOY.\r\n") == 5,
        "M6.6 dullboy: five lines exactly, QUIT keeps GO out of group 2");

    // A table program V0.5 could not write at all: the sieve.
    // Subscripted pool as the table, FOR with a computed step,
    // legacy IF bodies, a three-way IF for the row breaks, and
    // % fields -- and because SET is silent and the TYPEs chain
    // with ';', the grid simply holds, which is the point.
    Eval("ERASE");
    Eval("1.10 COMMENT SIEVE OF ERATOSTHENES TO 50");
    Eval("1.20 FOR I=2,50;SET P(I)=1");
    Eval("1.30 FOR I=2,7;DO 2");
    Eval("1.40 SET C=0;FOR I=2,50;DO 3");
    Eval("1.50 TYPE %0,\"PRIMES\",C,!");
    Eval("1.60 QUIT");
    Eval("2.10 IF (P(I)),FOR J=I*I,I,50;SET P(J)=0");
    Eval("3.10 IF (P(I)),DO 4");
    Eval("4.10 TYPE %4.00,I;SET C=C+1");
    Eval("4.20 IF (C-FITR(C/5)*5) 4.90,4.30,4.90");
    Eval("4.30 TYPE !");
    Eval("4.90 COMMENT");
    string sieve = Eval("GO");
    Check(sieve.Contains("    2    3    5    7   11\r\n")
        && sieve.Contains("   13   17   19   23   29\r\n")
        && sieve.Contains("   31   37   41   43   47\r\n")
        && sieve.Contains("PRIMES 15\r\n"),
        "M6.6 sieve to 50: 15 primes in %4.00 rows, grid holds");

    // Mandelbrot on the Forth battery's own ground
    // (scripts/forth_battery.py: fixed point scale 64, cap 20,
    // same escape test, same character map). The arithmetic is
    // integers well inside the 24-bit mantissa and the divisions
    // are by 32 and 64, so FITR makes FOCAL exact here, not
    // approximate: the grid must match the host model byte for
    // byte, the same model that verifies Forth. A same-grid
    // attempt failed on V0.5 quirks in December; the finished
    // language does not quirk -- the full 17x49 Forth grid ran
    // as an M6.6 probe, exact (about 205M emulator steps, some
    // 11 s, against a 2 s battery: disproportionate per build,
    // recorded in docs/focal-completion.md). The battery runs
    // the identical program at double step, 9x25.
    Eval("ERASE");
    Eval("1.10 COMMENT MANDELBROT, THE FORTH GRID: SCALE 64, CAP 20");
    Eval("1.20 FOR Y=64,-16,-64;DO 2");
    Eval("1.30 QUIT");
    Eval("2.10 FOR X=-128,8,64;DO 3");
    Eval("2.20 TYPE !");
    Eval("3.10 SET A=0;SET B=0;SET N=0");
    Eval("3.20 IF (N-20) 3.30,3.60,3.60");
    Eval("3.30 IF (FABS(A)-128) ,,3.60;IF (FABS(B)-128) ,,3.60");
    Eval("3.35 IF (A*A+B*B-16384) ,,3.60");
    Eval("3.40 SET T=FITR(A*B/32)+Y;SET A=FITR((A*A-B*B)/64)+X");
    Eval("3.50 SET B=T;SET N=N+1;GO 3.20");
    Eval("3.60 DO 4");
    Eval("4.10 IF (N-20) 4.20,,4.20;TYPE \"#\";RETURN");
    Eval("4.20 IF (N-2) ,4.30,4.30;TYPE \" \";RETURN");
    Eval("4.30 IF (N-4) ,4.40,4.40;TYPE \".\";RETURN");
    Eval("4.40 IF (N-6) ,4.50,4.50;TYPE \":\";RETURN");
    Eval("4.50 IF (N-9) ,4.60,4.60;TYPE \"-\";RETURN");
    Eval("4.60 IF (N-12) ,4.70,4.70;TYPE \"=\";RETURN");
    Eval("4.70 IF (N-16) ,4.80,4.80;TYPE \"+\";RETURN");
    Eval("4.80 TYPE \"*\";");
    int MCount(int cr, int ci)
    {
        int zr = 0, zi = 0, n = 0;
        while (true)
        {
            if (Math.Abs(zr) > 128 || Math.Abs(zi) > 128 || zr * zr + zi * zi > 16384 || n == 20) return n;
            int nzi = zr * zi / 32 + ci;        // C# int division truncates
            int nzr = (zr * zr - zi * zi) / 64 + cr; // toward zero, as FITR does
            zr = nzr; zi = nzi; n++;
        }
    }
    char MCh(int n) => n == 20 ? '#' : n < 2 ? ' ' : n < 4 ? '.' : n < 6 ? ':'
        : n < 9 ? '-' : n < 12 ? '=' : n < 16 ? '+' : '*';
    var grid = new StringBuilder();
    for (int ci = 64; ci >= -64; ci -= 16)
    {
        for (int cr = -128; cr <= 64; cr += 8) grid.Append(MCh(MCount(cr, ci)));
        grid.Append("\r\n");
    }
    Check(FeedBig("GO").Contains(grid.ToString()),
        "M6.6 Mandelbrot 9x25, scale 64 cap 20: byte-exact against the Forth battery's host model");

    // Text tapes are the compatibility contract: a V0.5-era
    // WRITE-format tape loads and runs under V1.0 unchanged
    // (the calendar tape above is the large witness).
    Eval("ERASE");
    m.Ptr.Attach("old.foc", Encoding.ASCII.GetBytes("1.10 SET A=6*7\r\n1.20 TYPE A,!\r\n"));
    Check(Eval("LIBRARY LOAD").Contains("2 LINES LOADED") && Eval("GO").Contains("\r\n42\r\n"),
        "M6.6 a V0.5-format text tape still loads and runs");
    m.Ptr.Detach();

    // --- Bare integers, CVIT style (Randall, 2026-12-11, third
    // ruling of the day, after the V1.0 commit; banner stays
    // V1.0, a bump is his call). Legacy TYPE (power-on / %0, $
    // included) prints an EXACTLY integral packed value with no
    // decimal point; non-integers keep four places exactly as
    // before -- integers only, no trailing-zero trim, though
    // CVIT's own fp_print trims (6 significant digits, automatic
    // E outside a fixed range; flagged in the docs, not taken).
    // %x.yz fields are untouched. Integral is decided on the
    // unpacked mantissa/exponent, never an epsilon and never the
    // rounded digits. Whole-transcript proof against edfbdb1:
    // 32,521 -> 28,571 bytes, exactly 790 x ".0000" deleted and
    // no other byte moved (the 9 remaining ".0000": three series
    // non-integers, four echoed inputs, two %8.04 fields);
    // sieve %4.00 rows and the Mandelbrot grid above are in that
    // transcript unchanged. BOOT first: clean pool, cold FRAN.
    m.ClearRam(); m.Cpu.Reset(); RunUntilPrompt();
    Check(Out("TYPE FRAN(),FRAN(),!") == "0.3166 0.8757\r\n* ",
        "bare: FRAN decimals keep four places, cold sequence intact");
    Check(Out("TYPE 0,-0,30,2026,-45,46350,!") == "0 0 30 2026 -45 46350\r\n* ",
        "bare: zero, -0 (no such packed value), and the calendar's numbers, no point");
    Check(Out("TYPE 1/3,2.5,0.5,-2.5,1E-3,0.00004,-0.00004,!")
            == "0.3333 2.5000 0.5000 -2.5000 0.0010 0.0000 -0.0000\r\n* ",
        "bare: non-integers keep four places exactly; a small one rounded to nothing is still 0.0000, sign and all");
    Check(Out("TYPE 99.99996,9.99996,9999.9999,!") == "100.0000 10.0000 10000\r\n* ",
        "bare: a non-integer that rounds onto an integer keeps its point; 9999.9999 is bare only because it IS 10000 in 24 bits");
    Check(Out("TYPE FLOG(1),FEXP(-10),!") == "0.0000 0.0000\r\n* ",
        "bare: series results are not exact zero and do not pretend to be");
    Check(Out("TYPE 2^40,!") == "1099511627776\r\n* "
            && Out("TYPE 1E30,!") == "1000000770626103479019923046400\r\n* "
            && Out("TYPE 1E38,!") == "100000027226471330128161896690050138112\r\n* ",
        "bare: large integers whole -- 2^40 exact, 1E30 and 1E38 the exact packed values, no E format invented");
    Check(Out("TYPE 8388608,-8388608,16777216,123456789,!") == "8388608 -8388608 16777216 123456800\r\n* "
            && Out("TYPE 1000000.5,2^-10,3/2,10/2,!") == "1000000.5000 0.0010 1.5000 5\r\n* ",
        "bare: mantissa edges and exponent signs; 1000000.5 is not integral and says so");
    Check(Out("TYPE FITR(-2.99),FITR(2.5),FSGN(0),FSQT(100),FCOS(0),!") == "-2 2 0 10 1\r\n* ",
        "bare: FITR/FSGN and exact function results");
    Check(Out("TYPE %6.02,30;TYPE !") == "   30.00\r\n* "
            && Out("TYPE %8.04,30;TYPE !") == "   30.0000\r\n* "
            && Out("TYPE %4.00,30;TYPE !") == "   30\r\n* "
            && Out("TYPE %0,30,2.5,!") == "30 2.5000\r\n* ",
        "bare: % fields untouched, explicit format always honored; %0 returns to bare-integer legacy");
    Eval("SET A=30;SET B=2.5;SET X(3)=-45");
    Check(Out("TYPE $") == "A=30\r\nB=2.5000\r\nX(3)=-45\r\n* ",
        "bare: $ dump mixed, legacy mode");
    Check(Out("TYPE %8.04,$") == "A=   30.0000\r\nB=    2.5000\r\nX(3)=-  45.0000\r\n* ",
        "bare: $ dump in a % field keeps the field, trailing zeros and all");
    Eval("TYPE %0");
    Check(Out("TYPE \"X=\",30,2.5,-45,!;SET A=0;TYPE -A,A*-1,0/5,!")
            == "X= 30 2.5000 -45\r\n0 0 0\r\n* ",
        "bare: mixed list against a string; no -0 by negation, multiplication or division either");
}



Console.WriteLine(failures == 0 ? "ALL TESTS PASSED" : $"{failures} TEST(S) FAILED");
return failures == 0 ? 0 : 1;
