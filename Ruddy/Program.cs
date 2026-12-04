using System.Text;
using Ruddy;

// Ruddy Petrel operator console (docs/operator.md V0.1).
// Usage: ruddy --rom diag.rom --tapes ./tapes
//
// One background thread owns stdin. While the guest runs, bytes go to
// the guest console queue and byte 05h (Ctrl-E) requests a stop and is
// never delivered to the guest. While stopped, bytes are assembled
// into command lines. Note: on a canonical-mode terminal Ctrl-E only
// takes effect once the line is sent; that is a host-terminal limit,
// not a guest-visible behaviour.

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

using var host = new HostInput(machine);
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
                Console.WriteLine("ATTACH PTR|PTP file   DETACH PTR|PTP   REWIND PTR");
                Console.WriteLine("SHOW PTR|PTP|TAPES     RESET   BOOT   CONTINUE   QUIT");
                break;
            case "QUIT":
                machine.Ptp.Detach(); machine.Ptr.Detach();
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
            case "DETACH" when dev == "PTR": machine.Ptr.Detach(); Console.WriteLine("PTR: detached"); break;
            case "DETACH" when dev == "PTP": machine.Ptp.Detach(); Console.WriteLine("PTP: detached"); break;
            case "REWIND" when dev == "PTR": machine.Ptr.Rewind(); Console.WriteLine("PTR: rewound"); break;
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

sealed class HostInput : IDisposable
{
    private readonly Machine _machine;
    private readonly Queue<string> _lines = new();
    private readonly object _lock = new();
    private Thread? _thread;
    public volatile bool GuestRunning;
    public volatile bool StopRequested;
    private bool _eof;

    public HostInput(Machine machine) => _machine = machine;

    public void Start()
    {
        _thread = new Thread(ReadLoop) { IsBackground = true };
        _thread.Start();
    }

    private void ReadLoop()
    {
        var sb = new StringBuilder();
        try
        {
            int b;
            var input = Console.OpenStandardInput();
            while ((b = input.ReadByte()) >= 0)
            {
                if (GuestRunning)
                {
                    if (b == 0x05) { StopRequested = true; } // Ctrl-E: host only
                    else _machine.Console.FeedInput((byte)b);
                }
                else
                {
                    if (b == '\n')
                    {
                        lock (_lock) { _lines.Enqueue(sb.ToString()); Monitor.PulseAll(_lock); }
                        sb.Clear();
                    }
                    else if (b != '\r') sb.Append((char)b);
                }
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
