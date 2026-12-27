//! A console with its debugger, its last minute, and its symbols: what an
//! app, an agent or the command line drives. Anything that isn't needed
//! every frame is a named command, in and out as JSON.

use crate::board::HZ;
use crate::card::{BACKUP, CARD};
use crate::cart::Cart;
use crate::console::{Console, Stop, MACHINES, REGIONS};
use crate::debug::{self, Breakpoint, Debugger, Goal, Kind, Reason, View, KINDS, SOURCES};
use crate::pads::{BUTTONS, PORTS};
use crate::rewind::{Input, Rewinder};
use crate::symbols::Symbols;
use crate::system::{self, System};
use crate::{asm, disasm, expr, inspect, lspc, names, png, z80asm, z80dis};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;

/// When it is if nobody says: the start of 1996.
const START: u64 = 820_454_400;

struct Kept {
    state: Vec<u8>,
    at: u64,
}

pub struct Session {
    pub console: Console,
    pub debug: Debugger,
    pub rewind: Rewinder,
    pub symbols: Symbols,
    snapshots: BTreeMap<String, Kept>,
    path: PathBuf,
    /// The names of what's in a program that was assembled, which come back if symbols are cleared.
    source: Option<(asm::Program, Vec<u32>)>,
}

type Answer = Result<Value, String>;

/// Whether a file's a program to be assembled, by its name.
fn is_source(p: &Path) -> bool {
    p.extension().is_some_and(|e| ["s", "asm", "68k", "x68"].iter().any(|x| e.eq_ignore_ascii_case(x)))
}
/// A program from its source: where each part of it went, and the cartridge.
fn build(p: &Path) -> Result<(asm::Program, Vec<u32>, Cart), String> {
    let made = asm::assemble_file(p, &expr::Nothing)?;
    let (bases, rom) = made.rom()?;
    Ok((made, bases, Cart::new(&rom)?))
}

/// The system a description asks for: its `machine`, `region`, and maybe a `bios` file.
fn system(a: &Value) -> Result<System, String> {
    let one = |k: &str, or: &'static str| a[k].as_str().filter(|r| !r.is_empty()).unwrap_or(or).to_string();
    let r = one("region", "auto");
    let region = REGIONS.iter().find(|x| x.0 == r).ok_or(format!("“{r}” isn’t a region: it’s {}.", REGIONS.map(|r| r.0).join(", ")))?.1;
    let m = one("machine", "home");
    let arcade = MACHINES.iter().find(|x| x.0 == m).ok_or(format!("“{m}” isn’t a machine: it’s home or arcade."))?.1;
    match a["bios"].as_str().filter(|b| !b.is_empty()) {
        Some(b) => System::open(Path::new(b), arcade, (r != "auto").then_some(region as u8)),
        None => Ok(system::built_in(arcade, region as u8)),
    }
}

impl Session {
    /// From a description: a cartridge or a program's source at `path`; a `machine`, "home" or "arcade"; a `region`, "auto", "america",
    /// "europe" or "japan"; a `bios` file to have instead of MacNeo's own; and the `time` it is, in seconds since 1970.
    pub fn new(a: &Value) -> Result<Session, String> {
        let path = PathBuf::from(text(a, "path")?);
        let (cart, source) = if is_source(&path) {
            let (p, bases, cart) = build(&path)?;
            (cart, Some((p, bases)))
        } else {
            (Cart::open(&path)?, None)
        };
        let (system, time) = (system(a)?, a["time"].as_u64().unwrap_or(START));
        let mut s = Session {
            symbols: Symbols::default(),
            console: Console::new(Arc::new(cart), Arc::new(system), time)?, debug: Debugger::default(), rewind: Rewinder::default(), snapshots: BTreeMap::new(), path, source,
        };
        match &s.source {
            Some((p, bases)) => s.symbols.take(p, bases),
            None => {
                // Symbols that are beside it, called what it's called.
                for e in ["sym", "lst", "map", "out", "elf"] {
                    let f = s.path.with_extension(e);
                    if f.is_file() && s.symbols.load(&f).is_ok() {
                        break;
                    }
                }
            }
        }
        Ok(s)
    }

    /// Runs for up to so many clocks, or until a frame ends or the debugger stops it.
    pub fn run(&mut self, clocks: u64) -> Stop {
        let c = &mut self.console;
        self.rewind.truncate(c.board.now);
        self.rewind.capture_if_due(c);
        let target = c.board.now + clocks;
        let stop = if self.debug.active() {
            let stop = self.debug.run(c, target, &self.symbols);
            if stop == Stop::Debugger {
                // Going on from here doesn't stop here again.
                self.debug.pass = c.board.now;
            }
            stop
        } else {
            c.run(target)
        };
        c.settle();
        if stop == Stop::Debugger {
            c.compose();
        }
        stop
    }

    pub fn input(&mut self, port: usize, kind: u8, buttons: u16) {
        if port < 2 {
            self.rewind.input(&mut self.console, Input { at: 0, port, kind: kind.min(1), buttons });
        }
    }

    /// Something from outside changed the machine: the past before it still leads up to it, but doesn't lead past it.
    fn changed(&mut self) {
        self.rewind.truncate(self.console.board.now);
        self.rewind.capture(&mut self.console, true);
        self.debug.refresh(&mut self.console.board);
    }
    /// It's a different machine now: there's no past.
    fn restarted(&mut self) {
        self.rewind.reset();
        self.debug.goal = None;
        self.debug.pass = u64::MAX;
        self.debug.trace.clear();
        self.debug.refresh(&mut self.console.board);
    }

    pub fn load_state(&mut self, data: &[u8]) -> Result<(), String> {
        // (Who's plugged in now matters more than who was.)
        let ports = self.console.board.ports.clone();
        self.console.load_state(data)?;
        for (p, was) in self.console.board.ports.iter_mut().zip(ports) {
            if p.kind != was.kind {
                *p = was;
            }
        }
        self.restarted();
        Ok(())
    }

    /// Puts back what has a battery: an arcade machine's memory, and the card after it. Best before it's run.
    pub fn load_ram(&mut self, d: &[u8]) -> bool {
        let ram = &mut self.console.board.save;
        // Both, or only the backup memory, or only a card: how big it is says which.
        match d.len() {
            CARD => ram[BACKUP..].copy_from_slice(d),
            n if n == BACKUP || n == ram.len() => ram[..n].copy_from_slice(d),
            _ => return false,
        }
        self.changed();
        true
    }

    pub fn peek(&self, a: u32, out: &mut [u8]) {
        for (i, b) in out.iter_mut().enumerate() {
            *b = self.console.board.peek8(a.wrapping_add(i as u32));
        }
    }

    // MARK: Going back

    /// Steps back one instruction.
    fn back(&mut self) -> bool {
        let now = self.console.board.now;
        let Some(from) = self.rewind.before(now) else { return false };
        let mut last = None;
        let mut ran = u64::MAX;
        self.rewind.replay(&mut self.console, from, |c| {
            let there = c.board.now >= now;
            // (Not every moment of a wait.)
            if !there && c.cpu.instructions + c.cpu.interrupts != ran {
                ran = c.cpu.instructions + c.cpu.interrupts;
                last = Some(c.board.now);
            }
            there
        });
        match last {
            Some(at) => self.go_to(at),
            None => self.go_to(now) && false,
        }
    }

    fn go_to(&mut self, at: u64) -> bool {
        let ok = self.rewind.go_to(&mut self.console, at);
        if ok {
            self.debug.pass = self.console.board.now;
            self.debug.goal = None;
            self.debug.refresh(&mut self.console.board);
        }
        ok
    }

    /// Runs backwards to the last time a breakpoint would have stopped it.
    fn reverse_continue(&mut self) -> Option<Reason> {
        let now = self.console.board.now;
        let mut end = now;
        while let Some(from) = self.rewind.before(end) {
            let mut found = None;
            let (debug, symbols) = (&self.debug, &self.symbols);
            let mut was = 0;
            self.rewind.replay(&mut self.console, from, |c| {
                if c.board.now >= end {
                    return true;
                }
                if let Some(hit) = debug.would_stop(c, symbols, was) {
                    found = Some((c.board.now, hit));
                }
                was = c.cpu.pc;
                false
            });
            if let Some((at, (id, text))) = found {
                self.go_to(at);
                return Some(Reason { kind: "breakpoint".into(), text, breakpoint: Some(id) });
            }
            end = self.rewind.snapshots[from].at;
        }
        self.go_to(now);
        None
    }

    // MARK: Commands

    pub fn command(&mut self, name: &str, a: &Value) -> Answer {
        let c = &mut self.console;
        match name {
            "status" => Ok(self.status()),
            "registers" => Ok(inspect::registers(c)),
            "hardware" => Ok(inspect::hardware(c)),
            "sprites" => Ok(inspect::sprites(c)),
            "cartridge" => Ok(self.cartridge()),
            "set_register" => {
                let v = self.number(a, "value")?;
                let n = text(a, "name")?;
                if !debug::set_register(&mut self.console, n, v) {
                    return Err(format!("There’s no register called “{n}”."));
                }
                self.changed();
                Ok(json!({"name": n, "value": v}))
            }
            "peek" => {
                let at = self.number(a, "address")?;
                let n = (self.number_or(a, "length", 256)? as usize).min(1 << 20);
                let mut b = vec![0; n];
                self.peek_in(a["space"].as_str().unwrap_or("cpu"), at, &mut b)?;
                Ok(json!({"address": at, "hex": hex(&b)}))
            }
            "poke" => {
                let at = self.number(a, "address")?;
                let b = self.bytes(a)?;
                self.poke_in(a["space"].as_str().unwrap_or("cpu"), at, &b)?;
                Ok(json!({"address": at, "written": b.len()}))
            }
            "search" => self.search(a),
            "disassemble" => self.disassemble(a),
            "assemble" => {
                let at = self.number(a, "address")?;
                let view = View { c: &self.console, symbols: &self.symbols };
                let source = text(a, "source")?;
                // Bytes and where they go, and the line each is from.
                let mut lines: Vec<(u32, Vec<u8>, String)> = vec![];
                let labels: BTreeMap<String, u32>;
                if a["cpu"].as_str() == Some("sound") {
                    let p = z80asm::assemble(source, at as u16, &view)?;
                    labels = p.labels.iter().map(|l| (l.0.clone(), asm::SOUND + l.1 as u32)).collect();
                    lines.extend(p.lines.iter().map(|l| (asm::SOUND + l.address as u32, l.bytes.clone(), l.source.clone())));
                } else {
                    let p = asm::assemble(source, Some(at), &view)?;
                    let bases = p.fixed().ok_or("A patch has to say where it all goes: it can’t have sections of its own.")?;
                    let placed = p.place(&bases);
                    labels = p.labels.iter().map(|l| (l.0.clone(), l.1.map_or(0, |s| bases[s]).wrapping_add(l.2))).collect();
                    lines.extend(p.lines.iter().map(|l| (placed[l.section].0 + l.offset, placed[l.section].1[l.offset as usize..(l.offset + l.length) as usize].to_vec(), l.source.clone())));
                }
                let out: Vec<Value> = lines.iter().map(|l| json!({"address": l.0, "hex": hex(&l.1), "source": l.2})).collect();
                let write = flag(a, "write");
                if write {
                    let b = &mut self.console.board;
                    if let Some(l) = lines.iter().find(|l| !b.is_memory(l.0) && !(asm::SOUND + 0xF800..asm::SOUND + 0x1_0000).contains(&l.0)) {
                        return Err(format!("There’s no memory at ${:06X}.", l.0));
                    }
                    for l in &lines {
                        for (i, v) in l.1.iter().enumerate() {
                            b.poke8(l.0.wrapping_add(i as u32), *v);
                        }
                    }
                    self.changed();
                }
                let bytes: usize = lines.iter().map(|l| l.1.len()).sum();
                Ok(json!({"lines": out, "labels": labels, "bytes": bytes, "written": write}))
            }
            "evaluate" => {
                let v = expr::eval(text(a, "expression")?, &View { c, symbols: &self.symbols })? as u32;
                Ok(json!({"value": v, "signed": v as i32, "symbol": self.symbols.describe(v)}))
            }
            "call_stack" => {
                let frames = debug::call_stack(c);
                Ok(frames.iter().map(|f| {
                    let l = self.symbols.line(f.pc);
                    json!({"pc": f.pc, "function": f.function, "sp": f.sp, "name": self.symbols.describe(f.pc), "file": l.map(|l| l.0), "line": l.map(|l| l.1)})
                }).collect())
            }
            "breakpoints" => Ok(self.debug.breakpoints.iter().map(|b| self.describe(b)).collect()),
            "add_breakpoint" => self.add_breakpoint(a),
            "update_breakpoint" => {
                let id = a["id"].as_u64().ok_or("Which one? It needs an “id”.")? as u32;
                self.check(a)?;
                let b = self.debug.breakpoints.iter_mut().find(|b| b.id == id).ok_or(format!("There’s no breakpoint {id}."))?;
                set(b, a);
                self.debug.refresh(&mut self.console.board);
                let b = self.debug.breakpoints.iter().find(|b| b.id == id).unwrap();
                Ok(self.describe(b))
            }
            "delete_breakpoint" => {
                let before = self.debug.breakpoints.len();
                match a["id"].as_u64() {
                    Some(id) => self.debug.breakpoints.retain(|b| b.id != id as u32),
                    None if flag(a, "all") => self.debug.breakpoints.clear(),
                    None => return Err("Which one? It needs an “id”, or “all”.".into()),
                }
                self.debug.refresh(&mut self.console.board);
                Ok(json!({"deleted": before - self.debug.breakpoints.len()}))
            }
            "step" => self.step(a),
            "cancel_step" => {
                self.debug.goal = None;
                Ok(Value::Null)
            }
            "stop_reason" => Ok(self.debug.reason.as_ref().map_or(Value::Null, reason)),
            "back" => {
                let n = self.number_or(a, "count", 1)?.clamp(1, 1000);
                let mut done = 0;
                while done < n && self.back() {
                    done += 1;
                }
                if done == 0 {
                    return Err("There’s nothing further back.".into());
                }
                Ok(self.place())
            }
            "reverse_continue" => match self.reverse_continue() {
                Some(r) => {
                    let mut p = self.place();
                    p["reason"] = reason(&r);
                    Ok(p)
                }
                None => Err("None of the breakpoints was met in the time there is to go back over.".into()),
            },
            "rewind" => {
                let s = a["seconds"].as_f64().unwrap_or(1.0).max(0.0);
                let at = c.board.now.saturating_sub((s * HZ as f64) as u64);
                let at = at.max(self.rewind.oldest().ok_or("There’s nothing to go back to.")?);
                self.go_to(at);
                Ok(self.place())
            }
            "go_to" => {
                let at = a["at"].as_u64().ok_or("It needs a time, “at”.")?;
                if !self.go_to(at) {
                    return Err("That’s too long ago.".into());
                }
                Ok(self.place())
            }
            "timeline" => {
                let s: Vec<u64> = self.rewind.snapshots.iter().map(|s| s.at).collect();
                Ok(json!({"now": c.board.now, "snapshots": s, "bytes": self.rewind.bytes(), "hz": HZ}))
            }
            "trace" => self.trace(a),
            "profile" => self.profile(a),
            "log" => {
                let since = a["since"].as_u64().unwrap_or(0);
                let hz = HZ as f64;
                let lines: Vec<Value> = self.debug.log.iter().filter(|l| l.number > since).map(|l| json!({"number": l.number, "seconds": l.at as f64 / hz, "text": l.text})).collect();
                Ok(json!({"lines": lines, "last": self.debug.log_total}))
            }
            "clear_log" => {
                self.debug.log.clear();
                Ok(Value::Null)
            }
            "load_symbols" => {
                if flag(a, "replace") {
                    self.symbols.clear();
                }
                let symbols = self.symbols.load(Path::new(text(a, "path")?))?;
                Ok(json!({"symbols": symbols, "total": self.symbols.len(), "files": self.symbols.files.len()}))
            }
            "clear_symbols" => {
                self.symbols.clear();
                if let Some((p, bases)) = &self.source {
                    self.symbols.take(p, bases);
                }
                Ok(Value::Null)
            }
            "add_symbol" => {
                let at = self.number(a, "address")?;
                self.symbols.add(text(a, "name")?, at);
                Ok(json!({"address": at}))
            }
            "find_symbols" => {
                let max = self.number_or(a, "max", 100)? as usize;
                let found = self.symbols.search(a["text"].as_str().unwrap_or(""), max);
                Ok(found.iter().map(|s| json!({"name": s.0, "address": s.1})).collect())
            }
            "source_line" => {
                let at = self.number(a, "address")?;
                Ok(self.symbols.line(at).map_or(Value::Null, |(f, l)| json!({"file": f, "line": l})))
            }
            "line_address" => {
                let l = self.symbols.line_address(text(a, "file")?, self.number(a, "line")?);
                Ok(l.map_or(Value::Null, |(at, line)| json!({"address": at, "line": line})))
            }
            "source_files" => Ok(json!(self.symbols.files)),
            "power_cycle" => {
                c.power_cycle();
                self.restarted();
                Ok(self.place())
            }
            "reset" => {
                c.reset();
                self.restarted();
                Ok(self.place())
            }
            "options" => {
                if let Some(v) = a["rewind"].as_bool() {
                    self.rewind.enabled = v;
                    if !v {
                        self.rewind.reset();
                    }
                }
                if let Some(v) = a["mutedVoices"].as_u64() {
                    c.board.sound.muted = v as u16 & 0x3FFF;
                }
                if let Some(v) = a["hiddenLayers"].as_u64() {
                    c.board.lspc.hidden = v as u8 & 3;
                }
                if let Some(v) = a["logPicture"].as_bool() {
                    c.board.lspc.log_changes = v;
                }
                Ok(json!({"rewind": self.rewind.enabled, "mutedVoices": c.board.sound.muted, "hiddenLayers": c.board.lspc.hidden, "logPicture": c.board.lspc.log_changes}))
            }
            // What was written to the picture's hardware in the last frame, and where the beam was.
            "picture_log" => {
                if !c.board.lspc.log_changes {
                    c.board.lspc.log_changes = true;
                    return Ok(json!({"on": true, "changes": []}));
                }
                let max = a["max"].as_u64().unwrap_or(2000) as usize;
                let v: Vec<Value> = c.board.lspc.last_changes.iter().take(max).map(|x| {
                    json!({"line": x.line, "dot": x.dot, "register": x.register, "name": lspc::CHANGES[x.register as usize], "address": x.address, "value": x.value})
                }).collect();
                Ok(json!({"on": true, "changes": v, "total": c.board.lspc.last_changes.len()}))
            }
            "save_picture" => {
                let (w, _, px) = inspect::picture(c, a["what"].as_str().unwrap_or("screen"), a)?;
                std::fs::write(text(a, "path")?, png::encode(&px, w, 1, 1)).map_err(|e| e.to_string())?;
                Ok(json!({"width": w, "height": px.len() / w.max(1)}))
            }
            "keep" => {
                let n = a["name"].as_str().unwrap_or("snapshot").to_string();
                self.snapshots.insert(n.clone(), Kept { state: c.save_state(), at: c.board.now });
                Ok(json!({"name": n, "seconds": self.console.seconds()}))
            }
            "restore" => {
                let n = a["name"].as_str().unwrap_or("snapshot");
                let state = self.snapshots.get(n).ok_or(format!("There’s no snapshot called “{n}”."))?.state.clone();
                self.load_state(&state)?;
                Ok(self.place())
            }
            "snapshots" => {
                let hz = HZ as f64;
                Ok(self.snapshots.iter().map(|(n, k)| json!({"name": n, "seconds": k.at as f64 / hz})).collect())
            }
            "input" => {
                let port = a["port"].as_u64().unwrap_or(1).clamp(1, 2) as usize - 1;
                let p = c.board.ports[port].clone();
                let (mut kind, mut buttons) = (p.kind, p.buttons);
                if let Some(k) = a["kind"].as_str() {
                    kind = PORTS.iter().position(|x| *x == k).ok_or(format!("“{k}” isn’t a controller: {}.", PORTS.join(", ")))? as u8;
                    if kind != p.kind {
                        buttons = 0;
                    }
                }
                if let Some(l) = a["buttons"].as_array() {
                    let l: Vec<&str> = l.iter().filter_map(|b| b.as_str()).collect();
                    buttons = crate::console::buttons(&l)?;
                }
                self.input(port, kind, buttons);
                Ok(Value::Null)
            }
            "save_ram" => {
                // Everything that has a battery, or just the card.
                let d = &c.board.save[if flag(a, "card") { BACKUP } else { 0 }..];
                std::fs::write(text(a, "path")?, d).map_err(|e| e.to_string())?;
                Ok(json!({"size": d.len()}))
            }
            "load_ram" => {
                let b = std::fs::read(text(a, "path")?).map_err(|e| e.to_string())?;
                if !self.load_ram(&b) {
                    return Err("There’s nothing in it.".into());
                }
                Ok(json!({"size": b.len()}))
            }
            "clear_ram" => {
                c.board.save.fill(0);
                c.board.save[BACKUP..].copy_from_slice(&crate::card::blank(c.board.system.country));
                c.power_cycle();
                self.restarted();
                Ok(self.place())
            }
            "save_rom" => {
                let d = c.board.cart.to_neo();
                std::fs::write(text(a, "path")?, &d).map_err(|e| e.to_string())?;
                Ok(json!({"size": d.len()}))
            }
            "switches" => self.switches(a),
            _ => Err(format!("There’s no “{name}” command.")),
        }
    }

    /// The game's own settings, that an arcade machine keeps, and the switches inside it. Changing a game's settings starts it again.
    fn switches(&mut self, a: &Value) -> Answer {
        let b = &mut self.console.board;
        const NAMES: [(&str, u8); 8] = [("settings", 1), ("chutes", 2), ("mahjong", 4), ("id1", 8), ("id2", 16), ("versus", 32), ("free", 64), ("freeze", 128)];
        if let Some(o) = a["cabinet"].as_object() {
            for (k, v) in o {
                let bit = NAMES.iter().find(|n| n.0 == k).ok_or(format!("There’s no switch “{k}”: they’re {}.", NAMES.map(|n| n.0).join(", ")))?.1;
                b.switches = b.switches & !bit | if v.as_bool().unwrap_or(false) { bit } else { 0 };
            }
        }
        let dips = b.cart.dips(b.system.country as usize);
        // (They're in the arcade's memory once it's had the game in.)
        const SLOT: usize = 0x124;
        const KEPT: usize = 0x220;
        let known = b.arcade && b.save[SLOT..SLOT + 2] == b.cart.ngh_bcd();
        let mut now: [u8; 16] = match &dips {
            Some(_) if known => b.save[KEPT..KEPT + 16].try_into().unwrap(),
            Some(d) => d.normal(),
            None => [0; 16],
        };
        let mut restart = false;
        if let (Some(o), Some(d)) = (a["settings"].as_object(), &dips) {
            if !b.arcade {
                return Err("Only an arcade machine has settings for its games.".into());
            }
            if !known {
                return Err("The game has to have started once, first.".into());
            }
            for (k, v) in o {
                let s = k.parse::<usize>().ok().and_then(|i| d.settings.get(i)).or_else(|| d.settings.iter().find(|s| s.name.eq_ignore_ascii_case(k))).ok_or(format!("This game has no setting “{k}”."))?;
                let v = v.as_u64().ok_or("A setting’s a number: which of its choices, from 0.")?;
                if s.size == 2 {
                    now[s.at..s.at + 2].copy_from_slice(&(v as u16).to_be_bytes());
                } else if v > s.most as u64 {
                    return Err(format!("“{}” only goes up to {}.", s.name, s.most));
                } else {
                    now[s.at] = v as u8;
                }
            }
            b.save[KEPT..KEPT + 16].copy_from_slice(&now);
            restart = true;
        }
        let switches = b.switches;
        let out = json!({
            "arcade": b.arcade, "cabinet": NAMES.iter().map(|n| (n.0.to_string(), json!(switches & n.1 != 0))).collect::<serde_json::Map<_, _>>(), "canChange": known, "game": dips.as_ref().map(|d| d.game.clone()),
            "settings": dips.map_or(vec![], |d| d.settings.iter().enumerate().map(|(i, s)| json!({
                "number": i, "name": s.name, "kind": s.kind, "choices": s.choices, "most": s.most, "normal": s.normal, "value": if s.size == 2 { u16::from_be_bytes([now[s.at], now[s.at + 1]]) } else { now[s.at] as u16 },
            })).collect()),
        });
        if restart {
            self.console.power_cycle();
            self.restarted();
        } else if a["cabinet"].is_object() {
            self.changed();
        }
        Ok(out)
    }

    fn cartridge(&self) -> Value {
        let mut v = inspect::cart(&self.console.board.cart);
        v["path"] = json!(self.path.to_string_lossy());
        v["assembled"] = json!(self.source.is_some());
        v
    }

    fn status(&self) -> Value {
        let c = &self.console;
        let b = &c.board;
        let pc = c.cpu.pc;
        json!({
            "cartridge": self.cartridge(), "seconds": c.seconds(), "cycles": b.now, "frame": b.lspc.frame_number, "pc": pc, "place": self.symbols.describe(pc), "crashed": c.crashed(),
            "width": b.lspc.frame.width, "height": b.lspc.frame.height, "refresh": b.refresh_rate(), "region": inspect::system(&b.system)["country"], "machine": MACHINES[b.arcade as usize].0, "bios": inspect::system(&b.system), "breakpoints": self.debug.breakpoints.len(), "symbols": self.symbols.len(),
            "canRewindSeconds": self.rewind.oldest().map_or(0.0, |o| (b.now.saturating_sub(o)) as f64 / HZ as f64),
        })
    }

    fn instruction(&self, at: u32) -> disasm::Instruction {
        let b = &self.console.board;
        disasm::disassemble(at, &|a| b.peek16(a), &|a| self.symbols.label(a))
    }

    /// Where it's stopped, for the ends of steps.
    fn place(&self) -> Value {
        let c = &self.console;
        let pc = c.cpu.pc;
        let l = self.symbols.line(pc);
        json!({"pc": pc, "place": self.symbols.describe(pc), "instruction": self.instruction(pc).text, "seconds": c.seconds(), "cycles": c.board.now, "frame": c.board.lspc.frame_number, "file": l.map(|l| l.0), "line": l.map(|l| l.1)})
    }

    /// A number, or an expression that makes one.
    fn number(&self, a: &Value, key: &str) -> Result<u32, String> {
        match &a[key] {
            Value::Number(n) => n.as_i64().map(|v| v as u32).ok_or(format!("“{key}” should be a whole number.")),
            Value::String(s) => Ok(expr::eval(s, &View { c: &self.console, symbols: &self.symbols })? as u32),
            _ => Err(format!("It needs “{key}”.")),
        }
    }
    fn number_or(&self, a: &Value, key: &str, or: u32) -> Result<u32, String> {
        if a[key].is_null() { Ok(or) } else { self.number(a, key) }
    }

    /// Bytes as `hex`, `text`, or a `value` of a `size`.
    fn bytes(&self, a: &Value) -> Result<Vec<u8>, String> {
        if let Some(h) = a["hex"].as_str() {
            return unhex(h).ok_or("That isn’t hex bytes.".into());
        }
        if let Some(t) = a["text"].as_str() {
            return Ok(t.as_bytes().to_vec());
        }
        let v = self.number(a, "value").map_err(|_| "It needs “hex”, “text” or a “value”.")?;
        let n = self.number_or(a, "size", if v > 0xFFFF { 4 } else if v > 0xFF { 2 } else { 1 })?;
        if !(1..=4).contains(&n) {
            return Err("The size can be 1 to 4 bytes.".into());
        }
        Ok(v.to_be_bytes()[4 - n as usize..].to_vec())
    }

    /// Reads one of the machine's memories: they're not all where the processor can see them.
    fn peek_in(&self, space: &str, at: u32, out: &mut [u8]) -> Result<(), String> {
        let b = &self.console.board;
        let at = at as usize;
        let from = |d: &[u8], out: &mut [u8]| out.iter_mut().enumerate().for_each(|(i, o)| *o = d.get(at + i).copied().unwrap_or(0));
        let words = |d: &[u16], out: &mut [u8]| out.iter_mut().enumerate().for_each(|(i, o)| *o = d.get((at + i) / 2).map_or(0, |w| w.to_be_bytes()[(at + i) & 1]));
        match space {
            "cpu" => self.peek(at as u32, out),
            "ram" => from(&b.ram[..], out),
            "vram" => words(&b.lspc.vram, out),
            "palettes" => words(&b.lspc.palettes, out),
            "sound" => from(&b.zram[..], out),
            "rom" => from(&b.cart.rom, out),
            "sram" => from(&b.save[..BACKUP], out),
            "card" => from(&b.save[BACKUP..], out),
            "fix" => from(&b.cart.fix, out),
            // As the C ROMs have them.
            "tiles" => {
                let first = at / 128 * 16;
                let have = &b.cart.tiles[first.min(b.cart.tiles.len())..((at + out.len()).div_ceil(128) * 16).min(b.cart.tiles.len())];
                let d = lspc::encode_tiles(have);
                out.iter_mut().enumerate().for_each(|(i, o)| *o = d.get(at % 128 + i).copied().unwrap_or(0));
            }
            _ => return Err(format!("“{space}” isn’t one of its memories: they’re {}.", SPACES.join(", "))),
        }
        Ok(())
    }
    fn poke_in(&mut self, space: &str, at: u32, d: &[u8]) -> Result<(), String> {
        let b = &mut self.console.board;
        let at = at as usize;
        let size = match space {
            "cpu" => return if self.write(at as u32, d) { Ok(()) } else { Err("There’s no memory there that can be changed.".into()) },
            "ram" => 0x1_0000,
            "vram" => lspc::VRAM_SIZE * 2,
            "palettes" => 0x4000,
            "sound" => 0x800,
            "rom" => b.cart.rom.len(),
            "sram" => BACKUP,
            "card" => CARD,
            "fix" | "tiles" => return Err("What’s in the cartridge’s tiles can only be read.".into()),
            _ => return Err(format!("“{space}” isn’t one of its memories: they’re {}.", SPACES.join(", "))),
        };
        if at + d.len() > size {
            return Err(format!("That’s past the end: there are {size} bytes."));
        }
        let half = |w: u16, i: usize, v: u8| if i & 1 == 0 { w & 0xFF | (v as u16) << 8 } else { w & 0xFF00 | v as u16 };
        let now = b.now;
        for (i, v) in d.iter().enumerate().map(|(i, v)| (at + i, *v)) {
            match space {
                "ram" => b.ram[i] = v,
                "vram" => b.lspc.poke(i / 2, half(b.lspc.vram[i / 2], i, v)),
                "palettes" => b.lspc.set_colour(now, i / 2, half(b.lspc.palettes[i / 2], i, v)),
                "sound" => b.zram[i] = v,
                "rom" => Arc::make_mut(&mut b.cart).rom[i] = v,
                "card" => b.save[BACKUP + i] = v,
                _ => b.save[i] = v,
            }
        }
        self.changed();
        Ok(())
    }

    pub fn write(&mut self, at: u32, b: &[u8]) -> bool {
        let ok = b.iter().enumerate().all(|(i, v)| self.console.board.poke8(at.wrapping_add(i as u32), *v));
        self.changed();
        ok
    }

    /// Looks through the console's memory, and the cartridge's.
    fn search(&self, a: &Value) -> Answer {
        let want = self.bytes(a)?;
        if want.is_empty() {
            return Err("What for?".into());
        }
        let max = self.number_or(a, "max", 100)? as usize;
        let b = &self.console.board;
        let mut found: Vec<u32> = Vec::new();
        if let Some(l) = a["within"].as_array() {
            // Narrowing down an earlier search.
            found.extend(l.iter().filter_map(|x| x.as_u64()).map(|x| x as u32).filter(|x| want.iter().enumerate().all(|(i, w)| b.peek8(x + i as u32) == *w)));
        } else {
            let mut look = |d: &[u8], at: &dyn Fn(usize) -> u32| {
                for i in 0..(d.len() + 1).saturating_sub(want.len()) {
                    if d[i] == want[0] && d[i..i + want.len()] == want[..] {
                        found.push(at(i));
                    }
                }
            };
            look(&b.ram[..], &|i| 0x10_0000 + i as u32);
            look(&b.zram[..], &|i| asm::SOUND + 0xF800 + i as u32);
            if b.arcade {
                look(&b.save[..BACKUP], &|i| 0xD0_0000 + i as u32);
            }
        }
        let total = found.len();
        found.truncate(max);
        Ok(json!({"addresses": found, "total": total}))
    }

    fn disassemble(&self, a: &Value) -> Answer {
        let c = &self.console;
        if a["cpu"].as_str() == Some("sound") {
            let b = &c.board;
            let mut at = (self.number_or(a, "address", b.z80.pc as u32)? & 0xFFFF) as u16;
            let peek = |a: u16| b.z_read(a);
            let place = |a: u32| asm::SOUND + a;
            let mut last = None;
            return Ok((0..self.number_or(a, "count", 32)?.min(4096)).map(|_| {
                let i = z80dis::disassemble(at, &peek, &|a| self.symbols.label(place(a)));
                let mut v = json!({"address": at, "hex": spaced(&i.bytes), "current": at == b.z80.pc, "text": i.text, "target": i.target});
                if let Some(s) = self.symbols.exact(place(at as u32)) {
                    v["symbol"] = json!(s);
                }
                let l = self.symbols.line(place(at as u32));
                if let Some(l) = l.filter(|_| l != last) {
                    (v["file"], v["line"]) = (json!(l.0), json!(l.1));
                }
                last = l;
                at = at.wrapping_add(i.bytes.len() as u16);
                v
            }).collect());
        }
        let pc = c.cpu.pc;
        let target = self.number_or(a, "address", pc)? & 0xFF_FFFE;
        let mut at = target;
        let before = self.number_or(a, "before", 0)?.min(4096) as usize;
        let count = self.number_or(a, "count", 32)?.min(4096) as usize;
        if before > 0 {
            // Instructions are of any length: start well before, and it falls into step. From wherever comes out right, that is, if any does.
            let far = (before as u32 * 5 + 10).min(target) & !1;
            let mut best: Vec<u32> = vec![];
            for off in (0..10.min(far + 2)).step_by(2) {
                let (mut starts, mut q) = (vec![], target - far + off);
                while q < target {
                    starts.push(q);
                    q += self.instruction(q).length();
                }
                if q == target || best.is_empty() {
                    best = starts;
                }
                if q == target {
                    break;
                }
            }
            at = best[best.len().saturating_sub(before)..].first().copied().unwrap_or(at);
        }
        let mut last = None;
        let mut out: Vec<Value> = vec![];
        for _ in 0..count {
            let i = self.instruction(at);
            let (mut n, mut text) = (i.words.len(), i.text.clone());
            // (If it never fell into step, make it. And what isn't memory isn't instructions.)
            let short = target.wrapping_sub(at) as usize / 2;
            if at < target && short < n {
                n = short;
                text = format!("dc.w    {}", i.words[..n].iter().map(|w| format!("${w:04x}")).collect::<Vec<_>>().join(","));
            }
            if !c.board.is_memory(at) {
                (n, text) = (1, "—".into());
            }
            let mut v = json!({"address": at, "hex": words(&i.words[..n]), "current": at == pc, "text": text});
            if let Some(s) = self.symbols.exact(at) {
                v["symbol"] = json!(s);
            }
            if let Some(l) = self.symbols.line(at) {
                if last != Some(l) {
                    v["file"] = json!(l.0);
                    v["line"] = json!(l.1);
                }
                last = Some(l);
            }
            if let Some(t) = i.target {
                v["target"] = json!(t);
            }
            let here = c.board.canonical(at);
            if let Some(b) = self.debug.breakpoints.iter().find(|b| b.kind == Kind::Execute && here.wrapping_sub(c.board.canonical(b.address)) < b.length) {
                v["breakpoint"] = json!(b.id);
                v["breakpointEnabled"] = json!(b.enabled);
            }
            if let Some(p) = self.debug.profile.get(&at) {
                v["count"] = json!(p.1);
                v["cycles"] = json!(p.0 / crate::board::CPU);
            }
            if at == pc {
                if let Some(t) = self.about(&i) {
                    v["note"] = json!(t);
                }
            }
            out.push(v);
            at = at.wrapping_add(n as u32 * 2) & 0xFF_FFFF;
        }
        Ok(json!(out))
    }

    /// What's at the address the instruction about to run uses.
    fn about(&self, i: &disasm::Instruction) -> Option<String> {
        let c = &self.console;
        let (at, size) = match i.address {
            Some(a) => a,
            None => {
                // `(8,a0)`, `-(a7)` and so on: the last there is, as that's usually what matters.
                let open = i.text.rfind("a").filter(|k| i.text[*k + 1..].starts_with(|c: char| ('0'..='7').contains(&c)) && i.text[*k + 2..].starts_with([')', ',']))?;
                let from = i.text[..open].rfind('(')?;
                let reg = c.cpu.a[i.text[open + 1..open + 2].parse::<usize>().ok()?];
                let offset = i.text[from + 1..open].trim_end_matches(',');
                let (sign, digits) = offset.strip_prefix('-').map_or((1, offset), |d| (-1, d));
                let d = if digits.is_empty() { 0 } else { digits.strip_prefix('$').map_or(digits.parse().ok(), |h| i64::from_str_radix(h, 16).ok())? };
                let size = i.text.split_whitespace().next()?.rsplit_once('.').map_or(b'w', |s| s.1.as_bytes()[0]);
                let less = if i.text[..from].ends_with('-') { match size { b'b' => 1, b'l' => 4, _ => 2 } } else { 0 };
                if !i.text[open + 2..].starts_with(')') {
                    return None;
                }
                (reg.wrapping_add((d * sign) as u32).wrapping_sub(less), size)
            }
        };
        let n = match size { b'b' => 1, b'l' => 4, _ => 2 };
        (i.target != Some(at)).then(|| format!("{} = ${:0w$X}", self.symbols.name(at & 0xFF_FFFF), debug::read(&c.board, at, n), w = n as usize * 2))
    }

    /// Conditions are tried once, so mistakes show now and not later.
    fn check(&self, a: &Value) -> Result<(), String> {
        match a["condition"].as_str() {
            Some(s) if !s.is_empty() => {
                let r = expr::eval(s, &View { c: &self.console, symbols: &self.symbols });
                r.map(|_| ()).or_else(|e| if e.contains("zero") { Ok(()) } else { Err(e) })
            }
            _ => Ok(()),
        }
    }

    fn add_breakpoint(&mut self, a: &Value) -> Answer {
        let k = a["kind"].as_str().unwrap_or("execute");
        let kind = KINDS.iter().find(|x| x.0 == k).map(|x| x.1).ok_or(format!("“{k}” isn’t a kind of breakpoint: {}.", KINDS.map(|k| k.0).join(", ")))?;
        self.check(a)?;
        let address = match kind {
            Kind::Crash => self.number_or(a, "address", 0)?.min(255),
            Kind::Interrupt => match a["source"].as_str() {
                Some(s) if !s.is_empty() => SOURCES.iter().find(|x| x.0.eq_ignore_ascii_case(s)).ok_or(format!("“{s}” isn’t an interrupt: it’s vertical, timer, reset or any."))?.1,
                _ => self.number_or(a, "address", 0)?.min(7),
            },
            _ => match (a["file"].as_str(), a["line"].as_u64()) {
                (Some(f), Some(l)) => self.symbols.line_address(f, l as u32).ok_or(format!("No code came from line {l} of {f}."))?.0,
                _ => self.number(a, "address")? & 0xFF_FFFF,
            },
        };
        if kind == Kind::Execute && (address & 1 != 0 || !self.console.board.is_memory(address)) {
            return Err(format!("No code can run at ${address:06X}."));
        }
        let length = self.number_or(a, "length", 1)?;
        let id = {
            let b = self.debug.add(kind, address, length);
            set(b, a);
            b.id
        };
        self.debug.refresh(&mut self.console.board);
        let b = self.debug.breakpoints.iter().find(|b| b.id == id).unwrap();
        Ok(self.describe(b))
    }

    fn describe(&self, b: &Breakpoint) -> Value {
        let kind = KINDS.iter().find(|k| k.1 == b.kind).unwrap().0;
        let place = match b.kind {
            Kind::Interrupt if b.address == 0 => "any interrupt".into(),
            Kind::Interrupt => names::vector(24 + b.address as u8),
            Kind::Crash if b.address == 0 => "anything that’s gone wrong".into(),
            Kind::Crash => names::vector(b.address as u8),
            Kind::Scanline => format!("line {} of the picture", b.address),
            _ => self.symbols.name(b.address),
        };
        let l = if b.kind == Kind::Execute { self.symbols.line(b.address) } else { None };
        json!({
            "id": b.id, "kind": kind, "address": b.address, "length": b.length, "place": place, "condition": b.condition, "log": b.log, "ignore": b.ignore,
            "hits": b.hits, "enabled": b.enabled, "file": l.map(|l| l.0), "line": l.map(|l| l.1),
        })
    }

    /// Sets what to run to. The machine then has to be run: it stops when it's there.
    fn step(&mut self, a: &Value) -> Answer {
        let c = &self.console;
        let (pc, sp) = (c.cpu.pc, c.cpu.a[7]);
        let n = self.number_or(a, "count", 1)?.max(1) as u64;
        let line = self.symbols.line(pc).map(|(f, l)| (f.to_string(), l));
        let i = self.instruction(pc);
        let goal = match a["kind"].as_str().unwrap_or("into") {
            "into" => Goal::Instructions(n),
            // (And a loop to itself is gone past.)
            "over" if i.is_call || i.text.starts_with("trap ") || i.text.starts_with("db") && i.target == Some(pc) => Goal::At { pc: pc.wrapping_add(i.length()), sp },
            "over" => Goal::Instructions(1),
            "out" => {
                let stack = debug::call_stack(c);
                Goal::Out(stack.get(1).ok_or("It’s not clear where this returns to.")?.sp)
            }
            "frame" => Goal::Frame(c.board.lspc.frame_number + n),
            "scanline" => {
                let line = match a["line"].as_u64() {
                    Some(l) => l as u16,
                    None => c.board.lspc.line + n as u16,
                };
                Goal::Scanline(line % lspc::LINES, c.board.now)
            }
            "interrupt" => Goal::Interrupt(c.cpu.interrupts),
            "to" => Goal::At { pc: self.number(a, "address")?, sp: 0 },
            k @ ("line" | "line_over") => match line {
                Some((file, line)) => Goal::Line { file, line, over: k == "line_over", away: None },
                None => return self.step(&json!({"kind": if k == "line" { "into" } else { "over" }})),
            },
            k => return Err(format!("“{k}” isn’t a kind of step.")),
        };
        self.debug.goal = Some(goal);
        self.debug.pass = self.console.board.now;
        Ok(Value::Null)
    }

    fn trace(&mut self, a: &Value) -> Answer {
        if let Some(on) = a["on"].as_bool() {
            if on && !self.debug.trace_on {
                self.debug.trace.clear();
            }
            self.debug.trace_on = on;
        }
        let n = self.number_or(a, "count", 100)? as usize;
        let d = &self.debug;
        let lines: Vec<Value> = d.trace.iter().skip(d.trace.len().saturating_sub(n)).map(|t| {
            let i = disasm::disassemble(t.pc, &|a| t.op[(a.wrapping_sub(t.pc) / 2) as usize % 5], &|a| self.symbols.label(a));
            let list = |r: &[u32; 8]| r.iter().map(|v| format!("{v:08X}")).collect::<Vec<_>>().join(" ");
            let r = format!("D {}  A {}  SR {:04X}", list(&t.d), list(&t.a), t.sr);
            json!({"address": t.pc, "hex": words(&i.words), "cycle": t.at, "text": i.text, "place": self.symbols.describe(t.pc), "registers": r})
        }).collect();
        Ok(json!({"on": d.trace_on, "lines": lines, "kept": d.trace.len()}))
    }

    fn profile(&mut self, a: &Value) -> Answer {
        if flag(a, "clear") {
            self.debug.profile.clear();
        }
        if let Some(on) = a["on"].as_bool() {
            self.debug.profile_on = on;
        }
        let d = &self.debug;
        let total: u64 = d.profile.values().map(|p| p.0).sum();
        let max = self.number_or(a, "max", 40)? as usize;
        // By routine: each symbol's, or without symbols, each 256 bytes.
        let mut by: BTreeMap<u32, (u64, u64, String)> = BTreeMap::new();
        for (&at, &(n, count)) in &d.profile {
            let (key, name) = match self.symbols.at(at) {
                Some((s, off)) => (at - off, s.to_string()),
                None => (at & !0xFF, format!("${:06X}", at & !0xFF)),
            };
            let e = by.entry(key).or_insert((0, 0, name));
            e.0 += n;
            e.1 += count as u64;
        }
        let mut v: Vec<_> = by.into_iter().collect();
        v.sort_by_key(|x| std::cmp::Reverse(x.1 .0));
        let functions: Vec<Value> = v.iter().take(max).map(|(at, (n, count, name))| json!({
            "address": at, "name": name, "cycles": n, "instructions": count, "percent": *n as f64 * 100.0 / total.max(1) as f64,
        })).collect();
        Ok(json!({"on": d.profile_on, "cycles": total, "functions": functions}))
    }
}

pub const SPACES: [&str; 10] = ["cpu", "ram", "vram", "palettes", "sound", "rom", "sram", "card", "fix", "tiles"];

/// Commands that don't need a machine.
pub fn lone_command(name: &str, a: &Value) -> Answer {
    match name {
        // What a file is: a cartridge, or a program's source.
        "look" => {
            let p = Path::new(text(a, "path")?);
            if is_source(p) {
                let mut v = inspect::cart(&build(p)?.2);
                v["assembled"] = json!(true);
                return Ok(v);
            }
            Ok(inspect::cart(&Cart::open(p)?))
        }
        "build" => {
            let (made, _, cart) = build(Path::new(text(a, "path")?))?;
            let d = cart.to_neo();
            std::fs::write(text(a, "to")?, &d).map_err(|e| e.to_string())?;
            Ok(json!({"size": d.len(), "labels": made.labels.len()}))
        }
        // Whether a file has a BIOS in it, and which it'd be.
        "bios" => {
            let mut a = a.clone();
            a["bios"] = a["path"].clone();
            Ok(match system(&a) {
                Ok(s) => {
                    let mut v = inspect::system(&s);
                    v["valid"] = json!(true);
                    v
                }
                Err(e) => json!({"valid": false, "name": "", "error": e}),
            })
        }
        "games" => Ok(crate::cart::known().map(|k| json!({"ngh": format!("{:04}", k.ngh), "set": k.set, "title": k.title, "maker": k.maker, "year": k.year})).collect()),
        "buttons" => Ok(json!(BUTTONS)),
        _ => Err(format!("There’s no “{name}” command, without a cartridge in.")),
    }
}

fn set(b: &mut Breakpoint, a: &Value) {
    if let Some(s) = a["condition"].as_str() {
        b.condition = s.trim().into();
    }
    if let Some(s) = a["log"].as_str() {
        b.log = s.into();
    }
    if let Some(n) = a["ignore"].as_u64() {
        b.ignore = n as u32;
    }
    if let Some(v) = a["enabled"].as_bool() {
        b.enabled = v;
    }
    if let Some(v) = a["hits"].as_u64() {
        b.hits = v as u32;
    }
}

fn reason(r: &Reason) -> Value {
    json!({"kind": r.kind, "text": r.text, "breakpoint": r.breakpoint})
}
fn text<'a>(a: &'a Value, key: &str) -> Result<&'a str, String> {
    a[key].as_str().ok_or(format!("It needs “{key}”."))
}
fn flag(a: &Value, key: &str) -> bool {
    a[key].as_bool().unwrap_or(false)
}
fn spaced(b: &[u8]) -> String {
    b.iter().map(|b| format!("{b:02X}")).collect::<Vec<_>>().join(" ")
}
fn words(w: &[u16]) -> String {
    w.iter().map(|w| format!("{w:04X}")).collect::<Vec<_>>().join(" ")
}
pub fn hex(b: &[u8]) -> String {
    b.iter().map(|b| format!("{b:02X}")).collect()
}
pub fn unhex(s: &str) -> Option<Vec<u8>> {
    let d: Vec<u8> = s.chars().filter(|c| !c.is_whitespace()).map(|c| c.to_digit(16).map(|d| d as u8)).collect::<Option<_>>()?;
    (d.len() % 2 == 0).then(|| d.chunks(2).map(|p| p[0] << 4 | p[1]).collect())
}
