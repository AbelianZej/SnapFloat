import AppKit

/// 覆盖全屏的框选遮罩：显示冻结的截图，拖拽框选，Esc / 单击 取消。
final class SelectionOverlayController {

    private var frozen: [FrozenScreen] = []
    private var windows: [NSWindow] = []
    private var views: [SelectionView] = []
    private var monitor: Any?
    private var isFinished = false

    private var onSelect: ((CGImage, CGRect, CGFloat) -> Void)?
    private var onCancel: (() -> Void)?

    var isActive: Bool { !windows.isEmpty }

    /// 开始框选。
    /// `onSelect` 回调「裁好的图 + AppKit 全局坐标 + 该屏缩放比」——图是从进入框选时冻结的
    /// 那一屏里裁的，所以不会有「遮罩自己也被拍进去」的问题；缩放比用于把像素换算回视觉尺寸。
    func begin(onSelect: @escaping (CGImage, CGRect, CGFloat) -> Void, onCancel: @escaping () -> Void) {
        guard windows.isEmpty else { return }
        self.onSelect = onSelect
        self.onCancel = onCancel
        isFinished = false

        frozen = ScreenCapture.freezeAllScreens()
        guard !frozen.isEmpty else {
            Log.write("框选取消：没有抓到任何屏幕（多半是缺少屏幕录制权限）")
            finish()
            onCancel()
            return
        }

        for item in frozen {
            let window = OverlayWindow(contentRect: item.screen.frame,
                                       styleMask: .borderless,
                                       backing: .buffered,
                                       defer: false)
            window.setFrame(item.screen.frame, display: false)
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = false
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

            let view = SelectionView(frame: CGRect(origin: .zero, size: item.screen.frame.size))
            view.frozenImage = item.image
            view.screenFrame = item.screen.frame
            view.onComplete = { [weak self] rect in
                guard let self = self, !self.isFinished else { return }
                self.isFinished = true
                let cropped = self.cropImage(for: rect)
                let scale = self.scale(for: rect)
                let callback = self.onSelect
                let cancel = self.onCancel
                self.finish()
                if let image = cropped {
                    callback?(image, rect, scale)
                } else {
                    Log.write("框选后裁剪失败：选区 \(rect)")
                    cancel?()
                }
            }
            view.onCancel = { [weak self] in self?.cancel() }

            window.contentView = view
            views.append(view)
            windows.append(window)
            window.orderFrontRegardless()
        }

        // 键盘事件不看谁是 key window，统一用本地监听兜住 Esc。
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {   // Esc
                self?.cancel()
                return nil
            }
            return event
        }

        NSApp.activate(ignoringOtherApps: true)
        let mouse = NSEvent.mouseLocation
        let keyWindow = windows.first { $0.frame.contains(mouse) } ?? windows.first
        keyWindow?.makeKey()

        Log.write("进入框选模式，屏幕数 \(windows.count)，冻结图 \(frozen.map { "\($0.image.width)x\($0.image.height)" })")
    }

    func cancel() {
        guard !isFinished else { return }
        isFinished = true
        let callback = onCancel
        finish()
        callback?()
    }

    /// 选区所在屏幕的 backingScaleFactor（Retina=2）。
    private func scale(for rect: CGRect) -> CGFloat {
        let infos = frozen.map { $0.info }
        return Geometry.screen(for: rect, screens: infos)?.scale ?? 1
    }

    /// 从进入框选时冻结的屏幕图里裁出选区。
    private func cropImage(for rect: CGRect) -> CGImage? {
        let infos = frozen.map { $0.info }
        guard let hit = Geometry.screen(for: rect, screens: infos),
              let frozenScreen = frozen.first(where: { $0.info == hit }) else { return nil }
        return ScreenCapture.crop(frozenScreen, to: Geometry.cropRect(selection: rect, screen: hit))
    }

    private func finish() {
        if let monitor = monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        for window in windows {
            window.orderOut(nil)
            window.contentView = nil
        }
        windows.removeAll()
        views.removeAll()
        frozen.removeAll()
        NSCursor.arrow.set()
        Log.write("退出框选模式")
    }
}

/// 覆盖窗口：无边框但可以成为 key，才能收 Esc。
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 遮罩视图：冻结图 + 变暗 + 选区镂空 + 尺寸标签 + 十字线。
final class SelectionView: NSView {

    var frozenImage: CGImage?
    var screenFrame: CGRect = .zero
    var onComplete: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?
    private var colorCache: NSImage?

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }

    private var selectionRect: CGRect? {
        guard let start = startPoint, let current = currentPoint else { return nil }
        return CGRect(x: min(start.x, current.x),
                      y: min(start.y, current.y),
                      width: abs(current.x - start.x),
                      height: abs(current.y - start.y))
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1) 冻结图铺满（看起来就是「屏幕定住了」）
        if let image = cachedImage() {
            image.draw(in: bounds)
        } else {
            NSColor.black.setFill()
            bounds.fill()
        }

        // 2) 变暗，并把选区镂空
        ctx.saveGState()
        let path = CGMutablePath()
        path.addRect(bounds)
        if let sel = selectionRect, sel.width > 0, sel.height > 0 {
            path.addRect(sel)
        }
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.drawPath(using: .eoFill)
        ctx.restoreGState()

        // 3) 选区边框
        if let sel = selectionRect, sel.width > 0, sel.height > 0 {
            let border = NSBezierPath(rect: sel)
            border.lineWidth = 1.5
            NSColor.controlAccentColor.setStroke()
            border.stroke()

            // 四角把手
            NSColor.white.setFill()
            for corner in [CGPoint(x: sel.minX, y: sel.minY), CGPoint(x: sel.maxX, y: sel.minY),
                           CGPoint(x: sel.minX, y: sel.maxY), CGPoint(x: sel.maxX, y: sel.maxY)] {
                let dot = CGRect(x: corner.x - 3, y: corner.y - 3, width: 6, height: 6)
                ctx.fillEllipse(in: dot)
            }

            drawSizeLabel(for: sel)
        } else {
            drawHint()
            if let point = currentPoint { drawCrosshair(at: point) }
        }
    }

    private func cachedImage() -> NSImage? {
        if let cached = colorCache { return cached }
        guard let cg = frozenImage else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: bounds.width, height: bounds.height))
        colorCache = image
        return image
    }

    private func drawSizeLabel(for rect: CGRect) {
        let text = "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var origin = CGPoint(x: rect.minX, y: rect.maxY + 6)
        if origin.y + size.height + 8 > bounds.maxY { origin.y = rect.maxY - size.height - 8 }
        if origin.y < 0 { origin.y = rect.minY + 8 }
        let box = CGRect(x: origin.x, y: origin.y, width: size.width + 12, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 6, y: box.minY + 3), withAttributes: attrs)
    }

    private func drawHint() {
        let text = "拖动框选截图区域   ·   Esc 取消"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let box = CGRect(x: bounds.midX - size.width / 2 - 14,
                         y: bounds.maxY - size.height - 34,
                         width: size.width + 28,
                         height: size.height + 14)
        NSColor.black.withAlphaComponent(0.65).setFill()
        NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 14, y: box.minY + 7), withAttributes: attrs)
    }

    private func drawCrosshair(at point: CGPoint) {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: 0, y: point.y))
        path.line(to: CGPoint(x: bounds.maxX, y: point.y))
        path.move(to: CGPoint(x: point.x, y: 0))
        path.line(to: CGPoint(x: point.x, y: bounds.maxY))
        path.lineWidth = 0.5
        NSColor.white.withAlphaComponent(0.45).setStroke()
        path.stroke()
    }

    // MARK: - 鼠标 / 键盘

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        currentPoint = startPoint
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        guard let rect = selectionRect, rect.width >= 4, rect.height >= 4, let window = window else {
            Log.write("选区过小（<4pt），按取消处理")
            onCancel?()
            return
        }
        let inWindow = convert(rect, to: nil)
        let global = window.convertToScreen(inWindow)
        Log.write("框选完成: \(Int(global.width))×\(Int(global.height)) @ (\(Int(global.minX)), \(Int(global.minY)))")
        onComplete?(global)
    }

    override func mouseMoved(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) { onCancel?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
}
