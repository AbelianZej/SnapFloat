import AppKit

// 探针 2：给 borderless 面板挂上自定义 contentView / 透明背景 / 阴影后，frame 会不会变
final class ProbeView: NSView { override var acceptsFirstResponder: Bool { true } }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let content = NSRect(x: 636, y: 405, width: 520, height: 320)

func makePanel(opaque: Bool, clearBackground: Bool, shadow: Bool, level: Int) -> NSPanel {
    let p = NSPanel(contentRect: content, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = opaque
    if clearBackground { p.backgroundColor = .clear }
    p.hasShadow = shadow
    p.level = NSWindow.Level(rawValue: level)
    print("  创建后 frame:", p.frame)
    p.contentView = ProbeView(frame: NSRect(origin: .zero, size: content.size))
    print("  contentView 后:", p.frame, "content:", p.contentView!.frame)
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    p.isFloatingPanel = true
    p.animationBehavior = .utilityWindow
    p.orderFrontRegardless()
    print("  orderFront 后:", p.frame)
    return p
}

print("A 全设置(透明/阴影/floating):")
let a = makePanel(opaque: false, clearBackground: true, shadow: true, level: 3)
print("A 最终:", a.frame)

print("B 只挂 contentView（不透明）:")
let b = NSPanel(contentRect: content, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
b.contentView = ProbeView(frame: NSRect(origin: .zero, size: content.size))
print("B 最终:", b.frame)
exit(0)
