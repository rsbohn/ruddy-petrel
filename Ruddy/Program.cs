using System.Runtime.InteropServices;
using System.Text;
using Ruddy;

// Ruddy Petrel operator console (docs/operator.md V0.1).
// Usage: ruddy --rom diag.rom --tapes ./tapes
//
// One background thread owns stdin. While the guest runs, bytes go to
// the guest console queue and byte 05h (Ctrl-E) requests a stop and is
// never delivered to the guest. While stopped, bytes are assembled
// into command lines.
//
// Terminal handling: stdin is read through a plain file stream, NOT
// Console.OpenStandardInput — .NET's console layer switches a tty to
// raw mode (ICANON/ECHO off) on its own schedule partway through a
// session, which changed the feel of interactive use mid-session
// (canonical line editing one minute, per-keystroke reads the next).
// Instead, when stdin is a tty, TermiosGuard puts it into raw mode
// (no canonical buffering, no local echo, ISIG kept so Ctrl-C still
// interrupts) before the first read and restores the original mode
// on exit. Behaviour is then the same from the first keystroke to
// the last: the guest echoes its own input, the operator console
// echoes in software, and Ctrl-E takes effect immediately.

string romPath = "diag.rom";
string tapeDir = "./tapes";
for (int i = 0; i < args.Length; i++)
{
    if (args[i] == "--rom" && i + 1 < args.Length) romPath = args[++i];
    else if (args[i] == "--tapes" && i + 1 < args.Length) tapeDir = args[++i];
    else { Console.Error.WriteLine($"ruddy: unknown or incomplete argument '{args[i]}'"); return 2; }
}
Directory.CreateDirectory(tapeDir);
tapeDir = Path.GetFullPath(tapeDir);

var machine = new Machine();
if (!File.Exists(romPath)) { Console.Error.WriteLine($"ruddy: ROM file not found: {romPath}"); return 2; }
machine.LoadRom(File.ReadAllBytes(romPath));

var outputLock = new object();
machine.Console.Output = b => { lock (outputLock) { Console.Out.Write((char)b); Console.Out.Flush(); } };

// Set the terminal mode before the first read and keep it for the
// whole session; restored on exit (see TermiosGuard below).
using var termios = TermiosGuard.TryInstall();
using var host = new HostInput(machine, OpenRawStdin(), termios is not null);
host.Start();

Console.WriteLine("Ruddy Petrel Simulator V0.1");

bool running = false;
while (true)
{
    if (!running)
    {
        Console.Write("ruddy> ");
        string? line = host.ReadOperatorLine();
        if (line == null) break; // stdin closed
        var parts = line.Trim().Split(' ', 3, StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length == 0) continue;
        string cmd = parts[0].ToUpperInvariant();
        string dev = parts.Length > 1 ? parts[1].ToUpperInvariant() : "";
        string arg = parts.Length > 2 ? parts[2].Trim() : "";

        switch (cmd)
        {
            case "HELP":
                Console.WriteLine("ATTACH PTR|PTP|YU56 file   DETACH PTR|PTP|YU56");
                Console.WriteLine("REWIND PTR|YU56       SHOW PTR|PTP|YU56|TAPES");
                Console.WriteLine("RESET   BOOT   CONTINUE   QUIT");
                break;
            case "QUIT":
                machine.Ptp.Detach(); machine.Ptr.Detach(); machine.Yu56.Detach();
                return 0;
            case "ATTACH" when dev == "PTR":
            {
                if (machine.Ptr.Mounted) { Console.WriteLine("PTR: already attached; DETACH first"); break; }
                if (!TryTapePath(arg, out string full, out string why)) { Console.WriteLine($"PTR: {why}"); break; }
                if (!File.Exists(full)) { Console.WriteLine($"PTR: no such tape: {arg}"); break; }
                try { machine.Ptr.Attach(arg, File.ReadAllBytes(full)); Console.WriteLine($"PTR: attached {arg}"); }
                catch (Exception ex) { Console.WriteLine($"PTR: {ex.Message}"); }
                break;
            }
            case "ATTACH" when dev == "PTP":
            {
                if (machine.Ptp.Mounted) { Console.WriteLine("PTP: already attached; DETACH first"); break; }
                if (!TryTapePath(arg, out string full, out string why)) { Console.WriteLine($"PTP: {why}"); break; }
                if (File.Exists(full)) { Console.WriteLine($"PTP: {arg} already exists; not overwritten"); break; }
                try
                {
                    var stream = new FileStream(full, FileMode.CreateNew, FileAccess.Write);
                    machine.Ptp.Attach(arg, stream);
                    Console.WriteLine($"PTP: attached {arg}");
                }
                catch (Exception ex) { Console.WriteLine($"PTP: {ex.Message}"); }
                break;
            }
            case "ATTACH" when dev == "YU56":
            {
                if (machine.Yu56.Mounted) { Console.WriteLine("YU56: already attached; DETACH first"); break; }
                if (!TryTapePath(arg, out string full, out string why)) { Console.WriteLine($"YU56: {why}"); break; }
                try
                {
                    var stream = new FileStream(full, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.Read);
                    machine.Yu56.Attach(arg, stream, writable: true);
                    Console.WriteLine($"YU56: attached {arg}");
                }
                catch (Exception ex) { Console.WriteLine($"YU56: {ex.Message}"); }
                break;
            }
            case "DETACH" when dev == "PTR": machine.Ptr.Detach(); Console.WriteLine("PTR: detached"); break;
            case "DETACH" when dev == "PTP": machine.Ptp.Detach(); Console.WriteLine("PTP: detached"); break;
            case "DETACH" when dev == "YU56": machine.Yu56.Detach(); Console.WriteLine("YU56: detached"); break;
            case "REWIND" when dev == "PTR": machine.Ptr.Rewind(); Console.WriteLine("PTR: rewound"); break;
            case "REWIND" when dev == "YU56": machine.Yu56.Rewind(); Console.WriteLine("YU56: rewound"); break;
            case "SHOW" when dev == "PTR":
                Console.WriteLine(machine.Ptr.Mounted
                    ? $"PTR: {machine.Ptr.MountedName}, position {machine.Ptr.Position}, read only{(machine.Ptr.Eof ? ", EOF" : "")}{(machine.Ptr.Error ? ", ERROR" : "")}"
                    : "PTR: not attached");
                break;
            case "SHOW" when dev == "PTP":
                Console.WriteLine(machine.Ptp.Mounted
                    ? $"PTP: {machine.Ptp.MountedName}, position {machine.Ptp.Position}{(machine.Ptp.Error ? ", ERROR" : "")}"
                    : "PTP: not attached");
                break;
            case "SHOW" when dev == "YU56":
                Console.WriteLine(machine.Yu56.Mounted
                    ? $"YU56: {machine.Yu56.MountedName}, block {machine.Yu56.BlockPosition}/{machine.Yu56.BlockCount}{(machine.Yu56.Bot ? ", BOT" : "")}{(machine.Yu56.Eot ? ", EOT" : "")}{(machine.Yu56.WriteProtected ? ", WRITE-PROTECTED" : "")}{(machine.Yu56.Error ? ", ERROR" : "")}"
                    : "YU56: not attached");
                break;
            case "SHOW" when dev == "TAPES":
                foreach (var f in Directory.GetFiles(tapeDir).OrderBy(x => x))
                    Console.WriteLine("  " + Path.GetFileName(f));
                break;
            case "RESET":
                machine.Cpu.Reset(); // preserves RAM, per spec
                Console.WriteLine("Reset (RAM preserved)");
                break;
            case "BOOT":
                machine.ClearRam();
                machine.Cpu.Reset();
                running = true;
                host.GuestRunning = true;
                break;
            case "CONTINUE":
                if (machine.Cpu.Halted) { Console.WriteLine("Guest is halted; BOOT to restart"); break; }
                running = true;
                host.GuestRunning = true;
                break;
            default:
                Console.WriteLine($"Unknown command: {line.Trim()} (try HELP)");
                break;
        }
    }
    else
    {
        // Run the guest in slices; HostInput watches for Ctrl-E.
        for (int slice = 0; slice < 200 && running; slice++)
        {
            machine.Cpu.Run(5000);
            if (machine.Cpu.Halted) { running = false; host.GuestRunning = false; Console.WriteLine("\nGuest halted"); }
            else if (host.StopRequested)
            {
                host.ClearStop();
                running = false; host.GuestRunning = false;
                Console.WriteLine("\nSimulation stopped");
            }
            else if (machine.Console.PendingInput == 0 && !machine.Ptr.Mounted)
            {
                Thread.Sleep(1); // idle guest polling with nothing to do
            }
        }
    }
}
machine.Ptp.Detach();
machine.Yu56.Detach();
return 0;

bool TryTapePath(string name, out string full, out string why)
{
    full = ""; why = "";
    if (string.IsNullOrWhiteSpace(name)) { why = "no filename given"; return false; }
    // V0.1: simple filenames only — no paths, traversal, or escapes.
    if (name != Path.GetFileName(name) || name.Contains("..")) { why = "simple filenames only in V0.1"; return false; }
    full = Path.Combine(tapeDir, name);
    return true;
}

// Read stdin as a plain file so .NET's console layer never manages
// the terminal mode (see the header comment). Falls back to the
// console stream if /dev/stdin cannot be opened.
static Stream OpenRawStdin()
{
    try { return new FileStream("/dev/stdin", FileMode.Open, FileAccess.Read, FileShare.Read); }
    catch { return Console.OpenStandardInput(); }
}

sealed class HostInput : IDisposable
{
    private readonly Machine _machine;
    private readonly Stream _input;
    private readonly bool _echo; // stdin is a tty in raw mode: echo operator input in software
    private readonly Queue<string> _lines = new();
    private readonly object _lock = new();
    private Thread? _thread;
    public volatile bool GuestRunning;
    public volatile bool StopRequested;
    private bool _eof;

    public HostInput(Machine machine, Stream input, bool echo)
    {
        _machine = machine;
        _input = input;
        _echo = echo;
    }

    public void Start()
    {
        _thread = new Thread(ReadLoop) { IsBackground = true };
        _thread.Start();
    }

    private void Echo(string s)
    {
        if (!_echo) return;
        Console.Out.Write(s);
        Console.Out.Flush();
    }

    private void ReadLoop()
    {
        var sb = new StringBuilder();
        bool afterCr = false; // swallow the LF of a CRLF pair
        try
        {
            int b;
            while ((b = _input.ReadByte()) >= 0)
            {
                if (GuestRunning)
                {
                    if (b == 0x05) { StopRequested = true; } // Ctrl-E: host only
                    else _machine.Console.FeedInput((byte)b);
                    continue;
                }
                // Operator console: bytes arrive one at a time (raw
                // mode), so line editing lives here, not in the tty.
                if (b == '\n' && afterCr) { afterCr = false; continue; }
                afterCr = b == '\r';
                if (b == '\r' || b == '\n')
                {
                    Echo("\n");
                    lock (_lock) { _lines.Enqueue(sb.ToString()); Monitor.PulseAll(_lock); }
                    sb.Clear();
                }
                else if (b == 0x7F || b == 0x08) // DEL / BS
                {
                    if (sb.Length > 0) { sb.Length--; Echo("\b \b"); }
                }
                else if (b == 0x15) // Ctrl-U: kill the line
                {
                    while (sb.Length > 0) { sb.Length--; Echo("\b \b"); }
                }
                else if (b == 0x04 && sb.Length == 0) // Ctrl-D on an empty line: EOF
                {
                    break;
                }
                else if (b >= 0x20 || b == '\t')
                {
                    sb.Append((char)b);
                    Echo(((char)b).ToString());
                }
                // other control bytes are ignored at the operator prompt
            }
        }
        catch { /* stdin gone */ }
        lock (_lock) { _eof = true; Monitor.PulseAll(_lock); }
    }

    public string? ReadOperatorLine()
    {
        lock (_lock)
        {
            while (_lines.Count == 0)
            {
                if (_eof) return null;
                Monitor.Wait(_lock, 250);
            }
            return _lines.Dequeue();
        }
    }

    public void ClearStop() => StopRequested = false;
    public void Dispose() { }
}

// Owns the terminal mode for stdin when it is a tty: raw mode
// (ICANON/ECHO off so the guest and the operator console do their
// own echo, IXON/IXOFF off so Ctrl-S/Ctrl-Q are ordinary bytes,
// ISIG left on so Ctrl-C still interrupts) from startup until exit,
// when the saved mode is restored — including on SIGINT/SIGTERM,
// via the signal registrations, and on ProcessExit as a backstop.
// A no-op when stdin is not a tty (pipes, the battery harness).
sealed class TermiosGuard : IDisposable
{
    private const int TCSANOW = 0;
    private const uint IXON = 0x0400, IXOFF = 0x1000;   // c_iflag, offset 0
    private const uint ICANON = 0x0002, ECHO = 0x0008;  // c_lflag, offset 12
    private const int CC_OFF = 17, VTIME = 5, VMIN = 6; // c_cc offsets

    [DllImport("libc", SetLastError = true)] private static extern int isatty(int fd);
    [DllImport("libc", SetLastError = true)] private static extern int tcgetattr(int fd, byte[] termios);
    [DllImport("libc", SetLastError = true)] private static extern int tcsetattr(int fd, int action, byte[] termios);

    private static byte[]? _saved;
    private readonly List<PosixSignalRegistration> _signals = new();
    private bool _disposed;

    private TermiosGuard() { }

    public static TermiosGuard? TryInstall()
    {
        try
        {
            if (isatty(0) != 1) return null;
            var original = new byte[60]; // glibc struct termios
            if (tcgetattr(0, original) != 0) return null;
            var raw = (byte[])original.Clone();
            uint iflag = BitConverter.ToUInt32(raw, 0);
            uint lflag = BitConverter.ToUInt32(raw, 12);
            BitConverter.GetBytes(iflag & ~(IXON | IXOFF)).CopyTo(raw, 0);
            BitConverter.GetBytes(lflag & ~(ICANON | ECHO)).CopyTo(raw, 12);
            raw[CC_OFF + VMIN] = 1;
            raw[CC_OFF + VTIME] = 0;
            if (tcsetattr(0, TCSANOW, raw) != 0) return null;
            _saved = original;
            var guard = new TermiosGuard();
            foreach (var sig in new[] { PosixSignal.SIGINT, PosixSignal.SIGTERM })
                guard._signals.Add(PosixSignalRegistration.Create(sig, _ => Restore()));
            AppDomain.CurrentDomain.ProcessExit += (_, _) => Restore();
            return guard;
        }
        catch { return null; } // no libc / not a Unix tty: run unguarded
    }

    private static void Restore()
    {
        var saved = _saved;
        if (saved is null) return;
        _saved = null;
        try { tcsetattr(0, TCSANOW, saved); } catch { }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        Restore();
        foreach (var s in _signals) s.Dispose();
    }
}
