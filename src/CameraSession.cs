using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

// This interface deliberately exposes only the two settings used by the UI.
internal interface ICamera
{
    Identity Open(bool wantCard, Identity expected);
    string CardIssue { get; }
    byte[] ReadBody();
    Card ReadCard();
    void SetCard(bool enabled);
    void SetBody(bool enabled);
    void Finish();
}

internal sealed class CameraSession : ICamera
{
    private static readonly uint[] Empty = new uint[0];
    private static readonly ushort[] Service = {0x9052,0x9053,0x9057,0x9058,0x9059,0x905a,0x905b};
    private const uint BodySector = 0xe3ff8000;
    private readonly WpdPtp device;
    private readonly RunLog log;
    private readonly string suffix = "_" + Guid.NewGuid().ToString("N").Substring(0,8);
    private Identity original;
    private bool entered, active, link = true, cardReady, bodyRead, cardRead;
    private uint scratch;
    private int operations;
    public string CardIssue { get; private set; }

    internal CameraSession(WpdPtp device, RunLog log)
    {
        this.device = device;
        this.log = log;
    }

    internal static WpdPtp Connect(RunLog log)
    {
        var ids = WpdPtp.Enumerate().Where(x => x != null &&
            x.IndexOf("vid_04a9&pid_3311", StringComparison.OrdinalIgnoreCase) >= 0).ToArray();
        Rules.Require(ids.Length == 1, ids.Length == 0 ?
            "未找到 PowerShot V1。请选择“照片导入/遥控”，用 USB 数据线直连，退出其他相机软件。" :
            "检测到多台 V1，请只连接一台。");
        return new WpdPtp(ids[0], log.Write);
    }

    private WpdPtp.Reply Call(ushort op, uint[] p, byte[] bytes, bool read)
    {
        Rules.Require(link && ++operations <= 5000, "连接已中止或超过会话操作限制。");
        WpdPtp.Reply reply;
        try { reply = device.Execute(op,p,bytes,read); }
        catch { link = false; throw; }
        Rules.Require(reply.Code == 0x2001, string.Format("PTP {0:X4} 返回 {1:X4}，操作已停止。", op,reply.Code));
        return reply;
    }

    private static void CheckEmpty(WpdPtp.Reply reply)
    {
        Rules.Require(reply.Parameters.Length == 0 && reply.Data.Length == 0, "响应格式异常。");
    }

    private Identity Identify(bool service)
    {
        var id = Identity.Parse(Call(0x1001,Empty,null,true).Data);
        if (original != null) original.SameDevice(id);
        Rules.Require(service ? Service.All(id.Operations.Contains) : !Service.Any(id.Operations.Contains),
            "相机会话状态异常，请断开 USB 并重启相机。");
        return id;
    }

    internal static string CheckStorage(byte[] data)
    {
        if (data.Length < 28 || BitConverter.ToUInt16(data,4) != 0) return "SD 卡不可写或信息不完整。";
        using (var r = new BinaryReader(new MemoryStream(data)))
        {
            r.BaseStream.Position = 26;
            if (Identity.String16(r) != "SD1" || BitConverter.ToUInt64(data,6) == 0) return "未检测到可用的 SD1。";
        }
        return null;
    }

    private string Storage()
    {
        byte[] ids = Call(0x1004,Empty,null,true).Data;
        if (ids.Length != 8 || Rules.Word(ids,0) != 1 || (Rules.Word(ids,4) & 0xffff) == 0)
            return "需要一张已装入、可写的 SD 卡。";
        return CheckStorage(Call(0x1005,new[]{Rules.Word(ids,4)},null,true).Data);
    }

    internal static byte[] Frame(string name, params object[] args)
    {
        using (var s = new MemoryStream())
        using (var w = new BinaryWriter(s))
        {
            w.Write(Encoding.ASCII.GetBytes(name + "\0"));
            w.Write((uint)args.Length);
            var strings = new List<byte[]>();
            foreach (var arg in args)
            {
                if (arg is string)
                {
                    byte[] text = Encoding.ASCII.GetBytes((string)arg + "\0");
                    strings.Add(text);
                    w.Write(4u); w.Write(0UL); w.Write((uint)strings.Count); w.Write((uint)text.Length);
                }
                else { w.Write(2u); w.Write((ulong)(uint)arg); w.Write(0u); w.Write(0u); }
            }
            if (args.Length != 0) w.Write((uint)strings.Count);
            for (int i=0; i<strings.Count; ++i) { w.Write((uint)i+1); w.Write(strings[i]); }
            return s.ToArray();
        }
    }

    private uint Event(string name, params object[] args)
    {
        Rules.Require(active, "当前会话未通过相机检查。");
        var reply = Call(0x9052,new uint[]{0,0},Frame(name,args),false);
        Rules.Require(reply.Data.Length == 0 && reply.Parameters.Length == 1, "原生指令返回格式异常。");
        return reply.Parameters[0];
    }

    public Identity Open(bool wantCard, Identity expected)
    {
        original = Identify(false);
        if (expected != null) expected.SameDevice(original);
        if (wantCard) CardIssue = Storage();
        if (expected != null && CardIssue != null) throw new InvalidDataException(CardIssue);
        entered = true;
        foreach (object key in new object[]{"gunmafukaya",482572u,2188291u})
            CheckEmpty(Call(0x905c,Empty,Frame("saitamatch",key),false));
        Identify(true);
        active = true;
        Guard(0xe011049c,16,Fingerprints.Peek);
        Guard(0xe09c4e4c,32,Fingerprints.Boot);
        if (wantCard && CardIssue == null) PrepareCard();
        return original;
    }

    private byte[] Words(uint start, int length, string area)
    {
        bool a = log.Aligned(start,4,"Words.start",area,"read");
        bool b = log.Aligned((uint)length,4,"Words.length",area,"read");
        Rules.Require(a & b, "读取对齐检查失败，详情已记录。");
        var data = new byte[length];
        for (int i=0; i<length; i+=4)
            BitConverter.GetBytes(Event("Peek32",checked(start+(uint)i))).CopyTo(data,i);
        return data;
    }

    private void Guard(uint address, int length, string digest)
    {
        Rules.Require(Rules.Digest(Words(address & ~3u,length,"code")) == digest,
            "原厂函数校验不符，无法确认固件版本。");
    }

    private void PrepareCard()
    {
        var entries = new[] {
            Tuple.Create("V1CardAlloc",0xe072ca31u,Fingerprints.Alloc),
            Tuple.Create("V1CardFree",0xe072ca37u,Fingerprints.Free),
            Tuple.Create("V1CardRead",0xe013f709u,Fingerprints.Read),
            Tuple.Create("V1CardSize",0xe01a1b15u,Fingerprints.Size),
            Tuple.Create("V1CardMarker",0xe062d221u,Fingerprints.Mark)
        };
        foreach (var item in entries) Guard(item.Item2,16,item.Item3);
        foreach (var item in entries)
            Rules.Require(Event("ExportToEventProcedure",item.Item1+suffix,item.Item2) == 0,
                "无法初始化 SD 接口。请断开 USB 并重启相机。");
        uint value = Event("V1CardAlloc"+suffix,32768u);
        bool a = log.Aligned(value,32,"PrepareCard.dma","SD buffer","allocate");
        bool b = log.Aligned(value,4,"PrepareCard.word","SD buffer","allocate");
        Rules.Require((a & b) && value >= 0x40000000 && value <= 0x60000000-32768,
            "SD 缓冲区地址异常，停止操作。");
        scratch = value;
        cardReady = true;
    }

    private byte[] Sector(uint lba)
    {
        Rules.Require(lba <= 65535 && Event("V1CardRead"+suffix,0u,scratch,lba,1u) == 0,
            "SD 扇区读取失败。");
        return Words(scratch,512,"SD sector");
    }

    public Card ReadCard()
    {
        Rules.Require(cardReady, "SD 接口未就绪。");
        Rules.Require(Event("V1CardSize"+suffix,0u,scratch) == 0, "无法取得 SD 卡物理容量。");
        uint total = Rules.Word(Words(scratch,4,"SD size"),0);
        byte[] mbr = Sector(0);
        uint p;
        try { p = Rules.Partition(mbr,total); }
        catch (InvalidDataException ex) { log.Save("unexpected-mbr",mbr); throw new UnsupportedLayout(ex); }
        byte[] boot = Sector(p), prev = Sector(p-1);
        Card card;
        try { card = Rules.ParseCard(total,mbr,boot,prev); }
        catch (InvalidDataException ex)
        {
            log.Save("unexpected-mbr",mbr);
            log.Save("unexpected-partition",boot);
            log.Save("unexpected-previous",prev);
            throw new UnsupportedLayout(ex);
        }
        cardRead = true;
        return card;
    }

    public byte[] ReadBody()
    {
        byte[] bytes = Words(BodySector,4096,"body flag sector");
        try { Rules.BodyEnabled(bytes); }
        catch { log.Save("unexpected-body",bytes); throw; }
        bodyRead = true;
        return bytes;
    }

    public void SetBody(bool enabled)
    {
        Rules.Require(bodyRead, "缺少机身快照。");
        bodyRead = false;
        Rules.Require(Event(enabled ? "EnableBootDisk" : "DisableBootDisk") == 0,
            "机身指令未返回成功。请先重新读取状态。");
    }

    public void SetCard(bool enabled)
    {
        Rules.Require(cardRead && cardReady, "缺少 SD 卡快照。");
        cardRead = false;
        // This routine returns its allocator cleanup result. Only readback proves a change.
        uint result = Event("V1CardMarker"+suffix,0u,enabled ? 1u : 0u,1u);
        log.Write("SD function returned 0x" + result.ToString("X8") + ", verification pending");
    }

    public void Finish()
    {
        Exception problem = null;
        if (link && scratch != 0)
        {
            try { Event("V1CardFree"+suffix,scratch); }
            catch (Exception ex) { problem = ex; }
        }
        if (link && entered)
        {
            try
            {
                CheckEmpty(Call(0x9051,Empty,null,false));
                active = false;
                Identify(false);
            }
            catch (Exception ex) { problem = ex; }
        }
        if (!link || problem != null) throw new IOException("无法确认相机会话已正常结束。请断开 USB 并重启相机。",problem);
    }
}
