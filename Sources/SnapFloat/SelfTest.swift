import CoreGraphics
import Foundation

/// 无 GUI 自检：只验证纯逻辑（几何换算、放置算法、热键编码）。
/// 用法：`SnapFloat selftest`，全绿退出码 0。
enum SelfTest {

    private static var failures: [String] = []
    private static var passes = 0

    static func run() -> Int32 {
        failures = []
        passes = 0

        testUnionAndFlip()
        testCropSingleScreen()
        testCropMultiScreen()
        testCropClampOffScreen()
        testDisplaySizeCaps()
        testBottomPlacement()
        testPinnedPlacement()
        testClampKeepsWindowOnScreen()
        testRedock()
        testIntegralFrames()
        testHotKeySpec()

        print("")
        if failures.isEmpty {
            print("✅ selftest: \(passes) 项全部通过")
            return 0
        }
        print("❌ selftest: \(failures.count) 项失败 / \(passes) 项通过")
        for f in failures { print("   - \(f)") }
        return 1
    }

    // MARK: - 断言

    private static func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passes += 1
            print("  ✓ \(name)")
        } else {
            let d = detail()
            failures.append(d.isEmpty ? name : "\(name) — \(d)")
            print("  ✗ \(name)\(d.isEmpty ? "" : " — \(d)")")
        }
    }

    private static func checkRect(_ name: String, _ actual: CGRect, _ expected: CGRect,
                                  tolerance: CGFloat = 0.001) {
        let ok = abs(actual.minX - expected.minX) <= tolerance
            && abs(actual.minY - expected.minY) <= tolerance
            && abs(actual.width - expected.width) <= tolerance
            && abs(actual.height - expected.height) <= tolerance
        check(name, ok, "得到 \(fmt(actual))，期望 \(fmt(expected))")
    }

    private static func fmt(_ r: CGRect) -> String {
        String(format: "(%.1f, %.1f, %.1f×%.1f)", r.origin.x, r.origin.y, r.width, r.height)
    }

    // MARK: - 用例

    /// 外接矩形与坐标翻转（单屏 / 多屏）
    private static func testUnionAndFlip() {
        print("[坐标翻转]")
        let a = Geometry.ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        checkRect("单屏外接矩形", Geometry.union(of: [a]),
                  CGRect(x: 0, y: 0, width: 1440, height: 900))

        let b = Geometry.ScreenInfo(frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), scale: 1)
        let union = Geometry.union(of: [a, b])
        checkRect("双屏外接矩形", union, CGRect(x: -1920, y: 0, width: 3360, height: 1080))

        let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
        let tl = Geometry.toTopLeft(rect, in: union)
        checkRect("AppKit → 左上原点", tl, CGRect(x: 2020, y: 880, width: 200, height: 100))
        checkRect("左上原点 → AppKit（往返一致）", Geometry.fromTopLeft(tl, in: union), rect)
    }

    /// 单屏裁剪：1440×900 @2x，选区 (100,200,300,150)
    private static func testCropSingleScreen() {
        print("[单屏裁剪]")
        let s = Geometry.ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        let sel = CGRect(x: 100, y: 200, width: 300, height: 150)
        check("选区落屏", Geometry.screen(for: sel, screens: [s])?.frame == s.frame)
        checkRect("裁剪像素矩形（y 已翻转、×2 缩放）",
                  Geometry.cropRect(selection: sel, screen: s),
                  CGRect(x: 200, y: 1100, width: 600, height: 300))
    }

    /// 多屏裁剪：左侧副屏 1920×1080 @1x
    private static func testCropMultiScreen() {
        print("[多屏裁剪]")
        let main = Geometry.ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        let left = Geometry.ScreenInfo(frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), scale: 1)
        let sel = CGRect(x: -1800, y: 100, width: 200, height: 100)
        check("选区落到副屏", Geometry.screen(for: sel, screens: [main, left])?.frame == left.frame)
        checkRect("副屏裁剪", Geometry.cropRect(selection: sel, screen: left),
                  CGRect(x: 120, y: 880, width: 200, height: 100))
    }

    /// 选区越界 / 跨屏时夹取，不能算出负尺寸
    private static func testCropClampOffScreen() {
        print("[越界夹取]")
        let s = Geometry.ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        let sel = CGRect(x: 1300, y: 800, width: 400, height: 300)   // 右下角越界
        let crop = Geometry.cropRect(selection: sel, screen: s)
        checkRect("越界部分被夹掉", crop, CGRect(x: 2600, y: 0, width: 280, height: 200))

        let outside = CGRect(x: 5000, y: 5000, width: 10, height: 10)
        check("完全在屏幕外 → 零矩形", Geometry.cropRect(selection: outside, screen: s) == .zero)
        check("完全在屏幕外 → 无落屏", Geometry.screen(for: outside, screens: [s]) == nil)
        check("夹进图像边界", Geometry.clampToImage(crop, imageSize: CGSize(width: 2880, height: 1800)) == crop)
        check("超图像边界 → 零矩形", Geometry.clampToImage(
            CGRect(x: 3000, y: 10, width: 100, height: 100),
            imageSize: CGSize(width: 2880, height: 1800)) == .zero)
    }

    /// 大图等比缩小到屏幕可用区域的 70%
    private static func testDisplaySizeCaps() {
        print("[浮窗尺寸]")
        let visible = CGRect(x: 0, y: 70, width: 1440, height: 810)
        check("小图不放大", Placement.displaySize(imageSize: CGSize(width: 200, height: 100),
                                                 visibleFrame: visible) == CGSize(width: 200, height: 100))
        // 可用区 1440×810 → 允许 1008×567；4000×3000 按高度受限缩放 0.189 → 756×567
        let capped = Placement.displaySize(imageSize: CGSize(width: 4000, height: 3000), visibleFrame: visible)
        check("大图缩到 70% 以内", capped == CGSize(width: 756, height: 567), "得到 \(capped)")
        check("保持宽高比", abs(capped.width / capped.height - 4000.0 / 3000.0) < 0.01)
        check("缩放后不超可用区", capped.height <= visible.height * Placement.maxScreenFraction)
        check("窄图窗口用最小宽度兜底",
              Placement.contentSize(displaySize: CGSize(width: 60, height: 40)).width == Placement.minContentWidth)
    }

    /// 贴底：水平居中 + 距可用区下沿 16pt
    private static func testBottomPlacement() {
        print("[贴底放置]")
        let visible = CGRect(x: 0, y: 70, width: 1440, height: 810)
        let frame = Placement.frame(mode: .bottom,
                                    contentSize: CGSize(width: 400, height: 300),
                                    anchorTopLeft: nil,
                                    visibleFrame: visible)
        checkRect("底部吸附 frame", frame, CGRect(x: 520, y: 86, width: 400, height: 300))
        check("底部模式层级 = normal(0)", PlacementMode.bottom.windowLevel == 0)
        check("置顶模式层级 = floating(3)", PlacementMode.pinned.windowLevel == 3)
    }

    /// 置顶：左上角贴住截图原位
    private static func testPinnedPlacement() {
        print("[置顶放置]")
        let visible = CGRect(x: 0, y: 70, width: 1440, height: 810)
        let frame = Placement.frame(mode: .pinned,
                                    contentSize: CGSize(width: 400, height: 300),
                                    anchorTopLeft: CGPoint(x: 100, y: 800),
                                    visibleFrame: visible)
        checkRect("置顶 frame（左上角对齐选区）", frame, CGRect(x: 100, y: 500, width: 400, height: 300))
    }

    /// 越界时夹回屏幕内
    private static func testClampKeepsWindowOnScreen() {
        print("[越界夹取]")
        let visible = CGRect(x: 0, y: 70, width: 1440, height: 810)
        let frame = Placement.frame(mode: .pinned,
                                    contentSize: CGSize(width: 400, height: 300),
                                    anchorTopLeft: CGPoint(x: 1300, y: 900),
                                    visibleFrame: visible)
        checkRect("右下越界被夹回", frame, CGRect(x: 1040, y: 580, width: 400, height: 300))
        let negative = Placement.frame(mode: .pinned,
                                       contentSize: CGSize(width: 400, height: 300),
                                       anchorTopLeft: CGPoint(x: -50, y: 200),
                                       visibleFrame: visible)
        check("左越界被夹回", negative.minX == 0)
    }

    private static func testRedock() {
        print("[拖回底部]")
        let visible = CGRect(x: 0, y: 70, width: 1440, height: 810)
        let dragged = CGRect(x: 900, y: 700, width: 300, height: 200)
        checkRect("贴底模式拖动后回位", Placement.redock(dragged, visibleFrame: visible),
                  CGRect(x: 570, y: 86, width: 300, height: 200))
    }

    /// 可用区高度为奇数时不能出现半像素 frame（否则 AppKit 会补 1pt 高度）
    private static func testIntegralFrames() {
        print("[整点取整]")
        let oddVisible = CGRect(x: 0, y: 36, width: 1792, height: 1059)   // midY = 565.5
        let frame = Placement.frame(mode: .pinned,
                                    contentSize: CGSize(width: 520, height: 320),
                                    anchorTopLeft: CGPoint(x: 636, y: 725.5),
                                    visibleFrame: oddVisible)
        check("frame 各分量都是整点",
              frame.origin.x == frame.origin.x.rounded()
                && frame.origin.y == frame.origin.y.rounded()
                && frame.width == frame.width.rounded()
                && frame.height == frame.height.rounded(),
              "得到 \(fmt(frame))")
        check("高度不被补 1pt", frame.height == 320, "得到 \(frame.height)")
        let docked = Placement.redock(CGRect(x: 10, y: 10, width: 520, height: 320), visibleFrame: oddVisible)
        check("贴底 frame 也是整点", docked.minX == docked.minX.rounded() && docked.minY == docked.minY.rounded(),
              "得到 \(fmt(docked))")
    }

    /// 热键必须带硬修饰键（历史上把 NSEvent 掩码交给 Carbon 导致「裸字母热键」）
    private static func testHotKeySpec() {
        print("[全局热键]")
        let region = HotKeySpec.regionCapture
        check("默认选区热键 = ⌃⌥S", region.display == "⌃⌥S", "得到 \(region.display)")
        check("默认整屏热键 = ⌃⌥F", HotKeySpec.fullCapture.display == "⌃⌥F")
        check("裸字母被拒绝", HotKeySpec(keyCode: 1, modifiers: 0).validationError != nil)
        check("NSEvent 掩码被纠正",
              HotKeySpec.resolve(keyCode: 1, rawModifiers: 0x0018_0000).modifiers == HotKeySpec.command | HotKeySpec.option)
        check("合法组合通过", HotKeySpec(keyCode: 1, modifiers: HotKeySpec.control | HotKeySpec.option).isValid)
        check("解析 ctrl+option+s", HotKeySpec(spec: "ctrl+option+s")?.display == "⌃⌥S")
    }
}
