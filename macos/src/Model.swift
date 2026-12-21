import CryptoKit
import Darwin
import Foundation

// Exactly two independent settings. There is deliberately no raw-write API.
enum Choice {
    case keep
    case enable
    case disable
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct UnsupportedLayoutError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct BinaryReader {
    let data: Data
    var offset: Int = 0

    init(_ data: Data) {
        self.data = data
    }

    var remaining: Int { max(0, data.count - offset) }

    mutating func u8() throws -> UInt8 {
        guard offset + 1 <= data.count else { throw AppError("数据读取越界。") }
        let value = data[data.startIndex + offset]
        offset += 1
        return value
    }

    mutating func u16() throws -> UInt16 {
        guard offset + 2 <= data.count else { throw AppError("数据读取越界。") }
        let i = data.startIndex + offset
        let value = UInt16(data[i]) | (UInt16(data[i + 1]) << 8)
        offset += 2
        return value
    }

    mutating func u32() throws -> UInt32 {
        guard offset + 4 <= data.count else { throw AppError("数据读取越界。") }
        let i = data.startIndex + offset
        let value = UInt32(data[i])
            | (UInt32(data[i + 1]) << 8)
            | (UInt32(data[i + 2]) << 16)
            | (UInt32(data[i + 3]) << 24)
        offset += 4
        return value
    }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= data.count else { throw AppError("数据读取越界。") }
        let start = data.startIndex + offset
        let slice = data[start ..< (start + count)]
        offset += count
        return Data(slice)
    }

    mutating func string16() throws -> String {
        let count = Int(try u8())
        let byteCount = count * 2
        let raw = try bytes(byteCount)
        guard let decoded = String(data: raw, encoding: .utf16LittleEndian) else {
            throw AppError("设备字符串编码无效。")
        }
        var result = decoded
        while result.last == "\0" {
            result.removeLast()
        }
        return result
    }

    mutating func array16() throws -> [UInt16] {
        let count = try u32()
        try Rules.require(count <= 4096, "设备信息数组超长。")
        var values: [UInt16] = []
        values.reserveCapacity(Int(count))
        for _ in 0 ..< count {
            values.append(try u16())
        }
        return values
    }
}

final class Identity {
    var model: String = ""
    var firmware: String = ""
    var serial: String = ""
    var operations: [UInt16] = []

    init(model: String = "", firmware: String = "", serial: String = "", operations: [UInt16] = []) {
        self.model = model
        self.firmware = firmware
        self.serial = serial
        self.operations = operations
    }

    func sameDevice(_ other: Identity?) throws {
        try Rules.require(
            other != nil && model == other!.model && firmware == other!.firmware && serial == other!.serial,
            "相机已更换，请重新读取。"
        )
    }

    static func string16(_ r: inout BinaryReader) throws -> String {
        try r.string16()
    }

    static func parse(_ data: Data) throws -> Identity {
        var r = BinaryReader(data)
        _ = try r.u16()
        _ = try r.u32()
        _ = try r.u16()
        _ = try r.string16()
        _ = try r.u16()
        let ops = try r.array16()
        for _ in 0 ..< 4 {
            _ = try r.array16()
        }
        let maker = try r.string16()
        let model = try r.string16()
        let firmware = try r.string16()
        let serial = try r.string16()
        let id = Identity(model: model, firmware: firmware, serial: serial, operations: ops)
        try Rules.require(
            r.remaining == 0 && !serial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "设备身份数据不完整。"
        )
        try Rules.require(
            maker.lowercased().hasPrefix("canon")
                && (id.model == "Canon PowerShot V1" || id.model == "PowerShot V1")
                && id.firmware == "3-1.2.0",
            "仅支持 Canon PowerShot V1 固件 1.2.0。"
        )
        try Rules.require(
            id.operations.contains(0x905c) && id.operations.contains(0x9051),
            "相机当前的 USB 模式不支持此操作。"
        )
        return id
    }
}

final class Snapshot {
    var camera: Identity?
    var body: Data?
    var card: Card?
    var cardIssue: String?
    var bodyEnabled: Bool {
        guard let body else { return false }
        return (try? Rules.bodyEnabled(body)) ?? false
    }
}

final class Card {
    var total: UInt32
    var partition: UInt32
    var markerLba: UInt32
    var mbr: Data
    var boot: Data
    var previous: Data
    var fileSystem: String
    var enabled: Bool

    init(
        total: UInt32,
        partition: UInt32,
        markerLba: UInt32,
        mbr: Data,
        boot: Data,
        previous: Data,
        fileSystem: String,
        enabled: Bool
    ) {
        self.total = total
        self.partition = partition
        self.markerLba = markerLba
        self.mbr = mbr
        self.boot = boot
        self.previous = previous
        self.fileSystem = fileSystem
        self.enabled = enabled
    }

    var previousIsTarget: Bool { markerLba == partition - 1 }
    var target: Data { previousIsTarget ? previous : boot }

    func requireSame(_ now: Card?) throws {
        try Rules.require(
            now != nil
                && now!.total == total
                && now!.partition == partition
                && now!.markerLba == markerLba
                && now!.mbr == mbr
                && now!.previous == previous
                && now!.boot == boot,
            "SD 卡或引导扇区已变化。请重新读取。"
        )
    }

    func verify(_ after: Card, set: Bool) throws {
        var expectedBoot = boot
        var expectedPrev = previous
        let mark = Rules.marker(set)
        if previousIsTarget {
            expectedPrev.replaceSubrange(480 ..< 488, with: mark)
        } else {
            expectedBoot.replaceSubrange(480 ..< 488, with: mark)
        }
        try Rules.require(
            after.total == total
                && after.markerLba == markerLba
                && after.enabled == set
                && after.mbr == mbr
                && after.boot == expectedBoot
                && after.previous == expectedPrev,
            "SD 卡整扇区回读不符。请保留备份，勿重复写入。"
        )
    }
}

enum Rules {
    static func require(_ ok: Bool, _ message: String) throws {
        if !ok { throw AppError(message) }
    }

    static func digest(_ data: Data) -> String {
        let hash = SHA256.hash(data: data)
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    static func u16(_ b: Data, _ at: Int) -> UInt16 {
        let i = b.startIndex + at
        return UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
    }

    static func word(_ b: Data, _ at: Int) -> UInt32 {
        let i = b.startIndex + at
        return UInt32(b[i])
            | (UInt32(b[i + 1]) << 8)
            | (UInt32(b[i + 2]) << 16)
            | (UInt32(b[i + 3]) << 24)
    }

    static func u64(_ b: Data, _ at: Int) -> UInt64 {
        let lo = UInt64(word(b, at))
        let hi = UInt64(word(b, at + 4))
        return lo | (hi << 32)
    }

    static func setWord(_ b: inout Data, _ at: Int, _ value: UInt32) {
        let i = b.startIndex + at
        b[i] = UInt8(truncatingIfNeeded: value)
        b[i + 1] = UInt8(truncatingIfNeeded: value >> 8)
        b[i + 2] = UInt8(truncatingIfNeeded: value >> 16)
        b[i + 3] = UInt8(truncatingIfNeeded: value >> 24)
    }

    static func wordBytes(_ value: UInt32) -> Data {
        var d = Data(count: 4)
        setWord(&d, 0, value)
        return d
    }

    @discardableResult
    static func bodyEnabled(_ data: Data?) throws -> Bool {
        guard let data else { throw AppError("机身启动区读取不完整。") }
        try require(data.count == 4096, "机身启动区读取不完整。")
        let v = word(data, 4)
        try require(v == 0 || v == UInt32.max, "机身启动字不是已知状态，已停止。")
        // Reject erased or empty blocks, even if the flag itself looks valid.
        try require(data.contains(where: { $0 != 255 }) && data.contains(where: { $0 != 0 }), "机身启动区内容异常。")
        return v == UInt32.max
    }

    static func newBody(_ old: Data, set: Bool) throws -> Data {
        _ = try bodyEnabled(old)
        var b = old
        setWord(&b, 4, set ? UInt32.max : 0)
        return b
    }

    static func marker(_ set: Bool) -> Data {
        set ? Data("BOOTDISK".utf8) : Data(count: 8)
    }

    static func requested(_ action: Choice, current: Bool) -> Bool {
        return action != .keep && current != (action == .enable)
    }

    private static func signature(_ sector: Data) throws {
        try require(
            sector.count == 512 && sector[sector.startIndex + 510] == 85 && sector[sector.startIndex + 511] == 170,
            "SD 卡扇区签名无效。"
        )
    }

    static func partition(_ mbr: Data, total: UInt32) throws -> UInt32 {
        try signature(mbr)
        let p = word(mbr, 454)
        let count = word(mbr, 458)
        let validTypes: Set<UInt8> = [6, 7, 11, 12, 14]
        let bootFlag = mbr[mbr.startIndex + 446]
        let partType = mbr[mbr.startIndex + 450]
        let extraEntries = mbr[(mbr.startIndex + 462) ..< (mbr.startIndex + 510)]
        try require(
            (bootFlag == 0 || bootFlag == 128)
                && validTypes.contains(partType)
                && !extraEntries.contains(where: { $0 != 0 }),
            "只支持单分区 MBR 格式的 SD 卡。"
        )
        try require(
            p > 1 && p <= 65535 && count > 0 && UInt64(p) + UInt64(count) <= UInt64(total) && total != UInt32.max,
            "SD 卡容量或分区边界不符合要求。"
        )
        return p
    }

    static func parseCard(total: UInt32, mbr: Data, boot: Data, prev: Data) throws -> Card {
        let p = try partition(mbr, total: total)
        try signature(boot)
        try require(prev.count == 512, "分区前扇区读取不完整。")
        let large = total >= 0x0400_0000
        let sectorCount = word(mbr, 458)
        let partType = mbr[mbr.startIndex + 450]
        let fs: String

        if partType == 7 && String(data: boot.subdata(in: 3 ..< 11), encoding: .ascii) == "EXFAT   " {
            try require(
                large
                    && boot[boot.startIndex + 108] == 9
                    && u64(boot, 64) == UInt64(p)
                    && u64(boot, 72) == UInt64(sectorCount),
                "exFAT 卡容量、扇区长度或分区偏移不支持。"
            )
            fs = "exFAT"
        } else {
            let fat32 = (partType == 11 || partType == 12)
                && String(data: boot.subdata(in: 82 ..< 90), encoding: .ascii) == "FAT32   "
            let fat16 = (partType == 6 || partType == 14)
                && String(data: boot.subdata(in: 54 ..< 62), encoding: .ascii) == "FAT16   "
            var length = UInt32(u16(boot, 19))
            if length == 0 {
                length = word(boot, 32)
            }
            try require(
                (fat32 || fat16) && u16(boot, 11) == 512 && word(boot, 28) == p && length == sectorCount,
                "无法核实 FAT 分区布局。"
            )
            fs = fat32 ? "FAT32" : "FAT16"
        }

        let targetSector = large ? prev : boot
        let markerSlice = targetSector.subdata(in: 480 ..< 488)
        let enabled = markerSlice == marker(true)
        try require(enabled || markerSlice == marker(false), "SD 标志位置含未知数据，已阻止覆盖。")

        return Card(
            total: total,
            partition: p,
            markerLba: large ? p - 1 : p,
            mbr: mbr,
            boot: boot,
            previous: prev,
            fileSystem: fs,
            enabled: enabled
        )
    }
}

final class RunLog {
    let folder: URL
    private let handle: FileHandle
    private let lock = NSLock()
    private var isClosed = false
    private var checks: Int = 0
    private var _alignmentFailures: [String] = []
    var alignmentFailures: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _alignmentFailures
    }
    private let isoFormatter: ISO8601DateFormatter

    init(root: URL) throws {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let rand = String(format: "%06x", UInt32.random(in: 0 ... 0xFF_FFFF))
        folder = root.appendingPathComponent("\(df.string(from: Date()))-\(rand)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let sessionURL = folder.appendingPathComponent("session.txt")
        FileManager.default.createFile(atPath: sessionURL.path, contents: Data())
        handle = try FileHandle(forWritingTo: sessionURL)

        isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func write(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        if isClosed { return }
        let line = "\(isoFormatter.string(from: Date()))  \(text)\n"
        if let data = line.data(using: .utf8) {
            try? handle.write(contentsOf: data)
            try? handle.synchronize()
        }
    }

    func save(_ name: String, _ bytes: Data) throws {
        let url = folder.appendingPathComponent("\(name).bin")
        let fd = Darwin.open(url.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        if fd < 0 {
            throw AppError("无法创建备份文件 \(name).bin (\(String(cString: strerror(errno))))。")
        }
        var writeOK = true
        bytes.withUnsafeBytes { raw in
            var remaining = raw.count
            var offset = 0
            while remaining > 0 {
                let n = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), remaining)
                if n <= 0 {
                    writeOK = false
                    break
                }
                offset += n
                remaining -= n
            }
        }
        let syncResult = Darwin.fsync(fd)
        let closeResult = Darwin.close(fd)
        try Rules.require(writeOK && syncResult == 0 && closeResult == 0, "写入备份文件 \(name).bin 失败。")
        let readBack = try Data(contentsOf: url)
        try Rules.require(readBack == bytes, "电脑上的备份校验失败。")
    }

    func aligned(address: UInt32, alignment: UInt32, site: String, obj: String, phase: String) -> Bool {
        lock.lock()
        checks += 1
        let order = checks
        if address % alignment == 0 {
            lock.unlock()
            return true
        }
        let line = String(
            format: "ALIGN order=%d address=0x%08X required=%u remainder=%u site=%@ object=%@ phase=%@",
            order, address, alignment, address % alignment, site, obj, phase
        )
        _alignmentFailures.append(line)
        let closed = isClosed
        let lineData = "\(isoFormatter.string(from: Date()))  \(line)\n".data(using: .utf8)
        if !closed, let data = lineData {
            try? handle.write(contentsOf: data)
            try? handle.synchronize()
        }
        lock.unlock()
        return false
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        if isClosed { return }
        isClosed = true
        try? handle.synchronize()
        try? handle.close()
    }
}
