import AppKit
import Darwin
import Foundation

private extension NSColor {
    static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    static let bgPage = hex(0xF2F5FA)
    static let bgHeader = hex(0x122A4D)
    static let bgLogo = hex(0x244771)
    static let accentMint = hex(0x79E7CA)
    static let accentMintText = hex(0x113B53)
    static let accentTealBar = hex(0x1FAC99)
    static let trackGray = hex(0xD8E2EF)
    static let primaryBlue = hex(0x2158CE)
    static let activeSegmentBlue = hex(0x245ACB)
    static let hoverSegmentBlue = hex(0xE1E9F7)
    static let segmentBg = hex(0xF0F3F8)
    static let segmentText = hex(0x485B76)
    static let disabledBg = hex(0xDDE4EF)
    static let disabledText = hex(0x74859E)
    static let backupBtnBg = hex(0xE2EBFA)
    static let cardBorder = hex(0xDFE6F0)
    static let dividerLine = hex(0xE4EAF2)
    static let inkPrimary = hex(0x182C46)
    static let inkHint = hex(0x556984)
    static let inkMuted = hex(0x61728C)
    static let headerSub = hex(0xBDD1EF)
    static let warnBg = hex(0xFFF4DE)
    static let warnText = hex(0x794915)
    static let stateTeal = NSColor(srgbRed: 0.0, green: 0.502, blue: 0.502, alpha: 1.0)
    static let stateSlate = NSColor(srgbRed: 0.439, green: 0.502, blue: 0.565, alpha: 1.0)
    static let stateMidnight = NSColor(srgbRed: 0.098, green: 0.098, blue: 0.439, alpha: 1.0)
    static let stateFirebrick = NSColor(srgbRed: 0.698, green: 0.133, blue: 0.133, alpha: 1.0)
}

private final class SolidView: NSView {
    var fillColor: NSColor? { didSet { needsDisplay = true } }
    var borderColor: NSColor? { didSet { needsDisplay = true } }
    var borderWidth: CGFloat = 0 { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
        if let fillColor {
            fillColor.setFill()
            path.fill()
        }
        if let borderColor, borderWidth > 0 {
            let inset = bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2)
            let borderPath = NSBezierPath(
                roundedRect: inset,
                xRadius: max(0, cornerRadius - borderWidth / 2),
                yRadius: max(0, cornerRadius - borderWidth / 2)
            )
            borderPath.lineWidth = borderWidth
            borderColor.setStroke()
            borderPath.stroke()
        }
    }
}

private final class CameraLogoView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let bg = NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12)
        NSColor.bgLogo.setFill()
        bg.fill()

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        let margin: CGFloat = 9
        let scale = (min(bounds.width, bounds.height) - margin * 2) / 32.0
        ctx.translateBy(x: margin, y: bounds.height - margin)
        ctx.scaleBy(x: scale, y: -scale)

        // Camera body path: M2 8 H10 L12 5 H20 L22 8 H30 V26 H2 Z
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 2, y: 8))
        body.addLine(to: CGPoint(x: 10, y: 8))
        body.addLine(to: CGPoint(x: 12, y: 5))
        body.addLine(to: CGPoint(x: 20, y: 5))
        body.addLine(to: CGPoint(x: 22, y: 8))
        body.addLine(to: CGPoint(x: 30, y: 8))
        body.addLine(to: CGPoint(x: 30, y: 26))
        body.addLine(to: CGPoint(x: 2, y: 26))
        body.closeSubpath()
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.addPath(body)
        ctx.fillPath()

        // Outer lens circle: left 8, top 9, size 16x16
        ctx.setFillColor(NSColor.bgLogo.cgColor)
        ctx.fillEllipse(in: CGRect(x: 8, y: 9, width: 16, height: 16))

        // Inner lens ring: left 11, top 12, size 10x10, stroke 2.5
        ctx.setStrokeColor(NSColor.hex(0x67EECE).cgColor)
        ctx.setLineWidth(2.5)
        ctx.strokeEllipse(in: CGRect(x: 11, y: 12, width: 10, height: 10))

        // Viewfinder dot: left 4, top 11, size 2x2
        ctx.setFillColor(NSColor.bgLogo.cgColor)
        ctx.fillEllipse(in: CGRect(x: 4, y: 11, width: 2, height: 2))

        ctx.restoreGState()
    }
}

private final class IndeterminateBar: NSView {
    var isIndeterminate: Bool = false {
        didSet {
            if isIndeterminate {
                startTimer()
            } else {
                stopTimer()
            }
            needsDisplay = true
        }
    }

    private var phase: CGFloat = 0
    private var timer: Timer?

    private func startTimer() {
        guard timer == nil else { return }
        phase = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.phase = (self.phase + 0.025).truncatingRemainder(dividingBy: 1.0)
            self.needsDisplay = true
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.trackGray.setFill()
        bounds.fill()
        guard isIndeterminate else { return }
        let barW = bounds.width * 0.28
        let x = -barW + (bounds.width + barW) * phase
        NSColor.accentTealBar.setFill()
        NSRect(x: x, y: 0, width: barW, height: bounds.height).fill()
    }
}

private final class PillButton: NSButton {
    var normalBg: NSColor = .primaryBlue { didSet { needsDisplay = true } }
    var normalFg: NSColor = .white { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 7 { didSet { needsDisplay = true } }
    var horizontalPadding: CGFloat = 20
    var minHeightValue: CGFloat = 40
    private var hovered = false

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + horizontalPadding * 2, height: max(minHeightValue, base.height))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
    }

    override func resetCursorRects() {
        if isEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let bg = isEnabled ? normalBg : .disabledBg
        let fg = isEnabled ? normalFg : .disabledText
        var alpha: CGFloat = 1.0
        if isEnabled {
            if isHighlighted { alpha = 0.70 }
            else if hovered { alpha = 0.84 }
        }
        let path = NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
        bg.withAlphaComponent(alpha).setFill()
        path.fill()

        let font = self.font ?? NSFont.systemFont(ofSize: 14, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fg.withAlphaComponent(alpha),
        ]
        let size = (title as NSString).size(withAttributes: attrs)
        let point = NSPoint(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2
        )
        (title as NSString).draw(at: point, withAttributes: attrs)
    }
}

private final class SegmentedPillControl: NSView {
    var selection: Choice = .keep { didSet { updateButtons() } }
    var isEnabled: Bool = true { didSet { updateButtons() } }
    var onChange: ((Choice) -> Void)?

    private let keepBtn = SegmentItemButton(title: "不更改", choice: .keep)
    private let enableBtn = SegmentItemButton(title: "启用", choice: .enable)
    private let disableBtn = SegmentItemButton(title: "关闭", choice: .disable)
    private let bgView = SolidView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        bgView.fillColor = .segmentBg
        bgView.cornerRadius = 8
        bgView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgView)

        let stack = NSStackView(views: [keepBtn, enableBtn, disableBtn])
        stack.orientation = .horizontal
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(stack)

        for btn in [keepBtn, enableBtn, disableBtn] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                btn.widthAnchor.constraint(equalToConstant: 72),
                btn.heightAnchor.constraint(equalToConstant: 34),
            ])
            btn.onSelect = { [weak self] choice in
                guard let self, self.isEnabled else { return }
                self.selection = choice
                self.onChange?(choice)
            }
        }

        NSLayoutConstraint.activate([
            bgView.topAnchor.constraint(equalTo: topAnchor),
            bgView.bottomAnchor.constraint(equalTo: bottomAnchor),
            bgView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: bgView.topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bgView.bottomAnchor, constant: -3),
            stack.leadingAnchor.constraint(equalTo: bgView.leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: bgView.trailingAnchor, constant: -3),
        ])
        updateButtons()
    }

    private func updateButtons() {
        keepBtn.isSelectedSegment = (selection == .keep)
        enableBtn.isSelectedSegment = (selection == .enable)
        disableBtn.isSelectedSegment = (selection == .disable)
        for btn in [keepBtn, enableBtn, disableBtn] {
            btn.isEnabled = isEnabled
            btn.needsDisplay = true
        }
    }
}

private final class SegmentItemButton: NSButton {
    let choice: Choice
    var isSelectedSegment = false
    var onSelect: ((Choice) -> Void)?
    private var hovered = false

    init(title: String, choice: Choice) {
        self.choice = choice
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func clicked() {
        onSelect?(choice)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
    }

    override func resetCursorRects() {
        if isEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let alpha: CGFloat = isEnabled ? 1.0 : 0.54
        let bg: NSColor
        let fg: NSColor
        if isSelectedSegment {
            bg = .activeSegmentBlue
            fg = .white
        } else if hovered && isEnabled {
            bg = .hoverSegmentBlue
            fg = .segmentText
        } else {
            bg = .clear
            fg = .segmentText
        }

        if bg != .clear {
            let path = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
            bg.withAlphaComponent(alpha).setFill()
            path.fill()
        }

        let font = NSFont.systemFont(ofSize: 14, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fg.withAlphaComponent(alpha),
        ]
        let size = (title as NSString).size(withAttributes: attrs)
        let point = NSPoint(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2
        )
        (title as NSString).draw(at: point, withAttributes: attrs)
    }
}

final class BootDiskApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let appSupportBase: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return dir.appendingPathComponent("PowerShotV1BootDisk", isDirectory: true)
    }()
    private static let backupsRoot: URL = appSupportBase.appendingPathComponent("Backups", isDirectory: true)
    private static var lockFd: Int32 = -1

    let window: NSWindow
    private var current: Snapshot?
    private var busy = false

    private let scanButton = PillButton()
    private let applyButton = PillButton()
    private let backupsButton = PillButton()
    private let workingBar = IndeterminateBar()

    private let statusLabel = NSTextField(wrappingLabelWithString: "等待读取")
    private let detailLabel = NSTextField(wrappingLabelWithString: "相机设为“照片导入/遥控”，通过 USB 直连电脑，然后点击“读取状态”。")
    private let bodyStateLabel = NSTextField(labelWithString: "未读取")
    private let bodyDetailLabel = NSTextField(wrappingLabelWithString: "允许相机从启动卡加载 AUTOEXEC.BIN")
    private let sdStateLabel = NSTextField(labelWithString: "未读取")
    private let sdDetailLabel = NSTextField(wrappingLabelWithString: "仅修改 BOOTDISK 标记，保留卡上文件")
    private let countLabel = NSTextField(labelWithString: "")

    private let bodyChoices = SegmentedPillControl()
    private let sdChoices = SegmentedPillControl()

    var isApplyEnabled: Bool { applyButton.isEnabled }
    var isSDChoicesEnabled: Bool { sdChoices.isEnabled }

    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        if !acquireInstanceLock() {
            let alert = NSAlert()
            alert.messageText = "V1 BootDisk"
            alert.informativeText = "工具已在运行。"
            alert.runModal()
            return
        }

        let delegate = BootDiskApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    private static func acquireInstanceLock() -> Bool {
        try? FileManager.default.createDirectory(at: appSupportBase, withIntermediateDirectories: true)
        let lockPath = appSupportBase.appendingPathComponent(".lock").path
        let fd = Darwin.open(lockPath, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK, 0o644)
        if fd < 0 {
            if errno == EWOULDBLOCK || errno == EAGAIN {
                return false
            }
            return true
        }
        lockFd = fd
        return true
    }

    override init() {
        let contentRect = NSRect(x: 0, y: 0, width: 736, height: 590)
        window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = "PowerShot V1  ·  BootDisk"
        window.minSize = NSSize(width: 665, height: 485)
        window.center()
        window.delegate = self
        window.backgroundColor = .bgPage

        buildUI()
        refresh()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBar()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        return busy ? .terminateCancel : .terminateNow
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        return !busy
    }

    private func setupMenuBar() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 V1 BootDisk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }

    private func buildUI() {
        let root = SolidView(frame: NSRect(x: 0, y: 0, width: 736, height: 590))
        root.fillColor = .bgPage
        window.contentView = root

        // Top Header
        let header = SolidView()
        header.fillColor = .bgHeader
        header.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(header)

        let logo = CameraLogoView()
        logo.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(logo)

        let titleLabel = NSTextField(labelWithString: "PowerShot V1")
        titleLabel.font = NSFont.systemFont(ofSize: 23, weight: .semibold)
        titleLabel.textColor = .white

        let subLabel = NSTextField(labelWithString: "BOOTDISK 启动标志    /    固件 1.2.0")
        subLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        subLabel.textColor = .headerSub

        let titleStack = NSStackView(views: [titleLabel, subLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(titleStack)

        scanButton.title = "读取状态"
        scanButton.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        scanButton.normalBg = .accentMint
        scanButton.normalFg = .accentMintText
        scanButton.horizontalPadding = 20
        scanButton.minHeightValue = 40
        scanButton.target = self
        scanButton.action = #selector(onScan)
        scanButton.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(scanButton)

        // Progress bar
        workingBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(workingBar)

        // Bottom Bar
        let bottomBar = NSView()
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bottomBar)

        backupsButton.title = "打开备份目录"
        backupsButton.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        backupsButton.normalBg = .backupBtnBg
        backupsButton.normalFg = .primaryBlue
        backupsButton.horizontalPadding = 14
        backupsButton.minHeightValue = 40
        backupsButton.target = self
        backupsButton.action = #selector(onOpenBackups)
        backupsButton.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(backupsButton)

        countLabel.font = NSFont.systemFont(ofSize: 13)
        countLabel.textColor = .inkHint
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(countLabel)

        applyButton.title = "确认更改"
        applyButton.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        applyButton.normalBg = .primaryBlue
        applyButton.normalFg = .white
        applyButton.horizontalPadding = 0
        applyButton.minHeightValue = 40
        applyButton.target = self
        applyButton.action = #selector(onApply)
        applyButton.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(applyButton)

        // Main Content Area
        let contentArea = NSView()
        contentArea.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(contentArea)

        statusLabel.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        statusLabel.textColor = .inkPrimary
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(statusLabel)

        detailLabel.font = NSFont.systemFont(ofSize: 13)
        detailLabel.textColor = .inkHint
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(detailLabel)

        let card = SolidView()
        card.fillColor = .white
        card.borderColor = .cardBorder
        card.borderWidth = 1
        card.cornerRadius = 12
        card.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(card)

        let bodyRow = makeSettingRow(
            title: "机身启动标志",
            stateLabel: bodyStateLabel,
            detailLabel: bodyDetailLabel,
            choices: bodyChoices
        )
        let divider = SolidView()
        divider.fillColor = .dividerLine
        divider.translatesAutoresizingMaskIntoConstraints = false
        let sdRow = makeSettingRow(
            title: "机内 SD 卡",
            stateLabel: sdStateLabel,
            detailLabel: sdDetailLabel,
            choices: sdChoices
        )
        card.addSubview(bodyRow)
        card.addSubview(divider)
        card.addSubview(sdRow)

        bodyChoices.onChange = { [weak self] _ in self?.refresh() }
        sdChoices.onChange = { [weak self] _ in self?.refresh() }

        // Warning banner
        let warnBox = SolidView()
        warnBox.fillColor = .warnBg
        warnBox.cornerRadius = 9
        warnBox.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(warnBox)

        let warnAttr = NSMutableAttributedString(
            string: "写入前请备份照片并充满电。",
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .bold),
                .foregroundColor: NSColor.warnText,
            ]
        )
        warnAttr.append(NSAttributedString(
            string: " 两项设置都会持久保存。操作时请勿关机、拔线或取卡。\n本工具不会安装启动文件。启用前请确认卡根目录已有可信的 AUTOEXEC.BIN。",
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.warnText,
            ]
        ))
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4
        warnAttr.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: warnAttr.length))

        let warnLabel = NSTextField(wrappingLabelWithString: "")
        warnLabel.attributedStringValue = warnAttr
        warnLabel.translatesAutoresizingMaskIntoConstraints = false
        warnBox.addSubview(warnLabel)

        NSLayoutConstraint.activate([
            // Header
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            logo.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 27),
            logo.topAnchor.constraint(equalTo: header.topAnchor, constant: 18),
            logo.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -18),
            logo.widthAnchor.constraint(equalToConstant: 49),
            logo.heightAnchor.constraint(equalToConstant: 49),

            titleStack.leadingAnchor.constraint(equalTo: logo.trailingAnchor, constant: 15),
            titleStack.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            titleStack.trailingAnchor.constraint(lessThanOrEqualTo: scanButton.leadingAnchor, constant: -16),

            scanButton.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -27),
            scanButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            // Progress bar
            workingBar.topAnchor.constraint(equalTo: header.bottomAnchor),
            workingBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            workingBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            workingBar.heightAnchor.constraint(equalToConstant: 3),

            // Bottom bar
            bottomBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bottomBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            backupsButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 25),
            backupsButton.topAnchor.constraint(equalTo: bottomBar.topAnchor, constant: 14),
            backupsButton.bottomAnchor.constraint(equalTo: bottomBar.bottomAnchor, constant: -18),

            applyButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -25),
            applyButton.centerYAnchor.constraint(equalTo: backupsButton.centerYAnchor),
            applyButton.widthAnchor.constraint(equalToConstant: 132),

            countLabel.trailingAnchor.constraint(equalTo: applyButton.leadingAnchor, constant: -15),
            countLabel.centerYAnchor.constraint(equalTo: backupsButton.centerYAnchor),
            countLabel.leadingAnchor.constraint(greaterThanOrEqualTo: backupsButton.trailingAnchor, constant: 10),

            // Content area
            contentArea.topAnchor.constraint(equalTo: workingBar.bottomAnchor, constant: 15),
            contentArea.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 25),
            contentArea.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -25),
            contentArea.bottomAnchor.constraint(lessThanOrEqualTo: bottomBar.topAnchor),

            statusLabel.topAnchor.constraint(equalTo: contentArea.topAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor, constant: 1),
            statusLabel.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),

            detailLabel.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 4),
            detailLabel.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor, constant: 1),
            detailLabel.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
            detailLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),

            card.topAnchor.constraint(equalTo: detailLabel.bottomAnchor, constant: 14),
            card.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),

            bodyRow.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
            bodyRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 17),
            bodyRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -17),
            bodyRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 89),

            divider.topAnchor.constraint(equalTo: bodyRow.bottomAnchor, constant: 4),
            divider.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 17),
            divider.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -17),
            divider.heightAnchor.constraint(equalToConstant: 1),

            sdRow.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 4),
            sdRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 17),
            sdRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -17),
            sdRow.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6),
            sdRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 89),

            warnBox.topAnchor.constraint(equalTo: card.bottomAnchor, constant: 14),
            warnBox.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            warnBox.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
            warnBox.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),

            warnLabel.topAnchor.constraint(equalTo: warnBox.topAnchor, constant: 12),
            warnLabel.bottomAnchor.constraint(equalTo: warnBox.bottomAnchor, constant: -12),
            warnLabel.leadingAnchor.constraint(equalTo: warnBox.leadingAnchor, constant: 16),
            warnLabel.trailingAnchor.constraint(equalTo: warnBox.trailingAnchor, constant: -16),
        ])
    }

    private func makeSettingRow(
        title: String,
        stateLabel: NSTextField,
        detailLabel: NSTextField,
        choices: SegmentedPillControl
    ) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let titleField = NSTextField(labelWithString: title)
        titleField.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        titleField.textColor = .inkPrimary

        stateLabel.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        stateLabel.textColor = .inkMuted

        let topLine = NSStackView(views: [titleField, stateLabel])
        topLine.orientation = .horizontal
        topLine.alignment = .firstBaseline
        topLine.spacing = 14

        detailLabel.font = NSFont.systemFont(ofSize: 13)
        detailLabel.textColor = .inkHint

        let leftStack = NSStackView(views: [topLine, detailLabel])
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 7
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(leftStack)

        choices.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(choices)

        NSLayoutConstraint.activate([
            choices.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            choices.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            leftStack.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            leftStack.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: choices.leadingAnchor, constant: -12),
        ])
        return row
    }

    private func plan() -> String {
        guard let current else { return "" }
        var text = ""
        if let card = current.card, Rules.requested(sdChoices.selection, current: card.enabled) {
            text += "SD 卡    " + (card.enabled ? "启用 → 关闭" : "关闭 → 启用") + "\n"
        }
        if Rules.requested(bodyChoices.selection, current: current.bodyEnabled) {
            text += "机身      " + (current.bodyEnabled ? "启用 → 关闭" : "关闭 → 启用") + "\n"
        }
        return text
    }

    private func refresh() {
        let p = plan()
        scanButton.isEnabled = !busy
        applyButton.isEnabled = !busy && !p.isEmpty
        bodyChoices.isEnabled = !busy && current != nil
        sdChoices.isEnabled = !busy && current != nil && current?.card != nil
        workingBar.isIndeterminate = busy
        if busy || current == nil {
            countLabel.stringValue = ""
        } else if p.isEmpty {
            countLabel.stringValue = "无待写入项"
        } else {
            let lines = p.split(separator: "\n").count
            countLabel.stringValue = "将更改 \(lines) 项"
        }
        scanButton.needsDisplay = true
        applyButton.needsDisplay = true
        window.invalidateCursorRects(for: window.contentView!)
    }

    private func setState(_ label: NSTextField, value: Bool?, fallback: String) {
        if let value {
            label.stringValue = value ? "已启用" : "已关闭"
            label.textColor = value ? .stateTeal : .stateSlate
        } else {
            label.stringValue = fallback
            label.textColor = .stateSlate
        }
    }

    func selectOption(key: String, choice: Choice) {
        if key == "Body" { bodyChoices.selection = choice }
        else if key == "SD" { sdChoices.selection = choice }
        refresh()
    }

    func display(_ result: Snapshot, inspect: Bool, detail: String) {
        current = inspect ? result : nil
        bodyChoices.selection = .keep
        sdChoices.selection = .keep
        setState(bodyStateLabel, value: result.body == nil ? nil : result.bodyEnabled, fallback: "未复查")
        setState(sdStateLabel, value: result.card?.enabled, fallback: inspect ? "不可用" : "未复查")
        if let card = result.card {
            let gb = Double(card.total) * 512.0 / 1_000_000_000.0
            sdDetailLabel.stringValue = String(format: "%@   ·   %.1f GB   ·   目标扇区 %u", card.fileSystem, gb, card.markerLba)
        } else {
            sdDetailLabel.stringValue = result.cardIssue ?? "请重新读取以查看状态。"
        }
        statusLabel.stringValue = inspect ? "已读取 PowerShot V1   ·   1.2.0" : "更改已回读核实"
        statusLabel.textColor = .stateTeal
        detailLabel.stringValue = inspect ? "选择要更改的项目。再次确认后才会写入。" : detail + "。如需继续，请重新读取。"
        refresh()
    }

    @objc private func onOpenBackups() {
        do {
            try FileManager.default.createDirectory(at: Self.backupsRoot, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Self.backupsRoot)
        } catch {
            let alert = NSAlert()
            alert.messageText = "备份目录"
            alert.informativeText = error.localizedDescription
            alert.beginSheetModal(for: window)
        }
    }

    @objc private func onScan() {
        execute(apply: false)
    }

    @objc private func onApply() {
        execute(apply: true)
    }

    private func execute(apply: Bool) {
        if busy { return }
        let before = apply ? current : nil
        let bodyChoice = apply ? bodyChoices.selection : .keep
        let sdChoice = apply ? sdChoices.selection : .keep

        if apply {
            let p = plan()
            if p.isEmpty { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "确认写入 PowerShot V1"
            alert.informativeText =
                "即将持久更改以下标志\n\n" + p +
                "\n电脑将保存写入前的扇区。两项同时更改时先写卡，机身失败后卡的更改会保留。" +
                "\n请确认电量充足、已备份照片，且待启动的卡上有可信的 AUTOEXEC.BIN。" +
                "\n\n写入中断可能导致相机无法启动或卡损坏。确定继续吗？"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "确定继续")
            if alert.runModal() != .alertSecondButtonReturn {
                return
            }
        }

        busy = true
        current = nil
        bodyChoices.selection = .keep
        sdChoices.selection = .keep
        refresh()
        setState(bodyStateLabel, value: nil, fallback: "待核实")
        setState(sdStateLabel, value: nil, fallback: "待核实")
        sdDetailLabel.stringValue = "仅修改 BOOTDISK 标记，保留卡上文件"
        statusLabel.textColor = .stateMidnight
        statusLabel.stringValue = apply ? "正在处理，请勿断开 USB" : "正在读取，请勿断开 USB"
        detailLabel.stringValue = "正在连接相机…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var outcome = "未发出写入指令"
            do {
                let log = try RunLog(root: Self.backupsRoot)
                defer {
                    log.write(outcome)
                    log.close()
                }
                let action = Controller(log: log) { msg in
                    DispatchQueue.main.async {
                        self.detailLabel.stringValue = msg
                    }
                }
                let result: Snapshot
                do {
                    let device = try ImageCapturePtp.connect(log: log) { msg in
                        DispatchQueue.main.async {
                            self.detailLabel.stringValue = msg
                        }
                    }
                    defer { device.close() }
                    result = try action.run(
                        camera: CameraSession(device: device, log: log),
                        before: before,
                        body: bodyChoice,
                        sd: sdChoice
                    )
                    outcome = action.outcome
                } catch {
                    outcome = action.outcome
                    log.write("ERROR: \(error.localizedDescription)")
                    throw error
                }
                let finalOutcome = outcome
                DispatchQueue.main.async {
                    self.display(result, inspect: !apply, detail: finalOutcome)
                    self.busy = false
                    self.refresh()
                }
            } catch {
                let msg = error.localizedDescription
                let finalOutcome = outcome
                DispatchQueue.main.async {
                    self.statusLabel.textColor = .stateFirebrick
                    self.statusLabel.stringValue = apply ? "操作未完成" : "读取未完成"
                    self.detailLabel.stringValue = (apply ? finalOutcome + "。 " : "") + msg
                    self.setState(self.bodyStateLabel, value: nil, fallback: "需重读")
                    self.setState(self.sdStateLabel, value: nil, fallback: "需重读")
                    if apply {
                        let alert = NSAlert()
                        alert.alertStyle = .warning
                        alert.messageText = "操作未完成"
                        alert.informativeText = finalOutcome + "\n\n" + msg +
                            "\n\n请保留备份，先核对状态，勿直接重复写入。"
                        alert.addButton(withTitle: "好")
                        alert.beginSheetModal(for: self.window)
                    }
                    self.busy = false
                    self.refresh()
                }
            }
        }
    }

    func renderSnapshot(to path: String) throws {
        guard let contentView = window.contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let size = contentView.bounds.size
        guard let rep = contentView.bitmapImageRepForCachingDisplay(in: NSRect(origin: .zero, size: size)) else {
            throw AppError("无法创建窗口截图缓冲。")
        }
        contentView.cacheDisplay(in: NSRect(origin: .zero, size: size), to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw AppError("无法编码 PNG 截图。")
        }
        try png.write(to: URL(fileURLWithPath: path))
    }
}
