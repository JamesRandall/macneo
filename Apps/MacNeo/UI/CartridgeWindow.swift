import NeoKit
import SwiftUI

/// What's in the slot: what's known of the cartridge, what it's kept, and the switches in an arcade machine.
struct CartridgeWindow: View {
    @State private var machine = Machine.shared
    @State private var clearing = false

    var body: some View {
        Group {
            if let c = machine.cartridge {
                let j = c.json, z = j["sizes"] as? JSON ?? [:], n = { (k: String) in z[k] as? Int ?? 0 }
                Form {
                    Section("Cartridge") {
                        LabeledContent("Title", value: words(j["title"]).isEmpty ? machine.title : words(j["title"]))
                        if !words(j["maker"]).isEmpty { LabeledContent("Made by", value: [words(j["maker"]), (j["year"] as? Int).flatMap { $0 > 0 ? String($0) : nil } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")) }
                        LabeledContent("Number", value: words(j["ngh"]))
                        if !words(j["set"]).isEmpty { LabeledContent("Set", value: words(j["set"])) }
                        LabeledContent("File") { Button(c.url.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([c.url]) }.buttonStyle(.link).help("Show in Finder") }
                    }
                    if machine.isArcade { ArcadeSwitches() }
                    Section("Inside") {
                        LabeledContent("Program", value: "\(size(n("program"))), \(words(j["layout"]).lowercased())")
                        LabeledContent("Sprites", value: size(n("sprites")))
                        LabeledContent("Fix tiles", value: size(n("fix")))
                        LabeledContent("Samples", value: size(n("samples")))
                        LabeledContent("Sound program", value: size(n("sound")))
                        if let f = j["files"] as? [JSON], !f.isEmpty {
                            DisclosureGroup("\(f.count) files") { ForEach(Array(f.enumerated()), id: \.offset) { _, f in LabeledContent(words(f["name"]), value: words(f["is"])) } }
                        }
                    }
                    Section {
                        LabeledContent("Kept in", value: machine.ramURL(c.url).lastPathComponent)
                        HStack {
                            Button("Save a Copy…") { machine.exportRAM() }
                            Button("Save the Card…") { machine.exportCard() }
                            Button("Load…") { machine.importRAM() }
                            Spacer()
                            Button("Clear…", role: .destructive) { clearing = true }
                        }
                    } header: { Text("Memory Card and Saves") } footer: {
                        Text("Each game has a memory card of its own, and an arcade machine’s memory, with its scores and settings. They’re written as the game does it, and put back when it’s next played.").foregroundStyle(.secondary)
                    }
                    Section("Machine") {
                        LabeledContent("Now in", value: "\(machine.isArcade ? "An arcade" : "A home"), in \(machine.country.capitalized)")
                        LabeledContent("BIOS", value: machine.biosName)
                    }
                }.formStyle(.grouped)
            } else {
                ContentUnavailableView("No cartridge", systemImage: "arcade.stick", description: Text("Put one in, and this is where to see what’s inside it."))
            }
        }
        .frame(minWidth: 480, minHeight: 420)
        .navigationTitle(machine.isOn ? machine.title : "Cartridge")
        .toolbar { Button { NSWorkspace.shared.open(Machine.savesFolder) } label: { Label("Saves Folder", systemImage: "folder") }.help("Show every game’s saves in the Finder") }
        .confirmationDialog("Clear what this game has saved?", isPresented: $clearing) { Button("Clear", role: .destructive) { machine.clearRAM() } } message: { Text("Its memory card and its arcade scores are lost, and it’s switched off and on. This can’t be undone.") }
    }
    private func words(_ v: Any?) -> String { (v as? String ?? "").trimmingCharacters(in: .whitespaces) }
    private func size(_ n: Int) -> String { n == 0 ? "None" : Int64(n).formatted(.byteCount(style: .memory)) }
}

/// The game's own settings, and the switches on the arcade machine's board.
struct ArcadeSwitches: View {
    struct Setting: Identifiable, Sendable { var id: Int, name: String, choices: [String], kind: String, most: Int, value: Int }
    struct Now: Sendable { var settings: [Setting] = [], cabinet: [String: Bool] = [:], canChange = false }
    @State private var now = Now()

    nonisolated static func read(_ j: JSON) -> Now {
        Now(settings: (j["settings"] as? [JSON] ?? []).map { s in
            Setting(id: s["number"] as? Int ?? 0, name: (s["name"] as? String ?? "").trimmingCharacters(in: .whitespaces), choices: (s["choices"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }, kind: s["kind"] as? String ?? "", most: s["most"] as? Int ?? 0, value: s["value"] as? Int ?? 0)
        }, cabinet: j["cabinet"] as? [String: Bool] ?? [:], canChange: j["canChange"] as? Bool ?? false)
    }

    var body: some View {
        Section {
            if now.settings.isEmpty { Text("It hasn’t any.").foregroundStyle(.secondary) }
            ForEach(now.settings) { s in
                if s.choices.isEmpty {
                    LabeledContent(s.name.capitalized) { Stepper(s.kind == "time" ? String(format: "%X:%02X", s.value >> 8, s.value & 255) : "\(s.value)", value: Binding(get: { s.value }, set: { set(s, $0) }), in: 0...max(s.most, 1)).disabled(s.kind == "time") }
                } else {
                    Picker(s.name.capitalized, selection: Binding(get: { s.value }, set: { set(s, $0) })) { ForEach(Array(s.choices.enumerated()), id: \.offset) { i, c in Text(c.capitalized).tag(i) } }
                }
            }.disabled(!now.canChange)
        } header: { Text("The Game’s Settings") } footer: { Text(now.canChange || now.settings.isEmpty ? "Changing one switches the machine off and on." : "They can be changed once the game’s started.").foregroundStyle(.secondary) }
            .polling(.milliseconds(700), { s in Self.read(s.object("switches")) }, { now = $0 })
        Section("Inside the Cabinet") {
            lever("free", "Free play")
            lever("freeze", "Freeze the picture")
            lever("settings", "Start in the BIOS’s own settings")
            lever("versus", "Two cabinets, joined")
        }
    }
    private func lever(_ k: String, _ name: String) -> some View {
        Toggle(name, isOn: Binding(get: { now.cabinet[k] ?? false }, set: { v in now.cabinet[k] = v; Machine.shared.host?.send { _ = try? $0.command("switches", ["cabinet": [k: v]]) } }))
    }
    private func set(_ s: Setting, _ v: Int) {
        if let i = now.settings.firstIndex(where: { $0.id == s.id }) { now.settings[i].value = v }
        Machine.shared.host?.send { _ = try? $0.command("switches", ["settings": ["\(s.id)": v]]) }
    }
}
