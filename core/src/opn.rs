//! Yamaha's FM, as the YM2610 and YM2612 have it: six channels of four operators, two timers and a slow
//! oscillator. It goes a sample (144 of the chip's clocks) at a time.
//!
//! What it does comes from ymfm, which quotes Yamaha's manuals, and from measuring; and when it does it, from measuring.
//! The detune table, and how the operators, envelopes and shapes fit together, follow ymfm:
//!
//! ymfm, copyright (c) 2021, Aaron Giles. All rights reserved. (BSD-3-Clause: see Licences/ymfm.txt.)

use crate::sync_fields;
use std::sync::OnceLock;

/// What an operator's `state` means.
pub const PHASES: [&str; 4] = ["attack", "decay", "sustain", "release"];
const ATTACK: u8 = 0;
const DECAY: u8 = 1;
const SUSTAIN: u8 = 2;
const RELEASE: u8 = 3;

/// The quietest an envelope can be, and where one that's fading is taken to have got there.
const SILENT: u16 = 1023;
const FAINT: u16 = 1008;
/// The middle of an envelope, which is the end of a shape.
const MIDDLE: u16 = 512;
/// From this rate up, an attack takes no time.
const AT_ONCE: u8 = 62;

/// Bits of `ssg`: whether there's a shape, and what it does.
const SHAPED: u8 = 8;
const RISES: u8 = 4;
const TURNS: u8 = 2;
const ONCE: u8 = 1;

#[derive(Clone)]
pub struct Operator {
    pub detune: u8,
    pub multiple: u8,
    pub level: u8,
    pub key_scale: u8,
    pub attack: u8,
    pub decay: u8,
    pub sustain: u8,
    pub release: u8,
    pub sustain_level: u8,
    /// The envelope's shape, if it repeats.
    pub ssg: u8,
    pub state: u8,
    pub tremolo: bool,
    pub key: bool,
    /// 0 is loudest, and 1023 silent.
    pub envelope: u16,

    /// The key, as the envelope last saw it.
    down: bool,
    /// Its shape's the other way up from how it started.
    turned: bool,
    /// Twenty bits, of which the top ten say where it is in the wave.
    phase: u32,
    /// What it last played: fourteen bits.
    last: i16,
}
sync_fields!(Operator { detune, multiple, level, key_scale, attack, decay, sustain, release, sustain_level, ssg, state, tremolo, key, envelope, down, turned, phase, last });

impl Default for Operator {
    fn default() -> Self {
        Operator {
            detune: 0, multiple: 0, level: 0, key_scale: 0, attack: 0, decay: 0, sustain: 0, release: 0, sustain_level: 0, ssg: 0, state: RELEASE, tremolo: false, key: false, envelope: SILENT, down: false, turned: false, phase: 0, last: 0,
        }
    }
}

#[derive(Clone)]
pub struct Channel {
    /// In the chip's order: 1, 3, 2, 4.
    pub ops: [Operator; 4],
    pub frequency: u16,
    pub block: u8,
    pub algorithm: u8,
    pub feedback: u8,
    pub tremolo: u8,
    pub vibrato: u8,
    pub left: bool,
    pub right: bool,
    /// What it last played: the operators that are heard, added up.
    pub out: i32,

    /// What operator 1 played before its last, and its key a sample ago.
    before: i16,
    late: bool,
}
sync_fields!(Channel { ops, frequency, block, algorithm, feedback, tremolo, vibrato, left, right, out, before, late });

impl Default for Channel {
    fn default() -> Self {
        Channel { ops: Default::default(), frequency: 0, block: 0, algorithm: 0, feedback: 0, tremolo: 0, vibrato: 0, left: true, right: true, out: 0, before: 0, late: false }
    }
}

#[derive(Clone)]
pub struct Opn {
    /// Which channels there are.
    pub has: u8,
    pub channels: [Channel; 6],
    /// Register &27. Its top two bits are channel 3's mode.
    pub mode: u8,
    /// Timer A is over, and timer B.
    pub flags: u8,
    pub count_a: u16,
    pub count_b: u8,

    /// The register that's chosen, with 256 for the other half's.
    address: u16,
    /// The tops of frequencies, which wait for their bottoms: channels', and channel 3's own.
    waiting: [u8; 2],
    /// Channel 3's own frequencies and blocks, from &A8 to &AA.
    special: [(u16, u8); 3],
    period_a: u16,
    period_b: u8,
    /// Which timers were going a sample ago.
    going: u8,
    /// Samples, as timer B counts them (16) and as envelopes do (3); and envelopes' own steps.
    sixteen: u8,
    third: u8,
    steps: u16,
    /// Register &22: the slow oscillator's rate, and whether it's on. How long it's been where it is, and where that is, of 128.
    slow: u8,
    slow_count: u8,
    slow_at: u8,
}
sync_fields!(Opn { has, channels, mode, flags, count_a, count_b, address, waiting, special, period_a, period_b, going, sixteen, third, steps, slow, slow_count, slow_at });

impl Default for Opn {
    fn default() -> Self {
        Opn {
            has: 0x3F, channels: Default::default(), mode: 0, flags: 0, count_a: 0, count_b: 0, address: 0, waiting: [0; 2], special: [(0, 0); 3], period_a: 0, period_b: 0, going: 0, sixteen: 0, third: 0, steps: 0, slow: 0, slow_count: 0, slow_at: 0,
        }
    }
}

/// The wave, and what turns its attenuations back into numbers. An attenuation of 256 is a half.
struct Tables {
    /// Half a wave: how much quieter than its loudest each place is.
    wave: [u16; 512],
    /// How loud each part of a halving is: thirteen bits.
    power: [u16; 256],
}

fn tables() -> &'static Tables {
    static T: OnceLock<Tables> = OnceLock::new();
    T.get_or_init(|| Tables {
        wave: std::array::from_fn(|i| {
            let turn = (i as f64 + 0.5) / 512.0 * std::f64::consts::PI;
            (-turn.sin().log2() * 256.0).round() as u16
        }),
        power: std::array::from_fn(|i| ((((255 - i) as f64 / 256.0).exp2() * 1024.0).round() as u16) << 2),
    })
}

impl Tables {
    /// What an operator plays: at a place in the wave, of 1024, and at an attenuation, of 1024.
    #[inline(always)]
    fn play(&self, place: i32, quiet: u16) -> i16 {
        let a = self.wave[place as usize & 511] as u32 + ((quiet as u32) << 2);
        let v = (self.power[a as usize & 255] as u32 >> (a >> 8)) as i16;
        if place & 512 != 0 { -v } else { v }
    }
}

/// What detune adds to the phase's step, for each key code (ymfm's table).
const DETUNE: [[u8; 4]; 32] = [
    [0, 0, 1, 2], [0, 0, 1, 2], [0, 0, 1, 2], [0, 0, 1, 2],
    [0, 1, 2, 2], [0, 1, 2, 3], [0, 1, 2, 3], [0, 1, 2, 3],
    [0, 1, 2, 4], [0, 1, 3, 4], [0, 1, 3, 4], [0, 1, 3, 5],
    [0, 2, 4, 5], [0, 2, 4, 6], [0, 2, 4, 6], [0, 2, 5, 7],
    [0, 2, 5, 8], [0, 3, 6, 8], [0, 3, 6, 9], [0, 3, 7, 10],
    [0, 4, 8, 11], [0, 4, 8, 12], [0, 4, 9, 13], [0, 5, 10, 14],
    [0, 5, 11, 16], [0, 6, 12, 17], [0, 6, 13, 19], [0, 7, 14, 20],
    [0, 8, 16, 22], [0, 8, 16, 22], [0, 8, 16, 22], [0, 8, 16, 22],
];

/// About how high a note is, for detune and envelopes: the block, the frequency's top bit, and whether
/// what's under that is nearer its top (the YM2608 manual's F11 & (F10 | F9 | F8) | !F11 & F10 & F9 & F8).
#[inline(always)]
fn key_code(frequency: u16, block: u8) -> u8 {
    let (top, under) = (frequency >> 10 & 1, frequency >> 7 & 7);
    (block & 7) << 2 | (top as u8) << 1 | if top != 0 { under != 0 } else { under == 7 } as u8
}

/// What vibrato adds to a frequency, in halves. It's a number of quarters of the frequency's top seven bits, which
/// goes up and down as the slow oscillator does; and the smaller depths have a half or a quarter of that.
#[inline(always)]
fn vibrato(frequency: u16, depth: u8, at: u8) -> i32 {
    const QUARTERS: [[u8; 8]; 8] = [
        [0; 8],
        [0, 0, 0, 0, 1, 1, 1, 1],
        [0, 0, 0, 1, 1, 1, 2, 2],
        [0, 0, 1, 1, 2, 2, 3, 3],
        [0, 0, 1, 2, 2, 2, 3, 4],
        [0, 0, 2, 3, 4, 4, 5, 6],
        [0, 0, 2, 3, 4, 4, 5, 6],
        [0, 0, 2, 3, 4, 4, 5, 6],
    ];
    if depth == 0 {
        return 0;
    }
    let place = at >> 2;
    let place = if place & 8 != 0 { !place } else { place } as usize & 7;
    let quarters = QUARTERS[depth as usize & 7][place] as i32;
    // (Three quarters doesn't count the lowest bit.)
    let top = (frequency >> 4) as i32 & if quarters == 3 { !1 } else { !0 };
    let v = quarters * top >> 2 >> (7 - depth as i32).clamp(0, 2);
    if at & 64 != 0 { -v } else { v }
}

/// How far an envelope goes on one of its steps, at a rate from 0 to 63.
#[inline(always)]
fn stride(rate: u8, steps: u16) -> u16 {
    /// Which steps of eight a rate goes on, from the lowest bit; and, for the fast ones, which it goes twice as far on.
    const GOES: [u8; 4] = [0b1010_1010, 0b1011_1010, 0b1110_1110, 0b1111_1110];
    const DOUBLE: [u8; 4] = [0, 0b0001_0001, 0b0101_0101, 0b0111_0111];
    let (whole, part) = (rate >> 2, rate as usize & 3);
    match rate {
        0 | 1 => 0,
        60.. => 8,
        48.. => 1 << (whole - 12) << (DOUBLE[part] >> (steps & 7) & 1),
        _ => {
            let wait = 11 - whole;
            if steps & ((1 << wait) - 1) != 0 {
                return 0;
            }
            // (The slowest don't have quarters.)
            let part = match rate { 0..=3 => 0, 4..=7 => part & 2, _ => part };
            (GOES[part] >> (steps >> wait & 7) & 1) as u16
        }
    }
}

impl Operator {
    /// One of its rates, of 31, for the note it's playing.
    #[inline(always)]
    fn rate(&self, r: u8, code: u8) -> u8 {
        if r == 0 { 0 } else { (r * 2 + (code >> (3 - (self.key_scale & 3)))).min(63) }
    }

    /// The envelope with its shape the other way up.
    #[inline(always)]
    fn upturned(&self) -> u16 {
        MIDDLE.wrapping_sub(self.envelope) & SILENT
    }
    #[inline(always)]
    fn is_upturned(&self) -> bool {
        self.ssg & SHAPED != 0 && (self.ssg & RISES != 0) != self.turned
    }

    /// As a sample starts, whether its shape has ended. It turns over at once if it's one that does.
    #[inline(always)]
    fn shape(&mut self) -> bool {
        if self.ssg & SHAPED == 0 {
            self.turned = false;
            return false;
        }
        let ended = self.envelope & MIDDLE != 0;
        if ended && self.ssg & TURNS != 0 {
            self.turned = self.ssg & ONCE != 0 || !self.turned;
        }
        ended
    }

    /// How quiet it is, before its level.
    #[inline(always)]
    fn quiet(&self) -> u16 {
        if self.down && self.is_upturned() { self.upturned() } else { self.envelope }
    }

    /// Moves its envelope on by a sample, and says whether its phase starts over. `steps` is there when it's one that envelopes
    /// step on; `ended` is from `shape`; and `with` is bits to put in the envelope.
    #[inline(always)]
    fn advance(&mut self, key: bool, code: u8, steps: Option<u16>, ended: bool, with: u16) -> bool {
        let was = std::mem::replace(&mut self.down, key);
        let struck = key && !was;
        let let_go = was && !key;
        let shaped = self.ssg & SHAPED != 0;
        // (It starts again even if it's let go now, or is silent.)
        let again = ended && was && self.ssg & ONCE == 0;

        let from = if let_go && self.is_upturned() { self.upturned() } else { self.envelope };
        // It has to be just at the level: one that's already past it doesn't stop.
        let arrived = self.state == DECAY && from >> 4 == if self.sustain_level == 15 { 62 } else { self.sustain_level as u16 * 2 };
        let next = match self.state {
            _ if struck || again => ATTACK,
            _ if !key => RELEASE,
            ATTACK if self.envelope == 0 => DECAY,
            DECAY if arrived => SUSTAIN,
            s => s,
        };

        let mut to = from | with;
        if let Some(steps) = steps {
            // It steps as what it was, unless it's changing; but one that's let go does, if it was fading.
            let fading = self.state != ATTACK;
            if fading && !arrived && (next == self.state || next == RELEASE) {
                let r = match self.state { DECAY => self.decay, SUSTAIN => self.sustain, _ => self.release * 2 + 1 };
                let far = stride(self.rate(r, code), steps);
                // Shapes are four times as fast, and stop at the middle.
                to = to + if !shaped { far } else if from < MIDDLE { far * 4 } else { 0 } & SILENT;
            } else if !fading && next == ATTACK && key {
                let rate = self.rate(self.attack, code);
                if rate < AT_ONCE {
                    let far = (!(self.envelope as i32) * stride(rate, steps) as i32) >> 4;
                    to = (to as i32 + far) as u16 & SILENT;
                }
            }
        }

        if struck || again {
            if self.rate(self.attack, code) >= AT_ONCE {
                to = with;
            }
            self.state = ATTACK;
        } else {
            let over = self.state != ATTACK
                && if shaped {
                    // (Of the shapes that go once, two end silent.)
                    !key && from >= MIDDLE || ended && (self.state == RELEASE || self.ssg & ONCE != 0 && (self.ssg & TURNS != 0) == (self.ssg & RISES != 0))
                } else {
                    self.envelope >= FAINT
                };
            (self.state, to) = if over { (RELEASE, SILENT) } else { (next, to) };
        }
        self.envelope = to;
        if struck || !key {
            self.turned = false;
        }
        struck || ended && self.ssg & (TURNS | ONCE) == 0
    }

    /// How far its phase goes in a sample.
    #[inline(always)]
    fn pace(&self, frequency: u32, block: u8, code: u8) -> u32 {
        let detune = DETUNE[code as usize & 31][self.detune as usize & 3] as u32;
        let step = (frequency & 0xFFF) << (block & 7) >> 2;
        let step = if self.detune & 4 != 0 { step.wrapping_sub(detune) } else { step + detune } & 0x1_FFFF;
        if self.multiple == 0 { step >> 1 } else { step * self.multiple as u32 }
    }
}

impl Channel {
    /// What each operator that's heard played.
    #[inline(always)]
    pub fn heard(&self) -> impl Iterator<Item = i16> + '_ {
        let first = match self.algorithm { 0..=3 => 3, 4 => 2, 5 | 6 => 1, _ => 0 };
        self.ops[first..].iter().map(|o| o.last)
    }

    /// Plays a sample. `dip` is the slow oscillator's part in tremolo, and `levels` whether the operators' own levels count.
    #[inline(always)]
    fn play(&mut self, t: &Tables, dip: u16, levels: bool) {
        let dip = match self.tremolo { 0 => 0, 1 => dip >> 2, 2 => dip, _ => dip << 1 };
        let one = |o: &Operator, by: i32| {
            let quiet = o.quiet() + if o.tremolo { dip } else { 0 } + if levels { (o.level as u16) << 3 } else { 0 };
            t.play((o.phase >> 10) as i32 + by, quiet.min(SILENT))
        };
        // They're worked out in the order 1, 3, 2, 4, so 3 hears what 1 and 2 played last time. (And so does 4, of 2.)
        let [o1, o3, o2, o4] = &mut self.ops;
        let (last1, last2) = (o1.last as i32, o2.last as i32);
        let fed = if self.feedback == 0 { 0 } else { last1 + self.before as i32 >> (10 - (self.feedback & 7)) };
        self.before = o1.last;
        o1.last = one(o1, fed);
        let now1 = o1.last as i32;
        o3.last = one(o3, match self.algorithm { 0 | 2 => last2, 1 => last1 + last2, 5 => last1, _ => 0 } >> 1);
        let now3 = o3.last as i32;
        o2.last = one(o2, match self.algorithm { 0 | 3..=6 => now1, _ => 0 } >> 1);
        o4.last = one(o4, match self.algorithm { 0 | 1 | 4 => now3, 2 => now1 + now3, 3 => last2 + now3, 5 => now1, _ => 0 } >> 1);
        self.out = self.heard().map(|v| v as i32).sum();
    }
}

impl Opn {
    /// Ports 0 and 2 choose a register of each half, and 1 and 3 say what to put in it.
    pub fn write(&mut self, port: u8, v: u8) {
        if port & 1 == 0 {
            self.address = (port as u16 & 2) << 7 | v as u16;
            return;
        }
        let (half, r) = (self.address as usize >> 8 & 1, self.address as u8);
        match r {
            0..=0x2F if half == 0 => self.write_common(r, v),
            0x30.. if r & 3 != 3 => self.write_channel(half, r, v),
            _ => {}
        }
    }

    fn write_common(&mut self, r: u8, v: u8) {
        match r {
            0x22 => self.slow = v & 15,
            0x24 => self.period_a = (v as u16) << 2 | self.period_a & 3,
            0x25 => self.period_a = self.period_a & 0x3FC | v as u16 & 3,
            0x26 => self.period_b = v,
            0x27 => {
                self.mode = v;
                self.flags &= !(v >> 4 & 3);
            }
            0x28 if v & 3 != 3 => {
                let c = &mut self.channels[(v & 3) as usize + if v & 4 != 0 { 3 } else { 0 }];
                for (o, bit) in c.ops.iter_mut().zip([4, 6, 5, 7]) {
                    o.key = v >> bit & 1 != 0;
                }
            }
            _ => {}
        }
    }

    fn write_channel(&mut self, half: usize, r: u8, v: u8) {
        let i = r as usize & 3;
        let c = &mut self.channels[half * 3 + i];
        let o = &mut c.ops[r as usize >> 2 & 3];
        let whole = |top: u8| ((top as u16 & 7) << 8 | v as u16, top >> 3);
        match r & 0xFC {
            0x30..=0x3F => (o.detune, o.multiple) = (v >> 4 & 7, v & 15),
            0x40..=0x4F => o.level = v & 127,
            0x50..=0x5F => (o.key_scale, o.attack) = (v >> 6, v & 31),
            0x60..=0x6F => (o.tremolo, o.decay) = (v & 0x80 != 0, v & 31),
            0x70..=0x7F => o.sustain = v & 31,
            0x80..=0x8F => (o.sustain_level, o.release) = (v >> 4, v & 15),
            0x90..=0x9F => o.ssg = v & 15,
            0xA0 => (c.frequency, c.block) = whole(self.waiting[0]),
            0xA4 => self.waiting[0] = v & 63,
            0xA8 if half == 0 => self.special[i] = whole(self.waiting[1]),
            0xAC => self.waiting[1] = v & 63,
            0xB0 => (c.feedback, c.algorithm) = (v >> 3 & 7, v & 7),
            0xB4 => (c.left, c.right, c.tremolo, c.vibrato) = (v & 0x80 != 0, v & 0x40 != 0, v >> 4 & 3, v & 7),
            _ => {}
        }
    }

    /// Moves the timers on, and says whether A has started: for the first time, or over again.
    fn count(&mut self) -> bool {
        // (One that's stopped still has the count that was coming to it.)
        let going = std::mem::replace(&mut self.going, self.mode & 3);
        let (fresh, turn) = (self.mode & !going, self.sixteen == 15);
        self.sixteen = self.sixteen + 1 & 15;
        let over_a = going & 1 != 0 && self.count_a >= 1023;
        let over_b = going & 2 != 0 && turn && self.count_b == 255;
        if fresh & 1 != 0 || over_a {
            self.count_a = self.period_a;
        } else if going & 1 != 0 {
            self.count_a += 1;
        }
        if fresh & 2 != 0 || over_b {
            self.count_b = self.period_b;
        } else if going & 2 != 0 && turn {
            self.count_b += 1;
        }
        self.flags |= (over_a as u8 | (over_b as u8) << 1) & self.mode >> 2;
        fresh & 1 != 0 || over_a
    }

    /// Moves the slow oscillator on. Its count never stops, though where it is goes back to the start while it's off.
    fn sway(&mut self) {
        const LENGTHS: [u8; 8] = [108, 77, 71, 67, 62, 44, 8, 5];
        let length = LENGTHS[self.slow as usize & 7];
        // It's over once each bit of the length is there, which is sooner or later than the length itself if the rate's just changed.
        let over = self.slow_count & length == length;
        self.slow_count = if over { 1 } else { self.slow_count + 1 & 127 };
        self.slow_at = if self.slow & 8 == 0 { 0 } else { self.slow_at + over as u8 & 127 };
    }

    /// Moves everything on by a sample.
    pub fn sample(&mut self) {
        let t = tables();
        // Channel 3 can have a frequency for each operator; and in one of those modes, timer A plays its keys. Then
        // the operators' levels aren't added to what's heard, but put in the envelopes as the timer starts.
        let (own, timed) = (self.mode & 0xC0 != 0, self.mode >> 6 == 2);
        let played = self.count() && timed;
        let steps = (self.third == 1).then_some(self.steps);
        let at = self.slow_at;
        let dip = if at & 64 == 0 { !at } else { at } as u16 & 63;

        for (n, c) in self.channels.iter_mut().enumerate() {
            if self.has >> n & 1 == 0 {
                continue;
            }
            let third = n == 2;
            let ended: [bool; 4] = std::array::from_fn(|i| c.ops[i].shape());
            c.play(t, dip, !(third && timed));

            // Operator 1's key comes a sample after the others'.
            let late = std::mem::replace(&mut c.late, c.ops[0].key);
            let note = |frequency: u16, block: u8| ((frequency as i32 * 2 + vibrato(frequency, c.vibrato, at)) as u32, block, key_code(frequency, block));
            let shared = note(c.frequency, c.block);
            for (i, o) in c.ops.iter_mut().enumerate() {
                let (frequency, block, code) = match i {
                    0..=2 if third && own => {
                        let (f, b) = self.special[[1, 0, 2][i]];
                        note(f, b)
                    }
                    _ => shared,
                };
                let played = third && played;
                let key = played || if i == 0 { late } else { o.key };
                let over = o.advance(key, code, steps, ended[i], if played { (o.level as u16) << 3 } else { 0 });
                o.phase = if over { 0 } else { o.phase + o.pace(frequency, block, code) & 0xF_FFFF };
            }
        }

        self.sway();
        self.third = (self.third + 1) % 3;
        if steps.is_some() {
            // (It never goes back to nothing.)
            self.steps = if self.steps >= 4095 { 1 } else { self.steps + 1 };
        }
    }
}
