//! What's plugged into the two ports at the front, or built into a cabinet: a stick, four buttons,
//! Start and Select; and the switches the coins drop through.

use crate::sync_fields;

/// In the order of the bits in `Port::buttons`. The first eight are in the order the machine has them.
/// An arcade machine has no Select for players, but its owner's button for changing games is wired to it.
pub const BUTTONS: [&str; 13] = ["up", "down", "left", "right", "a", "b", "c", "d", "start", "select", "coin", "service", "test"];
/// `Port::kind`s.
pub const PORTS: [&str; 2] = ["none", "joystick"];
pub const JOYSTICK: u8 = 1;

pub const START: u16 = 1 << 8;
pub const SELECT: u16 = 1 << 9;
pub const COIN: u16 = 1 << 10;
pub const SERVICE: u16 = 1 << 11;
pub const TEST: u16 = 1 << 12;

#[derive(Clone, Default)]
pub struct Port {
    pub kind: u8,
    pub buttons: u16,
}
sync_fields!(Port { kind, buttons });

impl Port {
    pub fn new(kind: u8) -> Port {
        Port { kind, buttons: 0 }
    }
    pub fn held(&self, b: u16) -> bool {
        self.kind != 0 && self.buttons & b != 0
    }
    /// The stick and buttons, as they're read: low for held. A stick can't go both ways at once.
    pub fn read(&self) -> u8 {
        if self.kind == 0 {
            return 0xFF;
        }
        let mut v = self.buttons as u8;
        for both in [3, 12] {
            if v & both == both {
                v &= !both;
            }
        }
        !v
    }
}
