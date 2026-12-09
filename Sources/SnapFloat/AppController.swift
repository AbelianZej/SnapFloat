import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// 主控：菜单栏图标 + 全局热键 + 截图编排 + 浮窗注册表 + 控制指令。
final class AppController: NSObject {

    static private(set) var shared: AppController?

    private var statusItem: NSStatusItem!
    private var windows: [FloatWindowController] = []
    private var nextWindowID = 1
    private let overlay = SelectionOverlayController()
    private var server: ControlServer?

    private(set) var hotkeyRegion: HotKeySpec = .regionCapture
    private(set) var hotkeyFull: HotKeySpec = .fullCapture
    private(set) var hotkeyProblems: [String] = []

    /// 默认放置方式（用户最后一次的选择，持久化）。
    var defaultMode: PlacementMode {
        get { PlacementMode(rawValue: UserDefaults.standard.string(forKey: "placementMode") ?? "") ?? .pinned }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "placementMode") }
    }

    // MARK: - 生命周期

    func start() {
        if ControlServer.anotherInstanceIsRunning() {
            Log.write("已有 SnapFloat 实例在运行，本实例直接退出（避免菜单栏出现多个图标）")
            NSApp.terminate(nil)
            return
        }
        AppController.shared = self
        setupStatusItem()
        registerHotKeys()
        startControlServer()
        Log.write("SnapFloat 启动 pid=\(ProcessInfo.processInfo.processIdentifier) "
                  + "屏幕录制权限=\(ScreenCapture.hasPermission ? "已允许" : "未允许") "
                  + "默认放置=\(defaultMode.rawValue)")
    }

    func shutdown() {
        server?.stop()
        windows.forEach { $0.close() }
        HotKeyCenter.shared.unregisterAll()
        Log.write("SnapFloat 退出")
    }

    // MARK: - 菜单栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            if let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "SnapFloat") {
                button.image = image
            } else {
                button.title = "S"
            }
            button.toolTip = "SnapFloat — \(hotkeyRegion.display) 框选截图"
        }
        refreshMenu()
    }

    private func refreshMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        addItem(menu, title: "框选截图  \(hotkeyRegion.display)",
                action: #selector(captureRegionAction), key: "s", mods: [.control, .option])
        addItem(menu, title: "整屏截图  \(hotkeyFull.display)",
                action: #selector(captureFullAction), key: "f", mods: [.control, .option])
        menu.addItem(.separator())

        // 打开中的浮窗
        let windowsItem = NSMenuItem(title: "浮窗（\(windows.count)）", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        if windows.isEmpty {
            let empty = NSMenuItem(title: "暂无浮窗", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            submenu.addItem(empty)
        } else {
            for window in windows {
                let snapshot = window.snapshot()
                let size = snapshot["image"] as? [Int] ?? [0, 0]
                let item = NSMenuItem(title: "浮窗 #\(window.id) · \(window.mode.displayName) · \(size[0])×\(size[1])",
                                      action: #selector(focusWindow(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = window.id
                submenu.addItem(item)
            }
            submenu.addItem(.separator())
            let closeAll = NSMenuItem(title: "全部关闭", action: #selector(closeAllWindows), keyEquivalent: "")
            closeAll.target = self
            submenu.addItem(closeAll)
        }
        windowsItem.submenu = submenu
        menu.addItem(windowsItem)

        // 默认放置方式
        let modeItem = NSMenuItem(title: "新浮窗默认放置", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        for mode in [PlacementMode.pinned, PlacementMode.bottom] {
            let item = NSMenuItem(title: mode.displayName, action: #selector(setDefaultMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = defaultMode == mode ? .on : .off
            modeMenu.addItem(item)
        }
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        menu.addItem(.separator())

        let permissionItem = NSMenuItem(
            title: ScreenCapture.hasPermission ? "屏幕录制权限：已允许" : "屏幕录制权限：未允许（点击授权）",
            action: #selector(permissionAction), keyEquivalent: "")
        permissionItem.target = self
        menu.addItem(permissionItem)

        let logItem = NSMenuItem(title: "打开日志", action: #selector(openLog), keyEquivalent: "")
        logItem.target = self
        menu.addItem(logItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 SnapFloat", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func addItem(_ menu: NSMenu, title: String, action: Selector,
                         key: String, mods: NSEvent.ModifierFlags) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = self
        menu.addItem(item)
    }

    // MARK: - 热键

    private func registerHotKeys() {
        hotkeyProblems = []
        HotKeyCenter.shared.unregisterAll()

        switch HotKeyCenter.shared.register(.regionCapture, action: { [weak self] in self?.captureInteractive() }) {
        case .success(let spec): hotkeyRegion = spec
        case .failure(let error):
            hotkeyProblems.append("框选热键：\(error.description)")
            Log.write("框选热键注册失败: \(error.description)")
        }

        switch HotKeyCenter.shared.register(.fullCapture, action: { [weak self] in self?.captureFullScreen() }) {
        case .success(let spec): hotkeyFull = spec
        case .failure(let error):
            hotkeyProblems.append("整屏热键：\(error.description)")
            Log.write("整屏热键注册失败: \(error.description)")
        }
        refreshMenu()
    }

    // MARK: - 截图

    /// 权限检查；没有就让系统弹一次授权框并提示去设置里勾选。
    private func ensurePermission() -> Bool {
        if ScreenCapture.hasPermission { return true }
        let granted = ScreenCapture.requestPermission()
        if granted { return true }
        Log.write("缺少屏幕录制权限")
        let alert = NSAlert()
        alert.messageText = "需要「屏幕录制」权限"
        alert.informativeText = "在 系统设置 → 隐私与安全性 → 屏幕录制 中勾选 SnapFloat，然后重新启动本应用。"
        alert.addButton(withTitle: "打开设置")
        alert.addButton(withTitle: "稍后")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            ScreenCapture.openPermissionSettings()
        }
        return false
    }

    @objc func captureRegionAction() { captureInteractive() }

    @objc func captureFullAction() { captureFullScreen() }

    /// 框选截图：冻结所有屏幕 → 拖拽选区 → 裁图 → 弹浮窗。
    func captureInteractive() {
        guard ensurePermission() else { return }
        guard !overlay.isActive else { return }
        overlay.begin(onSelect: { [weak self] image, rect, scale in
            guard let self = self else { return }
            self.present(image: image,
                         anchorTopLeft: CGPoint(x: rect.minX, y: rect.maxY),
                         mode: self.defaultMode,
                         pixelScale: scale)
        }, onCancel: {
            Log.write("框选已取消")
        })
    }

    /// 整屏截图（鼠标所在屏）。
    func captureFullScreen() {
        guard ensurePermission() else { return }
        guard let image = ScreenCapture.captureFullScreen() else {
            showCaptureFailure()
            return
        }
        let screen = ScreenCapture.screen(containing: NSEvent.mouseLocation)
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        present(image: image,
                anchorTopLeft: CGPoint(x: visible.midX - 200, y: visible.midY + 200),
                mode: defaultMode,
                pixelScale: screen?.backingScaleFactor ?? 1)
    }

    private func showCaptureFailure() {
        Log.write("截图失败：没有拿到图像")
        let alert = NSAlert()
        alert.messageText = "截图失败"
        alert.informativeText = "没有拿到屏幕图像。请确认已允许「屏幕录制」权限后重启 SnapFloat。"
        alert.addButton(withTitle: "打开设置")
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            ScreenCapture.openPermissionSettings()
        }
    }

    /// 把一张图变成浮窗。
    @discardableResult
    func present(image: CGImage, anchorTopLeft: CGPoint?, mode: PlacementMode,
                 pixelScale: CGFloat = 1) -> FloatWindowController {
        let controller = FloatWindowController(id: nextWindowID,
                                               image: image,
                                               anchorTopLeft: anchorTopLeft,
                                               mode: mode,
                                               pixelScale: pixelScale)
        nextWindowID += 1

        controller.onClose = { [weak self, weak controller] in
            guard let self = self else { return }
            self.windows.removeAll { $0 === controller }
            self.refreshMenu()
        }
        controller.onRequestCopy = { [weak controller] in
            guard let image = controller?.image else { return }
            ScreenCapture.copyToPasteboard(image)
        }
        controller.onRequestSave = { [weak self, weak controller] in
            guard let image = controller?.image else { return }
            self?.saveWithPanel(image)
        }

        windows.append(controller)
        controller.show()
        refreshMenu()
        return controller
    }

    private func saveWithPanel(_ image: CGImage) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.png]
        panel.nameFieldStringValue = Self.defaultFileName()
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            if ScreenCapture.writePNG(image, to: url) != nil {
                Log.write("已保存: \(url.path)")
            }
        }
    }

    static func defaultFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "截图-\(formatter.string(from: Date())).png"
    }

    // MARK: - 菜单动作

    @objc private func focusWindow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? Int,
              let window = windows.first(where: { $0.id == id }) else { return }
        window.setMode(window.mode)
        window.panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func closeAllWindows() {
        windows.forEach { $0.close() }
    }

    @objc private func setDefaultMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = PlacementMode(rawValue: raw) else { return }
        defaultMode = mode
        refreshMenu()
        Log.write("默认放置方式 → \(mode.rawValue)")
    }

    @objc private func permissionAction() {
        if ScreenCapture.hasPermission {
            ScreenCapture.openPermissionSettings()
        } else if !ScreenCapture.requestPermission() {
            ScreenCapture.openPermissionSettings()
        }
        refreshMenu()
    }

    @objc private func openLog() {
        NSWorkspace.shared.open(Log.fileURL)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - 控制通道

    private func startControlServer() {
        let server = ControlServer()
        self.server = server
        let started = server.start { [weak self] args in
            self?.handle(command: args) ?? ControlServer.errorJSON("controller unavailable")
        }
        Log.write("控制 socket \(started ? "已就绪" : "启动失败"): \(server.path)")
    }

    /// 命令行指令唯一入口，一律返回单行 JSON。
    func handle(command args: [String]) -> String {
        guard let verb = args.first?.lowercased() else { return ControlServer.errorJSON("empty command") }

        switch verb {
        case "status":       return statusJSON()
        case "permission":   return ControlServer.json(["ok": true, "granted": ScreenCapture.hasPermission])
        case "request-permission":
            let granted = ScreenCapture.requestPermission()
            return ControlServer.json(["ok": true, "granted": granted, "preflight": ScreenCapture.hasPermission])
        case "capture":      return captureCommand(Array(args.dropFirst()))
        case "demo":         return demoCommand(Array(args.dropFirst()))
        case "mode":         return modeCommand(Array(args.dropFirst()))
        case "copy":         return copyCommand(Array(args.dropFirst()))
        case "save":         return saveCommand(Array(args.dropFirst()))
        case "close":        return closeCommand(Array(args.dropFirst()))
        case "default":      return defaultCommand(Array(args.dropFirst()))
        case "quit":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApp.terminate(nil) }
            return ControlServer.json(["ok": true, "quitting": true])
        default:
            return ControlServer.errorJSON("未知指令 \(verb)")
        }
    }

    private func captureCommand(_ args: [String]) -> String {
        guard let kind = args.first?.lowercased() else { return ControlServer.errorJSON("用法: capture full | capture rect x y w h | capture region") }
        switch kind {
        case "full":
            guard ScreenCapture.hasPermission else { return ControlServer.errorJSON(R.permissionHint) }
            guard let image = ScreenCapture.captureFullScreen() else { return ControlServer.errorJSON("整屏截图失败") }
            let screen = ScreenCapture.screen(containing: NSEvent.mouseLocation)
            let visible = screen?.visibleFrame ?? .zero
            let window = present(image: image,
                                 anchorTopLeft: CGPoint(x: visible.midX - 200, y: visible.midY + 200),
                                 mode: defaultMode,
                                 pixelScale: screen?.backingScaleFactor ?? 1)
            return ControlServer.json(["ok": true, "window": window.snapshot()])
        case "rect":
            guard args.count >= 5,
                  let x = Double(args[1]), let y = Double(args[2]),
                  let w = Double(args[3]), let h = Double(args[4]) else {
                return ControlServer.errorJSON("用法: capture rect x y w h")
            }
            guard ScreenCapture.hasPermission else { return ControlServer.errorJSON(R.permissionHint) }
            let rect = CGRect(x: x, y: y, width: w, height: h)
            guard let image = ScreenCapture.capture(rect: rect) else { return ControlServer.errorJSON("选区截图失败（权限或选区越界）") }
            let window = present(image: image,
                                 anchorTopLeft: CGPoint(x: rect.minX, y: rect.maxY),
                                 mode: defaultMode,
                                 pixelScale: ScreenCapture.scale(for: rect))
            return ControlServer.json(["ok": true, "window": window.snapshot()])
        case "region":
            guard !overlay.isActive else { return ControlServer.errorJSON("已经在框选中") }
            DispatchQueue.main.async { [weak self] in self?.captureInteractive() }
            return ControlServer.json(["ok": true, "started": true])
        default:
            return ControlServer.errorJSON("未知 capture 子命令 \(kind)")
        }
    }

    /// 演示浮窗：用合成图（不依赖屏幕录制权限），便于验证浮窗行为。
    private func demoCommand(_ args: [String]) -> String {
        var mode = defaultMode
        if let raw = args.first?.lowercased() {
            if raw == "pin" || raw == "pinned" { mode = .pinned }
            else if raw == "bottom" || raw == "dock" { mode = .bottom }
        }
        let width = args.count > 1 ? Double(args[1]) ?? 520 : 520
        let height = args.count > 2 ? Double(args[2]) ?? 320 : 320
        guard let image = Self.demoImage(size: CGSize(width: width, height: height)) else {
            return ControlServer.errorJSON("演示图生成失败")
        }
        let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let anchor = CGPoint(x: visible.midX - width / 2, y: visible.midY + height / 2)
        let demoScale = max(1, CGFloat(image.width) / max(1, width))
        let window = present(image: image, anchorTopLeft: anchor, mode: mode, pixelScale: demoScale)
        return ControlServer.json(["ok": true, "window": window.snapshot()])
    }

    private func modeCommand(_ args: [String]) -> String {
        guard args.count >= 2 else { return ControlServer.errorJSON("用法: mode <id|all> pin|bottom") }
        guard let mode = parseMode(args[1]) else { return ControlServer.errorJSON("模式只能是 pin / bottom") }
        let targets = resolveWindows(args[0])
        guard !targets.isEmpty else { return ControlServer.errorJSON("没有匹配的浮窗") }
        targets.forEach { $0.setMode(mode) }
        return ControlServer.json(["ok": true, "changed": targets.map { $0.snapshot() }])
    }

    private func copyCommand(_ args: [String]) -> String {
        let targets = resolveWindows(args.first ?? "all")
        guard !targets.isEmpty else { return ControlServer.errorJSON("没有匹配的浮窗") }
        var results: [[String: Any]] = []
        for window in targets {
            let ok = ScreenCapture.copyToPasteboard(window.image)
            results.append(["id": window.id, "ok": ok, "bytes": (ScreenCapture.pngData(window.image)?.count ?? 0)])
        }
        return ControlServer.json(["ok": results.allSatisfy { $0["ok"] as? Bool == true }, "copied": results])
    }

    private func saveCommand(_ args: [String]) -> String {
        guard !args.isEmpty else { return ControlServer.errorJSON("用法: save <id|all> [path]") }
        let targets = resolveWindows(args[0])
        guard !targets.isEmpty else { return ControlServer.errorJSON("没有匹配的浮窗") }
        var url: URL
        if args.count > 1 {
            let path = (args[1] as NSString).expandingTildeInPath
            url = URL(fileURLWithPath: path)
            if url.hasDirectoryPath { url = url.appendingPathComponent(Self.defaultFileName()) }
        } else {
            url = Self.defaultSaveDirectory().appendingPathComponent(Self.defaultFileName())
        }
        var saved: [[String: Any]] = []
        for (index, window) in targets.enumerated() {
            let target = targets.count > 1
                ? url.deletingLastPathComponent().appendingPathComponent(
                    "\(url.deletingPathExtension().lastPathComponent)-\(index + 1).png")
                : url
            if let written = ScreenCapture.writePNG(window.image, to: target) {
                saved.append(["id": window.id, "path": written.path])
            }
        }
        return ControlServer.json(["ok": !saved.isEmpty, "saved": saved])
    }

    private func closeCommand(_ args: [String]) -> String {
        let targets = resolveWindows(args.first ?? "all")
        guard !targets.isEmpty else { return ControlServer.errorJSON("没有匹配的浮窗") }
        let ids = targets.map { $0.id }
        targets.forEach { $0.close() }
        return ControlServer.json(["ok": true, "closed": ids, "remaining": windows.count])
    }

    private func defaultCommand(_ args: [String]) -> String {
        guard let raw = args.first, let mode = parseMode(raw) else {
            return ControlServer.errorJSON("用法: default pin|bottom")
        }
        defaultMode = mode
        refreshMenu()
        return ControlServer.json(["ok": true, "default_mode": mode.rawValue])
    }

    private func parseMode(_ raw: String) -> PlacementMode? {
        switch raw.lowercased() {
        case "pin", "pinned", "top": return .pinned
        case "bottom", "dock": return .bottom
        default: return nil
        }
    }

    private func resolveWindows(_ token: String) -> [FloatWindowController] {
        if token.lowercased() == "all" { return windows }
        guard let id = Int(token) else { return [] }
        return windows.filter { $0.id == id }
    }

    private func statusJSON() -> String {
        var payload: [String: Any] = [
            "ok": true,
            "running": true,
            "pid": ProcessInfo.processInfo.processIdentifier,
            "permission": ScreenCapture.hasPermission,
            "hotkeys": ["region": hotkeyRegion.display, "full": hotkeyFull.display],
            "hotkey_problems": hotkeyProblems,
            "default_mode": defaultMode.rawValue,
            "overlay_active": overlay.isActive,
            "window_count": windows.count,
            "windows": windows.map { $0.snapshot() },
            "screens": NSScreen.screens.map { ["frame": [$0.frame.origin.x, $0.frame.origin.y, $0.frame.width, $0.frame.height],
                                                "scale": $0.backingScaleFactor] },
            "status_item_frame": statusItem.button?.window.map {
                [$0.frame.origin.x, $0.frame.origin.y, $0.frame.width, $0.frame.height]
            } ?? [],
            "log": Log.fileURL.path,
            "socket": server?.path ?? ""
        ]
        payload["version"] = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        return ControlServer.json(payload)
    }

    private static func defaultSaveDirectory() -> URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        return desktop ?? URL(fileURLWithPath: NSHomeDirectory())
    }

    // MARK: - 演示图

    static func demoImage(size: CGSize) -> CGImage? {
        let image = NSImage(size: size, flipped: false) { rect in
            let gradient = NSGradient(colors: [NSColor(calibratedRed: 0.22, green: 0.16, blue: 0.58, alpha: 1),
                                               NSColor(calibratedRed: 0.04, green: 0.54, blue: 0.62, alpha: 1)])
            gradient?.draw(in: rect, angle: -55)

            NSColor.white.withAlphaComponent(0.09).setStroke()
            let grid = NSBezierPath()
            stride(from: 0.0, to: rect.width, by: 40).forEach { x in
                grid.move(to: CGPoint(x: x, y: 0)); grid.line(to: CGPoint(x: x, y: rect.height))
            }
            stride(from: 0.0, to: rect.height, by: 40).forEach { y in
                grid.move(to: CGPoint(x: 0, y: y)); grid.line(to: CGPoint(x: rect.width, y: y))
            }
            grid.lineWidth = 1
            grid.stroke()

            let title: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 30, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            ("浮窗预览" as NSString).draw(at: CGPoint(x: 36, y: rect.height / 2 + 26), withAttributes: title)

            let subtitle: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.85)
            ]
            ("可置顶 · 可贴屏幕底部 · 悬停显示控制条" as NSString)
                .draw(at: CGPoint(x: 38, y: rect.height / 2 - 14), withAttributes: subtitle)
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

/// 错误文案集中放，便于 CLI 侧一眼看懂。
enum R {
    static let permissionHint = "缺少屏幕录制权限：请先在 系统设置 → 隐私与安全性 → 屏幕录制 勾选 SnapFloat 并重启"
}
