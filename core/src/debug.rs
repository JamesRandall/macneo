//! The debugger: breakpoints of every sort, stepping, tracing and profiling.
//! None of it changes what the machine does, only when it stops.

use crate::board::{Board, Seen, Watch, Who};
use crate::console::{Console, Stop};
use crate::disasm;
use crate::expr::{self, Scope};
use crate::names;
use crate::symbols::Symbols;
use std::collections::{HashMap, HashSet, VecDeque};
use std::hash::{BuildHasherDefault, Hasher};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Kind {
    Execute,
    Read,
    Write,
    Access,
    /// The 68000 takes an interrupt: of a level, or any (0).
    Interrupt,
    /// An exception that isn't an interrupt: by its vector, or 0 for any that means something's gone wrong.
    Crash,
    /// The picture gets to a line.
    Scanline,
}
pub const KINDS: [(&str, Kind); 7] =
    [("execute", Kind::Execute), ("read", Kind::Read), ("write", Kind::Write), ("access", Kind::Access), ("interrupt", Kind::Interrupt), ("crash", Kind::Crash), ("scanline", Kind::Scanline)];
/// Interrupts' names, and their levels.
pub const SOURCES: [(&str, u32); 4] = [("any", 0), ("vertical", 1), ("timer", 2), ("reset", 3)];
/// The exceptions nothing means to have.
pub fn is_crash(vector: u8) -> bool {
    matches!(vector, 2..=6 | 8 | 10 | 11)
}

#[derive(Clone, Debug)]
pub struct Breakpoint {
    pub id: u32,
    pub kind: Kind,
    pub address: u32,
    pub length: u32,
    /// Only when this is true (if it isn't empty).
    pub condition: String,
    /// Write this to the log, and carry on.
    pub log: String,
    /// Let it pass this many times first.
    pub ignore: u32,
    pub hits: u32,
    pub enabled: bool,
}

/// What a step is waiting for.
#[derive(Clone, PartialEq, Debug)]
pub enum Goal {
    Instructions(u64),
    /// An address, with the stack at least this high (so not in a deeper call).
    At { pc: u32, sp: u32 },
    /// The stack above this: the call's returned.
    Out(u32),
    Frame(u64),
    /// A line of the picture, after a time.
    Scanline(u16, u64),
    Interrupt(u64),
    /// Another source line: `over` stays out of calls; `away` is where a call being stepped over returns to.
    Line { file: String, line: u32, over: bool, away: Option<(u32, u32)> },
}

#[derive(Clone, Debug, Default)]
pub struct Reason {
    /// "breakpoint" or "step".
    pub kind: String,
    pub text: String,
    pub breakpoint: Option<u32>,
}

#[derive(Clone, Copy)]
pub struct Traced {
    pub pc: u32,
    pub op: [u16; 5],
    pub at: u64,
    /// The registers after it.
    pub d: [u32; 8],
    pub a: [u32; 8],
    pub sr: u16,
}

pub struct LogLine {
    pub number: u64,
    pub at: u64,
    pub text: String,
}

#[derive(Default)]
pub struct Quick(u64);
impl Hasher for Quick {
    fn finish(&self) -> u64 {
        self.0
    }
    fn write(&mut self, b: &[u8]) {
        for b in b {
            self.write_u32(*b as u32);
        }
    }
    fn write_u32(&mut self, v: u32) {
        self.0 = (self.0 ^ v as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15).rotate_left(23);
    }
}
type Set = HashSet<u32, BuildHasherDefault<Quick>>;
/// Clocks spent on, and times through, each address.
pub type Profile = HashMap<u32, (u64, u32), BuildHasherDefault<Quick>>;

pub struct Debugger {
    pub breakpoints: Vec<Breakpoint>,
    next_id: u32,
    /// Addresses with an execution breakpoint; and ranges of them.
    marked: Set,
    ranges: Vec<(u32, u32)>,
    any_execute: bool,
    any_interrupt: bool,
    any_crash: bool,
    any_line: bool,
    any_watch: bool,
    pub goal: Option<Goal>,
    pub reason: Option<Reason>,
    /// Don't stop at the instruction execution's resuming from (the time it was at).
    pub pass: u64,
    pub trace_on: bool,
    pub trace: VecDeque<Traced>,
    pub trace_size: usize,
    pub profile_on: bool,
    pub profile: Profile,
    pub log: VecDeque<LogLine>,
    pub log_total: u64,
    line_was: u16,
}

impl Default for Debugger {
    fn default() -> Self {
        Debugger {
            breakpoints: vec![], next_id: 1, marked: Set::default(), ranges: vec![], any_execute: false, any_interrupt: false, any_crash: false, any_line: false, any_watch: false, goal: None, reason: None, pass: u64::MAX,
            trace_on: false, trace: VecDeque::new(), trace_size: 1 << 16, profile_on: false, profile: Profile::default(), log: VecDeque::new(), log_total: 0, line_was: 0,
        }
    }
}

/// Registers, symbols and memory, for expressions.
pub struct View<'a> {
    pub c: &'a Console,
    pub symbols: &'a Symbols,
}
impl Scope for View<'_> {
    fn name(&self, n: &str) -> Option<i64> {
        let (r, half) = match n.rsplit_once('.') {
            Some((r, "w" | "W")) => (r, 0xFFFF),
            Some((r, "b" | "B")) => (r, 0xFF),
            Some((r, "l" | "L")) => (r, u32::MAX),
            _ => (n, u32::MAX),
        };
        // (A program's own Frame or Line comes before the machine's.)
        let ours = matches!(r.to_lowercase().as_str(), "frame" | "scanline" | "raster" | "bank" | "dot" | "vblank" | "cycles" | "carry" | "overflow" | "zero" | "negative" | "extend" | "supervisor");
        let theirs = || self.symbols.address(n).map(i64::from);
        if ours { theirs() } else { None }.or_else(|| register(self.c, r).map(|v| i64::from(v & half))).or_else(theirs)
    }
    fn read(&self, a: u32, bytes: u32) -> u32 {
        read(&self.c.board, a, bytes)
    }
}
pub fn read(b: &Board, a: u32, bytes: u32) -> u32 {
    (0..bytes).fold(0, |v, i| v << 8 | b.peek8(a.wrapping_add(i)) as u32)
}

/// The Z80's registers, by the names they have here.
const Z80: [(&str, [usize; 2]); 4] = [("z_af", [7, 6]), ("z_bc", [0, 1]), ("z_de", [2, 3]), ("z_hl", [4, 5])];

/// A register's value, or something else about the machine.
pub fn register(c: &Console, n: &str) -> Option<u32> {
    let l = n.to_lowercase();
    let z = &c.cpu;
    let v = &c.board.lspc;
    if let [k @ (b'd' | b'a'), i @ b'0'..=b'7'] = l.as_bytes() {
        let i = (i - b'0') as usize;
        return Some(if *k == b'd' { z.d[i] } else { z.a[i] });
    }
    let s = &c.board.z80;
    if let Some((_, [h, l])) = Z80.iter().find(|r| r.0 == l) {
        return Some((s.r[*h] as u32) << 8 | s.r[*l] as u32);
    }
    let (usp, ssp) = z.stacks();
    Some(match l.as_str() {
        "pc" => z.pc,
        "sp" => z.a[7],
        "sr" => z.sr() as u32,
        "ccr" => z.ccr() as u32,
        "usp" => usp,
        "ssp" => ssp,
        "carry" => z.c as u32,
        "overflow" => z.v as u32,
        "zero" => z.z as u32,
        "negative" => z.n as u32,
        "extend" => z.x as u32,
        "supervisor" => z.s as u32,
        "ipl" => z.mask as u32,
        "frame" => v.frame_number as u32,
        "scanline" => v.line as u32,
        "dot" => v.dot(c.board.now) as u32,
        "vblank" => v.vblank() as u32,
        "cycles" => c.board.now as u32,
        "z_pc" => s.pc as u32,
        "z_sp" => s.sp as u32,
        "z_ix" => s.ix as u32,
        "z_iy" => s.iy as u32,
        "z_a" => s.r[7] as u32,
        "raster" => v.raster() as u32,
        "bank" => c.board.banker.at,
        _ => return None,
    })
}

pub fn set_register(c: &mut Console, n: &str, v: u32) -> bool {
    let l = n.to_lowercase();
    let z = &mut c.cpu;
    if let [k @ (b'd' | b'a'), i @ b'0'..=b'7'] = l.as_bytes() {
        let i = (i - b'0') as usize;
        *if *k == b'd' { &mut z.d[i] } else { &mut z.a[i] } = v;
        return true;
    }
    let s = &mut c.board.z80;
    if let Some((_, [h, l])) = Z80.iter().find(|r| r.0 == l) {
        [s.r[*h], s.r[*l]] = (v as u16).to_be_bytes();
        return true;
    }
    let on = v != 0;
    match l.as_str() {
        // (Somewhere new to go gets it out of a STOP, or a halt.)
        "pc" => {
            (z.stopped, z.halted) = (false, false);
            z.set_pc(&mut c.board, v);
        }
        "sp" => z.a[7] = v,
        "sr" => z.set_sr(v as u16),
        "ccr" => z.set_ccr(v as u16),
        "usp" => z.set_stack(false, v),
        "ssp" => z.set_stack(true, v),
        "carry" => z.c = on,
        "overflow" => z.v = on,
        "zero" => z.z = on,
        "negative" => z.n = on,
        "extend" => z.x = on,
        "z_pc" => (s.pc, s.halted) = (v as u16, false),
        "z_sp" => s.sp = v as u16,
        "z_ix" => s.ix = v as u16,
        "z_iy" => s.iy = v as u16,
        "z_a" => s.r[7] = v as u8,
        _ => return false,
    }
    true
}

pub struct CallFrame {
    pub pc: u32,
    /// Where it was called, on the stack.
    pub sp: u32,
    /// What was called: 0 if it can't be told.
    pub function: u32,
}

/// What a call just before an address calls, and how long it is.
fn call_before(b: &Board, ret: u32) -> Option<(u32, u32)> {
    let w = |back: u32| b.peek16(ret.wrapping_sub(back));
    if w(6) == 0x4EB9 {
        return Some((6, b.peek32(ret.wrapping_sub(4))));
    }
    let two = w(4);
    let near = |v: u32| ret.wrapping_sub(2).wrapping_add(v);
    match two {
        0x6100 | 0x4EBA => return Some((4, near(w(2) as i16 as u32))),
        0x4EB8 => return Some((4, w(2) as i16 as u32)),
        _ if two & 0xFFF8 == 0x4EA8 || two & 0xFFF8 == 0x4EB0 || two == 0x4EBB => return Some((4, 0)),
        _ => {}
    }
    let one = w(2);
    if one & 0xFFF8 == 0x4E90 {
        return Some((2, 0));
    }
    (one >> 8 == 0x61 && one & 0xFF != 0 && one & 1 == 0).then(|| (2, ret.wrapping_add(one as u8 as i8 as u32)))
}

/// The calls that led here: longs on the stack that come just after a JSR or BSR.
pub fn call_stack(c: &Console) -> Vec<CallFrame> {
    let b = &c.board;
    let mut out = vec![CallFrame { pc: c.cpu.pc, sp: c.cpu.a[7], function: 0 }];
    let mut sp = c.cpu.a[7];
    let end = sp.saturating_add(2048);
    while sp < end && out.len() < 40 && b.is_memory(sp) {
        let ret = b.peek32(sp);
        let ok = ret & 1 == 0 && ret > 0x100 && ret >> 24 == 0 && b.is_memory(ret);
        if let Some((n, function)) = if ok { call_before(b, ret) } else { None } {
            out.last_mut().unwrap().function = function;
            out.push(CallFrame { pc: ret.wrapping_sub(n), sp, function: 0 });
            sp += 4;
        } else {
            sp += 2;
        }
    }
    out
}

impl Debugger {
    pub fn add(&mut self, kind: Kind, address: u32, length: u32) -> &mut Breakpoint {
        let id = self.next_id;
        self.next_id += 1;
        self.breakpoints.push(Breakpoint { id, kind, address, length: length.max(1), condition: String::new(), log: String::new(), ignore: 0, hits: 0, enabled: true });
        self.breakpoints.last_mut().unwrap()
    }

    /// Call after changing the breakpoints.
    pub fn refresh(&mut self, b: &mut Board) {
        self.marked.clear();
        self.ranges.clear();
        (self.any_execute, self.any_interrupt, self.any_crash, self.any_line, self.any_watch) = (false, false, false, false, false);
        b.watches.clear();
        b.seen.clear();
        for p in self.breakpoints.iter().filter(|b| b.enabled) {
            match p.kind {
                Kind::Execute => {
                    self.any_execute = true;
                    let from = b.canonical(p.address);
                    if p.length <= 1024 {
                        self.marked.extend(from..from + p.length);
                    } else {
                        self.ranges.push((from, p.length));
                    }
                }
                Kind::Interrupt => self.any_interrupt = true,
                Kind::Crash => self.any_crash = true,
                Kind::Scanline => self.any_line = true,
                Kind::Read | Kind::Write | Kind::Access => {
                    self.any_watch = true;
                    let from = b.canonical(p.address);
                    b.watches.push(Watch { id: p.id, from, length: p.length, read: p.kind != Kind::Write, write: p.kind != Kind::Read });
                }
            }
        }
        self.line_was = b.lspc.line;
    }

    pub fn active(&self) -> bool {
        self.any_execute || self.any_interrupt || self.any_crash || self.any_line || self.any_watch || self.goal.is_some() || self.trace_on || self.profile_on
    }

    pub fn write_log(&mut self, at: u64, text: String) {
        self.log_total += 1;
        self.log.push_back(LogLine { number: self.log_total, at, text });
        if self.log.len() > 10_000 {
            self.log.pop_front();
        }
    }

    /// `Console::run`, watching.
    pub fn run(&mut self, c: &mut Console, target: u64, symbols: &Symbols) -> Stop {
        self.reason = None;
        while c.board.now < target {
            if c.board.now != self.pass {
                if let Some(r) = self.before(c, symbols) {
                    self.reason = Some(r);
                    self.goal = None;
                    return Stop::Debugger;
                }
            }
            if self.step(c, symbols) {
                self.goal = None;
                return Stop::Debugger;
            }
            if matches!(self.goal, Some(Goal::Scanline(line, after)) if c.board.now > after && c.board.lspc.line_start > after && c.board.lspc.line == line) {
                return self.reached("a scanline");
            }
            if c.board.lspc.frame_ready {
                c.board.lspc.frame_ready = false;
                if matches!(self.goal, Some(Goal::Frame(n)) if c.board.lspc.frame_number >= n) {
                    return self.reached("a frame");
                }
                return Stop::Frame;
            }
        }
        Stop::Done
    }

    fn reached(&mut self, what: &str) -> Stop {
        self.goal = None;
        self.reason = Some(stepped(&format!("Stepped to {what}.")));
        Stop::Debugger
    }

    /// Sees whether any breakpoint of a kind that `suits` stops it.
    fn any(&mut self, c: &Console, symbols: &Symbols, text: &str, suits: impl Fn(&Breakpoint) -> bool) -> bool {
        for n in 0..self.breakpoints.len() {
            if self.breakpoints[n].enabled && suits(&self.breakpoints[n]) {
                if let Some(r) = self.hit(n, c, symbols, text) {
                    self.reason = Some(r);
                    return true;
                }
            }
        }
        false
    }

    /// One instruction, recorded. True if something in it should stop the machine.
    fn step(&mut self, c: &mut Console, symbols: &Symbols) -> bool {
        let (pc, at, sp) = (c.cpu.pc, c.board.now, c.cpu.a[7]);
        let (instructions, interrupts, exceptions) = (c.cpu.instructions, c.cpu.interrupts, c.cpu.exceptions);
        let over = matches!(self.goal, Some(Goal::Line { over: true, away: None, .. }));
        let op = if self.trace_on || over { [0u32, 2, 4, 6, 8].map(|i| c.board.peek16(pc.wrapping_add(i))) } else { [0; 5] };
        c.step();
        let ran = c.cpu.instructions != instructions;
        if self.profile_on && ran {
            let e = self.profile.entry(pc).or_insert((0, 0));
            *e = (e.0 + c.board.now - at, e.1.saturating_add(1));
        }
        if self.trace_on && ran {
            if self.trace.len() >= self.trace_size {
                self.trace.pop_front();
            }
            self.trace.push_back(Traced { pc, op, at, d: c.cpu.d, a: c.cpu.a, sr: c.cpu.sr() });
        }
        if !c.board.seen.is_empty() {
            for s in std::mem::take(&mut c.board.seen) {
                if self.any(c, symbols, &tell(symbols, pc, &s), |b| b.id == s.id) {
                    return true;
                }
            }
        }
        if self.any_interrupt && c.cpu.interrupts != interrupts {
            let level = c.cpu.mask as u32;
            let text = format!("{} at {}", names::vector(24 + level as u8), symbols.name(pc));
            if self.any(c, symbols, &text, |b| b.kind == Kind::Interrupt && (b.address == 0 || b.address == level)) {
                return true;
            }
        }
        if self.any_crash && c.cpu.exceptions != exceptions && c.cpu.interrupts == interrupts {
            let v = c.cpu.vector;
            let text = format!("{} at {}", names::vector(v), symbols.name(pc));
            if self.any(c, symbols, &text, |b| b.kind == Kind::Crash && (b.address == v as u32 || b.address == 0 && is_crash(v))) {
                return true;
            }
        }
        if self.any_line {
            let line = c.board.lspc.line;
            if line != self.line_was {
                // (One instruction can go on for more than a line.)
                let from = if line > self.line_was { self.line_was + 1 } else { 0 };
                self.line_was = line;
                let text = format!("The picture got to line {line}, at {}", symbols.name(c.cpu.pc));
                if self.any(c, symbols, &text, |b| b.kind == Kind::Scanline && b.address <= line as u32 && b.address.saturating_add(b.length) > from as u32) {
                    return true;
                }
            }
        }
        match &mut self.goal {
            // (Waiting for an interrupt is all one step, however long it is.)
            Some(Goal::Instructions(n)) if ran || c.cpu.interrupts != interrupts || c.cpu.stopped => {
                *n = n.saturating_sub(1);
                if *n == 0 {
                    self.reason = Some(stepped("Stepped."));
                    return true;
                }
            }
            Some(Goal::Out(slot)) if ran && c.cpu.a[7] > *slot => {
                self.reason = Some(stepped("Stepped out."));
                return true;
            }
            Some(Goal::Interrupt(n)) if c.cpu.interrupts > *n => {
                self.reason = Some(stepped("Stepped to an interrupt."));
                return true;
            }
            Some(Goal::Line { over: true, away: away @ None, .. }) if ran || c.cpu.interrupts != interrupts => {
                let i = disasm::disassemble(pc, &|a| op[(a.wrapping_sub(pc) / 2) as usize % 5], &|_| None);
                if !ran || i.is_call {
                    *away = Some((if ran { pc.wrapping_add(i.length()) } else { pc }, sp));
                }
            }
            _ => {}
        }
        false
    }

    /// Whether to stop before the instruction at PC.
    #[inline(always)]
    fn before(&mut self, c: &Console, symbols: &Symbols) -> Option<Reason> {
        let pc = c.cpu.pc;
        match &mut self.goal {
            Some(Goal::At { pc: to, sp }) if c.cpu.a[7] >= *sp && c.board.canonical(pc) == c.board.canonical(*to) => return Some(stepped("Stepped.")),
            Some(Goal::Line { file, line, away, .. }) => {
                if away.is_some_and(|(to, sp)| pc == to && c.cpu.a[7] >= sp) {
                    *away = None;
                }
                if away.is_none() && symbols.line(pc).is_some_and(|(f, l)| l != *line || f != file) {
                    return Some(stepped("Stepped."));
                }
            }
            _ => {}
        }
        if self.any_execute {
            let at = c.board.canonical(pc);
            if self.is_marked(at) && self.any(c, symbols, &format!("Reached {}", symbols.name(pc)), |b| b.kind == Kind::Execute && at.wrapping_sub(c.board.canonical(b.address)) < b.length) {
                return self.reason.take();
            }
        }
        None
    }
    fn is_marked(&self, at: u32) -> bool {
        self.marked.contains(&at) || self.ranges.iter().any(|r| at.wrapping_sub(r.0) < r.1)
    }

    /// A breakpoint's been met: whether it stops.
    fn hit(&mut self, n: usize, c: &Console, symbols: &Symbols, text: &str) -> Option<Reason> {
        let view = View { c, symbols };
        let b = &mut self.breakpoints[n];
        if !b.condition.is_empty() {
            match expr::eval(&b.condition, &view) {
                Ok(0) => return None,
                Ok(_) => {}
                Err(e) => return Some(Reason { kind: "breakpoint".into(), text: format!("{text}, but its condition doesn’t work: {e}"), breakpoint: Some(b.id) }),
            }
        }
        b.hits += 1;
        if b.hits <= b.ignore {
            return None;
        }
        if !b.log.is_empty() {
            let line = expr::format(&b.log, &view);
            self.write_log(c.board.now, line);
            return None;
        }
        Some(Reason { kind: "breakpoint".into(), text: text.into(), breakpoint: Some(b.id) })
    }

    /// Whether a plain breakpoint would stop here: for running backwards, so nothing's counted or logged.
    /// `was` is the instruction just run.
    pub fn would_stop(&self, c: &mut Console, symbols: &Symbols, was: u32) -> Option<(u32, String)> {
        let seen = std::mem::take(&mut c.board.seen);
        let c = &*c;
        let view = View { c, symbols };
        let ok = |b: &Breakpoint| b.enabled && b.log.is_empty() && (b.condition.is_empty() || expr::eval(&b.condition, &view).is_ok_and(|v| v != 0));
        for s in &seen {
            if self.breakpoints.iter().any(|b| b.id == s.id && ok(b)) {
                return Some((s.id, tell(symbols, was, s)));
            }
        }
        if self.any_execute {
            let pc = c.cpu.pc;
            let at = c.board.canonical(pc);
            if self.is_marked(at) {
                if let Some(b) = self.breakpoints.iter().find(|b| b.kind == Kind::Execute && at.wrapping_sub(c.board.canonical(b.address)) < b.length && ok(b)) {
                    return Some((b.id, format!("Went back to {}", symbols.name(pc))));
                }
            }
        }
        None
    }
}

fn stepped(t: &str) -> Reason {
    Reason { kind: "step".into(), text: t.into(), breakpoint: None }
}
fn tell(symbols: &Symbols, pc: u32, s: &Seen) -> String {
    let from = match s.who { Who::Main => symbols.name(pc), Who::Z80 => "The Z80".into() };
    let to = symbols.name(s.address);
    let w = s.size as usize * 2;
    if s.write { format!("{from} wrote ${:0w$X} to {to} (it was ${:0w$X})", s.value, s.was) } else { format!("{from} read ${:0w$X} from {to}", s.value) }
}
