import AppKit
import Carbon.HIToolbox
import GameController
import NeoKit

/// What a key does.
enum KeyAction: String, CaseIterable, Identifiable, Codable {
    case up, down, left, right, a, b, c, d, start, select, coin, coin2, start2, service, test
    var id: String { rawValue }
    /// (Player 2's coins and Start are on the keyboard too: an arcade machine wants them.)
    var player: Int { self == .coin2 || self == .start2 ? 1 : 0 }
    var button: PadButtons { self == .coin2 ? .coin : self == .start2 ? .start : PadButtons(name: rawValue)! }
    var name: String {
        switch self {
        case .up, .down, .left, .right: "Stick \(rawValue)"
        case .start: "Start"
        case .select: "Select"
        case .coin: "Coin"
        case .coin2: "Player 2’s coin"
        case .start2: "Player 2’s Start"
        case .service: "Service"
        case .test: "Test"
        default: rawValue.uppercased()
        }
    }

    /// The four buttons in a row, under one hand; and the coins where MAME has them.
    static let standard: [UInt16: KeyAction] = {
        let l: [(Int, KeyAction)] = [
            (kVK_UpArrow, .up), (kVK_DownArrow, .down), (kVK_LeftArrow, .left), (kVK_RightArrow, .right), (kVK_ANSI_Z, .a), (kVK_ANSI_X, .b),
            (kVK_ANSI_C, .c), (kVK_ANSI_V, .d), (kVK_Return, .start), (kVK_Space, .select), (kVK_ANSI_1, .start), (kVK_ANSI_2, .start2),
            (kVK_ANSI_5, .coin), (kVK_ANSI_6, .coin2), (kVK_ANSI_9, .service), (kVK_ANSI_0, .test),
        ]
        return Dictionary(uniqueKeysWithValues: l.map { (UInt16($0.0), $0.1) })
    }()

    static func load() -> [UInt16: KeyAction] {
        guard let d = AppSettings.store.data(forKey: "keyMap"), let m = try? JSONDecoder().decode([UInt16: KeyAction].self, from: d) else { return standard }
        return m
    }
    static func save(_ m: [UInt16: KeyAction]) { AppSettings.store.set(try? JSONEncoder().encode(m), forKey: "keyMap") }

    static func keyName(_ code: UInt16) -> String {
        let named: [Int: String] = [
            kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_Return: "Return", kVK_Space: "Space", kVK_Tab: "Tab",
            kVK_Delete: "Delete", kVK_Escape: "Esc", kVK_Shift: "Shift", kVK_RightShift: "Right Shift", kVK_Control: "Control", kVK_Option: "Option",
            kVK_RightOption: "Right Option", kVK_ANSI_KeypadEnter: "Enter",
        ]
        if let n = named[Int(code)] { return n }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes {
            _ = UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: n).uppercased()
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Key \(code)" : s
    }
}

/// The keyboard and the Mac's game controllers, as the console's two.
@MainActor
final class InputCenter {
    static let shared = InputCenter()
    private var keys: Set<UInt16> = []
    private weak var host: EmulatorHost?
    private(set) var controllers: [GCController] = []
    /// Pressed from a menu, and let go of again in a moment.
    private var pressed: [PadButtons] = [[], []]

    private init() {
        for n in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { InputCenter.shared.refresh() } }
        }
        refresh()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

    private func refresh() {
        controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
        for c in controllers {
            c.extendedGamepad?.valueChangedHandler = { _, _ in MainActor.assumeIsolated { InputCenter.shared.update() } }
        }
        update()
    }

    func key(_ code: UInt16, down: Bool) -> Bool {
        guard AppSettings.shared.keyMap[code] != nil else { return false }
        if down { keys.insert(code) } else { keys.remove(code) }
        update()
        return true
    }
    func releaseKeys() { keys.removeAll(); update() }

    func press(_ b: PadButtons, player: Int) {
        pressed[player].insert(b)
        update()
        Task { try? await Task.sleep(for: .milliseconds(120)); pressed[player].remove(b); update() }
    }

    func update() {
        let s = AppSettings.shared
        // The first controller's for the first port with anything in, along with the keyboard.
        var n = 0
        for port in 0..<2 {
            var p = PadState(kind: s.ports[port])
            for k in keys { if let a = s.keyMap[k], a.player == 1 ? port == 1 : [.coin, .service, .test].contains(a) && port == 0 { p.buttons.insert(a.button) } }
            p.buttons.formUnion(pressed[port])
            if p.kind == .pad {
                if n == 0 { for k in keys { if let a = s.keyMap[k], a.player == 0 { p.buttons.insert(a.button) } } }
                if controllers.indices.contains(n), let g = controllers[n].extendedGamepad { read(g, &p) }
                n += 1
            }
            host?.setInput(port, p)
        }
    }

    private func read(_ g: GCExtendedGamepad, _ p: inout PadState) {
        // The four round the right thumb: A and B at the bottom and right, C and D above them. A shoulder's a coin.
        let buttons: [(GCControllerButtonInput?, PadButtons)] = [
            (g.buttonA, .a), (g.buttonB, .b), (g.buttonX, .c), (g.buttonY, .d), (g.leftShoulder, .c), (g.rightShoulder, .d), (g.leftTrigger, .coin),
            (g.buttonMenu, .start), (g.buttonOptions, .select), (g.dpad.up, .up), (g.dpad.down, .down), (g.dpad.left, .left), (g.dpad.right, .right),
        ]
        for (b, x) in buttons where b?.isPressed == true { p.buttons.insert(x) }
        let l = g.leftThumbstick
        if l.xAxis.value < -0.5 { p.buttons.insert(.left) }
        if l.xAxis.value > 0.5 { p.buttons.insert(.right) }
        if l.yAxis.value > 0.5 { p.buttons.insert(.up) }
        if l.yAxis.value < -0.5 { p.buttons.insert(.down) }
    }
}
