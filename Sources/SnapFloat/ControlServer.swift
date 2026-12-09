import Darwin
import Foundation

/// Unix-domain socket 控制通道：CLI → GUI 的单行请求 / 单行 JSON 响应。
/// 复用 `ClipHistory` 的经验：服务端与客户端都要开 `SO_NOSIGPIPE`，
/// 否则 CLI 被 Ctrl-C 时会把 GUI 写死。
final class ControlServer {

    let path: String
    private var listenFD: Int32 = -1
    private var handler: (([String]) -> String)?

    init(path: String = ControlServer.defaultPath) {
        self.path = path
    }

    static var defaultPath: String {
        NSTemporaryDirectory() + "snapfloat-ctl.sock"
    }

    var isRunning: Bool { listenFD >= 0 }

    /// 探活：能连上就说明已经有实例在跑（用于单实例守卫，避免菜单栏出现多个图标）。
    static func anotherInstanceIsRunning() -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(defaultPath.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: bytes.count + 1) { destination in
                for (index, byte) in bytes.enumerated() { destination[index] = CChar(bitPattern: byte) }
                destination[bytes.count] = 0
            }
        }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, length) }
        } == 0
    }

    @discardableResult
    func start(_ handler: @escaping ([String]) -> String) -> Bool {
        self.handler = handler
        unlink(path)

        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else {
            Log.write("socket() 失败: \(errno)")
            return false
        }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            Log.write("socket 路径过长: \(path)")
            close(listenFD); listenFD = -1
            return false
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: bytes.count + 1) { destination in
                for (index, byte) in bytes.enumerated() { destination[index] = CChar(bitPattern: byte) }
                destination[bytes.count] = 0
            }
        }

        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listenFD, $0, length) }
        }
        guard bound == 0 else {
            Log.write("bind 失败: errno=\(errno) path=\(path)")
            close(listenFD); listenFD = -1
            return false
        }
        guard Darwin.listen(listenFD, 8) == 0 else {
            Log.write("listen 失败: errno=\(errno)")
            close(listenFD); listenFD = -1
            return false
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in self?.acceptLoop() }
        return true
    }

    func stop() {
        if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
            unlink(path)
        }
    }

    private func acceptLoop() {
        while listenFD >= 0 {
            var clientAddress = sockaddr_un()
            var length = socklen_t(MemoryLayout<sockaddr_un>.stride)
            let client = withUnsafeMutablePointer(to: &clientAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.accept(listenFD, $0, &length) }
            }
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            handleClient(client)
        }
    }

    private func handleClient(_ client: Int32) {
        defer { close(client) }
        var noSigPipe: Int32 = 1
        _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe,
                       socklen_t(MemoryLayout<Int32>.size))

        var buffer = [UInt8](repeating: 0, count: 4096)
        var data = Data()
        while data.count < 65536 {
            let readCount = Darwin.read(client, &buffer, buffer.count)
            if readCount <= 0 { break }
            data.append(contentsOf: buffer[0..<readCount])
            if data.contains(0x0A) { break }
        }
        guard let text = String(data: data, encoding: .utf8) else { return }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        let args = line.split(whereSeparator: { $0 == " " }).map(String.init)

        let response: String
        if Thread.isMainThread {
            response = handler?(args) ?? Self.errorJSON("handler missing")
        } else {
            response = DispatchQueue.main.sync { handler?(args) ?? Self.errorJSON("handler missing") }
        }

        let out = Data((response + "\n").utf8)
        out.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = Darwin.send(client, raw.baseAddress!.advanced(by: offset),
                                          raw.count - offset, 0)
                if written <= 0 { break }
                offset += written
            }
        }
    }

    // MARK: - JSON 辅助

    static func json(_ object: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"ok\":false,\"error\":\"json 序列化失败\"}"
        }
        return text
    }

    static func errorJSON(_ message: String) -> String {
        json(["ok": false, "error": message])
    }
}
