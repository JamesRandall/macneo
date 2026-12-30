//! A Neo Geo, for the arcade or for the home: no windows, clocks or threads. The same things done to it at
//! the same times always have the same results.

#![allow(clippy::precedence)]

pub mod adpcm;
pub mod asm;
pub mod banks;
pub mod board;
pub mod card;
pub mod cart;
pub mod clock;
pub mod console;
pub mod cpu;
pub mod debug;
pub mod disasm;
pub mod expr;
pub mod fm;
pub mod inspect;
pub mod isa;
pub mod lspc;
pub mod names;
pub mod opn;
pub mod pads;
pub mod png;
pub mod rewind;
pub mod session;
pub mod sound;
pub mod ssg;
pub mod state;
pub mod symbols;
pub mod system;
pub mod z80;
pub mod z80asm;
pub mod z80dis;

pub use console::{Console, Region, Stop};
