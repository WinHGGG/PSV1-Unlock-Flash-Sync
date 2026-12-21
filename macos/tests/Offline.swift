import AppKit
import Foundation

// No ImageCaptureCore enumeration, service session, live camera or disk-device access.
@main
enum Offline {
    private static var checks = 0
    private static let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("V1BootDiskTests", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)

    private static func check(_ ok: Bool, _ name: String) throws {
        if !ok { throw AppError("FAIL: \(name)") }
        checks += 1
    }

    private static func refused(_ action: () throws -> Void, _ name: String) throws {
        do {
            try action()
        } catch is AppError {
            try check(true, name)
            return
        } catch is UnsupportedLayoutError {
            try check(true, name)
            return
        }
        throw AppError("Expected rejection: \(name)")
    }

    private static func sector() -> Data {
        var b = Data(count: 512)
        b[510] = 85
        b[511] = 170
        return b
    }

    private static func fixture(_ total: UInt32, enable: Bool = false, exfat: Bool = true) throws -> Card {
        let start: UInt32 = 8192
        let length = total - start
        var m = sector()
        var b = sector()
        var prev = Data(count: 512)
        m[450] = exfat ? 7 : 12
        Rules.setWord(&m, 454, start)
        Rules.setWord(&m, 458, length)
        if exfat {
            b.replaceSubrange(3 ..< 11, with: Data("EXFAT   ".utf8))
            Rules.setWord(&b, 64, start)
            Rules.setWord(&b, 72, length)
            b[108] = 9
        } else {
            b.replaceSubrange(82 ..< 90, with: Data("FAT32   ".utf8))
            b[12] = 2
            Rules.setWord(&b, 28, start)
            Rules.setWord(&b, 32, length)
        }
        if enable {
            if total >= 0x0400_0000 {
                prev.replaceSubrange(480 ..< 488, with: Rules.marker(true))
            } else {
                b.replaceSubrange(480 ..< 488, with: Rules.marker(true))
            }
        }
        return try Rules.parseCard(total: total, mbr: m, boot: b, prev: prev)
    }

    private final class FakeCamera: CameraProtocol {
        var id = Identity(model: "PowerShot V1", firmware: "3-1.2.0", serial: "mock")
        var body: Data
        var storage: Card?
        var fault: String?
        var actions: [String] = []
        var cardIssue: String?

        init() throws {
            var b = Data(count: 4096)
            b[20] = 0x43
            self.body = b
            self.storage = try fixture(249_737_216)
        }

        func open(wantCard: Bool, expected: Identity?) throws -> Identity {
            return id
        }

        func readBody() throws -> Data {
            return body
        }

        func readCard() throws -> Card {
            guard let storage else { throw AppError("No card") }
            return storage
        }

        func setCard(_ enabled: Bool) throws {
            actions.append("SD")
            if fault == "link" { throw AppError("Disconnected") }
            if fault == "unchanged" { return }
            let total = storage?.total ?? 249_737_216
            let updated = try fixture(total, enable: enabled)
            if fault == "extra" {
                updated.boot[300] &+= 1
            }
            storage = updated
            if fault == "changedBody" {
                body[22] &+= 1
            }
        }

        func setBody(_ enabled: Bool) throws {
            actions.append("Body")
            if fault == "body" { throw AppError("Mock failure") }
            var updated = try Rules.newBody(body, set: enabled)
            if fault == "extraBody" {
                updated[73] &+= 1
            }
            body = updated
        }

        func finish() throws {
            actions.append("end")
            if fault == "exit" { throw AppError("Exit") }
        }
    }

    private static func inspect(_ camera: FakeCamera) throws -> Snapshot {
        let log = try RunLog(root: root)
        defer { log.close() }
        let data = try Controller(log: log, progress: { _ in }).run(camera: camera, before: nil, body: .keep, sd: .keep)
        try check(camera.actions == ["end"], "inspection does not write")
        camera.actions.removeAll()
        return data
    }

    private static func flow() throws {
        var fake = try FakeCamera()
        var saved = try inspect(fake)

        do {
            let log = try RunLog(root: root)
            defer { log.close() }
            let c = Controller(log: log, progress: { _ in })
            let result = try c.run(camera: fake, before: saved, body: .enable, sd: .enable)
            try check(result.bodyEnabled && result.card?.enabled == true, "enabled")
            try check(fake.actions == ["SD", "Body", "end"], "SD verified first")
            let binFiles = try FileManager.default.contentsOfDirectory(atPath: log.folder.path)
                .filter { $0.hasSuffix(".bin") }
            try check(binFiles.count == 8, "before and after")
            let beforeBody = try Data(contentsOf: log.folder.appendingPathComponent("before-body.bin"))
            try check(beforeBody == saved.body, "backup exact")
            fake.actions.removeAll()
            try refused({ _ = try c.run(camera: fake, before: result, body: .enable, sd: .keep) }, "idempotent")
            try check(fake.actions.isEmpty, "noop does not open")
            saved = result
        }

        do {
            let log = try RunLog(root: root)
            defer { log.close() }
            let result = try Controller(log: log, progress: { _ in })
                .run(camera: fake, before: saved, body: .disable, sd: .disable)
            try check(!result.bodyEnabled && result.card?.enabled == false, "disable")
        }

        let faults = ["different", "missing", "link", "changed", "changedBody", "extra", "unchanged", "body", "extraBody", "exit"]
        for fault in faults {
            let log = try RunLog(root: root)
            defer { log.close() }
            fake = try FakeCamera()
            saved = try inspect(fake)
            fake.fault = fault
            if fault == "different" { fake.id = Identity(serial: "other") }
            if fault == "missing" { fake.storage = nil }
            if fault == "changed" { fake.storage = try fixture(249_737_216, enable: true) }
            let c = Controller(log: log, progress: { _ in })
            try refused({ _ = try c.run(camera: fake, before: saved, body: .enable, sd: .enable) }, fault)
            let cardSent = !["different", "missing", "changed"].contains(fault)
            let bodySent = ["body", "extraBody", "exit"].contains(fault)
            try check(
                fake.actions.contains("SD") == cardSent
                    && fake.actions.contains("Body") == bodySent
                    && fake.actions.last == "end",
                "\(fault) stops at correct boundary"
            )
            if fault == "body" {
                try check(
                    c.outcome.contains("SD 卡 已核实启用") && c.outcome.contains("写入状态待核实"),
                    "partial"
                )
            }
        }

        fake = try FakeCamera()
        fake.cardIssue = "no card"
        saved = try inspect(fake)
        do {
            let log = try RunLog(root: root)
            defer { log.close() }
            _ = try Controller(log: log, progress: { _ in }).run(camera: fake, before: saved, body: .enable, sd: .keep)
            try check(fake.actions == ["Body", "end"], "body only")
        }

        fake = try FakeCamera()
        saved = try inspect(fake)
        do {
            let log = try RunLog(root: root)
            defer { log.close() }
            _ = try Controller(log: log, progress: { _ in }).run(camera: fake, before: saved, body: .keep, sd: .enable)
            try check(fake.actions == ["SD", "end"], "SD only")
        }
    }

    private static func wireChecks() throws {
        // 1. CameraSession.frame byte-for-byte checks
        let f0 = CameraSession.frame("EnableBootDisk", [])
        let expected0 = Data("EnableBootDisk\0".utf8) + Data([0, 0, 0, 0])
        try check(f0 == expected0, "frame 0 args omits string count")

        let f1 = CameraSession.frame("saitamatch", [.string("gunmafukaya")])
        try check(f1.count == 11 + 4 + 20 + 4 + 4 + 12, "frame 1 string arg length")
        try check(Rules.word(f1, 11) == 1, "frame arg count")
        try check(Rules.word(f1, 15) == 4, "frame string tag")
        try check(Rules.word(f1, 27) == 1, "frame string index")
        try check(Rules.word(f1, 31) == 12, "frame string byte length")
        try check(Rules.word(f1, 35) == 1, "frame trailing string count")
        try check(Rules.word(f1, 39) == 1, "frame string table id")

        let f2 = CameraSession.frame("V1CardRead_12345678", [.uint32(0), .uint32(0x4000_1000), .uint32(8192), .uint32(1)])
        try check(Rules.word(f2, 20) == 4, "frame 4 uint args count")
        try check(Rules.word(f2, 24) == 2 && Rules.word(f2, 28) == 0, "frame uint arg 0")
        try check(Rules.word(f2, 48) == 0x4000_1000, "frame uint arg 1")
        try check(Rules.word(f2, 104) == 0, "frame 4 uint args trailing string count 0")

        // 2. PtpContainer roundtrip & unwrap
        let cmd = try PtpContainer.encodeCommand(opcode: 0x9052, transactionID: 7, parameters: [0, 0])
        try check(cmd.count == 20 && Rules.word(cmd, 0) == 20 && Rules.u16(cmd, 4) == 1 && Rules.u16(cmd, 6) == 0x9052, "ptp command container")

        var resp = Data(count: 16)
        Rules.setWord(&resp, 0, 16)
        resp[4] = 3; resp[5] = 0
        resp[6] = 0x01; resp[7] = 0x20
        Rules.setWord(&resp, 8, 7)
        Rules.setWord(&resp, 12, 0x1234_5678)
        let decoded = try PtpContainer.decodeResponse(resp)
        try check(decoded.code == 0x2001 && decoded.parameters == [0x1234_5678], "ptp response container")

        var wrapped = Data(count: 16)
        Rules.setWord(&wrapped, 0, 16)
        wrapped[4] = 2; wrapped[5] = 0
        wrapped[6] = 0x01; wrapped[7] = 0x10
        Rules.setWord(&wrapped, 12, 0xAABB_CCDD)
        let unwrapped = PtpContainer.unwrapDataPayload(wrapped, expectedOpcode: 0x1001)
        try check(unwrapped.count == 4 && Rules.word(unwrapped, 0) == 0xAABB_CCDD, "ptp data unwrap")
        let rawPayload = Data([1, 2, 3, 4])
        try check(PtpContainer.unwrapDataPayload(rawPayload, expectedOpcode: 0x1001) == rawPayload, "ptp raw payload passthrough")

        // 3. Identity.parse & CheckStorage
        func ptpStr(_ s: String) -> Data {
            var d = Data([UInt8(s.count + 1)])
            d.append(contentsOf: s.data(using: .utf16LittleEndian)!)
            d.append(contentsOf: [0, 0])
            return d
        }
        func ptpU16Arr(_ vals: [UInt16]) -> Data {
            var d = Rules.wordBytes(UInt32(vals.count))
            for v in vals {
                d.append(UInt8(truncatingIfNeeded: v))
                d.append(UInt8(truncatingIfNeeded: v >> 8))
            }
            return d
        }
        var info = Data()
        info.append(contentsOf: [0x64, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00])
        info.append(ptpStr("Canon"))
        info.append(contentsOf: [0x00, 0x00])
        info.append(ptpU16Arr([0x1001, 0x9051, 0x905c]))
        for _ in 0 ..< 4 { info.append(ptpU16Arr([])) }
        info.append(ptpStr("Canon Inc."))
        info.append(ptpStr("Canon PowerShot V1"))
        info.append(ptpStr("3-1.2.0"))
        info.append(ptpStr("1234567890"))
        let parsed = try Identity.parse(info)
        try check(parsed.model == "Canon PowerShot V1" && parsed.firmware == "3-1.2.0", "identity parse")

        var storage = Data(count: 34)
        storage[4] = 0; storage[5] = 0
        storage[6] = 1
        storage.replaceSubrange(26 ..< 34, with: ptpStr("SD1"))
        try check(CameraSession.checkStorage(storage) == nil, "checkStorage SD1 writable")
        storage[4] = 1
        try check(CameraSession.checkStorage(storage) != nil, "checkStorage rejects readonly")
    }

    private static func layout(snapshotPath: String?) throws {
        _ = NSApplication.shared
        let app = BootDiskApp()
        try check(!app.isApplyEnabled, "write locked on startup")
        app.display(try inspect(try FakeCamera()), inspect: true, detail: "")
        try check(!app.isApplyEnabled, "write locked after inspect")
        app.selectOption(key: "SD", choice: .enable)
        try check(app.isApplyEnabled, "explicit selection")
        app.selectOption(key: "SD", choice: .keep)
        try check(!app.isApplyEnabled, "keep means no change")
        if let snapshotPath {
            app.window.layoutIfNeeded()
            try app.renderSnapshot(to: snapshotPath)
        }
        app.window.close()
    }

    static func main() {
        do {
            let large = try fixture(0x0400_0000)
            let small = try fixture(0x03ff_ffff, enable: false, exfat: false)
            try check(large.markerLba == 8191 && small.markerLba == 8192, "capacity threshold")
            try small.verify(try fixture(small.total, enable: true, exfat: false), set: true)
            try large.verify(try fixture(large.total, enable: true), set: true)
            try refused({ _ = try fixture(0x03ff_ffff) }, "small exFAT")
            large.previous[480] = 90
            try refused({ _ = try Rules.parseCard(total: large.total, mbr: large.mbr, boot: large.boot, prev: large.previous) }, "unknown marker")
            small.mbr[462] = 1
            try refused({ _ = try Rules.partition(small.mbr, total: small.total) }, "multiple partitions")
            try refused({ _ = try Rules.bodyEnabled(Data(count: 4096)) }, "blank body")
            var unknown = Data(count: 4096)
            unknown[4] = 1
            try refused({ _ = try Rules.bodyEnabled(unknown) }, "unknown body")
            try refused({ _ = try Rules.bodyEnabled(Data(count: 4095)) }, "short body")

            let log = try RunLog(root: root)
            let a = log.aligned(address: 1, alignment: 4, site: "test-a", obj: "word", phase: "test")
            let b = log.aligned(address: 6, alignment: 8, site: "test-b", obj: "pair", phase: "test")
            try check(!(a || b) && log.alignmentFailures.count == 2 &&
                log.alignmentFailures[1].contains("order=2 address=0x00000006 required=8 remainder=6"), "alignment record order")
            log.close()

            try flow()
            try wireChecks()

            let concurrentLog = try RunLog(root: root)
            let group = DispatchGroup()
            for t in 0 ..< 4 {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    for i in 0 ..< 25 {
                        concurrentLog.write("thread=\(t) iter=\(i)")
                    }
                    group.leave()
                }
            }
            group.wait()
            concurrentLog.close()
            concurrentLog.write("after-close-ignored")
            let logText = try String(contentsOf: concurrentLog.folder.appendingPathComponent("session.txt"), encoding: .utf8)
            let lines = logText.split(separator: "\n")
            try check(lines.count == 100 && !logText.contains("after-close-ignored"), "RunLog concurrent writes")

            var snapshotPath: String?
            let args = CommandLine.arguments
            if let idx = args.firstIndex(of: "--snapshot"), idx + 1 < args.count {
                snapshotPath = args[idx + 1]
            }
            try layout(snapshotPath: snapshotPath)
            print("PASS: \(checks) offline checks. No camera I/O.")
        } catch {
            fputs("ERROR: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
