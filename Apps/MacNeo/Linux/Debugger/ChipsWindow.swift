import NeoKit
import CGtk
import Foundation

/// Everything inside: the picture and what changes on its way down, the
/// sound, and how many sprites there are to a line.
@MainActor
enum ChipsWindow {
    enum Tab: String, CaseIterable { case raster = "Raster", sound = "Sound", sprites = "Sprites", everything = "The Rest" }
    private static var m: Machine { .shared }
    private static var d: DebuggerModel { m.debugger }

    static func make() -> Window { make(.raster) }
    static func make(_ tab: Tab) -> Window {
        let tabs = Tabs([(Tab.raster.rawValue, RasterView().widget), (Tab.sound.rawValue, sound()), (Tab.sprites.rawValue, SpritesView().widget), (Tab.everything.rawValue, everything())], selected: Tab.allCases.firstIndex(of: tab)!)
        let title = WindowTitle("Hardware")
        let w = toolWindow("Hardware", 1040, 700, header: HeaderBar(title: title).start(tabs.group), tabs.stack)
        w.minimumSize(width: 820, height: 480)
        w.track { title.subtitle = m.isOn ? m.paused ? "Paused" : "Running" : "The console’s off"; tabs.stack.isEnabled = m.isOn }
        d.watchers += 1
        d.wantsHardware += 1
        d.refresh()
        w.onDestroy { d.watchers -= 1; d.wantsHardware -= 1 }
        return w
    }

    /// The hardware, whenever there's more of it.
    private static func follow(_ w: Widget, _ show: @escaping @MainActor (JSON) -> Void) { w.track { _ = d.hardwareNumber; show(d.hardware) } }
    private static func page(_ w: Widget) -> Widget { ScrolledWindow(w.margin(20)) }

    /// The debugger's, at its side.
    static func little() -> Widget {
        let a = FactsView(), b = FactsView()
        let box = Box(.vertical, spacing: 16) {
            Button("All the Hardware…").action("app.hardware").align(horizontal: GTK_ALIGN_START)
            a.box
            Box(.vertical, spacing: 5) { Label("Sound", style: "heading").xalign(0); voices(compact: true) }
            b.box
        }
        follow(box) { a.show(picture($0)); b.show(interrupts($0)) }
        box.onMap { d.wantsHardware += 1; d.refresh() }
        box.onUnmap { d.wantsHardware -= 1 }
        return ScrolledWindow(box.margin(14), horizontal: GTK_POLICY_NEVER)
    }
    private static func everything() -> Widget {
        let all = [FactsView(), FactsView()], b = Box(.horizontal, spacing: 40) { all.map { $0.box.align(vertical: GTK_ALIGN_START) } }.homogeneous()
        follow(b) { all[0].show(picture($0)); all[1].show(timer($0) + interrupts($0)) }
        return page(b)
    }

    // MARK: Facts

    static func part(_ h: JSON, _ k: String) -> JSON { h[k] as? JSON ?? [:] }
    static func names(_ v: Any?) -> String { let l = v as? [String] ?? []; return l.isEmpty ? "none" : l.joined(separator: ", ") }
    static func yes(_ v: Any?) -> Bool { v as? Bool ?? false }

    static func picture(_ h: JSON) -> [Facts?] {
        let p = part(h, "picture"), s = part(h, "sprites"), a = part(p, "animation"), c = Int(u32(p["backdropColour"]))
        return [Facts("The Picture", [
            ("Line, dot", "\(p["line"] ?? 0) of \(p["lines"] ?? 0), \(p["dot"] ?? 0)"),
            ("Raster counter", String(format: "$%03X", p["raster"] as? Int ?? 0)),
            ("Frame", "\(p["frame"] ?? 0)"),
            ("Palettes", "bank \(p["paletteBank"] ?? 0)"),
            ("Shadow", yes(p["shadow"]) ? "on: all of it’s darker" : "off"),
            ("Backdrop", String(format: "#%02X%02X%02X", c & 0xFF, c >> 8 & 0xFF, c >> 16 & 0xFF)),
            ("Fix tiles", "the \(p["fixFrom"] ?? "")’s"),
            ("Sprites", "\(s["shown"] ?? 0) of \(s["limit"] ?? 0)\(yes(s["tooMany"]) ? ", too many on a line" : "")"),
            ("Animation", yes(a["stopped"]) ? "stopped" : "step \(a["count"] ?? 0), every \(a["every"] ?? 0) frame\(a["every"] as? Int == 1 ? "" : "s")"),
            ("Video address", String(format: "$%04X, adding %d", p["address"] as? Int ?? 0, Int(Int16(truncatingIfNeeded: p["modulo"] as? Int ?? 0))))])]
    }
    static func timer(_ h: JSON) -> [Facts?] {
        let t = part(h, "timer"), m = part(h, "machine"), arcade = yes(m["arcade"])
        return [Facts("The Raster Timer", [
            ("Interrupts", yes(t["on"]) ? "on" : "off"), ("To go", "\(t["left"] ?? 0) dots"), ("Set to", "\(t["reload"] ?? 0)"),
            ("Set again", [yes(t["onWrite"]) ? "when written" : "", yes(t["onFrame"]) ? "each frame" : "", yes(t["onZero"]) ? "when it runs out" : ""].filter { !$0.isEmpty }.joined(separator: ", "))]),
        Facts("The Machine", [
            ("It’s", "\(arcade ? "an arcade’s" : "for the home"), from \((m["country"] as? String ?? "").capitalized)"),
            ("Vectors", "the \(m["vectors"] ?? "")’s"),
            (m["bank"] as? Int).map { ("Program bank", String(format: "$%06X", $0)) },
            ("Watchdog", "\(Int((m["watchdog"] as? Double ?? 0) * 100))% left\((m["restarts"] as? Int ?? 0) > 0 ? ", bitten \(m["restarts"] ?? 0) times" : "")"),
            ("Memory card", yes(m["cardLocked"]) ? "locked" : "open"),
            arcade ? ("Backup memory", yes(m["backupLocked"]) ? "locked" : "open") : nil,
            arcade ? ("LED numbers", (m["credits"] as? [String] ?? []).joined(separator: " ")) : nil])]
    }
    static func interrupts(_ h: JSON) -> [Facts?] {
        let i = part(h, "interrupts"), z = part(h, "z80")
        return [Facts("Interrupts", [("Each picture", yes(i["verticalWaiting"]) ? "waiting" : "seen to"), ("Timer", yes(i["timerWaiting"]) ? "waiting" : "seen to"), yes(i["resetWaiting"]) ? ("Reset", "waiting") : nil]),
                Facts("The Z80", [
                    ("Now", yes(z["halted"]) ? "waiting for an interrupt" : "running"),
                    ("Its program", "the \(z["from"] ?? "")’s"),
                    ("Last told", String(format: "$%02X", z["command"] as? Int ?? 0) + (yes(z["asked"]) ? ", and hasn’t looked" : "")),
                    ("Said back", String(format: "$%02X", z["reply"] as? Int ?? 0)),
                    (z["banks"] as? [Int]).map { ("Banks", $0.map { String(format: "%05X", $0) }.joined(separator: " ")) }]),
                Facts("Controllers", (h["pads"] as? [JSON] ?? []).enumerated().map { n, p in ("Port \(n + 1)", p["kind"] as? String == "none" ? "nothing in it" : names(p["buttons"])) })]
    }

    // MARK: Switches

    static let layerNames = ["Sprites", "Fix Layer"]
    /// The two layers, to take away and put back.
    static func layers() -> Widget {
        Box(.vertical, spacing: 5) {
            Label("Layers", style: "heading").xalign(0)
            Box(.horizontal, spacing: 5) {
                for (i, n) in layerNames.enumerated() {
                    let l = Label(n, style: "caption-heading"), b = Button(child: l) { m.hide(layers: m.hiddenLayers ^ 1 << i) }
                    b.track { let off = m.hiddenLayers >> i & 1 == 1; l.setStyle("off", off); b.tooltip(off ? "Draw \(n) again" : "Don’t draw \(n)") }
                }
            }
        }
    }

    private static let short = ["F1", "F2", "F3", "F4", "S1", "S2", "S3", "A1", "A2", "A3", "A4", "A5", "A6", "B"]
    private static func tint(_ kind: String) -> Paint { switch kind { case "fm": Look.gold; case "ssg": Ink.teal; case "adpcmA": Paint(1, 0.6, 0.1); default: Ink.red } }
    /// The fourteen voices, to look at and to silence.
    static func voices(compact: Bool) -> Widget {
        let row = Box(.horizontal, spacing: compact ? 1 : 6).homogeneous()
        var bars: [(area: DrawingArea, label: Label, button: Button)] = [], levels: [(Double, Bool)] = [], tints: [Paint] = [], names: [String] = []
        follow(row) { h in
            let l = part(h, "sound")["voices"] as? [JSON] ?? [], new = l.map { $0["name"] as? String ?? "" }
            levels = l.map { v in (min(1, max(0, Double(v["level"] as? Int ?? 0) / 1023)), yes(v["muted"])) }
            if new != names {
                names = new
                tints = l.map { tint($0["kind"] as? String ?? "") }
                row.removeAll()
                bars = new.enumerated().map { n, name in
                    let area = DrawingArea(width: compact ? 12 : 36, height: compact ? 40 : 120) { c, w, h in
                        guard levels.indices.contains(n) else { return }
                        c.color(0.5, 0.5, 0.5, 0.2); c.roundedRectangle(0, 0, w, h, radius: 4); c.fill()
                        let up = h * levels[n].0
                        if up > 0 { if levels[n].1 { c.color(0.5, 0.5, 0.5) } else { c.paint(tints[n]) }; c.roundedRectangle(0, h - up, w, up, radius: min(4, up / 2)); c.fill() }
                    }
                    let label = Label(compact && short.indices.contains(n) ? short[n] : name.replacingOccurrences(of: "ADPCM-", with: ""), style: "caption-heading")
                    let b = Button(child: Box(.vertical, spacing: 3) { area; label }) { m.mute(voices: levels.enumerated().reduce(0) { $0 | ($1.element.1 ? 1 << $1.offset : 0) } ^ 1 << n) }.style("flat", compact ? "voice" : "bar").tooltip(name)
                    row.append(b)
                    return (area, label, b)
                }
            }
            for (n, b) in bars.enumerated() { b.area.queueDraw(); b.label.setStyle("off", levels[n].1); b.button.accessibleLabel(names[n] + (levels[n].1 ? ", silenced" : "")) }
        }
        return Box(.vertical, spacing: 6) { Label(compact ? "Click a voice to silence it." : "Four of FM, three of the older sort (SSG), six for samples at one pitch, and one for samples at any. Click one to silence it.", style: "caption", "dim-label").xalign(0).wrap(); row }
    }

    // MARK: Sound

    private static func sound() -> Widget {
        let table = WordTable(), all = FactsView(), operators = WordTable()
        var channel = 0, last: JSON = [:]
        let n = { (v: JSON, k: String) in v[k] as? Int ?? 0 }
        func operate() {
            let l = last["voices"] as? [JSON] ?? [], ops = l.indices.contains(channel) ? l[channel]["operators"] as? [JSON] ?? [] : []
            operators.show([["", "Now", "Envelope", "Level", "Multiple", "Detune", "Attack", "Decay", "Sustain", "Release", "With"]] + ops.enumerated().map { i, o in
                let detune = (n(o, "detune") & 4 != 0 ? "−" : "") + "\(n(o, "detune") & 3)", with = [yes(o["tremolo"]) ? "tremolo" : "", n(o, "ssg") & 8 != 0 ? "SSG \(n(o, "ssg") & 7)" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
                return ["\(i + 1)\(yes(o["heard"]) ? ", heard" : "")", o["phase"] as? String ?? "", "\(n(o, "envelope"))", "\(n(o, "level"))", n(o, "multiple") == 0 ? "½" : "\(n(o, "multiple"))", detune,
                        "\(n(o, "attack"))", "\(n(o, "decay"))", "\(n(o, "sustain")) to \(n(o, "sustainLevel"))", "\(n(o, "release"))", with]
            })
        }
        let b = Box(.vertical, spacing: 18) {
            voices(compact: false)
            Box(.horizontal, spacing: 40) { table.grid; all.box.size(width: 280).align(vertical: GTK_ALIGN_START) }
            Box(.vertical, spacing: 8) {
                Label("Operators", style: "heading").xalign(0)
                ToggleGroup((1...4).map { "FM \($0)" }) { channel = $0; operate() }.align(horizontal: GTK_ALIGN_START).accessibleLabel("Channel")
                operators.grid
            }
        }
        follow(b) { h in
            let s = part(h, "sound"), special = n(s, "special") & 3 != 0
            last = s
            table.show([["Voice", "Now", "Pitch", "Side", "With"]] + (s["voices"] as? [JSON] ?? []).map { v in
                let side = v["volume"] as? [Int] ?? [0, 0], sample = v["sample"] as? [Int] ?? [0, 0]
                let with = switch v["kind"] as? String ?? "" {
                case "fm": "algorithm \(n(v, "algorithm")), feedback \(n(v, "feedback"))"
                case "ssg": [yes(v["tone"]) ? "a tone" : "", yes(v["noise"]) ? "noise" : "", yes(v["enveloped"]) ? "the envelope" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
                default: String(format: "$%06X to $%06X", sample[0], sample[1]) + (yes(v["repeats"]) ? ", round and round" : "")
                }
                return [v["name"] as? String ?? "", v["phase"] as? String ?? "", "\(Int(v["hz"] as? Double ?? 0)) Hz", side[0] > 0 ? side[1] > 0 ? "both" : "left" : side[1] > 0 ? "right" : "neither", with]
            })
            all.show([Facts("All Together", [("FM 2", special ? "a pitch for each operator" : "ordinary")]
                            + (s["timers"] as? [JSON] ?? []).enumerated().map { i, t in ("Timer \(["A", "B"][i & 1])", "\(n(t, "count"))\(yes(t["over"]) ? ", gone off" : "")") }
                            + [("SSG’s noise", "period \(n(s, "noise"))"), ("SSG’s envelope", "period \(n(s, "envelope"))")])])
            operate()
        }
        return page(b)
    }
}

/// How many sprites are on each line, and which are the widest: a line can have 96.
@MainActor
private final class SpritesView {
    struct Sprite: Sendable { var id: Int, x: Int, y: Int, columns: Int, width: Int, height: Int, across: Int, down: Int }
    private var lines = [Int](repeating: 0, count: 224), list: [Sprite] = []
    private(set) var widget: Widget!

    init() {
        let chart = DrawingArea(width: 320, height: 300) { [unowned self] c, w, h in
            c.color(0.5, 0.5, 0.5, 0.1); c.roundedRectangle(0, 0, w, h, radius: 4); c.fill()
            let row = h / 224, wide = w / 128
            for (y, n) in lines.enumerated() where n > 0 { c.paint(n > 96 ? Ink.red : Look.gold); c.rectangle(0, Double(y) * row, min(w, Double(n) * wide), row + 0.3); c.fill() }
            c.paint(Ink.red, 0.8); c.rectangle(96 * wide, 0, 1.5, h); c.fill()
        }.expand().accessibleLabel("A chart of how many sprites are on each line")
        let now = FactsView(), largest = WordTable()
        widget = Box(.horizontal, spacing: 24) {
            Box(.vertical, spacing: 8) {
                Label("Columns of tiles on each line", style: "heading").xalign(0)
                chart
                Label("The top of the picture’s at the top. Past the red line, at 96, the chip doesn’t draw any more.", style: "caption", "dim-label").xalign(0).wrap()
            }.expand()
            Box(.vertical, spacing: 18) { now.box; Box(.vertical, spacing: 6) { Label("The Largest", style: "heading").xalign(0); largest.grid } }.size(width: 340)
        }.margin(20).keep(self)
        func facts() {
            let s = ChipsWindow.part(Machine.shared.debugger.hardware, "sprites")
            now.show([Facts("Now", [("On the screen", "\(s["shown"] ?? 0) of \(s["limit"] ?? 0)"), ("The busiest line has", "\(lines.max() ?? 0)"), ("Last frame", ChipsWindow.yes(s["tooMany"]) ? "too many on a line" : "they all fitted")])])
        }
        widget.track { _ = Machine.shared.debugger.hardwareNumber; facts() }
        poll(widget, { 200 }, { { s in
            s.list("sprites").filter { $0["visible"] as? Bool == true }.map { d in
                let n = { (k: String) in d[k] as? Int ?? 0 }
                return Sprite(id: n("number"), x: n("x"), y: n("y"), columns: n("columns"), width: n("width"), height: n("height"), across: n("across"), down: n("down"))
            }
        } }) { [unowned self] (l: [Sprite]) in
            list = l
            // (The chip counts them wherever they are across, and even if they've shrunk to nothing.)
            lines = [Int](repeating: 0, count: 224)
            for s in l { for y in s.y..<s.y + s.height { let at = y & 511; if at < 224 { lines[at] += s.columns } } }
            chart.queueDraw()
            facts()
            largest.show([["Sprite", "Where", "Size", "Shrunk"]] + l.sorted { $0.width * $0.height > $1.width * $1.height }.prefix(14).map { s in
                [s.columns == 1 ? "\(s.id)" : "\(s.id) to \(s.id + s.columns - 1)", "\(s.x), \(s.y)", "\(s.width)×\(s.height)", s.across == 15 && s.down == 255 ? "no" : "\((s.across + 1) * 100 / 16)%, \((s.down + 1) * 100 / 256)%"]
            })
        }
    }
}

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
    var paint: Paint { switch self { case .colour: Paint(1, 0.85, 0.1); case .place: Ink.cyan; case .tile: Paint(1, 0.6, 0.1); case .fix: Paint(0.3, 0.85, 0.4); case .timer: Paint(1, 1, 1); case .mode: Ink.pink } }
}

/// The last frame, with a dot wherever a register was written.
@MainActor
private final class RasterView {
    struct Write: Equatable, Sendable { var line: Int, dot: Int, register: Int, address: Int, name: String, value: Int }
    struct Shot: Sendable { var image: CGImage?, width: Int, height: Int, writes: [Write], total: Int }
    private var size = (width: 320, height: 224), writes: [Write] = [], selected: Int?, strength = 1.0
    private let picture = DotView(), table = Table(), total = Label("", style: "caption", "dim-label").xalign(0).wrap()
    private(set) var widget: Widget!

    init() {
        picture.shape = Picture().aspect * 224 / 320
        picture.area.expand()
        picture.over = { [unowned self] c, x, y in
            for (i, w) in writes.enumerated() where w.line < size.height {
                // (Those at the right-hand side are between the lines.)
                c.paint(WriteKind(w.register, w.address).paint, strength)
                c.circle(min(Double(w.dot), Double(size.width)) * x, (Double(w.line) + 0.5) * y, radius: i == selected ? 6 : 2.5)
                c.fill()
            }
        }
        let key = WrapBox(spacing: 12)
        for k in WriteKind.allCases {
            key.append(Box(.horizontal, spacing: 5) { DrawingArea(width: 9, height: 9) { c, _, _ in c.color(0, 0, 0, 0.4); c.circle(4.5, 4.5, radius: 4.5); c.fill(); c.paint(k.paint); c.circle(4.5, 4.5, radius: 3.7); c.fill() }.align(vertical: GTK_ALIGN_CENTER); Label(k.rawValue, style: "caption") })
        }
        let dots = Scale(value: 1, range: 0...1, step: 0.05) { [unowned self] in strength = $0; picture.area.queueDraw() }.drawValue(false).size(width: 130).tooltip("Dots")
        table.column("Line, dot", width: 90) { [unowned self] in "\(writes[$0].line), \(writes[$0].dot)" }
        table.column("What", expand: true) { [unowned self] in writes[$0].name }
        table.column("Value", width: 60, monospace: true) { [unowned self] in String(format: "$%04X", writes[$0].value) }
        table.column("At", width: 60, monospace: true) { [unowned self] in writes[$0].register < 2 ? String(format: "$%04X", writes[$0].address) : "" }
        table.onSelectionChanged { [unowned self] in selected = $0.first; picture.area.queueDraw() }
        let left = Box(.vertical) { picture.area.style("screen"); Box(.horizontal, spacing: 12) { key.expand(horizontal: true); dots }.margin(10) }
        let right = Box(.vertical) { Box(.vertical, spacing: 10) { ChipsWindow.layers(); total }.margin(12); ScrolledWindow(table).expand() }.size(width: 310)
        widget = Paned(.horizontal, start: left, end: right, position: 700).resizes(start: true, end: false).keep(self)
        poll(widget, { 200 }, { { s in
            let l = s.object("picture_log", ["max": 3000]), p = s.picture()
            let w = (l["changes"] as? [JSON] ?? []).map { w in Write(line: w["line"] as? Int ?? 0, dot: w["dot"] as? Int ?? 0, register: w["register"] as? Int ?? 0, address: w["address"] as? Int ?? 0, name: w["name"] as? String ?? "", value: w["value"] as? Int ?? 0) }
            return Shot(image: p.image, width: p.width, height: p.height, writes: w, total: l["total"] as? Int ?? w.count)
        } }) { [unowned self] (s: Shot) in
            total.text = "\(s.total) writes to the picture’s chip last frame"
            size = (s.width, s.height)
            if s.writes != writes { writes = s.writes; table.reload(count: writes.count) }
            picture.show(s.image)
        }
        widget.onUnmap { Machine.shared.host?.send { _ = try? $0.command("options", ["logPicture": false]) } }
    }
}
