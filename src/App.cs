using System;
using System.IO;
using System.Diagnostics;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;
using System.Windows.Media;

internal sealed class App
{
    private static readonly string Root = Path.Combine(Environment.GetFolderPath(
        Environment.SpecialFolder.LocalApplicationData),"PowerShotV1BootDisk","Backups");
    private readonly Window window;
    private Snapshot current;
    private bool busy;

    [STAThread]
    private static void Main()
    {
        try
        {
            bool owner;
            using (var mutex = new Mutex(true,@"Local\PowerShotV1BootDisk",out owner))
            {
                if (!owner) { MessageBox.Show("工具已在运行。","V1 BootDisk"); return; }
                var application = new Application();
                application.Run(new App().window);
            }
        }
        catch (Exception error) { MessageBox.Show(error.Message,"V1 BootDisk",MessageBoxButton.OK,MessageBoxImage.Error); }
    }

    private T Element<T>(string name) where T : FrameworkElement
    {
        return (T)window.FindName(name);
    }
    private TextBlock Label(string name) { return Element<TextBlock>(name); }
    private RadioButton Option(string name) { return Element<RadioButton>(name); }

    internal App()
    {
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("MainWindow.xaml"))
            window = (Window)XamlReader.Load(stream);
        window.Closing += (s,e) => { e.Cancel = busy; };
        Element<Button>("Scan").Click += async (s,e) => await Execute(false);
        Element<Button>("Apply").Click += async (s,e) => await Execute(true);
        Element<Button>("Backups").Click += (s,e) => {
            try
            {
                Directory.CreateDirectory(Root);
                Process.Start(new ProcessStartInfo(Root){UseShellExecute=true});
            }
            catch (Exception ex) { MessageBox.Show(window,ex.Message,"备份目录"); }
        };
        foreach (string key in new[]{"Body","SD"})
            foreach (string action in new[]{"Keep","Enable","Disable"})
                Option(key+action).Checked += (s,e) => Refresh();
    }

    private Choice Selected(string key)
    {
        return Option(key+"Enable").IsChecked == true ? Choice.Enable :
            Option(key+"Disable").IsChecked == true ? Choice.Disable : Choice.Keep;
    }

    private string Plan()
    {
        if (current == null) return "";
        string text = "";
        if (current.Card != null && Rules.Requested(Selected("SD"),current.Card.Enabled))
            text += "SD 卡    " + (current.Card.Enabled ? "启用 → 关闭" : "关闭 → 启用") + "\n";
        if (Rules.Requested(Selected("Body"),current.BodyEnabled))
            text += "机身      " + (current.BodyEnabled ? "启用 → 关闭" : "关闭 → 启用") + "\n";
        return text;
    }

    private void Refresh()
    {
        string plan = Plan();
        Element<Button>("Scan").IsEnabled = !busy;
        Element<Button>("Apply").IsEnabled = !busy && plan.Length != 0;
        Element<StackPanel>("BodyChoices").IsEnabled = !busy && current != null;
        Element<StackPanel>("SDChoices").IsEnabled = !busy && current != null && current.Card != null;
        Element<ProgressBar>("Working").IsIndeterminate = busy;
        Label("Count").Text = busy || current == null ? "" : plan.Length == 0 ?
            "无待写入项" : "将更改 " + (plan.Split('\n').Length-1) + " 项";
    }

    private void State(string key, bool? value, string fallback)
    {
        var text = Label(key+"State");
        text.Text = value.HasValue ? value.Value ? "已启用" : "已关闭" : fallback;
        text.Foreground = value == true ? Brushes.Teal : Brushes.SlateGray;
    }

    internal void Display(Snapshot result, bool inspect, string detail)
    {
        current = inspect ? result : null;
        Option("BodyKeep").IsChecked = Option("SDKeep").IsChecked = true;
        State("Body",result.Body == null ? (bool?)null : result.BodyEnabled,"未复查");
        State("SD",result.Card == null ? (bool?)null : result.Card.Enabled,inspect ? "不可用" : "未复查");
        Label("SDDetail").Text = result.Card != null ?
            string.Format("{0}   ·   {1:F1} GB   ·   目标扇区 {2}", result.Card.FileSystem,
                result.Card.Total * 512.0 / 1000000000,result.Card.MarkerLba) :
            result.CardIssue ?? "请重新读取以查看状态。";
        Label("Status").Text = inspect ? "已读取 PowerShot V1   ·   1.2.0" : "更改已回读核实";
        Label("Status").Foreground = Brushes.Teal;
        Label("Detail").Text = inspect ? "选择要更改的项目。再次确认后才会写入。" : detail + "。如需继续，请重新读取。";
        Refresh();
    }

    private async Task Execute(bool apply)
    {
        if (busy) return;
        var before = apply ? current : null;
        Choice body = apply ? Selected("Body") : Choice.Keep;
        Choice sd = apply ? Selected("SD") : Choice.Keep;
        if (apply)
        {
            string plan = Plan();
            if (plan.Length == 0 || MessageBox.Show(window,
                "即将持久更改以下标志\n\n" + plan +
                "\n电脑将保存写入前的扇区。两项同时更改时先写卡，机身失败后卡的更改会保留。" +
                "\n请确认电量充足、已备份照片，且待启动的卡上有可信的 AUTOEXEC.BIN。" +
                "\n\n写入中断可能导致相机无法启动或卡损坏。确定继续吗？",
                "确认写入 PowerShot V1", MessageBoxButton.YesNo, MessageBoxImage.Warning,
                MessageBoxResult.No) != MessageBoxResult.Yes) return;
        }
        busy = true;
        current = null;
        Option("BodyKeep").IsChecked = Option("SDKeep").IsChecked = true;
        Refresh();
        State("Body",null,"待核实");
        State("SD",null,"待核实");
        Label("SDDetail").Text = "仅修改 BOOTDISK 标记，保留卡上文件";
        Label("Status").Foreground = Brushes.MidnightBlue;
        Label("Status").Text = apply ? "正在处理，请勿断开 USB" : "正在读取，请勿断开 USB";
        Label("Detail").Text = "正在连接相机…";
        string outcome = "未发出写入指令";
        try
        {
            var result = await Task.Run(() => {
                using (var log = new RunLog(Root))
                {
                    var action = new Controller(log, message => window.Dispatcher.Invoke(
                        new Action(() => Label("Detail").Text = message)));
                    try
                    {
                        using (var device = CameraSession.Connect(log))
                            return action.Run(new CameraSession(device,log),before,body,sd);
                    }
                    catch (Exception ex) { log.Write(ex.Message); throw; }
                    finally { outcome = action.Outcome; log.Write(outcome); }
                }
            });
            Display(result,!apply,outcome);
        }
        catch (Exception ex)
        {
            Label("Status").Foreground = Brushes.Firebrick;
            Label("Status").Text = apply ? "操作未完成" : "读取未完成";
            Label("Detail").Text = (apply ? outcome + "。 " : "") + ex.Message;
            State("Body",null,"需重读");
            State("SD",null,"需重读");
            if (apply) MessageBox.Show(window,outcome + "\n\n" + ex.Message +
                "\n\n请保留备份，先核对状态，勿直接重复写入。","操作未完成",MessageBoxButton.OK,MessageBoxImage.Warning);
        }
        finally { busy = false; Refresh(); }
    }
}
