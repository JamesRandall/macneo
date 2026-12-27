import GameController
import NeoKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Machine", systemImage: "arcade.stick.console") { MachineSettings() }
            Tab("Picture & Sound", systemImage: "tv") { PictureSettings() }
            Tab("Controllers", systemImage: "gamecontroller") { ControllerSettings() }
        }
        .frame(width: 580)
    }
}

private struct GeneralSettings: View {
    @State private var s = AppSettings.shared
    @AppStorage(LaunchScreen.key, store: AppSettings.store) private var launch = LaunchScreen.preference
    var body: some View {
        Form {
            Picker("When MacNeo opens, show", selection: $launch) { ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) } }
            Section("Running") {
                Toggle(isOn: $s.rewindEnabled) { Text("Rewind"); Text("Keeps the last minute, to go back to and for the debugger’s backwards steps.") }.onChange(of: s.rewindEnabled) { Machine.shared.optionsChanged() }
                Toggle("Pause when MacNeo’s in the background", isOn: $s.pauseInBackground)
            }
            Section("AI Agents") {
                Toggle(isOn: $s.servesAgents) { Text("Let agents attach"); Text("Programs on this Mac, run by you, can work the console with MCP. Changes when MacNeo next opens.") }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

/// Which machine it is, and what starts it up.
struct MachineSettings: View {
    @State private var s = AppSettings.shared
    @State private var lists: [[AppSettings.BIOS]] = [[], []]
    @State private var note: String?
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                Picker(selection: $s.machine) { Text("At home (AES)").tag("home"); Text("In an arcade (MVS)").tag("arcade") } label: { Text("Machine"); Text("The same games, but in an arcade they want coins.") }
                Picker("Region", selection: $s.region) { Text("Up to MacNeo").tag("auto"); Text("America").tag("america"); Text("Europe").tag("europe"); Text("Japan").tag("japan") }
            } header: { Text("The Console") } footer: { Text("Games look at where they are: some change their names, their words or how much blood there is. Changing either starts the game again.").foregroundStyle(.secondary) }
            Section {
                picker("At home", $s.homeBIOS, lists[0])
                picker("In an arcade", $s.arcadeBIOS, lists[1])
                HStack {
                    Button("Add a BIOS…") { choose() }
                    Button("Show in Finder") { NSWorkspace.shared.open(AppSettings.biosFolder) }
                    Spacer()
                    if let error { Text(error).foregroundStyle(.red) } else if let note { Text(note).foregroundStyle(.secondary) }
                }
            } header: { Text("BIOS") } footer: {
                Text("MacNeo’s own is free, and written for it: it starts games, takes the coins and keeps the scores. Some games may want SNK’s, which MacNeo can’t include. If you have the machine, you can copy its BIOS to a file and add it here: 128K, or a ZIP of several.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
        .onAppear { list() }
        .onChange(of: [s.machine, s.region, s.homeBIOS, s.arcadeBIOS]) { Machine.shared.machineChanged() }
        .dropDestination(for: URL.self) { u, _ in u.first.map(add); return true }
    }
    private func picker(_ name: String, _ which: Binding<String>, _ l: [AppSettings.BIOS]) -> some View {
        Picker(name, selection: which) {
            Text("MacNeo’s own").tag("")
            ForEach(l) { b in Text("\(b.name) (\(b.file))").tag(b.file) }
        }
    }
    private func list() { lists = [s.bioses(arcade: false), s.bioses(arcade: true)] }
    private func choose() {
        let p = NSOpenPanel()
        p.message = "Choose a Neo Geo’s BIOS: a 128K file, or a ZIP with some in"
        if p.runModal() == .OK, let u = p.url { add(u) }
    }
    private func add(_ u: URL) {
        do { note = "Added: \(try s.addBIOS(u))"; error = nil; list() } catch { self.error = error.localizedDescription }
    }
}

struct PictureSettings: View {
    @State private var s = AppSettings.shared
    var body: some View {
        Form {
            Section("Picture") {
                Picker("Style", selection: $s.displayStyle) { ForEach(DisplayStyle.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                Toggle(isOn: $s.squarePixels) { Text("Square pixels"); Text("Otherwise they’re very slightly wide, as they were on a television.") }
            }
            Section("Sound") {
                Slider(value: $s.volume, in: 0...1) { Text("Volume") } minimumValueLabel: { Image(systemName: "speaker") } maximumValueLabel: { Image(systemName: "speaker.wave.3") }
                    .onChange(of: s.volume) { Machine.shared.applyVolume() }
                Toggle("Mute", isOn: $s.muted).onChange(of: s.muted) { Machine.shared.applyVolume() }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

struct ControllerSettings: View {
    @State private var s = AppSettings.shared
    @State private var waiting: KeyAction?
    @State private var monitor: Any?
    @State private var connected: [String] = []
    private let columns = [GridItem(.flexible(), spacing: 20), GridItem(.flexible())]

    var body: some View {
        Form {
            Section {
                ForEach(0..<2) { i in
                    Picker("Port \(i + 1)", selection: $s.ports[i]) { ForEach([PortDevice.pad, .none]) { Text($0.name).tag($0) } }
                        .onChange(of: s.ports[i]) { InputCenter.shared.update() }
                }
                LabeledContent("Connected", value: connected.isEmpty ? "None: the keyboard is player 1" : connected.joined(separator: ", "))
            } header: { Text("Controllers") } footer: { Text("On a controller the four buttons are A, B, C and D, from the bottom one round; the left trigger’s a coin. Any controller that works with your Mac works here: the first is player 1, the second player 2.").foregroundStyle(.secondary) }
            Section {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(KeyAction.allCases) { a in
                        HStack {
                            Text(a.name)
                            Spacer()
                            Button(waiting == a ? "Press a key…" : keys(a)) { wait(a) }.frame(minWidth: 90).foregroundStyle(waiting == a ? Color.accentColor : .primary)
                        }.font(.callout)
                    }
                }
            } header: { HStack { Text("Keyboard"); Spacer(); Button("Restore Defaults") { s.keyMap = KeyAction.standard } } } footer: { Text("Delete clears a key.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped).frame(height: 520)
        .onAppear { list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in list() }
        .onDisappear { stop() }
    }
    private func list() { connected = GCController.controllers().map { $0.vendorName ?? "Controller" } }
    private func keys(_ a: KeyAction) -> String {
        let k = s.keyMap.filter { $0.value == a }.keys.sorted().map(KeyAction.keyName)
        return k.isEmpty ? "—" : k.joined(separator: ", ")
    }
    private func wait(_ a: KeyAction) {
        stop()
        waiting = a
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            if e.type == .flagsChanged, e.modifierFlags.isDisjoint(with: [.shift, .control, .option]) { return e }
            var m = s.keyMap.filter { $0.value != a }
            if e.keyCode != 51 { m[e.keyCode] = a }
            if e.keyCode != 53 { s.keyMap = m }
            stop()
            return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; waiting = nil }
}
