import CoreGraphics
import Foundation

let a = CommandLine.arguments
guard a.count >= 2 else { print("usage: ui click x y | ui key code"); exit(1) }

func post(_ type: CGEventType, _ p: CGPoint) {
    guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left) else { return }
    e.post(tap: .cghidEventTap)
    usleep(120_000)
}

switch a[1] {
case "click":
    guard let x = Double(a[2]), let y = Double(a[3]) else { exit(1) }
    let p = CGPoint(x: x, y: y)
    post(.mouseMoved, p)
    usleep(120_000)
    post(.leftMouseDown, p)
    post(.leftMouseUp, p)
    print("clicked \(p)")
case "key":
    guard let code = UInt16(a[2]) else { exit(1) }
    let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
    let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
    down?.post(tap: .cghidEventTap)
    usleep(60_000)
    up?.post(tap: .cghidEventTap)
    print("key \(code)")
default: exit(1)
}
