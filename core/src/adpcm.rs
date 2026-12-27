//! The YM2610's two sorts of samples: six voices of one (A), at a rate that's fixed, and a voice
//! of the other (B), at any rate. Each four bits say how far to go from the sample before.

use crate::sync_fields;

const STEPS: [i32; 49] = [
    16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552,
];
const ADJUST: [i8; 8] = [-1, -1, -1, -1, 2, 5, 7, 9];
const SCALE: [i32; 8] = [57, 57, 57, 57, 77, 102, 128, 153];

/// The A sort's sample, and how big its steps are. The sample's twelve bits, and goes round if it goes too far.
#[derive(Clone, Copy, Default)]
pub struct DecoderA {
    pub value: i16,
    pub step: u8,
}
sync_fields!(DecoderA { value, step });
impl DecoderA {
    pub fn next(&mut self, n: u8) -> i16 {
        let by = (2 * (n as i32 & 7) + 1) * STEPS[self.step as usize] / 8;
        let v = self.value as i32 + if n & 8 != 0 { -by } else { by };
        self.value = ((v << 20) >> 20) as i16;
        self.step = (self.step as i8 + ADJUST[n as usize & 7]).clamp(0, 48) as u8;
        self.value
    }
}
/// The B sort's: sixteen bits, and it stays at the ends.
#[derive(Clone, Copy)]
pub struct DecoderB {
    pub value: i16,
    pub step: i32,
}
sync_fields!(DecoderB { value, step });
impl Default for DecoderB {
    fn default() -> Self {
        DecoderB { value: 0, step: 127 }
    }
}
impl DecoderB {
    pub fn next(&mut self, n: u8) -> i16 {
        let by = (2 * (n as i32 & 7) + 1) * self.step / 8;
        self.value = (self.value as i32 + if n & 8 != 0 { -by } else { by }).clamp(-32768, 32767) as i16;
        self.step = (self.step * SCALE[n as usize & 7] / 64).clamp(127, 24576);
        self.value
    }
}

/// Samples made into fours of bits, whichever comes closest each time. (For the assembler.)
pub fn encode_a(s: &[i16]) -> Vec<u8> {
    let mut d = DecoderA::default();
    pack(s, |v| {
        let v = (v >> 4) as i32;
        let best = (0..16u8).min_by_key(|n| {
            let by = (2 * (*n as i32 & 7) + 1) * STEPS[d.step as usize] / 8;
            let to = d.value as i32 + if n & 8 != 0 { -by } else { by };
            (to - v).abs() + if (-2048..2048).contains(&to) { 0 } else { 1 << 16 }
        }).unwrap();
        d.next(best);
        best
    })
}
pub fn encode_b(s: &[i16]) -> Vec<u8> {
    let mut d = DecoderB::default();
    pack(s, |v| {
        let best = (0..16u8).min_by_key(|n| (d.clone().next(*n) as i32 - v as i32).abs()).unwrap();
        d.next(best);
        best
    })
}
/// Two to a byte, and up to a whole 256 bytes.
fn pack(s: &[i16], mut one: impl FnMut(i16) -> u8) -> Vec<u8> {
    let n = s.len().div_ceil(512) * 512;
    (0..n / 2).map(|i| {
        let mut at = |i: usize| one(s.get(i).copied().unwrap_or(0));
        at(i * 2) << 4 | at(i * 2 + 1)
    }).collect()
}

#[derive(Clone, Copy, Default)]
pub struct VoiceA {
    pub start: u16,
    pub end: u16,
    pub level: u8,
    pub left: bool,
    pub right: bool,
    pub on: bool,
    /// The next nibble.
    pub at: u32,
    decoder: DecoderA,
    pub out: i32,
}
sync_fields!(VoiceA { start, end, level, left, right, on, at, decoder, out });

impl VoiceA {
    pub fn play(&mut self) {
        (self.on, self.at, self.decoder, self.out) = (true, (self.start as u32) << 9, DecoderA::default(), 0);
    }
    pub fn stop(&mut self) {
        (self.on, self.out) = (false, 0);
    }
    /// True if that's the end of it.
    fn tick(&mut self, rom: &[u8], total: u8) -> bool {
        if !self.on {
            return false;
        }
        // (Only twenty bits of where it is go up: a sample can't go from one megabyte to the next.)
        if self.at >> 9 & 0xFFF == (self.end as u32 + 1) & 0xFFF {
            self.stop();
            return true;
        }
        let b = rom.get((self.at >> 1) as usize).copied().unwrap_or(0);
        let n = if self.at & 1 == 0 { b >> 4 } else { b & 15 };
        self.at = self.at & !0x1F_FFFF | (self.at + 1) & 0x1F_FFFF;
        let v = self.decoder.next(n) as i32;
        // Quieter in steps of three quarters of a decibel: seven eighths of the way, and then halves.
        let quiet = (31 - self.level as u32) + (63 - total as u32);
        self.out = if quiet >= 63 { 0 } else { (v * (15 - (quiet as i32 & 7)) << 1) >> (quiet >> 3) >> 1 & !3 };
        false
    }
}

#[derive(Clone, Copy, Default)]
pub struct VoiceB {
    pub start: u16,
    pub end: u16,
    pub rate: u16,
    pub volume: u8,
    pub left: bool,
    pub right: bool,
    pub control: u8,
    pub on: bool,
    pub at: u32,
    phase: u16,
    decoder: DecoderB,
    was: i16,
    pub out: i32,
}
sync_fields!(VoiceB { start, end, rate, volume, left, right, control, on, at, phase, decoder, was, out });

impl VoiceB {
    fn begin(&mut self) {
        (self.at, self.decoder, self.was) = ((self.start as u32) << 9, DecoderB::default(), 0);
    }
    fn tick(&mut self, rom: &[u8]) -> bool {
        if !self.on {
            return false;
        }
        let mut over = false;
        let (phase, next) = self.phase.overflowing_add(self.rate);
        self.phase = phase;
        if next {
            if self.at >> 9 == self.end as u32 + 1 {
                over = true;
                if self.control & 0x10 == 0 {
                    (self.on, self.out) = (false, 0);
                    return true;
                }
                self.begin();
            }
            let b = rom.get((self.at >> 1) as usize).copied().unwrap_or(0);
            let n = if self.at & 1 == 0 { b >> 4 } else { b & 15 };
            self.at = self.at + 1 & 0x1FF_FFFF;
            self.was = self.decoder.value;
            self.decoder.next(n);
        }
        // Between one sample and the next it goes in a straight line.
        let (a, b, t) = (self.was as i64, self.decoder.value as i64, self.phase as i64);
        self.out = ((a * (0x10000 - t) + b * t >> 16) * self.volume as i64 >> 8) as i32;
        over
    }
}

#[derive(Clone, Default)]
pub struct Adpcm {
    pub a: [VoiceA; 6],
    pub b: VoiceB,
    /// How loud all of A is: 63 is all the way.
    pub total: u8,
    /// Which have got to their ends, and which of those aren't to say so.
    pub ended: u8,
    pub masked: u8,
    third: u8,
}
sync_fields!(Adpcm { a, b, total, ended, masked, third });

impl Adpcm {
    /// The A sort's registers: 0 to $2D of the second half.
    pub fn write_a(&mut self, r: u8, v: u8) {
        let low = |w: u16| w & 0xFF00 | v as u16;
        let high = |w: u16| w & 0xFF | (v as u16) << 8;
        match r {
            0 => {
                for (i, c) in self.a.iter_mut().enumerate().filter(|c| v >> c.0 & 1 != 0) {
                    if v & 0x80 != 0 {
                        c.stop();
                    } else {
                        c.play();
                        self.ended &= !(1 << i);
                    }
                }
            }
            1 => self.total = v & 63,
            _ => {
                let i = r as usize & 7;
                if i > 5 {
                    return;
                }
                let c = &mut self.a[i];
                match r >> 3 {
                    1 => (c.left, c.right, c.level) = (v & 0x80 != 0, v & 0x40 != 0, v & 31),
                    2 => c.start = low(c.start),
                    3 => c.start = high(c.start),
                    4 => c.end = low(c.end),
                    5 => c.end = high(c.end),
                    _ => {}
                }
            }
        }
    }
    /// The B sort's, and which ends are said: $10 to $1C of the first half.
    pub fn write_b(&mut self, r: u8, v: u8) {
        let b = &mut self.b;
        let low = |w: u16| w & 0xFF00 | v as u16;
        let high = |w: u16| w & 0xFF | (v as u16) << 8;
        match r {
            0x10 => {
                b.control = v;
                if v & 1 != 0 {
                    (b.on, b.control, b.out) = (false, 0, 0);
                } else if v & 0x80 != 0 {
                    b.begin();
                    (b.on, b.phase) = (true, 0);
                    self.ended &= 0x7F;
                } else {
                    (b.on, b.out) = (false, 0);
                }
            }
            0x11 => (b.left, b.right) = (v & 0x80 != 0, v & 0x40 != 0),
            0x12 => b.start = low(b.start),
            0x13 => b.start = high(b.start),
            0x14 => b.end = low(b.end),
            0x15 => b.end = high(b.end),
            0x19 => b.rate = low(b.rate),
            0x1A => b.rate = high(b.rate),
            0x1B => b.volume = v,
            0x1C => {
                self.masked = v & 0xBF;
                self.ended &= !self.masked;
            }
            _ => {}
        }
    }
    /// One of the FM part's samples: every third is one of A's.
    pub fn tick(&mut self, a: &[u8], b: &[u8]) {
        self.third += 1;
        if self.third == 3 {
            self.third = 0;
            for (i, c) in self.a.iter_mut().enumerate() {
                if c.tick(a, self.total) {
                    self.ended |= 1 << i & !self.masked;
                }
            }
        }
        if self.b.tick(b) {
            self.ended |= 0x80 & !self.masked;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn there_and_back() {
        let s: Vec<i16> = (0..2000).map(|i| ((i as f64 / 9.0).sin() * 12000.0) as i16).collect();
        let (mut a, mut b) = (DecoderA::default(), DecoderB::default());
        let near = |out: Vec<i32>, by: i32| assert!(s.iter().zip(&out).skip(100).all(|(x, y)| (*x as i32 - y).abs() < by));
        let both = |d: &[u8]| d.iter().flat_map(|b| [b >> 4, b & 15]).collect::<Vec<_>>();
        near(both(&encode_a(&s)).iter().map(|n| a.next(*n) as i32 * 16).collect(), 900);
        near(both(&encode_b(&s)).iter().map(|n| b.next(*n) as i32).collect(), 900);
        assert_eq!(encode_a(&s).len(), 1024);
    }

    #[test]
    fn voices() {
        let rom = vec![0x70; 1024];
        let mut p = Adpcm::default();
        p.write_a(1, 63);
        for (r, v) in [(0x08, 0xDF), (0x10, 1), (0x18, 0), (0x20, 1), (0x28, 0), (0, 1)] {
            p.write_a(r, v);
        }
        // 256 bytes is 512 samples, each of three ticks.
        let mut n = 0;
        while p.ended == 0 {
            p.tick(&rom, &rom);
            n += 1;
            assert!(n < 2000);
        }
        assert_eq!(n, 513 * 3);
        // B at half speed.
        for (r, v) in [(0x12, 0), (0x14, 0), (0x19, 0), (0x1A, 0x80), (0x1B, 255), (0x11, 0xC0), (0x10, 0x80)] {
            p.write_b(r, v);
        }
        n = 0;
        while p.ended & 0x80 == 0 {
            p.tick(&rom, &rom);
            n += 1;
            assert!(n < 2000);
        }
        assert_eq!(n, 1026);
        // It isn't said if it's masked; and saying it once is enough.
        p.write_b(0x1C, 0x80);
        assert_eq!(p.ended, 1);
        p.write_b(0x10, 0x80);
        (0..1100).for_each(|_| p.tick(&rom, &rom));
        assert_eq!((p.ended, p.b.on), (1, false));
    }
}
