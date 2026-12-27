//! Sessions: the programs that come with it, run and looked into the way the app and an agent do.

use neo_core::asm;
use neo_core::cart::Cart;
use neo_core::console::Stop;
use neo_core::expr::Nothing;
use neo_core::session::Session;
use serde_json::{json, Value};
use std::path::PathBuf;

const PROGRAMS: [&str; 3] = ["Hello.asm", "Lanterns.asm", "Skylark.asm"];
/// Bits of a pad: as `buttons` gives them.
const A: u16 = 16;

fn program(n: &str) -> String {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../resources/programs").join(n).to_string_lossy().into()
}
fn session(n: &str) -> Session {
    Session::new(&json!({"path": program(n)})).unwrap()
}
fn ask(s: &mut Session, name: &str, a: Value) -> Value {
    s.command(name, &a).unwrap_or_else(|e| panic!("{name}: {e}"))
}
fn frames(s: &mut Session, n: u64) {
    let end = s.console.board.lspc.frame_number + n;
    while s.console.board.lspc.frame_number < end {
        s.run(10_000_000);
    }
}
/// Runs until the debugger stops it, and says why.
#[track_caller]
fn until(s: &mut Session) -> Value {
    for _ in 0..600 {
        if s.run(10_000_000) == Stop::Debugger {
            return ask(s, "stop_reason", Value::Null);
        }
    }
    panic!("it never stopped");
}
/// Past the system's picture, and to where the program starts.
#[track_caller]
fn begun(n: &str) -> Session {
    let mut s = session(n);
    ask(&mut s, "add_breakpoint", json!({"address": "Main"}));
    until(&mut s);
    ask(&mut s, "delete_breakpoint", json!({"all": true}));
    s
}
/// Skylark, with somebody playing it.
fn playing() -> Session {
    let mut s = begun("Skylark.asm");
    let start = neo_core::console::buttons(&["start"]).unwrap();
    frames(&mut s, 20);
    s.input(0, 1, start);
    frames(&mut s, 5);
    s.input(0, 1, 0);
    frames(&mut s, 5);
    assert_eq!(ask(&mut s, "evaluate", json!({"expression": "w[Playing]"}))["value"], 1);
    s
}

#[test]
fn the_same_every_time() {
    for n in PROGRAMS {
        let run = || {
            let mut s = session(n);
            for f in 0..460u16 {
                s.input(0, 1, if f > 330 { 0x100 | (f / 20 % 2) << 4 } else { 0 });
                frames(&mut s, 1);
            }
            assert!(!s.console.crashed() && s.console.board.sound.output.iter().any(|v| *v != 0), "{n}");
            assert_eq!(s.console.barked, 0, "{n} keeps the watchdog happy");
            assert!(s.console.board.lspc.frame.pixels.iter().any(|p| *p != s.console.board.lspc.frame.pixels[0]), "{n} has a picture");
            (s.console.save_state(), s.console.board.lspc.frame.pixels.clone(), std::mem::take(&mut s.console.board.sound.output))
        };
        assert!(run() == run(), "{n}");
    }
}

#[test]
fn states_go_back_to_where_they_were() {
    for n in PROGRAMS {
        let mut s = begun(n);
        frames(&mut s, 40);
        s.run(100_000);
        let state = s.console.save_state();
        let on = |s: &mut Session| {
            s.input(0, 1, 0x100);
            frames(s, 30);
            s.input(0, 1, A | 2);
            frames(s, 60);
            (s.console.save_state(), s.console.board.lspc.frame.pixels.clone())
        };
        let after = on(&mut s);
        s.load_state(&state).unwrap();
        assert!(on(&mut s) == after, "{n}");
        // Ones that are no good are turned down, and nothing's changed.
        let after = after.0;
        for cut in [5000, 70_000, after.len() - 1] {
            assert!(s.load_state(&after[..cut]).is_err() && s.console.save_state() == after, "{n}, {cut}");
        }
        assert!(s.load_state(b"nonsense").is_err());
        let other = session(PROGRAMS[(n == PROGRAMS[0]) as usize]).console.save_state();
        assert!(s.load_state(&other).unwrap_err().contains("different cartridge"));
    }
    // And one from a machine with another system in it isn't for this one.
    let arcade = Session::new(&json!({"path": program("Hello.asm"), "machine": "arcade"})).unwrap().console.save_state();
    assert!(session("Hello.asm").load_state(&arcade).is_err());
}

#[test]
fn going_back() {
    let mut s = playing();
    for f in 0..240u16 {
        s.input(0, 1, A | (f / 30 % 2) << 2);
        frames(&mut s, 1);
    }
    let (now, state, picture) = (s.console.board.now, s.console.save_state(), s.console.board.lspc.frame.pixels.clone());
    let line = ask(&mut s, "timeline", Value::Null);
    assert!(line["snapshots"].as_array().unwrap().len() >= 7);
    ask(&mut s, "rewind", json!({"seconds": 2}));
    assert!(s.console.seconds() < now as f64 / neo_core::board::HZ as f64 - 1.9);
    // And forward again: exactly, what was held and all.
    ask(&mut s, "go_to", json!({"at": now}));
    assert!(s.console.board.now == now && s.console.save_state() == state, "it's all as it was");
    assert!(s.console.board.lspc.frame.pixels == picture, "and so's the picture");

    // An instruction at a time.
    let ran = |s: &Session| s.console.cpu.instructions + s.console.cpu.interrupts;
    let before = ran(&s);
    ask(&mut s, "step", json!({"kind": "into", "count": 25}));
    until(&mut s);
    assert_eq!(ran(&s), before + 25);
    let there = (s.console.cpu.pc, s.console.cpu.d, s.console.board.now);
    ask(&mut s, "step", json!({"kind": "into"}));
    until(&mut s);
    ask(&mut s, "back", Value::Null);
    assert_eq!((s.console.cpu.pc, s.console.cpu.d, s.console.board.now), there);

    // Back to when something was last written.
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "Travel", "length": 4}));
    let r = ask(&mut s, "reverse_continue", Value::Null);
    assert!(r["reason"]["text"].as_str().unwrap().contains("to Travel"), "{r}");
    assert!(s.console.board.now < there.2);
}

/// What's changed from outside is part of the past too.
#[test]
fn going_back_over_a_change() {
    let mut s = begun("Hello.asm");
    frames(&mut s, 60);
    ask(&mut s, "assemble", json!({"address": "$10E000", "source": "moveq #0,d0\nloop: addq.l #1,d0\nbra loop", "write": true}));
    ask(&mut s, "set_register", json!({"name": "sr", "value": "$2700"}));
    ask(&mut s, "set_register", json!({"name": "pc", "value": "$10E000"}));
    ask(&mut s, "step", json!({"kind": "into", "count": 20}));
    until(&mut s);
    assert_eq!((s.console.cpu.pc, s.console.cpu.d[0]), (0x10_E004, 10));
    ask(&mut s, "back", json!({"count": 2}));
    assert_eq!((s.console.cpu.pc, s.console.cpu.d[0]), (0x10_E004, 9));
    ask(&mut s, "back", json!({"count": 18}));
    assert_eq!(s.console.cpu.pc, 0x10_E000);
}

#[test]
fn breakpoints() {
    let mut s = playing();
    // Its symbols and lines are known, from having been assembled.
    let b = ask(&mut s, "add_breakpoint", json!({"address": "New"}));
    assert!(b["file"].as_str().unwrap().ends_with("Skylark.asm") && b["place"] == "New", "{b}");
    let r = until(&mut s);
    assert_eq!((r["breakpoint"].clone(), r["text"].clone()), (b["id"].clone(), json!("Reached New")));
    // Where it was called from.
    let calls = ask(&mut s, "call_stack", Value::Null);
    let names: Vec<&str> = calls.as_array().unwrap().iter().map(|c| c["name"].as_str().unwrap_or("")).collect();
    assert_eq!(names[0], "New");
    assert!(names[1].starts_with("Frames") && names[2].starts_with("Play"), "{names:?}");
    let clear = json!({"all": true});
    ask(&mut s, "delete_breakpoint", clear.clone());

    // Memory, from the 68000 and from the Z80.
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "Frame", "length": 2, "condition": "(w[Frame] & 3) == 3"}));
    assert!(until(&mut s)["text"].as_str().unwrap().contains(" wrote $"));
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "read", "address": "Raster+80", "length": 2}));
    assert!(until(&mut s)["text"].as_str().unwrap().contains("read $"));
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "rows"}));
    assert!(until(&mut s)["text"].as_str().unwrap().starts_with("The Z80 wrote $"));
    ask(&mut s, "delete_breakpoint", clear.clone());
    // And the hardware's own registers.
    ask(&mut s, "add_breakpoint", json!({"kind": "write", "address": "$3C000A"}));
    assert!(until(&mut s)["text"].as_str().unwrap().contains(" wrote $"));
    ask(&mut s, "delete_breakpoint", clear.clone());

    // A log point doesn't stop it; ignoring lets it pass; a line of the picture; an interrupt.
    ask(&mut s, "add_breakpoint", json!({"address": "Frames", "log": "at {w[Frame]} {d0:x}"}));
    ask(&mut s, "add_breakpoint", json!({"address": "Frames", "ignore": 3}));
    let from = s.console.board.lspc.frame_number;
    until(&mut s);
    assert!((3..=4).contains(&(s.console.board.lspc.frame_number - from)));
    assert_eq!(ask(&mut s, "log", Value::Null)["lines"].as_array().unwrap().len(), 4);
    ask(&mut s, "delete_breakpoint", clear.clone());
    ask(&mut s, "add_breakpoint", json!({"kind": "scanline", "address": 100}));
    until(&mut s);
    assert_eq!(s.console.board.lspc.line, 100);
    ask(&mut s, "delete_breakpoint", clear.clone());
    for (source, routine) in [("vertical", "Blank"), ("timer", "Timer")] {
        ask(&mut s, "add_breakpoint", json!({"kind": "interrupt", "source": source}));
        until(&mut s);
        assert_eq!(s.console.cpu.pc, s.symbols.address(routine).unwrap(), "{source}");
        ask(&mut s, "delete_breakpoint", clear.clone());
    }
    for bad in [json!({"address": "nowhere"}), json!({"address": 0x3C_0000}), json!({"address": 0x201}), json!({"address": "Main", "condition": "a +"}), json!({"kind": "odd"})] {
        assert!(s.command("add_breakpoint", &bad).is_err(), "{bad}");
    }
    // Something gone wrong.
    ask(&mut s, "add_breakpoint", json!({"kind": "crash"}));
    ask(&mut s, "assemble", json!({"address": "$10E000", "source": "move.w 1,d0", "write": true}));
    ask(&mut s, "set_register", json!({"name": "pc", "value": "$10E000"}));
    assert!(until(&mut s)["text"].as_str().unwrap().starts_with("Address error at"));
}

#[test]
fn stepping() {
    let mut s = begun("Lanterns.asm");
    let source = std::fs::read_to_string(program("Lanterns.asm")).unwrap();
    let call = source.lines().position(|l| l.contains("jsr     Strip")).unwrap() as u64 + 1;
    let mut step = |k: &str| {
        ask(&mut s, "step", json!({"kind": k}));
        until(&mut s);
        let v = ask(&mut s, "status", Value::Null);
        let pc = v["pc"].as_u64().unwrap();
        (v["place"].as_str().unwrap_or("").to_string(), ask(&mut s, "source_line", json!({"address": pc}))["line"].as_u64().unwrap_or(0), s.console.cpu.a[7])
    };
    let (p, line, sp) = step("line");
    assert!(p.starts_with("Main+") && line + 1 == call, "{p} {line} {call}");
    let (_, next, _) = step("line_over");
    assert_eq!(next, call);
    // Into a call, and out of it; and over the next.
    let (p, ..) = step("into");
    assert_eq!(p, "Strip");
    let (p, l, s2) = step("out");
    assert!(p.starts_with("Main+") && l == call + 1 && s2 == sp, "{p} {l}");
    let mut at = step("line_over");
    while at.1 != call + 4 {
        at = step("line_over");
    }
    assert_eq!((step("over").1, at.2), (call + 5, sp));
    ask(&mut s, "step", json!({"kind": "scanline", "line": 30}));
    until(&mut s);
    assert_eq!(s.console.board.lspc.line, 30);
    let f = s.console.board.lspc.frame_number;
    ask(&mut s, "step", json!({"kind": "frame"}));
    until(&mut s);
    assert_eq!(s.console.board.lspc.frame_number, f + 1);
    ask(&mut s, "step", json!({"kind": "to", "address": "Ripple"}));
    until(&mut s);
    assert_eq!(s.symbols.describe(s.console.cpu.pc).unwrap(), "Ripple");
}

#[test]
fn looking_and_changing() {
    let mut s = begun("Hello.asm");
    frames(&mut s, 60);
    let v = ask(&mut s, "disassemble", json!({"address": "Say", "count": 4, "before": 2}));
    let v = v.as_array().unwrap();
    assert!(v.len() == 4 && v[2]["symbol"] == "Say" && v[2]["text"].as_str().unwrap().starts_with("lsl.w"), "{v:?}");
    // The Z80's too.
    let v = ask(&mut s, "disassemble", json!({"cpu": "sound", "count": 3, "address": 0}));
    assert!(v[0]["text"].as_str().unwrap().to_lowercase().starts_with("jp") && v.as_array().unwrap().len() == 3, "{v}");
    for n in ["registers", "hardware", "sprites", "status", "cartridge", "trace", "profile", "picture_log", "switches"] {
        ask(&mut s, n, Value::Null);
    }
    let h = ask(&mut s, "hardware", Value::Null);
    assert_eq!((h["picture"]["width"].as_u64(), h["sound"]["voices"].as_array().unwrap().len()), (Some(320), 14));
    assert!(h["sprites"]["shown"].as_u64().unwrap() > 100 && h["timer"]["on"] == true && h["z80"]["running"] == true, "{}", h["sprites"]);
    ask(&mut s, "options", json!({"logPicture": true, "mutedVoices": 0x3FFF, "hiddenLayers": 1}));
    frames(&mut s, 60);
    s.console.board.sound.output.clear();
    frames(&mut s, 5);
    assert!(s.console.board.sound.output.iter().all(|v| v.abs() < 8), "it's silent");
    assert!(ask(&mut s, "picture_log", Value::Null)["changes"].as_array().unwrap().iter().any(|c| c["name"] == "Colour" && c["line"].as_u64().unwrap() > 20));
    // All of its memories.
    for (space, at) in [("vram", 0x100u32), ("palettes", 4), ("sound", 0x100), ("ram", 0xE800), ("cpu", 0x10_E234), ("rom", 0x700), ("sram", 0x4000), ("card", 0x400)] {
        ask(&mut s, "poke", json!({"space": space, "address": at, "hex": "0246"}));
        assert_eq!(ask(&mut s, "peek", json!({"space": space, "address": at, "length": 2}))["hex"].as_str().unwrap().replace(' ', ""), "0246", "{space}");
    }
    for space in ["fix", "tiles"] {
        assert!(s.command("peek", &json!({"space": space, "address": 0x500, "length": 2})).is_ok() && s.command("poke", &json!({"space": space, "address": 0, "hex": "12"})).is_err());
    }
    assert!(s.command("poke", &json!({"space": "palettes", "address": 0x3FFF, "hex": "1234"})).is_err());
    assert!(s.command("poke", &json!({"address": 0x90_1234, "hex": "12"})).is_err());
    let f = ask(&mut s, "search", json!({"hex": "0246"}));
    assert!(f["addresses"].as_array().unwrap().contains(&json!(0x10_E234)));
    // A patch, and running it; and one for the Z80.
    ask(&mut s, "assemble", json!({"address": "$10E000", "source": "move.w #$1234,d0\nloop: bra loop", "write": true}));
    assert_eq!(ask(&mut s, "evaluate", json!({"expression": "l[$10E000]"}))["value"], 0x303C1234);
    ask(&mut s, "assemble", json!({"cpu": "sound", "address": "$F900", "source": "ld a,5\nloop: jr loop", "write": true}));
    assert_eq!(ask(&mut s, "peek", json!({"space": "sound", "address": 0x100, "length": 4}))["hex"].as_str().unwrap().replace(' ', "").to_lowercase(), "3e0518fe");
    ask(&mut s, "set_register", json!({"name": "d1", "value": 0x42}));
    assert_eq!(s.console.cpu.d[1], 0x42);
    // Profiling and tracing.
    ask(&mut s, "profile", json!({"on": true}));
    ask(&mut s, "trace", json!({"on": true}));
    frames(&mut s, 5);
    let p = ask(&mut s, "profile", json!({"on": false}));
    assert!(p["functions"].as_array().unwrap().iter().any(|f| f["name"].as_str().unwrap().starts_with("Draw")), "{p}");
    assert_eq!(ask(&mut s, "trace", json!({"on": false, "count": 10}))["lines"].as_array().unwrap().len(), 10);
    for (what, w, h) in [("screen", 320, 224), ("palette", 16, 256), ("map", 320, 256), ("sprites", 512, 768)] {
        let p = neo_core::inspect::picture(&s.console, what, &Value::Null).unwrap();
        assert_eq!((p.0, p.1, p.2.len()), (w, h, w * h), "{what}");
    }
    let p = neo_core::inspect::picture(&s.console, "tiles", &json!({"layer": "fix", "columns": 16, "rows": 4})).unwrap();
    assert_eq!((p.0, p.1), (128, 32));
    assert!(s.command("nonsense", &Value::Null).is_err());
}

/// Two names that differ only in their capitals, and numbers that aren't places.
#[test]
fn names() {
    let s = begun("Skylark.asm");
    let (big, small) = (s.symbols.address("Wait").unwrap(), s.symbols.address("wait").unwrap());
    assert!(big < 0x10_0000 && small >> 16 == 0xF0, "{big:x} {small:x}");
    assert_eq!(s.symbols.address("RingTiles"), Some(1));
    assert_eq!((s.symbols.exact(1), s.symbols.exact(2)), (None, None));
    assert_eq!(s.symbols.exact(s.symbols.address("Birds").unwrap()), Some("Birds"));
}

#[test]
fn what_an_arcade_keeps() {
    let arcade = |s: Value| {
        let mut d = json!({"path": program("Skylark.asm"), "machine": "arcade"});
        d.as_object_mut().unwrap().extend(s.as_object().cloned().unwrap_or_default());
        Session::new(&d).unwrap()
    };
    let mut s = arcade(json!({}));
    ask(&mut s, "add_breakpoint", json!({"address": "Main"}));
    until(&mut s);
    ask(&mut s, "delete_breakpoint", json!({"all": true}));
    let value = |s: &mut Session, e: &str| ask(s, "evaluate", json!({"expression": e}))["value"].as_u64().unwrap();
    assert_eq!(value(&mut s, "l[Best]"), 0x5000);
    // A better score, which the system puts away when the game hands back to it: and it's there next time.
    ask(&mut s, "poke", json!({"address": "Best", "hex": "00012500"}));
    ask(&mut s, "set_register", json!({"name": "pc", "value": "$C00444"}));
    until_main(&mut s);
    frames(&mut s, 10);
    let kept = s.console.board.save.clone();
    assert_eq!(kept.len(), neo_core::card::BACKUP + neo_core::card::CARD);
    ask(&mut s, "power_cycle", Value::Null);
    assert!(s.console.board.now < neo_core::board::HZ);
    until_main(&mut s);
    assert_eq!(value(&mut s, "l[Best]"), 0x12500);
    let mut s = arcade(json!({}));
    assert!(s.load_ram(&kept));
    until_main(&mut s);
    assert_eq!(value(&mut s, "l[Best]"), 0x12500);
    assert!(!s.load_ram(b"no"));
    // The switches the game has: how many lives.
    let w = ask(&mut s, "switches", Value::Null);
    assert_eq!(w["settings"][0]["name"].as_str().map(str::trim), Some("LIVES"), "{w}");
    ask(&mut s, "switches", json!({"settings": {"LIVES": 2}}));
    until_main(&mut s);
    assert_eq!(value(&mut s, "b[DIPS+6]"), 2);
}
fn until_main(s: &mut Session) {
    ask(s, "add_breakpoint", json!({"address": "Main"}));
    until(s);
    ask(s, "delete_breakpoint", json!({"all": true}));
}

/// At home it's a memory card that remembers; and only one that's been made ready.
#[test]
fn what_a_card_keeps() {
    let mut s = begun("Skylark.asm");
    // The system's own call to make one ready, and then the game's to save.
    ask(&mut s, "assemble", json!({"address": "$10E000", "source": "move #$2700,sr\n clr.b $10FDC4\n jsr $C00468\n move.l #$777700,Best\n moveq #3,d0\n jsr Keep\nhere: bra here", "write": true}));
    ask(&mut s, "set_register", json!({"name": "pc", "value": "$10E000"}));
    frames(&mut s, 60);
    assert_eq!(ask(&mut s, "evaluate", json!({"expression": "b[$10FDC6]"}))["value"], 0);
    let card = s.console.board.save[neo_core::card::BACKUP..].to_vec();
    let mut s = session("Skylark.asm");
    assert!(s.load_ram(&card), "just the card's");
    until_main(&mut s);
    frames(&mut s, 10);
    assert_eq!(ask(&mut s, "evaluate", json!({"expression": "l[Best]"}))["value"], 0x777700);
}

#[test]
fn what_the_assembler_makes() {
    for n in PROGRAMS {
        let rom = asm::assemble_file(&PathBuf::from(program(n)), &Nothing).unwrap().rom().unwrap().1;
        let c = Cart::new(&rom).unwrap();
        assert_eq!((c.title.as_str(), c.maker.as_str(), c.year), (n.trim_end_matches(".asm"), "MacNeo", 2026));
        // The same cartridge by itself does the same as its source.
        let path = std::env::temp_dir().join(format!("macneo-{}-{n}.neo", std::process::id()));
        std::fs::write(&path, &rom).unwrap();
        let mut a = Session::new(&json!({"path": path.to_string_lossy()})).unwrap();
        let mut b = session(n);
        frames(&mut a, 300);
        frames(&mut b, 300);
        assert!(a.console.board.lspc.frame.pixels == b.console.board.lspc.frame.pixels, "{n}");
        std::fs::remove_file(&path).unwrap();
    }
}
