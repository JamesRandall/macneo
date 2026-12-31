import Foundation
import NeoKit

/// What agent tools and the debug adapter drive: a console of their own, or the app's.
public protocol AgentMachine: AnyObject {
    /// Uses the console between slices of emulation. Fails if there's no cartridge in.
    func use<T>(_ body: @escaping (Neo) throws -> T) throws -> T
    /// Runs on for up to so many emulated seconds, with this on a port.
    /// Returns why the debugger stopped it, if it did.
    func advance(seconds: Double, input: PadState?, port: Int) throws -> [String: Any]?
    /// The console's its own to run, between calls. (An app can be paused.)
    func setRunning(_ running: Bool) throws
    var isRunning: Bool { get }
    /// Runs at its own speed for as long as `going` says (it’s asked many
    /// times a second), or until it’s stopped. Returns why the debugger did.
    func runOn(while going: () -> Bool) throws -> [String: Any]?
    /// Ends an `advance` early.
    func interrupt()
    /// Puts a cartridge in and switches on, as the user would. Says what it is.
    func open(_ path: String, _ options: OpenOptions) throws -> Any
}

/// Which machine to put a cartridge in, and with what in that: whatever isn't said is up to whoever's it is.
public struct OpenOptions: Sendable, Equatable {
    /// "home" or "arcade"
    public var machine: String?
    /// "auto", "japan", "america" or "europe"
    public var region: String?
    /// A BIOS file, in place of MacNeo's own
    public var bios: String?
    public init(machine: String? = nil, region: String? = nil, bios: String? = nil) { (self.machine, self.region, self.bios) = (machine, region, bios) }
    /// As a tool's asked, or a debug configuration.
    init(_ a: [String: Any]) { self.init(machine: a["machine"] as? String, region: a["region"] as? String, bios: a["bios"] as? String) }
}

public let noCartridge = NeoError("There’s no cartridge in: use “open” first.")

/// A console without a window, which only runs when asked.
public final class HeadlessMachine: AgentMachine, @unchecked Sendable {
    private var neo: Neo?
    private let lock = NSRecursiveLock()

    /// The BIOS for whatever doesn't ask for one.
    private let bios: String?
    public init(bios: String? = nil) { self.bios = bios }

    public func use<T>(_ body: @escaping (Neo) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        guard let neo else { throw noCartridge }
        return try body(neo)
    }

    /// (From another thread, to stop a long run.)
    private var interrupted = false
    public func interrupt() { interrupted = true }

    public func advance(seconds: Double, input: PadState?, port: Int) throws -> [String: Any]? {
        lock.lock(); defer { lock.unlock() }
        guard let neo else { throw noCartridge }
        interrupted = false
        if let input { neo.input(port: port, input) }
        defer { if let input { neo.input(port: port, PadState(kind: input.kind)) } }
        let end = neo.now + UInt64(max(0, seconds) * neo.hz)
        var sound = [Int16](repeating: 0, count: 8192)
        while neo.now < end, !interrupted {
            let stop = neo.run(clocks: min(end - neo.now, 1_000_000))
            _ = neo.takeAudio(&sound)
            if stop == .debugger { return neo.object("stop_reason") }
        }
        return nil
    }

    public func runOn(while going: () -> Bool) throws -> [String: Any]? {
        var next = Date()
        while going() {
            if let why = try advance(seconds: 1 / 50.0, input: nil, port: 0) { return why }
            next += 1 / 50.0
            let wait = next.timeIntervalSinceNow
            if wait > 0 { Thread.sleep(forTimeInterval: wait) } else if wait < -0.5 { next = Date() }
        }
        return nil
    }

    public func setRunning(_ running: Bool) throws {
        if running { throw NeoError("This console has no window, so it only runs while a tool runs it: use “run”.") }
    }
    public var isRunning: Bool { false }

    public func open(_ path: String, _ o: OpenOptions) throws -> Any {
        let s = try Neo(path: path, machine: o.machine ?? "home", region: o.region ?? "auto", bios: o.bios ?? bios)
        lock.lock(); defer { lock.unlock() }
        neo = s
        return try s.command("cartridge")
    }
}

/// Source that's assembled as it's opened.
public func isSource(_ path: String) -> Bool { ["s", "asm", "68k", "x68"].contains((path as NSString).pathExtension.lowercased()) }

public enum AgentPaths {
    #if os(Linux)
    /// The XDG data folder's.
    public static var supportDirectory: String {
        let data = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory() + "/.local/share"
        return data + "/MacNeo"
    }
    #else
    public static var supportDirectory: String { NSHomeDirectory() + "/Library/Application Support/MacNeo" }
    #endif
}
