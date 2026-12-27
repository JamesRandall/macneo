//! The whole machine.

use crate::board::{Board, HZ};
use crate::cart::Cart;
use crate::cpu::Cpu;
use crate::pads::BUTTONS;
use crate::state::{State, Sync};
use crate::system::System;
use std::sync::Arc;

/// Why the machine stopped running.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Stop {
    /// It ran as long as it was asked to.
    Done,
    /// A frame finished.
    Frame,
    /// The debugger stopped it.
    Debugger,
}

/// Where the machine was sold, which programs can tell. (Cartridges were the same everywhere.)
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Region {
    Japan,
    #[default]
    America,
    Europe,
}
pub const REGIONS: [(&str, Region); 4] = [("auto", Region::America), ("america", Region::America), ("europe", Region::Europe), ("japan", Region::Japan)];

impl Region {
    pub fn name(self) -> &'static str {
        REGIONS[1..].iter().find(|r| r.1 == self).unwrap().0
    }
}
/// The one for the living room, or the one in the arcade.
pub const MACHINES: [(&str, bool); 2] = [("home", false), ("arcade", true)];

pub struct Console {
    pub cpu: Cpu,
    pub board: Board,
    /// What time it was when it was switched on.
    time: u64,
    /// How many times the watchdog's started it again.
    pub barked: u64,
}

const MAGIC: &[u8; 8] = b"MACNEO\x00\x01";

impl Console {
    pub fn new(cart: Arc<Cart>, system: Arc<System>, time: u64) -> Result<Console, String> {
        if let Some(n) = &cart.needs {
            return Err(format!("{n}."));
        }
        let mut c = Console { cpu: Cpu::new(), board: Board::new(cart, system, time), time, barked: 0 };
        c.cpu.reset(&mut c.board);
        Ok(c)
    }

    /// Off and on again. What has a battery stays, and so do the controllers.
    pub fn power_cycle(&mut self) {
        let old = &mut self.board;
        let mut b = Board::new(old.cart.clone(), old.system.clone(), self.time);
        b.save = std::mem::take(&mut old.save);
        b.ports = old.ports.clone();
        b.switches = old.switches;
        b.sound.muted = old.sound.muted;
        b.lspc.hidden = old.lspc.hidden;
        b.lspc.log_changes = old.lspc.log_changes;
        self.board = b;
        self.cpu = Cpu::new();
        self.cpu.reset(&mut self.board);
        self.barked = 0;
    }

    /// The Reset button: everything starts again, but memory keeps what it had.
    pub fn reset(&mut self) {
        self.board.reset();
        self.cpu.reset(&mut self.board);
    }

    pub fn seconds(&self) -> f64 {
        self.board.now as f64 / HZ as f64
    }
    /// The 68000's stopped for good.
    pub fn crashed(&self) -> bool {
        self.cpu.halted
    }

    // MARK: Running

    /// One instruction, or an interrupt.
    #[inline]
    pub fn step(&mut self) {
        self.cpu.step(&mut self.board);
        // (Nothing the Z80 does is noticed sooner than this, unless it's looked at.)
        if self.board.now > self.board.z_now + 1000 {
            self.board.catch_up();
        }
        if self.board.barking() {
            self.barked += 1;
            self.reset();
        }
    }

    /// Runs until `target`, in clocks since it was switched on, or until a frame finishes.
    pub fn run(&mut self, target: u64) -> Stop {
        while self.board.now < target {
            self.step();
            if self.board.lspc.frame_ready {
                self.board.lspc.frame_ready = false;
                return Stop::Frame;
            }
        }
        Stop::Done
    }

    /// Brings everything up to now, so the sound's all there to be taken.
    pub fn settle(&mut self) {
        self.board.catch_up();
        self.board.lspc.run(self.board.now);
        self.board.sound.run(self.board.now);
    }
    /// Makes the picture be as it is this moment, for when it's stopped partway down one.
    pub fn compose(&mut self) {
        self.board.lspc.run(self.board.now);
    }
    pub fn take_audio(&mut self, into: &mut Vec<i16>) {
        into.append(&mut self.board.sound.output);
    }

    // MARK: Save states

    fn sync(&mut self, s: &mut State) {
        self.cpu.sync(s);
        self.board.sync(s);
        self.barked.sync(s);
    }

    /// Everything but what's in ROM.
    pub fn save_state(&mut self) -> Vec<u8> {
        let mut s = State::saver();
        s.bytes(&mut MAGIC.clone());
        let mut id = (self.board.cart.id, self.board.system.id);
        id.sync(&mut s);
        self.sync(&mut s);
        s.finish()
    }

    /// Goes back to a saved state. If it can't, the machine's as it was.
    pub fn load_state(&mut self, data: &[u8]) -> Result<(), String> {
        let mut magic = [0u8; 8];
        let mut id = (0u32, 0u32);
        let mut s = State::loader(data);
        s.bytes(&mut magic);
        id.sync(&mut s);
        if &magic != MAGIC {
            return Err(if magic[..7] == MAGIC[..7] { "This state is from a different version of MacNeo.".into() } else { "This isn’t a MacNeo state.".into() });
        }
        if id.0 != self.board.cart.id {
            return Err("This state was saved with a different cartridge.".into());
        }
        if id.1 != self.board.system.id {
            return Err("This state was saved with a different BIOS, or on the other machine.".into());
        }
        let before = self.save_state();
        self.sync(&mut s);
        if !s.complete() {
            let mut b = State::loader(&before[16..]);
            self.sync(&mut b);
            return Err("This state is damaged.".into());
        }
        Ok(())
    }
}

/// Buttons' names as bits.
pub fn buttons(names: &[&str]) -> Result<u16, String> {
    names.iter().try_fold(0, |v, n| BUTTONS.iter().position(|b| b.eq_ignore_ascii_case(n)).map(|i| v | 1 << i).ok_or(format!("“{n}” isn’t a button. They’re: {}.", BUTTONS.join(", "))))
}
