import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// 一块屏幕的「冻结图」：截图前先整屏抓一张，遮罩里显示的也是它，
/// 这样框选时不会有「遮罩背后的界面还在动」的错位感，也不用二次抓屏。
struct FrozenScreen {
    let screen: NSScreen
    let info: Geometry.ScreenInfo
    let image: CGImage
}

/// 屏幕捕获 + 编码。
enum ScreenCapture {

    // MARK: - 权限（屏幕录制）

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// 触发系统「屏幕录制」授权弹窗（每个 App 身份只弹一次）。
    @discardableResult
    static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    static func openPermissionSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        NSWorkspace.shared.open(url)
    }

    // MARK: - 屏幕信息

    static func info(for screen: NSScreen) -> Geometry.ScreenInfo {
        let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return Geometry.ScreenInfo(frame: screen.frame,
                                   scale: screen.backingScaleFactor,
                                   displayID: displayID.map { CGDirectDisplayID($0.uint32Value) })
    }

    /// 选区所在屏幕的缩放比（Retina=2），用于把像素图换算回视觉尺寸。
    static func scale(for rect: CGRect) -> CGFloat {
        let infos = NSScreen.screens.map { info(for: $0) }
        return Geometry.screen(for: rect, screens: infos)?.scale ?? 1
    }

    /// 鼠标所在屏幕（整屏截图用）。
    static func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }

    // MARK: - 抓屏

    /// 冻结所有屏幕。返回的数组只包含成功抓到的屏幕。
    static func freezeAllScreens() -> [FrozenScreen] {
        var result: [FrozenScreen] = []
        for screen in NSScreen.screens {
            let info = info(for: screen)
            let displayID = info.displayID ?? CGMainDisplayID()
            guard let image = captureDisplay(displayID, ordinal: ordinal(of: displayID)) else {
                Log.write("抓屏失败: display \(displayID) frame=\(info.frame)")
                continue
            }
            result.append(FrozenScreen(screen: screen, info: info, image: image))
        }
        return result
    }

    private static func captureDisplay(_ displayID: CGDirectDisplayID, ordinal: Int) -> CGImage? {
        // 首选 CGDisplayCreateImage（macOS 14 起标记弃用，但仍可用且同步返回）。
        if let image = CGDisplayCreateImage(displayID) { return image }
        // 兜底：调用系统 screencapture。
        return captureDisplayViaCLI(ordinal: ordinal)
    }

    private static func captureDisplayViaCLI(ordinal: Int) -> CGImage? {
        let tmp = NSTemporaryDirectory() + "snapfloat-cap-\(UUID().uuidString).png"
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-D\(max(1, ordinal))", tmp]
        process.standardError = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: tmp) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return image
    }

    /// display 在在线显示列表中的序号（screencapture -D 用，1 起）。
    private static func ordinal(of displayID: CGDirectDisplayID) -> Int {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return 1 }
        for i in 0..<Int(count) where ids[i] == displayID { return i + 1 }
        return 1
    }

    // MARK: - 裁剪

    /// 从冻结图裁出选区（像素坐标）。
    static func crop(_ frozen: FrozenScreen, to pixelRect: CGRect) -> CGImage? {
        let clamped = Geometry.clampToImage(pixelRect,
                                            imageSize: CGSize(width: frozen.image.width,
                                                              height: frozen.image.height))
        guard clamped.width >= 1, clamped.height >= 1 else { return nil }
        return frozen.image.cropping(to: clamped)
    }

    /// 按选区（AppKit 全局坐标）抓图：先冻结，再找落屏，再裁剪。
    static func capture(rect selection: CGRect) -> CGImage? {
        let frozenScreens = freezeAllScreens()
        let infos = frozenScreens.map { $0.info }
        guard let hit = Geometry.screen(for: selection, screens: infos),
              let frozen = frozenScreens.first(where: { $0.info == hit }) else {
            Log.write("选区不在任何屏幕上: \(selection)")
            return nil
        }
        return crop(frozen, to: Geometry.cropRect(selection: selection, screen: hit))
    }

    /// 整屏抓图（鼠标所在屏）。
    static func captureFullScreen() -> CGImage? {
        let point = NSEvent.mouseLocation
        guard let target = screen(containing: point) else { return nil }
        let info = info(for: target)
        let displayID = info.displayID ?? CGMainDisplayID()
        return captureDisplay(displayID, ordinal: ordinal(of: displayID))
    }

    // MARK: - 编码

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// 写入 PNG，返回落盘路径。
    @discardableResult
    static func writePNG(_ image: CGImage, to url: URL) -> URL? {
        guard let data = pngData(image) else { return nil }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url)
            return url
        } catch {
            Log.write("写 PNG 失败: \(error)")
            return nil
        }
    }

    /// 复制到系统剪贴板。
    @discardableResult
    static func copyToPasteboard(_ image: CGImage) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        var wrote = false
        if let png = pngData(image) {
            wrote = pasteboard.setData(png, forType: .png) || wrote
        }
        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        if let tiff = nsImage.tiffRepresentation {
            wrote = pasteboard.setData(tiff, forType: .tiff) || wrote
        }
        Log.write("复制到剪贴板: \(wrote ? "成功" : "失败") \(image.width)×\(image.height)")
        return wrote
    }
}
