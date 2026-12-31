import NeoKit
import CGtk
import Foundation

/// Video memory as it is now: the fix layer whole, everybody's tiles, the
/// sprites and the colours.
@MainActor
enum VideoWindow {
    enum Tab: String, CaseIterable { case maps = "Fix Layer", tiles = "Tiles", sprites = "Sprites", colours = "Colours" }
    /// The console it last showed.
    fileprivate(set) static weak var answered: EmulatorHost?
    static func make() -> Window { make(.maps) }
    static func make(_ tab: Tab) -> Window { VideoView(tab).window }
}

@MainActor
private final class VideoView {
    struct Sprite: Equatable, Sendable { var id = 0, x = 0, y = 0, width = 0, height = 0, columns = 1, tile = 0, palette = 0, shrunk = "", flips = "", visible = false }
    struct Info: Sendable { var ready = false, fixFrom = "", sprites: [Sprite] = [], one: CGImage?, bank = 0, colours: [Int] = [], raw: [Int] = [] }
    /// What's being looked at: an answer about anything else is too late.
    struct Asked: Equatable, Sendable { var tab: VideoWindow.Tab, fix = false, first = 0, palette = 0, sprite: Int?, bank: Int? }
    private var m: Machine { .shared }
    private var tab: VideoWindow.Tab { didSet { changed() } }
    private var info = Info(), first = 0, fix = false, palette = 0, frame = true, chosen = 0
    /// Which bank of palettes, if it isn't to be the one in use.
    private var bank: Int?
    private var selected: Int?, at: (x: Int, y: Int)?
    private let picture = DotView(), title = WindowTitle("Video Memory"), left = Stack(), right = Stack(), consoleOff = StatusPage(icon: "system-shutdown-symbolic", title: "The console’s off")
    private let facts = FactsView(), tileFacts = FactsView(), sprites = Table(), swatches: DrawingArea, one: DrawingArea, sprite = DotView(), nothing = Label("Nothing in it", style: "dim-label"), spriteBox: Widget
    private let colourFacts = FactsView(), colourNote = Label("", style: "dim-label").xalign(0).wrap()
    private let pages = Scale(value: 0, range: 0...1).drawValue(false), rows = SpinButton(value: 0, range: 0...1), palettes = SpinButton(value: 0, range: 0...255), picker = gtk_color_dialog_button_new(gtk_color_dialog_new())!
    private var banks: ToggleGroup?, settling = false
    private(set) var window: Window!

    init(_ t: VideoWindow.Tab) {
        tab = t
        weak var me: VideoView?
        swatches = DrawingArea { c, w, h in me?.drawColours(c, w, h) }
        one = DrawingArea(height: 70) { c, w, h in if let me { c.paint(Paint(me.colour)); c.roundedRectangle(0, 0, w, h, radius: 8); c.fill() } }
        let (little, none) = (sprite.area, nothing)
        spriteBox = Overlay(little) { none.align(horizontal: GTK_ALIGN_CENTER, vertical: GTK_ALIGN_CENTER) }.size(height: 206).style("video-back")
        me = self
        picture.zoom = 2
        picture.over = { [unowned self] c, dot, _ in over(c, dot) }
        left.add(ScrolledWindow(picture.area.align(horizontal: GTK_ALIGN_CENTER, vertical: GTK_ALIGN_CENTER).margin(16)), name: "picture").add(swatches.margin(20), name: "colours").expand()
        left.style("video-back")
        sides()
        let zooms = [0.5, 1, 2, 3, 4], zoom = DropDown(zooms.map { "\($0.formatted())×" }, selected: 2) { [unowned self] in picture.zoom = zooms[$0] }.tooltip("Zoom")
        let group = ToggleGroup(VideoWindow.Tab.allCases.map(\.rawValue), selected: VideoWindow.Tab.allCases.firstIndex(of: t)!) { [unowned self] in tab = VideoWindow.Tab.allCases[$0] }
        let copy = Button(icon: "edit-copy-symbolic") { [unowned self] in if let i = picture.image?.png { Clipboard.setPNG(i) } }.tooltip("Copy the picture")
        let both = Paned(.horizontal, start: left, end: right.size(width: 372), position: 708).resizes(start: true, end: false)
        let bar = HeaderBar(title: title).start(group).end(copy).end(zoom)
        window = toolWindow("Video Memory", 1080, 700, header: bar, Overlay(both) { consoleOff }.expand())
        window.minimumSize(width: 820, height: 480)
        window.keep(self)

        let motion = MotionController()
        motion.onMotion { [unowned self] x, y in at = picture.dot(x, y); say() }
        motion.onLeave { [unowned self] in at = nil; say() }
        picture.area.add(motion)
        picture.area.onClick { [unowned self] _, x, y in
            guard tab == .sprites, let d = picture.dot(x, y) else { return }
            // (One that's stuck to another's part of that.)
            let n = min(381, d.y / 64 * 32 + d.x / 16)
            choose(info.sprites.first { ($0.id..<$0.id + $0.columns).contains(n) }?.id ?? n)
            if let i = info.sprites.firstIndex(where: { $0.id == selected }) { sprites.select([i]) }
        }
        swatches.onClick { [unowned self] _, x, y in
            let x = Int(x / (Double(swatches.width) / 67)), y = Int(y / (Double(swatches.height) / 64))
            if x % 17 < 16, (0..<67).contains(x), (0..<64).contains(y) { chosen = x / 17 * 1024 + y * 16 + x % 17; settle() }
        }
        window.track { [unowned self] in
            _ = m.consoles
            (info, selected, first, palette, bank) = (Info(), nil, 0, 0, nil)
            consoleOff.isVisible = !m.isOn
            banks?.selected = 0
            picture.show(nil)
            settle()
        }
        poll(both, { Machine.shared.paused ? 300 : 100 }, { [unowned self] in
            let (a, across) = (asked, columns)
            return { s in (a, Self.draw(s, a, across), Self.look(s, a)) }
        }) { [unowned self] (a: Asked, i: CGImage?, n: Info) in
            // (Something else may have been asked for since.)
            guard a == asked else { return }
            VideoWindow.answered = m.host
            if tab != .colours { picture.show(i) }
            let old = info.sprites
            info = n
            if n.sprites != old { sprites.reload(count: n.sprites.count) }
            settle()
        }
        changed()
    }

    private var asked: Asked { Asked(tab: tab, fix: fix, first: first, palette: palette, sprite: tab == .sprites ? selected : nil, bank: bank) }
    private var columns: Int { fix ? 32 : 16 }
    private var tileSize: Int { fix ? 8 : 16 }
    /// How many tiles the cartridge has.
    private var tiles: Int {
        let z = m.cartridge?.json["sizes"] as? JSON
        return max(1, fix ? (z?["fix"] as? Int ?? 0) / 32 : (z?["sprites"] as? Int ?? 0) / 128)
    }
    nonisolated private static func draw(_ s: Neo, _ a: Asked, _ columns: Int) -> CGImage? {
        switch a.tab {
        case .maps: picture(s, "map")
        case .tiles: picture(s, "tiles", ["layer": a.fix ? "fix" : "sprites", "first": a.first, "palette": a.palette, "columns": columns, "rows": 32])
        case .sprites: picture(s, "sprites")
        case .colours: nil
        }
    }
    nonisolated private static func picture(_ s: Neo, _ what: String, _ a: JSON = [:]) -> CGImage? {
        s.picture(of: what, a).flatMap { CGImage.pixels($0.pixels, width: $0.width, height: $0.height, alpha: true) }
    }
    nonisolated private static func look(_ s: Neo, _ a: Asked) -> Info {
        let p = s.object("hardware")["picture"] as? JSON ?? [:]
        var i = Info(ready: true, fixFrom: p["fixFrom"] as? String ?? "", bank: a.bank ?? p["paletteBank"] as? Int ?? 0)
        i.sprites = s.list("sprites").map { d in
            let n = { (k: String) in d[k] as? Int ?? 0 }
            let f = (d["flipX"] as? Bool == true ? "↔" : "") + (d["flipY"] as? Bool == true ? "↕" : "") + (n("animated") > 0 ? "▸" : "")
            return Sprite(id: n("number"), x: n("x"), y: n("y"), width: n("width"), height: n("height"), columns: n("columns"), tile: n("tile"), palette: n("palette"),
                          shrunk: n("across") == 15 && n("down") == 255 ? "" : "\((n("down") + 1) * 100 / 256)%", flips: f, visible: d["visible"] as? Bool ?? false)
        }
        if let n = a.sprite, n > 0 { i.one = picture(s, "sprite", ["number": n]) }
        i.colours = (s.picture(of: "palette", ["bank": i.bank])?.pixels ?? []).map { Int($0 & 0xFF) << 16 | Int($0 & 0xFF00) | Int($0 >> 16 & 0xFF) }
        let hex = Array((s.object("peek", ["space": "palettes", "address": i.bank * 0x2000, "length": 0x2000])["hex"] as? String ?? "").utf8.filter { $0 != 32 })
        let digit = { (c: UInt8) in Int(c > 57 ? (c | 32) - 87 : c - 48) }
        i.raw = stride(from: 0, to: hex.count - 3, by: 4).map { n in (0..<4).reduce(0) { $0 << 4 | digit(hex[n + $1]) } }
        return i
    }

    /// Another tab, or another thing in it.
    private func changed() {
        at = nil
        left.visible = tab == .colours ? "colours" : "picture"
        right.visible = tab.rawValue
        picture.show(nil)
        settle()
    }
    private func choose(_ n: Int) { selected = n; info.one = nil; settle() }
    private func say() {
        title.subtitle = !m.isOn ? "" : at.map { p in
            switch tab {
            case .tiles: return String(format: "Tile $%05X", first + p.y / tileSize * columns + p.x / tileSize)
            case .sprites: return "Sprite \(p.y / 64 * 32 + p.x / 16)"
            default: return "\(p.x), \(p.y): column \(p.x / 8), row \(p.y / 8)"
            }
        } ?? (info.ready ? "320 × 224" : "")
    }
    /// Brings everything at the side up to date.
    private func settle() {
        guard !settling else { return }
        settling = true
        defer { settling = false }
        say()
        picture.area.queueDraw()
        switch tab {
        case .maps: facts.show([Facts("The Layer", [("Tiles", "40 × 32"), ("Kept at", "$7000"), ("Drawn with", "the \(info.fixFrom)’s")])])
        case .tiles:
            let page = columns * 32
            tileFacts.show([Facts("In the Cartridge", [("From", String(format: "$%05X of $%05X", first, tiles))])])
            gtk_range_set_range(cast(pages.widget), 0, Double(max(1, (tiles - 1) / page)))
            pages.value = Double(first / page)
            pages.isEnabled = tiles > page
            gtk_spin_button_set_range(cast(rows.widget), 0, Double(max(0, tiles / columns - 1)))
            rows.value = Double(first / columns)
            gtk_spin_button_set_range(cast(palettes.widget), 0, fix ? 15 : 255)
            palettes.value = Double(palette)
        case .sprites:
            spriteBox.isVisible = selected != nil
            nothing.isVisible = info.one == nil
            sprite.show(info.one)
        case .colours:
            let c = colour, k = info.raw.indices.contains(chosen) ? info.raw[chosen] : 0
            // (Each has its lowest bit up with the others', and the dark bit's shared.)
            let five = { (high: Int, low: Int) in (k >> high & 15) << 1 | k >> low & 1 }
            colourFacts.show([Facts("Colour \(chosen % 16) of palette \(chosen / 16)", [
                ("Red, green, blue", "\(five(8, 14)), \(five(4, 13)), \(five(0, 12)) of 31\(k & 0x8000 != 0 ? ", dark" : "")"),
                ("As it’s kept", String(format: "$%04X, at $%06X", k, 0x400000 + chosen * 2))])])
            colourNote.text = chosen == 4095 ? "The backdrop: what’s seen where there’s nothing." : chosen % 16 == 0 ? "A tile’s colour 0 is clear, so this one’s never seen." : "There are 256 palettes of 16 to a bank, and two banks."
            var v = GdkRGBA(red: Float(c >> 16 & 255) / 255, green: Float(c >> 8 & 255) / 255, blue: Float(c & 255) / 255, alpha: 1)
            if let now = gtk_color_dialog_button_get_rgba(cast(picker)), gdk_rgba_equal(now, &v) == 0 { gtk_color_dialog_button_set_rgba(cast(picker), &v) }
            swatches.queueDraw()
            one.queueDraw()
        }
    }

    /// What of it's on the screen (the top two rows and the bottom two are never seen); or the sprite that's chosen.
    private func over(_ c: Cairo, _ dot: Double) {
        if tab == .maps, frame, picture.image != nil { c.color(1, 0.85, 0.1); c.rectangle(0.75, 16 * dot + 0.75, 320 * dot - 1.5, 224 * dot - 1.5); c.stroke(width: 1.5) }
        if tab == .sprites, let n = selected {
            let wide = max(1, min(info.sprites.first { $0.id == n }?.columns ?? 1, 32 - n % 32))
            c.accent(); c.rectangle(Double(n % 32 * 16) * dot + 1, Double(n / 32 * 64) * dot + 1, Double(wide * 16) * dot - 2, 64 * dot - 2); c.stroke(width: 2)
        }
    }

    // MARK: Colours

    private var colour: Int { info.colours.indices.contains(chosen) ? info.colours[chosen] : 0 }
    /// All 256 palettes, in four columns.
    private func drawColours(_ c: Cairo, _ width: Double, _ height: Double) {
        guard !info.colours.isEmpty else { return }
        let w = width / 67, h = height / 64
        for (n, v) in info.colours.enumerated() {
            c.paint(Paint(v))
            c.rectangle(Double(n % 16 + n / 1024 * 17) * w, Double(n / 16 % 64) * h, w - 0.5, h - 0.5)
            c.fill()
        }
        let x = Double(chosen % 16 + chosen / 1024 * 17) * w, y = Double(chosen / 16 % 64) * h
        c.color(1, 1, 1); c.rectangle(x + 1, y + 1, w - 2, h - 2); c.stroke(width: 2)
        c.color(0, 0, 0); c.rectangle(x + 2.5, y + 2.5, w - 5, h - 5); c.stroke(width: 1)
    }

    // MARK: The side

    private func sides() {
        func note(_ s: String) -> Widget { Label(s, style: "dim-label").xalign(0).wrap() }
        func page(_ w: [Widget]) -> Widget { ScrolledWindow(Box(.vertical, spacing: 14) { w }.margin(16), horizontal: GTK_POLICY_NEVER) }
        func line(_ n: String, _ w: Widget) -> Widget { Box(.horizontal, spacing: 8) { Label(n).xalign(0).expand(horizontal: true); w } }
        right.add(page([facts.box, CheckButton("Show what’s on the screen", isOn: true) { [unowned self] in frame = $0; picture.area.queueDraw() }, ChipsWindow.layers(),
                        note("The fix layer’s in front of everything, and never moves: scores and words. All the rest is sprites, even what’s behind.")]), name: "Fix Layer")

        pages.object.on("value-changed") { [unowned self] in if !settling { first = Int(pages.value) * columns * 32; settle() } }
        rows.object.on("value-changed") { [unowned self] in if !settling { first = Int(rows.value) * columns; settle() } }
        palettes.object.on("value-changed") { [unowned self] in if !settling { palette = Int(palettes.value) } }
        right.add(page([ToggleGroup(["Sprites", "Fix layer"]) { [unowned self] in (fix, first, palette) = ($0 == 1, 0, 0); settle() }.accessibleLabel("Whose"), tileFacts.box,
                        line("Page", pages.size(width: 200).accessibleLabel("Page")), line("Row", rows), line("Palette", palettes),
                        note("They’re in the cartridge’s ROMs, and a tile says nothing of its colours: whatever shows it chooses the palette. The fix layer has the first 16.")]), name: "Tiles")

        let s = { [unowned self] (n: Int) in info.sprites.indices.contains(n) ? info.sprites[n] : Sprite() }
        sprites.column("", width: 42) { "\(s($0).id)" }
        sprites.column("Where", width: 100) { "\(s($0).x), \(s($0).y)" + (s($0).visible ? "" : " –") }
        sprites.column("Size", width: 70) { "\(s($0).width)×\(s($0).height)" }
        sprites.column("Tile", width: 56, monospace: true) { String(format: "%05X", s($0).tile) }
        sprites.column("Pal", width: 40) { "\(s($0).palette)" }
        sprites.column("", width: 50) { s($0).shrunk + s($0).flips }
        sprites.onSelectionChanged { [unowned self] in if let n = $0.first, info.sprites.indices.contains(n), selected != info.sprites[n].id { choose(info.sprites[n].id) } }
        right.add(Box(.vertical) { spriteBox; ScrolledWindow(sprites).expand() }, name: "Sprites")

        GObjectRef(picker).onChange("rgba") { [unowned self] in
            guard !settling, let c = gtk_color_dialog_button_get_rgba(cast(picker))?.pointee else { return }
            let v = zip([c.red, c.green, c.blue], [(8, 14), (4, 13), (0, 12)]).reduce(0) { r, x in
                let five = Int((x.0 * 31).rounded())
                return r | (five >> 1) << x.1.0 | (five & 1) << x.1.1
            }
            m.debugger.run("poke", ["space": "palettes", "address": info.bank * 0x2000 + chosen * 2, "value": v, "size": 2])
        }
        let which = ToggleGroup(["In use", "0", "1"]) { [unowned self] in bank = $0 == 0 ? nil : $0 - 1 }
        banks = which
        right.add(page([line("Bank", which), one, colourFacts.box, Widget(cast(picker) as WidgetPointer).tooltip("Change it"), colourNote]), name: "Colours")
    }
}
