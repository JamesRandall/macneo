import Foundation
import NeoKit
import Testing
@testable import NeoAgent

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let skylark = root.appendingPathComponent("resources/programs/Skylark.asm").path

private func tools(_ open: Bool = true) throws -> NeoTools {
    let t = NeoTools(machine: HeadlessMachine())
    if open { #expect(t.call("open", ["path": skylark])["isError"] == nil) }
    return t
}
private func text(_ r: [String: Any]) -> String {
    (r["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
}

@Test func everyToolHasAGoodSchema() throws {
    let l = try tools(false).toolList
    #expect(Set(l.map { $0["name"] as! String }).count == l.count)
    #expect(JSONSerialization.isValidJSONObject(l))
    for t in l {
        let s = t["inputSchema"] as! [String: Any], p = s["properties"] as! [String: Any]
        for r in s["required"] as! [String] { #expect(p[r] != nil, "\(t["name"]!) requires \(r)") }
    }
}

@Test func debugsAProgram() throws {
    let t = try tools()
    #expect(text(t.call("run", ["seconds": 1.007])).contains("frame"))
    // A little loop in memory, that counts in D0.
    #expect(t.call("assemble", ["address": "$108000", "source": "moveq #0,d0\nloop: addq.l #1,d0\nbra.s loop", "write": true])["isError"] == nil)
    _ = t.call("add_symbol", ["name": "counting", "address": 0x108002])
    _ = t.call("set_register", ["name": "pc", "value": "$108000"])
    _ = t.call("add_breakpoint", ["address": "counting", "condition": "d0 == 9"])
    let r = text(t.call("continue", [:]))
    #expect(r.contains("counting"), "\(r)")
    #expect(text(t.call("evaluate", ["expression": "d0"])).contains("9"))
    #expect(text(t.call("disassemble", ["count": 1])).contains("addq"))
    #expect(t.call("step_back", ["count": 2])["isError"] == nil)
    #expect(text(t.call("evaluate", ["expression": "d0"])).contains("8"))
    let shot = (t.call("screenshot", [:])["content"] as! [[String: Any]])[0]
    #expect(Data(base64Encoded: shot["data"] as! String)!.starts(with: [0x89, 0x50, 0x4E, 0x47]))
}

@Test func mistakesAreExplained() throws {
    let t = try tools()
    for (n, a) in [("nope", [:]), ("press", ["buttons": ["fire"]]), ("open", [:]), ("open", ["path": "/nowhere.neo"]), ("evaluate", ["expression": "1 +"])] as [(String, [String: Any])] {
        let r = t.call(n, a)
        #expect(r["isError"] as? Bool == true && !text(r).isEmpty, "\(n)")
    }
}

@Test func needsACartridge() throws {
    let r = try tools(false).call("run", ["seconds": 1])
    #expect(r["isError"] as? Bool == true && text(r).contains("artridge"))
}

@Test func anArcadeTakesCoins() throws {
    let t = try tools(false)
    #expect(text(t.call("open", ["path": skylark, "machine": "arcade", "region": "japan"])).contains("9003"))
    _ = t.call("run", ["seconds": 14])
    func credits() -> [String] { ((((try? t.command("hardware")) as? [String: Any])?["machine"] as? [String: Any])?["credits"] as? [String]) ?? [] }
    #expect(credits().first == "00", "\(credits())")
    _ = t.call("press", ["buttons": ["coin"]])
    #expect(credits().first == "01", "\(credits())")
    let s = try t.command("switches") as? [String: Any]
    #expect(s?["arcade"] as? Bool == true && s?["canChange"] as? Bool == true && (s?["settings"] as? [Any])?.isEmpty == false)
    #expect(t.call("switches", ["cabinet": ["free": true]])["isError"] == nil)
    #expect(t.call("switches", ["cabinet": ["fee": true]])["isError"] as? Bool == true)
}

@Test func onlyABIOSIsOne() throws {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("macneo-\(UUID().uuidString).rom")
    try Data(count: 0x20000).write(to: f)
    defer { try? FileManager.default.removeItem(at: f) }
    let r = NeoTools(machine: HeadlessMachine(bios: f.path)).call("open", ["path": skylark])
    #expect(r["isError"] as? Bool == true && text(r).contains("BIOS"), "\(text(r))")
}
