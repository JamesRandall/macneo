import NeoKit
import SwiftUI

/// Everything inside: the picture and what changes on its way down, the
/// sound, and how many sprites there are to a line.
struct ChipsWindow: View {
    enum Tab: String, CaseIterable, Identifiable { case raster = "Raster", sound = "Sound", sprites = "Sprites", everything = "The Rest"; var id: Self { self } }
    @State private var machine = Machine.shared
    @State private var tab: Tab
    init(tab: Tab = .raster) { _tab = State(initialValue: tab) }
    private var d: DebuggerModel { machine.debugger }

    var body: some View {
        let _ = d.hardwareNumber
        Group {
            switch tab {
            case .raster: RasterView(h: d.hardware)
            case .sound: SoundView(h: d.hardware)
            case .sprites: SpritesView(h: d.hardware)
            case .everything:
                ScrollView { HStack(alignment: .top, spacing: 40) { PictureRows(h: d.hardware); VStack(alignment: .leading, spacing: 16) { TimerRows(h: d.hardware); InterruptRows(h: d.hardware) } }.padding(20) }
            }
        }
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .navigationTitle("Hardware")
        .navigationSubtitle(machine.isOn ? machine.paused ? "Paused" : "Running" : "The console’s off")
        .toolbar { ToolbarItem(placement: .principal) { Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) } }
        .onAppear { d.watchers += 1; d.wantsHardware += 1; d.refresh() }
        .onDisappear { d.watchers -= 1; d.wantsHardware -= 1 }
        .disabled(!machine.isOn)
    }
}

/// Asks for something again and again, while it's looked at.
struct Polling<T: Sendable>: ViewModifier {
    let every: Duration
    let ask: @Sendable (Neo) throws -> T
    let take: (T) -> Void
    func body(content: Content) -> some View {
        content.task(id: Machine.shared.consoles) {
            while !Task.isCancelled {
                if let v = try? await Machine.shared.host?.answer(ask), !Task.isCancelled { take(v) }
                try? await Task.sleep(for: every)
            }
        }
    }
}
extension View {
    func polling<T: Sendable>(_ every: Duration, _ ask: @escaping @Sendable (Neo) throws -> T, _ take: @escaping (T) -> Void) -> some View { modifier(Polling(every: every, ask: ask, take: take)) }
}

private func part(_ h: JSON, _ k: String) -> JSON { h[k] as? JSON ?? [:] }
private func names(_ v: Any?) -> String { let l = v as? [String] ?? []; return l.isEmpty ? "none" : l.joined(separator: ", ") }
private func yes(_ v: Any?) -> Bool { v as? Bool ?? false }

/// What a write to the picture's chip changes, going by which part of video memory it's in.
private enum WriteKind: String, CaseIterable {
    case colour = "Colours", place = "Places and sizes", tile = "Sprites’ tiles", fix = "Fix layer", timer = "Timer", mode = "Switches"
    init(_ r: Int, _ address: Int) {
        self = switch r {
        case 0: .colour
        case 1: address >= 0x8000 ? .place : address >= 0x7000 ? .fix : .tile
        case 3: .timer
        default: .mode
        }
    }
    var colour: Color { switch self { case .colour: .yellow; case .place: .cyan; case .tile: .orange; case .fix: .green; case .timer: .white; case .mode: .pink } }
}

/// The last frame, with a dot wherever a register was written.
private struct RasterView: View {
    let h: JSON
    struct Write: Identifiable, Sendable { var id: Int, line: Int, dot: Int, register: Int, address: Int, name: String, value: Int }
    struct Shot: Sendable { var image: CGImage?, width: Int, height: Int, writes: [Write], total: Int }
    @State private var shot: Shot?
    @State private var dots = 1.0
    @State private var selection: Int?
    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        if let s = shot, let i = s.image {
                            Image(decorative: i, scale: 1).resizable().interpolation(.none)
                            Canvas { c, size in
                                let (x, y) = (size.width / Double(max(1, s.width)), size.height / Double(s.height))
                                for w in s.writes where w.line < s.height {
                                    // (Those at the right-hand side are between the lines.)
                                    let r = w.id == selection ? 6.0 : 2.5, px = Double(w.dot) * x - r
                                    c.fill(Path(ellipseIn: CGRect(x: px, y: (Double(w.line) + 0.5) * y - r, width: r * 2, height: r * 2)), with: .color(WriteKind(w.register, w.address).colour))
                                }
                            }.opacity(dots)
                        }
                    }.frame(width: g.size.width, height: g.size.height)
                }.aspectRatio(Picture().aspect, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
                HStack {
                    ForEach(WriteKind.allCases, id: \.self) { k in Label { Text(k.rawValue) } icon: { Circle().fill(k.colour).frame(width: 9, height: 9) }.font(.caption) }
                    Spacer()
                    Slider(value: $dots, in: 0...1) { Text("Dots") }.frame(width: 150)
                }.padding(10)
            }.frame(minWidth: 460, maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    LayerSwitches()
                    Text("\(shot?.total ?? 0) writes to the picture’s chip last frame").font(.caption).foregroundStyle(.secondary)
                }.padding(12)
                Table(shot?.writes ?? [], selection: $selection) {
                    TableColumn("Line, dot") { w in Text("\(w.line), \(w.dot)").monospacedDigit() }.width(70)
                    TableColumn("What") { w in Text(w.name) }.width(98)
                    TableColumn("Value") { w in Text(String(format: "$%04X", w.value)).monospaced() }.width(48)
                    TableColumn("At") { w in Text(w.register < 2 ? String(format: "$%04X", w.address) : "").monospaced().foregroundStyle(.secondary) }.width(48)
                }
            }.frame(minWidth: 280, idealWidth: 310, maxWidth: 380)
        }
        .polling(.milliseconds(200), { s in
            let l = s.object("picture_log", ["max": 3000]), p = s.picture()
            let w = (l["changes"] as? [JSON] ?? []).enumerated().map { i, w in
                Write(id: i, line: w["line"] as? Int ?? 0, dot: w["dot"] as? Int ?? 0, register: w["register"] as? Int ?? 0, address: w["address"] as? Int ?? 0, name: w["name"] as? String ?? "", value: w["value"] as? Int ?? 0)
            }
            return Shot(image: p.image, width: p.width, height: p.height, writes: w, total: l["total"] as? Int ?? w.count)
        }, { shot = $0 })
        .onDisappear { Machine.shared.host?.send { _ = try? $0.command("options", ["logPicture": false]) } }
    }
}

/// The two layers, to take away and put back.
struct LayerSwitches: View {
    @State private var machine = Machine.shared
    var body: some View {
        ChipGroup("Layers") {
            HStack(spacing: 5) {
                ForEach(Array(["Sprites", "Fix Layer"].enumerated()), id: \.offset) { i, n in
                    let off = machine.hiddenLayers >> i & 1 == 1
                    Button { machine.hide(layers: machine.hiddenLayers ^ 1 << i) } label: { Text(n).font(.caption.bold()).strikethrough(off).foregroundStyle(off ? .red : .primary).padding(.horizontal, 6).padding(.vertical, 4).background(.quaternary, in: RoundedRectangle(cornerRadius: 5)) }
                        .buttonStyle(.plain).help(off ? "Draw \(n) again" : "Don’t draw \(n)")
                }
            }
        }
    }
}

struct PictureRows: View {
    let h: JSON
    var body: some View {
        let p = part(h, "picture"), s = part(h, "sprites"), a = part(p, "animation")
        ChipGroup("The Picture") {
            ChipRow("Line, dot", "\(p["line"] ?? 0) of \(p["lines"] ?? 0), \(p["dot"] ?? 0)")
            ChipRow("Raster counter", String(format: "$%03X", p["raster"] as? Int ?? 0))
            ChipRow("Frame", "\(p["frame"] ?? 0)")
            ChipRow("Palettes", "bank \(p["paletteBank"] ?? 0)")
            ChipRow("Shadow", yes(p["shadow"]) ? "on: all of it’s darker" : "off")
            HStack {
                Text("Backdrop").foregroundStyle(.secondary)
                Spacer()
                let c = Int(u32(p["backdropColour"]))
                RoundedRectangle(cornerRadius: 3).fill(colour((c & 0xFF) << 16 | c & 0xFF00 | c >> 16 & 0xFF)).frame(width: 26, height: 13)
            }.font(.callout)
            ChipRow("Fix tiles", "the \(p["fixFrom"] ?? "")’s")
            ChipRow("Sprites", "\(s["shown"] ?? 0) of \(s["limit"] ?? 0)\(yes(s["tooMany"]) ? ", too many on a line" : "")")
            ChipRow("Animation", yes(a["stopped"]) ? "stopped" : "step \(a["count"] ?? 0), every \(a["every"] ?? 0) frame\(a["every"] as? Int == 1 ? "" : "s")")
            ChipRow("Video address", String(format: "$%04X, adding %d", p["address"] as? Int ?? 0, Int(Int16(truncatingIfNeeded: p["modulo"] as? Int ?? 0))))
        }
    }
}

private struct TimerRows: View {
    let h: JSON
    var body: some View {
        let t = part(h, "timer"), m = part(h, "machine")
        ChipGroup("The Raster Timer") {
            ChipRow("Interrupts", yes(t["on"]) ? "on" : "off")
            ChipRow("To go", "\(t["left"] ?? 0) dots")
            ChipRow("Set to", "\(t["reload"] ?? 0)")
            ChipRow("Set again", [yes(t["onWrite"]) ? "when written" : "", yes(t["onFrame"]) ? "each frame" : "", yes(t["onZero"]) ? "when it runs out" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
        }
        ChipGroup("The Machine") {
            ChipRow("It’s", "\(yes(m["arcade"]) ? "an arcade’s" : "for the home"), from \((m["country"] as? String ?? "").capitalized)")
            ChipRow("Vectors", "the \(m["vectors"] ?? "")’s")
            if let b = m["bank"] as? Int { ChipRow("Program bank", String(format: "$%06X", b)) }
            ChipRow("Watchdog", "\(Int((m["watchdog"] as? Double ?? 0) * 100))% left\((m["restarts"] as? Int ?? 0) > 0 ? ", bitten \(m["restarts"] ?? 0) times" : "")")
            ChipRow("Memory card", yes(m["cardLocked"]) ? "locked" : "open")
            if yes(m["arcade"]) {
                ChipRow("Backup memory", yes(m["backupLocked"]) ? "locked" : "open")
                ChipRow("LED numbers", (m["credits"] as? [String] ?? []).joined(separator: " "))
            }
        }
    }
}

struct InterruptRows: View {
    let h: JSON
    var body: some View {
        let i = part(h, "interrupts"), z = part(h, "z80")
        ChipGroup("Interrupts") {
            ChipRow("Each picture", yes(i["verticalWaiting"]) ? "waiting" : "seen to")
            ChipRow("Timer", yes(i["timerWaiting"]) ? "waiting" : "seen to")
            if yes(i["resetWaiting"]) { ChipRow("Reset", "waiting") }
        }
        ChipGroup("The Z80") {
            ChipRow("Now", yes(z["halted"]) ? "waiting for an interrupt" : "running")
            ChipRow("Its program", "the \(z["from"] ?? "")’s")
            ChipRow("Last told", String(format: "$%02X%@", z["command"] as? Int ?? 0, yes(z["asked"]) ? ", and hasn’t looked" : ""))
            ChipRow("Said back", String(format: "$%02X", z["reply"] as? Int ?? 0))
            if let b = z["banks"] as? [Int] { ChipRow("Banks", b.map { String(format: "%05X", $0) }.joined(separator: " ")) }
        }
        ChipGroup("Controllers") {
            ForEach(Array((h["pads"] as? [JSON] ?? []).enumerated()), id: \.offset) { n, p in ChipRow("Port \(n + 1)", p["kind"] as? String == "none" ? "nothing in it" : names(p["buttons"])) }
        }
    }
}

/// The fourteen voices, to look at and to silence.
struct VoicesView: View {
    let h: JSON
    var compact = false
    private static let short = ["F1", "F2", "F3", "F4", "S1", "S2", "S3", "A1", "A2", "A3", "A4", "A5", "A6", "B"]
    static func tint(_ kind: String) -> Color { switch kind { case "fm": Theme.gold; case "ssg": .teal; case "adpcmA": .orange; default: .red } }
    var body: some View {
        let l = part(h, "sound")["voices"] as? [JSON] ?? []
        Text(compact ? "Click a voice to silence it." : "Four of FM, three of the older sort (SSG), six for samples at one pitch, and one for samples at any. Click one to silence it.").font(.caption).foregroundStyle(.secondary)
        HStack(spacing: compact ? 3 : 10) {
            ForEach(Array(l.enumerated()), id: \.offset) { n, v in
                let muted = yes(v["muted"]), kind = v["kind"] as? String ?? "", name = v["name"] as? String ?? ""
                let level = Double(v["level"] as? Int ?? 0) / 1023
                Button { Machine.shared.mute(voices: l.enumerated().reduce(0) { $0 | (yes($1.element["muted"]) ? 1 << $1.offset : 0) } ^ 1 << n) } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                            RoundedRectangle(cornerRadius: 4).fill(muted ? Color.gray : Self.tint(kind)).frame(height: (compact ? 40 : 120) * min(1, max(0, level)))
                        }.frame(height: compact ? 40 : 120)
                        Text(compact ? Self.short[min(n, 13)] : name.replacingOccurrences(of: "ADPCM-", with: "")).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.6).strikethrough(muted).foregroundStyle(muted ? .red : .primary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(name).accessibilityLabel("\(name)\(muted ? ", silenced" : "")")
            }
        }
    }
}

private struct SoundView: View {
    let h: JSON
    struct Voice: Identifiable { var id: Int, d: JSON }
    @State private var channel = 0
    var body: some View {
        let s = part(h, "sound"), all = (s["voices"] as? [JSON] ?? []).enumerated().map { Voice(id: $0, d: $1) }
        let n = { (v: JSON, k: String) in v[k] as? Int ?? 0 }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VoicesView(h: h)
                HStack(alignment: .top, spacing: 40) {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                        GridRow { ForEach(["Voice", "Now", "Pitch", "Side", "With"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
                        Divider()
                        ForEach(all) { v in
                            let side = v.d["volume"] as? [Int] ?? [0, 0], kind = v.d["kind"] as? String ?? "", sample = v.d["sample"] as? [Int] ?? [0, 0]
                            GridRow {
                                Text(v.d["name"] as? String ?? "")
                                Text(v.d["phase"] as? String ?? "")
                                Text("\(Int(v.d["hz"] as? Double ?? 0)) Hz").monospacedDigit()
                                Text(side[0] > 0 ? side[1] > 0 ? "both" : "left" : side[1] > 0 ? "right" : "neither")
                                switch kind {
                                case "fm": Text("algorithm \(n(v.d, "algorithm")), feedback \(n(v.d, "feedback"))")
                                case "ssg": Text([yes(v.d["tone"]) ? "a tone" : "", yes(v.d["noise"]) ? "noise" : "", yes(v.d["enveloped"]) ? "the envelope" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
                                default: Text(String(format: "$%06X to $%06X%@", sample[0], sample[1], yes(v.d["repeats"]) ? ", round and round" : "")).monospacedDigit()
                                }
                            }.font(.callout)
                        }
                    }
                    ChipGroup("All Together") {
                        ChipRow("FM 2", n(s, "special") & 1 != 0 || n(s, "special") & 2 != 0 ? "a pitch for each operator" : "ordinary")
                        ForEach(Array((s["timers"] as? [JSON] ?? []).enumerated()), id: \.offset) { i, t in ChipRow("Timer \(["A", "B"][i & 1])", "\(n(t, "count"))\(yes(t["over"]) ? ", gone off" : "")") }
                        ChipRow("SSG’s noise", "period \(n(s, "noise"))")
                        ChipRow("SSG’s envelope", "period \(n(s, "envelope"))")
                    }.frame(maxWidth: 280)
                }
                ChipGroup("Operators") {
                    Picker("Channel", selection: $channel) { ForEach(0..<4) { Text("FM \($0 + 1)").tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
                    let ops = all.indices.contains(channel) ? all[channel].d["operators"] as? [JSON] ?? [] : []
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                        GridRow { ForEach(["", "Now", "Envelope", "Level", "Multiple", "Detune", "Attack", "Decay", "Sustain", "Release", "With"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
                        ForEach(Array(ops.enumerated()), id: \.offset) { i, o in
                            GridRow {
                                Text("\(i + 1)\(yes(o["heard"]) ? ", heard" : "")").foregroundStyle(yes(o["heard"]) ? Theme.gold : .primary)
                                Text(o["phase"] as? String ?? "")
                                Text("\(n(o, "envelope"))")
                                Text("\(n(o, "level"))")
                                Text(n(o, "multiple") == 0 ? "½" : "\(n(o, "multiple"))")
                                Text("\(n(o, "detune") & 4 != 0 ? "−" : "")\(n(o, "detune") & 3)")
                                Text("\(n(o, "attack"))")
                                Text("\(n(o, "decay"))")
                                Text("\(n(o, "sustain")) to \(n(o, "sustainLevel"))")
                                Text("\(n(o, "release"))")
                                Text([yes(o["tremolo"]) ? "tremolo" : "", n(o, "ssg") & 8 != 0 ? "SSG \(n(o, "ssg") & 7)" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
                            }.font(.callout).monospacedDigit()
                        }
                    }
                }
            }.padding(20)
        }
    }
}

/// How many sprites are on each line, and which are the widest: a line can have 96.
private struct SpritesView: View {
    let h: JSON
    struct Sprite: Identifiable, Sendable { var id: Int, x: Int, y: Int, columns: Int, width: Int, height: Int, across: Int, down: Int }
    @State private var list: [Sprite] = []
    /// (The chip counts them wherever they are across, and even if they've shrunk to nothing.)
    private var lines: [Int] {
        var n = [Int](repeating: 0, count: 224)
        for s in list { for y in s.y..<s.y + s.height { let l = y & 511; if l < 224 { n[l] += s.columns } } }
        return n
    }
    var body: some View {
        let s = part(h, "sprites"), l = lines, most = l.max() ?? 0
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Columns of tiles on each line").font(.headline)
                Canvas { c, size in
                    let row = size.height / 224, wide = size.width / 128
                    for (y, n) in l.enumerated() { c.fill(Path(CGRect(x: 0, y: Double(y) * row, width: Double(n) * wide, height: row + 0.3)), with: .color(n > 96 ? .red : Theme.gold)) }
                    c.fill(Path(CGRect(x: 96 * wide, y: 0, width: 1.5, height: size.height)), with: .color(.red.opacity(0.8)))
                }
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                .accessibilityLabel("A chart of how many sprites are on each line")
                Text("The top of the picture’s at the top. Past the red line, at 96, the chip doesn’t draw any more.").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 18) {
                ChipGroup("Now") {
                    ChipRow("On the screen", "\(s["shown"] ?? 0) of \(s["limit"] ?? 0)")
                    ChipRow("The busiest line has", "\(most)")
                    ChipRow("Last frame", yes(s["tooMany"]) ? "too many on a line" : "they all fitted")
                }
                ChipGroup("The Largest") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                        GridRow { ForEach(["Sprite", "Where", "Size", "Shrunk"], id: \.self) { Text($0).foregroundStyle(.secondary) } }
                        ForEach(list.sorted { $0.width * $0.height > $1.width * $1.height }.prefix(14)) { s in
                            GridRow {
                                Text(s.columns == 1 ? "\(s.id)" : "\(s.id) to \(s.id + s.columns - 1)")
                                Text("\(s.x), \(s.y)")
                                Text("\(s.width)×\(s.height)")
                                Text(s.across == 15 && s.down == 255 ? "no" : "\((s.across + 1) * 100 / 16)%, \((s.down + 1) * 100 / 256)%")
                            }
                        }
                    }.font(.callout).monospacedDigit()
                }
            }.frame(width: 340)
        }
        .padding(20)
        .polling(.milliseconds(200), { s in
            s.list("sprites").filter { $0["visible"] as? Bool == true }.map { d in
                let n = { (k: String) in d[k] as? Int ?? 0 }
                return Sprite(id: n("number"), x: n("x"), y: n("y"), columns: n("columns"), width: n("width"), height: n("height"), across: n("across"), down: n("down"))
            }
        }, { list = $0 })
    }
}
