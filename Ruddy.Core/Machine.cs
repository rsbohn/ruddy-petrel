namespace Ruddy;

/// <summary>
/// Ruddy Petrel machine: 128 KiB RAM at 00000-1FFFF, 64 KiB ROM at
/// F0000-FFFFF, unmapped space between. Polled byte-wide devices on
/// ports 00/01 (console), 10/11/12 (PTR), 18/19/1A (PTP), per
/// docs/hardware.md V0.1. Status bits are provisional as documented.
/// </summary>
public sealed class Machine
{
    public const uint RamSize = 0x20000;          // 128 KiB
    public const uint RomBase = 0xF0000;
    public const uint RomSize = 0x10000;          // 64 KiB

    private readonly byte[] _ram = new byte[RamSize];
    private readonly byte[] _rom = new byte[RomSize];

    public Cpu8086 Cpu { get; }
    public ConsoleDevice Console { get; } = new();
    public PaperTapeReader Ptr { get; } = new();
    public PaperTapePunch Ptp { get; } = new();

    public Machine()
    {
        Cpu = new Cpu8086(this);
        Array.Fill(_rom, (byte)0xFF);
    }

    /// <summary>Load a ROM image. A full 64 KiB image loads at F0000;
    /// a shorter image is aligned to the top of the ROM space so the
    /// reset vector at FFFF0 is its last 16 bytes' start.</summary>
    public void LoadRom(byte[] image)
    {
        if (image.Length > RomSize) throw new ArgumentException("ROM image larger than 64 KiB");
        Array.Fill(_rom, (byte)0xFF);
        int offset = (int)RomSize - image.Length;
        Array.Copy(image, 0, _rom, offset, image.Length);
    }

    public void ClearRam() => Array.Clear(_ram);

    public byte ReadByte(uint phys)
    {
        phys &= 0xFFFFF;
        if (phys < RamSize) return _ram[phys];
        if (phys >= RomBase) return _rom[phys - RomBase];
        return 0xFF; // unmapped
    }

    public void WriteByte(uint phys, byte value)
    {
        phys &= 0xFFFFF;
        if (phys < RamSize) _ram[phys] = value;
        // ROM and unmapped writes are ignored.
    }

    public ushort ReadWord(uint phys) =>
        (ushort)(ReadByte(phys) | (ReadByte(phys + 1) << 8));

    public void WriteWord(uint phys, ushort value)
    {
        WriteByte(phys, (byte)value);
        WriteByte(phys + 1, (byte)(value >> 8));
    }

    public byte In(int port) => port switch
    {
        0x00 => Console.Status,
        0x01 => Console.ReadData(),
        0x10 => Ptr.Status,
        0x11 => Ptr.ReadData(),
        0x18 => Ptp.Status,
        _ => 0xFF,
    };

    public void Out(int port, byte value)
    {
        switch (port)
        {
            case 0x01: Console.WriteData(value); break;
            case 0x12: Ptr.Control(value); break;   // reserved in V0.1: no effect
            case 0x19: Ptp.WriteData(value); break;
            case 0x1A: Ptp.Control(value); break;   // reserved in V0.1: no effect
        }
    }
}

/// <summary>Host terminal as guest console. Input is a byte queue fed
/// by the host; output goes to a host callback (default: stdout).</summary>
public sealed class ConsoleDevice
{
    // Fed by the host input thread, drained by the CPU thread: every
    // access is locked. An unsynchronized Queue<byte> here corrupted
    // input under burst feeding (bytes lost, duplicated, or replayed
    // from earlier lines) — the host used to drip-feed one read() per
    // byte, which kept the race window too small to notice.
    private readonly Queue<byte> _input = new();
    private readonly object _inputLock = new();
    public Action<byte> Output { get; set; } = _ => { };
    public bool Error { get; private set; }

    public byte Status
    {
        get
        {
            byte s = 0;
            lock (_inputLock) { if (_input.Count > 0) s |= 0x01; } // input available
            s |= 0x02;                        // output ready (always, host terminal)
            if (Error) s |= 0x80;
            return s;
        }
    }

    public void FeedInput(byte b) { lock (_inputLock) _input.Enqueue(b); }
    public void FeedInput(string text) { lock (_inputLock) { foreach (char c in text) _input.Enqueue((byte)c); } }
    public int PendingInput { get { lock (_inputLock) return _input.Count; } }

    public byte ReadData() { lock (_inputLock) return _input.Count > 0 ? _input.Dequeue() : (byte)0; }
    public void WriteData(byte b) => Output(b);
}

/// <summary>Paper tape reader: a mounted byte stream. EOF is a status
/// bit, distinct from a zero byte in the stream.</summary>
public sealed class PaperTapeReader
{
    private byte[]? _data;
    public string? MountedName { get; private set; }
    public int Position { get; private set; }
    public bool Error { get; private set; }
    public bool Mounted => _data != null;
    public bool Eof => Mounted && Position >= _data!.Length;

    public byte Status
    {
        get
        {
            byte s = 0;
            if (Mounted && !Eof) s |= 0x01; // character available
            if (Mounted) s |= 0x02;         // mounted
            if (Eof) s |= 0x04;             // end of tape
            if (Error) s |= 0x80;
            return s;
        }
    }

    public void Attach(string name, byte[] data)
    {
        MountedName = name; _data = data; Position = 0; Error = false;
    }

    public void Detach() { MountedName = null; _data = null; Position = 0; Error = false; }

    public void Rewind() { if (Mounted) { Position = 0; Error = false; } }

    public byte ReadData()
    {
        if (!Mounted || Eof) return 0; // no advance; software must check status
        return _data![Position++];
    }

    public void Control(byte value) { /* reserved in V0.1 */ }
}

/// <summary>Paper tape punch: appends bytes to a host file through a
/// callback sink. A write with no tape mounted is discarded and sets
/// the error bit, per spec.</summary>
public sealed class PaperTapePunch
{
    private Stream? _sink;
    public string? MountedName { get; private set; }
    public long Position { get; private set; }
    public bool Error { get; private set; }
    public bool Mounted => _sink != null;

    public byte Status
    {
        get
        {
            byte s = 0;
            if (Mounted) s |= 0x01; // ready
            if (Mounted) s |= 0x02; // mounted
            if (Error) s |= 0x80;
            return s;
        }
    }

    public void Attach(string name, Stream sink)
    {
        MountedName = name; _sink = sink; Position = 0; Error = false;
    }

    public void Detach()
    {
        _sink?.Flush(); _sink?.Dispose();
        _sink = null; MountedName = null; Position = 0; Error = false;
    }

    public void WriteData(byte b)
    {
        if (!Mounted) { Error = true; return; } // discarded, per spec
        try { _sink!.WriteByte(b); Position++; }
        catch { Error = true; }
    }

    public void Flush() => _sink?.Flush();
    public void Control(byte value) { /* reserved in V0.1 */ }
}
