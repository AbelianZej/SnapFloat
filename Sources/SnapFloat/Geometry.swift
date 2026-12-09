import CoreGraphics
import Foundation

/// 纯几何换算：不依赖 AppKit 窗口，`SnapFloat selftest` 可在无 GUI 下验证。
///
/// 坐标系说明（这是截图工具最容易错的地方）：
/// - **AppKit 全局坐标**：原点在「主屏左下角」，y 向上，单位是 point。
/// - **CGImage 像素坐标**：原点在「图像左上角」，y 向下，单位是 pixel。
/// - **屏幕冻结图**：每块屏幕一张，尺寸 = 该屏幕 frame × backingScaleFactor。
///
/// 三者之间的换算只在这里实现一次，其余代码不得自己算。
enum Geometry {

    /// 一块屏幕的最小描述（可由 NSScreen 转换，也可在测试里直接构造）。
    struct ScreenInfo: Equatable {
        /// AppKit 全局坐标中的屏幕 frame。
        var frame: CGRect
        /// 屏幕的 backingScaleFactor（Retina 为 2）。
        var scale: CGFloat
        /// CGDirectDisplayID；测试里可以没有。
        var displayID: CGDirectDisplayID?

        init(frame: CGRect, scale: CGFloat, displayID: CGDirectDisplayID? = nil) {
            self.frame = frame
            self.scale = scale
            self.displayID = displayID
        }
    }

    // MARK: - 屏幕集合

    /// 所有屏幕的外接矩形（AppKit 全局坐标）。
    static func union(of screens: [ScreenInfo]) -> CGRect {
        screens.reduce(CGRect.null) { $0.union($1.frame) }
    }

    // MARK: - 坐标翻转（AppKit 左下原点 <-> 左上前原点）

    /// AppKit 全局坐标 → 以「外接矩形左上角」为原点的左上原点坐标。
    static func toTopLeft(_ rect: CGRect, in unionRect: CGRect) -> CGRect {
        CGRect(x: rect.minX - unionRect.minX,
               y: unionRect.maxY - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    /// 左上原点坐标 → AppKit 全局坐标（`toTopLeft` 的逆运算）。
    static func fromTopLeft(_ rect: CGRect, in unionRect: CGRect) -> CGRect {
        CGRect(x: rect.minX + unionRect.minX,
               y: unionRect.maxY - (rect.minY + rect.height),
               width: rect.width,
               height: rect.height)
    }

    // MARK: - 选区落屏

    /// 选区落在哪块屏幕上：取「交集面积最大」的那块（跨屏拖拽时也能给出确定答案）。
    static func screen(for selection: CGRect, screens: [ScreenInfo]) -> ScreenInfo? {
        var best: (ScreenInfo, CGFloat)?
        for screen in screens {
            let inter = selection.intersection(screen.frame)
            guard !inter.isNull, inter.width > 0, inter.height > 0 else { continue }
            let area = inter.width * inter.height
            if best == nil || area > best!.1 { best = (screen, area) }
        }
        return best?.0
    }

    /// 选区在该屏冻结图上的**像素**裁剪矩形（左上原点）。
    ///
    /// 先夹到屏幕内，再做 y 翻转，最后乘 backingScaleFactor 并取整，
    /// 保证不会出现半像素导致 `cropping(to:)` 失败。
    static func cropRect(selection: CGRect, screen: ScreenInfo) -> CGRect {
        let clamped = selection.intersection(screen.frame)
        guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return .zero }

        // 屏幕内局部坐标（左下原点）
        let localX = clamped.minX - screen.frame.minX
        let localY = screen.frame.maxY - clamped.maxY   // 翻成左上原点

        let scale = screen.scale <= 0 ? 1 : screen.scale
        let raw = CGRect(x: localX * scale,
                         y: localY * scale,
                         width: clamped.width * scale,
                         height: clamped.height * scale)
        return raw.integral   // 向外取整到整像素
    }

    /// 把像素矩形夹进图像边界内（`cropping` 越界会返回 nil）。
    static func clampToImage(_ pixelRect: CGRect, imageSize: CGSize) -> CGRect {
        let bounds = CGRect(origin: .zero, size: imageSize)
        let r = pixelRect.intersection(bounds)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return .zero }
        return r.integral
    }
}
