# MacNeo: Neo Geo debugger

Debug Neo Geo programs from VS Code, running in [MacNeo](../../README.md)'s window.

Press F5 in some 68000 source, or with a configuration like this in `launch.json`:

```json
{ "type": "macneo", "request": "launch", "name": "Run", "program": "${workspaceFolder}/main.asm" }
```

MacNeo assembles `.asm` files itself. If you build with something else, make `program` the `.neo` file (or a ZIP of its ROMs) and `symbols` its listing (from vasm’s `-L`, or AS, which has your source lines), its ELF file, or a `.sym` or `.map`. `"request": "attach"` joins whatever's running in the window.

`"machine": "arcade"` puts it in an arcade machine (MVS) rather than the home one (AES), and `"region"` says where that was sold.

There are breakpoints on lines, functions, instructions and data, with conditions, counts and log messages; stepping back and running backwards, over the last minute; registers (which you can change), memory and disassembly.

To install it from here: `npx @vscode/vsce package` in this folder, then *Install from VSIX…* in VS Code.
