import Foundation
import NeoAgent
import NeoKit

let help = """
macneo-mcp: MacNeo for AI agents (MCP) and editors (DAP), over standard input and output.

  macneo-mcp --attach        Drive the console in the MacNeo window (the app must be open)
  macneo-mcp                 Drive a console of its own, without a window
  macneo-mcp --bios FILE     …with this BIOS instead of MacNeo’s own
  macneo-mcp --dap           Be a debug adapter, for VS Code and other editors
  macneo-mcp --dap --attach  …debugging in the MacNeo window
"""

var arguments = Array(CommandLine.arguments.dropFirst())
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
var bios: String?
if let i = arguments.firstIndex(of: "--bios") {
    guard i + 1 < arguments.count, FileManager.default.isReadableFile(atPath: arguments[i + 1]) else { fail("Can’t read the BIOS.") }
    bios = arguments[i + 1]
    arguments.removeSubrange(i...i + 1)
}

if arguments.contains("--help") || arguments.contains("-h") {
    print(help)
} else if let odd = arguments.first(where: { !["--attach", "--dap"].contains($0) }) {
    fail("There’s no “\(odd)” option.\n\n\(help)")
} else if arguments.contains("--attach"), arguments.contains("--dap") {
    do { try DAPRelay.run() } catch { fail(error.localizedDescription) }
} else if arguments.contains("--attach") {
    MCPServer(tools: AppConnection(), instructions: agentInstructions).run()
} else if arguments.contains("--dap") {
    DAPServer(machine: HeadlessMachine(bios: bios)).run()
} else {
    MCPServer(tools: NeoTools(machine: HeadlessMachine(bios: bios)), instructions: agentInstructions).run()
}
