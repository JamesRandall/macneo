//! What the scripts in data/fm don't try.

use neo_core::opn::Opn;
use neo_core::state::{State, Sync};

fn set(y: &mut Opn, half: u8, r: u8, v: u8) {
    y.write(half * 2, r);
    y.sample();
    y.sample();
    y.write(half * 2 + 1, v);
}
fn play(y: &mut Opn, n: usize) -> Vec<i32> {
    (0..n).map(|_| { y.sample(); y.channels.iter().map(|c| c.out).sum() }).collect()
}
/// A voice on a channel, without its key.
fn voice(y: &mut Opn, channel: u8, algorithm: u8, ssg: u8) {
    let (half, c) = (channel / 3, channel % 3);
    for (i, o) in [0, 8, 4, 12].into_iter().enumerate() {
        let n = i as u8 + 1;
        for (r, v) in [(0x30, n << 4 | n), (0x40, [24, 30, 28, 8][i]), (0x50, 1 << 6 | 28), (0x60, 9), (0x70, 4), (0x80, 3 << 4 | 7), (0x90, ssg)] {
            set(y, half, r + o + c, v);
        }
    }
    for (r, v) in [(0xB0, 5 << 3 | algorithm), (0xB4, 0xC0), (0xA4, 4 << 3 | 2), (0xA0, 0xA5)] {
        set(y, half, r + c, v);
    }
}

/// Each algorithm, against digests of what Nuked OPN2 played.
#[test]
fn every_algorithm() {
    let want: [u64; 8] = [0x96C7_5B7A_1C65_B67B, 0x2DA6_7395_D63B_E0BC, 0x554B_350A_87DC_F6B6, 0xA8D2_3FED_6919_CB0B, 0x9530_4420_BAD8_1B5F, 0x1BEF_269C_0A84_D356, 0xD2D5_5020_AF8B_B5B4, 0x3208_D3D2_2D3F_FEBB];
    for (a, want) in want.into_iter().enumerate() {
        let mut y = Opn::default();
        let mut sum = 0xCBF2_9CE4_8422_2325u64;
        let mut hear = |y: &mut Opn, n: usize| (0..n).for_each(|_| { y.sample(); sum = (sum ^ y.channels[1].out as u32 as u64).wrapping_mul(0x100_0000_01B3); });
        let mut set = |y: &mut Opn, r: u8, v: u8| { y.write(0, r); hear(y, 2); y.write(1, v); };
        for (i, o) in [0u8, 8, 4, 12].into_iter().enumerate() {
            let n = i as u8 + 1;
            for (r, v) in [(0x30, n << 4 | n), (0x40, [24, 30, 28, 8][i]), (0x50, 1 << 6 | 28), (0x60, 9), (0x70, 4), (0x80, 3 << 4 | 7), (0x90, 0)] {
                set(&mut y, r + o + 1, v);
            }
        }
        for (r, v) in [(0xB1, 5 << 3 | a as u8), (0xB5, 0xC0), (0xA5, 4 << 3 | 2), (0xA1, 0xA5), (0x28, 0xF1)] {
            set(&mut y, r, v);
        }
        (0..1500).for_each(|_| set(&mut y, 0, 0));
        set(&mut y, 0x28, 1);
        (0..500).for_each(|_| set(&mut y, 0, 0));
        assert_eq!(sum, want, "algorithm {a}");
    }
}

/// A state saved in the middle of anything goes on just as it would have.
#[test]
fn saved_in_the_middle_of_a_note() {
    let mut y = Opn::default();
    set(&mut y, 0, 0x22, 8 | 5);
    for c in 0..6 {
        voice(&mut y, c, c + 2, if c & 1 != 0 { 8 | c } else { 0 });
        set(&mut y, c / 3, 0xB4 + c % 3, 0xC0 | 3 << 4 | 6);
        set(&mut y, c / 3, 0x60 + c % 3, 0x80 | 12);
    }
    for (r, v) in [(0xAC, 0x2A), (0xA8, 0x55), (0x24, 0xF0), (0x26, 0xF7), (0x27, 0x8F)] {
        set(&mut y, 0, r, v);
    }
    for c in [0, 1, 2, 4, 5, 6] {
        set(&mut y, 0, 0x28, 0xF0 | c);
    }
    // (With a frequency half written, a register chosen, and operator 1's key still on its way.)
    set(&mut y, 0, 0xA4, 0x1B);
    for n in 0..300 {
        play(&mut y, 7);
        y.write(0, 0x28);
        y.write(1, if n & 1 != 0 { 0xF0 } else { 0 });
        y.write(0, 0xA0);
        let mut s = State::saver();
        y.sync(&mut s);
        let saved = s.finish();
        let mut z = Opn::default();
        let mut s = State::loader(&saved);
        z.sync(&mut s);
        assert!(s.complete());
        let mut on = y.clone();
        on.write(1, 0x40);
        z.write(1, 0x40);
        for i in 0..200 {
            assert_eq!(play(&mut on, 1), play(&mut z, 1), "save {n}, sample {i}");
            assert_eq!((on.flags, on.count_a, on.count_b), (z.flags, z.count_a, z.count_b));
        }
    }
}

#[test]
fn both_timers() {
    let mut y = Opn::default();
    let set = |y: &mut Opn, r: u8, v: u8| { y.write(0, r); y.write(1, v); };
    // A counts up from 1020, so it's over every four samples; and B from 254, every two of its sixteens.
    for (r, v) in [(0x24, 1020u16 as u32 >> 2), (0x25, 0), (0x26, 254), (0x27, 0x0F)] {
        set(&mut y, r, v as u8);
    }
    let mut flags = vec![];
    for _ in 0..40 {
        y.sample();
        flags.push(y.flags);
    }
    assert_eq!(flags[..4], [0; 4]);
    assert_eq!(flags[4], 1);
    // (B's sixteens don't start when it does.)
    assert_eq!(flags.iter().position(|f| f & 2 != 0), Some(31));
    // A flag goes when it's told to, and comes back when the timer's over again.
    set(&mut y, 0x27, 0x3F);
    assert_eq!(y.flags, 0);
    play(&mut y, 4);
    assert_eq!(y.flags, 1);
    play(&mut y, 32);
    assert_eq!(y.flags, 3);
    // With their flags off they still go, but say nothing.
    set(&mut y, 0x27, 0x33);
    play(&mut y, 64);
    assert_eq!(y.flags, 0);
    // Stopped, they stay where they are.
    set(&mut y, 0x27, 0);
    play(&mut y, 1);
    let at = (y.count_a, y.count_b);
    play(&mut y, 100);
    assert_eq!((y.count_a, y.count_b, y.flags), (at.0, at.1, 0));
}

#[test]
fn missing_channels_are_silent() {
    let mut y = Opn::default();
    y.has = 0b110110;
    let mut all = Opn::default();
    for y in [&mut y, &mut all] {
        for c in 0..6 {
            voice(y, c, 7, 0);
        }
        for c in [0, 1, 2, 4, 5, 6] {
            set(y, 0, 0x28, 0xF0 | c);
        }
    }
    let mut heard = [false; 6];
    for _ in 0..2000 {
        y.sample();
        all.sample();
        for (n, c) in y.channels.iter().enumerate() {
            // The ones that are there sound as they would with the others.
            assert_eq!(c.out, if n == 0 || n == 3 { 0 } else { all.channels[n].out });
            heard[n] |= c.out != 0;
        }
    }
    assert_eq!(heard, [false, true, true, false, true, true]);
}
