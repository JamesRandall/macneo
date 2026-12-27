//! Cartridges: .neo files, and sets of ROMs in a ZIP, as MAME names them. What's in one says what
//! it is as far as it can: names are only for which ROM's which, and even those can be guessed.

use crate::banks::Kind;
use crate::lspc::{decode_tiles, encode_tiles, Tiles};
use std::io::Read;
use std::path::Path;
use std::sync::Arc;

#[derive(Clone)]
pub struct Cart {
    /// The 68000's program, as it sees it.
    pub rom: Vec<u8>,
    /// The fix layer's tiles, the Z80's program, and the samples of each sort.
    pub fix: Arc<Vec<u8>>,
    pub sound: Arc<Vec<u8>>,
    pub samples: [Arc<Vec<u8>>; 2],
    pub tiles: Tiles,

    pub title: String,
    /// What the file says it's called, if it does, or MAME does.
    pub set: String,
    pub maker: String,
    pub year: u16,
    /// The number SNK gave each game.
    pub ngh: u16,
    /// "neo" or "set".
    pub kind: &'static str,
    /// Which file each ROM came from, for a set.
    pub files: Vec<(String, String)>,
    pub banks: Kind,
    pub fix_banking: u8,
    /// Why it can't be played.
    pub needs: Option<String>,
    /// A number that's different for every cartridge.
    pub id: u32,
}

const BIGGEST: usize = 256 << 20;
const HEADER: usize = 4096;

/// A game that was sold: its number, MAME's name for it, its own, who made it and when.
pub struct Known {
    pub ngh: u16,
    pub set: &'static str,
    pub title: &'static str,
    pub maker: &'static str,
    pub year: u16,
}
/// They're from the NeoGeo Development Wiki.
pub fn known() -> impl Iterator<Item = Known> {
    include_str!("games.txt").lines().filter_map(|l| {
        let f: Vec<&str> = l.split('|').collect();
        Some(Known { ngh: f[0].parse().ok()?, set: f[1], title: f[2], maker: f[3], year: f[4].parse().unwrap_or(0) })
    })
}

/// The ROMs of a cartridge, before anything's been made of them.
#[derive(Default)]
pub struct Parts {
    pub program: Vec<u8>,
    pub fix: Vec<u8>,
    pub sound: Vec<u8>,
    pub samples: [Vec<u8>; 2],
    /// As they are on the cartridge, with the odd ROM's bytes first of each pair.
    pub sprites: Vec<u8>,
}

impl Cart {
    pub fn open(path: &Path) -> Result<Cart, String> {
        let b = std::fs::read(path).map_err(|e| format!("“{}” can’t be read: {e}.", path.file_name().unwrap_or_default().to_string_lossy()))?;
        let mut c = Cart::new(&b)?;
        // (A set's files say nothing about what it's called, but its ZIP will.)
        let name = path.file_stem().unwrap_or_default().to_string_lossy().to_string();
        if c.kind == "set" {
            if let Some(k) = known().find(|k| k.set.eq_ignore_ascii_case(&name)) {
                (c.set, c.title, c.maker, c.year) = (k.set.into(), k.title.into(), k.maker.into(), k.year);
            }
        }
        // (The only thing to tell it from the other by is what people call it.)
        if name.eq_ignore_ascii_case("garouh") && c.banks == Kind::of(253) {
            c.banks = Kind::Sma(2);
        }
        if c.title.is_empty() {
            c.title = name;
        }
        Ok(c)
    }

    /// From a file's bytes: a .neo file or a ZIP of ROMs; or a ZIP or gzip with a .neo in it.
    pub fn new(b: &[u8]) -> Result<Cart, String> {
        if b.starts_with(&[0x1F, 0x8B]) {
            let mut out = vec![];
            flate2::read::GzDecoder::new(b).take(BIGGEST as u64).read_to_end(&mut out).map_err(|_| "It’s compressed, but damaged.")?;
            return Cart::neo(&out);
        }
        if b.starts_with(b"7z\xBC\xAF") {
            return Err("It’s a 7-Zip archive: make it a ZIP first.".into());
        }
        if b.starts_with(b"PK\x03\x04") {
            let files = unzip(b)?;
            return match files.iter().find(|f| f.1.starts_with(b"NEO\x01")) {
                Some(f) => Cart::neo(&f.1),
                None => Cart::set(files),
            };
        }
        Cart::neo(b)
    }

    fn neo(b: &[u8]) -> Result<Cart, String> {
        if !b.starts_with(b"NEO\x01") || b.len() < HEADER {
            return Err("It isn’t a Neo Geo cartridge: they’re .neo files, or ZIPs with a set of ROMs in.".into());
        }
        let long = |i: usize| u32::from_le_bytes(b[4 + i * 4..8 + i * 4].try_into().unwrap());
        let mut at = HEADER;
        let mut take = |n: u32| -> Result<Vec<u8>, String> {
            let v = b.get(at..at.saturating_add(n as usize)).ok_or("The file’s not all there.")?;
            at += n as usize;
            Ok(v.to_vec())
        };
        let parts = Parts { program: take(long(0))?, fix: take(long(1))?, sound: take(long(2))?, samples: [take(long(3))?, take(long(4))?], sprites: take(long(5))? };
        let text = |from: usize, n: usize| tidy(&b[from..from + n]);
        let mut c = Cart::made(parts, "neo")?;
        c.title = text(44, 33);
        c.maker = text(77, 17);
        c.year = long(6) as u16;
        if c.title.is_empty() {
            c.name_by_number();
        } else if let Some(k) = known().find(|k| k.ngh == c.ngh) {
            c.set = k.set.into();
        }
        Ok(c)
    }

    fn set(files: Vec<(String, Vec<u8>)>) -> Result<Cart, String> {
        if files.iter().any(|f| f.0.to_lowercase().contains("sp-s2.sp1") || f.0.eq_ignore_ascii_case("sfix.sfix")) {
            return Err("That’s a set of the machine’s own ROMs, not a game’s: BIOSes are added in Settings.".into());
        }
        let mut by: Vec<(char, u32, &String, &Vec<u8>)> = files.iter().filter_map(|(n, b)| which(n, b).map(|(k, i)| (k, i, n, b))).collect();
        by.sort_by_key(|x| (x.0, x.1));
        by.dedup_by_key(|x| (x.0, x.1));
        let of = |k: char| by.iter().filter(|x| x.0 == k).map(|x| (x.1, x.3)).collect::<Vec<_>>();
        let join = |l: Vec<(u32, &Vec<u8>)>| l.iter().flat_map(|x| x.1.iter().copied()).collect::<Vec<u8>>();
        let chips = files.iter().any(|f| f.0.to_lowercase().contains("neo-sma"));
        if of('p').is_empty() {
            return Err(if chips { encrypted("Its program") } else if by.is_empty() { "There’s nothing in the ZIP that’s a Neo Geo ROM: they have names like 201-p1.p1.".into() } else { "There’s no P ROM in the ZIP: it may be the rest of another set.".into() });
        }
        let missing: Vec<&str> = [('c', "C"), ('m', "M")].iter().filter(|m| of(m.0).is_empty()).map(|m| m.1).collect();
        if !missing.is_empty() {
            return Err(format!("There are no {} ROMs in the ZIP: it’s only what’s different from another set, which has the rest.", missing.join(" or ")));
        }
        // V ROMs in two sets, 11 on and 21 on, are for the two sorts of samples.
        let v = of('v');
        let split = v.iter().any(|x| x.0 >= 20);
        let a: Vec<_> = v.iter().filter(|x| !split || x.0 < 20).copied().collect();
        let b: Vec<_> = v.iter().filter(|x| split && x.0 >= 20).copied().collect();
        let mut sprites = vec![];
        for pair in of('c').chunks(2) {
            let [odd, even] = pair else { return Err("There’s an odd number of C ROMs in the ZIP: they come in pairs.".into()) };
            if odd.0 + 1 != even.0 || odd.1.len() != even.1.len() {
                return Err(format!("C ROM {} hasn’t got its other half in the ZIP.", odd.0));
            }
            sprites.extend(odd.1.iter().zip(even.1).flat_map(|(a, b)| [*a, *b]));
        }
        let no_fix = of('s').is_empty();
        let parts = Parts { program: join(of('p')), fix: join(of('s')), sound: join(of('m')), samples: [join(a), join(b)], sprites };
        let mut c = Cart::made(parts, "set")?;
        c.files = by.iter().map(|x| (format!("{}{}", x.0.to_uppercase(), x.1), x.2.clone())).collect();
        c.name_by_number();
        // (Those are the ones whose C ROMs were jumbled, by the CMC chips. A set with its S ROM has been put straight.)
        if c.needs.is_none() && no_fix {
            c.needs = Some(encrypted("What it draws"));
        }
        Ok(c)
    }

    /// Sorts out what order things are in, and what sort of cartridge it is.
    pub fn made(mut p: Parts, kind: &'static str) -> Result<Cart, String> {
        let named = |b: &[u8], at: usize| b.get(at + 0x100..at + 0x107).map_or(0, |n| if n == b"NEO-GEO" { 1 } else if n == b"EN-OEG\0" || &n[..6] == b"EN-OEG" { 2 } else { 0 });
        // Dumps have their bytes the other way round; and the biggest ROMs have their second half first.
        let half = 0x10_0000;
        let (mut way, later) = (named(&p.program, 0), named(&p.program, half));
        if way == 0 && later != 0 && p.program.len() >= 2 * half {
            way = later;
            p.program[..2 * half].rotate_left(half);
        }
        if way == 2 {
            p.program.chunks_exact_mut(2).for_each(|c| c.swap(0, 1));
        }
        if p.program.len() & 1 != 0 {
            p.program.push(0xFF);
        }
        let rom = p.program;
        if rom.len() < 0x200 {
            return Err("There isn’t enough of a program in it to be a cartridge.".into());
        }
        let needs = (way == 0).then(|| encrypted("Its program"));
        let bcd = |v: u8| (v >> 4) as u16 * 10 + (v & 15) as u16;
        let ngh = if way == 0 { 0 } else { bcd(rom[0x108]) * 100 + bcd(rom[0x109]) };
        // Memory's a whole number of tiles, and repeats at the size of its chips.
        p.sprites.resize(p.sprites.len().next_multiple_of(128), 0);
        let mut id = 0x811C_9DC5u32;
        for b in [&rom, &p.fix, &p.sound] {
            id = b.iter().fold(id ^ b.len() as u32, |h, b| (h ^ *b as u32).wrapping_mul(0x0100_0193));
        }
        // (There's too much of the rest to go through all of it.)
        for b in [&p.sprites, &p.samples[0], &p.samples[1]] {
            id = b.iter().step_by(251).fold(id ^ b.len() as u32, |h, b| (h ^ *b as u32).wrapping_mul(0x0100_0193));
        }
        let fix_banking = if p.fix.len() <= 0x2_0000 { 0 } else { match ngh { 253 | 256 | 263 => 1, 257 | 266 | 269 | 271 => 2, _ => 0 } };
        let tiles = Arc::new(decode_tiles(&p.sprites));
        let [a, b] = p.samples;
        let a = Arc::new(a);
        // (Where there's one set of samples, both sorts are in it.)
        let b = if b.is_empty() { a.clone() } else { Arc::new(b) };
        Ok(Cart {
            fix: Arc::new(p.fix), sound: Arc::new(p.sound), samples: [a, b], tiles, title: String::new(), set: String::new(), maker: String::new(), year: 0, ngh, kind, files: vec![],
            banks: if rom.len() > 0x10_0000 { Kind::of(ngh) } else { Kind::Plain }, fix_banking, needs, id, rom,
        })
    }

    fn name_by_number(&mut self) {
        if let Some(k) = known().find(|k| k.ngh == self.ngh) {
            (self.set, self.title, self.maker, self.year) = (k.set.into(), k.title.into(), k.maker.into(), k.year);
        }
    }

    /// As a .neo file.
    pub fn to_neo(&self) -> Vec<u8> {
        let both = !Arc::ptr_eq(&self.samples[0], &self.samples[1]);
        let c = encode_tiles(&self.tiles);
        let none = vec![];
        neo_file([&self.rom, &self.fix, &self.sound, &self.samples[0], if both { &self.samples[1] } else { &none }, &c], &self.title, &self.maker, self.year, self.ngh)
    }

    fn long(&self, at: usize) -> u32 {
        self.rom.get(at..at + 4).map_or(0, |b| u32::from_be_bytes(b.try_into().unwrap()))
    }
    /// The settings an arcade's owner can change: for each region, Japan's first.
    pub fn dips(&self, region: usize) -> Option<Dips> {
        let at = self.long(0x116 + region * 4) as usize;
        if at == 0 || at + 32 > self.rom.len() {
            return None;
        }
        Dips::read(&self.rom[at..])
    }
    /// Its number as it's written in it, which is how an arcade machine knows it.
    pub fn ngh_bcd(&self) -> [u8; 2] {
        [self.rom[0x108], self.rom[0x109]]
    }
    /// Where in the 68000's memory it keeps what's to be saved, and how much.
    pub fn backup(&self) -> (u32, u16) {
        (self.long(0x10E), (self.long(0x110) & 0xFFFF) as u16)
    }
    pub fn layout_name(&self) -> &'static str {
        if self.rom.len() <= 0x10_0000 { "Plain" } else if self.banks == Kind::Plain { "Banked" } else { self.banks.name() }
    }
}

fn encrypted(what: &str) -> String {
    format!("{what} is encrypted, as the last games’ ROMs were. MacNeo can’t undo that: it can play a .neo file of the game, where it’s been done")
}

pub fn neo_file(parts: [&[u8]; 6], title: &str, maker: &str, year: u16, ngh: u16) -> Vec<u8> {
    let mut h = vec![0; HEADER];
    h[..4].copy_from_slice(b"NEO\x01");
    for (i, v) in parts.iter().map(|p| p.len() as u32).chain([year as u32, 0, 0, ngh as u32]).enumerate() {
        h[4 + i * 4..8 + i * 4].copy_from_slice(&v.to_le_bytes());
    }
    for (at, n, t) in [(44, 32, title), (77, 16, maker)] {
        let t: Vec<u8> = t.replace('’', "'").bytes().filter(|b| (32..127).contains(b)).take(n).collect();
        h[at..at + t.len()].copy_from_slice(&t);
    }
    parts.iter().for_each(|p| h.extend(*p));
    h
}

/// The soft DIPs: what a game lets its owner choose, as its header lists them.
#[derive(Clone, Debug, PartialEq)]
pub struct Dips {
    pub game: String,
    pub settings: Vec<Setting>,
}
#[derive(Clone, Debug, PartialEq)]
pub struct Setting {
    pub name: String,
    /// "time" (minutes and seconds), "count" or "choice".
    pub kind: &'static str,
    /// What can be chosen, for a choice; the most it can be, for a count.
    pub choices: Vec<String>,
    pub most: u8,
    pub normal: u16,
    /// Where in the sixteen bytes it's kept, and how many of them it takes.
    pub at: usize,
    pub size: usize,
}
impl Dips {
    fn read(b: &[u8]) -> Option<Dips> {
        let text = |at: usize, n: usize| b.get(at..at + n).map(tidy);
        let mut names = 32;
        let mut next = |n: usize| {
            names += n;
            text(names - n, n)
        };
        let mut settings = vec![];
        // Two times, and two numbers; and then ten choices.
        for i in 0..2 {
            let v = u16::from_be_bytes([b[16 + i * 2], b[17 + i * 2]]);
            if v != 0xFFFF {
                settings.push(Setting { name: next(12)?, kind: "time", choices: vec![], most: 0, normal: v, at: i * 2, size: 2 });
            }
        }
        for i in 0..2 {
            let v = b[20 + i];
            if v != 0xFF {
                settings.push(Setting { name: next(12)?, kind: "count", choices: vec![], most: 99, normal: v as u16, at: 4 + i, size: 1 });
            }
        }
        for i in 0..10 {
            let v = b[22 + i];
            if v == 0 {
                break;
            }
            let name = next(12)?;
            let choices: Vec<String> = (0..v & 15).map(|_| next(12)).collect::<Option<_>>()?;
            settings.push(Setting { name, kind: "choice", most: (v & 15).saturating_sub(1), choices, normal: (v >> 4) as u16, at: 6 + i, size: 1 });
        }
        Some(Dips { game: text(0, 16)?, settings })
    }
    /// The sixteen bytes a game finds its settings in, as they are to begin with.
    pub fn normal(&self) -> [u8; 16] {
        let mut out = [0xFF; 16];
        out[6..].fill(0);
        for s in &self.settings {
            if s.size == 2 {
                out[s.at..s.at + 2].copy_from_slice(&s.normal.to_be_bytes());
            } else {
                out[s.at] = s.normal as u8;
            }
        }
        out
    }
}

fn tidy(b: &[u8]) -> String {
    let end = b.iter().position(|c| *c == 0).unwrap_or(b.len());
    let s: String = b[..end].iter().map(|c| if (32..=126).contains(c) { *c as char } else { ' ' }).collect();
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Whether a file's name is one a cartridge might have.
pub fn is_rom_name(n: &str) -> bool {
    n.to_lowercase().ends_with(".neo")
}

/// Which ROM a file in a set is, by its name: 201-p1.p1, 201-c1.bin, p1.rom and so on. If that doesn't
/// say, what's in it might.
fn which(name: &str, b: &[u8]) -> Option<(char, u32)> {
    let l = name.rsplit('/').next().unwrap().to_lowercase();
    if l.starts_with('.') || l.contains("neo-sma") {
        return None;
    }
    let one = |s: &str| {
        let s = ["sp", "ep", "pg", "pn", "pk"].iter().find_map(|x| s.strip_prefix(x).map(|r| format!("p{r}"))).unwrap_or(s.into());
        let k = s.chars().next().filter(|c| "psmvc".contains(*c))?;
        let d: String = s[1..].chars().take_while(|c| c.is_ascii_digit()).collect();
        // (What's after the number is which version of it: "p1h".)
        (!d.is_empty() && s.len() <= d.len() + 3).then(|| Some((k, d.parse().ok()?)))?
    };
    let (stem, ext) = l.rsplit_once('.').unwrap_or((&l, ""));
    let last = stem.rsplit(['-', '_', ' ']).next().unwrap();
    one(ext).or_else(|| one(last)).or_else(|| {
        let has = |at: usize| b.get(at..at + 6).is_some_and(|n| n == b"NEO-GE" || n == b"EN-OEG");
        (has(0x100) || has(0x10_0100)).then_some(('p', 1))
    })
}

/// Everything in a ZIP that isn't a folder.
pub fn unzip(b: &[u8]) -> Result<Vec<(String, Vec<u8>)>, String> {
    let bad = || "The ZIP’s damaged.".to_string();
    let le = |at: usize, n: usize| b.get(at..at + n).map(|b| b.iter().rev().fold(0usize, |v, b| v << 8 | *b as usize)).ok_or_else(bad);
    let end = (0..=b.len().saturating_sub(22)).rev().take(70_000).find(|i| b[*i..].starts_with(b"PK\x05\x06")).ok_or_else(bad)?;
    let (n, mut at) = (le(end + 10, 2)?, le(end + 16, 4)?);
    let mut out = vec![];
    let mut total = 0;
    for _ in 0..n {
        if b.get(at..at + 4) != Some(b"PK\x01\x02") {
            return Err(bad());
        }
        let (method, packed, size, name, local) = (le(at + 10, 2)?, le(at + 20, 4)?, le(at + 24, 4)?, le(at + 28, 2)?, le(at + 42, 4)?);
        let text = String::from_utf8_lossy(b.get(at + 46..at + 46 + name).ok_or_else(bad)?).to_string();
        at += 46 + name + le(at + 30, 2)? + le(at + 32, 2)?;
        if text.ends_with('/') || text.starts_with("__MACOSX") {
            continue;
        }
        total += size;
        if total > BIGGEST {
            return Err("There’s too much in the ZIP for it to be a cartridge.".into());
        }
        let from = local + 30 + le(local + 26, 2)? + le(local + 28, 2)?;
        let d = b.get(from..from.saturating_add(packed)).ok_or_else(bad)?;
        out.push((text, match method {
            0 => d.to_vec(),
            8 => {
                let mut v = Vec::with_capacity(size);
                flate2::read::DeflateDecoder::new(d).take(size as u64).read_to_end(&mut v).map_err(|_| bad())?;
                v
            }
            _ => return Err("The ZIP’s compressed in a way that isn’t supported.".into()),
        }));
    }
    if out.is_empty() { Err("There’s nothing in the ZIP.".into()) } else { Ok(out) }
}
