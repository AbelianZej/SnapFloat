import Darwin
import Foundation

/// 命令行：`SnapFloat <命令>`。运行中的 GUI 持有状态，CLI 通过 unix socket 驱动它。
///
///   SnapFloat status                     运行状态 / 权限 / 热键 / 每个浮窗的层级与位置
///   SnapFloat capture full               整屏截图 → 弹浮窗
///   SnapFloat capture rect x y w h       指定矩形（AppKit 全局坐标）截图 → 弹浮窗
///   SnapFloat capture region             进入框选模式（需要人工拖一下鼠标）
///   SnapFloat demo [pin|bottom] [w h]    用演示图弹一个浮窗（不依赖屏幕录制权限）
///   SnapFloat mode <id|all> pin|bottom   切换浮窗放置方式
///   SnapFloat copy <id|all>              复制到剪贴板
///   SnapFloat save <id|all> [路径]        保存 PNG
///   SnapFloat close <id|all>             关闭浮窗
///   SnapFloat default pin|bottom         设置新浮窗的默认放置方式
///   SnapFloat permission                 查看屏幕录制权限
///   SnapFloat log [n]                    看最后 n 行日志
///   SnapFloat selftest                   跑纯逻辑自检（不需要 GUI）
///   SnapFloat quit                       退出 GUI
enum CLI {

    static func run(_ argv: [String]) -> Int32 {
        guard let verb = argv.first?.lowercased() else { usage(); return 1 }

        switch verb {
        case "help", "-h", "--help": usage(); return 0
        case "selftest": return SelfTest.run()
        case "log", "logs":
            let count = argv.count > 1 ? Int(argv[1]) ?? 40 : 40
            let text = Log.tail(count)
            print(text.isEmpty ? "（日志为空：\(Log.fileURL.path)）" : text)
            return 0
        case "status", "capture", "demo", "mode", "copy", "save", "close",
             "default", "permission", "request-permission", "quit":
            return forward(argv)
        default:
            usage()
            return 1
        }
    }

    private static func forward(_ argv: [String]) -> Int32 {
        let line = argv.joined(separator: " ")
        guard let response = send(line) else {
            print("❌ 连不上 SnapFloat（GUI 未启动？）先执行：./run.sh start")
            print("   socket: \(ControlServer.defaultPath)")
            return 1
        }
        print(pretty(response))
        return response.contains("\"ok\":true") || response.contains("\"ok\": true") ? 0 : 1
    }

    /// 单行请求 → 单行响应。
    private static func send(_ line: String) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(ControlServer.defaultPath.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: bytes.count + 1) { destination in
                for (index, byte) in bytes.enumerated() { destination[index] = CChar(bitPattern: byte) }
                destination[bytes.count] = 0
            }
        }

        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, length) }
        }
        guard connected == 0 else { return nil }

        let payload = Data((line + "\n").utf8)
        payload.withUnsafeBytes { raw in
            _ = Darwin.send(fd, raw.baseAddress, raw.count, 0)
        }

        var buffer = [UInt8](repeating: 0, count: 65536)
        var response = Data()
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count <= 0 { break }
            response.append(contentsOf: buffer[0..<count])
        }
        return String(data: response, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 人类可读一点：能解析成 JSON 就缩进打印。
    private static func pretty(_ text: String) -> String {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object,
                                                       options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let string = String(data: pretty, encoding: .utf8) else {
            return text
        }
        return string
    }

    private static func usage() {
        print("""
        SnapFloat — 截图浮窗工具（macOS）

        菜单栏应用：⌃⌥S 框选截图，⌃⌥F 整屏截图，截完立即弹出浮窗。
        浮窗可「置顶」（压在其他窗口之上）或「贴屏幕底部」，随时切换。

        用法：SnapFloat <命令>
          status                       运行状态 / 权限 / 热键 / 浮窗列表
          capture full                 整屏截图 → 浮窗
          capture rect x y w h         指定矩形截图 → 浮窗
          capture region               进入框选模式（人工拖鼠标选区）
          demo [pin|bottom] [w h]      演示浮窗（合成图，无需屏幕录制权限）
          mode <id|all> pin|bottom     切换浮窗放置方式
          copy <id|all>                复制到剪贴板
          save <id|all> [路径]          保存 PNG
          close <id|all>               关闭浮窗
          default pin|bottom           新浮窗默认放置方式
          permission                   查看屏幕录制权限
          log [n]                      看最后 n 行日志
          selftest                     纯逻辑自检（无需 GUI）
          quit                         退出 GUI

        浮窗快捷键：⌘C 复制  ⌘S 保存  ⌘P 切换置顶/贴底  ⌘W 关闭  ⎋ 关闭  双击图复制
        """)
    }
}
