import NeoKit
import CGtk
import Foundation

/// With MACNEO_SELFTEST set to a folder, the app goes through its own
/// windows with the programs that come with it, saves a picture of each
/// there, writes results.txt, and quits. Its settings and files are its own.
@MainActor
enum SelfTest {
    private static var lines: [String] = []
    private static var folder: URL { AppSettings.selfTestFolder! }

    private static func check(_ what: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "pass" : "FAIL")  \(what)\(detail.isEmpty ? "" : "  (\(detail))")")
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
    }
    private static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private static func until(_ s: Double, _ f: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if f() { return true }; await wait(0.05) }
        return f()
    }
    private static func shoot(_ id: Windows.ID, as name: String? = nil) async {
        guard let w = Windows.existing(id) else { return check("window \(id.rawValue)", false) }
        await shoot(w, as: name ?? id.rawValue)
    }
    private static func shoot(_ w: Widget, as name: String) async {
        let u = folder.appendingPathComponent("\(name).png")
        await Capture.writeAfterPaint(w, to: u.path)
        let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
        check("window \(name)", size > 2000, "\(w.width)x\(w.height), \(size) bytes")
    }

    static func start() {
        // (Its windows may well be behind somebody's.)
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Testing")
        Task {
            await run()
            Updates.test { check($0, $1) }
            ProcessInfo.processInfo.endActivity(activity)
            check("finished", true)
            Application.shared.quit()
        }
    }

    private static func run() async {
        await wait(1.5)
        let m = Machine.shared
        check("opens", Windows.existing(.welcome)?.isVisible == true)
        await shoot(.welcome)
        guard let hello = Included.all[0].url, let lanterns = Included.all[1].url, let skylark = Included.all[2].url else { return check("the programs that come with it", false) }
        Windows.open(.console)
        await wait(1)
        check("nothing's in it", !m.isOn)
        await shoot(.console, as: "console-empty")

        m.open(hello)
        check("no error opening", m.error == nil, m.error ?? "")
        check("switched on", m.isOn)
        guard let h = m.host else { return }
        check("runs", await until(5) { Double(h.published.now) > h.hz })
        await wait(3)
        check("at the right speed", abs(h.published.speed - 1) < 0.05, "\(h.published.speed)")
        m.toggleSpeed()
        await wait(2)
        check("full speed is faster", h.published.speed > 2, "\(h.published.speed)")
        m.toggleSpeed()
        check("a picture", Set(h.published.picture.pixels).count > 8, "\(Set(h.published.picture.pixels).count) colours")
        check("and it's what's in the window", Set(shown()).count > 8)
        if let i = m.renderer?.image(width: 960, height: 657), let png = i.png { try? png.write(to: folder.appendingPathComponent("television.png")) }
        await shoot(.console)

        // Input reaches it.
        let pads = { () async -> [JSON] in ((try? await h.answer { $0.object("hardware")["pads"] as? [JSON] }) ?? nil) ?? [] }
        _ = InputCenter.shared.key(6, down: true)
        await wait(0.2)
        var held = await pads().first?["buttons"] as? [String] ?? []
        check("a key is a button", held == ["a"], held.joined(separator: ","))
        InputCenter.shared.releaseKeys()
        for k in [UInt16(9), 49, 19] { _ = InputCenter.shared.key(k, down: true) }
        await wait(0.2)
        held = await pads().first?["buttons"] as? [String] ?? []
        let other = await pads().last?["buttons"] as? [String] ?? []
        check("so are the rest, and player 2 has some", held == ["d", "select"] && other == ["start"], "\(held) and \(other)")
        InputCenter.shared.releaseKeys()
        AppSettings.shared.ports[1] = .none
        InputCenter.shared.update()
        await wait(0.2)
        check("a controller can be taken out", await pads().last?["kind"] as? String == "none")
        AppSettings.shared.ports[1] = .pad
        InputCenter.shared.update()

        m.pause()
        await wait(0.1)
        let at = h.published.now
        await wait(0.3)
        check("pauses", h.published.now == at)
        m.quickSave()
        check("saves a state", FileManager.default.fileExists(atPath: m.quickURL(1).path), m.error ?? "")
        m.resume()
        await wait(1)
        m.pause()
        m.quickLoad()
        await wait(0.2)
        check("loads a state", h.published.now == at, "\(h.published.now) and \(at)")
        m.resume()
        await wait(2)
        let before = h.published.now
        m.rewind(1)
        await wait(0.1)
        check("rewinds", h.published.now < before)
        m.showingTimeline = true
        await wait(1)
        check("the timeline holds it still", m.paused)
        m.showingTimeline = false
        m.resume()

        m.toggleRecording()
        await wait(1.5)
        let movie = m.recording
        m.toggleRecording()
        await wait(1.5)
        let size = movie.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0
        check("records a movie", size > 10_000, "\(size) bytes")
        m.screenshot()
        check("no error so far", m.error == nil, m.error ?? "")

        await debugger()

        // The windows that look inside go on to the next cartridge too.
        for w in [Windows.ID.video, .chips, .debugger] { Windows.open(w) }
        // (The console's opened again after them, to be in front: GNOME doesn't ask for pictures from a window that's all behind others.)
        await wait(0.5)
        Windows.dismiss(.console)
        _ = await until(3) { Windows.existing(.console) == nil }
        Windows.open(.console)
        // (Closing it switched it off, and the first has to have one to follow.)
        m.open(hello)
        check("there's a console to switch off", await until(3) { m.host != nil })
        await wait(0.5)
        var stuck = "", waiting = "", television = "", debugging = ""
        for i in 1...10 {
            let u = i % 2 == 1 ? lanterns : hello, old = m.host
            m.open(u)
            // The last one doesn't leave anybody waiting.
            var refused = false
            Task { do { _ = try await old?.answer { $0.now } } catch { refused = true } }
            if !(await until(2) { refused }) { waiting += " \(i)" }
            if !(await until(2) { m.host != nil && VideoWindow.answered === m.host }) { stuck += " \(i)" }
            if !(await until(2) { m.host != nil && m.renderer?.drawn === m.host }) { television += " \(i)" }
            if !(await until(2) { m.debugger.answered === m.host }) { debugging += " \(i)" }
            await wait(0.02 * Double(i % 7))
        }
        check("the television goes on to the next cartridge", television.isEmpty, television)
        check("a console that's been switched off says so", waiting.isEmpty, waiting)
        check("so does video memory", stuck.isEmpty, stuck)
        check("and the debugger", debugging.isEmpty, debugging)
        for w in [Windows.ID.debugger, .video, .chips] { Windows.dismiss(w) }

        // Another cartridge, and what one keeps.
        m.open(lanterns)
        check("another cartridge", m.isOn && m.cartridge?.url == lanterns && m.error == nil, m.error ?? "")
        await wait(9)
        check("is what's in the window", m.host?.published.picture.pixels.isEmpty == false && m.title == "Lanterns", m.title)
        await shoot(.console, as: "console-lanterns")
        m.open(skylark)
        // (Past the system's own name, and into a game.)
        await wait(6)
        _ = InputCenter.shared.key(36, down: true)
        await wait(0.2)
        InputCenter.shared.releaseKeys()
        await wait(5)
        await shoot(.console, as: "console-game")
        check("it's a home machine", !m.isArcade && !m.biosName.isEmpty, m.biosName)

        // The arcade's, which keeps scores by itself, and wants a coin.
        AppSettings.shared.machine = "arcade"
        m.machineChanged()
        check("the arcade's machine", m.isArcade && m.isOn && m.error == nil, m.error ?? m.biosName)
        let file = m.ramURL(skylark), start = Data([0, 0, 0x50, 0])
        check("its memory is written", await until(20) { (try? Data(contentsOf: file))?.prefix(0x10000).range(of: start) != nil }, file.lastPathComponent)
        let credits = { () async -> [String] in ((try? await m.host?.answer { ($0.object("hardware")["machine"] as? JSON)?["credits"] as? [String] }) ?? nil) ?? [] }
        let none = await credits()
        m.insertCoin()
        await wait(0.8)
        let some = await credits()
        check("a coin's a credit", none.first == "00" && some.first == "01", "\(none) then \(some)")
        await shoot(.console, as: "console-arcade")
        m.switchOff()
        var kept = (try? Data(contentsOf: file)) ?? Data()
        if let r = kept.prefix(0x10000).range(of: start) { kept.replaceSubrange(r, with: [0, 0, 0x43, 0x70]) }
        try? kept.write(to: file)
        m.open(skylark)
        let best = { () async -> Int in ((try? await m.host?.answer { $0.object("evaluate", ["expression": "l[Best]"])["value"] as? Int }) ?? nil) ?? 0 }
        var got = 0
        for _ in 0..<100 { got = await best(); if got == 0x4370 { break }; await wait(0.1) }
        check("and is there next time", got == 0x4370, String(got, radix: 16))
        Windows.open(.cartridge)
        await wait(1.2)
        await shoot(.cartridge)
        await settings("machine", as: "settings Machine")
        AppSettings.shared.machine = "home"
        m.machineChanged()
        check("and home again", !m.isArcade && m.isOn && m.error == nil, m.error ?? "")
        let wrong = folder.appendingPathComponent("Not a BIOS.rom")
        try? Data(count: 0x20000).write(to: wrong)
        var why = ""
        do { _ = try AppSettings.shared.addBIOS(wrong) } catch { why = error.localizedDescription }
        check("a file that isn't a BIOS is turned down", !why.isEmpty && AppSettings.shared.homeBIOS.isEmpty, why)
        try? FileManager.default.removeItem(at: wrong)

        // (The Cartridge window's still there, or closing this one would be leaving.)
        // Closing the window switches off; and the next one's drawn.
        Windows.dismiss(.console)
        check("closing the window switches off", await until(3) { !m.isOn })
        await wait(0.5)
        m.open(hello, resume: true)
        await wait(1.5)
        check("resumes where it was", Double(m.host?.published.now ?? 0) > 10 * h.hz, "\(Double(m.host?.published.now ?? 0) / h.hz) s")
        let resumed = m.host?.published.now ?? 0
        check("and goes on from there", await until(1.5) { Double(m.host?.published.now ?? 0) > Double(resumed) + 0.5 * h.hz })
        check("and the window's drawn again", m.renderer?.drawn === m.host)
        // Again, with another: what's on the screen is what's in the console.
        Windows.dismiss(.console)
        _ = await until(3) { !m.isOn }
        await wait(0.5)
        m.open(lanterns)
        check("and with another cartridge", await until(3) { m.host != nil && m.renderer?.drawn === m.host })
        m.open(hello)
        await wait(0.5)

        // What it won't take.
        let bad = folder.appendingPathComponent("Bad.neo")
        try? Data(count: 40_000).write(to: bad)
        m.open(bad)
        check("a file that isn't one is turned down", m.error != nil && m.cartridge?.url == hello, m.error ?? "")
        m.error = nil

        // The library.
        let rom = folder.appendingPathComponent("Neo Test (Europe) [!].neo")
        _ = try? Neo.command("build", ["path": hello.path, "to": rom.path])
        let n = await GameLibrary.shared.add([folder])
        check("the library finds games in a folder", n == 1 && GameLibrary.shared.games.first?.title == "Neo Test", GameLibrary.shared.games.map(\.title).joined(separator: ", "))
        for w in [Windows.ID.library, .agentSetup, .agentLog, .whatsNew] {
            Windows.open(w)
            await wait(1)
            await shoot(w)
        }
        await tabs([("library Included", LibraryWindow.make(shelf: 1)), ("library Classics", LibraryWindow.make(shelf: 2))])
        check("no error at the end", m.error == nil, m.error ?? "")
        m.switchOff()
        check("switches off", !m.isOn)
    }

    /// The window's picture, small.
    private static func shown() -> [UInt32] {
        Machine.shared.renderer?.image(width: 320, height: 240)?.pixels ?? []
    }

    /// A menu's command, as its key would have it.
    private static func press(_ command: String, _ key: String) {
        let c = Commands.all.first { $0.id == command }
        check("\(key) is \(command)’s", c?.keys.contains(key) == true)
        g_action_group_activate_action(OpaquePointer(Application.shared.app), command, nil)
    }

    private static func debugger() async {
        let m = Machine.shared, d = m.debugger
        Windows.open(.debugger)
        await wait(1)
        m.pause()
        await wait(0.4)
        let pc = d.pc
        check("the debugger has code", d.lines.count > 10 && d.lines.contains { $0.current }, "\(d.lines.count) lines")
        check("with its source", d.lines.contains { $0.file?.hasSuffix(".asm") == true || $0.file?.hasSuffix(".i") == true })
        check("and registers", d.main.count == 20 && d.sound.count == 8 && d.flags.count == 5, d.flags)
        d.step("into")
        check("steps", await until(2) { m.paused && d.pc != pc }, hexa(d.pc))
        let next = d.pc
        await wait(0.3)
        d.goBack("back")
        check("steps back", await until(2) { d.pc == pc }, "\(hexa(d.pc)) and \(hexa(pc))")
        await wait(0.3)
        // (It's often in a loop of two instructions, where the one before is the one after: so by the time as well.)
        let then = m.host?.published.now ?? 0
        press("step-into", "F7")
        check("F7 steps into", await until(2) { m.paused && d.pc == next && m.host?.published.now ?? 0 > then }, "\(hexa(d.pc)) and \(hexa(next))")
        await wait(0.3)
        press("step-back", "<Shift>F7")
        check("and ⇧F7 back", await until(2) { m.paused && d.pc == pc && m.host?.published.now == then }, "\(hexa(d.pc)) and \(hexa(pc))")
        await wait(0.3)
        d.run("add_breakpoint", ["kind": "interrupt", "source": "vertical"])
        m.resume()
        check("stops at a breakpoint", await until(2) { m.paused && m.stopReason != nil && d.breakpoints.first?.hits ?? 0 > 0 }, m.stopReason ?? "")
        await wait(0.4)
        await shoot(.debugger)
        d.run("delete_breakpoint", ["all": true])
        for s in DebuggerModel.spaces {
            d.space = s.id
            check("memory: \(s.name)", await until(1) { !d.memory.isEmpty })
        }
        d.space = "cpu"
        d.showsSound = true
        check("the sound processor's code", await until(2) { d.lines.contains { $0.current } })
        d.showsSound = false
        await wait(0.4)
        check("no debugger errors", d.error == nil, d.error ?? "")
        m.resume()
        for w in [Windows.ID.video, .chips] {
            Windows.open(w)
            await wait(1.2)
            await shoot(w)
        }
        // The other tabs, in windows of their own.
        await tabs(VideoWindow.Tab.allCases.map { ("video \($0.rawValue)", VideoWindow.make($0)) } + ChipsWindow.Tab.allCases.map { ("hardware \($0.rawValue)", ChipsWindow.make($0)) })
        let colours = { Set(m.host?.published.picture.pixels ?? []).count }, all = colours()
        for (page, name) in [("general", "settings"), ("picture", "settings Picture"), ("controllers", "settings Controllers")] { await settings(page, as: name) }
        m.hide(layers: 1)
        await wait(0.3)
        let few = colours()
        check("layers can be hidden", few < all && few > 1, "\(all) colours, then \(few)")
        m.hide(layers: 0)
        for w in [Windows.ID.debugger, .video, .chips] { Windows.dismiss(w) }
        await wait(0.3)
    }

    private static func settings(_ page: String, as name: String) async {
        SettingsWindow.show(page)
        await wait(0.8)
        if let d = SettingsWindow.open { await shoot(d, as: name); d.close() } else { check("window \(name)", false) }
        _ = await until(2) { SettingsWindow.open == nil }
    }
    private static func tabs(_ l: [(String, Window)]) async {
        for (name, w) in l {
            w.present()
            await wait(0.8)
            await shoot(w, as: name)
            w.close()
        }
    }
}
