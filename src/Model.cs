using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Collections.Generic;
using System.Security.Cryptography;

// Exactly two independent settings. There is deliberately no raw-write API.
internal enum Choice { Keep, Enable, Disable }

internal sealed class UnsupportedLayout : IOException
{
    internal UnsupportedLayout(Exception error) : base(error.Message,error) { }
}

internal sealed class Identity
{
    internal string Model, Firmware, Serial;
    internal ushort[] Operations;
    internal void SameDevice(Identity other)
    {
        Rules.Require(other != null && Model == other.Model && Firmware == other.Firmware &&
            Serial == other.Serial, "相机已更换，请重新读取。");
    }
    internal static string String16(BinaryReader r)
    {
        int bytes = r.ReadByte() * 2;
        byte[] data = r.ReadBytes(bytes);
        if (data.Length != bytes) throw new EndOfStreamException();
        return Encoding.Unicode.GetString(data).TrimEnd('\0');
    }
    private static ushort[] Array16(BinaryReader r)
    {
        uint count = r.ReadUInt32();
        Rules.Require(count <= 4096, "设备信息数组超长。");
        var values = new ushort[count];
        for (int i = 0; i < count; i++) values[i] = r.ReadUInt16();
        return values;
    }
    internal static Identity Parse(byte[] data)
    {
        using (var r = new BinaryReader(new MemoryStream(data)))
        {
            r.ReadUInt16(); r.ReadUInt32(); r.ReadUInt16(); String16(r); r.ReadUInt16();
            var id = new Identity { Operations = Array16(r) };
            for (int i = 0; i < 4; i++) Array16(r);
            string maker = String16(r);
            id.Model = String16(r); id.Firmware = String16(r); id.Serial = String16(r);
            Rules.Require(r.BaseStream.Position == data.Length && !string.IsNullOrWhiteSpace(id.Serial),
                "设备身份数据不完整。");
            Rules.Require(maker.StartsWith("Canon", StringComparison.OrdinalIgnoreCase) &&
                (id.Model == "Canon PowerShot V1" || id.Model == "PowerShot V1") &&
                id.Firmware == "3-1.2.0", "仅支持 Canon PowerShot V1 固件 1.2.0。");
            Rules.Require(id.Operations.Contains((ushort)0x905c) && id.Operations.Contains((ushort)0x9051),
                "相机当前的 USB 模式不支持此操作。");
            return id;
        }
    }
}

internal sealed class Snapshot
{
    internal Identity Camera;
    internal byte[] Body;
    internal Card Card;
    internal string CardIssue;
    internal bool BodyEnabled { get { return Rules.BodyEnabled(Body); } }
}

internal sealed class Card
{
    internal uint Total, Partition, MarkerLba;
    internal byte[] Mbr, Boot, Previous;
    internal string FileSystem;
    internal bool Enabled;
    internal bool PreviousIsTarget { get { return MarkerLba == Partition - 1; } }
    internal byte[] Target { get { return PreviousIsTarget ? Previous : Boot; } }
    internal void RequireSame(Card now)
    {
        Rules.Require(now != null && now.Total == Total && now.Partition == Partition &&
            now.MarkerLba == MarkerLba && now.Mbr.SequenceEqual(Mbr) &&
            now.Previous.SequenceEqual(Previous) && now.Boot.SequenceEqual(Boot),
            "SD 卡或引导扇区已变化。请重新读取。");
    }
    internal void Verify(Card after, bool set)
    {
        var expectedBoot = (byte[])Boot.Clone();
        var expectedPrev = (byte[])Previous.Clone();
        Rules.Marker(set).CopyTo(PreviousIsTarget ? expectedPrev : expectedBoot, 480);
        Rules.Require(after.Total == Total && after.MarkerLba == MarkerLba && after.Enabled == set &&
            after.Mbr.SequenceEqual(Mbr) && after.Boot.SequenceEqual(expectedBoot) &&
            after.Previous.SequenceEqual(expectedPrev), "SD 卡整扇区回读不符。请保留备份，勿重复写入。");
    }
}

internal static class Rules
{
    internal static void Require(bool ok, string message)
    {
        if (!ok) throw new InvalidDataException(message);
    }
    internal static string Digest(byte[] data)
    {
        using (var sha = SHA256.Create())
            return BitConverter.ToString(sha.ComputeHash(data)).Replace("-", "").ToLowerInvariant();
    }
    internal static uint Word(byte[] b, int at) { return BitConverter.ToUInt32(b, at); }
    internal static bool BodyEnabled(byte[] data)
    {
        Require(data != null && data.Length == 4096, "机身启动区读取不完整。");
        uint v = Word(data, 4);
        Require(v == 0 || v == uint.MaxValue, "机身启动字不是已知状态，已停止。");
        // Reject erased or empty blocks, even if the flag itself looks valid.
        Require(data.Any(x => x != 255) && data.Any(x => x != 0), "机身启动区内容异常。");
        return v == uint.MaxValue;
    }
    internal static byte[] NewBody(byte[] old, bool set)
    {
        BodyEnabled(old);
        byte[] b = (byte[])old.Clone();
        BitConverter.GetBytes(set ? uint.MaxValue : 0u).CopyTo(b, 4);
        return b;
    }
    internal static byte[] Marker(bool set)
    {
        return set ? Encoding.ASCII.GetBytes("BOOTDISK") : new byte[8];
    }
    internal static bool Requested(Choice action, bool current)
    {
        Require(Enum.IsDefined(typeof(Choice), action), "无效的写入选项。");
        return action != Choice.Keep && current != (action == Choice.Enable);
    }
    private static void Signature(byte[] sector)
    {
        Require(sector.Length == 512 && sector[510] == 85 && sector[511] == 170, "SD 卡扇区签名无效。");
    }
    internal static uint Partition(byte[] mbr, uint total)
    {
        Signature(mbr);
        uint p = Word(mbr, 454), count = Word(mbr, 458);
        Require((mbr[446] == 0 || mbr[446] == 128) && new byte[] { 6, 7, 11, 12, 14 }.Contains(mbr[450]) &&
            !mbr.Skip(462).Take(48).Any(v => v != 0), "只支持单分区 MBR 格式的 SD 卡。");
        Require(p > 1 && p <= 65535 && count > 0 && (ulong)p + count <= total &&
            total != uint.MaxValue, "SD 卡容量或分区边界不符合要求。");
        return p;
    }
    internal static Card ParseCard(uint total, byte[] mbr, byte[] boot, byte[] prev)
    {
        uint p = Partition(mbr, total);
        Signature(boot);
        Require(prev.Length == 512, "分区前扇区读取不完整。");
        bool large = total >= 0x04000000u;
        uint sectorCount = Word(mbr, 458);
        string fs;
        if (mbr[450] == 7 && Encoding.ASCII.GetString(boot, 3, 8) == "EXFAT   ")
        {
            Require(large && boot[108] == 9 && BitConverter.ToUInt64(boot,64) == p &&
                BitConverter.ToUInt64(boot,72) == sectorCount, "exFAT 卡容量、扇区长度或分区偏移不支持。");
            fs = "exFAT";
        }
        else
        {
            bool fat32 = (mbr[450] == 11 || mbr[450] == 12) && Encoding.ASCII.GetString(boot,82,8) == "FAT32   ";
            bool fat16 = (mbr[450] == 6 || mbr[450] == 14) && Encoding.ASCII.GetString(boot,54,8) == "FAT16   ";
            uint length = BitConverter.ToUInt16(boot,19);
            if (length == 0) length = Word(boot,32);
            Require((fat32 || fat16) && BitConverter.ToUInt16(boot,11) == 512 && Word(boot,28) == p &&
                length == sectorCount, "无法核实 FAT 分区布局。");
            fs = fat32 ? "FAT32" : "FAT16";
        }
        byte[] marker = (large ? prev : boot).Skip(480).Take(8).ToArray();
        bool enabled = marker.SequenceEqual(Marker(true));
        Require(enabled || marker.SequenceEqual(Marker(false)), "SD 标志位置含未知数据，已阻止覆盖。");
        return new Card { Total=total, Partition=p, MarkerLba=large ? p-1 : p, Mbr=mbr, Boot=boot,
            Previous=prev, Enabled=enabled, FileSystem=fs };
    }
}

internal sealed class RunLog : IDisposable
{
    internal readonly string Folder;
    private readonly StreamWriter writer;
    private int checks;
    internal readonly List<string> AlignmentFailures = new List<string>();
    internal RunLog(string root)
    {
        Folder = Path.Combine(root, DateTime.Now.ToString("yyyyMMdd-HHmmss-fff") + "-" +
            Guid.NewGuid().ToString("N").Substring(0,6));
        Directory.CreateDirectory(Folder);
        writer = new StreamWriter(Path.Combine(Folder, "session.txt"), false, new UTF8Encoding(false));
        writer.AutoFlush = true;
    }
    internal void Write(string text) { writer.WriteLine(DateTimeOffset.Now.ToString("o") + "  " + text); }
    internal void Save(string name, byte[] bytes)
    {
        string path = Path.Combine(Folder, name + ".bin");
        using (var f = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.Read))
        {
            f.Write(bytes,0,bytes.Length);
            f.Flush(true);
        }
        Rules.Require(File.ReadAllBytes(path).SequenceEqual(bytes), "电脑上的备份校验失败。");
    }
    internal bool Aligned(uint address, uint alignment, string site, string obj, string phase)
    {
        int order = ++checks;
        if (address % alignment == 0) return true;
        string line = string.Format("ALIGN order={0} address=0x{1:X8} required={2} remainder={3} site={4} object={5} phase={6}",
            order, address, alignment, address % alignment, site, obj, phase);
        AlignmentFailures.Add(line);
        Write(line);
        return false;
    }
    public void Dispose() { writer.Dispose(); }
}
