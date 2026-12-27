//! The uPD4990 that arcade machines have to tell them the date and time: a bit goes in and a bit
//! comes out each time its clock's pulsed. What time it is comes from outside, once; and after that from the machine's own.

use crate::board::HZ;
use crate::sync_fields;

#[derive(Clone, Default)]
pub struct Clock {
    /// Seconds since 1970 began, when the machine was switched on.
    pub from: u64,
    /// 48 bits, with the seconds lowest; and the four that say what to do with them.
    shift: u64,
    command: u8,
    lines: u8,
    /// What it was last told to do.
    pub mode: u8,
    /// How often its pulse comes, as a power of two in a second, or in seconds if it's negative.
    pub pulse: i8,
}
sync_fields!(Clock { from, shift, command, lines, mode, pulse });

const STROBE: u8 = 4;
const CLOCK: u8 = 2;

fn bcd(v: u64) -> u64 {
    v / 10 << 4 | v % 10
}
fn plain(v: u64) -> u64 {
    (v >> 4 & 15) * 10 + (v & 15)
}

/// Year, month and day, from days since 1970 began; and back. (Howard Hinnant's sums.)
pub fn date(days: i64) -> (i64, u64, u64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + (m <= 2) as i64, m as u64, (doy - (153 * mp + 2) / 5 + 1) as u64)
}
pub fn days(y: i64, m: u64, d: u64) -> i64 {
    let y = y - (m <= 2) as i64;
    let era = y.div_euclid(400);
    let yoe = y.rem_euclid(400);
    let doy = (153 * (if m > 2 { m as i64 - 3 } else { m as i64 + 9 }) + 2) / 5 + d as i64 - 1;
    era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
}

impl Clock {
    pub fn new(from: u64) -> Clock {
        Clock { from, pulse: 6, ..Default::default() }
    }
    pub fn seconds(&self, now: u64) -> u64 {
        self.from + now / HZ
    }
    /// All of it as the chip has it.
    fn read(&self, now: u64) -> u64 {
        let s = self.seconds(now);
        let day = (s / 86_400) as i64;
        let (y, m, d) = date(day);
        bcd(s % 60) | bcd(s / 60 % 60) << 8 | bcd(s / 3600 % 24) << 16 | bcd(d) << 24 | ((day + 4).rem_euclid(7) as u64) << 32 | m << 36 | bcd(y as u64 % 100) << 40
    }
    fn set(&mut self, now: u64) {
        let v = self.shift;
        let y = plain(v >> 40);
        let at = days(y as i64 + if y < 80 { 2000 } else { 1900 }, (v >> 36 & 15).clamp(1, 12), plain(v >> 24).clamp(1, 31)) * 86_400 + (plain(v >> 16) * 3600 + plain(v >> 8) * 60 + plain(v)) as i64;
        self.from = (at as u64).wrapping_sub(now / HZ);
    }

    pub fn write(&mut self, now: u64, v: u8) {
        let up = v & !self.lines;
        self.lines = v;
        if up & CLOCK != 0 {
            if self.mode == 1 {
                self.shift = self.shift >> 1 | ((self.command & 1) as u64) << 47;
            }
            self.command = self.command >> 1 | (v & 1) << 3;
        }
        if up & STROBE != 0 {
            match self.command {
                2 => self.set(now),
                3 => self.shift = self.read(now),
                4..=7 => self.pulse = [6, 8, 11, 12][self.command as usize & 3],
                8..=11 => self.pulse = [0, -10, -30, -60][self.command as usize & 3],
                _ => {}
            }
            if self.command < 4 {
                self.mode = self.command;
            }
        }
    }
    /// The bit that's coming out, and its pulse.
    pub fn out(&self, now: u64) -> (bool, bool) {
        let period = if self.pulse > 0 { HZ >> self.pulse } else { HZ * self.pulse.unsigned_abs().max(1) as u64 };
        (self.shift & 1 != 0, now % period >= period / 2)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tell(c: &mut Clock, command: u8, now: u64) {
        for i in 0..4 {
            c.write(now, command >> i & 1);
            c.write(now, command >> i & 1 | CLOCK);
        }
        c.write(now, STROBE);
        c.write(now, 0);
    }

    #[test]
    fn telling_the_time() {
        // The 26th of April 1990 was a Thursday.
        let mut c = Clock::new(641_133_045);
        let read = |c: &mut Clock, now: u64| {
            tell(c, 3, now);
            tell(c, 1, now);
            (0..48).fold(0u64, |v, i| {
                let b = c.out(now).0 as u64;
                c.write(now, CLOCK);
                c.write(now, 0);
                v | b << i
            })
        };
        assert_eq!(read(&mut c, 0), 0x90_44_26_12_30_45);
        assert_eq!(read(&mut c, HZ * 20), 0x90_44_26_12_31_05);
        for d in [-1000, 0, 59, 60, 11_016, 20_000] {
            let (y, m, day) = date(d);
            assert_eq!(days(y, m, day), d);
        }
        // Set to the last second of 1999.
        tell(&mut c, 1, 0);
        for i in 0..48 {
            let b = (0x99_C5_31_23_59_59u64 >> i & 1) as u8;
            c.write(0, b);
            c.write(0, b | CLOCK);
        }
        tell(&mut c, 2, 0);
        assert_eq!(read(&mut c, HZ), 0x00_16_01_00_00_00);
        // Its pulse goes up once a second.
        tell(&mut c, 8, 0);
        assert_eq!((c.out(0).1, c.out(HZ / 2).1, c.out(HZ).1), (false, true, false));
    }
}
