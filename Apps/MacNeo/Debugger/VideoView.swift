import NeoKit
import SwiftUI

/// Video memory as it is now: the fix layer whole, everybody's tiles, the
/// sprites and the colours.
struct VideoView: View {
    enum Tab: String, CaseIterable, Identifiable { case maps = "Fix Layer", tiles = "Tiles", sprites = "Sprites", colours = "Colours"; var id: Self { self } }
    struct Drawn: Sendable { var image: CGImage?, width = 0, height = 0 }
    struct Sprite: Identifiable, Sendable { var id: Int, x: Int, y: Int, width: Int, height: Int, columns: Int, tile: Int, palette: Int, shrunk: String, flips: String, visible: Bool }
    struct Info: Sendable { var ready = false, fixFrom = "", sprites: [Sprite] = [], one = Drawn(), bank = 0, colours: [Int] = [], raw: [Int] = [] }
    @State private var machine = Machine.shared
    @State private var tab: Tab
    @State private var drawn = Drawn()
    @State private var info = Info()
    @State private var first = 0
    @State private var fix = false
    @State private var palette = 0
    /// Which bank of palettes, if it isn't to be the one in use.
    @State private var bank: Int?
    @State private var zoom = 2.0
    @State private var frame = true
    @State private var selected: Int?
    @State private var chosen = 0
    @State private var at: CGPoint?
    /// The console it last showed.
    @MainActor private(set) static weak var answered: EmulatorHost?
    init(tab: Tab = .maps) { _tab = State(initialValue: tab) }

    private var what: (String, [String: any Sendable]) {
        switch tab {
        case .maps: ("map", [:])
        case .tiles: ("tiles", ["layer": fix ? "fix" : "sprites", "first": first, "palette": palette, "columns": columns, "rows": 32])
        case .sprites: ("sprites", [:])
        case .colours: ("palette", bank.map { ["bank": $0] } ?? [:])
        }
    }
    private var columns: Int { fix ? 32 : 16 }
    private var tileSize: Int { fix ? 8 : 16 }
    /// How many tiles the cartridge has.
    private var tiles: Int {
        let z = machine.cartridge?.json["sizes"] as? JSON
        return max(1, fix ? (z?["fix"] as? Int ?? 0) / 32 : (z?["sprites"] as? Int ?? 0) / 128)
    }

    var body: some View {
        HSplitView {
            Group { if tab == .colours { colours } else { picture } }
                .frame(minWidth: 460, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity).background(Color(white: 0.12))
            side.frame(minWidth: 290, idealWidth: 310, maxWidth: 380)
        }
        .navigationTitle("Video Memory")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .principal) { Picker("Show", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) }
            ToolbarItem { Picker("Zoom", selection: $zoom) { ForEach([0.5, 1, 2, 3, 4], id: \.self) { Text("\($0.formatted())×").tag($0) } } }
            ToolbarItem { Button { copy() } label: { Label("Copy", systemImage: "doc.on.doc") }.help("Copy the picture") }
        }
        .onChange(of: machine.consoles) { (drawn, info, selected, first, palette, bank) = (Drawn(), Info(), nil, 0, 0, nil) }
        .task(id: "\(machine.consoles) \(tab) \(fix) \(first) \(palette) \(bank ?? -1) \(selected ?? -1)") {
            while !Task.isCancelled {
                let (w, a) = what, (n, b) = (tab == .sprites ? selected : nil, bank)
                let h = machine.host
                if let r = try? await h?.answer({ s in (Self.draw(s, w, a), Self.look(s, sprite: n, bank: b)) }) {
                    if Task.isCancelled { return }
                    Self.answered = h
                    (drawn, info) = r
                }
                try? await Task.sleep(for: .milliseconds(machine.paused ? 300 : 100))
            }
        }
        .overlay { if !machine.isOn { ContentUnavailableView("The console’s off", systemImage: "power") } }
    }

    nonisolated private static func draw(_ s: Neo, _ what: String, _ a: [String: any Sendable]) -> Drawn {
        guard let p = s.picture(of: what, a) else { return Drawn() }
        return Drawn(image: CGImage.pixels(p.pixels, width: p.width, height: p.height, alpha: true), width: p.width, height: p.height)
    }
    nonisolated private static func look(_ s: Neo, sprite: Int?, bank: Int?) -> Info {
        let p = s.object("hardware")["picture"] as? JSON ?? [:]
        var i = Info(ready: true, fixFrom: p["fixFrom"] as? String ?? "", bank: bank ?? p["paletteBank"] as? Int ?? 0)
        i.sprites = s.list("sprites").map { d in
            let n = { (k: String) in d[k] as? Int ?? 0 }
            let f = (d["flipX"] as? Bool == true ? "↔" : "") + (d["flipY"] as? Bool == true ? "↕" : "") + (n("animated") > 0 ? "▸" : "")
            return Sprite(id: n("number"), x: n("x"), y: n("y"), width: n("width"), height: n("height"), columns: n("columns"), tile: n("tile"), palette: n("palette"), shrunk: n("across") == 15 && n("down") == 255 ? "" : "\((n("down") + 1) * 100 / 256)%", flips: f, visible: d["visible"] as? Bool ?? false)
        }
        if let sprite, sprite > 0 { i.one = draw(s, "sprite", ["number": sprite]) }
        i.colours = (s.picture(of: "palette", ["bank": i.bank])?.pixels ?? []).map { Int($0 & 0xFF) << 16 | Int($0 & 0xFF00) | Int($0 >> 16 & 0xFF) }
        let hex = Array((s.object("peek", ["space": "palettes", "address": i.bank * 0x2000, "length": 0x2000])["hex"] as? String ?? "").utf8.filter { $0 != 32 })
        let digit = { (c: UInt8) in Int(c > 57 ? (c | 32) - 87 : c - 48) }
        i.raw = stride(from: 0, to: hex.count - 3, by: 4).map { n in (0..<4).reduce(0) { $0 << 4 | digit(hex[n + $1]) } }
        return i
    }

    private var subtitle: String {
        guard machine.isOn else { return "" }
        guard let p = at, tab != .colours else { return info.ready ? "320 × 224" : "" }
        let (x, y) = (Int(p.x), Int(p.y))
        switch tab {
        case .tiles: return String(format: "Tile $%05X", first + y / tileSize * columns + x / tileSize)
        case .sprites: return "Sprite \(y / 64 * 32 + x / 16)"
        default: return "\(x), \(y): column \(x / 8), row \(y / 8)"
        }
    }

    private var picture: some View {
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                if let i = drawn.image { Image(decorative: i, scale: 1).resizable().interpolation(.none).frame(width: Double(drawn.width) * zoom, height: Double(drawn.height) * zoom) }
                // (The top two rows and the bottom two are never seen.)
                if tab == .maps, frame { Rectangle().strokeBorder(.yellow, lineWidth: 1.5).frame(width: 320 * zoom, height: 224 * zoom).offset(y: 16 * zoom).allowsHitTesting(false) }
                if tab == .sprites, let n = selected {
                    let wide = max(1, min(info.sprites.first { $0.id == n }?.columns ?? 1, 32 - n % 32))
                    Rectangle().strokeBorder(.tint, lineWidth: 2).frame(width: Double(wide * 16) * zoom, height: 64 * zoom).offset(x: Double(n % 32 * 16) * zoom, y: Double(n / 32 * 64) * zoom)
                }
            }
            .background(Color(white: 0.2))
            .contentShape(Rectangle())
            .onContinuousHover { if case .active(let p) = $0 { at = CGPoint(x: p.x / zoom, y: p.y / zoom) } else { at = nil } }
            .onTapGesture { p in
                // (One that's stuck to another's part of that.)
                if tab == .sprites { let n = min(381, Int(p.y / zoom) / 64 * 32 + Int(p.x / zoom) / 16); selected = info.sprites.first { ($0.id..<$0.id + $0.columns).contains(n) }?.id ?? n }
            }
            .clipped()
            .padding(16)
        }.defaultScrollAnchor(.topLeading)
    }

    /// All 256 palettes, in four columns: it's a picture, as there are 4096 of them.
    private var colours: some View {
        GeometryReader { g in
            let w = (g.size.width - 40) / 67, h = (g.size.height - 40) / 64
            Canvas { c, _ in
                for (n, v) in info.colours.enumerated() {
                    let column = n / 1024
                    c.fill(Path(CGRect(x: Double(n % 16 + column * 17) * w, y: Double(n / 16 % 64) * h, width: w - 0.5, height: h - 0.5)), with: .color(colour(v)))
                }
                let r = CGRect(x: Double(chosen % 16 + chosen / 1024 * 17) * w, y: Double(chosen / 16 % 64) * h, width: w, height: h)
                c.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: .color(.white), lineWidth: 2)
                c.stroke(Path(r.insetBy(dx: 2.5, dy: 2.5)), with: .color(.black), lineWidth: 1)
            }
            .contentShape(Rectangle())
            .onTapGesture { p in
                let x = Int(p.x / w), y = Int(p.y / h)
                if x % 17 < 16, (0..<67).contains(x), (0..<64).contains(y) { chosen = x / 17 * 1024 + y * 16 + x % 17 }
            }
            .accessibilityLabel("The palettes")
            .padding(20)
        }
    }

    @ViewBuilder private var side: some View {
        switch tab {
        case .maps:
            Form {
                Section {
                    LabeledContent("Tiles", value: "40 × 32")
                    LabeledContent("Kept at", value: "$7000")
                    LabeledContent("Drawn with", value: "the \(info.fixFrom)’s")
                    Toggle("Show what’s on the screen", isOn: $frame)
                }
                Section { LayerSwitches() } footer: { Text("The fix layer’s in front of everything, and never moves: scores and words. All the rest is sprites, even what’s behind.").foregroundStyle(.secondary) }
            }.formStyle(.grouped)
        case .tiles:
            Form {
                Section {
                    Picker("Whose", selection: $fix) { Text("Sprites").tag(false); Text("Fix layer").tag(true) }.pickerStyle(.segmented).onChange(of: fix) { (first, palette) = (0, 0) }
                    LabeledContent("From", value: String(format: "$%05X of $%05X", first, tiles))
                    let page = columns * 32
                    Slider(value: Binding(get: { Double(first / page) }, set: { first = Int($0) * page }), in: 0...Double(max(1, (tiles - 1) / page)), step: 1) { Text("Page") }.disabled(tiles <= page)
                    Stepper("A row", value: $first, in: 0...max(0, tiles - columns), step: columns)
                    Stepper("Palette \(palette)", value: $palette, in: 0...(fix ? 15 : 255))
                }
                Section { Text("They’re in the cartridge’s ROMs, and a tile says nothing of its colours: whatever shows it chooses the palette. The fix layer has the first 16.").foregroundStyle(.secondary) }
            }.formStyle(.grouped)
        case .sprites:
            VStack(spacing: 0) {
                if selected != nil {
                    Group { if let i = info.one.image { Image(decorative: i, scale: 1).resizable().interpolation(.none).aspectRatio(contentMode: .fit) } else { Text("Nothing in it").foregroundStyle(.secondary) } }
                        .frame(maxWidth: .infinity).frame(height: 190).padding(8).background(Color(white: 0.16))
                }
                Table(info.sprites, selection: $selected) {
                    TableColumn("") { s in Text("\(s.id)").foregroundStyle(s.visible ? .primary : .tertiary) }.width(28)
                    TableColumn("Where") { s in Text("\(s.x), \(s.y)").foregroundStyle(s.visible ? .primary : .tertiary) }.width(62)
                    TableColumn("Size") { s in Text("\(s.width)×\(s.height)") }.width(58)
                    TableColumn("Tile") { s in Text(String(format: "%05X", s.tile)).monospaced() }.width(42)
                    TableColumn("Pal") { s in Text("\(s.palette)") }.width(26)
                    TableColumn("") { s in Text(s.shrunk + s.flips) }.width(40)
                }.monospacedDigit()
            }
        case .colours:
            Form {
                Section {
                    Picker("Bank", selection: $bank) { Text("In use").tag(Int?.none); Text("0").tag(Int?.some(0)); Text("1").tag(Int?.some(1)) }.pickerStyle(.segmented)
                }
                Section("Colour \(chosen % 16) of palette \(chosen / 16)") {
                    let c = info.colours.indices.contains(chosen) ? info.colours[chosen] : 0, k = info.raw.indices.contains(chosen) ? info.raw[chosen] : 0
                    // (Each has its lowest bit up with the others', and the dark bit's shared.)
                    let five = { (high: Int, low: Int) in (k >> high & 15) << 1 | k >> low & 1 }
                    RoundedRectangle(cornerRadius: 8).fill(colour(c)).frame(height: 70)
                    LabeledContent("Red, green, blue", value: "\(five(8, 14)), \(five(4, 13)), \(five(0, 12)) of 31\(k & 0x8000 != 0 ? ", dark" : "")")
                    LabeledContent("As it’s kept", value: String(format: "$%04X, at $%06X", k, 0x400000 + chosen * 2))
                    ColorPicker("Change it", selection: Binding(get: { colour(c) }, set: { change($0) }), supportsOpacity: false)
                }
                Section { Text(chosen == 4095 ? "The backdrop: what’s seen where there’s nothing." : chosen % 16 == 0 ? "A tile’s colour 0 is clear, so this one’s never seen." : "There are 256 palettes of 16 to a bank, and two banks.").foregroundStyle(.secondary) }
            }.formStyle(.grouped)
        }
    }

    private func change(_ c: Color) {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
        let v = zip([n.redComponent, n.greenComponent, n.blueComponent], [(8, 14), (4, 13), (0, 12)]).reduce(0) { r, x in
            let five = Int((x.0 * 31).rounded())
            return r | (five >> 1) << x.1.0 | (five & 1) << x.1.1
        }
        machine.debugger.run("poke", ["space": "palettes", "address": info.bank * 0x2000 + chosen * 2, "value": v, "size": 2])
    }
    private func copy() {
        guard let i = drawn.image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: i, size: .zero)])
    }
}

func colour(_ rgb: Int) -> Color { Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255) }
