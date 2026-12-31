# MacNeo

A Neo Geo emulator for the Mac and Linux, for the home machine (AES) and the arcade's (MVS): a Rust core with a native app for each (SwiftUI and Metal, or GTK 4 and libadwaita), a Game Library, a debugger that steps backwards, and an MCP server for AI agents.

![The welcome screen](docs/welcome.jpg)

It comes with three small programs of its own, and a free BIOS written for it, so there's something to run. It doesn't come with games, or with anything of SNK's: use cartridges you own.

MacNeo is a sibling of the [Acorn Playground](https://acornplayground.org) emulators, and is built the way they are:

- **[MacBeeb](https://github.com/acorn-playground/macbeeb)**: the BBC Micro
- **[MacElk](https://github.com/acorn-playground/macelk)**: the Acorn Electron
- **[MacArch](https://github.com/acorn-playground/macarch)**: the Acorn Archimedes

You can try all three in your browser at [acornplayground.org](https://acornplayground.org).

## Build and run

You need macOS 26, Xcode 26 and Rust (`rustup`, with the `aarch64-apple-darwin` target, and `x86_64-apple-darwin` for universal builds).

```sh
scripts/build-app.sh && open build/MacNeo.app
DEV=1 scripts/build-app.sh      # while working on it: quicker
```

`scripts/release.sh` makes a signed and notarised release.

### On Linux

MacNeo is a GNOME app on Linux, with the same core, library, debugger and agent tools. Releases have a `.deb` for Ubuntu and Debian (26.04's libraries or later) and a `.tar.xz` with an installer for others, for Intel and Arm. To build it you need Swift 6.2, Rust, GTK 4 and libadwaita:

```sh
scripts/linux-deps.sh           # what it builds against
scripts/install-linux.sh        # builds it, and installs it in ~/.local
```

Shortcuts use Ctrl where this page has ⌘. [docs/linux.md](docs/linux.md) has the rest.

## The app

![Skylark, one of the programs that come with it](docs/console.jpg)

- **Welcome screen**, with ways into the console, the library and the debugger. Choose what opens first at its foot.
- **Cartridges**: `.neo` files, or ZIPs of a game's ROMs. **Source**: `.asm` files are assembled and run, with their graphics, samples and Z80 program. Open one, drop it on the window, or double-click it in the Finder.
- **Game Library** (⌘L): drag in games or whole folders. They stay where they are. Covers are yours to choose. The Neo Classics shelf is a Top 25 that lights up as you add your own.
- **At home or in an arcade**, in Japan, America or Europe (Settings ▸ Machine, or the Console menu). An arcade wants coins: ⌘5, or the 5 key. The Cartridge window (⌘I) has the game's own settings, free play, and the other switches inside the cabinet.
- **States**: Quick Save ⌘S, Quick Load ⌥⌘S, four slots, or files. Games continue where you left them.
- **Memory cards and scores**: each game has a 2K memory card and 64K of an arcade machine's memory, kept in a `.sav` file, which you can copy in and out.
- **Rewind** (⌘Z, or ⌥⌘Z for the timeline) over the last minute.
- **Controllers**: anything that works with your Mac, for two players. Or the keyboard: arrows, Z, X, C and V are A, B, C and D, Return Start, Space Select, 5 and 6 coins. Change them in Settings.
- Sharp, smooth or CRT display, screenshots, movies, full speed.

### Which games

A ZIP is a set as MAME names them. Files are recognised by their names (`201-p1.p1`, `201-c1.c1` and so on), in whatever order, and a game's title by its set's name or by the number in its program. So a game MacNeo hasn't heard of still runs, if it's put together the ordinary way. If ROMs are missing, or it's a set that only has what's different from another, it says so.

The last games were encrypted. MacNeo knows them when it sees them, and doesn't undo it: as ZIPs, those with CMC42, CMC50 or PCM2 chips, or a program that NEO-SMA or NEO-PVC jumbled, are turned down with a message. As `.neo` files, which are already decrypted, they should work, as NEO-SMA's and NEO-PVC's ways of switching banks are there.

### The BIOS

MacNeo's own is in `resources/system`: 68000 and Z80 source, and a font, assembled by the core. It starts games, takes coins, runs the clock, the cards and the messages, and keeps each game's settings and scores, from what's been published about SNK's. It has no menus: no way to look at a memory card's files, and the arcade's own settings screens aren't there.

If you have the machine, you can add its BIOS in Settings ▸ Machine: a 128K file, or a ZIP with several. They're recognised by their CRC-32, or by how they start. `sfix.sfix` and `sm1.sm1` are used if they're there. The command line and `macneo-mcp` have `--bios FILE`. Save states only load with the BIOS they were made with.

## The debugger (⌘D)

![The debugger, stopped at the end of a picture](docs/debugger.png)

Disassembly with your source lines, for the 68000 and the Z80; an editor for every kind of memory; registers, the call stack and the hardware. Breakpoints on code, reads, writes, interrupts, crashes and lines of the picture, with conditions, counts, and messages instead of stopping. Step over F6, into F7, out F8, a frame F9, **back ⇧F7**, and run backwards to a breakpoint ⇧F5. Trace, profile, and change instructions as it runs.

**Video Memory** (⇧⌘D) shows the fix layer, tiles, sprites and both banks of palettes. **Hardware** shows each write to the picture's chip on the way down it, how many sprites are on each line, the raster timer, and the fourteen voices (four FM, three SSG, six ADPCM-A and ADPCM-B; click one to silence it).

Expressions work wherever an address does: `a0 + 4`, `w[$100002]`, `Main`. Symbols come from the assembler, or from a C compiler's ELF file, vasm's or vlink's listings, or a plain list of names and addresses.

**VS Code**: `Tools/vscode` is an extension that debugs in the app's window. Any editor with DAP can use `macneo-mcp --dap --attach`.

## AI agents (MCP)

MCP ▸ Connect an AI Agent… has the command for Claude Code or Codex. With `--attach` agents use the console in the window as you watch, and the Activity Log shows what they did; without it, `macneo-mcp` has a hidden one of its own. There are tools to play, look, search memory, set breakpoints, step, patch, trace and profile.

## Layout

| | |
|---|---|
| `core/` | The console, in Rust: the 68000, the Z80, the LSPC and its sprites, the YM2610, cartridges and their banks, cards and the clock; rewind, debugger, assembler, symbols. `session.rs` puts them behind named commands |
| `ffi/` | The C interface Swift uses |
| `cli/` | `macneo-cli`: runs, inspects and measures without a window |
| `resources/system/` | The BIOS, its font and its sounds |
| `resources/programs/` | Hello, Lanterns and Skylark, in 68000 source |
| `Apps/NeoKit` | Swift over the C interface |
| `Apps/MacNeo` | The app; its Linux interface is in `Linux/` |
| `Apps/System` | The libraries it uses on Linux |
| `Tools/NeoAgent`, `Tools/macneo-mcp` | MCP and DAP |

The core is deterministic: the same input gives the same machine to the cycle, which is what makes rewind and stepping backwards work. The clock on the wall is only looked at once, as a cartridge goes in.

On an M-series Mac the core runs the included programs at 18 to 21 times a real one's speed, and in WebAssembly (in Node) at 12 to 14.

## Tests

```sh
cargo test --profile quick                    # the core
swift test                                    # the agent tools (after scripts/build-core.sh)
Tests/scripts/agents.py mcp build/MacNeo.app/Contents/MacOS/macneo-mcp resources/programs/Skylark.asm
Tests/scripts/agents.py dap build/MacNeo.app/Contents/MacOS/macneo-mcp resources/programs/Skylark.asm
Tests/scripts/selftest.sh FOLDER              # the app
Tests/scripts/wasm.mjs WEBSITE                 # the WebAssembly build (after scripts/build-wasm.sh)
```

`selftest.sh` goes through the app's windows, and leaves pictures and `results.txt` in the folder. It keeps its settings and files apart from yours.

- **68000**: all 317,500 cases in 127 files of SingleStepTests' m68000 suite, for registers, memory, each bus access and time. Set `SST_68000` to its `v1` folder.
- **Z80**: all 1,604 files of the z80 suite (`SST_Z80`), and ZEXALL's 67 tests.
- **FM**: twelve scripts of register writes sound exactly as they do from Nuked OPN2, which is the YM2612: the YM2610's FM is the same design.
- **The rest of the hardware**: 21 tests of our own, written from the NeoGeo Development Wiki: sprites, shrinking, 96 to a line, animation, the fix layer, video memory, palettes, the interrupts, the watchdog, banks, what's locked, the Z80's windows, SSG and both sorts of samples. There's no free suite for these that we know of, and a test of our own can only show it does what we understood.
- **The BIOS**: 12 tests, with small games that say what they were asked for.
- **Homebrew**: Refrain, made with ngdevkit, gets through its titles to its instructions, at home and in an arcade.

## What it doesn't do yet

- Undo the encryption of the last games' ROMs (CMC42, CMC50, NEO-SMA, NEO-PVC, PCM2): see above. A few earlier games have something in the cartridge that answers back (Fatal Fury 2, Metal Slug X), and that isn't there either.
- The Neo Geo CD.
- European home machines at 50 Hz: they're all 59.19 Hz here.
- More than one cartridge in an arcade machine, linked cabinets, and the mahjong and trackball controllers.
- Shrinking down is by a table of our own, worked out from what the chip has to do, and not a copy of SNK's: which lines are left out may differ from a real one's.
- The 68000 is never made to wait for a slow ROM. And the picture's drawn a line at a time, so what changes in the middle of one shows from the next.
- A save state made mid-picture doesn't have the part already drawn.

## Thanks

To the authors of [SingleStepTests](https://github.com/SingleStepTests), of ZEXALL, and of [Nuked OPN2](https://github.com/nukeykt/Nuked-OPN2), which the FM sound was checked against; to everyone who wrote the [NeoGeo Development Wiki](https://wiki.neogeodev.org), whose list of games is in here too; to MAME, for the order of NEO-SMA's and NEO-PVC's bits; and to [ngdevkit](https://github.com/dciabrin/ngdevkit), whose homebrew was the first to run. Licences are in `Licences/`.

MacNeo is free under the GPL, version 3 or later. Neo Geo is a trademark of SNK, which has nothing to do with this.

## Licensing

This project is publicly distributed under the GNU General Public License, version 3 or later.

James Randall, as copyright holder, retains the right to distribute and license his original code under alternative terms, including incorporation into proprietary commercial products published under the Playable Things brand.

Third-party components remain subject to their respective licences. This statement does not alter the rights granted to recipients under the GNU General Public License.
