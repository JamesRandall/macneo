//! The YM2610's SSG: three square waves, noise and an envelope, much like the YM2149 on its own.

use crate::sync_fields;

#[derive(Clone)]
pub struct Ssg {
    pub regs: [u8; 14],
    counters: [u16; 3],
    high: [bool; 3],
    noise: u8,
    half: bool,
    /// Seventeen bits of shift register.
    shift: u32,
    envelope: u16,
    /// How far it's got: 32 steps a slope, and which slope.
    step: u8,
    slope: bool,
    held: bool,
}
sync_fields!(Ssg { regs, counters, high, noise, half, shift, envelope, step, slope, held });

/// How loud each of the 32 levels is: a decibel and a half apart.
static LOUD: [i32; 32] = [0, 31, 37, 44, 52, 62, 74, 88, 105, 125, 149, 177, 210, 250, 297, 354, 420, 500, 595, 707, 841, 1000, 1189, 1414, 1682, 2000, 2378, 2828, 3364, 4000, 4757, 5657];

impl Default for Ssg {
    fn default() -> Self {
        let mut regs = [0; 14];
        regs[7] = 0x3F;
        Ssg { regs, counters: [0; 3], high: [false; 3], noise: 0, half: false, shift: 1, envelope: 0, step: 0, slope: false, held: false }
    }
}

impl Ssg {
    pub fn write(&mut self, r: u8, v: u8) {
        const USED: [u8; 14] = [255, 15, 255, 15, 255, 15, 31, 63, 31, 31, 31, 255, 255, 15];
        self.regs[r as usize] = v & USED[r as usize];
        if r == 13 {
            (self.step, self.slope, self.held, self.envelope) = (0, false, false, 0);
        }
    }

    pub fn period(&self, i: usize) -> u16 {
        self.regs[i * 2] as u16 | (self.regs[i * 2 + 1] as u16) << 8
    }
    pub fn envelope_period(&self) -> u16 {
        self.regs[11] as u16 | (self.regs[12] as u16) << 8
    }

    /// Sixteen of the chip's clocks.
    pub fn tick(&mut self) {
        for i in 0..3 {
            self.counters[i] += 1;
            if self.counters[i] >= self.period(i) {
                self.counters[i] = 0;
                self.high[i] = !self.high[i];
            }
        }
        self.half = !self.half;
        if self.half {
            self.noise += 1;
            if self.noise >= self.regs[6] {
                self.noise = 0;
                self.shift = self.shift >> 1 | ((self.shift ^ self.shift >> 3) & 1) << 16;
            }
        }
        if !self.held {
            self.envelope += 1;
            if self.envelope >= self.envelope_period() {
                self.envelope = 0;
                self.step += 1;
                if self.step == 32 {
                    let shape = self.regs[13];
                    self.step = 0;
                    // (Without "continue" it stops at nothing after one; and "hold" stops it where it is.)
                    if shape & 8 == 0 || shape & 1 != 0 {
                        self.held = true;
                    }
                    if shape & 8 != 0 && shape & 2 != 0 {
                        self.slope = !self.slope;
                    }
                }
            }
        }
    }

    pub fn envelope_level(&self) -> u8 {
        let shape = self.regs[13];
        if self.held {
            // Held at the top or the bottom.
            let up = shape & 8 != 0 && (shape & 4 != 0) != self.slope;
            return if up { 31 } else { 0 };
        }
        if (shape & 4 != 0) != self.slope { self.step } else { 31 - self.step }
    }

    pub fn noise_out(&self) -> bool {
        self.shift & 1 != 0
    }
    /// 0 to 31.
    pub fn volume(&self, i: usize) -> u8 {
        let v = self.regs[8 + i];
        if v & 16 != 0 { self.envelope_level() } else if v == 0 { 0 } else { v * 2 + 1 }
    }
    pub fn tone_on(&self, i: usize) -> bool {
        self.regs[7] >> i & 1 == 0
    }
    pub fn noise_on(&self, i: usize) -> bool {
        self.regs[7] >> (3 + i) & 1 == 0
    }
    /// What those of the three voices that are wanted (as bits) are putting out together.
    #[inline]
    pub fn all(&self, wanted: u16) -> i32 {
        let noise = self.noise_out();
        let mut t = 0;
        for i in 0..3 {
            if self.regs[8 + i] != 0 && wanted >> i & 1 != 0 && (self.high[i] || !self.tone_on(i)) && (noise || !self.noise_on(i)) {
                t += LOUD[self.volume(i) as usize];
            }
        }
        t
    }
    /// What a voice is putting out now.
    pub fn out(&self, i: usize) -> i32 {
        let on = (self.high[i] || !self.tone_on(i)) && (self.noise_out() || !self.noise_on(i));
        if on { LOUD[self.volume(i) as usize] } else { 0 }
    }
}
