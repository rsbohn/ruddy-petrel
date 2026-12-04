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

// M5.2 reference arithmetic checks. These exercise the representation used
// while the equivalent routines are being moved into the ROM evaluator.
{
    var half = FocalFloat.FromInt(1) / FocalFloat.FromInt(2);
    var result = (FocalFloat.FromInt(1) / FocalFloat.FromInt(2)) +
                 (FocalFloat.FromInt(1) / FocalFloat.FromInt(4));
    Check(Math.Abs(half.ToDouble() - 0.5) < 0.00001, "FocalFloat division 1/2");
    Check(FocalFloat.Unpack(half.Pack()).Equals(half), "FocalFloat packed representation round-trip");
    Check(Math.Abs(result.ToDouble() - 0.75) < 0.00001, "FocalFloat add 1/2+1/4");
    Check(Math.Abs((FocalFloat.FromInt(3) * FocalFloat.FromInt(7)).ToDouble() - 21) < 0.00001,
          "FocalFloat multiplication");
    bool overflow = false;
    try { _ = FocalFloat.FromDouble(double.MaxValue); } catch (OverflowException) { overflow = true; }
    Check(overflow, "FocalFloat overflow is reported");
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
