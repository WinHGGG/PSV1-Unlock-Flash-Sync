import Foundation

final class Controller {
    private let log: RunLog
    private let progress: (String) -> Void
    private var cardStatus = "未写入"
    private var bodyStatus = "未写入"

    var outcome: String { "机身 \(bodyStatus)    SD 卡 \(cardStatus)" }

    init(log: RunLog, progress: @escaping (String) -> Void) {
        self.log = log
        self.progress = progress
    }

    private func step(_ message: String) {
        log.write(message)
        progress(message)
    }

    private func saveCard(_ card: Card, _ label: String) throws {
        log.write(
            "SD \(label) total=\(card.total) partition=\(card.partition) " +
                "target=\(card.markerLba) sha256=\(Rules.digest(card.target))"
        )
        try log.save("\(label)-mbr", card.mbr)
        try log.save("\(label)-partition", card.boot)
        try log.save("\(label)-previous", card.previous)
    }

    func run(camera: CameraProtocol, before: Snapshot?, body: Choice, sd: Choice) throws -> Snapshot {
        let inspect = before == nil
        var changeCard = false
        var changeBody = false
        if inspect {
            try Rules.require(body == .keep && sd == .keep, "写入前必须先读取状态。")
        } else if let before {
            changeBody = Rules.requested(body, current: before.bodyEnabled)
            try Rules.require(sd == .keep || before.card != nil, "没有已确认的 SD 卡。")
            changeCard = sd != .keep && Rules.requested(sd, current: before.card!.enabled)
            try Rules.require(changeCard || changeBody, "设置与当前一致，无需写入。")
        }

        let result = Snapshot()
        do {
            step("正在核对机型、固件和 USB 会话…")
            result.camera = try camera.open(wantCard: inspect || changeCard, expected: before?.camera)
            if let before {
                try before.camera?.sameDevice(result.camera)
            }
            result.cardIssue = camera.cardIssue
            if inspect || changeBody {
                step("正在读取机身启动区…")
                let bodyData = try camera.readBody()
                result.body = bodyData
                _ = try Rules.bodyEnabled(bodyData)
                if let before {
                    try Rules.require(bodyData == before.body, "机身启动区已变化，请重新读取。")
                    try log.save("before-body", bodyData)
                    log.write("body before sha256=\(Rules.digest(bodyData))")
                }
            }
            if inspect && result.cardIssue == nil {
                step("正在核对 SD 卡容量和分区…")
                do {
                    result.card = try camera.readCard()
                } catch let ex as UnsupportedLayoutError {
                    result.cardIssue = ex.message
                }
            }
            if changeCard, let before {
                step("正在比对并备份 SD 卡引导扇区…")
                let card = try camera.readCard()
                try before.card?.requireSame(card)
                try saveCard(card, "before")
                let enable = sd == .enable
                step(enable ? "正在启用 SD 卡标志…" : "正在清除 SD 卡标志…")
                cardStatus = "写入状态待核实"
                try camera.setCard(enable)
                step("正在回读 SD 卡的三个扇区…")
                let afterCard = try camera.readCard()
                result.card = afterCard
                try saveCard(afterCard, "after")
                try card.verify(afterCard, set: enable)
                cardStatus = enable ? "已核实启用" : "已核实关闭"
                log.write(outcome)
            }
            if changeBody {
                if changeCard {
                    step("再次核对机身启动区…")
                    let currentBody = try camera.readBody()
                    try Rules.require(currentBody == result.body, "机身内容已变化，取消机身写入。")
                }
                let enable = body == .enable
                guard let prevBody = result.body else {
                    throw AppError("机身启动区读取不完整。")
                }
                let expected = try Rules.newBody(prevBody, set: enable)
                step(enable ? "正在启用机身标志…" : "正在关闭机身标志…")
                bodyStatus = "写入状态待核实"
                try camera.setBody(enable)
                step("正在逐字节回读机身启动区…")
                let afterBody = try camera.readBody()
                result.body = afterBody
                try log.save("after-body", afterBody)
                try Rules.require(afterBody == expected, "机身回读与预期不符。请保留备份，勿重复写入。")
                bodyStatus = enable ? "已核实启用" : "已核实关闭"
                log.write(outcome)
            }
        } catch {
            do {
                try camera.finish()
            } catch let finishErr {
                log.write("会话清理异常 \(finishErr.localizedDescription)")
            }
            throw error
        }

        do {
            try camera.finish()
        } catch let finishErr {
            log.write("会话清理异常 \(finishErr.localizedDescription)")
            throw finishErr
        }
        return result
    }
}
