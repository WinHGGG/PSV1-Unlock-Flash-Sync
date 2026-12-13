using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

// No WPD enumeration, service session, live camera or disk-device access.
internal static class Offline
{
    private static int checks;
    private static readonly string Root = Path.Combine(Path.GetTempPath(),"V1BootDiskTests",Guid.NewGuid().ToString("N"));

    private static void Check(bool ok, string name)
    {
        if (!ok) throw new Exception("FAIL: " + name);
        ++checks;
    }
    private static void Refused(Action action,string name)
    {
        try { action(); }
        catch (IOException) { Check(true,name); return; }
        catch (InvalidDataException) { Check(true,name); return; }
        throw new Exception("Expected rejection: " + name);
    }
    private static byte[] Sector()
    {
        var b = new byte[512]; b[510] = 85; b[511] = 170; return b;
    }
    private static Card Fixture(uint total,bool enable=false,bool exfat=true)
    {
        const uint start = 8192;
        uint length = total-start;
        var m = Sector(); var b = Sector(); var prev = new byte[512];
        m[450] = (byte)(exfat ? 7 : 12);
        BitConverter.GetBytes(start).CopyTo(m,454);
        BitConverter.GetBytes(length).CopyTo(m,458);
        if (exfat)
        {
            Encoding.ASCII.GetBytes("EXFAT   ").CopyTo(b,3);
            BitConverter.GetBytes((ulong)start).CopyTo(b,64);
            BitConverter.GetBytes((ulong)length).CopyTo(b,72);
            b[108] = 9;
        }
        else
        {
            Encoding.ASCII.GetBytes("FAT32   ").CopyTo(b,82);
            b[12] = 2;
            BitConverter.GetBytes(start).CopyTo(b,28);
            BitConverter.GetBytes(length).CopyTo(b,32);
        }
        if (enable) Rules.Marker(true).CopyTo(total >= 0x04000000 ? prev : b,480);
        return Rules.ParseCard(total,m,b,prev);
    }

    private sealed class Fake : ICamera
    {
        internal Identity Id = new Identity { Serial="mock", Model="PowerShot V1", Firmware="3-1.2.0" };
        internal byte[] Body = new byte[4096];
        internal Card Storage = Fixture(249737216);
        internal string Fault;
        internal List<string> Actions = new List<string>();
        public string CardIssue { get; set; }
        internal Fake() { Body[20] = 0x43; }
        public Identity Open(bool wantCard, Identity expected) { return Id; }
        public byte[] ReadBody() { return Body.ToArray(); }
        public Card ReadCard() { return Storage; }
        public void SetCard(bool enabled)
        {
            Actions.Add("SD");
            if (Fault == "link") throw new IOException("Disconnected");
            if (Fault == "unchanged") return;
            Storage = Fixture(Storage.Total,enabled);
            if (Fault == "extra") Storage.Boot[300]++;
            if (Fault == "changedBody") Body[22]++;
        }
        public void SetBody(bool enabled)
        {
            Actions.Add("Body");
            if (Fault == "body") throw new IOException("Mock failure");
            Body = Rules.NewBody(Body,enabled);
            if (Fault == "extraBody") Body[73]++;
        }
        public void Finish() { Actions.Add("end"); if (Fault=="exit") throw new IOException("Exit"); }
    }
    private static Snapshot Inspect(Fake camera)
    {
        using (var log = new RunLog(Root))
        {
            var data = new Controller(log,s=>{}).Run(camera,null,Choice.Keep,Choice.Keep);
            Check(camera.Actions.SequenceEqual(new[]{"end"}),"inspection does not write");
            camera.Actions.Clear();
            return data;
        }
    }
    private static void Flow()
    {
        var fake = new Fake();
        var saved = Inspect(fake);
        using (var log = new RunLog(Root))
        {
            var c = new Controller(log,s=>{});
            var result = c.Run(fake,saved,Choice.Enable,Choice.Enable);
            Check(result.BodyEnabled && result.Card.Enabled,"enabled");
            Check(fake.Actions.SequenceEqual(new[]{"SD","Body","end"}),"SD verified first");
            Check(Directory.GetFiles(log.Folder,"*.bin").Length==8,"before and after");
            Check(File.ReadAllBytes(Path.Combine(log.Folder,"before-body.bin")).SequenceEqual(saved.Body),"backup exact");
            fake.Actions.Clear();
            Refused(()=>c.Run(fake,result,Choice.Enable,Choice.Keep),"idempotent");
            Check(fake.Actions.Count==0,"noop does not open");
            saved = result;
        }
        using (var log = new RunLog(Root))
        {
            var result = new Controller(log,s=>{}).Run(fake,saved,Choice.Disable,Choice.Disable);
            Check(!result.BodyEnabled && !result.Card.Enabled,"disable");
        }
        foreach (string fault in new[]{"different","missing","link","changed","changedBody","extra","unchanged","body","extraBody","exit"})
        using (var log = new RunLog(Root))
        {
            fake = new Fake();
            saved = Inspect(fake);
            fake.Fault = fault;
            if (fault == "different") fake.Id = new Identity { Serial="other" };
            if (fault == "missing") fake.Storage=null;
            if (fault == "changed") fake.Storage=Fixture(249737216,true);
            var c = new Controller(log,s=>{});
            Refused(()=>c.Run(fake,saved,Choice.Enable,Choice.Enable),fault);
            bool cardSent = !new[]{"different","missing","changed"}.Contains(fault);
            bool bodySent = new[]{"body","extraBody","exit"}.Contains(fault);
            Check(fake.Actions.Contains("SD")==cardSent && fake.Actions.Contains("Body")==bodySent &&
                fake.Actions.Last()=="end",fault+" stops at correct boundary");
            if (fault == "body") Check(c.Outcome.Contains("SD 卡 已核实启用") && c.Outcome.Contains("写入状态待核实"),"partial");
        }
        fake = new Fake { CardIssue="no card" };
        saved = Inspect(fake);
        using (var log = new RunLog(Root))
        {
            new Controller(log,s=>{}).Run(fake,saved,Choice.Enable,Choice.Keep);
            Check(fake.Actions.SequenceEqual(new[]{"Body","end"}),"body only");
        }
        fake = new Fake();
        saved = Inspect(fake);
        using (var log = new RunLog(Root))
        {
            new Controller(log,s=>{}).Run(fake,saved,Choice.Keep,Choice.Enable);
            Check(fake.Actions.SequenceEqual(new[]{"SD","end"}),"SD only");
        }
    }

    private static void Layout(string path)
    {
        var app = new App();
        var win = (Window)typeof(App).GetField("window",BindingFlags.Instance|BindingFlags.NonPublic).GetValue(app);
        var apply = (Button)win.FindName("Apply");
        Check(!apply.IsEnabled,"write locked on startup");
        app.Display(Inspect(new Fake()),true,"");
        Check(!apply.IsEnabled,"write locked after inspect");
        ((RadioButton)win.FindName("SDEnable")).IsChecked=true;
        Check(apply.IsEnabled,"explicit selection");
        ((RadioButton)win.FindName("SDKeep")).IsChecked=true;
        Check(!apply.IsEnabled,"keep means no change");
        if (path != null)
        {
            var content=(FrameworkElement)win.Content;
            var size=new Size(720,550);
            content.Measure(size);
            content.Arrange(new Rect(size));
            content.UpdateLayout();
            var output=new RenderTargetBitmap(720,550,96,96,PixelFormats.Pbgra32);
            output.Render(content);
            var encoder=new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(output));
            using (var file=File.Create(path)) encoder.Save(file);
        }
        win.Close();
    }

    [STAThread]
    private static void Main(string[] args)
    {
        var large=Fixture(0x04000000);
        var small=Fixture(0x03ffffff,false,false);
        Check(large.MarkerLba==8191 && small.MarkerLba==8192,"capacity threshold");
        small.Verify(Fixture(small.Total,true,false),true);
        large.Verify(Fixture(large.Total,true),true);
        Refused(()=>Fixture(0x03ffffff),"small exFAT");
        large.Previous[480]=90;
        Refused(()=>Rules.ParseCard(large.Total,large.Mbr,large.Boot,large.Previous),"unknown marker");
        small.Mbr[462]=1;
        Refused(()=>Rules.Partition(small.Mbr,small.Total),"multiple partitions");
        Refused(()=>Rules.BodyEnabled(new byte[4096]),"blank body");
        var unknown = new byte[4096]; unknown[4]=1;
        Refused(()=>Rules.BodyEnabled(unknown),"unknown body");
        Refused(()=>Rules.BodyEnabled(new byte[4095]),"short body");
        using (var log = new RunLog(Root))
        {
            bool a=log.Aligned(1,4,"test-a","word","test");
            bool b=log.Aligned(6,8,"test-b","pair","test");
            Check(!(a|b) && log.AlignmentFailures.Count==2 &&
                log.AlignmentFailures[1].Contains("order=2 address=0x00000006 required=8 remainder=6"),"alignment record order");
        }
        Flow();
        Layout(args.Length==1 ? args[0] : null);
        Console.WriteLine("PASS: " + checks + " offline checks. No camera I/O.");
    }
}
