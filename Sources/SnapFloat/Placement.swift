import CoreGraphics
import Foundation

/// 浮窗的两种放置方式 —— 用户可随时切换。
enum PlacementMode: String {
    /// 置顶：窗口层级 `.floating`，永远压在其他窗口之上，可自由拖动。
    case pinned = "pin"
    /// 贴底：窗口层级 `.normal`，水平居中并吸附到屏幕（可用区域）最下沿，松手后自动回位。
    case bottom = "bottom"

    var displayName: String {
        switch self {
        case .pinned: return "置顶"
        case .bottom: return "屏幕底部"
        }
    }

    var symbolName: String {
        switch self {
        case .pinned: return "pin.fill"
        case .bottom: return "arrow.down.to.line"
        }
    }

    var windowLevel: Int {
        switch self {
        case .pinned: return Int(CGWindowLevelForKey(.floatingWindow))
        case .bottom: return Int(CGWindowLevelForKey(.normalWindow))
        }
    }
}

/// 浮窗尺寸与位置计算（纯函数，可自检）。
enum Placement {

    /// 贴底时距屏幕下沿的间距。
    static let bottomMargin: CGFloat = 16
    /// 捕获到的图 > 屏幕可用区域的这个比例就等比缩小（图仍按原始分辨率保存/复制）。
    static let maxScreenFraction: CGFloat = 0.7
    /// 控制条需要的最小窗口宽度（5 个按钮 + 模式文字，太窄就挤一起）。
    static let minContentWidth: CGFloat = 190

    /// 浮窗里图像的显示尺寸：只缩小、不放大，保持宽高比。
    static func displaySize(imageSize: CGSize, visibleFrame: CGRect) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0 else { return CGSize(width: 1, height: 1) }
        let maxW = max(1, visibleFrame.width * maxScreenFraction)
        let maxH = max(1, visibleFrame.height * maxScreenFraction)
        let scale = min(1, maxW / imageSize.width, maxH / imageSize.height)
        let w = max(1, (imageSize.width * scale + 1e-6)).rounded(.down)
        let h = max(1, (imageSize.height * scale + 1e-6)).rounded(.down)
        return CGSize(width: w, height: h)
    }

    /// 窗口内容尺寸 = 图像显示尺寸，但宽度不少于 `minContentWidth`（按钮要放得下）。
    static func contentSize(displaySize: CGSize) -> CGSize {
        CGSize(width: max(minContentWidth, displaySize.width), height: displaySize.height)
    }

    /// 计算浮窗 frame（AppKit 全局坐标，原点左下）。
    ///
    /// - `anchorTopLeft`：期望的窗口**左上角**位置；置顶模式用来贴近截图原位，nil 则居中。
    static func frame(mode: PlacementMode,
                      contentSize: CGSize,
                      anchorTopLeft: CGPoint?,
                      visibleFrame: CGRect) -> CGRect {
        var rect: CGRect
        switch mode {
        case .bottom:
            rect = CGRect(x: visibleFrame.midX - contentSize.width / 2,
                          y: visibleFrame.minY + bottomMargin,
                          width: contentSize.width,
                          height: contentSize.height)
        case .pinned:
            let anchor = anchorTopLeft ?? CGPoint(x: visibleFrame.midX - contentSize.width / 2,
                                                  y: visibleFrame.midY + contentSize.height / 2)
            rect = CGRect(x: anchor.x,
                          y: anchor.y - contentSize.height,
                          width: contentSize.width,
                          height: contentSize.height)
        }
        return integral(clamp(rect, into: visibleFrame))
    }

    /// 窗口 frame 取整到整点：可用区高度是奇数时（midY 落在 .5 上），AppKit 会把
    /// 半像素原点取整并顺手把高度补 1pt，看起来就是「窗口莫名高了一像素」。
    static func integral(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.origin.x.rounded(),
               y: rect.origin.y.rounded(),
               width: rect.width.rounded(),
               height: rect.height.rounded())
    }

    /// 把窗口夹进屏幕可用区域，保证完全可见。
    static func clamp(_ rect: CGRect, into bounds: CGRect) -> CGRect {
        var r = rect
        if r.width > bounds.width { r.size.width = bounds.width }
        if r.height > bounds.height { r.size.height = bounds.height }
        if r.maxX > bounds.maxX { r.origin.x = bounds.maxX - r.width }
        if r.minX < bounds.minX { r.origin.x = bounds.minX }
        if r.maxY > bounds.maxY { r.origin.y = bounds.maxY - r.height }
        if r.minY < bounds.minY { r.origin.y = bounds.minY }
        return r
    }

    /// 贴底模式被拖动后重新吸附（拖到哪都回到底部）。
    static func redock(_ frame: CGRect, visibleFrame: CGRect) -> CGRect {
        integral(CGRect(x: visibleFrame.midX - frame.width / 2,
                        y: visibleFrame.minY + bottomMargin,
                        width: frame.width,
                        height: frame.height))
    }
}
