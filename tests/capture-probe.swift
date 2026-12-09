import AppKit
import CoreGraphics

// 端到端探针：直接复用 SnapFloat 的 ScreenCapture + Geometry，
// 抓一块选区并写 PNG，同时打印这套换算的中间结果，便于和系统 screencapture 对比。
_ = NSApplication.shared

let args = CommandLine.arguments
func num(_ index: Int, _ fallback: Double) -> Double {
    guard args.count > index, let value = Double(args[index]) else { return fallback }
    return value
}

// AppKit 全局坐标：x, y(左下原点), w, h
let rect = CGRect(x: num(1, 100), y: num(2, 200), width: num(3, 400), height: num(4, 300))
let output = args.count > 5 ? args[5] : "/tmp/probe-capture.png"

print("permission(CGPreflightScreenCaptureAccess):", CGPreflightScreenCaptureAccess())
for screen in NSScreen.screens {
    let info = ScreenCapture.info(for: screen)
    print("screen frame=\(info.frame) scale=\(info.scale) display=\(info.displayID.map(String.init) ?? "?")")
}

let frozen = ScreenCapture.freezeAllScreens()
print("freezeAllScreens:", frozen.map { "\($0.image.width)x\($0.image.height)" })
for item in frozen {
    print("  cropRect for \(rect) in that screen:", Geometry.cropRect(selection: rect, screen: item.info))
}

guard let image = ScreenCapture.capture(rect: rect) else {
    print("RESULT: FAIL 抓图返回 nil")
    exit(2)
}
print("RESULT: OK 图 \(image.width)x\(image.height)")
if let written = ScreenCapture.writePNG(image, to: URL(fileURLWithPath: output)) {
    print("written:", written.path)
} else {
    print("RESULT: FAIL 写 PNG 失败")
    exit(3)
}
