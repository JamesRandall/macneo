import SwiftUI

/// The first thing MacNeo shows (unless Settings says otherwise): its
/// three parts, the console, the Game Library and the debugger, and things
/// worth trying. (After MacBeeb's and MacArch's.)
struct WelcomeScreen: View {
    static let title = "Welcome to MacNeo"
    @AppStorage(LaunchScreen.key, store: AppSettings.store) private var launch = LaunchScreen.preference
    @State private var library = GameLibrary.shared
    @State private var unseen = WhatsNew.unseen

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            hero
            HStack(alignment: .top, spacing: 18) { consoleCard; gamesCard; debugCard }
                .fixedSize(horizontal: false, vertical: true)
            explore
            footer
        }
        .padding(.horizontal, 36).padding(.top, 30).padding(.bottom, 22)
        .frame(width: 1060)
        .background(HomeBackground())
        .preferredColorScheme(.dark)
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: Machine.canOpen) else { return false }
            go { Machine.shared.open(u) }
            return true
        }
    }

    private func go(_ action: () -> Void) {
        action()
        Windows.dismiss?(id: Windows.ID.welcome.rawValue)
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 32) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Welcome to").font(.title2.weight(.medium)).foregroundStyle(.secondary)
                Text("MacNeo")
                    .font(.system(size: 64, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [.white, Color(white: 0.78)], startPoint: .top, endPoint: .bottom))
                Text("The Neo Geo on your Mac: the big black one at home, or the cabinet in the arcade. Put a cartridge in and play, look through your library, or take the whole machine apart while it runs.")
                    .font(.title3).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 470, alignment: .leading)
                StickAndButtons().padding(.top, 4)
            }
            Spacer(minLength: 0)
            AvenueScreen().frame(width: 400, height: 274)
        }
    }

    // MARK: The three parts

    private var consoleCard: some View {
        WelcomeCard(colour: Theme.gold, symbol: "gamecontroller", title: "The Console",
                    blurb: "At home with a memory card, or in an arcade with a pocketful of coins that never runs out. Plug in a controller, or two, or play from the keyboard. Rewind when it goes wrong.") {
            CartridgeArt()
        } actions: {
            if let g = library.recent.first {
                Button { go { Machine.shared.open(g.url, resume: Machine.shared.hasResume(g.url)) } } label: {
                    Label("Continue \(g.title)", systemImage: "play.fill").lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
                .help("Pick up where you left off")
            }
            Button { if let u = Included.all[0].url { go { Machine.shared.open(u) } } } label: { Label("Try a Demo", systemImage: "sparkles.tv").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large)
                .help("One of the programs that come with MacNeo")
            Button { let m = Machine.shared; m.openCartridge(); if m.isOn { go {} } } label: { Label("Open a Cartridge…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity) }
                .goldButton().controlSize(.large)
                .help("A .neo file, or a ZIP of a game’s ROMs. Or 68000 source")
        }
    }

    private var gamesCard: some View {
        WelcomeCard(colour: Theme.bronze, symbol: "books.vertical", title: "Game Library",
                    blurb: "Drag in your games, or a whole folder of them, and they’re sorted, named and ready. With the Neo Classics, a Top 25 to look out on your shelves.") {
            CoverFan()
        } actions: {
            Button { go { Windows.open(.library) } } label: { Label("Browse Games", systemImage: "gamecontroller").frame(maxWidth: .infinity) }
                .goldButton().controlSize(.large)
        }
    }

    private var debugCard: some View {
        WelcomeCard(colour: Theme.brass, symbol: "ladybug", title: "The Debugger",
                    blurb: "Step forwards, or backwards. Watch memory, look inside video memory, silence a voice, hide the sprites, patch code as it runs, and see which routine is eating the frame.") {
            CodeArt()
        } actions: {
            Button { go { Windows.open(.console); Windows.open(.video) } } label: { Label("Look at Video Memory", systemImage: "square.grid.3x3.square").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large)
            Button { go { Windows.open(.console); Windows.open(.debugger) } } label: { Label("Open the Debugger", systemImage: "hammer").frame(maxWidth: .infinity) }
                .goldButton(Theme.brass).controlSize(.large)
        }
    }

    // MARK: Explore

    private var explore: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Things to Try").font(.headline).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                ExploreTile(symbol: "brain", colour: Theme.brass, title: "Let an AI drive", detail: "Connect an agent with MCP") { Windows.open(.agentSetup) }
                ExploreTile(symbol: "lightbulb", colour: .yellow, title: "Light the lanterns", detail: "Hundreds of sprites at once") { if let u = Included.all[1].url { go { Machine.shared.open(u) } } }
                ExploreTile(symbol: "hammer", colour: .orange, title: "Read a game’s source", detail: "Skylark, in the debugger") {
                    if let u = Included.all[2].url { go { Machine.shared.open(u); Windows.open(.debugger) } }
                }
                ExploreTile(symbol: "gift", colour: Theme.gold, title: "What’s new in \(WhatsNew.version)", detail: "Everything in this version", badge: unseen ? "New" : nil) {
                    unseen = false
                    Windows.open(.whatsNew)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("When MacNeo opens, show").foregroundStyle(.secondary)
            Picker("When MacNeo opens, show", selection: $launch) { ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
            Spacer()
            Text("Window ▸ Welcome to MacNeo brings this back.").font(.callout).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Pieces

private struct WelcomeCard<Art: View, Actions: View>: View {
    let colour: Color
    let symbol: String
    var fallback: String?
    let title: String
    let blurb: String
    @ViewBuilder var art: Art
    @ViewBuilder var actions: Actions
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            art.frame(height: 132).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 8) {
                Image(systemName: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? fallback ?? "square" : symbol).foregroundStyle(colour)
                Text(title).font(.title2.weight(.bold))
            }
            Text(blurb).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            VStack(spacing: 8) { actions }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { RoundedRectangle(cornerRadius: 18).fill(.white.opacity(hovering ? 0.085 : 0.055)) }
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(LinearGradient(colors: [colour.opacity(hovering ? 0.9 : 0.45), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
        }
        .shadow(color: colour.opacity(hovering ? 0.35 : 0), radius: 22)
        .scaleEffect(hovering ? 1.012 : 1)
        .animation(.snappy(duration: 0.2), value: hovering)
        .onHover { hovering = $0 }
    }
}

private struct ExploreTile: View {
    let symbol: String, colour: Color, title: String, detail: String
    var badge: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(colour).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let badge { Text(badge).font(.caption.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 3).foregroundStyle(.black).background(colour, in: Capsule()) }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(.white.opacity(hovering ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(colour.opacity(hovering ? 0.7 : 0), lineWidth: 1.5) }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.15), value: hovering)
    }
}

private struct HomeBackground: View {
    var body: some View {
        ZStack {
            Theme.night
            RadialGradient(colors: [Theme.bronze.opacity(0.42), .clear], center: UnitPoint(x: 0.05, y: 0), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Theme.gold.opacity(0.2), .clear], center: UnitPoint(x: 1, y: 0.15), startRadius: 0, endRadius: 560)
            RadialGradient(colors: [Theme.bronze.opacity(0.2), .clear], center: UnitPoint(x: 0.5, y: 1.1), startRadius: 0, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

/// A joystick with a ball on top, and a row of four buttons.
struct StickAndButtons: View {
    var size = 20.0
    var body: some View {
        HStack(spacing: size * 0.55) {
            ZStack(alignment: .top) {
                Capsule().fill(LinearGradient(colors: [Color(white: 0.75), Color(white: 0.35)], startPoint: .leading, endPoint: .trailing)).frame(width: size * 0.24, height: size * 1.1).padding(.top, size * 0.6)
                Circle().fill(RadialGradient(colors: [Theme.brass, Theme.gold, Theme.bronze], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size * 0.75)).frame(width: size * 0.95, height: size * 0.95)
            }
            .rotationEffect(.degrees(12), anchor: .bottom)
            .padding(.trailing, size * 0.5)
            ForEach(Array(["A", "B", "C", "D"].enumerated()), id: \.offset) { i, l in
                Circle().fill(RadialGradient(colors: [Color(white: 0.36), Color(white: 0.07)], center: UnitPoint(x: 0.35, y: 0.25), startRadius: 0, endRadius: size))
                    .frame(width: size * 1.35, height: size * 1.35)
                    .overlay { Circle().strokeBorder(Theme.gold, lineWidth: size * 0.09) }
                    .overlay { Text(l).font(.system(size: size * 0.7, weight: .heavy, design: .rounded)).foregroundStyle(Theme.brass) }
                    // (In the curve that fingers make.)
                    .offset(y: [0.3, 0, -0.06, 0.06][i] * size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A cartridge, going in: two boards of ROMs, so it’s as big as a book.
private struct CartridgeArt: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { c in
            let t = c.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [Theme.gold.opacity(0.4), Theme.bronze.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 7).fill(LinearGradient(colors: [Color(white: 0.25), Color(white: 0.09)], startPoint: .top, endPoint: .bottom))
                        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.14), lineWidth: 1) }
                        .overlay(alignment: .leading) { ridges.padding(.leading, 7) }
                        .overlay(alignment: .trailing) { ridges.padding(.trailing, 7) }
                    RoundedRectangle(cornerRadius: 4)
                        .fill(LinearGradient(colors: [Theme.gold, Theme.bronze], startPoint: .top, endPoint: .bottom))
                        .overlay(alignment: .bottom) { VStack(spacing: 2.5) { ForEach(0..<4) { i in Rectangle().fill(.black.opacity(0.3 + 0.17 * Double(i))).frame(height: 1.5 + Double(i)) } }.padding(.bottom, 6) }
                        .overlay(alignment: .top) { Circle().fill(Theme.brass).frame(width: 26, height: 26).padding(.top, 8) }
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .frame(width: 122, height: 68).padding(.top, 11)
                }
                .frame(width: 176, height: 110)
                .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
                .offset(y: 4 + 5 * sin(t * 1.3))
                Rectangle().fill(Color(white: 0.11)).frame(height: 20).overlay(alignment: .top) { Rectangle().fill(.black).frame(width: 196, height: 5) }
            }
        }
        .accessibilityHidden(true)
    }
    private var ridges: some View { VStack(spacing: 4) { ForEach(0..<11) { _ in Capsule().fill(.black.opacity(0.45)).frame(width: 11, height: 3) } } }
}

/// Some covers, fanned out: the user's own, or the Classics'.
private struct CoverFan: View {
    @State private var library = GameLibrary.shared
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.bronze.opacity(0.42), Theme.night.opacity(0.1)], startPoint: .topLeading, endPoint: .bottomTrailing)
            let mine = library.games.filter { library.cover($0) != nil }.prefix(5)
            ForEach(0..<5) { i in
                let place = Double(i) - 2
                Group {
                    if mine.count >= 5 { CoverView(game: mine[i]) } else { DrawnCover(classic: Classic.all[[6, 3, 1, 2, 17][i]]) }
                }
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
                .rotationEffect(.degrees(place * 9), anchor: .bottom)
                .offset(x: place * 42, y: abs(place) * 7 + 6)
                .zIndex(-abs(place))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Code scrolling past a breakpoint.
private struct CodeArt: View {
    static let code = ["movem.l d0-d7/a0-a6,-(sp)", "lea     Lark,a0", "move.w  Speed,d0", "add.w   d0,(a0)", "bsr     Draw", "tst.w   Lives", "beq.s   GameOver", "move.w  #$8200,(a5)", "dbra    d7,Next", "movem.l (sp)+,d0-d7/a0-a6", "move.b  d0,$300001", "bra.s   Loop"]
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.8)) { c in
            let n = Int(c.date.timeIntervalSinceReferenceDate / 0.8)
            ZStack(alignment: .leading) {
                LinearGradient(colors: [Theme.brass.opacity(0.3), Theme.bronze.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(0..<7) { row in
                        let i = (n + row) % Self.code.count
                        HStack(spacing: 8) {
                            Circle().fill(i == 4 ? Theme.gold : .clear).frame(width: 8, height: 8)
                            Text(String(format: "%06X", 0x0A40 + i * 4)).foregroundStyle(.white.opacity(0.35))
                            Text(Self.code[i]).foregroundStyle(row == 3 ? Color.black : .white.opacity(0.85)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .background(row == 3 ? Theme.brass : .clear)
                    }
                }
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            }
        }
        .accessibilityHidden(true)
    }
}

/// What the machine was good at: everything on the screen a sprite, and all of
/// it shrinking into the distance.
struct AvenueScreen: View {
    private static let across = 120
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { c in
            let t = c.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
            Canvas { g, size in
                let across = Self.across, px = size.width / Double(across), down = Int(size.height / px) + 1, shore = Int(Double(down) * 0.56)
                func dot(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Color) { g.fill(Path(CGRect(x: Double(x) * px, y: Double(y) * px, width: Double(w) * px + 0.4, height: Double(h) * px + 0.4)), with: .color(c)) }
                func disc(_ x: Int, _ y: Int, _ r: Int, _ c: (Int) -> Color?) {
                    for v in -r...max(r, 1) where v <= r { let w = Int(Double(r * r - v * v).squareRoot() + 0.5); if let c = c(v) { dot(x - w, y + v, w * 2 + 1, 1, c) } }
                }
                // Dusk, a few lines to a colour.
                for y in stride(from: 0, to: shore, by: 3) {
                    let f = Double(y) / Double(shore)
                    dot(0, y, across, 3, Color(red: 0.05 + pow(f, 1.6) * 0.9, green: 0.03 + pow(f, 2.4) * 0.52, blue: 0.10 + f * 0.08))
                }
                for i in 0..<34 { dot((i * 37 + 11) % across, (i * 23 + 5) % (shore / 2), 1, 1, Theme.brass.opacity((Int(t * 3) + i) % 11 == 0 ? 0.2 : 0.6)) }
                // The sun, going down in bands.
                let middle = across / 2 + Int(sin(t * 0.31) * 5)
                disc(middle, shore - 9, 19) { v in v > 2 && v % 4 == 0 ? nil : Color(red: 1, green: 0.86 - Double(v + 19) * 0.011, blue: 0.42 - Double(v + 19) * 0.007) }
                // A town along the edge of the world.
                for i in 0..<30 {
                    let h = 2 + (i * 7919 % 11) * (abs(i - 15) + 4) / 14
                    dot(i * 4, shore - h, 4, h, Color(red: 0.16, green: 0.07, blue: 0.08))
                    if i % 3 != 0, h > 4 { dot(i * 4 + 1, shore - h + 2, 1, 1, Theme.gold.opacity(0.8)) }
                }
                // The road: every line has its own scale.
                for y in shore..<down {
                    let z = 26 / Double(y - shore + 1), stripe = Int((z + t * 1.5) * 2) & 1 == 0, wide = Int(Double(y - shore) * 1.15) + 2, x = middle + Int(Double(across / 2 - middle) * Double(y - shore) / Double(down - shore))
                    dot(0, y, across, 1, stripe ? Color(red: 0.17, green: 0.09, blue: 0.06) : Color(red: 0.13, green: 0.065, blue: 0.05))
                    dot(x - wide, y, wide * 2, 1, stripe ? Color(red: 0.32, green: 0.18, blue: 0.10) : Color(red: 0.26, green: 0.145, blue: 0.085))
                    let edge = max(1, wide / 12)
                    dot(x - wide, y, edge, 1, Theme.gold.opacity(stripe ? 0.9 : 0.35)); dot(x + wide - edge, y, edge, 1, Theme.gold.opacity(stripe ? 0.9 : 0.35))
                }
                // Lamps down both sides, from the furthest: one picture, at any size.
                let step = (t * 0.75).truncatingRemainder(dividingBy: 1)
                for i in stride(from: 9, through: 0, by: -1) {
                    let z = Double(i) + 1.25 - step, k = 26 / z
                    guard k < 60 else { continue }
                    let ground = shore + Int(k), x = Double(middle) + (Double(across / 2) - Double(middle)) * min(1, k / 40), tall = k * 1.7, r = max(1, Int(k * 0.2)), dim = min(1, 0.35 + k / 24)
                    for side in [-1.0, 1] {
                        let cx = Int(x + side * k * 1.55), top = ground - Int(tall), w = max(1, Int(k * 0.07))
                        dot(cx - w / 2, top, w, Int(tall), Color(red: 0.08, green: 0.05, blue: 0.05))
                        dot(cx - w * 3 / 2, ground - max(1, w), w * 3, max(1, w), Color(red: 0.08, green: 0.05, blue: 0.05))
                        g.fill(Path(ellipseIn: CGRect(x: (Double(cx) - Double(r) * 2.2) * px, y: (Double(top) - Double(r) * 2.2) * px, width: Double(r) * 4.6 * px, height: Double(r) * 4.6 * px)), with: .color(Theme.gold.opacity(0.13 * dim)))
                        disc(cx, top, r) { v in Color(red: 1, green: 0.8 - Double(v + r) / Double(r * 2 + 1) * 0.3, blue: 0.4 - Double(v + r) / Double(r * 2 + 1) * 0.25).opacity(dim) }
                        if r > 1 { dot(cx - r / 2, top - r / 2, max(1, r / 2), max(1, r / 2), Theme.brass) }
                    }
                }
                // A kite, on a long string.
                let kx = 36 + Int(sin(t * 0.6) * 11), ky = 17 + Int(sin(t * 0.93) * 5), lean = Int(cos(t * 0.6) * 2)
                for v in -6...8 { let w = v < 0 ? 6 + v : (8 - v) * 6 / 8; dot(kx - w + lean * v / 6, ky + v, w * 2 + 1, 1, v < 0 ? Theme.brass : Theme.gold); dot(kx + lean * v / 6, ky + v, 1, 1, Theme.bronze) }
                for i in 1..<7 { dot(kx - i * 2 + Int(sin(t * 4 + Double(i)) * 1.6), ky + 8 + i * 2, 2, 1, i % 2 == 0 ? Theme.brass : Color(red: 0.8, green: 0.25, blue: 0.13)) }
                var y = 0.0
                while y < size.height { g.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black.opacity(0.18))); y += 3 }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.14), lineWidth: 1) }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16).fill(LinearGradient(colors: [Color(white: 0.15), Color(white: 0.05)], startPoint: .top, endPoint: .bottom)).shadow(color: .black.opacity(0.6), radius: 18, y: 8))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(LinearGradient(colors: [Theme.gold.opacity(0.8), Theme.bronze.opacity(0.3)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5) }
        .shadow(color: Theme.gold.opacity(0.28), radius: 30)
        .accessibilityElement()
        .accessibilityLabel("A road at sunset, with lamps down both sides coming nearer, and a kite")
    }
}

/// What MacNeo shows when it opens.
enum LaunchScreen: String, CaseIterable, Identifiable {
    case welcome, console, library
    var id: String { rawValue }
    static let key = "launchScreen"
    var title: String {
        switch self {
        case .welcome: "The Welcome Screen"
        case .console: "The Console"
        case .library: "The Game Library"
        }
    }
    static var preference: LaunchScreen { AppSettings.store.string(forKey: key).flatMap(LaunchScreen.init) ?? .welcome }
    nonisolated static let atLaunch: LaunchScreen = AppSettings.store.string(forKey: key).flatMap(LaunchScreen.init) ?? .welcome
}

/// With the welcome screen as the opening screen, MacNeo's a place to
/// come back to: closing the last other window brings it back, and closing
/// that quits.
@MainActor
enum WelcomeReturn {
    static func start() {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let title = (note.object as? NSWindow)?.title
            MainActor.assumeIsolated {
                guard LaunchScreen.preference == .welcome, !AppSettings.isSelfTest else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !NSApp.windows.contains(where: { $0.isVisible && !($0 is NSPanel) && $0.styleMask.contains(.titled) }) else { return }
                    if title == WelcomeScreen.title { NSApp.terminate(nil) } else { Windows.open(.welcome) }
                }
            }
        }
    }
}
