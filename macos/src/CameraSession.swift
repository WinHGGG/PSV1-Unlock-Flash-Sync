import Foundation

// This protocol deliberately exposes only the two settings used by the UI.
protocol CameraProtocol {
    func open(wantCard: Bool, expected: Identity?) throws -> Identity
    var cardIssue: String? { get }
    func readBody() throws -> Data
    func readCard() throws -> Card
    func setCard(_ enabled: Bool) throws
    func setBody(_ enabled: Bool) throws
    func finish() throws
}

enum FrameArg {
    case string(String)
    case uint32(UInt32)
}

final class CameraSession: CameraProtocol {
    private static let emptyParams: [UInt32] = []
    private static let serviceOpcodes: [UInt16] = [0x9052, 0x9053, 0x9057, 0x9058, 0x9059, 0x905a, 0x905b]
    private static let bodySector: UInt32 = 0xe3ff8000

    private let device: PtpDevice
    private let log: RunLog
    private let suffix: String
    private var original: Identity?
    private var entered = false
    private var active = false
    private var link = true
    private var cardReady = false
    private var bodyRead = false
    private var cardRead = false
    private var scratch: UInt32 = 0
    private var operations = 0
    private(set) var cardIssue: String?

    init(device: PtpDevice, log: RunLog) {
        self.device = device
        self.log = log
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        self.suffix = "_" + id
    }

    private func call(_ op: UInt16, _ p: [UInt32], _ bytes: Data?, _ read: Bool) throws -> PtpReply {
        operations += 1
        try Rules.require(link && operations <= 5000, "连接已中止或超过会话操作限制。")
        let reply: PtpReply
        do {
            reply = try device.execute(
                opcode: op,
                parameters: p,
                outgoing: bytes,
                read: read,
                expectedReadLength: nil,
                maxReadLength: ImageCapturePtp.maximumReadBytes
            )
        } catch {
            link = false
            throw error
        }
        try Rules.require(reply.code == 0x2001, String(format: "PTP %04X 返回 %04X，操作已停止。", op, reply.code))
        return reply
    }

    private static func checkEmpty(_ reply: PtpReply) throws {
        try Rules.require(reply.parameters.isEmpty && reply.data.isEmpty, "响应格式异常。")
    }

    private func identify(service: Bool) throws -> Identity {
        let id = try Identity.parse(call(0x1001, Self.emptyParams, nil, true).data)
        if let original { try original.sameDevice(id) }
        let matched = service
            ? Self.serviceOpcodes.allSatisfy(id.operations.contains)
            : !Self.serviceOpcodes.contains(where: id.operations.contains)
        try Rules.require(matched, "相机会话状态异常，请断开 USB 并重启相机。")
        return id
    }

    static func checkStorage(_ data: Data) -> String? {
        if data.count < 28 || Rules.u16(data, 4) != 0 {
            return "SD 卡不可写或信息不完整。"
        }
        var r = BinaryReader(data)
        r.offset = 26
        guard let label = try? Identity.string16(&r), label == "SD1", Rules.u64(data, 6) != 0 else {
            return "未检测到可用的 SD1。"
        }
        return nil
    }

    private func storage() throws -> String? {
        let ids = try call(0x1004, Self.emptyParams, nil, true).data
        if ids.count != 8 || Rules.word(ids, 0) != 1 || (Rules.word(ids, 4) & 0xffff) == 0 {
            return "需要一张已装入、可写的 SD 卡。"
        }
        let storageData = try call(0x1005, [Rules.word(ids, 4)], nil, true).data
        return Self.checkStorage(storageData)
    }

    static func frame(_ name: String, _ args: [FrameArg]) -> Data {
        var out = Data()
        out.append(contentsOf: (name + "\0").utf8)
        appendU32(&out, UInt32(args.count))
        var strings: [Data] = []
        for arg in args {
            switch arg {
            case .string(let str):
                let text = Data((str + "\0").utf8)
                strings.append(text)
                appendU32(&out, 4)
                appendU64(&out, 0)
                appendU32(&out, UInt32(strings.count))
                appendU32(&out, UInt32(text.count))
            case .uint32(let val):
                appendU32(&out, 2)
                appendU64(&out, UInt64(val))
                appendU32(&out, 0)
                appendU32(&out, 0)
            }
        }
        if !args.isEmpty {
            appendU32(&out, UInt32(strings.count))
        }
        for i in 0 ..< strings.count {
            appendU32(&out, UInt32(i + 1))
            out.append(strings[i])
        }
        return out
    }

    private static func appendU32(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8(truncatingIfNeeded: v))
        data.append(UInt8(truncatingIfNeeded: v >> 8))
        data.append(UInt8(truncatingIfNeeded: v >> 16))
        data.append(UInt8(truncatingIfNeeded: v >> 24))
    }

    private static func appendU64(_ data: inout Data, _ v: UInt64) {
        appendU32(&data, UInt32(truncatingIfNeeded: v))
        appendU32(&data, UInt32(truncatingIfNeeded: v >> 32))
    }

    @discardableResult
    private func event(_ name: String, _ args: FrameArg...) throws -> UInt32 {
        try Rules.require(active, "当前会话未通过相机检查。")
        let reply = try call(0x9052, [0, 0], Self.frame(name, args), false)
        try Rules.require(reply.data.isEmpty && reply.parameters.count == 1, "原生指令返回格式异常。")
        return reply.parameters[0]
    }

    func open(wantCard: Bool, expected: Identity?) throws -> Identity {
        let orig = try identify(service: false)
        original = orig
        if let expected { try expected.sameDevice(orig) }
        if wantCard { cardIssue = try storage() }
        if expected != nil, let issue = cardIssue { throw AppError(issue) }
        entered = true
        let keys: [FrameArg] = [.string("gunmafukaya"), .uint32(482572), .uint32(2188291)]
        for key in keys {
            try Self.checkEmpty(call(0x905c, Self.emptyParams, Self.frame("saitamatch", [key]), false))
        }
        _ = try identify(service: true)
        active = true
        try guardCode(0xe011049c, 16, Fingerprints.peek)
        try guardCode(0xe09c4e4c, 32, Fingerprints.boot)
        if wantCard && cardIssue == nil {
            try prepareCard()
        }
        return orig
    }

    private func words(_ start: UInt32, _ length: Int, _ area: String) throws -> Data {
        let a = log.aligned(address: start, alignment: 4, site: "Words.start", obj: area, phase: "read")
        let b = log.aligned(address: UInt32(length), alignment: 4, site: "Words.length", obj: area, phase: "read")
        try Rules.require(a && b, "读取对齐检查失败，详情已记录。")
        var data = Data(count: length)
        for i in stride(from: 0, to: length, by: 4) {
            let val = try event("Peek32", .uint32(start + UInt32(i)))
            Rules.setWord(&data, i, val)
        }
        return data
    }

    private func guardCode(_ address: UInt32, _ length: Int, _ digest: String) throws {
        let code = try words(address & ~UInt32(3), length, "code")
        try Rules.require(Rules.digest(code) == digest, "原厂函数校验不符，无法确认固件版本。")
    }

    private func prepareCard() throws {
        let entries: [(String, UInt32, String)] = [
            ("V1CardAlloc", 0xe072ca31, Fingerprints.alloc),
            ("V1CardFree", 0xe072ca37, Fingerprints.free),
            ("V1CardRead", 0xe013f709, Fingerprints.read),
            ("V1CardSize", 0xe01a1b15, Fingerprints.size),
            ("V1CardMarker", 0xe062d221, Fingerprints.mark),
        ]
        for item in entries {
            try guardCode(item.1, 16, item.2)
        }
        for item in entries {
            try Rules.require(
                event("ExportToEventProcedure", .string(item.0 + suffix), .uint32(item.1)) == 0,
                "无法初始化 SD 接口。请断开 USB 并重启相机。"
            )
        }
        let value = try event("V1CardAlloc" + suffix, .uint32(32768))
        let a = log.aligned(address: value, alignment: 32, site: "PrepareCard.dma", obj: "SD buffer", phase: "allocate")
        let b = log.aligned(address: value, alignment: 4, site: "PrepareCard.word", obj: "SD buffer", phase: "allocate")
        try Rules.require(
            (a && b) && value >= 0x4000_0000 && value <= 0x6000_0000 - 32768,
            "SD 缓冲区地址异常，停止操作。"
        )
        scratch = value
        cardReady = true
    }

    private func sector(_ lba: UInt32) throws -> Data {
        let ok = lba <= 65535
        try Rules.require(ok && (try event("V1CardRead" + suffix, .uint32(0), .uint32(scratch), .uint32(lba), .uint32(1))) == 0, "SD 扇区读取失败。")
        return try words(scratch, 512, "SD sector")
    }

    func readCard() throws -> Card {
        try Rules.require(cardReady, "SD 接口未就绪。")
        try Rules.require(try event("V1CardSize" + suffix, .uint32(0), .uint32(scratch)) == 0, "无法取得 SD 卡物理容量。")
        let total = Rules.word(try words(scratch, 4, "SD size"), 0)
        let mbr = try sector(0)
        let p: UInt32
        do {
            p = try Rules.partition(mbr, total: total)
        } catch {
            try? log.save("unexpected-mbr", mbr)
            throw UnsupportedLayoutError(error.localizedDescription)
        }
        let boot = try sector(p)
        let prev = try sector(p - 1)
        let card: Card
        do {
            card = try Rules.parseCard(total: total, mbr: mbr, boot: boot, prev: prev)
        } catch {
            try? log.save("unexpected-mbr", mbr)
            try? log.save("unexpected-partition", boot)
            try? log.save("unexpected-previous", prev)
            throw UnsupportedLayoutError(error.localizedDescription)
        }
        cardRead = true
        return card
    }

    func readBody() throws -> Data {
        let bytes = try words(Self.bodySector, 4096, "body flag sector")
        do {
            _ = try Rules.bodyEnabled(bytes)
        } catch {
            try? log.save("unexpected-body", bytes)
            throw error
        }
        bodyRead = true
        return bytes
    }

    func setBody(_ enabled: Bool) throws {
        try Rules.require(bodyRead, "缺少机身快照。")
        bodyRead = false
        try Rules.require(
            try event(enabled ? "EnableBootDisk" : "DisableBootDisk") == 0,
            "机身指令未返回成功。请先重新读取状态。"
        )
    }

    func setCard(_ enabled: Bool) throws {
        try Rules.require(cardRead && cardReady, "缺少 SD 卡快照。")
        cardRead = false
        // This routine returns its allocator cleanup result. Only readback proves a change.
        let result = try event("V1CardMarker" + suffix, .uint32(0), .uint32(enabled ? 1 : 0), .uint32(1))
        log.write(String(format: "SD function returned 0x%08X, verification pending", result))
    }

    func finish() throws {
        var problem: Error?
        if link && scratch != 0 {
            do { _ = try event("V1CardFree" + suffix, .uint32(scratch)) }
            catch { problem = error }
        }
        if link && entered {
            do {
                try Self.checkEmpty(call(0x9051, Self.emptyParams, nil, false))
                active = false
                _ = try identify(service: false)
            } catch {
                problem = error
            }
        }
        if !link || problem != nil {
            throw AppError("无法确认相机会话已正常结束。请断开 USB 并重启相机。")
        }
    }
}
