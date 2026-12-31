import NeoKit
import CGtk
import Foundation

@MainActor
enum SettingsWindow {
    private static var s: AppSettings { .shared }
    private static var m: Machine { .shared }
    private(set) static var open: Dialog?

    static func show(_ page: String = "general") {
        if open != nil { return }
        let pages = ViewStack().add(general(), name: "general", title: "General", icon: "preferences-system-symbolic").add(machine(), name: "machine", title: "Machine", icon: "applications-games-symbolic")
            .add(picture(), name: "picture", title: "Picture & Sound", icon: "video-display-symbolic").add(controllers(), name: "controllers", title: "Controllers", icon: "input-gaming-symbolic")
        pages.visible = page
        let d = Dialog(title: "Preferences", content: ToolbarView(content: pages).top(HeaderBar(title: pages.switcher(narrow: true))), width: 740, height: 620)
        open = d
        d.onClosed { open = nil }
        d.present(over: Ask.parent)
    }

    /// A switch for a setting, that follows it wherever it's changed.
    static func toggle(_ title: String, _ about: String? = nil, _ path: ReferenceWritableKeyPath<AppSettings, Bool>, _ then: @escaping () -> Void = {}) -> SwitchRow {
        let r = SwitchRow(title, subtitle: about, isOn: s[keyPath: path]) { if s[keyPath: path] != $0 { s[keyPath: path] = $0; then() } }
        r.track { r.isOn = s[keyPath: path] }
        return r
    }
    static func pick<T: Equatable>(_ title: String, _ about: String? = nil, _ all: [(T, String)], _ path: ReferenceWritableKeyPath<AppSettings, T>, _ then: @escaping () -> Void = {}) -> ComboRow {
        let r = ComboRow(title, subtitle: about, items: all.map(\.1), selected: all.firstIndex { $0.0 == s[keyPath: path] } ?? 0) { if s[keyPath: path] != all[$0].0 { s[keyPath: path] = all[$0].0; then() } }
        linux_preferences_combo_row_full_labels(cast(r.widget))
        r.track { r.selected = all.firstIndex { $0.0 == s[keyPath: path] } ?? 0 }
        return r
    }
    private static func general() -> Widget {
        let all = LaunchScreen.allCases
        return PreferencesPage {
            PreferencesGroup {
                ComboRow("When \(App.name) opens, show", items: all.map(\.title), selected: all.firstIndex(of: LaunchScreen.preference) ?? 0) { AppSettings.store.set(all[$0].rawValue, forKey: LaunchScreen.key) }
                Updates.row()
            }
            PreferencesGroup(title: "Running") {
                toggle("Rewind", "Keeps the last minute, to go back to and for the debugger’s backwards steps.", \.rewindEnabled) { m.optionsChanged() }
                toggle("Pause when \(App.name)’s in the background", nil, \.pauseInBackground)
            }
            PreferencesGroup(title: "AI Agents") {
                toggle("Let agents attach", "Programs on this computer, run by you, can work the console with MCP. Changes when \(App.name) next opens.", \.servesAgents)
            }
        }
    }

    /// Which machine it is, and what starts it up.
    private static func machine() -> Widget {
        let changed = { m.machineChanged() }
        let bios = PreferencesGroup(title: "BIOS", description: "\(App.name)’s own is free, and written for it: it starts games, takes the coins and keeps the scores. Some games may want SNK’s, which \(App.name) can’t include. If you have the machine, you can copy its BIOS to a file and add it here: 128K, or a ZIP of several.")
        let own = "\(App.name)’s own"
        func picker(_ title: String, arcade: Bool, _ path: ReferenceWritableKeyPath<AppSettings, String>) -> (row: ComboRow, list: () -> Void) {
            // (While its list's changed it says the first of them's chosen.)
            var files = [""], settling = false
            let r = ComboRow(title, items: [own]) { if !settling, files.indices.contains($0), s[keyPath: path] != files[$0] { s[keyPath: path] = files[$0]; changed() } }
            linux_preferences_combo_row_full_labels(cast(r.widget))
            return (r, {
                let all = s.bioses(arcade: arcade), chosen = s[keyPath: path]
                files = [""] + all.map(\.file)
                settling = true
                r.setItems([own] + all.map { "\($0.name) (\($0.file))" }, selected: files.firstIndex(of: chosen) ?? 0)
                settling = false
            })
        }
        let home = picker("At home", arcade: false, \.homeBIOS), arcade = picker("In an arcade", arcade: true, \.arcadeBIOS)
        let note = ActionRow("").visible(false)
        func add(_ u: URL) {
            let before = [s.homeBIOS, s.arcadeBIOS]
            do {
                note.setTitle("Added: \(try s.addBIOS(u))")
                note.removeStyle("error")
                home.list(); arcade.list()
                if before != [s.homeBIOS, s.arcadeBIOS] { changed() }
            } catch { note.setTitle(error.localizedDescription); note.style("error") }
            note.isVisible = true
        }
        for r in [home.row, arcade.row, note,
                  ButtonRow("Add a BIOS…", icon: "list-add-symbolic") { Platform.choose([], "Choose a Neo Geo’s BIOS: a 128K file, or a ZIP with some in", add) },
                  ButtonRow("Show in Files") { Platform.open(AppSettings.biosFolder) }] as [Widget] { bios.add(r) }
        home.list(); arcade.list()
        let page = PreferencesPage {
            PreferencesGroup(title: "The Console", description: "Games look at where they are: some change their names, their words or how much blood there is. Changing either starts the game again.") {
                pick("Machine", "The same games, but in an arcade they want coins.", [("home", "At home (AES)"), ("arcade", "In an arcade (MVS)")], \.machine, changed)
                pick("Region", nil, [("auto", "Up to \(App.name)"), ("america", "America"), ("europe", "Europe"), ("japan", "Japan")], \.region, changed)
            }
            bios
        }
        page.onDropFiles { u, _, _ in u.first.map(add); return true }
        return page
    }

    private static func picture() -> Widget {
        let volume = Scale(value: s.volume, range: 0...1, step: 0.05) { s.volume = $0; m.applyVolume() }.drawValue(false).size(width: 240).accessibleLabel("Volume")
        return PreferencesPage {
            PreferencesGroup(title: "Picture") {
                pick("Style", nil, DisplayStyle.allCases.map { ($0, $0.name) }, \.displayStyle)
                toggle("Square pixels", "Otherwise they’re very slightly wide, as they were on a television.", \.squarePixels)
            }
            PreferencesGroup(title: "Sound") {
                ActionRow("Volume").suffix(volume)
                toggle("Mute", nil, \.muted) { m.applyVolume() }
            }
        }
    }

    private static func port(_ i: Int) -> Widget {
        let all: [PortDevice] = [.pad, .none]
        let r = ComboRow("Port \(i + 1)", items: all.map(\.name), selected: all.firstIndex(of: s.ports[i]) ?? 0) { if s.ports[i] != all[$0] { s.ports[i] = all[$0]; InputCenter.shared.update() } }
        r.track { r.selected = all.firstIndex(of: s.ports[i]) ?? 0 }
        return r
    }
    private static func controllers() -> Widget {
        let connected = ActionRow("Connected")
        connected.track { let n = InputCenter.shared.names; connected.subtitle = n.isEmpty ? "None: the keyboard is player 1" : n.joined(separator: ", ") }
        return PreferencesPage {
            PreferencesGroup(title: "Controllers", description: "On a controller the four buttons are A, B, C and D, from the bottom one round; the left trigger’s a coin. Any controller that works with your computer works here: the first is player 1, the second player 2.") { port(0); port(1); connected }
            PreferencesGroup(title: "Keyboard", description: "Click a key to change it. Backspace clears it, and Esc leaves it as it was.") { KeyRows.make(KeyAction.allCases) }.headerSuffix(Button("Restore Defaults") { s.keyMap = KeyAction.standard }.style("flat"))
        }
    }
}

/// Which keys do what, to change.
@MainActor
enum KeyRows {
    private static var s: AppSettings { .shared }
    static func make(_ all: [KeyAction]) -> [Widget] { all.map(row) }
    private static func row(_ a: KeyAction) -> Widget {
        let b = Button().align(vertical: GTK_ALIGN_CENTER).size(width: 130)
        var waiting = false
        func label() {
            let k = s.keyMap.filter { $0.value == a }.keys.sorted().map(KeyAction.keyName)
            b.label = waiting ? "Press a key…" : k.isEmpty ? "—" : k.joined(separator: ", ")
        }
        b.track { label() }
        b.onClicked { waiting = true; b.grabFocus(); label() }
        let keys = KeyController()
        keys.phase(GTK_PHASE_CAPTURE)
        keys.onPressed { _, code, _ in
            guard waiting, let k = PCKeys.macCode(code) else { return false }
            waiting = false
            var m = s.keyMap.filter { $0.value != a }
            if k != 51 { m[k] = a }
            if k != 53 { s.keyMap = m }
            label()
            return true
        }
        b.add(keys)
        let focus = FocusController()
        focus.onLeave { waiting = false; label() }
        b.add(focus)
        return ActionRow(a.name).suffix(b)
    }
}
