//! Everything the processors are plugged into: memory, the two buses and what's on them, and how
//! long it all takes. Time's counted in clocks of the 24 MHz crystal everything's divided down from.

use crate::banks::{Banker, Kind};
use crate::card::{self, BACKUP, CARD};
use crate::cart::Cart;
use crate::clock::Clock;
use crate::cpu;
use crate::lspc::{self, Lspc};
use crate::pads::{Port, COIN, JOYSTICK, SELECT, SERVICE, START, TEST};
use crate::sound::Sound;
use crate::state::{State, Sync};
use crate::system::System;
use crate::z80::{self, Z80};
use std::sync::Arc;

pub const HZ: u64 = 24_000_000;
pub use crate::lspc::LINE;
/// Master clocks in one of the 68000's, and one of the Z80's.
pub const CPU: u64 = 2;
pub const Z: u64 = 6;
/// How long a program can go without saying it's all right before the machine starts it again.
pub const WATCHDOG: u64 = 3_244_030;

/// Where the debugger has the Z80's memory, as the 68000 can't see it: there's nothing of the machine's here.
pub const Z80_AT: u32 = 0xF0_0000;
const WORK: u32 = 0x10_0000;

/// A stretch of memory the debugger's interested in.
pub struct Watch {
    pub id: u32,
    pub from: u32,
    pub length: u32,
    pub read: bool,
    pub write: bool,
}
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Who {
    Main,
    Z80,
}
/// Something that touched it.
pub struct Seen {
    pub id: u32,
    pub address: u32,
    pub size: u8,
    pub was: u16,
    pub value: u16,
    pub write: bool,
    pub who: Who,
}

pub struct Board {
    pub cart: Arc<Cart>,
    pub system: Arc<System>,
    pub ram: Box<[u8; 0x1_0000]>,
    /// The Z80's own.
    pub zram: Box<[u8; 0x800]>,
    /// What has a battery: an arcade machine's memory, and then the card.
    pub save: Vec<u8>,
    pub arcade: bool,

    /// The vectors are the cartridge's, not the system's.
    pub cart_vectors: bool,
    pub backup_locked: bool,
    pub card_locks: [bool; 2],
    pub banker: Banker,
    pub clock: Clock,
    pub ports: [Port; 2],
    /// Switches inside the cabinet, on as ones.
    pub switches: u8,
    /// What the credits' displays say.
    pub digits: [u8; 2],
    digit: u8,
    latch: u8,

    pub lspc: Lspc,
    pub sound: Sound,
    pub z80: Z80,
    pub z_now: u64,
    /// Which part of its ROM is in each of the Z80's windows: from $8000, $C000, $E000 and $F000.
    pub z_banks: [u8; 4],
    /// The last command for the Z80, whether it's yet to be read, and its answer.
    pub command: u8,
    pub asked: bool,
    pub reply: u8,
    pub nmi_on: bool,
    /// The line's gone, and the Z80's still to notice.
    nmi: bool,

    pub now: u64,
    pub kicked: u64,
    /// What was last on the bus, which is what's read where there's nothing.
    open: u16,

    // Not the machine's.
    pub watches: Vec<Watch>,
    pub seen: Vec<Seen>,
}

impl Board {
    pub fn new(cart: Arc<Cart>, system: Arc<System>, time: u64) -> Board {
        let mut save = vec![0; BACKUP];
        save.extend(card::blank(system.country));
        let sound = Sound::new(cart.samples[0].clone(), cart.samples[1].clone());
        let mut b = Board {
            ram: vec![0; 0x1_0000].into_boxed_slice().try_into().unwrap(), zram: vec![0; 0x800].into_boxed_slice().try_into().unwrap(), save, arcade: system.arcade, cart_vectors: false, backup_locked: true, card_locks: [true; 2],
            banker: Banker::new(cart.banks), clock: Clock::new(time), ports: [Port::new(JOYSTICK), Port::new(JOYSTICK)], switches: 0, digits: [0; 2], digit: 0, latch: 0xFF,
            lspc: Lspc::new(cart.tiles.clone(), cart.fix.clone(), system.fix.clone(), cart.fix_banking), sound, z80: { let mut z = Z80::default(); z.reset(); z }, z_now: 0, z_banks: [0; 4], command: 0, asked: false, reply: 0, nmi_on: false, nmi: false,
            now: 0, kicked: 0, open: 0, watches: vec![], seen: vec![], cart, system,
        };
        b.lspc.cart_fix = !b.arcade && !b.system.ours;
        b
    }
    /// The reset line: everything but memory, and what time it is.
    pub fn reset(&mut self) {
        self.catch_up();
        self.lspc.run(self.now);
        self.sound.run(self.now);
        self.sound.reset();
        self.z80.reset();
        (self.z_banks, self.command, self.asked, self.reply, self.nmi_on, self.nmi) = ([0; 4], 0, false, 0, false, false);
        (self.cart_vectors, self.backup_locked, self.card_locks) = (false, true, [true; 2]);
        self.banker = Banker::new(self.cart.banks);
        let l = &mut self.lspc;
        (l.mode, l.timer_at, l.waiting, l.shadow, l.bank, l.cart_fix) = (0, u64::MAX, lspc::RESET_IRQ, false, false, !self.arcade && !self.system.ours);
        self.kicked = self.now;
    }

    pub fn refresh_rate(&self) -> f64 {
        HZ as f64 / LINE as f64 / lspc::LINES as f64
    }
    /// It hasn't been heard from for too long.
    #[inline(always)]
    pub fn barking(&self) -> bool {
        self.now > self.kicked + WATCHDOG
    }

    // MARK: Time

    #[inline(always)]
    fn pass(&mut self, clocks: u64) {
        self.now += clocks * CPU;
        if self.now >= self.lspc.event {
            self.lspc.run(self.now);
        }
    }
    #[inline(always)]
    fn access(&mut self) {
        self.pass(4);
    }

    /// Brings the Z80 up to now.
    pub fn catch_up(&mut self) {
        if self.z_now >= self.now {
            return;
        }
        let mut z = std::mem::take(&mut self.z80);
        while self.z_now < self.now {
            z.step(&mut Lines(self));
            // (Its timers go by samples.)
            if self.z_now >= self.sound.next {
                self.sound.run(self.z_now);
            }
        }
        self.z80 = z;
    }

    // MARK: Memory

    #[inline(always)]
    fn ram16(&self, a: u32) -> u16 {
        let i = a as usize & 0xFFFE;
        (self.ram[i] as u16) << 8 | self.ram[i | 1] as u16
    }
    /// Where an address is in the program's ROM.
    #[inline(always)]
    pub fn rom_offset(&self, a: u32) -> Option<usize> {
        let a = a & 0xFF_FFFF;
        let at = match a >> 20 {
            0 => {
                if a < 0x80 && !self.cart_vectors {
                    return None;
                }
                a as usize
            }
            2 if self.cart.rom.len() > 0x10_0000 => (self.banker.at + (a & 0xF_FFFF)) as usize,
            _ => return None,
        };
        (at < self.cart.rom.len()).then_some(at)
    }
    #[inline(always)]
    fn rom16(&self, a: u32) -> u16 {
        match self.rom_offset(a & !1) {
            Some(i) => (self.cart.rom[i] as u16) << 8 | self.cart.rom[i | 1] as u16,
            None if a & 0xFF_FFFF < 0x80 => self.system16(a),
            None => 0xFFFF,
        }
    }
    #[inline(always)]
    fn system16(&self, a: u32) -> u16 {
        let i = a as usize & 0x1_FFFE;
        (self.system.rom[i] as u16) << 8 | self.system.rom[i | 1] as u16
    }
    /// Whether the system's fix tiles and Z80 program are in, though only an arcade machine has one of those.
    fn own_chips(&self) -> bool {
        !self.lspc.cart_fix
    }
    /// Where an address on the card is in `save`: only odd bytes are there.
    fn card_offset(a: u32) -> Option<usize> {
        (a & 1 != 0).then_some(BACKUP + (a as usize >> 1 & CARD - 1))
    }

    fn status_a(&self) -> u8 {
        let (data, pulse) = if self.arcade { self.clock.out(self.now) } else { (true, true) };
        let mut v = 0x3F | (data as u8) << 7 | (pulse as u8) << 6;
        if self.arcade {
            for (bit, on) in [(0, self.ports[0].held(COIN)), (1, self.ports[1].held(COIN)), (2, self.ports.iter().any(|p| p.held(SERVICE)))] {
                v &= !((on as u8) << bit);
            }
        }
        v
    }
    fn status_b(&self) -> u8 {
        let p = &self.ports;
        let held = [p[0].held(START), p[0].held(SELECT), p[1].held(START), p[1].held(SELECT)];
        (self.arcade as u8) << 7 | held.iter().enumerate().fold(0x0F, |v, (i, h)| v & !((*h as u8) << i))
    }

    /// Everything that's read a register at a time.
    fn read_io(&mut self, a: u32, quiet: bool) -> u16 {
        let two = |high: u8, low: u8| (high as u16) << 8 | low as u16;
        match a >> 16 {
            0x30 | 0x31 => two(self.ports[0].read(), if a & 0x80 != 0 { 0x7F | (!self.ports.iter().any(|p| p.held(TEST)) as u8) << 7 } else { !self.switches }),
            0x32 | 0x33 => {
                if !quiet {
                    self.catch_up();
                }
                two(self.reply, self.status_a())
            }
            0x34 | 0x35 => two(self.ports[1].read(), 0xFF),
            0x38 | 0x39 => two(self.status_b(), 0xFF),
            0x3C | 0x3D => if quiet { self.lspc.peek(a >> 1 & 7) } else { self.lspc.read(self.now, a >> 1 & 7) },
            0x40..=0x7F => self.lspc.palettes[self.lspc.colour_at(a)],
            0x80..=0xBF => two(0xFF, self.save[Self::card_offset(a | 1).unwrap()]),
            0xC0..=0xCF => self.system16(a),
            0xD0..=0xDF if self.arcade => two(self.save[a as usize & 0xFFFE], self.save[a as usize & 0xFFFE | 1]),
            _ => self.open,
        }
    }

    fn write_io(&mut self, a: u32, v: u16, high: bool, low: bool) {
        let (up, down) = ((v >> 8) as u8, v as u8);
        match a >> 16 {
            0x20..=0x2F => {
                if self.cart.rom.len() > 0x10_0000 {
                    self.banker.write(self.cart.banks, a, v, high, low);
                }
            }
            0x30 | 0x31 if low => self.kicked = self.now,
            0x32 | 0x33 if high => {
                self.catch_up();
                (self.command, self.asked) = (up, true);
                self.nmi |= self.nmi_on;
            }
            0x38 | 0x39 if low => match a >> 4 & 7 {
                3 => {
                    // Each display takes the digits as its line goes low.
                    let fell = self.latch & !down;
                    self.latch = down;
                    for (i, bit) in [0x10, 0x20].iter().enumerate() {
                        if fell & bit != 0 {
                            self.digits[i] = !self.digit;
                        }
                    }
                }
                4 => self.digit = down,
                5 if self.arcade => self.clock.write(self.now, down),
                _ => {}
            },
            0x3A | 0x3B if low => {
                let on = a & 0x10 != 0;
                match a >> 1 & 7 {
                    0 => self.lspc.switch(self.now, lspc::SHADOW, on),
                    1 => self.cart_vectors = on,
                    2 => self.card_locks[0] = on,
                    3 => self.card_locks[1] = !on,
                    5 => {
                        // (A real one at home has only the cartridge's.)
                        if self.arcade || self.system.ours {
                            self.catch_up();
                            self.lspc.switch(self.now, lspc::FONT, on);
                        }
                    }
                    6 => self.backup_locked = !on,
                    7 => self.lspc.switch(self.now, lspc::BANK, !on),
                    _ => {}
                }
            }
            0x3C | 0x3D => {
                // (A byte at an even address goes to both halves. One at an odd address goes nowhere.)
                if high {
                    self.lspc.write(self.now, a >> 1 & 7, if low { v } else { up as u16 * 0x101 });
                }
            }
            0x40..=0x7F => {
                let v = if high && low { v } else if high { up as u16 * 0x101 } else { down as u16 * 0x101 };
                self.lspc.set_colour(self.now, self.lspc.colour_at(a), v);
            }
            0x80..=0xBF => {
                if !self.card_locks[0] && !self.card_locks[1] && low {
                    self.save[Self::card_offset(a | 1).unwrap()] = down;
                }
            }
            0xD0..=0xDF if self.arcade && !self.backup_locked => {
                let i = a as usize & 0xFFFE;
                if high {
                    self.save[i] = up;
                }
                if low {
                    self.save[i | 1] = down;
                }
            }
            _ => {}
        }
        if self.now >= self.lspc.event {
            self.lspc.run(self.now);
        }
    }

    // MARK: The Z80's bus

    /// Where one of the Z80's addresses is in its ROM.
    #[inline(always)]
    pub fn z_offset(&self, a: u16) -> usize {
        let b = |i: usize| self.z_banks[i] as usize;
        match a >> 12 {
            0..=7 => a as usize,
            8..=11 => b(0) << 14 | a as usize & 0x3FFF,
            12 | 13 => b(1) << 13 | a as usize & 0x1FFF,
            14 => b(2) << 12 | a as usize & 0xFFF,
            _ => b(3) << 11 | a as usize & 0x7FF,
        }
    }
    #[inline(always)]
    pub fn z_read(&self, a: u16) -> u8 {
        if a >= 0xF800 {
            return self.zram[a as usize & 0x7FF];
        }
        let rom = if self.arcade && self.own_chips() { &self.system.sound } else { &self.cart.sound };
        let i = self.z_offset(a);
        match rom.get(i) {
            Some(b) => *b,
            // (It repeats, if it's small.)
            None if !rom.is_empty() => rom[i % rom.len()],
            None => 0xFF,
        }
    }
    fn z_input(&mut self, port: u16) -> u8 {
        match port >> 2 & 3 {
            0 => {
                self.asked = false;
                self.command
            }
            1 => self.sound.read(self.z_now, port as u8 & 3),
            2 => {
                self.z_banks[3 - (port as usize & 3)] = (port >> 8) as u8;
                0
            }
            _ => 0,
        }
    }
    fn z_output(&mut self, port: u16, v: u8) {
        match port >> 2 & 3 {
            0 => self.command = 0,
            1 => self.sound.write(self.z_now, port as u8 & 3, v),
            2 => {
                let on = port & 0x10 == 0;
                self.nmi |= on && !self.nmi_on && self.asked;
                self.nmi_on = on;
            }
            _ => self.reply = v,
        }
    }

    // MARK: For debuggers

    /// The one address that everything repeated is known by.
    pub fn canonical(&self, a: u32) -> u32 {
        let a = a & 0xFF_FFFF;
        match a >> 20 {
            1 | 0xD => a & 0xF0_FFFF,
            4..=7 => 0x40_0000 | a & 0x1FFF,
            8..=0xB => 0x80_0000 | a & 0xFFF,
            0xC => a & 0xC1_FFFF,
            0xF => a & 0xF0_FFFF,
            3 => match a >> 16 & 15 {
                0xC | 0xD => 0x3C_0000 | a & 15,
                0xA | 0xB => 0x3A_0000 | a & 0x1F,
                8 | 9 => 0x38_0000 | a & 0xF1,
                _ => a & 0x36_0081,
            },
            _ => a,
        }
    }
    pub fn is_memory(&self, a: u32) -> bool {
        matches!(a >> 20 & 15, 1 | 0xC) || self.is_rom(a)
    }
    pub fn is_rom(&self, a: u32) -> bool {
        let a = a & 0xFF_FFFF;
        a < 0x80 || self.rom_offset(a).is_some()
    }

    /// What's at an address, without anything noticing.
    pub fn peek8(&self, a: u32) -> u8 {
        let a = a & 0xFF_FFFF;
        let half = |v: u16| if a & 1 != 0 { v as u8 } else { (v >> 8) as u8 };
        match a >> 20 {
            0 => half(self.rom16(a)),
            1 => self.ram[a as usize & 0xFFFF],
            2 => half(self.banker.clone().read(self.cart.banks, a, true).unwrap_or(self.rom16(a))),
            0xF => self.z_read(a as u16),
            // (Everything there is to read in these can be read without it mattering.)
            3 => half(match a >> 16 & 15 {
                0 | 1 => (self.ports[0].read() as u16) << 8 | !self.switches as u16,
                2 | 3 => (self.reply as u16) << 8 | self.status_a() as u16,
                4 | 5 => (self.ports[1].read() as u16) << 8 | 0xFF,
                8 | 9 => (self.status_b() as u16) << 8 | 0xFF,
                0xC | 0xD => self.lspc.peek(a >> 1 & 7),
                _ => 0,
            }),
            4..=7 => half(self.lspc.palettes[self.lspc.colour_at(a)]),
            8..=0xB => Self::card_offset(a).map_or(0xFF, |i| self.save[i]),
            0xC => half(self.system16(a)),
            0xD if self.arcade => self.save[a as usize & 0xFFFF],
            _ => 0,
        }
    }
    pub fn peek16(&self, a: u32) -> u16 {
        (self.peek8(a) as u16) << 8 | self.peek8(a.wrapping_add(1)) as u16
    }
    pub fn peek32(&self, a: u32) -> u32 {
        (self.peek16(a) as u32) << 16 | self.peek16(a.wrapping_add(2)) as u32
    }
    /// Puts a byte in memory, ROM and all, whatever's locked.
    pub fn poke8(&mut self, a: u32, v: u8) -> bool {
        let a = a & 0xFF_FFFF;
        match a >> 20 {
            0 | 2 => return self.patch(a, v),
            1 => self.ram[a as usize & 0xFFFF] = v,
            0xF => match a as u16 {
                z @ 0xF800.. => self.zram[z as usize & 0x7FF] = v,
                _ => return false,
            },
            3 => self.write_io(a, v as u16 * 0x101, a & 1 == 0, a & 1 != 0),
            4..=7 => {
                let i = self.lspc.colour_at(a);
                let was = self.lspc.palettes[i];
                self.lspc.set_colour(self.now, i, if a & 1 != 0 { was & 0xFF00 | v as u16 } else { was & 0xFF | (v as u16) << 8 });
            }
            8..=0xB => match Self::card_offset(a) {
                Some(i) => self.save[i] = v,
                None => return false,
            },
            0xC => Arc::make_mut(&mut self.system).rom[a as usize & 0x1_FFFF] = v,
            0xD if self.arcade => self.save[a as usize & 0xFFFF] = v,
            _ => return false,
        }
        true
    }
    /// Changes the ROM, for as long as the cartridge is in.
    pub fn patch(&mut self, a: u32, v: u8) -> bool {
        match self.rom_offset(a) {
            Some(i) => Arc::make_mut(&mut self.cart).rom[i] = v,
            None => return false,
        }
        true
    }

    /// Tells the debugger about an access to something it's watching. Writes come here before they happen.
    #[cold]
    fn watch(&mut self, a: u32, size: u8, v: u16, write: bool, who: Who) {
        let a = self.canonical(a);
        for n in 0..self.watches.len() {
            let w = &self.watches[n];
            if (if write { w.write } else { w.read }) && a < w.from + w.length && w.from < a + size as u32 {
                let was = if size == 1 { self.peek8(a) as u16 } else { self.peek16(a) };
                self.seen.push(Seen { id: w.id, address: a, size, was, value: v, write, who });
            }
        }
    }

    #[inline(always)]
    fn read(&mut self, a: u32) -> u16 {
        match a >> 20 {
            0 => self.rom16(a),
            1 => self.ram16(a),
            2 => {
                if self.cart.banks != Kind::Plain {
                    if let Some(v) = self.banker.read(self.cart.banks, a, false) {
                        return v;
                    }
                }
                self.rom16(a)
            }
            _ => self.read_io(a, false),
        }
    }
}

impl cpu::Bus for Board {
    #[inline]
    fn read8(&mut self, a: u32) -> u8 {
        self.access();
        let a = a & 0xFF_FFFF;
        let w = self.read(a);
        let v = if a & 1 != 0 { w as u8 } else { (w >> 8) as u8 };
        if !self.watches.is_empty() {
            self.watch(a, 1, v as u16, false, Who::Main);
        }
        v
    }
    #[inline]
    fn read16(&mut self, a: u32) -> u16 {
        self.access();
        let a = a & 0xFF_FFFF;
        let v = self.read(a);
        if !self.watches.is_empty() {
            self.watch(a, 2, v, false, Who::Main);
        }
        v
    }
    #[inline]
    fn write8(&mut self, a: u32, v: u8) {
        self.access();
        let a = a & 0xFF_FFFF;
        if !self.watches.is_empty() {
            self.watch(a, 1, v as u16, true, Who::Main);
        }
        if a & 0xF0_0000 == WORK {
            self.ram[a as usize & 0xFFFF] = v;
        } else {
            self.write_io(a, v as u16 * 0x101, a & 1 == 0, a & 1 != 0);
        }
    }
    #[inline]
    fn write16(&mut self, a: u32, v: u16) {
        self.access();
        let a = a & 0xFF_FFFF;
        if !self.watches.is_empty() {
            self.watch(a, 2, v, true, Who::Main);
        }
        if a & 0xF0_0000 == WORK {
            let i = a as usize & 0xFFFE;
            [self.ram[i], self.ram[i | 1]] = v.to_be_bytes();
        } else {
            self.write_io(a, v, true, true);
        }
    }
    #[inline]
    fn fetch(&mut self, a: u32, timed: bool) -> u16 {
        if !timed {
            return self.peek16(a);
        }
        self.access();
        let v = self.read(a & 0xFF_FFFF);
        self.open = v;
        v
    }
    #[inline]
    fn idle(&mut self, clocks: u32) {
        self.pass(clocks as u64);
    }
    #[inline(always)]
    fn ipl(&self) -> u8 {
        self.lspc.level()
    }
}

/// The Z80's end.
struct Lines<'a>(&'a mut Board);

impl Lines<'_> {
    #[inline(always)]
    fn seen(&mut self, a: u16, v: u8, write: bool) {
        if !self.0.watches.is_empty() {
            self.0.watch(Z80_AT | a as u32, 1, v as u16, write, Who::Z80);
        }
    }
}
impl z80::Bus for Lines<'_> {
    #[inline]
    fn fetch(&mut self, a: u16) -> u8 {
        self.0.z_now += 4 * Z;
        self.0.z_read(a)
    }
    #[inline]
    fn read(&mut self, a: u16) -> u8 {
        self.0.z_now += 3 * Z;
        let v = self.0.z_read(a);
        self.seen(a, v, false);
        v
    }
    #[inline]
    fn write(&mut self, a: u16, v: u8) {
        self.0.z_now += 3 * Z;
        self.seen(a, v, true);
        if a >= 0xF800 {
            self.0.zram[a as usize & 0x7FF] = v;
        }
    }
    fn input(&mut self, port: u16) -> u8 {
        self.0.z_now += 4 * Z;
        self.0.z_input(port)
    }
    fn output(&mut self, port: u16, v: u8) {
        self.0.z_now += 4 * Z;
        self.0.z_output(port, v);
    }
    fn acknowledge(&mut self) -> u8 {
        self.0.z_now += 7 * Z;
        0xFF
    }
    #[inline]
    fn idle(&mut self, t: u32) {
        self.0.z_now += t as u64 * Z;
    }
    #[inline]
    fn interrupting(&self) -> bool {
        self.0.sound.interrupting()
    }
    #[inline]
    fn nmi(&mut self) -> bool {
        std::mem::take(&mut self.0.nmi)
    }
}

impl Sync for Board {
    fn sync(&mut self, s: &mut State) {
        s.bytes(&mut self.ram[..]);
        s.bytes(&mut self.zram[..]);
        s.bytes(&mut self.save);
        macro_rules! all { ($($f:ident)*) => { $(self.$f.sync(s);)* } }
        all!(cart_vectors backup_locked card_locks banker clock ports switches digits digit latch lspc sound z80 z_now z_banks command asked reply nmi_on nmi now kicked open);
    }
}
