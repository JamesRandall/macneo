import NeoKit
import Foundation
#if os(macOS)
import Carbon.HIToolbox
#endif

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
}
