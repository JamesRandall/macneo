//! The hardware, checked with small programs made here against what the NeoGeo Development Wiki,
//! the YM2610's manual and SNK's own say it does.

use neo_core::board::{HZ, LINE, WATCHDOG};
use neo_core::cart::Cart;
use neo_core::console::{buttons, Console, Region, Stop};
use neo_core::expr::Nothing;
use neo_core::lspc::{self, tables};
use neo_core::sound::Sound;
use neo_core::{asm, system};
use std::sync::Arc;

/// What the small programs start with: names, and macros to write to video memory and the palettes.
/// The first 16 sprite tiles are all of colours 0 to 15; and the 16th has a dot in its corner, and a line down its left.
const SETUP: &str = "
VADDR equ $3C0000
VDATA equ $3C0002
VSTEP equ $3C0004
LSPC equ $3C0006
THIGH equ $3C0008
TLOW equ $3C000A
ACK equ $3C000C
DOG equ $300001
OUT equ $100000
to macro
 move.w #\\1,VADDR
 move.w #\\2,VDATA
 endm
colour macro
 move.w #\\2,$400000+(\\1)*2
 endm
; Which, across, down, tiles tall, tile, palette, and how it's shrunk
sprite1 macro
 to $8000+\\1,\\7
 to $8200+\\1,((496-(\\3))&$1FF)*128+\\4
 to $8400+\\1,(\\2)<<7
q set 0
 rept \\4
 to (\\1)*64+q,\\5
 to (\\1)*64+q+1,(\\6)<<8
q set q+2
 endr
 endm
 section tiles
n set 0
 rept 16
 paint 16,16,n
n set n+1
 endr
 paint 16,16,pick((y=0)*(x=0),2,pick(x=0,1,0))
 section fix
 paint 8,8,0
 paint 8,8,1
 paint 8,8,x/4+1
 ds.b 253*32
 section code
start: move.w #$2700,sr
 colour 4095,$000F
 colour 17,$4F00
 colour 18,$20F0
 colour 1,$7FFF
 colour 2,$4F00
 jsr $C004C8
 lea $100000,a6
";
fn cart(source: &str) -> Cart {
    let p = asm::assemble(&format!("{SETUP}{source}\n section code\ndone: move.b d0,DOG\n bra done\n"), None, &Nothing).unwrap();
    Cart::new(&p.rom().unwrap().1).unwrap()
}
fn machine(source: &str, arcade: bool) -> Console {
    Console::new(Arc::new(cart(source)), Arc::new(system::built_in(arcade, 1)), 0).unwrap()
}
fn small(source: &str) -> Console {
    machine(source, false)
}
fn go(c: &mut Console, frames: u32) {
    (0..frames).for_each(|_| while c.run(u64::MAX) != Stop::Frame {});
    c.settle();
}
fn show(source: &str) -> Console {
    let mut c = small(source);
    go(&mut c, 16);
    c
}
fn dot(c: &Console, x: usize, y: usize) -> u32 {
    c.board.lspc.frame.pixels[y * lspc::WIDTH + x]
}
fn row(c: &Console, y: usize, what: u32) -> Vec<usize> {
    (0..320).filter(|x| dot(c, *x, y) == what).collect()
}
/// (As they're shown: without the dark bit, even what's off is a little on.)
const RED: u32 = 0xFF04_04FF;
const GREEN: u32 = 0xFF04_FF04;
const BLUE: u32 = 0xFFF7_0404;
const WHITE: u32 = 0xFFFF_FFFF;

#[test]
fn sprites_go_where_they_should() {
    let c = show(" sprite1 1,100,50,1,1,1,$0FFF\n sprite1 2,108,58,1,2,1,$0FFF");
    // The later ones are in front, and the backdrop's the last colour.
    assert_eq!([dot(&c, 99, 50), dot(&c, 100, 49), dot(&c, 100, 50), dot(&c, 115, 57), dot(&c, 108, 58), dot(&c, 123, 73), dot(&c, 124, 73), dot(&c, 123, 74)], [BLUE, BLUE, RED, RED, GREEN, GREEN, BLUE, BLUE]);
    // Off the left and the top, by going round.
    let c = show(" sprite1 1,504,-8,1,1,1,$0FFF");
    assert_eq!([dot(&c, 0, 0), dot(&c, 7, 7), dot(&c, 8, 7), dot(&c, 7, 8)], [RED, RED, BLUE, BLUE]);
    // Flipped each way.
    for (flip, x, y) in [(0, 0, 0), (1, 15, 0), (2, 0, 15), (3, 15, 15)] {
        let c = show(&format!(" sprite1 1,40,40,1,16,1,$0FFF\n to 65,$100|{flip}"));
        assert_eq!((dot(&c, 40 + x, 40 + y), dot(&c, 40 + x, 47)), (GREEN, RED), "{flip}");
    }
}

#[test]
fn stuck_together() {
    // Three, of which the second and third say only that they're stuck. They're as far along as those before are wide.
    let c = show("
 sprite1 5,20,30,2,1,1,$07FF
 to $8006,$03FF
 to $8206,$40
 to $8406,$7F80
 to $8007,$0FFF
 to $8207,$40
 to 6*64,2
 to 6*64+1,$100
 to 7*64,1
 to 7*64+1,$100");
    assert_eq!((row(&c, 30, RED), row(&c, 30, GREEN)), ((20..28).chain(32..48).collect(), (28..32).collect()));
    // Each has its own tiles, below as well.
    assert_eq!(row(&c, 46, RED), (20..28).collect::<Vec<_>>());
}

#[test]
fn shrinking_across_and_down() {
    // Which of the sixteen dots are left, as the wiki gives them.
    let want = [0x0100, 0x0110, 0x1110, 0x1114, 0x5114, 0x5154, 0x5554, 0x5555, 0x5755, 0x575D, 0xD75D, 0xD7DD, 0xF7DD, 0xF7DF, 0xFFDF, 0xFFFF];
    assert_eq!(tables().across, want);
    // However tall it's made, that many lines show of the first 256, each further on than the last.
    for n in 0..256 {
        let t = &tables().down[n];
        assert!(t[..=n].windows(2).all(|w| w[0] < w[1]) && t[n + 1..].iter().all(|l| *l == 0xFF));
    }
    let c = show(" sprite1 1,0,0,16,1,1,$0F7F\n to $8201,496*128+8\n sprite1 2,32,0,16,1,1,$0F3F\n to $8202,496*128+4\n sprite1 3,64,0,16,1,1,$0F1F\n to $8203,496*128+33\n sprite1 4,96,0,16,1,1,$0F1F\n to 4*64+30,2");
    let tall = |x: usize| (0..224).filter(|y| dot(&c, x, *y) == RED).count();
    // (33 goes on for ever: down and up again, with the second half's tiles, which aren't red, every other time. And past where one's been shrunk to, there's more and more of its last line.)
    assert_eq!((dot(&c, 96, 29), dot(&c, 96, 32), dot(&c, 96, 200)), (RED, GREEN, GREEN));
    assert_eq!((tall(0), tall(32), tall(64)), (128, 64, 128));
}

#[test]
fn ninety_six_to_a_line() {
    let c = show("
 moveq #1,d0
each: move.w d0,d1
 add.w #$8000,d1
 move.w d1,VADDR
 move.w #$0FFF,VDATA
 add.w #$200,d1
 move.w d1,VADDR
 move.w #(496-100)*128+1,VDATA
 add.w #$200,d1
 move.w d1,VADDR
 move.w d0,d2
 mulu #3*128,d2
 move.w d2,VDATA
 move.w d0,d1
 lsl.w #6,d1
 move.w d1,VADDR
 move.w #1,VSTEP
 move.w #1,VDATA
 move.w #$100,VDATA
 addq.w #1,d0
 cmp.w #101,d0
 bne each");
    assert_eq!(row(&c, 100, RED).last(), Some(&(96 * 3 + 15)));
    assert!(c.board.lspc.crowded_before);
}

#[test]
fn the_fix_layer() {
    let c = show(" sprite1 1,0,0,1,1,1,$0FFF\n to $7002,1\n to $7000+32*39+29,$1002\n to $7001,1");
    // It's in front of everything. The first two rows are above the picture.
    assert_eq!([dot(&c, 0, 0), dot(&c, 7, 7), dot(&c, 8, 0)], [WHITE, WHITE, RED]);
    assert_eq!([dot(&c, 312, 216), dot(&c, 315, 223), dot(&c, 316, 223), dot(&c, 312, 215)], [RED, RED, GREEN, BLUE]);
}

#[test]
fn moving_by_themselves() {
    // Of eight and of four tiles; and stopped.
    let c = &mut show(" sprite1 1,0,0,1,8,1,$0FFF\n to 65,$108\n sprite1 2,32,0,1,4,1,$0FFF\n to 129,$104\n move.w #$0300,LSPC");
    // (It finishes counting down from what the system had it do first.)
    go(c, 70);
    let mut seen = vec![];
    for _ in 0..40 {
        go(c, 1);
        seen.push((c.board.lspc.tile(1, 0).0, c.board.lspc.tile(2, 0).0));
    }
    // Every four frames, round and round.
    let turns: Vec<usize> = (1..40).filter(|i| seen[*i] != seen[i - 1]).collect();
    assert!(turns.windows(2).all(|w| w[1] - w[0] == 4) && turns.len() >= 9, "{seen:?}");
    assert!(seen.iter().all(|s| (8..16).contains(&s.0) && (4..8).contains(&s.1) && s.0 & 3 == s.1 & 3));
    let c = show(" sprite1 1,0,0,1,8,1,$0FFF\n to 65,$108\n move.w #$0008,LSPC");
    assert_eq!(c.board.lspc.tile(1, 0).0, 8);
}

#[test]
fn getting_at_video_memory() {
    // The step's signed and stays within its half; reading gives what's at the address, and doesn't move it.
    let c = show("
 move.w #$7FFE,VADDR
 move.w #3,VSTEP
 move.w #$1111,VDATA
 move.w #$2222,VDATA
 move.w VADDR,(a6)+
 move.w #1,VADDR
 move.w VDATA,(a6)+
 move.w VDATA,(a6)+
 move.w VSTEP,(a6)+
 move.w #$8010,VADDR
 move.w #-1,VSTEP
 move.w #$3333,VDATA
 move.w #$4444,VDATA
 move.b #$55,VDATA");
    let v = &c.board.lspc.vram;
    assert_eq!((v[0x7FFE], v[1], v[0x8010], v[0x800F], v[0x800E]), (0x1111, 0x2222, 0x3333, 0x4444, 0x5555));
    assert_eq!((c.board.peek16(0x10_0002), c.board.peek16(0x10_0004), c.board.peek16(0x10_0006)), (0x2222, 0x2222, 3));
}

#[test]
fn colours_and_their_banks() {
    let c = show(" sprite1 1,0,0,1,1,1,$0FFF\n colour 17,$0F00\n move.b d0,$3A000F\n colour 17,$20F0\n move.b d0,$3A001F\n move.w $400022,(a6)+\n move.b d0,$3A000F\n move.w $402022,(a6)+\n move.b #$12,$400101\n move.w $400100,(a6)+");
    assert_eq!((c.board.peek16(0x10_0000), c.board.peek16(0x10_0002), c.board.peek16(0x10_0004)), (0x0F00, 0x20F0, 0x1212));
    assert_eq!(dot(&c, 0, 0), GREEN);
    // The dark bit takes a little off, and shadow a lot; and it can be in the middle of the picture.
    let c = show(" sprite1 1,0,0,16,1,1,$0FFF\n colour 17,$CF00\nwait: move.b d0,DOG\n move.w LSPC,d0\n lsr.w #7,d0\n cmp.w #$110+100,d0\n bne wait\n move.b d0,$3A0011\nwait2: move.w LSPC,d0\n lsr.w #7,d0\n cmp.w #$110+200,d0\n bne wait2\n move.b d0,$3A0001\n bra wait");
    let light = |y: usize| dot(&c, 0, y) & 0xFF;
    assert!((248..255).contains(&light(50)), "{}", light(50));
    assert!((120..150).contains(&light(150)) && light(210) == light(50), "{}", light(150));
    // Which was done part of the way through a line, and shows from there.
    assert!([100, 101].iter().any(|y| dot(&c, 0, *y) != dot(&c, 319, *y) || dot(&c, 319, y - 1) != dot(&c, 0, *y)));
}

/// A program with its own interrupts: `blank` and `timer`, written here.
fn interrupts(setup: &str, handlers: &str, frames: u32) -> Console {
    let mut c = small(&format!("{setup}\n move.w #$2000,sr\n bra done\n{handlers}"));
    go(&mut c, frames);
    c
}

#[test]
fn the_frames_interrupt() {
    let c = interrupts("", "vblank: move.w LSPC,OUT\n addq.w #1,OUT+2\n move.b d0,DOG\n move.w #4,ACK\n rte", 20);
    // It's at line 224 of the picture, which is 496 of the chip's. (They don't say 512: it's 248 again.)
    assert_eq!(c.board.peek16(0x10_0000) >> 7, 496);
    assert!((10..20).contains(&c.board.peek16(0x10_0002)));
    // One that isn't acknowledged comes straight back.
    let c = interrupts("", "vblank: addq.w #1,OUT+2\n move.b d0,DOG\n rte", 20);
    assert!(c.board.peek16(0x10_0002) > 1000);
}

#[test]
fn the_timers_interrupt() {
    // Reloaded each frame, and each time it's done: every 16 lines from the 224th.
    let c = interrupts("
 move.w #0,THIGH
 move.w #384*16-1,TLOW
 lea OUT,a5
 move.w #$00D0,LSPC", "vblank: move.w #4,ACK\n move.b d0,DOG\n lea OUT,a5\n rte\ntimer: move.w LSPC,(a5)+\n move.w #2,ACK\n rte", 20);
    let lines: Vec<u16> = (0..15).map(|i| c.board.peek16(0x10_0000 + i * 2) >> 7).collect();
    let count = |l: u16| if l >= 0x1F0 { l - 0x1F0 } else { l - 0xF8 + 16 };
    assert_eq!(lines.iter().map(|l| count(*l)).collect::<Vec<_>>(), (1..=15).map(|i| i * 16).collect::<Vec<_>>(), "{lines:x?}");
    // Only once, from when its low half's written.
    let c = interrupts("
 move.w #$0030,LSPC
 move.w #0,THIGH
 move.w #999,TLOW
 move.w LSPC,OUT", "vblank: move.w #4,ACK\n move.b d0,DOG\n rte\ntimer: addq.w #1,OUT+4\n move.w #2,ACK\n rte", 20);
    assert_eq!(c.board.peek16(0x10_0004), 1);
    // Its interrupt can be off.
    let c = interrupts(" move.w #0,THIGH\n move.w #999,TLOW\n move.w #$00C0,LSPC", "vblank: move.w #4,ACK\n move.b d0,DOG\n rte\ntimer: addq.w #1,OUT+4\n move.w #2,ACK\n rte", 20);
    assert_eq!(c.board.peek16(0x10_0004), 0);
}

#[test]
fn the_watchdog() {
    // It's started again, not having been heard from for as long as it says; and forgets nothing doing that but what the system clears.
    let mut c = small(" move.b d0,DOG\nstuck: bra stuck");
    let mut last = 0;
    while c.barked == 0 {
        last = c.board.kicked;
        c.step();
        assert!(c.board.now < HZ, "it never does");
    }
    assert!((WATCHDOG..WATCHDOG + 200).contains(&(c.board.now - last)));
    go(&mut c, 30);
    assert!(c.barked > 1);
    // (It's 8 frames, and a bit.)
    assert_eq!(WATCHDOG / (LINE * lspc::LINES as u64), 7 + (WATCHDOG % (LINE * 264) == 0) as u64);
}

#[test]
fn whose_vectors() {
    let c = show(" move.l 4,(a6)+\n move.b d0,$3A0003\n move.l 4,(a6)+\n move.l $100,(a6)+\n move.b d0,$3A0013\n move.l $68,(a6)+");
    let rom = |a: usize| u32::from_be_bytes(c.board.cart.rom[a..a + 4].try_into().unwrap());
    assert_eq!([0, 4, 8, 12].map(|a| c.board.peek32(0x10_0000 + a)), [rom(4), 0xC0_0402, rom(0x100), rom(0x68)]);
}

#[test]
fn banks_of_program() {
    // Four megabytes, each with its number at its start.
    let small = cart(" move.b d0,DOG\n move.b #2,$2FFFF0\n move.l $200004,(a6)+\n move.b #0,$2FFFF0\n move.l $200004,(a6)+").rom.clone();
    let mut r = vec![0u8; 4 << 20];
    r[..small.len()].copy_from_slice(&small);
    (1..4).for_each(|b| r[(b << 20) + 4..(b << 20) + 8].copy_from_slice(&(b as u32).to_be_bytes()));
    let neo = neo_core::cart::neo_file([&r, &[], &[], &[], &[], &[]], "Banks", "", 0, 0);
    let mut c = Console::new(Arc::new(Cart::new(&neo).unwrap()), Arc::new(system::built_in(false, 1)), 0).unwrap();
    go(&mut c, 16);
    assert_eq!((c.board.peek32(0x10_0000), c.board.peek32(0x10_0004)), (3, 1));
}

#[test]
fn what_is_held() {
    let read = " move.b $300000,(a6)+\n move.b $340000,(a6)+\n move.b $380000,(a6)+\n move.b $320001,(a6)+";
    let mut out = vec![];
    for arcade in [false, true] {
        let mut c = machine(read, arcade);
        c.board.ports[0].buttons = buttons(&["left", "b", "start"]).unwrap();
        c.board.ports[1].buttons = buttons(&["up", "d", "select", "coin"]).unwrap();
        go(&mut c, 16);
        out.push([0, 1, 2, 3].map(|i| c.board.peek8(0x10_0000 + i)));
    }
    // Low for held. The card's in; there are coins only in an arcade, and which it is is the top bit.
    assert_eq!(out[0], [0b1101_1011, 0b0111_1110, 0b0000_0110, 0xFF]);
    assert_eq!((out[1][2], out[1][3] & 0x3F), (0b1000_0110, 0b11_1101));
}

#[test]
fn what_has_a_battery() {
    let write = " move.b d0,DOG\n move.w #$1234,$D00100\n move.b d0,$3A001D\n move.w #$5678,$D00102\n move.b d0,$3A000D\n move.w #$9ABC,$D00104\n move.w #$42,$800800\n move.b d0,$3A0005\n move.b d0,$3A0017\n move.w #$43,$800802\n move.w $800802,(a6)+";
    let mut c = machine(write, true);
    go(&mut c, 16);
    // Only while it isn't locked; and a card's only half there.
    assert_eq!([0x100, 0x102, 0x104].map(|a| c.board.peek16(0xD0_0000 + a)), [0, 0x5678, 0]);
    assert_eq!((c.board.save[0x1_0400], c.board.save[0x1_0401], c.board.peek16(0x10_0000)), (0, 0x43, 0xFF43));
    // At home there's only the card.
    let mut c = small(write);
    go(&mut c, 16);
    assert_eq!((c.board.peek16(0xD0_0102), c.board.save[0x102], c.board.save[0x1_0401]), (0, 0, 0x43));
}

// MARK: The other processor

#[test]
fn passing_things_to_the_z80() {
    // A driver that answers every command with one more than it, by way of its NMI, and leaves which of
    // four banks it found in each of its windows.
    let source = "
 move.b d0,DOG
 move.b #$20,$320000
 move.w #2000,d0
w1: dbf d0,w1
 move.b $320000,(a6)+
 move.b #$33,$320000
 move.w #2000,d0
w2: dbf d0,w2
 move.b $320000,(a6)+
 bra done
 section sound
 z80
 di
 ld sp,$FFFC
 xor a
 out (8),a
 ld bc,$0208
 in a,(c)
 ld bc,$0509
 in a,(c)
 ld bc,$060A
 in a,(c)
 ld bc,$030B
 in a,(c)
 ld a,($F000)
 ld ($F800),a
 ld a,($E000)
 ld ($F801),a
 ld a,($C000)
 ld ($F802),a
 ld a,($8000)
 ld ($F803),a
here: jr here
 org $66
 push af
 in a,(0)
 inc a
 out ($0C),a
 pop af
 retn
 org $1000
 db $11
 org $5000
 db $22
 org $7FFF
 db 0
 endz80
 even
 ds.b $4000
 dc.b $44
 ds.b $3FFF
 dc.b $33
 ds.b $3FFF";
    let mut c = small(source);
    go(&mut c, 16);
    let z = |i: usize| c.board.zram[i];
    assert_eq!([z(0), z(1), z(2), z(3)], [0x11, 0x22, 0x44, 0x44]);
    assert_eq!((c.board.peek8(0x10_0000), c.board.peek8(0x10_0001)), (0x21, 0x34));
}

#[test]
fn the_sound_chips_timer_and_the_z80() {
    // Timer A, of 1024 - 960 = 64 samples: 8 MHz / 144 / 64 is 868 a second.
    let mut c = small("
 section sound
 z80
 jp go
 org $38
 push af
 ld a,($F800)
 inc a
 ld ($F800),a
 jr nz,x
 ld a,($F801)
 inc a
 ld ($F801),a
x: ld a,$27
 out (4),a
 ld a,$15
 out (5),a
 pop af
 ei
 ret
go: di
 im 1
 ld sp,$FFFC
 ld a,$24
 out (4),a
 ld a,960/4
 out (5),a
 ld a,$25
 out (4),a
 xor a
 out (5),a
 ld a,$27
 out (4),a
 ld a,$15
 out (5),a
 ei
here: jr here
 endz80");
    go(&mut c, 60);
    let n = |c: &Console| c.board.zram[0] as u32 | (c.board.zram[1] as u32) << 8;
    let from = (n(&c), c.board.now);
    go(&mut c, 120);
    let rate = (n(&c) - from.0) as f64 / ((c.board.now - from.1) as f64 / HZ as f64);
    assert!((rate - 868.06).abs() < 2.0, "{rate}");
}

// MARK: Sound

fn chip(a: Vec<u8>, b: Vec<u8>) -> Sound {
    Sound::new(Arc::new(a), Arc::new(b))
}
/// Registers written: which half, which, and what.
fn set(s: &mut Sound, now: &mut u64, l: &[(u8, u8, u8)]) {
    for (half, r, v) in l {
        s.write(*now, half * 2, *r);
        *now += 2000;
        s.write(*now, half * 2 + 1, *v);
        *now += 2000;
    }
}
fn play(s: &mut Sound, now: &mut u64, seconds: f64) -> Vec<(i16, i16)> {
    s.output.clear();
    *now += (seconds * HZ as f64) as u64;
    s.run(*now);
    s.output.chunks(2).map(|c| (c[0], c[1])).collect()
}
/// How often it goes up through the middle.
fn pitch(o: &[i16]) -> f64 {
    // (Well up through it, having been well down; once it's settled.)
    let o = &o[o.len() / 4..];
    let (low, high) = (*o.iter().min().unwrap() as i32, *o.iter().max().unwrap() as i32);
    let (mut up, mut n) = (true, 0);
    for v in o {
        let v = *v as i32;
        if up && v < low + (high - low) / 4 {
            up = false;
        } else if !up && v > high - (high - low) / 4 {
            (up, n) = (true, n + 1);
        }
    }
    n as f64 / (o.len() as f64 / 48_000.0)
}
fn loud(o: &[i16]) -> i32 {
    let (a, b) = (o.iter().min().unwrap(), o.iter().max().unwrap());
    *b as i32 - *a as i32
}

#[test]
fn ssg_tones() {
    let (mut s, mut now) = (chip(vec![], vec![]), 0);
    // A period of 250: 8 MHz / 2 / 16 / 250 is 1000 Hz.
    set(&mut s, &mut now, &[(0, 0, 250), (0, 1, 0), (0, 7, 0b111_110), (0, 8, 15)]);
    let o: Vec<i16> = play(&mut s, &mut now, 1.0).iter().map(|v| v.0).collect();
    assert!((pitch(&o) - 1000.0).abs() < 3.0, "{}", pitch(&o));
    // Every two steps of the volume are half as much power... each is 1.5 dB less or so than the one before twice over.
    set(&mut s, &mut now, &[(0, 8, 13)]);
    let less: Vec<i16> = play(&mut s, &mut now, 0.5).iter().skip(1000).map(|v| v.0).collect();
    let ratio = loud(&less) as f64 / loud(&o[1000..]) as f64;
    assert!((0.45..0.56).contains(&ratio), "{ratio}");
    // An envelope that goes up and down for ever: its period, 256 * 32 steps' worth.
    set(&mut s, &mut now, &[(0, 7, 0b111_111), (0, 8, 16), (0, 11, 100), (0, 12, 0), (0, 13, 14)]);
    let o: Vec<i16> = play(&mut s, &mut now, 1.0).iter().map(|v| v.0).collect();
    let want = 4_000_000.0 / 256.0 / 100.0 / 2.0;
    assert!((pitch(&o) - want).abs() < 2.0, "{} and {want}", pitch(&o));
    // Silenced, there's nothing.
    s.muted = 0x3FFF;
    play(&mut s, &mut now, 0.6);
    assert!(loud(&play(&mut s, &mut now, 0.1).iter().map(|v| v.0).collect::<Vec<_>>()) < 4);
}

#[test]
fn fm_notes() {
    let (mut s, mut now) = (chip(vec![], vec![]), 0);
    // One plain sine on the first of the four, all the way up: F number 1083 in block 4 is 440 Hz, going by the manual's sum.
    let hz = 440.0f64;
    let f = (hz * 144.0 * (1u64 << 20) as f64 / 8e6 / 8.0).round() as u16;
    let mut l = vec![(0, 0xB1, 7), (0, 0xB5, 0xC0)];
    for op in [0u8, 4, 8, 12] {
        l.extend([(0, 0x31 + op, 1), (0, 0x41 + op, if op == 12 { 0 } else { 127 }), (0, 0x51 + op, 31), (0, 0x61 + op, 0), (0, 0x71 + op, 0), (0, 0x81 + op, 0x0F), (0, 0x91 + op, 0)]);
    }
    l.extend([(0, 0xA5, 4 << 3 | (f >> 8) as u8), (0, 0xA1, f as u8), (0, 0x28, 0xF1)]);
    set(&mut s, &mut now, &l);
    let o = play(&mut s, &mut now, 1.0);
    let left: Vec<i16> = o.iter().map(|v| v.0).collect();
    assert!((pitch(&left) - hz).abs() < 1.5 && loud(&left) > 4000, "{} {}", pitch(&left), loud(&left));
    // Only to one side; and it's gone once it's let go.
    set(&mut s, &mut now, &[(0, 0xB5, 0x40)]);
    play(&mut s, &mut now, 0.6);
    let o = play(&mut s, &mut now, 0.3);
    assert!(loud(&o[2000..].iter().map(|v| v.0).collect::<Vec<_>>()) < 10 && loud(&o[2000..].iter().map(|v| v.1).collect::<Vec<_>>()) > 4000);
    set(&mut s, &mut now, &[(0, 0x28, 0x01)]);
    play(&mut s, &mut now, 0.2);
    assert!(loud(&play(&mut s, &mut now, 0.1).iter().map(|v| v.1).collect::<Vec<_>>()) < 10);
    // The two this chip hasn't got of the six it's descended from do nothing.
    assert_eq!(neo_core::sound::CHANNELS, [1, 2, 4, 5]);
}

#[test]
fn both_sorts_of_samples() {
    let wave = |rate: f64, hz: f64, seconds: f64| -> Vec<i16> { (0..(rate * seconds) as usize).map(|i| ((i as f64 * hz / rate * std::f64::consts::TAU).sin() * 20_000.0) as i16).collect() };
    let mut a = vec![0; 256];
    a.extend(neo_core::adpcm::encode_a(&wave(18_518.5, 500.0, 0.5)));
    a.resize(a.len().next_multiple_of(256), 0);
    let mut b = vec![0; 512];
    b.extend(neo_core::adpcm::encode_b(&wave(27_777.8, 500.0, 0.49767)));
    b.resize(b.len().next_multiple_of(256), 0);
    let (ea, eb) = (a.len() / 256 - 1, b.len() / 256 - 1);
    let (mut s, mut now) = (chip(a, b), 0);
    // The third of the six: where it starts and ends, how loud, and off it goes.
    set(&mut s, &mut now, &[(1, 1, 63), (1, 0x0A, 0xDF), (1, 0x12, 1), (1, 0x1A, 0), (1, 0x22, ea as u8), (1, 0x2A, (ea >> 8) as u8), (1, 0, 4)]);
    let o: Vec<i16> = play(&mut s, &mut now, 0.4).iter().map(|v| v.0).collect();
    assert!((pitch(&o[4800..]) - 500.0).abs() < 8.0 && loud(&o) > 4000, "{} {}", pitch(&o[4800..]), loud(&o));
    assert_eq!(s.peek(now, 2) & 4, 0);
    // It stops at its end, and that shows; until it's told that's been seen.
    play(&mut s, &mut now, 0.3);
    assert!(loud(&play(&mut s, &mut now, 0.05).iter().map(|v| v.0).collect::<Vec<_>>()) < 20 && s.peek(now, 2) & 4 != 0);
    set(&mut s, &mut now, &[(0, 0x1C, 4), (0, 0x1C, 0)]);
    assert_eq!(s.peek(now, 2) & 4, 0);
    // The other sort plays at any speed: at $8000 it's 27.8 kHz, and at $4000 half that; and it can go round again.
    let b = |rate: u16| vec![(0, 0x10, 1), (0, 0x10, 0), (0, 0x11, 0xC0), (0, 0x12, 2), (0, 0x13, 0), (0, 0x14, eb as u8), (0, 0x15, (eb >> 8) as u8), (0, 0x19, rate as u8), (0, 0x1A, (rate >> 8) as u8), (0, 0x1B, 255), (0, 0x10, 0x90)];
    for (rate, hz) in [(0x8000, 500.0), (0x4000, 250.0)] {
        set(&mut s, &mut now, &b(rate));
        let o: Vec<i16> = play(&mut s, &mut now, 1.4).iter().map(|v| v.0).collect();
        assert!((pitch(&o[4800..]) - hz).abs() < 4.0 && loud(&o[o.len() - 4800..]) > 4000, "{rate:x}: {} {}", pitch(&o[4800..]), loud(&o));
    }
}

#[test]
fn where_it_was_sold() {
    for (i, r) in [Region::Japan, Region::America, Region::Europe].into_iter().enumerate() {
        assert_eq!(r as usize, i);
        let mut c = Console::new(Arc::new(cart(" move.b $10FD82,(a6)+\n move.b $10FD83,(a6)+")), Arc::new(system::built_in(true, i as u8)), 0).unwrap();
        go(&mut c, 16);
        assert_eq!((c.board.peek8(0x10_0000), c.board.peek8(0x10_0001) as usize), (0x80, i));
    }
}
