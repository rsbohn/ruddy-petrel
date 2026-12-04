namespace Ruddy;

/// <summary>
/// Intel 8086 CPU core, written for Ruddy Petrel. Covers the full
/// 8086 opcode map used by typical firmware (data movement, ALU,
/// shifts, string ops, control flow, stack, I/O, interrupts).
/// Cycle counts are approximate and not used for timing in V0.1.
/// </summary>
public sealed class Cpu8086
{
    private readonly Machine _m;

    public ushort AX, BX, CX, DX, SI, DI, BP, SP;
    public ushort CS, DS, SS, ES, IP;
    public ushort Flags;

    public bool Halted { get; private set; }

    public const ushort CF = 0x0001, PF = 0x0004, AF = 0x0010, ZF = 0x0040,
                        SF = 0x0080, TF = 0x0100, IF = 0x0200, DF = 0x0400, OF = 0x0800;

    public Cpu8086(Machine m) { _m = m; Reset(); }

    public void Reset()
    {
        CS = 0xFFFF; IP = 0x0000;
        DS = SS = ES = 0;
        AX = BX = CX = DX = SI = DI = BP = SP = 0;
        Flags = 0x0002; // reserved bit 1 reads as 1
        Halted = false;
    }

    private byte AL { get => (byte)AX; set => AX = (ushort)((AX & 0xFF00) | value); }
    private byte AH { get => (byte)(AX >> 8); set => AX = (ushort)((AX & 0x00FF) | (value << 8)); }
    private byte BL { get => (byte)BX; set => BX = (ushort)((BX & 0xFF00) | value); }
    private byte BH { get => (byte)(BX >> 8); set => BX = (ushort)((BX & 0x00FF) | (value << 8)); }
    private byte CL { get => (byte)CX; set => CX = (ushort)((CX & 0xFF00) | value); }
    private byte CH { get => (byte)(CX >> 8); set => CX = (ushort)((CX & 0x00FF) | (value << 8)); }
    private byte DL { get => (byte)DX; set => DX = (ushort)((DX & 0xFF00) | value); }
    private byte DH { get => (byte)(DX >> 8); set => DX = (ushort)((DX & 0x00FF) | (value << 8)); }

    private ushort GetReg16(int i) => i switch { 0 => AX, 1 => CX, 2 => DX, 3 => BX, 4 => SP, 5 => BP, 6 => SI, _ => DI };
    private void SetReg16(int i, ushort v)
    {
        switch (i) { case 0: AX = v; break; case 1: CX = v; break; case 2: DX = v; break; case 3: BX = v; break; case 4: SP = v; break; case 5: BP = v; break; case 6: SI = v; break; default: DI = v; break; }
    }
    private byte GetReg8(int i) => i switch { 0 => AL, 1 => CL, 2 => DL, 3 => BL, 4 => AH, 5 => CH, 6 => DH, _ => BH };
    private void SetReg8(int i, byte v)
    {
        switch (i) { case 0: AL = v; break; case 1: CL = v; break; case 2: DL = v; break; case 3: BL = v; break; case 4: AH = v; break; case 5: CH = v; break; case 6: DH = v; break; default: BH = v; break; }
    }
    private ushort GetSeg(int i) => i switch { 0 => ES, 1 => CS, 2 => SS, _ => DS };
    private void SetSeg(int i, ushort v) { switch (i) { case 0: ES = v; break; case 1: CS = v; break; case 2: SS = v; break; default: DS = v; break; } }

    private static uint Phys(ushort seg, ushort off) => (uint)(((seg << 4) + off) & 0xFFFFF);

    private byte Fetch8() { byte b = _m.ReadByte(Phys(CS, IP)); IP++; return b; }
    private ushort Fetch16() { byte lo = Fetch8(); byte hi = Fetch8(); return (ushort)(lo | (hi << 8)); }

    private void Push(ushort v) { SP -= 2; _m.WriteWord(Phys(SS, SP), v); }
    private ushort Pop() { ushort v = _m.ReadWord(Phys(SS, SP)); SP += 2; return v; }

    private bool GetFlag(ushort f) => (Flags & f) != 0;
    private void SetFlag(ushort f, bool on) { Flags = (ushort)(on ? Flags | f : Flags & ~f); Flags |= 0x0002; }

    private static bool Parity(byte b) { b ^= (byte)(b >> 4); b ^= (byte)(b >> 2); b ^= (byte)(b >> 1); return (b & 1) == 0; }

    private void SetSZP(uint result, bool is16)
    {
        uint mask = is16 ? 0xFFFFu : 0xFFu;
        uint sign = is16 ? 0x8000u : 0x80u;
        SetFlag(ZF, (result & mask) == 0);
        SetFlag(SF, (result & sign) != 0);
        SetFlag(PF, Parity((byte)result));
    }

    private uint Alu(int op, uint a, uint b, bool is16)
    {
        uint mask = is16 ? 0xFFFFu : 0xFFu;
        uint sign = is16 ? 0x8000u : 0x80u;
        uint r;
        switch (op)
        {
            case 0: // ADD
            case 2: // ADC
            {
                uint carry = (op == 2 && GetFlag(CF)) ? 1u : 0u;
                r = a + b + carry;
                SetFlag(CF, r > mask);
                SetFlag(AF, ((a ^ b ^ r) & 0x10) != 0);
                SetFlag(OF, ((~(a ^ b) & (a ^ r)) & sign) != 0);
                break;
            }
            case 5: // SUB
            case 7: // CMP
            case 3: // SBB
            {
                uint borrow = (op == 3 && GetFlag(CF)) ? 1u : 0u;
                r = a - b - borrow;
                SetFlag(CF, a < b + borrow);
                SetFlag(AF, ((a ^ b ^ r) & 0x10) != 0);
                SetFlag(OF, (((a ^ b) & (a ^ r)) & sign) != 0);
                break;
            }
            case 1: r = a | b; SetFlag(CF, false); SetFlag(OF, false); SetFlag(AF, false); break; // OR
            case 4: r = a & b; SetFlag(CF, false); SetFlag(OF, false); SetFlag(AF, false); break; // AND
            case 6: r = a ^ b; SetFlag(CF, false); SetFlag(OF, false); SetFlag(AF, false); break; // XOR
            default: r = a; break; // TEST handled as AND by caller mapping
        }
        r &= mask;
        SetSZP(r, is16);
        return r;
    }

    // ModRM decode state for the current instruction
    private int _mod, _reg, _rm;
    private uint _eaPhys;
    private ushort _eaSeg;
    private bool _eaIsReg;

    private void DecodeModRM(int? segOverride)
    {
        byte modrm = Fetch8();
        _mod = modrm >> 6; _reg = (modrm >> 3) & 7; _rm = modrm & 7;
        if (_mod == 3) { _eaIsReg = true; return; }
        _eaIsReg = false;
        ushort baseSeg; uint off;
        switch (_rm)
        {
            case 0: off = (uint)(BX + SI); baseSeg = DS; break;
            case 1: off = (uint)(BX + DI); baseSeg = DS; break;
            case 2: off = (uint)(BP + SI); baseSeg = SS; break;
            case 3: off = (uint)(BP + DI); baseSeg = SS; break;
            case 4: off = SI; baseSeg = DS; break;
            case 5: off = DI; baseSeg = DS; break;
            case 6:
                if (_mod == 0) { off = Fetch16(); baseSeg = DS; }
                else { off = BP; baseSeg = SS; }
                break;
            default: off = BX; baseSeg = DS; break;
        }
        if (_mod == 1) off += (uint)(sbyte)Fetch8();
        else if (_mod == 2) off += Fetch16();
        _eaSeg = segOverride.HasValue ? GetSeg(segOverride.Value) : baseSeg;
        _eaPhys = Phys(_eaSeg, (ushort)off);
    }

    private byte ReadRM8() => _eaIsReg ? GetReg8(_rm) : _m.ReadByte(_eaPhys);
    private ushort ReadRM16() => _eaIsReg ? GetReg16(_rm) : _m.ReadWord(_eaPhys);
    private void WriteRM8(byte v) { if (_eaIsReg) SetReg8(_rm, v); else _m.WriteByte(_eaPhys, v); }
    private void WriteRM16(ushort v) { if (_eaIsReg) SetReg16(_rm, v); else _m.WriteWord(_eaPhys, v); }

    private bool Condition(int cc) => cc switch
    {
        0 => GetFlag(OF), 1 => !GetFlag(OF),
        2 => GetFlag(CF), 3 => !GetFlag(CF),
        4 => GetFlag(ZF), 5 => !GetFlag(ZF),
        6 => GetFlag(CF) || GetFlag(ZF), 7 => !GetFlag(CF) && !GetFlag(ZF),
        8 => GetFlag(SF), 9 => !GetFlag(SF),
        10 => GetFlag(PF), 11 => !GetFlag(PF),
        12 => GetFlag(SF) != GetFlag(OF), 13 => GetFlag(SF) == GetFlag(OF),
        14 => GetFlag(ZF) || (GetFlag(SF) != GetFlag(OF)),
        _ => !GetFlag(ZF) && (GetFlag(SF) == GetFlag(OF)),
    };

    private void Interrupt(int n)
    {
        Push(Flags); Push(CS); Push(IP);
        SetFlag(IF, false); SetFlag(TF, false);
        IP = _m.ReadWord((uint)(n * 4));
        CS = _m.ReadWord((uint)(n * 4 + 2));
    }

    /// <summary>Execute one instruction. Returns false if halted.</summary>
    public bool Step()
    {
        if (Halted) return false;
        int? segOverride = null;
        int rep = 0; // 1 = REPE/REPZ (F3), 2 = REPNE (F2)
        byte op;
        while (true)
        {
            op = Fetch8();
            switch (op)
            {
                case 0x26: segOverride = 0; continue;
                case 0x2E: segOverride = 1; continue;
                case 0x36: segOverride = 2; continue;
                case 0x3E: segOverride = 3; continue;
                case 0xF3: rep = 1; continue;
                case 0xF2: rep = 2; continue;
                case 0xF0: continue; // LOCK: ignore
            }
            break;
        }

        // 8086 near conditional jumps (0F 80..8F).
        if (op == 0x0F)
        {
            byte cc = Fetch8();
            if (cc < 0x80 || cc > 0x8F) throw new InvalidOperationException($"Unimplemented 0F opcode {cc:X2}");
            short d = (short)Fetch16();
            if (Condition(cc & 0x0F)) IP = (ushort)(IP + d);
            return true;
        }

        // ALU immediate to accumulator: 04/05, 0C/0D, ..., 3C/3D
        if ((op & 0xC6) == 0x04)
        {
            int aluOp = (op >> 3) & 7;
            bool is16 = (op & 1) != 0;
            uint imm = is16 ? Fetch16() : Fetch8();
            uint acc = is16 ? AX : AL;
            uint r = Alu(aluOp, acc, imm, is16);
            if (aluOp != 7) { if (is16) AX = (ushort)r; else AL = (byte)r; }
            return true;
        }

        // ALU r/m <-> reg: opcodes 00-3B in the classic pattern
        if (op < 0x40 && (op & 0x04) == 0)
        {
            int aluOp = (op >> 3) & 7;
            bool is16 = (op & 1) != 0;
            bool dirToReg = (op & 2) != 0;
            DecodeModRM(segOverride);
            if (is16)
            {
                ushort reg = GetReg16(_reg);
                ushort rm = ReadRM16();
                uint r = Alu(aluOp, dirToReg ? reg : rm, dirToReg ? rm : reg, true);
                if (aluOp != 7)
                {
                    if (dirToReg) SetReg16(_reg, (ushort)r); else WriteRM16((ushort)r);
                }
            }
            else
            {
                byte reg = GetReg8(_reg);
                byte rm = ReadRM8();
                uint r = Alu(aluOp, dirToReg ? reg : rm, dirToReg ? rm : reg, false);
                if (aluOp != 7)
                {
                    if (dirToReg) SetReg8(_reg, (byte)r); else WriteRM8((byte)r);
                }
            }
            return true;
        }

        switch (op)
        {
            // Segment-register pushes/pops and misc single bytes in 00-3F gaps
            case 0x06: Push(ES); return true;
            case 0x07: ES = Pop(); return true;
            case 0x0E: Push(CS); return true;
            case 0x16: Push(SS); return true;
            case 0x17: SS = Pop(); return true;
            case 0x1E: Push(DS); return true;
            case 0x1F: DS = Pop(); return true;
            case 0x27: // DAA
            {
                ushort a = AL;
                if ((a & 0x0F) > 9 || GetFlag(AF)) { a += 6; SetFlag(AF, true); } else SetFlag(AF, false);
                if (a > 0x9F || GetFlag(CF)) { a += 0x60; SetFlag(CF, true); } else SetFlag(CF, false);
                AL = (byte)a; SetSZP(AL, false); return true;
            }
            case 0x2F: // DAS
            {
                int a = AL;
                bool cf = GetFlag(CF);
                if ((a & 0x0F) > 9 || GetFlag(AF)) { a -= 6; SetFlag(AF, true); } else SetFlag(AF, false);
                if (a > 0x9F || cf) { a -= 0x60; SetFlag(CF, true); } else SetFlag(CF, false);
                AL = (byte)a; SetSZP(AL, false); return true;
            }
            case 0x37: // AAA
                if ((AL & 0x0F) > 9 || GetFlag(AF)) { AX += 0x106; SetFlag(AF, true); SetFlag(CF, true); }
                else { SetFlag(AF, false); SetFlag(CF, false); }
                AL &= 0x0F; return true;
            case 0x3F: // AAS
                if ((AL & 0x0F) > 9 || GetFlag(AF)) { AX -= 0x106; SetFlag(AF, true); SetFlag(CF, true); }
                else { SetFlag(AF, false); SetFlag(CF, false); }
                AL &= 0x0F; return true;

            // INC/DEC reg16
            case >= 0x40 and <= 0x47: { ushort v = (ushort)(GetReg16(op & 7) + 1); SetIncDecFlags(v, true); SetReg16(op & 7, v); return true; }
            case >= 0x48 and <= 0x4F: { ushort v = (ushort)(GetReg16(op & 7) - 1); SetIncDecFlags(v, false); SetReg16(op & 7, v); return true; }
            // PUSH/POP reg16
            case >= 0x50 and <= 0x57: Push(GetReg16(op & 7)); return true;
            case >= 0x58 and <= 0x5F: SetReg16(op & 7, Pop()); return true;
            // Jcc rel8
            case >= 0x70 and <= 0x7F:
            {
                sbyte d = (sbyte)Fetch8();
                if (Condition(op & 0x0F)) IP = (ushort)(IP + d);
                return true;
            }
            // ALU imm to r/m (80/81/83)
            case 0x80: case 0x81: case 0x83:
            {
                bool is16 = op != 0x80;
                DecodeModRM(segOverride);
                uint imm;
                if (op == 0x80) imm = Fetch8();
                else if (op == 0x81) imm = Fetch16();
                else imm = (uint)(sbyte)Fetch8();
                if (is16)
                {
                    uint r = Alu(_reg, ReadRM16(), imm, true);
                    if (_reg != 7) WriteRM16((ushort)r);
                }
                else
                {
                    uint r = Alu(_reg, ReadRM8(), imm, false);
                    if (_reg != 7) WriteRM8((byte)r);
                }
                return true;
            }
            case 0x84: DecodeModRM(segOverride); { uint r = Alu(4, ReadRM8(), GetReg8(_reg), false); } return true; // TEST
            case 0x85: DecodeModRM(segOverride); { uint r = Alu(4, ReadRM16(), GetReg16(_reg), true); } return true;
            case 0x86: DecodeModRM(segOverride); { byte t = ReadRM8(); WriteRM8(GetReg8(_reg)); SetReg8(_reg, t); } return true; // XCHG
            case 0x87: DecodeModRM(segOverride); { ushort t = ReadRM16(); WriteRM16(GetReg16(_reg)); SetReg16(_reg, t); } return true;
            // MOV r/m <-> reg
            case 0x88: DecodeModRM(segOverride); WriteRM8(GetReg8(_reg)); return true;
            case 0x89: DecodeModRM(segOverride); WriteRM16(GetReg16(_reg)); return true;
            case 0x8A: DecodeModRM(segOverride); SetReg8(_reg, ReadRM8()); return true;
            case 0x8B: DecodeModRM(segOverride); SetReg16(_reg, ReadRM16()); return true;
            case 0x8C: DecodeModRM(segOverride); WriteRM16(GetSeg(_reg & 3)); return true;
            case 0x8D: // LEA
                DecodeModRM(segOverride);
                SetReg16(_reg, (ushort)(_eaPhys - ((uint)_eaSeg << 4)));
                return true;
            case 0x8E: DecodeModRM(segOverride); SetSeg(_reg & 3, ReadRM16()); return true;
            case 0x8F: DecodeModRM(segOverride); WriteRM16(Pop()); return true;
            // XCHG AX, reg
            case >= 0x91 and <= 0x97: { ushort t = AX; AX = GetReg16(op & 7); SetReg16(op & 7, t); } return true;
            case 0x90: return true; // NOP (also XCHG AX,AX)
            case 0x98: AX = (ushort)(sbyte)AL; return true; // CBW
            case 0x99: DX = GetFlag(SF) || (AX & 0x8000) != 0 ? (ushort)0xFFFF : (ushort)0; return true; // CWD
            case 0x9A: { ushort nip = Fetch16(); ushort ncs = Fetch16(); Push(CS); Push(IP); CS = ncs; IP = nip; } return true; // CALL far
            case 0x9B: return true; // WAIT
            case 0x9C: Push(Flags); return true;
            case 0x9D: Flags = (ushort)(Pop() | 0x0002); return true;
            case 0x9E: // SAHF
                Flags = (ushort)((Flags & 0xFF00) | (AH & 0xD5) | 0x0002); return true;
            case 0x9F: AH = (byte)(Flags & 0xD5); return true; // LAHF
            // MOV moffs
            case 0xA0: { ushort seg = segOverride.HasValue ? GetSeg(segOverride.Value) : DS; AL = _m.ReadByte(Phys(seg, Fetch16())); } return true;
            case 0xA1: { ushort seg = segOverride.HasValue ? GetSeg(segOverride.Value) : DS; AX = _m.ReadWord(Phys(seg, Fetch16())); } return true;
            case 0xA2: { ushort seg = segOverride.HasValue ? GetSeg(segOverride.Value) : DS; _m.WriteByte(Phys(seg, Fetch16()), AL); } return true;
            case 0xA3: { ushort seg = segOverride.HasValue ? GetSeg(segOverride.Value) : DS; _m.WriteWord(Phys(seg, Fetch16()), AX); } return true;
            // String ops
            case 0xA4: case 0xA5: case 0xA6: case 0xA7: case 0xAA: case 0xAB: case 0xAC: case 0xAD: case 0xAE: case 0xAF:
                DoStringOp(op, rep, segOverride); return true;
            case 0xA8: { uint r = Alu(4, AL, Fetch8(), false); } return true; // TEST AL,imm
            case 0xA9: { uint r = Alu(4, AX, Fetch16(), true); } return true;
            // MOV imm to reg
            case >= 0xB0 and <= 0xB7: SetReg8(op & 7, Fetch8()); return true;
            case >= 0xB8 and <= 0xBF: SetReg16(op & 7, Fetch16()); return true;
            // Shifts by imm8 (80186 form; harmless on 8086 code)
            case 0xC0: case 0xC1:
            {
                bool is16 = op == 0xC1;
                DecodeModRM(segOverride);
                int count = Fetch8() & 0x1F;
                DoShift(_reg, count, is16);
                return true;
            }
            case 0xC2: { ushort d = Fetch16(); IP = Pop(); SP += d; } return true; // RET imm
            case 0xC3: IP = Pop(); return true; // RET
            case 0xC4: DecodeModRM(segOverride); { ushort off = ReadRM16(); ushort seg = _m.ReadWord(_eaPhys + 2); SetReg16(_reg, off); ES = seg; } return true; // LES
            case 0xC5: DecodeModRM(segOverride); { ushort off = ReadRM16(); ushort seg = _m.ReadWord(_eaPhys + 2); SetReg16(_reg, off); DS = seg; } return true; // LDS
            case 0xC6: DecodeModRM(segOverride); WriteRM8(Fetch8()); return true;
            case 0xC7: DecodeModRM(segOverride); WriteRM16(Fetch16()); return true;
            case 0xCA: { ushort d = Fetch16(); IP = Pop(); CS = Pop(); SP += d; } return true; // RETF imm
            case 0xCB: IP = Pop(); CS = Pop(); return true; // RETF
            case 0xCC: Interrupt(3); return true;
            case 0xCD: Interrupt(Fetch8()); return true;
            case 0xCE: if (GetFlag(OF)) Interrupt(4); return true;
            case 0xCF: IP = Pop(); CS = Pop(); Flags = (ushort)(Pop() | 0x0002); return true; // IRET
            // Shifts by 1 or CL
            case 0xD0: case 0xD1: case 0xD2: case 0xD3:
            {
                bool is16 = (op & 1) != 0;
                DecodeModRM(segOverride);
                int count = op < 0xD2 ? 1 : CL & 0x1F;
                DoShift(_reg, count, is16);
                return true;
            }
            case 0xD4: // AAM
            {
                int imm = Fetch8(); if (imm == 0) { Interrupt(0); return true; }
                AH = (byte)(AL / imm); AL = (byte)(AL % imm); SetSZP(AL, false); return true;
            }
            case 0xD5: // AAD
            {
                int imm = Fetch8();
                AL = (byte)(AH * imm + AL); AH = 0; SetSZP(AL, false); return true;
            }
            case 0xD7: // XLAT
            {
                ushort seg = segOverride.HasValue ? GetSeg(segOverride.Value) : DS;
                AL = _m.ReadByte(Phys(seg, (ushort)(BX + AL)));
                return true;
            }
            // LOOP family / JCXZ
            case 0xE0: case 0xE1: case 0xE2: case 0xE3:
            {
                sbyte d = (sbyte)Fetch8();
                bool take;
                if (op == 0xE3) take = CX == 0;
                else
                {
                    CX--;
                    take = op switch { 0xE0 => CX != 0 && !GetFlag(ZF), 0xE1 => CX != 0 && GetFlag(ZF), _ => CX != 0 };
                }
                if (take) IP = (ushort)(IP + d);
                return true;
            }
            // IN/OUT immediate port
            case 0xE4: AL = _m.In(Fetch8()); return true;
            case 0xE5: { int p = Fetch8(); AX = (ushort)(_m.In(p) | (_m.In(p + 1) << 8)); } return true;
            case 0xE6: _m.Out(Fetch8(), AL); return true;
            case 0xE7: { int p = Fetch8(); _m.Out(p, AL); _m.Out(p + 1, AH); } return true;
            case 0xE8: { short d = (short)Fetch16(); Push(IP); IP = (ushort)(IP + d); } return true; // CALL rel
            case 0xE9: { short d = (short)Fetch16(); IP = (ushort)(IP + d); } return true; // JMP rel16
            case 0xEA: { ushort nip = Fetch16(); ushort ncs = Fetch16(); CS = ncs; IP = nip; } return true; // JMP far
            case 0xEB: { sbyte d = (sbyte)Fetch8(); IP = (ushort)(IP + d); } return true; // JMP short
            // IN/OUT via DX
            case 0xEC: AL = _m.In(DX); return true;
            case 0xED: AX = (ushort)(_m.In(DX) | (_m.In(DX + 1) << 8)); return true;
            case 0xEE: _m.Out(DX, AL); return true;
            case 0xEF: _m.Out(DX, AL); _m.Out(DX + 1, AH); return true;
            case 0xF4: Halted = true; return false; // HLT
            case 0xF5: SetFlag(CF, !GetFlag(CF)); return true; // CMC
            case 0xF6: case 0xF7:
            {
                bool is16 = op == 0xF7;
                DecodeModRM(segOverride);
                DoGroup3(is16);
                return true;
            }
            case 0xF8: SetFlag(CF, false); return true;
            case 0xF9: SetFlag(CF, true); return true;
            case 0xFA: SetFlag(IF, false); return true;
            case 0xFB: SetFlag(IF, true); return true;
            case 0xFC: SetFlag(DF, false); return true;
            case 0xFD: SetFlag(DF, true); return true;
            case 0xFE: case 0xFF:
            {
                bool is16 = op == 0xFF;
                DecodeModRM(segOverride);
                DoGroup5(is16);
                return true;
            }
            default:
                throw new InvalidOperationException($"Unimplemented opcode {op:X2} at {CS:X4}:{IP - 1:X4}");
        }
    }

    private void SetIncDecFlags(ushort v, bool inc)
    {
        SetSZP(v, true);
        SetFlag(AF, inc ? (v & 0x0F) == 0 : (v & 0x0F) == 0x0F);
        SetFlag(OF, inc ? v == 0x8000 : v == 0x7FFF);
    }

    private void DoShift(int kind, int count, bool is16)
    {
        if (count == 0) return;
        uint mask = is16 ? 0xFFFFu : 0xFFu;
        uint sign = is16 ? 0x8000u : 0x80u;
        uint v = is16 ? ReadRM16() : ReadRM8();
        uint r = v;
        for (int i = 0; i < count; i++)
        {
            switch (kind)
            {
                case 0: { bool cf = (r & sign) != 0; r = ((r << 1) & mask) | (cf ? 1u : 0u); SetFlag(CF, cf); } break; // ROL
                case 1: { bool cf = (r & 1) != 0; r = (r >> 1) | (cf ? sign : 0u); SetFlag(CF, cf); } break; // ROR
                case 2: { bool cf = (r & sign) != 0; r = ((r << 1) & mask) | (GetFlag(CF) ? 1u : 0u); SetFlag(CF, cf); } break; // RCL
                case 3: { bool cf = (r & 1) != 0; r = (r >> 1) | (GetFlag(CF) ? sign : 0u); SetFlag(CF, cf); } break; // RCR
                case 4: case 6: { bool cf = (r & sign) != 0; r = (r << 1) & mask; SetFlag(CF, cf); } break; // SHL/SAL
                case 5: { bool cf = (r & 1) != 0; r >>= 1; SetFlag(CF, cf); } break; // SHR
                case 7: { bool cf = (r & 1) != 0; r = (uint)((int)(short)(is16 ? (short)r : (sbyte)r) >> 1) & mask; SetFlag(CF, cf); } break; // SAR
            }
        }
        if (kind >= 4)
        {
            SetSZP(r, is16);
            if (count == 1)
            {
                if (kind == 4 || kind == 6) SetFlag(OF, ((r & sign) != 0) != GetFlag(CF));
                else if (kind == 5) SetFlag(OF, (v & sign) != 0);
                else SetFlag(OF, false);
            }
        }
        if (is16) WriteRM16((ushort)r); else WriteRM8((byte)r);
    }

    private void DoStringOp(byte op, int rep, int? segOverride)
    {
        bool is16 = (op & 1) != 0 && op != 0xAC && op != 0xAE;
        if (op >= 0xAA) is16 = (op & 1) != 0;
        int step = GetFlag(DF) ? -1 : 1;
        int size = is16 ? 2 : 1;
        ushort srcSeg = segOverride.HasValue ? GetSeg(segOverride.Value) : DS;
        bool once = true;
        while (once || (rep != 0 && CX != 0))
        {
            once = false;
            if (rep != 0)
            {
                if (CX == 0) break;
                CX--;
            }
            switch (op)
            {
                case 0xA4: case 0xA5: // MOVS
                    if (is16) _m.WriteWord(Phys(ES, DI), _m.ReadWord(Phys(srcSeg, SI)));
                    else _m.WriteByte(Phys(ES, DI), _m.ReadByte(Phys(srcSeg, SI)));
                    SI = (ushort)(SI + step * size); DI = (ushort)(DI + step * size);
                    break;
                case 0xA6: case 0xA7: // CMPS
                    if (is16) Alu(7, _m.ReadWord(Phys(srcSeg, SI)), _m.ReadWord(Phys(ES, DI)), true);
                    else Alu(7, _m.ReadByte(Phys(srcSeg, SI)), _m.ReadByte(Phys(ES, DI)), false);
                    SI = (ushort)(SI + step * size); DI = (ushort)(DI + step * size);
                    break;
                case 0xAA: case 0xAB: // STOS
                    if (is16) _m.WriteWord(Phys(ES, DI), AX); else _m.WriteByte(Phys(ES, DI), AL);
                    DI = (ushort)(DI + step * size);
                    break;
                case 0xAC: case 0xAD: // LODS
                    if (is16) AX = _m.ReadWord(Phys(srcSeg, SI)); else AL = _m.ReadByte(Phys(srcSeg, SI));
                    SI = (ushort)(SI + step * size);
                    break;
                case 0xAE: case 0xAF: // SCAS
                    if (is16) Alu(7, AX, _m.ReadWord(Phys(ES, DI)), true);
                    else Alu(7, AL, _m.ReadByte(Phys(ES, DI)), false);
                    DI = (ushort)(DI + step * size);
                    break;
            }
            if (rep == 1 && (op == 0xA6 || op == 0xA7 || op == 0xAE || op == 0xAF) && !GetFlag(ZF)) break;
            if (rep == 2 && (op == 0xA6 || op == 0xA7 || op == 0xAE || op == 0xAF) && GetFlag(ZF)) break;
            if (rep == 0) break;
        }
    }

    private void DoGroup3(bool is16)
    {
        switch (_reg)
        {
            case 0: // TEST imm
                if (is16) Alu(4, ReadRM16(), Fetch16(), true); else Alu(4, ReadRM8(), Fetch8(), false);
                break;
            case 2: // NOT
                if (is16) WriteRM16((ushort)~ReadRM16()); else WriteRM8((byte)~ReadRM8());
                break;
            case 3: // NEG
            {
                uint v = is16 ? ReadRM16() : ReadRM8();
                uint r = Alu(5, 0, v, is16);
                SetFlag(CF, v != 0);
                if (is16) WriteRM16((ushort)r); else WriteRM8((byte)r);
                break;
            }
            case 4: case 5: // MUL / IMUL
            {
                if (is16)
                {
                    uint v = ReadRM16();
                    if (_reg == 4)
                    {
                        uint r = (uint)AX * v;
                        AX = (ushort)r; DX = (ushort)(r >> 16);
                        SetFlag(CF, DX != 0); SetFlag(OF, DX != 0);
                    }
                    else
                    {
                        int r = (short)AX * (short)v;
                        AX = (ushort)r; DX = (ushort)(r >> 16);
                        bool ov = r != (short)AX;
                        SetFlag(CF, ov); SetFlag(OF, ov);
                    }
                }
                else
                {
                    uint v = ReadRM8();
                    if (_reg == 4)
                    {
                        uint r = (uint)AL * v;
                        AX = (ushort)r;
                        SetFlag(CF, AH != 0); SetFlag(OF, AH != 0);
                    }
                    else
                    {
                        int r = (sbyte)AL * (sbyte)v;
                        AX = (ushort)r;
                        bool ov = r != (sbyte)AL;
                        SetFlag(CF, ov); SetFlag(OF, ov);
                    }
                }
                break;
            }
            case 6: case 7: // DIV / IDIV
            {
                if (is16)
                {
                    uint divisor = ReadRM16();
                    if (divisor == 0) { Interrupt(0); break; }
                    if (_reg == 6)
                    {
                        uint dividend = ((uint)DX << 16) | AX;
                        uint q = dividend / divisor; uint rem = dividend % divisor;
                        if (q > 0xFFFF) { Interrupt(0); break; }
                        AX = (ushort)q; DX = (ushort)rem;
                    }
                    else
                    {
                        int dividend = (DX << 16) | AX; // sign-extended via DX
                        dividend = (int)(((uint)DX << 16) | AX);
                        int d = (short)divisor;
                        int q = dividend / d; int rem = dividend % d;
                        if (q > short.MaxValue || q < short.MinValue) { Interrupt(0); break; }
                        AX = (ushort)q; DX = (ushort)rem;
                    }
                }
                else
                {
                    uint divisor = ReadRM8();
                    if (divisor == 0) { Interrupt(0); break; }
                    if (_reg == 6)
                    {
                        uint q = (uint)AX / divisor; uint rem = (uint)AX % divisor;
                        if (q > 0xFF) { Interrupt(0); break; }
                        AL = (byte)q; AH = (byte)rem;
                    }
                    else
                    {
                        int d = (sbyte)divisor;
                        int q = (short)AX / d; int rem = (short)AX % d;
                        if (q > sbyte.MaxValue || q < sbyte.MinValue) { Interrupt(0); break; }
                        AL = (byte)q; AH = (byte)rem;
                    }
                }
                break;
            }
            default: throw new InvalidOperationException($"Unimplemented F6/F7 group /{_reg}");
        }
    }

    private void DoGroup5(bool is16)
    {
        switch (_reg)
        {
            case 0: // INC r/m (FE/FF)
                if (is16) { ushort v = (ushort)(ReadRM16() + 1); SetIncDecFlags(v, true); WriteRM16(v); }
                else { byte v = (byte)(ReadRM8() + 1); WriteRM8(v); SetSZP(v, false); SetFlag(AF, (v & 0x0F) == 0); SetFlag(OF, v == 0x80); }
                break;
            case 1: // DEC r/m
                if (is16) { ushort v = (ushort)(ReadRM16() - 1); SetIncDecFlags(v, false); WriteRM16(v); }
                else { byte v = (byte)(ReadRM8() - 1); WriteRM8(v); SetSZP(v, false); SetFlag(OF, v == 0x7F); }
                break;
            case 2: { ushort target = ReadRM16(); Push(IP); IP = target; } break; // CALL near indirect
            case 3: { ushort off = ReadRM16(); ushort seg = _m.ReadWord(_eaPhys + 2); Push(CS); Push(IP); CS = seg; IP = off; } break; // CALL far indirect
            case 4: IP = ReadRM16(); break; // JMP near indirect
            case 5: { ushort off = ReadRM16(); ushort seg = _m.ReadWord(_eaPhys + 2); CS = seg; IP = off; } break; // JMP far indirect
            case 6: Push(ReadRM16()); break;
            default: throw new InvalidOperationException($"Unimplemented FE/FF group /{_reg}");
        }
    }

    /// <summary>Run until halt or the step budget is spent. Returns steps executed.</summary>
    public int Run(int budget)
    {
        int n = 0;
        while (n < budget && Step()) n++;
        return n;
    }
}
