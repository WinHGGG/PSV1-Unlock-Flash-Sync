import Foundation
import ImageCaptureCore

struct PtpReply {
    var code: UInt32
    var parameters: [UInt32]
    var data: Data
}

protocol PtpDevice: AnyObject {
    func execute(
        opcode: UInt16,
        parameters: [UInt32],
        outgoing: Data?,
        read: Bool,
        expectedReadLength: Int?,
        maxReadLength: Int
    ) throws -> PtpReply
    func close()
}

enum PtpContainer {
    static func encodeCommand(opcode: UInt16, transactionID: UInt32, parameters: [UInt32]) throws -> Data {
        guard parameters.count <= 5 else {
            throw AppError("Too many PTP parameters")
        }
        let length = UInt32(12 + 4 * parameters.count)
        var data = Data()
        data.reserveCapacity(Int(length))
        appendU32(&data, length)
        appendU16(&data, 1) // PTP_CONTAINER_TYPE_COMMAND
        appendU16(&data, opcode)
        appendU32(&data, transactionID)
        for p in parameters {
            appendU32(&data, p)
        }
        return data
    }

    static func decodeResponse(_ data: Data) throws -> (code: UInt32, parameters: [UInt32]) {
        guard data.count >= 12 && data.count <= 32 else {
            throw AppError("响应容器长度异常 (\(data.count) 字节)。")
        }
        let size = Int(Rules.word(data, 0))
        let type = Rules.u16(data, 4)
        let code = UInt32(Rules.u16(data, 6))
        guard size >= 12, size <= data.count, (size - 12) % 4 == 0, type == 3 else {
            throw AppError("PTP 响应容器格式无效。")
        }
        let paramCount = (size - 12) / 4
        guard paramCount <= 5 else {
            throw AppError("Invalid PTP response parameter count")
        }
        var params: [UInt32] = []
        params.reserveCapacity(paramCount)
        for i in 0 ..< paramCount {
            params.append(Rules.word(data, 12 + i * 4))
        }
        return (code, params)
    }

    static func unwrapDataPayload(_ data: Data, expectedOpcode: UInt16) -> Data {
        if data.count >= 12 {
            let length = Rules.word(data, 0)
            let type = Rules.u16(data, 4)
            let opcode = Rules.u16(data, 6)
            if Int(length) == data.count && type == 2 && opcode == expectedOpcode {
                return data.subdata(in: 12 ..< data.count)
            }
        }
        return data
    }

    private static func appendU16(_ data: inout Data, _ v: UInt16) {
        data.append(UInt8(truncatingIfNeeded: v))
        data.append(UInt8(truncatingIfNeeded: v >> 8))
    }

    private static func appendU32(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8(truncatingIfNeeded: v))
        data.append(UInt8(truncatingIfNeeded: v >> 8))
        data.append(UInt8(truncatingIfNeeded: v >> 16))
        data.append(UInt8(truncatingIfNeeded: v >> 24))
    }
}

final class ImageCapturePtp: PtpDevice {
    static let canonVendorID: Int32 = 0x04A9
    static let powerShotV1ProductID: Int32 = 0x3311
    static let maximumReadBytes = 65536

    private let camera: ICCameraDevice
    private let proxy: CameraDelegateProxy
    private let diagnostic: ((String) -> Void)?
    private let closeLock = NSLock()
    private var transactionID: UInt32 = 0
    private var closed = false
    private var faulted = false

    fileprivate static func isPowerShotV1(_ device: ICDevice) -> Bool {
        device.usbVendorID == canonVendorID && device.usbProductID == powerShotV1ProductID
    }

    private init(
        camera: ICCameraDevice,
        proxy: CameraDelegateProxy,
        diagnostic: ((String) -> Void)?
    ) {
        self.camera = camera
        self.proxy = proxy
        self.diagnostic = diagnostic
    }

    deinit {
        close()
    }

    static func connect(log: RunLog, progress: ((String) -> Void)? = nil) throws -> ImageCapturePtp {
        precondition(!Thread.isMainThread, "ImageCapturePtp.connect must run on a background thread")

        let registry = SharedDeviceRegistry.shared
        let enumDone = DispatchSemaphore(value: 0)
        var enumSignaled = false
        let lock = NSLock()

        func signalEnum() {
            lock.lock()
            let shouldSignal = !enumSignaled
            enumSignaled = true
            lock.unlock()
            if shouldSignal { enumDone.signal() }
        }

        var settleWorkItem: DispatchWorkItem?
        func scheduleSettle(delay: TimeInterval) {
            dispatchPrecondition(condition: .onQueue(.main))
            settleWorkItem?.cancel()
            let item = DispatchWorkItem { signalEnum() }
            settleWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }

        DispatchQueue.main.async {
            registry.onV1Added = { moreComing in
                scheduleSettle(delay: moreComing ? 0.8 : 0.3)
            }
            registry.onEnumerationDone = {
                let all = registry.collectCameras()
                let hasV1 = all.contains(where: { isPowerShotV1($0) })
                log.write("ImageCapture didEnumerateLocalDevices cameras=\(all.count) hasV1=\(hasV1)")
                if hasV1 && settleWorkItem == nil {
                    scheduleSettle(delay: 0.3)
                }
            }
            registry.ensureStarted()
            if registry.collectCameras().contains(where: { isPowerShotV1($0) }) {
                scheduleSettle(delay: 0.3)
            }
        }

        _ = enumDone.wait(timeout: .now() + 3.0)

        let (allCameras, matches): ([ICCameraDevice], [ICCameraDevice]) = onMainSync {
            settleWorkItem?.cancel()
            settleWorkItem = nil
            registry.onEnumerationDone = nil
            registry.onV1Added = nil
            let all = registry.collectCameras()
            return (all, all.filter { isPowerShotV1($0) })
        }

        if matches.count != 1 {
            let summary = allCameras.map {
                "\($0.name ?? "?")(vid=0x\(String($0.usbVendorID, radix: 16)),pid=0x\(String($0.usbProductID, radix: 16)),transport=\($0.transportType ?? "?"))"
            }.joined(separator: "; ")
            log.write("ImageCapture discovery count=\(matches.count) all=[\(summary)]")
            throw AppError(
                matches.isEmpty
                    ? "未找到 PowerShot V1。请选择“照片导入/遥控”，用 USB 数据线直连，退出其他相机软件。"
                    : "检测到多台 V1，请只连接一台。"
            )
        }

        let camera = matches[0]
        log.write("ImageCapture found \(camera.name ?? "Canon") vid=0x\(String(camera.usbVendorID, radix: 16)) pid=0x\(String(camera.usbProductID, radix: 16))")

        let proxy = CameraDelegateProxy()
        let sessionSem = DispatchSemaphore(value: 0)
        var openError: Error?
        let catalogSem = DispatchSemaphore(value: 0)
        var catalogSignaled = false

        func signalCatalog() {
            lock.lock()
            let should = !catalogSignaled
            catalogSignaled = true
            lock.unlock()
            if should { catalogSem.signal() }
        }

        DispatchQueue.main.async {
            proxy.onCatalogReady = { signalCatalog() }
            proxy.onDeviceReady = {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    signalCatalog()
                }
            }
            camera.delegate = proxy
            camera.requestOpenSession(options: [:]) { error in
                openError = error
                sessionSem.signal()
            }
        }

        if sessionSem.wait(timeout: .now() + 20) == .timedOut {
            DispatchQueue.main.async {
                proxy.onCatalogReady = nil
                proxy.onDeviceReady = nil
                camera.delegate = nil
            }
            throw AppError("打开相机会话超时。请断开 USB，关闭照片/图像捕捉等软件后重试。")
        }

        if let openError {
            DispatchQueue.main.async {
                proxy.onCatalogReady = nil
                proxy.onDeviceReady = nil
                camera.delegate = nil
            }
            throw AppError("无法打开相机会话：\(openError.localizedDescription)")
        }

        let alreadyReady = onMainSync {
            proxy.catalogReady || camera.contentCatalogPercentCompleted >= 100
        }
        if !alreadyReady {
            progress?("正在等待相机完成就绪…")
            let waitResult = catalogSem.wait(timeout: .now() + 10)
            log.write(waitResult == .success ? "ImageCapture catalog/device ready" : "ImageCapture catalog wait timed out; continuing")
        }
        onMainSync {
            proxy.onCatalogReady = nil
            proxy.onDeviceReady = nil
        }

        let canPtp = onMainSync {
            camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue)
        }
        if !canPtp {
            log.write("Camera capabilities do not include ICCameraDeviceCanAcceptPTPCommands")
            let ptp = ImageCapturePtp(camera: camera, proxy: proxy, diagnostic: log.write)
            ptp.close()
            throw AppError("相机当前模式不支持 PTP 指令。请选择“照片导入/遥控”。")
        }

        return ImageCapturePtp(camera: camera, proxy: proxy, diagnostic: log.write)
    }

    func execute(
        opcode: UInt16,
        parameters: [UInt32],
        outgoing: Data?,
        read: Bool,
        expectedReadLength: Int?,
        maxReadLength: Int
    ) throws -> PtpReply {
        precondition(!Thread.isMainThread, "ImageCapturePtp.execute must run on a background thread")
        if faulted {
            throw AppError("MTP session faulted; reopen a new connection before further commands.")
        }
        if closed {
            throw AppError("MTP session is closed.")
        }
        if parameters.count > 5 {
            throw AppError("Too many PTP parameters")
        }
        if outgoing != nil && read {
            throw AppError("A data phase has only one direction")
        }
        if maxReadLength < 0 || maxReadLength > Self.maximumReadBytes {
            throw AppError("maxReadLength out of range")
        }
        if let expected = expectedReadLength, (!read || expected < 0 || expected > maxReadLength) {
            throw AppError("expectedReadLength out of range")
        }

        do {
            transactionID &+= 1
            if transactionID == 0 { transactionID = 1 }
            let cmd = try PtpContainer.encodeCommand(
                opcode: opcode,
                transactionID: transactionID,
                parameters: parameters
            )

            let sem = DispatchSemaphore(value: 0)
            var outInData = Data()
            var outRespData = Data()
            var outErr: Error?

            DispatchQueue.main.async { [camera] in
                camera.requestSendPTPCommand(cmd, outData: outgoing) { data, responseData, error in
                    outInData = data
                    outRespData = responseData
                    outErr = error
                    sem.signal()
                }
            }

            if sem.wait(timeout: .now() + 15) == .timedOut {
                throw AppError(String(format: "PTP 0x%04X 超时。", opcode))
            }
            if let outErr {
                throw AppError(String(format: "PTP 0x%04X 通信失败：%@", opcode, outErr.localizedDescription))
            }

            let decoded = try PtpContainer.decodeResponse(outRespData)
            let payload = read ? PtpContainer.unwrapDataPayload(outInData, expectedOpcode: opcode) : Data()

            if read && payload.count > maxReadLength {
                throw AppError("Announced transfer size \(payload.count) exceeds read limit \(maxReadLength)")
            }
            if let expected = expectedReadLength, read && payload.count != expected {
                throw AppError("Unexpected transfer size: expected \(expected), received \(payload.count)")
            }

            return PtpReply(code: decoded.code, parameters: decoded.parameters, data: payload)
        } catch {
            faulted = true
            diagnostic?("MTP_FAILURE opcode=0x\(String(opcode, radix: 16)): \(error.localizedDescription)")
            close()
            throw error
        }
    }

    func close() {
        closeLock.lock()
        if closed {
            closeLock.unlock()
            return
        }
        closed = true
        closeLock.unlock()

        if Thread.isMainThread {
            camera.requestCloseSession(options: [:]) { [camera, proxy] _ in
                camera.delegate = nil
                _ = proxy
            }
            diagnostic?("MTP_CLOSE dispatched on main thread")
            return
        }

        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { [camera, proxy] in
            camera.requestCloseSession(options: [:]) { _ in
                camera.delegate = nil
                _ = proxy
                sem.signal()
            }
        }
        _ = sem.wait(timeout: .now() + 5)
        diagnostic?("MTP_CLOSE completed")
    }

    private static func onMainSync<T>(_ work: () -> T) -> T {
        if Thread.isMainThread { return work() }
        return DispatchQueue.main.sync(execute: work)
    }
}

private final class SharedDeviceRegistry: NSObject, ICDeviceBrowserDelegate {
    static let shared = SharedDeviceRegistry()

    private let browser = ICDeviceBrowser()
    private var cameras: [ICCameraDevice] = []
    private var started = false

    var onEnumerationDone: (() -> Void)?
    var onV1Added: ((Bool) -> Void)?

    func ensureStarted() {
        dispatchPrecondition(condition: .onQueue(.main))
        if started { return }
        started = true
        browser.delegate = self
        let mask = ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue
        browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: mask) ?? .camera
        browser.start()
    }

    func collectCameras() -> [ICCameraDevice] {
        dispatchPrecondition(condition: .onQueue(.main))
        var seen = Set<ObjectIdentifier>()
        var result: [ICCameraDevice] = []
        for cam in cameras {
            if seen.insert(ObjectIdentifier(cam)).inserted { result.append(cam) }
        }
        for dev in browser.devices ?? [] {
            if let cam = dev as? ICCameraDevice, seen.insert(ObjectIdentifier(cam)).inserted {
                result.append(cam)
            }
        }
        return result
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        if let cam = device as? ICCameraDevice {
            if !cameras.contains(where: { $0 === cam }) {
                cameras.append(cam)
            }
            if ImageCapturePtp.isPowerShotV1(cam) {
                onV1Added?(moreComing)
            }
        }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        cameras.removeAll { $0 === device }
    }

    func deviceBrowserDidEnumerateLocalDevices(_ browser: ICDeviceBrowser) {
        onEnumerationDone?()
    }
}

private final class CameraDelegateProxy: NSObject, ICCameraDeviceDelegate {
    var catalogReady = false
    var deviceReady = false
    var onDeviceReady: (() -> Void)?
    var onCatalogReady: (() -> Void)?

    // MARK: ICDeviceDelegate

    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {}

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    func deviceDidBecomeReady(_ device: ICDevice) {
        deviceReady = true
        onDeviceReady?()
    }

    func didRemove(_ device: ICDevice) {}

    // MARK: ICCameraDeviceDelegate

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        catalogReady = true
        onCatalogReady?()
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}
