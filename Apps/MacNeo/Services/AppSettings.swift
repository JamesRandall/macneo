import Foundation
import NeoKit
import Observation

/// What Settings remembers.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    /// Self-tests keep their settings (and files) apart from the user's.
    nonisolated static let selfTestFolder: URL? = ProcessInfo.processInfo.environment["MACNEO_SELFTEST"].map { URL(fileURLWithPath: $0) }
    nonisolated static var isSelfTest: Bool { selfTestFolder != nil }
    nonisolated(unsafe) static let store: UserDefaults = {
        #if os(Linux)
        guard isSelfTest else { return KeptDefaults(suiteName: nil)! }
        #else
        guard isSelfTest else { return .standard }
        #endif
        let d = UserDefaults(suiteName: "com.accidentalfish.macneo.selftest")!
        d.removePersistentDomain(forName: "com.accidentalfish.macneo.selftest")
        return d
    }()
    /// Application Support/MacNeo.
    nonisolated static let folder: URL = {
        let base = selfTestFolder?.appendingPathComponent("Support")
            ?? URL.applicationSupportDirectory.appendingPathComponent("MacNeo")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    nonisolated static func folder(_ name: String) -> URL {
        let u = folder.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func get<T>(_ key: String, _ or: T) -> T { store.object(forKey: key) as? T ?? or }
    private static func set(_ key: String, _ v: Any?) { store.set(v, forKey: key) }

    var displayStyle = DisplayStyle(rawValue: get("displayStyle", "")) ?? .crt { didSet { Self.set("displayStyle", displayStyle.rawValue) } }
    /// Dots as wide as they're tall, and not a hair wider as a television has them.
    var squarePixels = get("squarePixels", false) { didSet { Self.set("squarePixels", squarePixels) } }
    var volume = get("volume", 0.8) { didSet { Self.set("volume", volume) } }
    var muted = get("muted", false) { didSet { Self.set("muted", muted) } }
    /// At home, or in an arcade.
    var machine = get("machine", "home") { didSet { Self.set("machine", machine) } }
    /// Where it was sold: "auto" is up to MacNeo.
    var region = get("region", "auto") { didSet { Self.set("region", region) } }
    var rewindEnabled = get("rewind", true) { didSet { Self.set("rewind", rewindEnabled) } }
    var pauseInBackground = get("pauseInBackground", false) { didSet { Self.set("pauseInBackground", pauseInBackground) } }
    var servesAgents = get("servesAgents", true) { didSet { Self.set("servesAgents", servesAgents) } }
    var ports: [PortDevice] = [PortDevice(rawValue: UInt8(get("port0", 1))) ?? .pad, PortDevice(rawValue: UInt8(get("port1", 1))) ?? .pad] {
        didSet { Self.set("port0", Int(ports[0].rawValue)); Self.set("port1", Int(ports[1].rawValue)) }
    }
    /// Each machine's BIOS, a file's name in the BIOS folder: empty is MacNeo's own.
    var homeBIOS = get("homeBIOS", "") { didSet { Self.set("homeBIOS", homeBIOS) } }
    var arcadeBIOS = get("arcadeBIOS", "") { didSet { Self.set("arcadeBIOS", arcadeBIOS) } }
    var recentGames: [String] = get("recentGames", []) { didSet { Self.set("recentGames", recentGames) } }
    var keyMap: [UInt16: KeyAction] = KeyAction.load() { didSet { KeyAction.save(keyMap) } }

    // MARK: BIOSes

    static var biosFolder: URL { folder("BIOS") }
    struct BIOS: Identifiable, Hashable { let file: String, name: String, arcade: Bool; var id: String { file } }
    /// What a file is: a ZIP with several in it is whichever suits the machine best.
    private static func look(_ u: URL, arcade: Bool) -> (name: String, arcade: Bool)? {
        guard let r = try? Neo.command("bios", ["path": u.path, "machine": arcade ? "arcade" : "home"]) as? JSON, r["valid"] as? Bool == true else { return nil }
        return (r["name"] as? String ?? u.lastPathComponent, r["arcade"] as? Bool ?? false)
    }
    /// Those the user's added that are for one machine or the other.
    func bioses(arcade: Bool) -> [BIOS] {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.biosFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.compactMap { u in
            guard let r = Self.look(u, arcade: arcade), r.arcade == arcade else { return nil }
            return BIOS(file: u.lastPathComponent, name: r.name, arcade: arcade)
        }.sorted { $0.name < $1.name }
    }
    /// Copies one in, and has whichever machines it's for use it. Says what it was.
    func addBIOS(_ u: URL) throws -> String {
        let found = [false, true].compactMap { a in Self.look(u, arcade: a).flatMap { $0.arcade == a ? $0 : nil } }
        guard !found.isEmpty else { throw NeoError("“\(u.lastPathComponent)” isn’t a Neo Geo’s BIOS: they’re 128K, or a ZIP with one in.") }
        let to = Self.biosFolder.appendingPathComponent(u.lastPathComponent)
        if to != u {
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.copyItem(at: u, to: to)
        }
        for f in found { if f.arcade { arcadeBIOS = u.lastPathComponent } else { homeBIOS = u.lastPathComponent } }
        return found.map(\.name).joined(separator: ", and ")
    }
    /// The file for a machine, if it isn't to have MacNeo's own.
    func biosPath(machine: String) -> String? {
        let f = machine == "arcade" ? arcadeBIOS : homeBIOS
        guard !f.isEmpty else { return nil }
        let u = Self.biosFolder.appendingPathComponent(f)
        return FileManager.default.fileExists(atPath: u.path) ? u.path : nil
    }

    func remember(_ game: URL) {
        recentGames = Array(([game.path] + recentGames.filter { $0 != game.path }).prefix(12))
    }

    /// Something that comes with the app: in its Resources, or in the source tree's.
    nonisolated static func resource(_ name: String) -> URL? {
        #if os(Linux)
        Files.shared(name, source: "resources/" + name)
        #else
        [Bundle.main.resourceURL, URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../resources").standardized]
            .compactMap { $0?.appendingPathComponent(name) }.first { FileManager.default.fileExists(atPath: $0.path) }
        #endif
    }
}

enum DisplayStyle: String, CaseIterable, Identifiable {
    case sharp, smooth, crt
    var id: Self { self }
    var name: String {
        switch self {
        case .sharp: "Sharp Pixels"
        case .smooth: "Smooth"
        case .crt: "CRT"
        }
    }
}
