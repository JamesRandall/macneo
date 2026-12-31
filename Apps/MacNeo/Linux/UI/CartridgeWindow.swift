import NeoKit
import CGtk
import Foundation

/// What's in the slot: what's known of the cartridge, what it's kept, and the switches in an arcade machine.
@MainActor
enum CartridgeWindow {
    private static var m: Machine { .shared }

    static func make() -> Window {
        let bin = Bin()
        let bar = HeaderBar().end(Button(icon: "folder-symbolic") { Platform.open(Machine.savesFolder) }.tooltip("Show every game’s saves"))
        let w = toolWindow("Cartridge", 560, 780, header: bar, bin.expand())
        w.minimumSize(width: 480, height: 420)
        w.track {
            w.title = m.isOn ? m.title : "Cartridge"
            bin.child = m.cartridge.map(page) ?? StatusPage(icon: "applications-games-symbolic", title: "No cartridge", description: "Put one in, and this is where to see what’s inside it.")
        }
        return w
    }

    private static func fact(_ n: String, _ v: String) -> ActionRow { ActionRow(n, subtitle: v).property().subtitleSelectable() }

    private static func page(_ c: Machine.Cartridge) -> Widget {
        let j = c.json, z = j["sizes"] as? JSON ?? [:], n = { (k: String) in size(z[k] as? Int ?? 0) }, files = j["files"] as? [JSON] ?? []
        return PreferencesPage {
            PreferencesGroup(title: "Cartridge") {
                fact("Title", words(j["title"]).isEmpty ? m.title : words(j["title"]))
                if !words(j["maker"]).isEmpty { fact("Made by", [words(j["maker"]), (j["year"] as? Int).flatMap { $0 > 0 ? String($0) : nil } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")) }
                fact("Number", words(j["ngh"]))
                if !words(j["set"]).isEmpty { fact("Set", words(j["set"])) }
                fact("File", c.url.lastPathComponent).suffix(Button(icon: "folder-open-symbolic") { Platform.reveal(c.url) }.style("flat").align(vertical: GTK_ALIGN_CENTER).tooltip("Show in Files"))
            }
            if m.isArcade { ArcadeSwitches().groups }
            PreferencesGroup(title: "Inside") {
                fact("Program", "\(n("program")), \(words(j["layout"]).lowercased())")
                fact("Sprites", n("sprites"))
                fact("Fix tiles", n("fix"))
                fact("Samples", n("samples"))
                fact("Sound program", n("sound"))
                if !files.isEmpty { list(files) }
            }
            PreferencesGroup(title: "Memory Card and Saves", description: "Each game has a memory card of its own, and an arcade machine’s memory, with its scores and settings. They’re written as the game does it, and put back when it’s next played.") {
                fact("Kept in", m.ramURL(c.url).lastPathComponent)
                ButtonRow("Save a Copy…") { m.exportRAM() }
                ButtonRow("Save the Card…") { m.exportCard() }
                ButtonRow("Load…") { m.importRAM() }
                ButtonRow("Clear…") {
                    Ask.confirm("Clear what this game has saved?", "Its memory card and its arcade scores are lost, and it’s switched off and on. This can’t be undone.", "_Clear") { m.clearRAM() }
                }.style("destructive-action")
            }
            PreferencesGroup(title: "Machine") {
                fact("Now in", "\(m.isArcade ? "An arcade" : "A home"), in \(m.country.capitalized)")
                fact("BIOS", m.biosName)
            }
        }
    }
    private static func list(_ files: [JSON]) -> Widget {
        let r = ExpanderRow("\(files.count) files")
        for f in files { r.add(ActionRow(words(f["name"])).suffix(Label(words(f["is"]), style: "dim-label").wrap())) }
        return r
    }
    private static func words(_ v: Any?) -> String { (v as? String ?? "").trimmingCharacters(in: .whitespaces) }
    static func size(_ n: Int) -> String { n == 0 ? "None" : n >= 1 << 20 ? "\((Double(n) / Double(1 << 20)).formatted(.number.precision(.fractionLength(0...1)))) MB" : n >= 1024 ? "\(n / 1024) KB" : "\(n) bytes" }
}

/// The game's own settings, and the switches on the arcade machine's board.
@MainActor
final class ArcadeSwitches {
    struct Setting: Equatable, Sendable { var id: Int, name: String, choices: [String], kind: String, most: Int, value: Int }
    struct Now: Sendable { var settings: [Setting] = [], cabinet: [String: Bool] = [:], canChange = false }
    private var now = Now(), shown: [String] = [], rows: [Widget] = [], showing: [(Int) -> Void] = []
    private let settings = PreferencesGroup(title: "The Game’s Settings"), cabinet = PreferencesGroup(title: "Inside the Cabinet")
    private var levers: [(key: String, row: SwitchRow)] = []
    var groups: [Widget] { [settings, cabinet] }

    nonisolated static func read(_ j: JSON) -> Now {
        Now(settings: (j["settings"] as? [JSON] ?? []).map { s in
            Setting(id: s["number"] as? Int ?? 0, name: (s["name"] as? String ?? "").trimmingCharacters(in: .whitespaces), choices: (s["choices"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }, kind: s["kind"] as? String ?? "", most: s["most"] as? Int ?? 0, value: s["value"] as? Int ?? 0)
        }, cabinet: j["cabinet"] as? [String: Bool] ?? [:], canChange: j["canChange"] as? Bool ?? false)
    }

    init() {
        for (k, name) in [("free", "Free play"), ("freeze", "Freeze the picture"), ("settings", "Start in the BIOS’s own settings"), ("versus", "Two cabinets, joined")] {
            let r = SwitchRow(name) { [unowned self] v in
                if now.cabinet[k] ?? false != v { now.cabinet[k] = v; Machine.shared.host?.send { _ = try? $0.command("switches", ["cabinet": [k: v]]) } }
            }
            levers.append((k, r))
            cabinet.add(r)
        }
        settings.keep(self)
        poll(settings, { 700 }, { { s in Self.read(s.object("switches")) } }) { [unowned self] (n: Now) in show(n) }
    }

    private func show(_ n: Now) {
        now = n
        let names = n.settings.map { "\($0.id) \($0.name) \($0.choices) \($0.kind) \($0.most)" }
        if names != shown || rows.isEmpty {
            shown = names
            rows.forEach(settings.remove)
            showing = []
            rows = n.settings.isEmpty ? [ActionRow("It hasn’t any.")] : n.settings.map(row)
            rows.forEach(settings.add)
        }
        for (s, put) in zip(n.settings, showing) { put(s.value) }
        for l in levers { l.row.isOn = n.cabinet[l.key] ?? false }
        rows.forEach { gtk_widget_set_sensitive($0.widget, n.canChange || n.settings.isEmpty ? 1 : 0) }
        adw_preferences_group_set_description(cast(settings.widget), n.canChange || n.settings.isEmpty ? "Changing one switches the machine off and on." : "They can be changed once the game’s started.")
    }
    private func row(_ s: Setting) -> Widget {
        if !s.choices.isEmpty {
            let r = ComboRow(s.name.capitalized, items: s.choices.map(\.capitalized), selected: s.value) { [unowned self] in set(s.id, $0) }
            showing.append { r.selected = $0 }
            return r
        }
        if s.kind == "time" {
            let r = ActionRow(s.name.capitalized), l = Label("", style: "dim-label", "numeric")
            showing.append { l.text = String(format: "%X:%02X", $0 >> 8, $0 & 255) }
            return r.suffix(l)
        }
        let r = SpinRow(s.name.capitalized, value: Double(s.value), range: 0...Double(max(s.most, 1))) { [unowned self] in set(s.id, Int($0)) }
        showing.append { r.value = Double($0) }
        return r
    }
    private func set(_ id: Int, _ v: Int) {
        guard let i = now.settings.firstIndex(where: { $0.id == id }), now.settings[i].value != v else { return }
        now.settings[i].value = v
        Machine.shared.host?.send { _ = try? $0.command("switches", ["settings": ["\(id)": v]]) }
    }
}
