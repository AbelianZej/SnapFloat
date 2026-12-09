import AppKit
import Carbon

enum HotKeyError: Error, CustomStringConvertible {
    case invalidCombination(String)
    case alreadyInUse(String)
    case system(OSStatus)

    init(status: OSStatus, spec: HotKeySpec) {
        switch status {
        case OSStatus(eventHotKeyExistsErr):
            self = .alreadyInUse("\(spec.display) 已被其它程序占用")
        case OSStatus(paramErr):
            self = .invalidCombination("\(spec.display) 参数非法")
        default:
            self = .system(status)
        }
    }

    var description: String {
        switch self {
        case .invalidCombination(let m): return m
        case .alreadyInUse(let m):       return m
        case .system(let s):             return "系统错误 \(s)"
        }
    }
}

/// 多热键管理器：一个 Carbon 事件处理器 + id → 动作 的映射。
///
/// 注意：Carbon 回调用的是 C 函数指针，无法捕获 self，因此走**全局单例 + 静态表**转发。
final class HotKeyCenter {

    static let shared = HotKeyCenter()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var specs: [UInt32: HotKeySpec] = [:]
    private var actions: [UInt32: () -> Void] = [:]
    private var handlerRef: EventHandlerRef?
    private var nextID: UInt32 = 1

    private init() {}

    /// 注册一个全局热键；返回真正生效的 spec。
    @discardableResult
    func register(_ spec: HotKeySpec, action: @escaping () -> Void) -> Result<HotKeySpec, HotKeyError> {
        if let problem = spec.validationError {
            return .failure(.invalidCombination(problem))
        }
        installHandlerIfNeeded()

        let id = nextID
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x534E_5046), id: id) // 'SNPF'
        let status = RegisterEventHotKey(spec.keyCode, spec.modifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let registered = ref else {
            return .failure(HotKeyError(status: status, spec: spec))
        }

        refs[id] = registered
        specs[id] = spec
        actions[id] = action
        nextID += 1
        Log.write("热键注册成功: \(spec.display) (id=\(id))")
        return .success(spec)
    }

    func unregisterAll() {
        for (_, ref) in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        specs.removeAll()
        actions.removeAll()
        if let handler = handlerRef {
            RemoveEventHandler(handler)
            handlerRef = nil
        }
    }

    /// 当前生效的热键（调试/status 用）。
    var registered: [HotKeySpec] { Array(specs.values) }

    fileprivate func trigger(_ id: UInt32) {
        guard let action = actions[id] else { return }
        if Thread.isMainThread {
            action()
        } else {
            DispatchQueue.main.async { action() }
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, _ -> OSStatus in
            guard let event = event else { return OSStatus(eventNotHandledErr) }
            var hkID = EventHotKeyID()
            let status = GetEventParameter(event,
                                           EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID),
                                           nil,
                                           MemoryLayout<EventHotKeyID>.size,
                                           nil,
                                           &hkID)
            guard status == noErr else { return status }
            HotKeyCenter.shared.trigger(hkID.id)
            return noErr
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), callback,
                                         1, &eventType, nil, &handlerRef)
        if status != noErr {
            Log.write("InstallEventHandler 失败: \(status)")
        }
    }
}
