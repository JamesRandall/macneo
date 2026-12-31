import NeoKit
import CGtk
import Foundation

/// The first thing MacNeo shows (unless Preferences says otherwise): its
/// three parts, the console, the Game Library and the debugger, and things
/// worth trying.
@MainActor
enum WelcomeWindow {
    private static var m: Machine { .shared }
    private static func go(_ run: () -> Void) { run(); Windows.dismiss(.welcome) }
    private static func play(_ n: Int) { if let u = Included.all[n].url { m.open(u) } }

    static func make() -> Window {
        let hero = Box(.horizontal, spacing: 32) {
            Box(.vertical, spacing: 12) {
                Label("Welcome to", style: "title-2", "dim-label").xalign(0)
                Label(App.name, style: "hero").xalign(0)
                Label("The Neo Geo on your computer: the big black one at home, or the cabinet in the arcade. Put a cartridge in and play, look through your library, or take the whole machine apart while it runs.", style: "title-4", "dim-label").xalign(0).wrap().maxWidthChars(48)
                StickAndButtons.make(20).align(horizontal: GTK_ALIGN_START)
            }.expand(horizontal: true).align(vertical: GTK_ALIGN_CENTER)
            AvenueScreen.make().align(vertical: GTK_ALIGN_CENTER)
        }
        let cards = Box(.horizontal, spacing: 18) {
            card("first", "The Console", "At home with a memory card, or in an arcade with a pocketful of coins that never runs out. Plug in a controller, or two, or play from the keyboard. Rewind when it goes wrong.", Art.cartridge()) {
                if let g = GameLibrary.shared.recent.first { Button("Continue \(g.title)") { go { m.open(g.url, resume: m.hasResume(g.url)) } }.tooltip("Pick up where you left off") }
                Button("Try a Demo") { go { play(0) } }.tooltip("One of the programs that come with \(App.name)")
                Button("Open a Cartridge…") { m.openCartridge() }.style("first").tooltip("A .neo file, or a ZIP of a game’s ROMs. Or 68000 source")
            }
            card("second", "Game Library", "Drag in your games, or a whole folder of them, and they’re sorted, named and ready. With the Neo Classics, a Top 25 to look out on your shelves.", Art.covers()) {
                Button("Browse Games") { go { Windows.open(.library) } }.style("second")
            }
            card("third", "The Debugger", "Step forwards, or backwards. Watch memory, look inside video memory, silence a voice, hide the sprites, patch code as it runs, and see which routine is eating the frame.", Art.code()) {
                Button("Look at Video Memory") { go { Windows.open(.console); Windows.open(.video) } }
                Button("Open the Debugger") { go { Windows.open(.console); Windows.open(.debugger) } }.style("third")
            }
        }.homogeneous()
        let explore = Box(.horizontal, spacing: 12) {
            tile("network-server-symbolic", "Let an AI drive", "Connect an agent with MCP") { Windows.open(.agentSetup) }
            tile("display-brightness-symbolic", "Light the lanterns", "Hundreds of sprites at once") { go { play(1) } }
            tile("text-x-generic-symbolic", "Read a game’s source", "Skylark, in the debugger") { go { play(2); Windows.open(.debugger) } }
            tile("starred-symbolic", "What’s new in \(WhatsNew.version)", "Everything in this version", new: WhatsNew.unseen) { Windows.open(.whatsNew) }
        }.homogeneous()
        let all = LaunchScreen.allCases
        let launch = DropDown(all.map(\.title), selected: all.firstIndex(of: LaunchScreen.preference) ?? 0) { AppSettings.store.set(all[$0].rawValue, forKey: LaunchScreen.key) }
        let footer = Box(.horizontal, spacing: 10) {
            Label("When \(App.name) opens, show", style: "dim-label")
            launch
            Spacer()
            Label("Menu ▸ Welcome to \(App.name) brings this back.", style: "dim-label")
        }
        let body = Box(.vertical, spacing: 24) { hero; cards; Label("Things to Try", style: "heading", "dim-label").xalign(0); explore; footer }.margin(top: 0, bottom: 22, start: 36, end: 36)
        let w = toolWindow("Welcome to \(App.name)", 1080, 960, header: HeaderBar(title: Label("")), ScrolledWindow(body, horizontal: GTK_POLICY_NEVER).expand())
        w.style("home")
        // (It's dark whatever the rest of the desktop is.)
        w.minimumSize(width: 900, height: 480)
        body.onDropFiles { u, _, _ in
            guard let f = u.first(where: Machine.canOpen) else { return false }
            go { m.open(f) }
            return true
        }
        // A cartridge chosen from here has gone in.
        let before = m.consoles
        w.track { if m.consoles != before { MainLoop.after(0) { w.close() } } }
        return w
    }

    private static func card(_ style: String, _ title: String, _ blurb: String, _ art: Widget, @WidgetList _ actions: () -> [Widget]) -> Widget {
        Box(.vertical, spacing: 12) {
            art.size(height: 132)
            Label(title, style: "title-2").xalign(0)
            Label(blurb, style: "dim-label").xalign(0).wrap().align(vertical: GTK_ALIGN_START).expand(vertical: true)
            Box(.vertical, spacing: 8, actions)
        }.style("home-card", style)
    }
    private static func tile(_ icon: String, _ title: String, _ detail: String, new: Bool = false, _ run: @escaping () -> Void) -> Widget {
        Button(child: Box(.horizontal, spacing: 12) {
            Icon(icon, size: 22)
            Box(.vertical, spacing: 2) { Label(title, style: "heading").xalign(0).ellipsize(); Label(detail, style: "caption", "dim-label").xalign(0).ellipsize() }.expand(horizontal: true)
            if new { Label("New", style: "new").align(vertical: GTK_ALIGN_CENTER) }
        }, run).style("explore")
    }
}

/// Something that moves, drawn so many times a second while it can be seen.
@MainActor
func moving(_ width: Int32, _ height: Int32, _ perSecond: Double, _ draw: @escaping @MainActor (Cairo, Double, Double, Double) -> Void) -> DrawingArea {
    let from = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600), started = CACurrentMediaTime()
    let d = DrawingArea(width: width, height: height) { c, w, h in draw(c, w, h, from + CACurrentMediaTime() - started) }
    var last = 0.0
    d.onTick { _ in
        let t = CACurrentMediaTime()
        if t - last >= 1 / perSecond - 0.004 { last = t; d.queueDraw() }
        return true
    }
    return d.canTarget(false)
}

/// A joystick with a ball on top, and a row of four buttons.
@MainActor
enum StickAndButtons {
    static func make(_ s: Double) -> Widget {
        DrawingArea(width: Int32(s * 9.3), height: Int32(s * 2.3)) { c, _, h in
            let y = h / 2
            // (Leaning a little, from its foot.)
            c.save()
            c.translate(s * 0.475, y + s * 0.85)
            cairo_rotate(c.context, 12 * .pi / 180)
            c.roundedRectangle(-s * 0.12, -s * 1.1, s * 0.24, s * 1.1, radius: s * 0.12)
            c.shade((-s * 0.12, 0), (s * 0.12, 0), [(Paint(0.75, 0.75, 0.75), 1), (Paint(0.35, 0.35, 0.35), 1)])
            c.circle(0, -s * 1.225, radius: s * 0.475)
            c.glow((-s * 0.14, -s * 1.415), s * 0.75, [(Look.brass, 1), (Look.gold, 1), (Look.bronze, 1)])
            c.restore()
            for (i, l) in ["A", "B", "C", "D"].enumerated() {
                // (In the curve that fingers make.)
                let x = s * (2.675 + 1.9 * Double(i)), y = y + [0.3, 0, -0.06, 0.06][i] * s, r = s * 0.675, font = "Sans Heavy \(Int(s * 0.7))px"
                c.circle(x, y, radius: r)
                c.glow((x - r * 0.3, y - r * 0.5), s, [(Paint(0.36, 0.36, 0.36), 1), (Paint(0.07, 0.07, 0.07), 1)])
                c.paint(Look.gold); c.circle(x, y, radius: r - s * 0.045); c.stroke(width: s * 0.09)
                let m = c.measure(l, font: font)
                c.paint(Look.brass)
                c.text(l, x: x - m.width / 2, y: y - m.height / 2, font: font)
            }
        }.align(horizontal: GTK_ALIGN_CENTER).canTarget(false)
    }
}

extension Cairo {
    /// Fills what's been drawn, from a point outwards.
    func glow(_ at: (Double, Double), _ radius: Double, _ colours: [(Paint, Double)]) {
        let p = cairo_pattern_create_radial(at.0, at.1, 0, at.0, at.1, radius)
        for (i, c) in colours.enumerated() { cairo_pattern_add_color_stop_rgba(p, Double(i) / Double(max(1, colours.count - 1)), c.0.r, c.0.g, c.0.b, c.1) }
        cairo_set_source(context, p)
        cairo_fill(context)
        cairo_pattern_destroy(p)
    }
}

/// What the machine was good at: everything on the screen a sprite, and all of
/// it shrinking into the distance. (The Mac's, square for square.)
@MainActor
enum AvenueScreen {
    private static let across = 120
    static func make() -> Widget {
        moving(424, 298, 30) { c, w, h, t in
            c.roundedRectangle(0, 0, w, h, radius: 16)
            c.shade((0, 0), (0, h), [(Paint(0.15, 0.15, 0.15), 1), (Paint(0.05, 0.05, 0.05), 1)])
            c.roundedRectangle(0.75, 0.75, w - 1.5, h - 1.5, radius: 15.5)
            c.edge(h, [(Look.gold, 0.8), (Look.bronze, 0.3)], width: 1.5)
            c.save()
            c.translate(12, 12)
            c.roundedRectangle(0, 0, w - 24, h - 24, radius: 10)
            c.clip()
            road(c, w - 24, h - 24, t)
            c.restore()
            c.color(1, 1, 1, 0.14); c.roundedRectangle(12.5, 12.5, w - 25, h - 25, radius: 9.5); c.stroke(width: 1)
        }.accessibleLabel("A road at sunset, with lamps down both sides coming nearer, and a kite")
    }

    private static func road(_ c: Cairo, _ w: Double, _ h: Double, _ t: Double) {
        let px = w / Double(across), down = Int(h / px) + 1, shore = Int(Double(down) * 0.56)
        // (Edge to edge: with no joins to see, or time spent on smoothing them.)
        cairo_set_antialias(c.context, CAIRO_ANTIALIAS_NONE)
        func dot(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ p: Paint, _ a: Double = 1) { c.paint(p, a); c.rectangle(Double(x) * px, Double(y) * px, Double(w) * px, Double(h) * px); c.fill() }
        func disc(_ x: Int, _ y: Int, _ r: Int, _ a: Double = 1, _ colour: (Int) -> Paint?) {
            for v in -r...max(r, 1) where v <= r { let w = Int(Double(r * r - v * v).squareRoot() + 0.5); if let p = colour(v) { dot(x - w, y + v, w * 2 + 1, 1, p, a) } }
        }
        // Dusk, a few lines to a colour.
        for y in stride(from: 0, to: shore, by: 3) {
            let f = Double(y) / Double(shore)
            dot(0, y, across, 3, Paint(0.05 + pow(f, 1.6) * 0.9, 0.03 + pow(f, 2.4) * 0.52, 0.10 + f * 0.08))
        }
        for i in 0..<34 { dot((i * 37 + 11) % across, (i * 23 + 5) % (shore / 2), 1, 1, Look.brass, (Int(t * 3) + i) % 11 == 0 ? 0.2 : 0.6) }
        // The sun, going down in bands.
        let middle = across / 2 + Int(sin(t * 0.31) * 5)
        disc(middle, shore - 9, 19) { v in v > 2 && v % 4 == 0 ? nil : Paint(1, 0.86 - Double(v + 19) * 0.011, 0.42 - Double(v + 19) * 0.007) }
        // A town along the edge of the world.
        for i in 0..<30 {
            let h = 2 + (i * 7919 % 11) * (abs(i - 15) + 4) / 14
            dot(i * 4, shore - h, 4, h, Paint(0.16, 0.07, 0.08))
            if i % 3 != 0, h > 4 { dot(i * 4 + 1, shore - h + 2, 1, 1, Look.gold, 0.8) }
        }
        // The road: every line has its own scale.
        for y in shore..<down {
            let z = 26 / Double(y - shore + 1), stripe = Int((z + t * 1.5) * 2) & 1 == 0, wide = Int(Double(y - shore) * 1.15) + 2, x = middle + Int(Double(across / 2 - middle) * Double(y - shore) / Double(down - shore))
            dot(0, y, across, 1, stripe ? Paint(0.17, 0.09, 0.06) : Paint(0.13, 0.065, 0.05))
            dot(x - wide, y, wide * 2, 1, stripe ? Paint(0.32, 0.18, 0.10) : Paint(0.26, 0.145, 0.085))
            let edge = max(1, wide / 12)
            dot(x - wide, y, edge, 1, Look.gold, stripe ? 0.9 : 0.35); dot(x + wide - edge, y, edge, 1, Look.gold, stripe ? 0.9 : 0.35)
        }
        // Lamps down both sides, from the furthest: one picture, at any size.
        let step = (t * 0.75).truncatingRemainder(dividingBy: 1), dark = Paint(0.08, 0.05, 0.05)
        for i in stride(from: 9, through: 0, by: -1) {
            let z = Double(i) + 1.25 - step, k = 26 / z
            guard k < 60 else { continue }
            let ground = shore + Int(k), x = Double(middle) + (Double(across / 2) - Double(middle)) * min(1, k / 40), tall = k * 1.7, r = max(1, Int(k * 0.2)), dim = min(1, 0.35 + k / 24)
            for side in [-1.0, 1] {
                let cx = Int(x + side * k * 1.55), top = ground - Int(tall), w = max(1, Int(k * 0.07))
                dot(cx - w / 2, top, w, Int(tall), dark)
                dot(cx - w * 3 / 2, ground - max(1, w), w * 3, max(1, w), dark)
                cairo_set_antialias(c.context, CAIRO_ANTIALIAS_DEFAULT)
                c.paint(Look.gold, 0.13 * dim); c.circle((Double(cx) + Double(r) * 0.1) * px, (Double(top) + Double(r) * 0.1) * px, radius: Double(r) * 2.3 * px); c.fill()
                cairo_set_antialias(c.context, CAIRO_ANTIALIAS_NONE)
                disc(cx, top, r, dim) { v in Paint(1, 0.8 - Double(v + r) / Double(r * 2 + 1) * 0.3, 0.4 - Double(v + r) / Double(r * 2 + 1) * 0.25) }
                if r > 1 { dot(cx - r / 2, top - r / 2, max(1, r / 2), max(1, r / 2), Look.brass) }
            }
        }
        // A kite, on a long string.
        let kx = 36 + Int(sin(t * 0.6) * 11), ky = 17 + Int(sin(t * 0.93) * 5), lean = Int(cos(t * 0.6) * 2)
        for v in -6...8 { let w = v < 0 ? 6 + v : (8 - v) * 6 / 8; dot(kx - w + lean * v / 6, ky + v, w * 2 + 1, 1, v < 0 ? Look.brass : Look.gold); dot(kx + lean * v / 6, ky + v, 1, 1, Look.bronze) }
        for i in 1..<7 { dot(kx - i * 2 + Int(sin(t * 4 + Double(i)) * 1.6), ky + 8 + i * 2, 2, 1, i % 2 == 0 ? Look.brass : Paint(0.8, 0.25, 0.13)) }
        c.color(0, 0, 0, 0.18)
        for y in stride(from: 0, to: h, by: 3) { c.rectangle(0, y, w, 1) }
        c.fill()
        cairo_set_antialias(c.context, CAIRO_ANTIALIAS_DEFAULT)
    }
}

private extension Cairo {
    /// A line round what's been drawn, from one colour at the top to another.
    func edge(_ h: Double, _ colours: [(Paint, Double)], width: Double) {
        let p = cairo_pattern_create_linear(0, 0, 0, h)
        for (i, c) in colours.enumerated() { cairo_pattern_add_color_stop_rgba(p, Double(i), c.0.r, c.0.g, c.0.b, c.1) }
        cairo_set_source(context, p)
        cairo_set_line_width(context, width)
        cairo_stroke(context)
        cairo_pattern_destroy(p)
    }
}

@MainActor
private enum Art {
    private static func back(_ c: Cairo, _ w: Double, _ h: Double, _ a: Paint, _ b: Paint, _ from: Double, _ to: Double) {
        c.roundedRectangle(0, 0, w, h, radius: 12)
        c.clip()
        c.rectangle(0, 0, w, h)
        c.shade((0, 0), (w, h), [(a, from), (b, to)])
    }
    /// A cartridge, going in: two boards of ROMs, so it's as big as a book.
    static func cartridge() -> Widget {
        moving(200, 132, 30) { c, w, h, t in
            back(c, w, h, Look.gold, Look.bronze, 0.4, 0.12)
            let x = w / 2 - 88, y = h - 106 + 5 * sin(t * 1.3)
            for i in 1...5 { c.color(0, 0, 0, 0.09); c.roundedRectangle(x - Double(i), y + 4 - Double(i), 176 + Double(i) * 2, 110 + Double(i) * 2, radius: 7 + Double(i)); c.fill() }
            c.roundedRectangle(x, y, 176, 110, radius: 7)
            c.shade((0, y), (0, y + 110), [(Paint(0.25, 0.25, 0.25), 1), (Paint(0.09, 0.09, 0.09), 1)])
            c.color(1, 1, 1, 0.14); c.roundedRectangle(x + 0.5, y + 0.5, 175, 109, radius: 6.5); c.stroke(width: 1)
            c.color(0, 0, 0, 0.45)
            for i in 0..<11 { for side in [x + 7, x + 158] { c.roundedRectangle(side, y + 18.5 + Double(i) * 7, 11, 3, radius: 1.5); c.fill() } }
            c.save()
            c.roundedRectangle(x + 27, y + 11, 122, 68, radius: 4)
            c.clip()
            c.rectangle(x + 27, y + 11, 122, 68)
            c.shade((0, y + 11), (0, y + 79), [(Look.gold, 1), (Look.bronze, 1)])
            var line = y + 79 - 6 - 19.5
            for i in 0..<4 { let high = 1.5 + Double(i); c.color(0, 0, 0, 0.3 + 0.17 * Double(i)); c.rectangle(x + 27, line, 122, high); c.fill(); line += high + 2.5 }
            c.paint(Look.brass); c.circle(w / 2, y + 32, radius: 13); c.fill()
            c.restore()
            c.color(0.11, 0.11, 0.11); c.rectangle(0, h - 20, w, 20); c.fill()
            c.color(0, 0, 0); c.rectangle(w / 2 - 98, h - 20, 196, 5); c.fill()
        }
    }
    /// Some covers, fanned out: the user's own, or the Classics'.
    static func covers() -> Widget {
        let l = GameLibrary.shared, mine = l.games.filter { l.cover($0) != nil }.prefix(5)
        let all: [Cover.What] = mine.count >= 5 ? mine.map { .of($0) } : [6, 3, 1, 2, 17].map { .of(Classic.all[$0]) }
        return DrawingArea(width: 200, height: 132) { c, w, h in
            back(c, w, h, Look.bronze, Look.night, 0.42, 0.1)
            for i in [0, 4, 1, 3, 2] {
                let place = Double(i) - 2
                c.save()
                c.translate(w / 2 + place * 42, h / 2 + 48 + abs(place) * 7)
                cairo_rotate(c.context, place * 9 * .pi / 180)
                c.translate(-42, -84)
                c.color(0, 0, 0, 0.35); c.roundedRectangle(-2, 0, 88, 88, radius: 7); c.fill()
                c.roundedRectangle(0, 0, 84, 84, radius: 5)
                c.clip()
                Cover.draw(c, all[i], 84, 84)
                c.restore()
            }
        }.canTarget(false)
    }
    /// Code scrolling past a breakpoint.
    private static let lines = ["movem.l d0-d7/a0-a6,-(sp)", "lea     Lark,a0", "move.w  Speed,d0", "add.w   d0,(a0)", "bsr     Draw", "tst.w   Lives", "beq.s   GameOver", "move.w  #$8200,(a5)", "dbra    d7,Next", "movem.l (sp)+,d0-d7/a0-a6", "move.b  d0,$300001", "bra.s   Loop"]
    static func code() -> Widget {
        moving(200, 132, 4) { c, w, h, t in
            back(c, w, h, Look.brass, Look.bronze, 0.3, 0.06)
            for row in 0..<7 {
                let i = (Int(t / 0.8) + row) % lines.count, y = h / 2 + (Double(row) - 3.5) * 18, font = "Monospace 12px"
                if row == 3 { c.paint(Look.brass); c.rectangle(0, y, w, 18); c.fill() }
                if i == 4 { c.paint(row == 3 ? Look.bronze : Look.gold); c.circle(16, y + 9, radius: 4); c.fill() }
                c.color(1, 1, 1, 0.35); if row == 3 { c.color(0, 0, 0, 0.5) }; c.text(String(format: "%06X", 0x0A40 + i * 4), x: 28, y: y + 1, font: font)
                if row == 3 { c.color(0, 0, 0) } else { c.color(1, 1, 1, 0.85) }
                c.text(lines[i], x: 84, y: y + 1, font: font)
            }
        }
    }
}
