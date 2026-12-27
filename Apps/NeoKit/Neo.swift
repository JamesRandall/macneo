import CNeo
import Foundation

public typealias JSON = [String: Any]

public struct NeoError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Picture: Sendable {
    /// Always 320 across and 224 down.
    public var width = 320, height = 224
    /// RGBA, a byte each.
    public var pixels = [UInt32](repeating: 0xFF00_0000, count: 320 * 224)
    public var number: UInt64 = 0
    public init() {}

    /// Its shape on a television or an arcade’s monitor, whose dots were very nearly square.
    public var aspect: Double { Double(width) * 1.0227 / Double(height) }
}

/// What a controller port has in it.
public enum PortDevice: UInt8, CaseIterable, Sendable, Codable, Identifiable {
    case none, pad
    public var id: Self { self }
    /// As the core calls it.
    public var word: String { ["none", "pad"][Int(rawValue)] }
    public var name: String { ["Nothing", "Controller"][Int(rawValue)] }
}

/// A controller's buttons, as the core numbers them; and an arcade cabinet's own.
public struct PadButtons: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public static let names = ["up", "down", "left", "right", "a", "b", "c", "d", "start", "select", "coin", "service", "test"]
    public init?(name: String) {
        guard let i = Self.names.firstIndex(of: name.lowercased()) else { return nil }
        self.init(rawValue: 1 << UInt16(i))
    }
    public static let up = PadButtons(rawValue: 1), down = PadButtons(rawValue: 2), left = PadButtons(rawValue: 4), right = PadButtons(rawValue: 8)
    public static let a = PadButtons(rawValue: 0x10), b = PadButtons(rawValue: 0x20), c = PadButtons(rawValue: 0x40), d = PadButtons(rawValue: 0x80)
    public static let start = PadButtons(rawValue: 0x100), select = PadButtons(rawValue: 0x200)
    /// A coin in the slot; and the two buttons inside the cabinet.
    public static let coin = PadButtons(rawValue: 0x400), service = PadButtons(rawValue: 0x800), test = PadButtons(rawValue: 0x1000)
}

public struct PadState: Sendable, Equatable {
    public var kind = PortDevice.pad
    public var buttons: PadButtons = []
    public init(kind: PortDevice = .pad, buttons: PadButtons = []) { (self.kind, self.buttons) = (kind, buttons) }
}

/// A console with a cartridge in: the Rust core's session. Not thread-safe: use it from one thread at a time.
public final class Neo: @unchecked Sendable {
    public enum Stop: Int32 { case ran, frame, debugger }
    public static let soundRate = Double(NEO_SOUND_RATE)
    public static let thumbnailSize = (width: Int(NEO_THUMB_WIDTH), height: Int(NEO_THUMB_HEIGHT))
    public static let machines = ["home", "arcade"]
    public static let regions = ["auto", "america", "europe", "japan"]

    private let s: OpaquePointer
    /// Its clocks, a second: they're what time's counted in.
    public let hz: Double
    public let refreshRate: Double

    /// A cartridge, or a program's source, which is assembled; which machine it's in, and where that was sold; a BIOS file to have
    /// instead of MacNeo's own; and what the clock says.
    public init(path: String, machine: String = "home", region: String = "auto", bios: String? = nil, time: Date? = nil) throws {
        var error: UnsafeMutablePointer<CChar>?
        var d: JSON = ["path": path, "machine": machine, "region": region]
        d["bios"] = bios
        d["time"] = time.map { max(0, Int($0.timeIntervalSince1970)) }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: d), as: UTF8.self)
        guard let made = neo_new(json, &error) else { throw NeoError(Self.take(error) ?? "The console couldn’t start.") }
        s = made
        hz = neo_hz(made)
        refreshRate = neo_refresh_rate(made)
    }

    deinit { neo_free(s) }

    private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String? {
        guard let p else { return nil }
        defer { neo_string_free(p) }
        return String(cString: p)
    }

    public func run(clocks: UInt64) -> Stop { Stop(rawValue: neo_run(s, clocks)) ?? .ran }
    public var now: UInt64 { neo_now(s) }
    /// The program's stopped the processor for good.
    public var isCrashed: Bool { neo_crashed(s) }

    public func picture() -> Picture {
        var p = Picture(), w: UInt32 = 0, h: UInt32 = 0
        guard let px = neo_frame(s, &w, &h, &p.number), w > 0, h > 0 else { return p }
        p.width = Int(w); p.height = Int(h)
        p.pixels = Array(UnsafeBufferPointer(start: px, count: p.width * p.height))
        return p
    }

    /// Video memory as a picture: "tiles", "map", "sprites", "sprite", "palette" or "screen".
    public func picture(of what: String, _ arguments: JSON = [:]) -> (width: Int, height: Int, pixels: [UInt32])? {
        guard let json = try? JSONSerialization.data(withJSONObject: arguments) else { return nil }
        var w: UInt32 = 0, h: UInt32 = 0, n = 0
        guard let p = neo_picture(s, what, String(decoding: json, as: UTF8.self), &w, &h, &n) else { return nil }
        defer { neo_bytes_free(p, n) }
        let px = [UInt32](unsafeUninitializedCapacity: n / 4) { b, count in
            memcpy(b.baseAddress!, p, n / 4 * 4)
            count = n / 4
        }
        return (Int(w), Int(h), px)
    }

    /// 48 kHz, left and right.
    public func takeAudio(_ buffer: inout [Int16]) -> Int {
        buffer.withUnsafeMutableBufferPointer { neo_audio(s, $0.baseAddress, $0.count) }
    }

    public func input(port: Int, _ p: PadState) {
        neo_input(s, UInt32(port), p.kind.rawValue, p.buttons.rawValue)
    }

    // MARK: Commands

    private static func command(_ s: OpaquePointer?, _ name: String, _ arguments: JSON) throws -> Any {
        let json = try JSONSerialization.data(withJSONObject: arguments)
        let reply = take(neo_command(s, name, String(decoding: json, as: UTF8.self))) ?? "{}"
        let r = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? JSON ?? [:]
        if let e = r["error"] as? String { throw NeoError(e) }
        return r["ok"] ?? NSNull()
    }

    @discardableResult
    public func command(_ name: String, _ arguments: JSON = [:]) throws -> Any { try Self.command(s, name, arguments) }
    public func object(_ name: String, _ arguments: JSON = [:]) -> JSON { (try? command(name, arguments)) as? JSON ?? [:] }
    public func list(_ name: String, _ arguments: JSON = [:]) -> [JSON] { (try? command(name, arguments)) as? [JSON] ?? [] }
    /// The few commands that don't need a console: "look", "build", "bios", "games", "buttons".
    @discardableResult
    public static func command(_ name: String, _ arguments: JSON = [:]) throws -> Any { try command(nil, name, arguments) }

    /// Memory as the processor sees it, but without setting anything off.
    public func peek(_ address: UInt32, _ count: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: count)
        neo_peek(s, address, &b, count)
        return b
    }
    @discardableResult
    public func poke(_ address: UInt32, _ bytes: [UInt8]) -> Bool { neo_poke(s, address, bytes, bytes.count) }

    // MARK: States, and what the cartridge keeps

    private func data(_ get: (UnsafeMutablePointer<Int>) -> UnsafeMutablePointer<UInt8>?) -> Data {
        var n = 0
        guard let p = get(&n) else { return Data() }
        defer { neo_bytes_free(p, n) }
        return Data(bytes: p, count: n)
    }
    public func saveState() -> Data { data { neo_save_state(s, $0) } }
    public func loadState(_ d: Data) throws {
        let e = d.withUnsafeBytes { neo_load_state(s, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        if let e = Self.take(e) { throw NeoError(e) }
    }
    /// What has a battery: an arcade machine's 64K, and then the 2K memory card.
    public var ram: Data { data { neo_ram(s, $0) } }
    @discardableResult
    public func loadRAM(_ d: Data) -> Bool {
        d.withUnsafeBytes { neo_load_ram(s, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
    }

    public func thumbnail(_ index: Int) -> (at: UInt64, pixels: [UInt32]) {
        var p = [UInt32](repeating: 0, count: Self.thumbnailSize.width * Self.thumbnailSize.height)
        return (neo_thumbnail(s, index, &p), p)
    }
}
