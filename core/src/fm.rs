//! The FM part of the YM2610. It's the same design as the YM2612's, so it's checked
//! against Nuked OPN2, which was made from photographs of that chip and is what the
//! orders and delays in here were learnt from. There are six channels in the silicon,
//! and two of them, the first and fourth, aren't connected to anything.
//!
//! Based in part on Nuked OPN2, Copyright (C) 2017-2022 Alexey Khokholov (Nuke.YKT), LGPL 2.1 or
//! later. Rewritten in Rust and changed, December 2026. See Licences/Nuked OPN2.txt.

use crate::sync_fields;
use std::sync::OnceLock;

const ATTACK: u8 = 0;
const DECAY: u8 = 1;
const SUSTAIN: u8 = 2;
const RELEASE: u8 = 3;
pub const PHASES: [&str; 4] = ["attack", "decay", "sustain", "release"];

/// An operator. In a channel they're in the chip's order: 1, 3, 2, 4.
#[derive(Clone, Copy, Default)]
pub struct Operator {
    pub detune: u8,
    pub multiple: u8,
    pub level: u8,
    pub key_scale: u8,
    pub attack: u8,
    pub tremolo: bool,
    pub decay: u8,
    pub sustain: u8,
    pub release: u8,
    pub sustain_level: u8,
    pub ssg: u8,

    phase: u32,
    pub envelope: u16,
    pub state: u8,
    /// Whether its key's down; and as of the last sample.
    pub key: bool,
    down: bool,
    /// Going the other way, in one of the SSG's shapes; and so upside down.
    turned: bool,
    inverted: bool,
    /// What it last put out.
    out: i16,
}
sync_fields!(Operator { detune, multiple, level, key_scale, attack, tremolo, decay, sustain, release, sustain_level, ssg, phase, envelope, state, key, down, turned, inverted, out });

#[derive(Clone, Copy, Default)]
pub struct Channel {
    pub ops: [Operator; 4],
    pub frequency: u16,
    pub block: u8,
    pub algorithm: u8,
    pub feedback: u8,
    pub left: bool,
    pub right: bool,
    pub tremolo: u8,
    pub vibrato: u8,
    /// The first operator's last two outputs, for its feedback.
    fed: [i16; 2],
    /// The first operator hears of its key a sample after the others.
    first: bool,
    /// What it's putting out.
    pub out: i32,
}
sync_fields!(Channel { ops, frequency, block, algorithm, feedback, left, right, tremolo, vibrato, fed, first, out });

#[derive(Clone)]
pub struct Fm {
    pub channels: [Channel; 6],
    /// Channel 3's operators' own frequencies, when it's in that mode: 3, 1 and 2's.
    pub special: [(u16, u8); 3],
    address: u16,
    high: [u8; 2],
    pub mode: u8,

    lfo_on: bool,
    lfo_rate: u8,
    lfo_at: u8,
    lfo_steps: u8,

    timer_a: u16,
    pub count_a: u16,
    timer_b: u8,
    pub count_b: u8,
    sub_b: u8,
    timers: u8,
    /// Whether they've been running since before this sample.
    running: u8,
    pub flags: u8,

    /// The envelopes' clock, which goes up every third sample.
    third: u8,
    clock: u16,
    /// As the envelopes see it, one time behind.
    shift: u8,
    low: u8,
    /// Which channels there are, as bits.
    pub has: u8,
}
sync_fields!(Fm { channels, special, address, high, mode, lfo_on, lfo_rate, lfo_at, lfo_steps, timer_a, count_a, timer_b, count_b, sub_b, timers, running, flags, third, clock, shift, low });

struct Tables {
    /// Minus the logarithm of a quarter of a sine wave, and powers of two.
    sine: [u16; 256],
    power: [u16; 256],
}
fn tables() -> &'static Tables {
    static T: OnceLock<Tables> = OnceLock::new();
    T.get_or_init(|| Tables {
        sine: std::array::from_fn(|i| ((((i as f64 + 0.5) * std::f64::consts::PI / 512.0).sin().log2()) * -256.0).round() as u16),
        power: std::array::from_fn(|i| ((((255 - i) as f64 / 256.0).exp2() * 1024.0).round() as u16) << 2),
    })
}

const DETUNE: [u16; 8] = [16, 17, 19, 20, 22, 24, 27, 29];
/// How many samples each speed of the LFO's steps last.
const LFO: [u8; 8] = [108, 77, 71, 67, 62, 44, 8, 5];
/// Two shifts of the frequency that add up to how far it wanders, by depth and time.
const VIBRATO: [[(u8, u8); 8]; 8] = {
    const N: (u8, u8) = (7, 7);
    [
        [N; 8],
        [N, N, N, N, (7, 2), (7, 2), (7, 2), (7, 2)],
        [N, N, N, (7, 2), (7, 2), (7, 2), (1, 7), (1, 7)],
        [N, N, (7, 2), (7, 2), (1, 7), (1, 7), (1, 2), (1, 2)],
        [N, N, (7, 2), (1, 7), (1, 7), (1, 7), (1, 2), (0, 7)],
        [N, N, (1, 7), (1, 2), (0, 7), (0, 7), (0, 2), (0, 1)],
        [N, N, (1, 7), (1, 2), (0, 7), (0, 7), (0, 2), (0, 1)],
        [N, N, (1, 7), (1, 2), (0, 7), (0, 7), (0, 2), (0, 1)],
    ]
};
/// Which operators are heard, for each way of joining them up.
const HEARD: [&[usize]; 8] = [&[3], &[3], &[3], &[3], &[2, 3], &[1, 2, 3], &[1, 2, 3], &[0, 1, 2, 3]];
const STEPS: [[u8; 4]; 4] = [[0, 0, 0, 0], [1, 0, 0, 0], [1, 0, 1, 0], [1, 1, 1, 0]];

/// Block and the top of the frequency, as the envelopes' speed and detuning go by.
fn key_code(frequency: u16, block: u8) -> u8 {
    let n = match frequency >> 7 {
        0..=6 => 0,
        7 => 1,
        8 => 2,
        _ => 3,
    };
    block << 2 | n
}

impl Default for Fm {
    fn default() -> Self {
        let op = Operator { multiple: 1, envelope: 0x3FF, state: RELEASE, ..Default::default() };
        Fm {
            channels: [Channel { ops: [op; 4], left: true, right: true, ..Default::default() }; 6], special: [(0, 0); 3], address: 0, high: [0; 2], mode: 0,
            lfo_on: false, lfo_rate: 0, lfo_at: 0, lfo_steps: 0, timer_a: 0, count_a: 0, timer_b: 0, count_b: 0, sub_b: 0, timers: 0, running: 0, flags: 0, third: 0, clock: 0, shift: 0, low: 0, has: 0x3F,
        }
    }
}

impl Fm {
    /// One of its four addresses: 0 and 2 say which register, 1 and 3 what to put in it.
    pub fn write(&mut self, port: u8, v: u8) {
        if port & 1 == 0 {
            self.address = (port as u16 & 2) << 7 | v as u16;
            return;
        }
        let (r, second) = (self.address as u8, self.address >> 8 != 0);
        if r >= 0x30 {
            self.write_channel(r, second, v);
        } else if port & 2 == 0 && !second {
            self.write_global(r, v);
        }
    }

    fn write_global(&mut self, r: u8, v: u8) {
        match r {
            0x22 => (self.lfo_on, self.lfo_rate) = (v & 8 != 0, v & 7),
            0x24 => self.timer_a = self.timer_a & 3 | (v as u16) << 2,
            0x25 => self.timer_a = self.timer_a & 0x3FC | v as u16 & 3,
            0x26 => self.timer_b = v,
            0x27 => {
                self.mode = v >> 6;
                self.timers = v & 15;
                self.flags &= !(v >> 4 & 3);
            }
            0x28 if v & 3 != 3 => {
                let c = &mut self.channels[(v & 3) as usize + (v >> 2 & 1) as usize * 3];
                for (op, bit) in [(0, 4), (2, 5), (1, 6), (3, 7)] {
                    c.ops[op].key = v >> bit & 1 != 0;
                }
            }
            _ => {}
        }
    }

    fn write_channel(&mut self, r: u8, second: bool, v: u8) {
        let n = (r & 3) as usize;
        if n == 3 {
            return;
        }
        let c = &mut self.channels[n + second as usize * 3];
        if r < 0xA0 {
            let o = &mut c.ops[(r >> 2 & 3) as usize];
            match r >> 4 {
                3 => (o.detune, o.multiple) = (v >> 4 & 7, if v & 15 == 0 { 1 } else { (v & 15) * 2 }),
                4 => o.level = v & 0x7F,
                5 => (o.key_scale, o.attack) = (v >> 6, v & 31),
                6 => (o.tremolo, o.decay) = (v & 0x80 != 0, v & 31),
                7 => o.sustain = v & 31,
                8 => (o.release, o.sustain_level) = (v & 15, if v >> 4 == 15 { 31 } else { v >> 4 }),
                _ => o.ssg = v & 15,
            }
            return;
        }
        match r & 0xFC {
            0xA0 => (c.frequency, c.block) = (v as u16 | (self.high[0] as u16 & 7) << 8, self.high[0] >> 3 & 7),
            0xA4 => self.high[0] = v,
            0xA8 if !second => self.special[n] = (v as u16 | (self.high[1] as u16 & 7) << 8, self.high[1] >> 3 & 7),
            0xAC => self.high[1] = v,
            0xB0 => (c.algorithm, c.feedback) = (v & 7, v >> 3 & 7),
            0xB4 => (c.left, c.right, c.tremolo, c.vibrato) = (v & 0x80 != 0, v & 0x40 != 0, v >> 4 & 3, v & 7),
            _ => {}
        }
    }

    /// Whether the timers have gone round: bits 0 and 1.
    fn tick_timers(&mut self) -> bool {
        let on = self.timers & 3;
        let started = on & !self.running;
        let mut round = 0;
        if self.running & 1 != 0 {
            self.count_a += 1;
            round |= (self.count_a >> 10) as u8;
        }
        self.sub_b += 1;
        if self.sub_b == 16 {
            self.sub_b = 0;
            if self.running & 2 != 0 {
                let (n, over) = self.count_b.overflowing_add(1);
                self.count_b = n;
                round |= (over as u8) << 1;
            }
        }
        if (round | started) & 1 != 0 {
            self.count_a = self.timer_a;
        }
        if (round | started) & 2 != 0 {
            self.count_b = self.timer_b;
        }
        self.running = on;
        self.flags |= round & self.timers >> 2;
        (round | started) & 1 != 0
    }

    /// The next sample: every 144 of its clocks.
    pub fn sample(&mut self) {
        let t = tables();
        let again = self.tick_timers() && self.mode == 2;
        let lfo = self.lfo_at;
        if self.lfo_steps & LFO[self.lfo_rate as usize] == LFO[self.lfo_rate as usize] {
            self.lfo_steps = 0;
            self.lfo_at = self.lfo_at + 1 & 0x7F;
        }
        if !self.lfo_on {
            self.lfo_at = 0;
        }
        self.lfo_steps += 1;
        let tremolo = (if lfo & 0x40 != 0 { lfo & 0x3F } else { !lfo & 0x3F }) as u16 * 2;
        let wander = lfo >> 2;

        if self.third == 2 {
            self.shift = if self.clock == 0 { 0 } else { self.clock.trailing_zeros() as u8 + 1 };
            self.low = self.clock as u8 & 3;
            self.third = 0;
        } else {
            self.third += 1;
        }
        let turn = self.third == 2;
        if turn {
            self.clock = if self.clock == 0xFFF { 1 } else { self.clock + 1 };
        }

        for n in (0..6).filter(|n| self.has >> n & 1 != 0) {
            let special = n == 2 && self.mode != 0;
            let c = &mut self.channels[n];
            let was: [i16; 4] = std::array::from_fn(|i| c.ops[i].out);
            for i in 0..4 {
                let (frequency, block) = if special && i < 3 { self.special[[1, 0, 2][i]] } else { (c.frequency, c.block) };
                let code = key_code(frequency, block);
                let step = step(&c.ops[i], frequency, block, code, c.vibrato, wander);
                let now = |k: usize| if k < i { c.ops[k].out } else { was[k] };
                // What bends its wave. (The third's worked out before the second, so it has the second's last one.)
                let bend = match (i, c.algorithm) {
                    (0, _) => if c.feedback == 0 { 0 } else { (c.fed[0] + c.fed[1]) >> (10 - c.feedback) },
                    (1, 0 | 2) => was[2] >> 1,
                    (1, 1) => (was[0] + was[2]) >> 1,
                    (1, 5) => was[0] >> 1,
                    (2, 0 | 3 | 4 | 5 | 6) => now(0) >> 1,
                    (3, 0 | 1 | 4) => now(1) >> 1,
                    (3, 2) => (now(0) + now(1)) >> 1,
                    (3, 3) => (was[2] + now(1)) >> 1,
                    (3, 5) => now(0) >> 1,
                    _ => 0,
                };
                let o = &mut c.ops[i];
                let key = if i == 0 { c.first } else { o.key } || again && n == 2;
                let shape = shape(o, key);
                let fades = if o.tremolo { tremolo >> [7, 3, 1, 0][c.tremolo as usize] } else { 0 };
                let mut volume = (if o.inverted { 512u16.wrapping_sub(o.envelope) } else { o.envelope }) & 0x3FF;
                volume += fades;
                if !(self.mode == 2 && n == 2) {
                    volume += (o.level as u16) << 3;
                }
                o.out = if volume >= 0x3FF { 0 } else { wave(t, (bend as u16).wrapping_add((o.phase >> 10) as u16), volume) };

                let restart = envelope(o, shape, key, again && n == 2, code, if turn { Some((self.shift, self.low)) } else { None });
                o.phase = if restart { 0 } else { (o.phase + step) & 0xF_FFFF };
            }
            c.fed = [c.ops[0].out, c.fed[0]];
            c.first = c.ops[0].key;
            c.out = HEARD[c.algorithm as usize].iter().map(|i| c.ops[*i].out as i32).sum();
        }
    }
}

impl Channel {
    /// What each of its operators that's heard is putting out: fourteen bits.
    pub fn heard(&self) -> impl Iterator<Item = i16> + '_ {
        HEARD[self.algorithm as usize].iter().map(|i| self.ops[*i].out)
    }
}

/// How far an operator's phase goes in a sample.
fn step(o: &Operator, frequency: u16, block: u8, code: u8, depth: u8, wander: u8) -> u32 {
    let high = (frequency >> 4) as u32;
    let at = if wander & 8 != 0 { !wander & 7 } else { wander & 7 };
    let (a, b) = VIBRATO[depth as usize][at as usize];
    let mut by = (high >> a) + (high >> b);
    if depth > 5 {
        by <<= depth - 5;
    }
    by >>= 2;
    let f = (frequency as u32) << 1;
    let f = if wander & 0x10 != 0 { f.wrapping_sub(by) } else { f + by } & 0xFFF;
    let base = f << block >> 2;
    let kind = o.detune & 3;
    let detune = if kind == 0 {
        0
    } else {
        let code = code.min(0x1C);
        let sum = (code >> 2) + 9 + if kind == 3 { 3 } else { kind & 2 };
        (DETUNE[((sum & 1) << 2 | code & 3) as usize] >> (9 - (sum >> 1))) as u32
    };
    let base = if o.detune & 4 != 0 { base.wrapping_sub(detune) } else { base + detune } & 0x1_FFFF;
    (base * o.multiple as u32 >> 1) & 0xF_FFFF
}

fn wave(t: &Tables, phase: u16, volume: u16) -> i16 {
    let i = if phase & 0x100 != 0 { !phase } else { phase } & 0xFF;
    let level = (t.sine[i as usize] + (volume << 2)).min(0x1FFF);
    let v = (t.power[(level & 0xFF) as usize] as u32 >> (level >> 8)) as i16;
    if phase & 0x200 != 0 { -v } else { v }
}

struct Shape {
    restart: bool,
    repeat: bool,
    hold: bool,
}
/// The SSG's shapes: envelopes that go round, and up as well as down.
fn shape(o: &mut Operator, key: bool) -> Shape {
    let mut s = Shape { restart: false, repeat: false, hold: false };
    let mut turned = false;
    if o.ssg & 8 != 0 {
        turned = o.turned;
        if o.envelope & 0x200 != 0 {
            s.restart = o.ssg & 3 == 0;
            s.repeat = o.ssg & 1 == 0;
            turned = match o.ssg & 3 { 2 => !turned, 3 => true, _ => turned };
        }
        s.hold = key && matches!(o.ssg & 7, 3 | 5);
        turned &= o.down;
    }
    o.turned = turned;
    o.inverted = (turned ^ (o.ssg & 12 == 12)) && o.down;
    s
}

/// Moves an operator's envelope on. True if its phase is to start again.
fn envelope(o: &mut Operator, shape: Shape, key: bool, again: bool, code: u8, clock: Option<(u8, u8)>) -> bool {
    let shaped = o.ssg & 8 != 0;
    let (began, ended) = (key && !o.down, o.down && !key);
    let start = began || o.down && shape.repeat;

    let state = if start { ATTACK } else { o.state };
    let rate = match state {
        ATTACK => o.attack,
        DECAY => o.decay,
        SUSTAIN => o.sustain,
        _ => o.release << 1 | 1,
    };
    let rate_now = (rate << 1).saturating_add(code >> (3 - o.key_scale)).min(63);
    let by = match clock {
        Some((shift, low)) if rate != 0 => {
            if rate_now < 48 {
                match (rate_now >> 2) + shift & 15 {
                    12 => 1,
                    13 => rate_now >> 1 & 1,
                    14 => rate_now & 1,
                    _ => 0,
                }
            } else {
                (STEPS[(rate_now & 3) as usize][low as usize] + (rate_now >> 2) - 11).min(4)
            }
        }
        _ => 0,
    };
    let fastest = rate_now >> 1 == 31;

    let level = if ended && o.inverted { 512u16.wrapping_sub(o.envelope) & 0x3FF } else { o.envelope } as i16;
    let off = if shaped { level >> 9 != 0 } else { level & 0x3F0 == 0x3F0 };
    let mut next = level;
    let mut state = o.state;
    let mut add = 0;
    let fade = |by: u8| if by == 0 || off { 0 } else { (1 << (by - 1)) << if shaped { 2 } else { 0 } };
    if start {
        state = ATTACK;
        if fastest {
            next = 0;
        } else if o.state == ATTACK && level != 0 && by != 0 && key {
            add = (!level << by) >> 5;
        }
    } else {
        match o.state {
            ATTACK => {
                if level == 0 {
                    state = DECAY;
                } else if by != 0 && !fastest && key {
                    add = (!level << by) >> 5;
                }
            }
            DECAY if level >> 4 == (o.sustain_level as i16) << 1 => state = SUSTAIN,
            _ => add = fade(by),
        }
        if !key {
            state = RELEASE;
        }
    }
    if again {
        next |= (o.level as i16) << 3;
    }
    if !start && !shape.hold && o.state != ATTACK && off {
        (state, next) = (RELEASE, 0x3FF);
    }
    o.envelope = (next + add) as u16 & 0x3FF;
    o.state = state;
    o.down = key;
    began || shape.restart
}
