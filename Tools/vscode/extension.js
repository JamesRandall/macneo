// Connects VS Code's debugger to MacNeo: macneo-mcp, inside the app,
// is the debug adapter. With --attach it opens the app, and debugs the console
// in its window.

const vscode = require("vscode");
const { execFile } = require("child_process");
const fs = require("fs");
const path = require("path");

const bundleID = "com.accidentalfish.macneo";

function findServer() {
  const set = vscode.workspace.getConfiguration("macneo").get("server");
  if (set) return Promise.resolve(set);
  return new Promise((resolve, reject) => {
    execFile("mdfind", [`kMDItemCFBundleIdentifier == "${bundleID}"`], (error, out) => {
      const apps = ["/Applications/MacNeo.app", ...(out || "").split("\n").filter(Boolean)];
      const found = apps.map((a) => path.join(a, "Contents/MacOS/macneo-mcp")).find((p) => fs.existsSync(p));
      if (found) resolve(found);
      else reject(new Error("MacNeo isn't installed. Put it in Applications, or set macneo.server to where macneo-mcp is."));
    });
  });
}

function activate(context) {
  context.subscriptions.push(
    vscode.debug.registerDebugAdapterDescriptorFactory("macneo", {
      async createDebugAdapterDescriptor(session) {
        const hidden = session.configuration.request === "launch" && session.configuration.window === false;
        return new vscode.DebugAdapterExecutable(await findServer(), hidden ? ["--dap"] : ["--dap", "--attach"]);
      },
    }),
    vscode.debug.registerDebugConfigurationProvider("macneo", {
      resolveDebugConfiguration(folder, config) {
        // F5 with no launch.json, on 68000 source.
        const file = vscode.window.activeTextEditor && vscode.window.activeTextEditor.document.fileName;
        if (!config.type && !config.request && file && /\.(asm|68k|x68|s)$/i.test(file)) {
          return { type: "macneo", request: "launch", name: "Run on MacNeo", program: file };
        }
        return config;
      },
    })
  );
}

module.exports = { activate, deactivate() {} };
