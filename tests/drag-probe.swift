import CoreGraphics
import Foundation

// 合成拖拽：坐标是 CGEvent 全局坐标（左上原点，单位 point）
let a = CommandLine.arguments
guard a.count >= 5, let x1 = Double(a[1]), let y1 = Double(a[2]),
      let x2 = Double(a[3]), let y2 = Double(a[4]) else {
    print("usage: drag x1 y1 x2 y2 [hold]"); exit(1)
}
let hold = a.count > 5 && a[5] == "hold"
func post(_ type: CGEventType, _ p: CGPoint) {
    guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left) else { return }
    e.post(tap: .cghidEventTap)
    usleep(90_000)
}
let start = CGPoint(x: x1, y: y1), end = CGPoint(x: x2, y: y2)
post(.mouseMoved, start)
post(.leftMouseDown, start)
for i in 1...8 {
    let t = Double(i) / 8.0
    post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t,
                                    y: start.y + (end.y - start.y) * t))
}
if hold { sleep(3) }
post(.leftMouseUp, end)
print("drag done \(start) → \(end)")
