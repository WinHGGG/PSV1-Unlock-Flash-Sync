using System;
using System.IO;
using System.Linq;

internal sealed class Controller
{
    private readonly RunLog log;
    private readonly Action<string> progress;
    private string cardStatus = "未写入", bodyStatus = "未写入";
    internal string Outcome { get { return "机身 " + bodyStatus + "    SD 卡 " + cardStatus; } }

    internal Controller(RunLog log, Action<string> progress)
    {
        this.log = log;
        this.progress = progress;
    }

    private void Step(string message)
    {
        log.Write(message);
        progress(message);
    }

    private void SaveCard(Card card, string label)
    {
        log.Write("SD " + label + " total=" + card.Total + " partition=" + card.Partition +
            " target=" + card.MarkerLba + " sha256=" + Rules.Digest(card.Target));
        log.Save(label+"-mbr",card.Mbr);
        log.Save(label+"-partition",card.Boot);
        log.Save(label+"-previous",card.Previous);
    }

    internal Snapshot Run(ICamera camera, Snapshot before, Choice body, Choice sd)
    {
        bool inspect = before == null;
        bool changeCard = false, changeBody = false;
        if (inspect)
            Rules.Require(body == Choice.Keep && sd == Choice.Keep, "写入前必须先读取状态。");
        else
        {
            changeBody = Rules.Requested(body,before.BodyEnabled);
            Rules.Require(sd == Choice.Keep || before.Card != null, "没有已确认的 SD 卡。");
            changeCard = sd != Choice.Keep && Rules.Requested(sd,before.Card.Enabled);
            Rules.Require(changeCard || changeBody, "设置与当前一致，无需写入。");
        }
        bool failed = false;
        var result = new Snapshot();
        try
        {
            Step("正在核对机型、固件和 USB 会话…");
            result.Camera = camera.Open(inspect || changeCard,inspect ? null : before.Camera);
            if (!inspect) before.Camera.SameDevice(result.Camera);
            result.CardIssue = camera.CardIssue;
            if (inspect || changeBody)
            {
                Step("正在读取机身启动区…");
                result.Body = camera.ReadBody();
                Rules.BodyEnabled(result.Body);
                if (!inspect)
                {
                    Rules.Require(result.Body.SequenceEqual(before.Body), "机身启动区已变化，请重新读取。");
                    log.Save("before-body",result.Body);
                    log.Write("body before sha256=" + Rules.Digest(result.Body));
                }
            }
            if (inspect && result.CardIssue == null)
            {
                Step("正在核对 SD 卡容量和分区…");
                try { result.Card = camera.ReadCard(); }
                catch (UnsupportedLayout ex) { result.CardIssue = ex.Message; }
            }
            if (changeCard)
            {
                Step("正在比对并备份 SD 卡引导扇区…");
                var card = camera.ReadCard();
                before.Card.RequireSame(card);
                SaveCard(card,"before");
                bool enable = sd == Choice.Enable;
                Step(enable ? "正在启用 SD 卡标志…" : "正在清除 SD 卡标志…");
                cardStatus = "写入状态待核实";
                camera.SetCard(enable);
                Step("正在回读 SD 卡的三个扇区…");
                result.Card = camera.ReadCard();
                SaveCard(result.Card,"after");
                card.Verify(result.Card,enable);
                cardStatus = enable ? "已核实启用" : "已核实关闭";
                log.Write(Outcome);
            }
            if (changeBody)
            {
                if (changeCard)
                {
                    Step("再次核对机身启动区…");
                    Rules.Require(camera.ReadBody().SequenceEqual(result.Body), "机身内容已变化，取消机身写入。");
                }
                bool enable = body == Choice.Enable;
                var expected = Rules.NewBody(result.Body,enable);
                Step(enable ? "正在启用机身标志…" : "正在关闭机身标志…");
                bodyStatus = "写入状态待核实";
                camera.SetBody(enable);
                Step("正在逐字节回读机身启动区…");
                result.Body = camera.ReadBody();
                log.Save("after-body",result.Body);
                Rules.Require(result.Body.SequenceEqual(expected), "机身回读与预期不符。请保留备份，勿重复写入。");
                bodyStatus = enable ? "已核实启用" : "已核实关闭";
                log.Write(Outcome);
            }
            return result;
        }
        catch { failed = true; throw; }
        finally
        {
            try { camera.Finish(); }
            catch (Exception ex)
            {
                log.Write("会话清理异常 " + ex.Message);
                if (!failed) throw;
            }
        }
    }
}
