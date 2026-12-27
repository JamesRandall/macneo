//! macneo-cli: a Neo Geo without a window.

use serde_json::{json, Value};
use neo_core::console::{buttons, Stop};
use neo_core::png;
use neo_core::session::{lone_command, Session};
use std::path::Path;
use std::process::exit;

const HELP: &str = "\
macneo-cli: a Neo Geo without a window.

  macneo-cli run FILE [options]       Run a cartridge (a .neo file, or a ZIP of ROMs) or 68000 source (asm, s)
      --machine NAME        home or arcade (home)
      --region NAME         auto, america, europe or japan (auto)
      --bios FILE           A BIOS of yours: 128K, or a ZIP with some in (MacNeo’s own otherwise)
      --time SECONDS        What the clock says, in seconds since 1970 (the start of 1996)
      --seconds N           Emulated seconds to run (10)
      --press AT:BUTTON[+BUTTON][:FOR]   Hold buttons at a time, for so many seconds (0.1). Repeatable
                            up, down, left, right, a, b, c, d, start, select, coin, service, test
      --screenshot FILE     Write the last frame, as a PNG
      --picture WHAT FILE   Write video memory as a PNG: tiles, map, sprites or palette (tiles:fix for the fix layer’s)
      --wav FILE            Write the sound
      --state FILE          Write a save state at the end
      --from FILE           Start from a save state
      --ram FILE            The backup memory and card: read first, if it’s there, and written at the end
      --symbols FILE        Names for addresses. (FILE.sym, .lst, .map or .elf beside a ROM are found anyway)
      --log ADDRESS=TEXT    A log point: prints TEXT, with its {expressions}, each time ADDRESS runs
      --do NAME[=JSON]      Any of the debugger’s commands, at the end: registers, hardware, disassemble… Repeatable
      --status              Print where it’s got to at the end
  macneo-cli info FILE                What a cartridge says about itself
  macneo-cli assemble FILE.asm OUT.neo  Assemble a program to a cartridge
  macneo-cli bios FILE                Which BIOS a file is
  macneo-cli bench FILE [SECONDS]     How fast it runs";

fn fail<T>(e: impl std::fmt::Display) -> T {
    eprintln!("macneo-cli: {e}");
    exit(1)
}
fn command(s: &mut Session, name: &str, a: Value) -> Value {
    s.command(name, &a).unwrap_or_else(fail)
}
fn show(v: &Value) {
    println!("{}", serde_json::to_string_pretty(v).unwrap());
}

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let arg = |i: usize| a.get(i).map(|s| s.as_str()).unwrap_or_else(|| { println!("{HELP}"); exit(2) });
    match arg(0) {
        "run" => run(&a[1..], None),
        "bench" => run(&[arg(1).to_string()], Some(a.get(2).and_then(|s| s.parse().ok()).unwrap_or(60.0))),
        "info" => show(&lone_command("look", &json!({"path": arg(1)})).unwrap_or_else(fail)),
        "bios" => show(&lone_command("bios", &json!({"path": arg(1)})).unwrap_or_else(fail)),
        "assemble" => println!("{} bytes", lone_command("build", &json!({"path": arg(1), "to": arg(2)})).unwrap_or_else(fail)["size"]),
        "help" | "--help" | "-h" => println!("{HELP}"),
        c => fail(format!("There’s no “{c}” command. Try “macneo-cli help”.")),
    }
}

fn run(a: &[String], bench: Option<f64>) {
    let (mut file, mut seconds) = (None, bench.unwrap_or(10.0));
    let mut machine = json!({});
    let (mut shot, mut wav, mut state, mut from, mut ram, mut symbols) = (None, None, None, None, None, None);
    let (mut presses, mut logs, mut pictures, mut does, mut status) = (vec![], vec![], vec![], vec![], false);
    let mut it = a.iter();
    while let Some(x) = it.next() {
        let mut next = || it.next().cloned().unwrap_or_else(|| fail(format!("{x} needs something after it.")));
        match x.as_str() {
            "--region" | "--machine" | "--bios" => machine[&x[2..]] = json!(next()),
            "--time" => machine["time"] = json!(next().parse::<u64>().unwrap_or_else(fail)),
            "--seconds" => seconds = next().parse().unwrap_or_else(fail),
            "--screenshot" => shot = Some(next()),
            "--picture" => pictures.push((next(), next())),
            "--wav" => wav = Some(next()),
            "--state" => state = Some(next()),
            "--from" => from = Some(next()),
            "--ram" => ram = Some(next()),
            "--symbols" => symbols = Some(next()),
            "--log" => logs.push(next()),
            "--do" => does.push(next()),
            "--status" => status = true,
            "--press" => {
                let n = next();
                let w: Vec<&str> = n.split(':').collect();
                let at: f64 = w[0].parse().unwrap_or_else(fail);
                let held = buttons(&w.get(1).unwrap_or(&"").split('+').collect::<Vec<_>>()).unwrap_or_else(fail);
                presses.push((at, at + w.get(2).map_or(0.1, |s| s.parse().unwrap_or_else(fail)), held));
            }
            o if o.starts_with("--") => fail(format!("There’s no {o} option.")),
            f => file = Some(f.to_string()),
        }
    }
    let file = file.unwrap_or_else(|| fail("Run what?"));
    let mut s = Session::new(&{ machine["path"] = json!(file); machine }).unwrap_or_else(fail);
    s.rewind.enabled = false;
    if let Some(p) = ram.as_ref().filter(|p| Path::new(p).exists()) {
        command(&mut s, "load_ram", json!({"path": p}));
    }
    if let Some(f) = from {
        s.load_state(&std::fs::read(f).unwrap_or_else(fail)).unwrap_or_else(fail);
    }
    if let Some(f) = symbols {
        command(&mut s, "load_symbols", json!({"path": f}));
    }
    for l in logs {
        let (at, text) = l.split_once('=').unwrap_or_else(|| fail("A log point is ADDRESS=TEXT."));
        command(&mut s, "add_breakpoint", json!({"address": at, "log": text}));
    }
    let hz = neo_core::board::HZ as f64;
    let begin = s.console.board.now;
    let end = begin + (seconds * hz) as u64;
    let start = std::time::Instant::now();
    let (mut sound, mut logged) = (Vec::new(), 0);
    while s.console.board.now < end {
        let t = (s.console.board.now - begin) as f64 / hz;
        s.input(0, 1, presses.iter().filter(|p| t >= p.0 && t < p.1).fold(0, |v, p| v | p.2));
        let stop = s.run(end - s.console.board.now);
        if wav.is_some() { s.console.take_audio(&mut sound) } else { s.console.board.sound.output.clear() }
        for l in s.debug.log.iter().filter(|l| l.number > logged) {
            println!("{:10.4}  {}", l.at as f64 / hz, l.text);
        }
        logged = s.debug.log_total;
        if stop == Stop::Debugger {
            break;
        }
        if s.console.crashed() {
            eprintln!("The processor’s been stopped, at ${:06X}.", s.console.cpu.pc);
            break;
        }
    }
    if bench.is_some() {
        let took = start.elapsed().as_secs_f64();
        println!("{seconds:.0} emulated seconds in {took:.2}: {:.1} times a real one’s speed.", seconds / took);
    }
    if let Some(p) = shot {
        let f = &s.console.board.lspc.frame;
        std::fs::write(p, png::encode(&f.pixels, f.width, 1, 1)).unwrap_or_else(fail);
    }
    for (what, p) in pictures {
        let (what, layer) = what.split_once(':').unwrap_or((&what, ""));
        command(&mut s, "save_picture", json!({"what": what, "layer": layer, "path": p}));
    }
    if let Some(p) = wav {
        let n = sound.len() as u32 * 2;
        let mut o = b"RIFF".to_vec();
        o.extend((n + 36).to_le_bytes());
        o.extend(b"WAVEfmt \x10\0\0\0\x01\0\x02\0");
        o.extend(48_000u32.to_le_bytes());
        o.extend(192_000u32.to_le_bytes());
        o.extend(b"\x04\0\x10\0data");
        o.extend(n.to_le_bytes());
        o.extend(sound.iter().flat_map(|v: &i16| v.to_le_bytes()));
        std::fs::write(p, o).unwrap_or_else(fail);
    }
    if let Some(p) = state {
        std::fs::write(p, s.console.save_state()).unwrap_or_else(fail);
    }
    if let Some(p) = ram {
        command(&mut s, "save_ram", json!({"path": p}));
    }
    for d in does {
        let (name, a) = d.split_once('=').unwrap_or((&d, "null"));
        show(&command(&mut s, name, serde_json::from_str(a).unwrap_or_else(fail)));
    }
    if status {
        show(&command(&mut s, "status", Value::Null));
    }
}
