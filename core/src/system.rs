//! The system ROM: MacNeo's own, which is put together from its source, or one of the owner's.
//! With it go the tiles and the Z80's program that an arcade machine has for when a cartridge's aren't in.

use crate::{asm, cart, expr};
use std::path::Path;
use std::sync::{Arc, OnceLock};

pub const SIZE: usize = 0x2_0000;

#[derive(Clone)]
pub struct System {
    pub rom: Vec<u8>,
    pub fix: Arc<Vec<u8>>,
    pub sound: Arc<Vec<u8>>,
    pub name: String,
    pub arcade: bool,
    /// Where it's from: 0 Japan, 1 America, 2 Europe (and most of Asia).
    pub country: u8,
    /// What tells it from another.
    pub id: u32,
    /// MacNeo's own.
    pub ours: bool,
}

/// The ones that are known: their CRC-32s, names, whether they're for arcades, and countries.
const KNOWN: [(u32, &str, bool, u8); 28] = [
    (0x9036_D879, "MVS, Europe, version 2", true, 2), (0xC7F2_FA45, "MVS, Europe, version 1", true, 2), (0x2723_A5B5, "MVS, America, version 1", true, 1), (0xE729_43DE, "MVS, America, version 2", true, 1),
    (0x62F0_21F4, "MVS, America, four slots", true, 1), (0x91B6_4BE3, "MVS, Asia, version 3", true, 2), (0x03CC_9F6A, "MVS, Asia, version 4.5", true, 2), (0x9FB0_ABE4, "MVS, Japan, version 1", true, 0),
    (0xACED_E59C, "MVS, Japan, version 2", true, 0), (0xF0E8_F27D, "MVS, Japan, version 3", true, 0), (0xDFF6_D41F, "MVS, Japan, J3", true, 0), (0x162F_0EBE, "MVS, hotels’", true, 0),
    (0xD27A_71F1, "AES, Europe and America", false, 2), (0x16D0_C132, "AES, Japan", false, 0), (0x698E_BB7D, "Development machine", true, 0), (0xA7AA_B458, "Universe BIOS 4.0", true, 2),
    (0x2485_8466, "Universe BIOS 3.3", true, 2), (0xA4E8_B9B3, "Universe BIOS 3.2", true, 2), (0x0C58_093F, "Universe BIOS 3.1", true, 2), (0xA97C_89A9, "Universe BIOS 3.0", true, 2),
    (0x2766_4EB5, "Universe BIOS 2.3", true, 2), (0x2D50_996A, "Universe BIOS 2.2", true, 2), (0x8DAB_F76B, "Universe BIOS 2.1", true, 2), (0x0C12_C2AD, "Universe BIOS 2.0", true, 2),
    (0xB24B_44A0, "Universe BIOS 1.3", true, 2), (0x4FA6_98E9, "Universe BIOS 1.2", true, 2), (0x5DDA_0D84, "Universe BIOS 1.1", true, 2), (0x0CE4_53A0, "Universe BIOS 1.0", true, 2),
];
const SFIX: u32 = 0xC2EA_0CFD;
const SM1: u32 = 0x9441_6D67;

const FILES: [(&str, &str); 5] = [
    ("system.asm", include_str!("../../resources/system/system.asm")), ("calendar.i", include_str!("../../resources/system/calendar.i")), ("card.i", include_str!("../../resources/system/card.i")), ("font.i", include_str!("../../resources/system/font.i")),
    ("sound.i", include_str!("../../resources/system/sound.i")),
];

pub fn crc(b: &[u8]) -> u32 {
    let mut c = flate2::Crc::new();
    c.update(b);
    c.sum()
}

/// MacNeo's own, for a machine at home or in an arcade, in one of the three countries.
pub fn built_in(arcade: bool, country: u8) -> System {
    static MADE: OnceLock<System> = OnceLock::new();
    let mut s = MADE.get_or_init(|| {
        let p = asm::assemble_parts("system.asm", &FILES, &expr::Nothing).unwrap_or_else(|e| panic!("the system ROM: {e}"));
        let mut rom = vec![0xFF; SIZE];
        for (s, d) in p.sections.iter().map(|s| (s, &s.data)).filter(|x| matches!(x.0.kind, asm::Kind::Code | asm::Kind::Data)) {
            if let Some(o) = s.org.filter(|_| !d.is_empty()) {
                let at = o as usize & SIZE - 1;
                rom[at..at + d.len()].copy_from_slice(d);
            }
        }
        System { rom, fix: Arc::new(p.other(asm::Kind::Fix)), sound: Arc::new(p.other(asm::Kind::Sound)), name: "MacNeo’s own".into(), arcade: false, country: 0, id: 0, ours: true }
    }).clone();
    (s.arcade, s.country) = (arcade, country);
    s.rom[0x400..0x402].copy_from_slice(&[(arcade as u8) << 7, country]);
    // (This changes when a state saved with it wouldn't go on.)
    s.id = 0x100 | (arcade as u32) << 4 | country as u32;
    s
}

impl System {
    /// One of the owner's: a file that's just it, or a ZIP with several, of which it's the one that suits the machine and country best.
    pub fn open(path: &Path, arcade: bool, country: Option<u8>) -> Result<System, String> {
        let b = std::fs::read(path).map_err(|e| format!("The BIOS file can’t be read: {e}"))?;
        let mut files = if b.starts_with(b"PK") { cart::unzip(&b)? } else { vec![(String::new(), b)] };
        // (What goes with it could be beside it.)
        if let Some(d) = path.parent() {
            files.extend(["sfix.sfix", "sm1.sm1"].iter().filter_map(|n| std::fs::read(d.join(n)).ok().map(|b| (n.to_string(), b))));
        }
        Self::choose(&files, arcade, country)
    }

    pub fn choose(files: &[(String, Vec<u8>)], arcade: bool, country: Option<u8>) -> Result<System, String> {
        let mut found: Vec<System> = files.iter().filter_map(|f| Self::one(&f.1)).collect();
        found.sort_by_key(|s| (s.arcade != arcade, country.is_some_and(|c| c != s.country), !(country.is_none() && s.country == 1)));
        let mut s = found.into_iter().next().ok_or("That isn’t a Neo Geo’s BIOS: it’s 128K, and starts the machine.")?;
        let part = |id: u32| files.iter().find(|f| crc(&f.1) == id).map(|f| Arc::new(f.1.clone()));
        if let Some(f) = part(SFIX) {
            s.fix = f;
        }
        if let Some(f) = part(SM1) {
            s.sound = f;
        }
        s.id = crc(&s.rom) ^ crc(&s.fix).rotate_left(1) ^ crc(&s.sound).rotate_left(2);
        Ok(s)
    }

    /// A file that's a BIOS, going by its hash, or else by where it starts.
    fn one(b: &[u8]) -> Option<System> {
        if b.len() != SIZE {
            return None;
        }
        let id = crc(b);
        let mut rom = b.to_vec();
        let starts = |r: &[u8]| r[..8] == [0, 0x10, 0xF3, 0, 0, 0xC0, 4, 2];
        if !starts(&rom) {
            rom.chunks_exact_mut(2).for_each(|w| w.swap(0, 1));
        }
        let known = KNOWN.iter().find(|k| k.0 == id);
        if !starts(&rom) && known.is_none() {
            return None;
        }
        let ours = built_in(false, 0);
        Some(System {
            arcade: known.map_or(rom[0x400] & 0x80 != 0, |k| k.2), country: known.map_or(rom[0x401].min(2), |k| k.3), name: known.map_or(format!("Unknown ({id:08x})"), |k| k.1.into()), rom, fix: ours.fix, sound: ours.sound, id, ours: false,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ours_is_put_together() {
        let s = built_in(true, 2);
        assert_eq!((s.rom.len(), s.rom[0x400], s.rom[0x401]), (SIZE, 0x80, 2));
        assert_eq!(s.rom[..4], [0, 0x10, 0xF3, 0]);
        // The calls are where games look for them: each a jump.
        for at in (0x402..=0x4D4).step_by(6) {
            assert_eq!(s.rom[at..at + 2], [0x4E, 0xF9], "{at:x}");
        }
        assert!(s.fix.len() >= 0x2000 && s.sound[0] == 0xC3);
    }

    #[test]
    fn the_owners_is_chosen_by_what_it_is() {
        let file = |kind: u8, country: u8, swapped: bool| {
            let mut r = built_in(false, 0).rom;
            (r[0x400], r[0x401]) = (kind, country);
            if swapped {
                r.chunks_exact_mut(2).for_each(|w| w.swap(0, 1));
            }
            (String::new(), r)
        };
        let files = [(String::new(), vec![0; 99]), file(0x80, 0, false), file(0x80, 1, true), file(0, 2, false)];
        let pick = |arcade, country| System::choose(&files, arcade, country).map(|s| (s.arcade, s.country, s.ours)).unwrap();
        assert_eq!([pick(true, None), pick(true, Some(0)), pick(false, None), pick(false, Some(0))], [(true, 1, false), (true, 0, false), (false, 2, false), (false, 2, false)]);
        assert!(System::choose(&files[..1], true, None).is_err());
        assert!(System::choose(&[(String::new(), vec![0; SIZE])], true, None).is_err());
    }
}
