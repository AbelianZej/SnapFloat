import AppKit

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

/// 一个浮窗 = 一张截到的图 + 一条悬浮控制条。
/// 放置方式可在「置顶（永远压在最上层）」与「贴屏幕底部」之间随时切换。
final class FloatWindowController: NSObject {

    let id: Int
    private(set) var image: CGImage
    private(set) var mode: PlacementMode
    private(set) var panel: FloatPanel
    private var content: FloatContentView
    private var bar: ControlBar
    private var imageDisplaySize: CGSize
    /// 图像像素 → 视觉 point 的缩放比（Retina 截图为 2）。
    private let pixelScale: CGFloat

    var onClose: (() -> Void)?
    var onRequestCopy: (() -> Void)?
    var onRequestSave: (() -> Void)?

    init(id: Int, image: CGImage, anchorTopLeft: CGPoint?, mode: PlacementMode, pixelScale: CGFloat) {
        self.id = id
        self.image = image
        self.mode = mode
        self.pixelScale = pixelScale > 0 ? pixelScale : 1

        let target = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let visible = target?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        // 像素 → 视觉尺寸：Retina 屏裁出来的 2x 图要减半，浮窗才和选中的区域一样大
        let scale = pixelScale > 0 ? pixelScale : 1
        let natural = CGSize(width: CGFloat(image.width) / scale,
                             height: CGFloat(image.height) / scale)
        imageDisplaySize = Placement.displaySize(imageSize: natural, visibleFrame: visible)
        let contentSize = Placement.contentSize(displaySize: imageDisplaySize)
        let frame = Placement.frame(mode: mode,
                                    contentSize: contentSize,
                                    anchorTopLeft: anchorTopLeft,
                                    visibleFrame: visible)

        panel = FloatPanel(contentRect: frame,
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered,
                           defer: false)
        content = FloatContentView(frame: CGRect(origin: .zero, size: contentSize))
        bar = ControlBar(frame: CGRect(x: 0, y: 0, width: contentSize.width, height: 28))

        super.init()

        content.image = image
        content.imageDisplaySize = imageDisplaySize
        content.owner = self
        Log.write("面板创建 #\(id) mode=\(mode.rawValue) contentSize=\(contentSize) 计算frame=\(frame) 实际panel=\(panel.frame)")
        panel.contentView = content
        panel.level = NSWindow.Level(rawValue: mode.windowLevel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = (mode == .pinned)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.animationBehavior = .utilityWindow
        panel.onEscape = { [weak self] in self?.close() }
        panel.onCopy = { [weak self] in self?.onRequestCopy?() }
        panel.onSave = { [weak self] in self?.onRequestSave?() }
        panel.onToggleMode = { [weak self] in self?.toggleMode() }
        panel.onClose = { [weak self] in self?.close() }

        bar.onPin = { [weak self] in self?.setMode(.pinned) }
        bar.onDock = { [weak self] in self?.setMode(.bottom) }
        bar.onCopy = { [weak self] in self?.onRequestCopy?() }
        bar.onSave = { [weak self] in self?.onRequestSave?() }
        bar.onClose = { [weak self] in self?.close() }
        bar.setMode(mode)
        content.addSubview(bar)
        layoutBar()
    }

    // MARK: - 显示

    func show() {
        panel.orderFrontRegardless()
        bar.flash()   // 先亮 2.5s 提示有控制条，之后自动淡出
        Log.write("浮窗创建 #\(id) mode=\(mode.rawValue) level=\(panel.level.rawValue) frame=\(fmt(panel.frame)) 图=\(image.width)x\(image.height)")
    }

    func close() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        Log.write("浮窗关闭 #\(id)")
        onClose?()
    }

    // MARK: - 放置方式

    func setMode(_ newMode: PlacementMode, animated: Bool = true) {
        let changed = newMode != mode
        mode = newMode
        panel.level = NSWindow.Level(rawValue: newMode.windowLevel)
        panel.isFloatingPanel = (newMode == .pinned)
        bar.setMode(newMode)

        if newMode == .bottom {
            guard let screen = screenForWindow() else { return }
            let docked = Placement.redock(panel.frame, visibleFrame: screen.visibleFrame)
            panel.setFrame(docked, display: true, animate: animated)
        } else if changed {
            // 回到置顶：位置不变，只抬高层级
            panel.orderFrontRegardless()
        }
        Log.write("浮窗 #\(id) 切换放置方式 → \(newMode.rawValue) level=\(panel.level.rawValue) frame=\(fmt(panel.frame))")
    }

    func toggleMode() { setMode(mode == .pinned ? .bottom : .pinned) }

    /// 拖拽结束：贴底模式下自动回到屏幕下沿。
    func dragDidEnd() {
        guard mode == .bottom else { return }
        setMode(.bottom)
    }

    private func screenForWindow() -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(panel.frame.center) } ?? NSScreen.main
    }

    // MARK: - 尺寸

    private func layoutBar() {
        let width = content.bounds.width
        let barHeight: CGFloat = 28
        bar.frame = CGRect(x: 6, y: content.bounds.height - barHeight - 6,
                           width: max(120, width - 12), height: barHeight)
    }

    // MARK: - 调试快照（CLI status 用）

    func snapshot() -> [String: Any] {
        [
            "id": id,
            "mode": mode.rawValue,
            "mode_name": mode.displayName,
            "level": Int(panel.level.rawValue),
            "visible": panel.isVisible,
            "key": panel.isKeyWindow,
            "frame": [panel.frame.origin.x, panel.frame.origin.y, panel.frame.width, panel.frame.height],
            "display_size": [imageDisplaySize.width, imageDisplaySize.height],
            "pixel_scale": pixelScale,
            "content_bounds": [panel.contentView?.bounds.width ?? 0,
                               panel.contentView?.bounds.height ?? 0],
            "screen_visible": [NSScreen.screens.first { $0.frame.contains(panel.frame.center) }?.visibleFrame.origin.x ?? 0,
                               NSScreen.screens.first { $0.frame.contains(panel.frame.center) }?.visibleFrame.origin.y ?? 0,
                               NSScreen.screens.first { $0.frame.contains(panel.frame.center) }?.visibleFrame.width ?? 0,
                               NSScreen.screens.first { $0.frame.contains(panel.frame.center) }?.visibleFrame.height ?? 0],
            "image": [image.width, image.height]
        ]
    }

    private func fmt(_ r: CGRect) -> String {
        String(format: "(%.0f,%.0f) %.0f×%.0f", r.origin.x, r.origin.y, r.width, r.height)
    }
}

// MARK: - 窗口

final class FloatPanel: NSPanel {

    var onEscape: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    var onToggleMode: (() -> Void)?
    var onClose: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } else { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": onCopy?(); return true
        case "s": onSave?(); return true
        case "p": onToggleMode?(); return true
        case "w": onClose?(); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }
}

// MARK: - 图像视图

final class FloatContentView: NSView {

    weak var owner: FloatWindowController?
    var image: CGImage?
    var imageDisplaySize: CGSize = .zero

    private var dragStartMouse: NSPoint = .zero
    private var dragStartOrigin: NSPoint = .zero
    private var isDragging = false

    override var acceptsFirstResponder: Bool { true }

    private var imageRect: CGRect {
        let size = imageDisplaySize
        return CGRect(x: (bounds.width - size.width) / 2,
                      y: (bounds.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = image else { return }
        let rect = imageRect
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSImage(cgImage: cg, size: imageDisplaySize).draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.22).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    // MARK: 拖拽

    override func mouseDown(with event: NSEvent) {
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window?.frame.origin ?? .zero
        isDragging = false
        window?.makeKey()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window = window else { return }
        let point = NSEvent.mouseLocation
        let dx = point.x - dragStartMouse.x
        let dy = point.y - dragStartMouse.y
        if abs(dx) + abs(dy) > 2 { isDragging = true }
        window.setFrameOrigin(NSPoint(x: dragStartOrigin.x + dx, y: dragStartOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            isDragging = false
            owner?.dragDidEnd()
        } else if event.clickCount == 2 {
            owner?.onRequestCopy?()
        }
    }

    // MARK: 悬停显示控制条

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        subviews.compactMap { $0 as? ControlBar }.forEach { $0.show() }
    }

    override func mouseExited(with event: NSEvent) {
        subviews.compactMap { $0 as? ControlBar }.forEach { $0.hideSoftly() }
    }

    // MARK: 右键菜单

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        let copy = NSMenuItem(title: "复制图片  ⌘C", action: #selector(menuCopy), keyEquivalent: "")
        copy.target = self
        menu.addItem(copy)
        let save = NSMenuItem(title: "保存为 PNG…  ⌘S", action: #selector(menuSave), keyEquivalent: "")
        save.target = self
        menu.addItem(save)
        menu.addItem(.separator())
        let pin = NSMenuItem(title: "置顶", action: #selector(menuPin), keyEquivalent: "")
        pin.target = self
        pin.state = owner?.mode == .pinned ? .on : .off
        menu.addItem(pin)
        let dock = NSMenuItem(title: "贴到屏幕底部", action: #selector(menuDock), keyEquivalent: "")
        dock.target = self
        dock.state = owner?.mode == .bottom ? .on : .off
        menu.addItem(dock)
        menu.addItem(.separator())
        let close = NSMenuItem(title: "关闭浮窗  ⎋", action: #selector(menuClose), keyEquivalent: "")
        close.target = self
        menu.addItem(close)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func menuCopy() { owner?.onRequestCopy?() }
    @objc private func menuSave() { owner?.onRequestSave?() }
    @objc private func menuPin() { owner?.setMode(.pinned) }
    @objc private func menuDock() { owner?.setMode(.bottom) }
    @objc private func menuClose() { owner?.close() }
}

// MARK: - 控制条

final class ControlBar: NSView {

    var onPin: (() -> Void)?
    var onDock: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    var onClose: (() -> Void)?

    private var pinButton: NSButton!
    private var dockButton: NSButton!
    private var modeLabel: NSTextField!
    private var buttons: [NSButton] = []
    private var fadeTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor

        pinButton = makeButton("pin.fill", action: #selector(didPin), tip: "置顶显示")
        dockButton = makeButton("arrow.down.to.line", action: #selector(didDock), tip: "贴到屏幕底部")
        let copyButton = makeButton("doc.on.doc", action: #selector(didCopy), tip: "复制到剪贴板 ⌘C")
        let saveButton = makeButton("square.and.arrow.down", action: #selector(didSave), tip: "保存 PNG ⌘S")
        let closeButton = makeButton("xmark", action: #selector(didClose), tip: "关闭 ⎋")

        modeLabel = NSTextField(labelWithString: "置顶")
        modeLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        modeLabel.textColor = NSColor.white.withAlphaComponent(0.9)
        modeLabel.alignment = .right

        buttons = [pinButton!, dockButton!, copyButton, saveButton, closeButton]
        buttons.forEach(addSubview)
        addSubview(modeLabel)
        alphaValue = 0.18
    }

    required init?(coder: NSCoder) { fatalError("不支持 nib") }

    private func makeButton(_ symbol: String, action: Selector, tip: String) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        let button = NSButton(image: image ?? NSImage(), target: self, action: action)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .white
        button.toolTip = tip
        button.setButtonType(.momentaryChange)
        return button
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 6
        let side: CGFloat = 22
        let y = (bounds.height - side) / 2
        for button in buttons {
            button.frame = CGRect(x: x, y: y, width: side, height: side)
            x += side + 4
        }
        let labelWidth = min(60, max(28, bounds.width - x - 4))
        modeLabel.frame = CGRect(x: bounds.width - labelWidth - 6,
                                 y: (bounds.height - 14) / 2,
                                 width: labelWidth, height: 14)
    }

    func setMode(_ mode: PlacementMode) {
        let accent = NSColor.controlAccentColor
        pinButton.contentTintColor = mode == .pinned ? accent : .white
        dockButton.contentTintColor = mode == .bottom ? accent : .white
        modeLabel.stringValue = mode.displayName
        needsLayout = true
    }

    func show() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            animator().alphaValue = 1
        }
    }

    func hideSoftly() {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            animator().alphaValue = 0.18
        }
    }

    /// 新浮窗出现时亮 2.5 秒，告诉用户这里有按钮。
    func flash() {
        show()
        fadeTimer?.invalidate()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            self?.hideSoftly()
        }
    }

    @objc private func didPin() { onPin?() }
    @objc private func didDock() { onDock?() }
    @objc private func didCopy() { onCopy?() }
    @objc private func didSave() { onSave?() }
    @objc private func didClose() { onClose?() }
}
