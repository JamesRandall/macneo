//! The YM2610: its FM, SSG and ADPCM parts, its timers, and all of it mixed.

use crate::adpcm::Adpcm;
use crate::fm::Fm;
use crate::ssg::Ssg;
use crate::state::{State, Sync};
use std::sync::{Arc, OnceLock};

/// Samples a second, as heard.
pub const RATE: u64 = 48_000;
/// Master clocks in one of the chip's own.
const CLOCK: u64 = 3;
/// And in one of its samples, of which there are 55,556 a second.
pub const SAMPLE: u64 = 144 * CLOCK;
/// SSG ticks in each of those.
const TICKS: usize = 9;
/// How long it's busy after a write.
const BUSY: u64 = 192 * CLOCK;

pub const VOICES: [&str; 14] = ["FM 1", "FM 2", "FM 3", "FM 4", "SSG A", "SSG B", "SSG C", "ADPCM-A 1", "ADPCM-A 2", "ADPCM-A 3", "ADPCM-A 4", "ADPCM-A 5", "ADPCM-A 6", "ADPCM-B"];
/// The FM channels that are connected, as the silicon numbers them.
pub const CHANNELS: [usize; 4] = [1, 2, 4, 5];

const TAPS: usize = 24;
const PHASES: usize = 128;
type Filter = [[i32; TAPS]; PHASES];

/// A short filter for each place between two samples, to go from the chip's rate to ours without what's too high for it folding back.
fn filter() -> &'static Filter {
    static F: OnceLock<Box<Filter>> = OnceLock::new();
    F.get_or_init(|| {
        let mut f = Box::new([[0; TAPS]; PHASES]);
        for (p, row) in f.iter_mut().enumerate() {
            let at = |i: usize| i as f64 - (TAPS / 2 - 1) as f64 - p as f64 / PHASES as f64;
            let one = |i: usize| {
                let x = at(i);
                let cut = 0.82;
                let s = if x.abs() < 1e-9 { cut } else { (std::f64::consts::PI * x * cut).sin() / (std::f64::consts::PI * x) };
                let w = std::f64::consts::PI * x / (TAPS as f64 / 2.0);
                s * (0.42 + 0.5 * w.cos() + 0.08 * (2.0 * w).cos())
            };
            let total: f64 = (0..TAPS).map(one).sum();
            for (i, v) in row.iter_mut().enumerate() {
                *v = (one(i) / total * 32768.0).round() as i32;
            }
        }
        f
    })
}

/// Its FM part, which has only four of the six channels.
fn fm() -> Fm {
    let mut f = Fm::default();
    f.has = CHANNELS.iter().fold(0, |v, c| v | 1 << c);
    f
}

#[derive(Clone)]
pub struct Sound {
    pub fm: Fm,
    pub ssg: Ssg,
    pub adpcm: Adpcm,
    /// Every register, as it was last written: the two halves.
    pub regs: [[u8; 256]; 2],
    address: [u8; 2],
    /// When the next sample is.
    pub next: u64,
    recent: [(i32, i32); TAPS],
    at: u8,
    between: u64,
    /// What's left after taking out how far from the middle it all sits.
    held: (i64, i64),
    busy_until: u64,

    // Not the machine's.
    rom_a: Arc<Vec<u8>>,
    rom_b: Arc<Vec<u8>>,
    pub muted: u16,
    /// Stereo, at `RATE`.
    pub output: Vec<i16>,
}

impl Sound {
    pub fn new(rom_a: Arc<Vec<u8>>, rom_b: Arc<Vec<u8>>) -> Sound {
        Sound {
            fm: fm(), ssg: Ssg::default(), adpcm: Adpcm::default(), regs: [[0; 256]; 2], address: [0; 2], next: SAMPLE, recent: [(0, 0); TAPS], at: 0, between: 0, held: (0, 0), busy_until: 0, rom_a, rom_b, muted: 0, output: vec![],
        }
    }
    /// The chip's own reset: everything's quiet, but time goes on.
    pub fn reset(&mut self) {
        (self.fm, self.ssg, self.adpcm, self.regs) = (fm(), Ssg::default(), Adpcm::default(), [[0; 256]; 2]);
    }

    /// Plays everything up to a moment.
    #[inline]
    pub fn run(&mut self, now: u64) {
        while self.next <= now {
            self.sample();
        }
    }
    fn sample(&mut self) {
        let heard = |v: usize| self.muted >> v & 1 == 0;
        // The SSG's averaged over the sample.
        let mut ssg = 0;
        for _ in 0..TICKS {
            self.ssg.tick();
            ssg += self.ssg.all(!self.muted >> 4);
        }
        let ssg = ssg * 6 / (11 * TICKS as i32);
        self.fm.sample();
        self.adpcm.tick(&self.rom_a, &self.rom_b);
        let (mut l, mut r) = (0, 0);
        let mut add = |v: i32, left: bool, right: bool| {
            l += if left { v } else { 0 };
            r += if right { v } else { 0 };
        };
        for (_, c) in CHANNELS.iter().map(|c| &self.fm.channels[*c]).enumerate().filter(|c| heard(c.0)) {
            add(c.out, c.left, c.right);
        }
        for (_, c) in self.adpcm.a.iter().enumerate().filter(|c| heard(7 + c.0)) {
            add(c.out, c.left, c.right);
        }
        if heard(13) {
            add(self.adpcm.b.out, self.adpcm.b.left, self.adpcm.b.right);
        }
        let clip = |v: i32| (v >> 1).clamp(-32768, 32767) + ssg;
        let i = self.at as usize;
        self.recent[i] = (clip(l), clip(r));
        self.at = ((i + 1) % TAPS) as u8;
        self.next += SAMPLE;
        self.between += RATE * SAMPLE;
        if self.between >= crate::board::HZ {
            self.between -= crate::board::HZ;
            self.put();
        }
    }

    fn put(&mut self) {
        // (How long ago it was, as part of a sample: so how far on from the one before last.)
        let late = (self.between * PHASES as u64 / (RATE * SAMPLE)) as usize;
        let row = &filter()[PHASES - 1 - late.min(PHASES - 1)];
        let (mut l, mut r) = (0i64, 0i64);
        for (i, k) in row.iter().enumerate() {
            let (a, b) = self.recent[(self.at as usize + i) % TAPS];
            l += a as i64 * *k as i64;
            r += b as i64 * *k as i64;
        }
        let level = |v: i64, held: &mut i64| {
            // The output has a capacitor in the way, which lets only changes through.
            *held += (v - *held) >> 11;
            ((v - *held) >> 15).clamp(-32768, 32767) as i16
        };
        let out = [level(l, &mut self.held.0), level(r, &mut self.held.1)];
        if self.output.len() < RATE as usize * 8 {
            self.output.extend(out);
        }
    }

    /// One of its four addresses: 0 and 2 say which register, 1 and 3 what to put in it.
    pub fn write(&mut self, now: u64, port: u8, v: u8) {
        self.run(now);
        let half = (port >> 1 & 1) as usize;
        if port & 1 == 0 {
            self.address[half] = v;
            return;
        }
        let r = self.address[half];
        self.regs[half][r as usize] = v;
        self.busy_until = now + BUSY;
        match (half, r) {
            (0, 0..=0x0D) => self.ssg.write(r, v),
            (0, 0x10..=0x1C) => self.adpcm.write_b(r, v),
            (1, 0..=0x2F) => self.adpcm.write_a(r, v),
            _ => {
                self.fm.write(half as u8 * 2, r);
                self.fm.write(half as u8 * 2 + 1, v);
            }
        }
    }
    pub fn read(&mut self, now: u64, port: u8) -> u8 {
        self.run(now);
        self.peek(now, port)
    }
    pub fn peek(&self, now: u64, port: u8) -> u8 {
        match port & 3 {
            0 => ((now < self.busy_until) as u8) << 7 | self.fm.flags,
            1 if self.address[0] < 14 => self.ssg.regs[self.address[0] as usize],
            // (It says it's a chip of this sort, if it's asked.)
            1 => (self.address[0] == 0xFF) as u8,
            2 => self.adpcm.ended,
            _ => 0,
        }
    }
    /// One of its timers wants the Z80.
    #[inline(always)]
    pub fn interrupting(&self) -> bool {
        self.fm.flags != 0
    }
}

impl Sync for Sound {
    fn sync(&mut self, s: &mut State) {
        self.fm.sync(s);
        self.ssg.sync(s);
        self.adpcm.sync(s);
        self.regs.sync(s);
        self.address.sync(s);
        self.next.sync(s);
        self.recent.sync(s);
        self.at.sync(s);
        self.between.sync(s);
        self.held.sync(s);
        self.busy_until.sync(s);
        if s.loading() && self.at as usize >= TAPS {
            s.fail();
            self.at = 0;
        }
    }
}
