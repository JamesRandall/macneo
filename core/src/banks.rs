//! The chips on some of the last cartridges that switch their banks in ways of their own, and give
//! games things to check. What's in here is as the NeoGeo Development Wiki has it, and the order
//! of the bits as MAME does. (What they do to jumble the ROMs themselves isn't here.)

/// A cartridge's own way of having more program than there's room for.
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Kind {
    /// A bank's a number, and a megabyte.
    #[default]
    Plain,
    /// NEO-SMA: which game's.
    Sma(u8),
    /// NEO-PVC.
    Pvc,
}

/// Where a bank's number is written, where its random numbers are read, and which bits of what's written make the number, lowest first.
struct Sma {
    bank: u32,
    random: [u32; 2],
    bits: [u8; 6],
    banks: &'static [u16],
}
static SMA: [Sma; 5] = [
    // The King of Fighters '99
    Sma { bank: 0x2F_FFF0, random: [0x2F_FFF8, 0x2F_FFFA], bits: [14, 6, 8, 10, 12, 5], banks: &[0x0, 0x1000, 0x2000, 0x3000, 0x3cc0, 0x4cc0, 0x3f20, 0x4f20, 0x4078, 0x5078, 0x40d0, 0x50d0, 0x4178, 0x5178, 0x4208, 0x5208, 0x4248, 0x5248, 0x4290, 0x5290, 0x42e8, 0x52e8, 0x4318, 0x5318, 0x54d0, 0x5510, 0x5670, 0x5928, 0x5888, 0x5818, 0x5998, 0x5948, 0x5980] },
    // Garou
    Sma { bank: 0x2F_FFC0, random: [0x2F_FFCC, 0x2F_FFF0], bits: [5, 9, 7, 6, 14, 12], banks: &[0x0, 0x1000, 0x2000, 0x3000, 0x2800, 0x3800, 0x2d00, 0x3d00, 0x2f00, 0x3f00, 0x4000, 0x5000, 0x4200, 0x5200, 0x4400, 0x5400, 0x4980, 0x5980, 0x4a00, 0x5a00, 0x4a80, 0x5a80, 0x4b00, 0x5b00, 0x4b80, 0x5b80, 0x4c00, 0x5c00, 0x4c80, 0x5c80, 0x4d00, 0x5d00, 0x4580, 0x5580, 0x4600, 0x5600, 0x4680, 0x5680, 0x4700, 0x5700, 0x4780, 0x5780, 0x4800, 0x5800, 0x4880, 0x5880, 0x4900, 0x5900, 0x5d00, 0x5d80, 0x5e00, 0x5e80, 0x5f00, 0x5f80, 0x6000] },
    // Garou, for the home
    Sma { bank: 0x2F_FFC0, random: [0x2F_FFCC, 0x2F_FFF0], bits: [4, 8, 14, 2, 11, 13], banks: &[0x0, 0x1000, 0x2000, 0x3000, 0x2800, 0x3800, 0x2d00, 0x3d00, 0x2c80, 0x3c80, 0x4000, 0x5000, 0x4200, 0x5200, 0x4400, 0x5400, 0x5980, 0x6980, 0x5a00, 0x6a00, 0x5a80, 0x6a80, 0x5b00, 0x6b00, 0x5b80, 0x6b80, 0x5c00, 0x6c00, 0x5c80, 0x6c80, 0x5d00, 0x6d00, 0x4580, 0x5580, 0x4600, 0x5600, 0x4680, 0x5680, 0x4700, 0x5700, 0x4780, 0x5780, 0x4800, 0x5800, 0x4880, 0x5880, 0x4900, 0x5900, 0x5d80, 0x6d80, 0x5e00, 0x6e00, 0x5e80, 0x6e80, 0x6e80] },
    // Metal Slug 3
    Sma { bank: 0x2F_FFE4, random: [0x2F_FFF8, 0x2F_FFFA], bits: [14, 12, 15, 6, 3, 9], banks: &[0x0, 0x200, 0x400, 0x600, 0x700, 0x900, 0xb00, 0xd00, 0xe00, 0xf00, 0x1200, 0x1300, 0x1400, 0x1500, 0x1800, 0x1900, 0x1a00, 0x1b00, 0x1e00, 0x1f00, 0x2000, 0x2100, 0x2400, 0x2500, 0x2600, 0x2700, 0x2a00, 0x2b00, 0x2c00, 0x2d00, 0x3000, 0x3100, 0x3200, 0x3300, 0x3600, 0x3700, 0x3800, 0x3900, 0x3c00, 0x3d00, 0x4000, 0x4100, 0x4400, 0x4500, 0x4600, 0x4700, 0x4a00, 0x4b00, 0x4c00] },
    // The King of Fighters 2000
    Sma { bank: 0x2F_FFEC, random: [0x2F_FFD8, 0x2F_FFDA], bits: [15, 14, 7, 3, 10, 5], banks: &[0x0, 0x1000, 0x2000, 0x3000, 0x3f78, 0x4f78, 0x3ff8, 0x4ff8, 0x4078, 0x5078, 0x40f8, 0x50f8, 0x4168, 0x5168, 0x41d8, 0x51d8, 0x4240, 0x5240, 0x5238, 0x6238, 0x5260, 0x6260, 0x5280, 0x6280, 0x52a0, 0x62a0, 0x52b8, 0x62b8, 0x52d0, 0x62d0, 0x52e8, 0x62e8, 0x6180, 0x6190, 0x61a0, 0x61a8] },
];

impl Kind {
    /// By the number that every game had. (There were two Garous with the same one, and other banks: see `Cart::open`.)
    pub fn of(ngh: u16) -> Kind {
        match ngh {
            251 => Kind::Sma(0),
            253 => Kind::Sma(1),
            256 => Kind::Sma(3),
            257 => Kind::Sma(4),
            268 | 269 | 271 => Kind::Pvc,
            _ => Kind::Plain,
        }
    }
    pub fn name(self) -> &'static str {
        match self { Kind::Plain => "Plain", Kind::Sma(_) => "NEO-SMA", Kind::Pvc => "NEO-PVC" }
    }
}

#[derive(Clone)]
pub struct Banker {
    /// Where in the program the banked megabyte starts.
    pub at: u32,
    random: u16,
    /// The PVC's own memory, which games keep things in too.
    ram: Vec<u16>,
}
impl Banker {
    pub fn new(k: Kind) -> Banker {
        Banker { at: 0x10_0000, random: 0x2345, ram: vec![0; if k == Kind::Pvc { 0x1000 } else { 0 }] }
    }
    /// What's read from the chip rather than the ROM, if it's anything. `quiet` is for a debugger.
    pub fn read(&mut self, k: Kind, a: u32, quiet: bool) -> Option<u16> {
        match k {
            Kind::Plain => None,
            Kind::Sma(n) => {
                if a & !1 == 0x2F_E446 {
                    return Some(0x9A37);
                }
                if !SMA[n as usize].random.contains(&(a & !1)) {
                    return None;
                }
                let v = self.random;
                if !quiet {
                    let bit = [2, 3, 5, 6, 7, 11, 12, 15].iter().fold(0, |x, b| x ^ v >> b & 1);
                    self.random = v << 1 | bit;
                }
                Some(v)
            }
            Kind::Pvc => (a >= 0x2F_E000).then(|| self.ram[(a >> 1) as usize & 0xFFF]),
        }
    }
    pub fn write(&mut self, k: Kind, a: u32, v: u16, high: bool, low: bool) {
        match k {
            Kind::Plain => {
                // (Either half will do: a byte's on both halves of the bus.)
                if a >= 0x2F_FFF0 {
                    self.at = 0x10_0000 + (v as u32 & 0xFF) * 0x10_0000;
                }
            }
            Kind::Sma(n) => {
                let s = &SMA[n as usize];
                if a & !1 == s.bank {
                    let i = s.bits.iter().enumerate().fold(0, |x, (i, b)| x | (v >> b & 1) << i);
                    self.at = 0x10_0000 + ((*s.banks.get(i as usize).unwrap_or(&0) as u32) << 8);
                }
            }
            Kind::Pvc if a >= 0x2F_E000 => {
                let i = (a >> 1) as usize & 0xFFF;
                let mask = (high as u16 * 0xFF00) | (low as u16 * 0xFF);
                let r = &mut self.ram;
                r[i] = r[i] & !mask | v & mask;
                match i {
                    // A colour taken apart, and one put together.
                    0xFF0 => {
                        let c = r[0xFF0];
                        r[0xFF1] = (c & 0xF0) << 5 | (c & 0x2000) >> 5 | (c & 0xF) << 1 | (c & 0x1000) >> 12;
                        r[0xFF2] = (c & 0x8000) >> 7 | (c & 0xF00) >> 7 | (c & 0x4000) >> 14;
                    }
                    0xFF4 | 0xFF5 => {
                        let (gb, r5) = (r[0xFF4], r[0xFF5]);
                        r[0xFF6] = (gb & 0x1E) >> 1 | (gb & 0x1E00) >> 5 | (r5 & 0x1E) << 7 | (gb & 1) << 12 | (gb & 0x100) << 5 | (r5 & 1) << 14 | (r5 & 0x100) << 7;
                    }
                    0xFF8 | 0xFF9 => self.at = 0x10_0000 + ((r[0xFF9] as u32) << 8 | r[0xFF8] as u32 >> 8 & 0xFE),
                    _ => {}
                }
            }
            Kind::Pvc => {}
        }
    }
}
impl crate::state::Sync for Banker {
    fn sync(&mut self, s: &mut crate::state::State) {
        self.at.sync(s);
        self.random.sync(s);
        s.words(&mut self.ram);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sma() {
        let k = Kind::of(253);
        let mut b = Banker::new(k);
        // Bank 9: bits 0 and 3 of it are bits 5 and 6 of what's written.
        b.write(k, 0x2F_FFC0, 1 << 5 | 1 << 6, true, true);
        assert_eq!(b.at, 0x10_0000 + 0x3F_0000);
        assert_eq!(b.read(k, 0x2F_E446, false), Some(0x9A37));
        assert_eq!([b.read(k, 0x2F_FFCC, true), b.read(k, 0x2F_FFCC, false), b.read(k, 0x2F_FFF0, false)], [Some(0x2345), Some(0x2345), Some(0x468A | (0x2345u16 & 0x98EC).count_ones() as u16 & 1)]);
        assert_eq!(b.read(k, 0x2F_0000, false), None);
        assert_eq!(SMA.iter().map(|s| s.banks.len()).collect::<Vec<_>>(), [33, 55, 55, 49, 36]);
    }

    #[test]
    fn pvc() {
        let k = Kind::of(268);
        let mut b = Banker::new(k);
        b.write(k, 0x2F_FFF2, 0x0131, true, true);
        b.write(k, 0x2F_FFF0, 0x2A00, true, true);
        assert_eq!(b.at, 0x11_312A);
        // A colour comes apart, and goes back together.
        for c in [0x7FFF, 0x8123, 0x5A5A, 0xCAFE] {
            b.write(k, 0x2F_FFE0, c, true, true);
            for (from, to) in [(0x2F_FFE2, 0x2F_FFE8), (0x2F_FFE4, 0x2F_FFEA)] {
                let v = b.read(k, from, false).unwrap();
                b.write(k, to, v, true, true);
            }
            assert_eq!(b.read(k, 0x2F_FFEC, false), Some(c));
        }
    }
}
