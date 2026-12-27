//! The video chips, the LSPC and those round it: 381 sprites that are columns of tiles, the fix
//! layer in front of them, the colours, and the interrupts that go with the picture.
//!
//! It's never run a dot at a time. Whoever's about to change something it would notice calls `run`
//! first, which draws up to that moment with everything as it was; so what's changed in the middle
//! of a line shows from there on. Sprites are put in a line's buffer all at once, as the line
//! before it starts, much as the chip does.

use crate::state::{State, Sync};
use std::sync::{Arc, OnceLock};

/// Master clocks in a dot, and in a line of the picture; and the lines there are.
pub const DOT: u64 = 4;
pub const DOTS: u64 = 384;
pub const LINE: u64 = DOTS * DOT;
pub const LINES: u16 = 264;
pub const WIDTH: usize = 320;
pub const HEIGHT: usize = 224;
/// How many dots into a line the picture starts: after the sync, and the back porch.
const LEFT: u64 = 56;

pub const SPRITES: usize = 381;
pub const PER_LINE: usize = 96;

pub const LAYERS: [&str; 2] = ["Sprites", "Fix"];
pub const HIDE_SPRITES: u8 = 1;
pub const HIDE_FIX: u8 = 2;

/// Where each block of the sprites' memory is, in words: tiles, shrinking, down, across. And the fix layer's map.
pub const SCB1: usize = 0;
pub const FIX: usize = 0x7000;
pub const SCB2: usize = 0x8000;
pub const SCB3: usize = 0x8200;
pub const SCB4: usize = 0x8400;
pub const VRAM_SIZE: usize = 0x8800;

/// What `Change::register` says.
pub const COLOUR: u8 = 0;
pub const VRAM: u8 = 1;
pub const MODE: u8 = 2;
pub const TIMER: u8 = 3;
pub const SHADOW: u8 = 4;
pub const BANK: u8 = 5;
pub const FONT: u8 = 6;
pub const CHANGES: [&str; 7] = ["Colour", "Video memory", "Mode", "Timer", "Shadow", "Palette bank", "Fix tiles"];

/// Interrupts that are waiting, as they're acknowledged.
pub const RESET_IRQ: u8 = 1;
pub const TIMER_IRQ: u8 = 2;
pub const VBLANK_IRQ: u8 = 4;

/// Something written that changes the picture, and when.
#[derive(Clone, Copy)]
pub struct Change {
    pub line: u16,
    pub dot: u16,
    pub register: u8,
    pub address: u16,
    pub value: u16,
}

#[derive(Clone)]
pub struct Frame {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<u32>,
}

/// A sprite, with whatever it takes from the one it's stuck to worked out.
#[derive(Clone, Copy, Default, Debug)]
pub struct Sprite {
    pub x: u16,
    /// Lines from the top of the picture, which can be 512 round.
    pub y: u16,
    /// Tiles: 33 is for ever.
    pub size: u8,
    /// 15 is full width, and 255 full height.
    pub across: u8,
    pub down: u8,
    pub stuck: bool,
}

/// The order dots go in as a sprite's made wider: from one, in the middle, to all sixteen.
const WIDER: [u8; 16] = [8, 4, 12, 2, 14, 6, 10, 0, 9, 3, 15, 7, 13, 1, 11, 5];

pub struct Tables {
    /// Which of a row's sixteen dots are left, for each width: as bits, the first at the bottom.
    pub across: [u16; 16],
    /// Which of a column's 256 lines is on each line of it, for each height: the tile, and the line of that.
    pub down: Vec<[u8; 256]>,
    /// Colours, as RGBA: plainly, and in shadow.
    pub colours: [Vec<u32>; 2],
}
/// The last of a height's lines that are left to be dropped, first to go: each of the two halves of
/// its number, a tile and a line of one, is turned round and starts from the middle. That spreads
/// what's lost evenly, and it comes out as the documented examples do.
fn rank(line: u8) -> u8 {
    let turn = |v: u8| (v ^ 8).reverse_bits() >> 4;
    turn(line & 15) << 4 | turn(line >> 4)
}
pub fn tables() -> &'static Tables {
    static T: OnceLock<Tables> = OnceLock::new();
    T.get_or_init(|| {
        let mut across = [0; 16];
        for (n, m) in across.iter_mut().enumerate() {
            *m = WIDER[..=n].iter().fold(0, |m, b| m | 1 << b);
        }
        let down = (0..=255u8).map(|shrink| {
            let mut t = [0xFF; 256];
            (0..=255u8).filter(|l| rank(*l) <= shrink).enumerate().for_each(|(i, l)| t[i] = l);
            t
        }).collect();
        // Five bits of each, and one that takes a little off all three.
        let colour = |w: u32, light: f64| {
            let one = |high: u32, low: u32| {
                let five = (w >> high & 15) << 1 | w >> low & 1;
                ((five * 2 + (w >> 15 ^ 1)) as f64 / 63.0 * 255.0 * light).round() as u32
            };
            let [r, g, b] = [one(8, 14), one(4, 13), one(0, 12)];
            // (All off but the last bit is still black.)
            if w & 0x7FFF == 0 { 0xFF00_0000 } else { 0xFF00_0000 | b << 16 | g << 8 | r }
        };
        Tables { across, down, colours: [1.0, 0.55].map(|l| (0..0x1_0000).map(|w| colour(w, l)).collect()) }
    })
}

/// Tiles' dots are kept as rows of sixteen, four bits each with the leftmost lowest.
pub type Tiles = Arc<Vec<u64>>;

#[derive(Clone)]
pub struct Lspc {
    pub vram: Vec<u16>,
    /// Both banks of 256 palettes of sixteen.
    pub palettes: Vec<u16>,
    pub bank: bool,
    pub shadow: bool,
    /// The fix layer's drawn with the cartridge's tiles, not the system's.
    pub cart_fix: bool,

    pub address: u16,
    pub modulo: u16,
    pub mode: u16,
    /// How many frames until the tiles that move by themselves do; and how many times they have.
    pub animate_in: u8,
    pub animation: u8,
    pub reload: u32,
    /// When the timer gets to nothing.
    pub timer_at: u64,
    /// The interrupts waiting.
    pub waiting: u8,

    pub line: u16,
    pub line_start: u64,
    pub frame_number: u64,
    pub frame_ready: bool,
    /// The next time something happens.
    pub event: u64,
    /// How far along this line's been drawn.
    drawn: u16,
    /// This line's sprites, and the next's: colours by number, or 0 where there's nothing.
    buffers: [Vec<u16>; 2],
    /// More than could be drawn were on some line of this frame, and of the last.
    crowded: bool,
    pub crowded_before: bool,

    // Not the machine's.
    pub frame: Frame,
    pub hidden: u8,
    pub log_changes: bool,
    changes: Vec<Change>,
    pub last_changes: Vec<Change>,
    tiles: Tiles,
    pub fix_rom: Arc<Vec<u8>>,
    pub system_fix: Arc<Vec<u8>>,
    /// How the cartridge has more fix tiles than there's room to ask for: 0 for not at all, 1 by the row, 2 by the tile.
    fix_banking: u8,
    /// The sprites that have any height, kept from one line to the next while nothing about them changes.
    shown: Vec<(u16, Sprite)>,
    stale: bool,
}

impl Lspc {
    pub fn new(tiles: Tiles, fix_rom: Arc<Vec<u8>>, system_fix: Arc<Vec<u8>>, fix_banking: u8) -> Lspc {
        // (Starting at the top border, a little before the picture.)
        Lspc {
            vram: vec![0; VRAM_SIZE], palettes: vec![0; 0x2000], bank: false, shadow: false, cart_fix: false, address: 0, modulo: 0, mode: 0, animate_in: 0, animation: 0, reload: 0, timer_at: u64::MAX, waiting: RESET_IRQ,
            line: HEIGHT as u16 + 16, line_start: 0, frame_number: 0, frame_ready: false, event: LINE, drawn: 0, buffers: [vec![0; WIDTH], vec![0; WIDTH]], crowded: false, crowded_before: false,
            frame: Frame { width: WIDTH, height: HEIGHT, pixels: vec![0xFF00_0000; WIDTH * HEIGHT] }, hidden: 0, log_changes: false, changes: vec![], last_changes: vec![], tiles, fix_rom, system_fix, fix_banking, shown: vec![], stale: true,
        }
    }

    // MARK: Time

    /// Brings everything up to now.
    pub fn run(&mut self, now: u64) {
        while self.event <= now {
            if self.timer_at <= self.event {
                self.timer();
            }
            if self.line_start + LINE <= self.event {
                self.next_line();
            }
            self.schedule();
        }
        self.draw(now);
    }
    fn schedule(&mut self) {
        self.event = (self.line_start + LINE).min(self.timer_at);
    }
    fn timer(&mut self) {
        if self.mode & 0x10 != 0 {
            self.waiting |= TIMER_IRQ;
        }
        // (Left alone, it goes round the whole of its 32 bits.)
        self.timer_at += if self.mode & 0x80 != 0 { self.reload as u64 + 1 } else { 1 << 32 } * DOT;
    }
    fn set_timer(&mut self, at: u64) {
        self.timer_at = at + (self.reload as u64 + 1) * DOT;
        self.schedule();
    }

    fn next_line(&mut self) {
        self.finish_line();
        self.line_start += LINE;
        self.line += 1;
        self.drawn = 0;
        if self.line == LINES {
            self.line = 0;
            self.crowded_before = std::mem::take(&mut self.crowded);
        }
        if self.line == HEIGHT as u16 {
            self.waiting |= VBLANK_IRQ;
            self.frame_number += 1;
            self.frame_ready = true;
            if self.mode & 0x40 != 0 {
                self.set_timer(self.line_start);
            }
            if self.animate_in == 0 {
                self.animate_in = (self.mode >> 8) as u8;
                self.animation = self.animation + 1 & 7;
            } else {
                self.animate_in -= 1;
            }
            if self.log_changes {
                self.last_changes = std::mem::take(&mut self.changes);
            }
        }
        self.buffers.swap(0, 1);
        let next = (self.line + 1) % LINES;
        if (next as usize) < HEIGHT {
            self.fill(next);
        }
    }

    pub fn dot(&self, now: u64) -> u16 {
        ((now - self.line_start.min(now)) / DOT) as u16
    }
    pub fn vblank(&self) -> bool {
        self.line as usize >= HEIGHT
    }
    /// The line as the chip counts them: the picture's 272 to 495.
    pub fn raster(&self) -> u16 {
        if self.line < 240 { self.line + 0x110 } else { self.line - 240 + 0xF8 }
    }
    /// What the timer's down to.
    pub fn timer_count(&self, now: u64) -> u32 {
        if self.timer_at == u64::MAX { 0 } else { (self.timer_at.saturating_sub(now) / DOT) as u32 }
    }

    // MARK: Drawing

    /// Every sprite, with those that are stuck to the one before put where that puts them.
    pub fn sprites(&self) -> impl Iterator<Item = (usize, Sprite)> + '_ {
        let mut s = Sprite::default();
        (0..=SPRITES).map(move |n| {
            let (shrink, place) = (self.vram[SCB2 + n], self.vram[SCB3 + n]);
            if place & 0x40 != 0 {
                s.x = s.x + s.across as u16 + 1 & 0x1FF;
                s.stuck = true;
            } else {
                s = Sprite { x: self.vram[SCB4 + n] >> 7, y: 496u16.wrapping_sub(place >> 7) & 0x1FF, size: (place & 0x3F) as u8, across: 0, down: shrink as u8, stuck: false };
            }
            s.across = (shrink >> 8 & 15) as u8;
            (n, s)
        }).skip(1)
    }

    /// Puts a line's sprites in the second buffer.
    fn fill(&mut self, line: u16) {
        let mut out = std::mem::take(&mut self.buffers[1]);
        out.fill(0);
        let t = tables();
        if std::mem::take(&mut self.stale) {
            let mut shown = std::mem::take(&mut self.shown);
            shown.clear();
            shown.extend(self.sprites().filter(|s| s.1.size != 0).map(|s| (s.0 as u16, s.1)));
            self.shown = shown;
        }
        let mut count = 0;
        for &(n, s) in &self.shown {
            let from = line.wrapping_sub(s.y) & 0x1FF;
            if from >= (s.size as u16) * 16 && s.size <= 32 {
                continue;
            }
            count += 1;
            if count > PER_LINE {
                break;
            }
            self.strip(t, &mut out, n as usize, s, from);
        }
        self.crowded |= count > PER_LINE;
        self.buffers[1] = out;
    }

    /// Which tile of its column, and which line of that, a sprite shows so far down it.
    fn row(t: &Tables, s: Sprite, from: u16) -> (usize, usize) {
        // The top half's read forwards, and the bottom half from its end back.
        let mut under = from & 0x100 != 0;
        let mut at = if under { !from & 0xFF } else { from };
        if s.size > 32 {
            // For ever: it goes down and back up over and over, as tall as it's been made.
            let tall = s.down as u16 + 1;
            at %= tall * 2;
            if at >= tall {
                at = tall * 2 - 1 - at;
                under = !under;
            }
        }
        let v = t.down[s.down as usize][at as usize] as usize;
        let (tile, row) = (v >> 4, v & 15);
        if under { (tile ^ 31, row ^ 15) } else { (tile, row) }
    }

    /// The tile at a place in a sprite's column: its number (having moved, if it does by itself), and the rest.
    pub fn tile(&self, n: usize, i: usize) -> (u32, u16) {
        let at = n * 64 + i * 2;
        let (low, more) = (self.vram[at], self.vram[at + 1]);
        let mut tile = (more as u32 & 0xF0) << 12 | low as u32;
        if self.mode & 8 == 0 {
            if more & 8 != 0 {
                tile = tile & !7 | self.animation as u32 & 7;
            } else if more & 4 != 0 {
                tile = tile & !3 | self.animation as u32 & 3;
            }
        }
        (tile, more)
    }
    /// A tile's row of sixteen dots.
    #[inline]
    pub fn dots(&self, tile: u32, row: usize) -> u64 {
        self.tiles.get(tile as usize * 16 + row).copied().unwrap_or(0)
    }

    #[inline]
    fn strip(&self, t: &Tables, out: &mut [u16], n: usize, s: Sprite, from: u16) {
        if s.x >= WIDTH as u16 && s.x + 16 <= 512 {
            return;
        }
        let (i, row) = Self::row(t, s, from);
        let (tile, more) = self.tile(n, i);
        let mut dots = self.dots(tile, if more & 2 != 0 { row ^ 15 } else { row });
        if dots == 0 {
            return;
        }
        if more & 1 != 0 {
            dots = dots.swap_bytes();
            dots = dots >> 4 & 0x0F0F_0F0F_0F0F_0F0F | (dots & 0x0F0F_0F0F_0F0F_0F0F) << 4;
        }
        let palette = more >> 8 << 4;
        let mut x = s.x as usize;
        let mut left = t.across[s.across as usize];
        while left != 0 {
            let k = (dots >> (left.trailing_zeros() * 4)) as u16 & 15;
            if k != 0 {
                if let Some(o) = out.get_mut(x & 0x1FF) {
                    *o = palette | k;
                }
            }
            x += 1;
            left &= left - 1;
        }
    }

    /// Which tiles more than the usual 4096 a row of the fix layer has.
    fn fix_bank(&self, column: usize, row: usize) -> usize {
        match self.fix_banking {
            1 => {
                let (mut bank, mut y, mut k) = (0, 0, 0);
                let want = row.wrapping_sub(2) & 31;
                while y <= want {
                    if self.vram[0x7500 + k] == 0x200 && self.vram[0x7580 + k] & 0xFF00 == 0xFF00 {
                        // (A row that changes it is two.)
                        bank = self.vram[0x7580 + k] as usize & 3;
                        y += 1;
                    }
                    y += 1;
                    k += 2;
                }
                bank ^ 3
            }
            2 => (self.vram[0x7500 + (row.wrapping_sub(1) & 31) + 32 * (column / 6)] >> ((5 - column % 6) * 2)) as usize & 3 ^ 3,
            _ => 0,
        }
    }
    /// Which of the fix layer's tiles is somewhere, and its palette.
    pub fn fix_tile(&self, column: usize, row: usize) -> (usize, u16) {
        let w = self.vram[FIX + column * 32 + row];
        ((w & 0xFFF) as usize | if self.cart_fix { self.fix_bank(column, row) << 12 } else { 0 }, w >> 12)
    }
    /// Eight dots of a fix tile, four bits each, the leftmost lowest.
    #[inline]
    pub fn fix_dots(&self, cart: bool, tile: usize, row: usize) -> u32 {
        fix_row(if cart { &self.fix_rom } else { &self.system_fix }, tile, row)
    }

    /// Draws this line as far as it's got.
    fn draw(&mut self, now: u64) {
        let to = ((now.saturating_sub(self.line_start)) / DOT).saturating_sub(LEFT).min(WIDTH as u64) as u16;
        self.draw_to(to);
    }
    fn finish_line(&mut self) {
        self.draw_to(WIDTH as u16);
    }
    #[inline]
    fn draw_to(&mut self, to: u16) {
        if self.line as usize >= HEIGHT || to <= self.drawn {
            return;
        }
        let (line, from, to) = (self.line as usize, self.drawn as usize, to as usize);
        self.drawn = to as u16;
        let colours = &tables().colours[self.shadow as usize];
        let palettes = &self.palettes[(self.bank as usize) << 12..][..0x1000];
        let show = |k: u16| colours[palettes[k as usize] as usize];
        let mut pixels = std::mem::take(&mut self.frame.pixels);
        let out = &mut pixels[line * WIDTH..(line + 1) * WIDTH];
        let backdrop = show(0xFFF);
        if self.hidden & HIDE_SPRITES == 0 {
            for (o, k) in out[from..to].iter_mut().zip(&self.buffers[0][from..to]) {
                *o = if *k == 0 { backdrop } else { show(*k) };
            }
        } else {
            out[from..to].fill(backdrop);
        }
        if self.hidden & HIDE_FIX == 0 {
            for column in from / 8..to.div_ceil(8) {
                let (tile, palette) = self.fix_tile(column, line / 8 + 2);
                let dots = self.fix_dots(self.cart_fix, tile, line & 7);
                if dots != 0 {
                    for x in (column * 8).max(from)..(column * 8 + 8).min(to) {
                        let k = dots >> ((x & 7) * 4) & 15;
                        if k != 0 {
                            out[x] = show(palette << 4 | k as u16);
                        }
                    }
                }
            }
        }
        self.frame.pixels = pixels;
    }

    // MARK: Being written to

    fn log(&mut self, now: u64, register: u8, address: u16, value: u16) {
        if self.log_changes && self.changes.len() < 20_000 {
            self.changes.push(Change { line: self.line, dot: self.dot(now), register, address, value });
        }
    }

    /// One of its registers, by its address halved. (The first four are all there is to read.)
    pub fn read(&mut self, now: u64, r: u32) -> u16 {
        self.run(now);
        self.peek(r)
    }
    pub fn peek(&self, r: u32) -> u16 {
        match r & 3 {
            0 | 1 => self.vram[Self::place(self.address)],
            2 => self.modulo,
            _ => self.raster() << 7 | self.animation as u16 & 7,
        }
    }
    /// The upper part repeats after its 2048 words.
    fn place(a: u16) -> usize {
        a as usize & if a & 0x8000 != 0 { 0x87FF } else { 0x7FFF }
    }
    /// Puts something in video memory.
    #[inline]
    pub fn poke(&mut self, at: usize, v: u16) {
        self.vram[at] = v;
        self.stale |= at >= SCB2;
    }
    pub fn write(&mut self, now: u64, r: u32, v: u16) {
        self.run(now);
        match r & 7 {
            0 => self.address = v,
            1 => {
                let a = self.address;
                self.log(now, VRAM, a, v);
                self.poke(Self::place(a), v);
                self.address = a & 0x8000 | a.wrapping_add(self.modulo) & 0x7FFF;
            }
            2 => self.modulo = v,
            3 => {
                self.log(now, MODE, 6, v);
                self.mode = v;
            }
            4 => {
                self.log(now, TIMER, 8, v);
                self.reload = self.reload & 0xFFFF | (v as u32) << 16;
            }
            5 => {
                self.log(now, TIMER, 10, v);
                self.reload = self.reload & 0xFFFF_0000 | v as u32;
                if self.mode & 0x20 != 0 {
                    self.set_timer(now);
                }
            }
            6 => self.waiting &= !(v as u8 & 7),
            _ => {}
        }
    }

    pub fn colour_at(&self, a: u32) -> usize {
        (self.bank as usize) << 12 | (a >> 1) as usize & 0xFFF
    }
    pub fn set_colour(&mut self, now: u64, i: usize, v: u16) {
        self.run(now);
        self.log(now, COLOUR, i as u16, v);
        self.palettes[i] = v;
    }
    /// Shadow, the palette bank, or whose fix tiles.
    pub fn switch(&mut self, now: u64, which: u8, on: bool) {
        self.run(now);
        self.log(now, which, 0, on as u16);
        match which {
            SHADOW => self.shadow = on,
            BANK => self.bank = on,
            _ => self.cart_fix = on,
        }
    }

    /// The interrupt level it's asking for.
    #[inline(always)]
    pub fn level(&self) -> u8 {
        if self.waiting == 0 { 0 } else if self.waiting & RESET_IRQ != 0 { 3 } else if self.waiting & TIMER_IRQ != 0 { 2 } else { 1 }
    }
}

/// Eight dots of a fix tile. They're kept in pairs, the third and fourth pairs' lines first.
#[inline]
pub fn fix_row(rom: &[u8], tile: usize, row: usize) -> u32 {
    match rom.get(tile * 32 + row..tile * 32 + row + 25) {
        Some(b) => b[16] as u32 | (b[24] as u32) << 8 | (b[0] as u32) << 16 | (b[8] as u32) << 24,
        None => 0,
    }
}

/// Sprites' tiles as they are on a cartridge, made into rows of dots; and back. Each of a tile's four
/// quarters, the right two first, has a byte for each bit of its dots' numbers.
pub fn decode_tiles(c: &[u8]) -> Vec<u64> {
    let spread: Vec<u32> = (0..256u32).map(|b| (0..8).fold(0, |v, i| v | (b >> i & 1) << (i * 4))).collect();
    let half = |b: &[u8]| (0..4).fold(0u32, |v, p| v | spread[b[[0, 2, 1, 3][p]] as usize] << p) as u64;
    let mut out = Vec::with_capacity(c.len() / 8);
    for t in c.chunks_exact(128) {
        out.extend((0..16).map(|y| half(&t[64 + y * 4..]) | half(&t[y * 4..]) << 32));
    }
    out
}
pub fn encode_tiles(t: &[u64]) -> Vec<u8> {
    let mut out = vec![0; t.len() / 16 * 128];
    for (o, rows) in out.chunks_exact_mut(128).zip(t.chunks_exact(16)) {
        for (y, r) in rows.iter().enumerate() {
            for x in 0..16 {
                let at = if x < 8 { 64 } else { 0 } + y * 4;
                for p in 0..4 {
                    o[at + [0, 2, 1, 3][p]] |= ((r >> (x * 4 + p) & 1) as u8) << (x & 7);
                }
            }
        }
    }
    out
}

impl Sync for Lspc {
    fn sync(&mut self, s: &mut State) {
        s.words(&mut self.vram);
        s.words(&mut self.palettes);
        s.words(&mut self.buffers[0]);
        s.words(&mut self.buffers[1]);
        macro_rules! all { ($($f:ident)*) => { $(self.$f.sync(s);)* } }
        all!(bank shadow cart_fix address modulo mode animate_in animation reload timer_at waiting line line_start frame_number frame_ready event drawn crowded crowded_before);
        self.stale = true;
        if s.loading() && (self.line >= LINES || self.drawn > WIDTH as u16) {
            s.fail();
            (self.line, self.drawn) = (0, 0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shrinking() {
        let t = tables();
        // As it's documented for $1B: twenty-eight lines, nearly eight apart.
        let d = &t.down[0x1B];
        assert_eq!([d[0], d[1], d[2], d[26], d[27], d[28], d[255]], [0, 8, 0x10, 0xE8, 0xF8, 0xFF, 0xFF]);
        for n in 0..256 {
            // Each has one more than the last; and they're in order.
            assert!(t.down[n][..=n].windows(2).all(|w| w[0] < w[1]) && t.down[n][n + 1..].iter().all(|v| *v == 0xFF));
        }
        assert!((0..256).all(|i| t.down[255][i] == i as u8));
        assert_eq!((t.across[0], t.across[15], t.across[7]), (1 << 8, 0xFFFF, 0b0101_0101_0101_0101));
        assert!((0..16).all(|n| t.across[n].count_ones() == n as u32 + 1));
    }

    #[test]
    fn tiles_and_back() {
        let c: Vec<u8> = (0..1280u32).map(|i| (i * 2_654_435_761 >> 24) as u8).collect();
        assert_eq!(encode_tiles(&decode_tiles(&c)), c);
        // The top left dot is the lowest bits of the third quarter's first bytes.
        let mut one = vec![0; 128];
        (one[64], one[67]) = (1, 1);
        assert_eq!(decode_tiles(&one)[0], 0b1001);
    }

    #[test]
    fn colours() {
        let c = &tables().colours[0];
        assert_eq!((c[0], c[0x8000], c[0x7FFF]), (0xFF00_0000, 0xFF00_0000, 0xFFFF_FFFF));
        assert_eq!(c[0x4F00] & 0xFF, 0xFF);
        // The dark bit takes a little off, and shadow a lot.
        assert!(c[0xFFFF] & 0xFF < 0xFF && c[0xFFFF] & 0xFF > 0xF0);
        assert!(tables().colours[1][0x7FFF] & 0xFF < 0x90);
    }
}
