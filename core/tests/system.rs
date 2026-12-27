//! MacNeo's own system ROM: what it does for games, as SNK's is documented to; and cartridges.

use neo_core::card::{BACKUP, CARD};
use neo_core::cart::Cart;
use neo_core::console::{buttons, Console, Stop};
use neo_core::expr::Nothing;
use neo_core::{asm, system};
use std::sync::Arc;

/// A game with all of a header: settings, something to save, and everything it's called with written down at $100000 on.
/// `USER`'s requests are kept from $100100, and each goes on to `body`.
fn game(eyecatcher: u8, body: &str) -> Vec<u8> {
    let p = asm::assemble(&format!("
DOG equ $300001
 title 'Test Game','Nobody',2026
 org 0
 dc.l $10F300,$C00402,$C00408,$C0040E,$C00414
 dcb.l 20,$C00426
 dc.l blank,timer,0
 org $100
 dc.b 'NEO-GEO',0
 dc.w $1234
 dc.l 0,Saved
 dc.w 32
 dc.b {eyecatcher},0
 dc.l Dips,Dips,Dips
 jmp user
 jmp playerstart
 jmp demoend
 jmp coin
 org $200
Dips: dc.b 'TEST GAME       '
 dc.w $0130,$FFFF
 dc.b 5,$FF,$12,$03,0,0,0,0,0,0,0,0
 dc.b 'TIME        ','LIVES       ','LEVEL       ','EASY        ','HARD        ','SOUND       ','OFF         ','ON          ','LOUD        '
 even
blank: btst #7,$10FD80
 bne mine
 jmp $C00438
mine: movem.l d0-d7/a0-a6,-(sp)
 jsr $C0044A
 jsr $C004CE
 addq.l #1,$100000
 move.w #4,$3C000C
 movem.l (sp)+,d0-d7/a0-a6
 rte
timer: move.w #2,$3C000C
 rte
user: move.b d0,DOG
 moveq #0,d0
 move.b $1000F0,d0
 addq.b #1,$1000F0
 lea $100100,a0
 move.b $10FDAE,(a0,d0.w)
 cmpi.b #2,$10FDAE
 bcc play
 jmp $C00444
playerstart: addq.b #1,$1000F1
 move.b $10FDB4,$1000F4
 move.b #2,$10FDAF
 btst #0,$10FDB4
 beq ps1
 move.b #1,$10FDB6
ps1: btst #1,$10FDB4
 beq ps2
 move.b #1,$10FDB7
ps2: rts
demoend: addq.b #1,$1000F2
 rts
coin: addq.b #1,$1000F3
 rts
play:
{body}
done: move.b d0,DOG
 bra done
 section ram,bss
 org $100200
Saved: ds.b 32
"), None, &Nothing).unwrap();
    p.rom().unwrap().1
}
fn machine(eyecatcher: u8, arcade: bool, country: u8, body: &str) -> Console {
    Console::new(Arc::new(Cart::new(&game(eyecatcher, body)).unwrap()), Arc::new(system::built_in(arcade, country)), 1_000_000_000).unwrap()
}
fn go(c: &mut Console, frames: u32) {
    (0..frames).for_each(|_| while c.run(u64::MAX) != Stop::Frame {});
    c.settle();
}
fn press(c: &mut Console, port: usize, b: &str) {
    c.board.ports[port].buttons = buttons(&[b]).unwrap();
    go(c, 4);
    c.board.ports[port].buttons = 0;
    go(c, 4);
}
fn at(c: &Console, a: u32, n: u32) -> Vec<u8> {
    (0..n).map(|i| c.board.peek8(a + i)).collect()
}

#[test]
fn starting_at_home() {
    // It sets itself up, shows its own picture if it has one, and plays.
    let mut c = machine(2, false, 1, "");
    go(&mut c, 20);
    assert_eq!((c.board.peek8(0x10_00F0), at(&c, 0x10_0100, 2)), (2, vec![0, 2]));
    let mut c = machine(1, false, 0, "");
    go(&mut c, 20);
    assert_eq!((c.board.peek8(0x10_00F0), at(&c, 0x10_0100, 3)), (3, vec![0, 1, 2]));
    // What it's told of where it is; and its settings are as they come.
    assert_eq!((at(&c, 0x10_FD80, 4), at(&c, 0x10_FD84, 10)), (vec![0x80, 0, 0, 0], vec![1, 0x30, 0xFF, 0xFF, 5, 0xFF, 1, 0, 0, 0]));
    assert!(c.board.peek32(0x10_0000) > 5 && c.board.lspc.cart_fix && c.board.cart_vectors);
    // MacNeo's own picture comes first if there's to be one, and goes on for a couple of seconds.
    let mut c = machine(0, false, 1, "");
    go(&mut c, 100);
    assert_eq!(c.board.peek8(0x10_00F0), 0);
    let colours: std::collections::HashSet<u32> = c.board.lspc.frame.pixels.iter().copied().collect();
    assert!(colours.len() > 10, "{}", colours.len());
    go(&mut c, 80);
    assert_eq!(c.board.peek8(0x10_00F0), 2);
}

#[test]
fn starting_in_an_arcade() {
    // The first time a game's in, it sets itself up; after that it isn't asked to, and what it saved comes back.
    let mut c = machine(2, true, 1, " move.l #$CAFE1234,Saved");
    go(&mut c, 30);
    assert_eq!((c.board.peek8(0x10_00F0), at(&c, 0x10_0100, 2)), (2, vec![0, 2]));
    assert_eq!((at(&c, 0xD0_0010, 14), at(&c, 0xD0_0124, 2), at(&c, 0xD0_0220, 9)), (b"BACKUP RAM OK ".to_vec(), vec![0x12, 0x34], vec![1, 0x30, 0xFF, 0xFF, 5, 0xFF, 1, 0, 0]));
    assert_eq!(at(&c, 0xD0_02A0, 9), b"TEST GAME");
    // (Its owner's settings, while it's off.)
    c.board.save[0x220 + 4] = 3;
    c.power_cycle();
    go(&mut c, 30);
    assert_eq!((c.board.peek8(0x10_00F0), at(&c, 0x10_0100, 1), c.board.peek8(0x10_FD88)), (1, vec![2], 3));
}

#[test]
fn coins_and_credits() {
    let mut c = machine(2, true, 1, "");
    go(&mut c, 30);
    let credits = |c: &Console| (c.board.peek8(0xD0_0034), c.board.peek8(0xD0_0035));
    // Start does nothing without one.
    press(&mut c, 0, "start");
    assert_eq!(at(&c, 0x10_00F1, 3), [0, 0, 0]);
    press(&mut c, 0, "coin");
    // It makes its noise, stops showing off, and asks who's playing, with the time counting down.
    assert_eq!((credits(&c), at(&c, 0x10_00F1, 3), at(&c, 0x10_0102, 1), c.board.peek8(0x10_FDAF)), ((1, 0), vec![0, 1, 1], vec![3], 1));
    assert_eq!(c.board.peek8(0x10_FDDA), 0x30);
    go(&mut c, 70);
    assert_eq!(c.board.peek8(0x10_FDDA), 0x29);
    // Two can't on one player's credit. One can.
    press(&mut c, 1, "start");
    assert_eq!(c.board.peek8(0x10_00F1), 0);
    press(&mut c, 0, "start");
    assert_eq!((credits(&c), at(&c, 0x10_00F1, 1), at(&c, 0x10_00F4, 1), at(&c, 0x10_FDB6, 2)), ((0, 0), vec![1], vec![1], vec![1, 0]));
    // Another joins in, on their own money: in America that's kept apart.
    press(&mut c, 1, "coin");
    assert_eq!(credits(&c), (0, 1));
    assert_eq!(c.board.digits, [0, 1], "and so say the cabinet’s numbers");
    press(&mut c, 0, "start");
    assert_eq!((credits(&c), c.board.peek8(0x10_00F1)), ((0, 1), 1));
    press(&mut c, 1, "start");
    assert_eq!((credits(&c), at(&c, 0x10_00F1, 1), at(&c, 0x10_00F4, 1), at(&c, 0x10_FDB6, 2)), ((0, 0), vec![2], vec![2], vec![1, 1]));

    // Elsewhere it's shared; the service button's as good as a coin; and nine and one is ten.
    let mut c = machine(2, true, 2, "");
    go(&mut c, 30);
    (0..9).for_each(|_| press(&mut c, 0, "service"));
    press(&mut c, 1, "coin");
    assert_eq!(credits(&c).0, 0x11, "the second slot's worth two");
    press(&mut c, 1, "start");
    assert_eq!((credits(&c).0, at(&c, 0x10_00F4, 1)), (9, vec![3]));

    // Left alone, it starts by itself. Free, it never takes any.
    let mut c = machine(2, true, 1, "");
    go(&mut c, 30);
    press(&mut c, 0, "coin");
    go(&mut c, 60 * 31);
    assert_eq!((credits(&c).0, c.board.peek8(0x10_00F1)), (0, 1));
    let mut c = machine(2, true, 1, "");
    c.board.switches = 0x40;
    go(&mut c, 30);
    press(&mut c, 0, "start");
    assert_eq!((credits(&c).0, c.board.peek8(0x10_00F1)), (0, 1));
}

#[test]
fn sticks_and_buttons() {
    let mut c = machine(2, false, 1, "");
    go(&mut c, 30);
    c.board.ports[0].buttons = buttons(&["left", "a", "select"]).unwrap();
    c.board.ports[1].buttons = buttons(&["d", "start"]).unwrap();
    let mut pressed = 0;
    while c.board.peek8(0x10_FD97) == 0 {
        go(&mut c, 1);
        pressed += 1;
        assert!(pressed < 4);
    }
    // Sort, before, now, just pressed, repeating.
    assert_eq!((at(&c, 0x10_FD94, 5), at(&c, 0x10_FD9A, 5), at(&c, 0x10_FDAC, 2)), (vec![1, 0, 0x14, 0x14, 0x14], vec![1, 0, 0x80, 0x80, 0x80], vec![6, 6]));
    // Held, it repeats after 16 frames and then every 8.
    let mut when = vec![];
    for f in 1..50 {
        go(&mut c, 1);
        assert_eq!(c.board.peek8(0x10_FD97), 0);
        if c.board.peek8(0x10_FD98) != 0 {
            when.push(f);
        }
    }
    assert_eq!(when, [16, 24, 32, 40, 48]);
}

#[test]
fn messages() {
    // One of every sort of thing there can be in a list.
    let mut c = machine(2, false, 1, "
 move.b #1,$10FDC2
 movea.l $10FDBE,a0
 move.l #list,(a0)+
 move.l #0,(a0)+
 move.l #$00010000+$FF,(a0)+
 move.l #$00037305,(a0)+
 move.l #$00074142,(a0)+
 move.l #$43FF0000,(a0)+
 move.l a0,$10FDBE
 clr.b $10FDC2
 bra done
list: dc.w $0001,$12FF,$2002,3,$7022
 dc.w 7
 dc.b 'HELLO',$FF
 dc.w 5,1
 dc.w 4
 dc.l data
 dc.w 10
 dc.l sub
 dc.w 3,$7205
 dc.w $0308
 dc.b 'BIG',$FF
 dc.w 0
sub: dc.w 3,$7100,$0102
 dc.w $040C,$1234,$030D,$56FE
 dc.w $0301,2,4
 dc.l words
 dc.w 11
data: dc.b 'AB',$FF,0
words: dc.w $AAAA,$BBBB
");
    go(&mut c, 30);
    let v = |a: usize, step: usize, n: usize| (0..n).map(|i| c.board.lspc.vram[a + i * step]).collect::<Vec<_>>();
    assert_eq!(v(0x7022, 32, 5), [0x1248, 0x1245, 0x124C, 0x124C, 0x124F]);
    assert_eq!(v(0x7023, 32, 2), [0x1241, 0x1242], "where the last started, and one on");
    assert_eq!(v(0x7100, 1, 9), [0x1234, 0x1234, 0x1234, 0x1234, 0x56FE, 0x56FF, 0x5600, 0xAAAA, 0xBBBB]);
    assert_eq!((v(0x7205, 32, 3), v(0x7206, 32, 3)), (vec![0x342, 0x349, 0x347], vec![0x442, 0x449, 0x447]));
    assert_eq!(v(0x7305, 32, 3), [0x41, 0x42, 0x43]);
    assert_eq!(c.board.peek32(0x10_FDBE), 0x10_FF00);
}

#[test]
fn clearing() {
    let mut c = machine(2, false, 1, " jsr $C004C2\n jsr $C004C8");
    go(&mut c, 30);
    let v = &c.board.lspc.vram;
    assert_eq!((v[0x7000], v[0x701F], v[0x7020], v[0x74DF], v[0x74E0], v[0x74FF]), (0x20, 0x20, 0xFF, 0xFF, 0x20, 0x20));
    assert_eq!((v[0x8001], v[0x8201], v[0x8401], v[0x817C], v[0x837C]), (0xFFF, 0, 0xBE00, 0xFFF, 0));
}

#[test]
fn the_date() {
    // A thousand million seconds: a Sunday, the 9th of September 2001, at 01:46:40.
    let mut c = machine(2, true, 1, " jsr $C0045C");
    go(&mut c, 30);
    assert_eq!(at(&c, 0x10_FDD2, 6), [1, 9, 9, 0, 1, 0x46]);
    assert!((0x40..=0x41).contains(&c.board.peek8(0x10_FDD8)));
    // And set.
    let mut c = machine(2, true, 1, " move.l #$99123105,$10FDD2\n move.l #$23595500,$10FDD6\n jsr $C00462\n move.l #0,$10FDD2\n move.l #0,$10FDD6\n jsr $C0045C");
    go(&mut c, 30);
    assert_eq!(at(&c, 0x10_FDD2, 7), [0x99, 0x12, 0x31, 5, 0x23, 0x59, 0x55]);
}

#[test]
fn memory_cards() {
    let ask = |command: u8, sub: u16, from: &str, size: u16| format!(" move.b #{command},$10FDC4\n move.w #{sub},$10FDD0\n move.l #{from},$10FDC8\n move.w #{size},$10FDCC\n move.w #$1234,$10FDCE\n jsr $C00468\n move.b $10FDC6,(a5)+\n");
    let fill = " lea $100400,a0\n move.w #255,d0\nf1: move.b d0,(a0)+\n dbf d0,f1\n lea $100080,a5\n";
    let body = [
        fill.to_string(),
        ask(3, 0x0300, "$100400", 200),
        ask(3, 0x0500, "$100440", 64),
        ask(1, 0, "0", 0),
        " move.w $10FDD0,$1000A0\n".into(),
        ask(2, 0x0300, "$100600", 200),
        ask(4, 0x0300, "0", 0),
        ask(2, 0x0300, "$100800", 200),
        ask(3, 0x0700, "$100400", 1700),
        ask(3, 0x0700, "$100400", 1400),
        ask(5, 0, "$100900", 0),
        " move.w $10FDD0,$1000A2\n".into(),
        ask(6, 0, "$100400", 0),
        ask(7, 0, "$100980", 0),
    ].concat();
    let mut c = machine(2, false, 1, &body);
    go(&mut c, 40);
    // Save, save, look, load, delete, load what's gone, more than there's room for, all but, titles, a name, and it back.
    assert_eq!(at(&c, 0x10_0080, 11), [0, 0, 0, 0, 0, 0x82, 0x84, 0, 0, 0, 0]);
    assert_eq!((c.board.peek16(0x10_00A0), c.board.peek16(0x10_00A2)), (1 << 3 | 1 << 5, 7));
    assert_eq!(at(&c, 0x10_0600, 200), at(&c, 0x10_0400, 200));
    assert_eq!(at(&c, 0x10_0900, 20), at(&c, 0x10_0400, 20));
    assert_eq!(at(&c, 0x10_0980, 16), at(&c, 0x10_0400, 16));
    let card = c.board.save[BACKUP..].to_vec();
    assert_eq!((card.len(), card[0xC0..0x100] == card[0x100..0x140]), (CARD, true), "both its maps are the same");
    // One that's nothing on it isn't any use until it's formatted; and with that it is.
    let mut c = machine(2, false, 1, &[" lea $100080,a5\n".to_string(), ask(1, 0, "0", 0), ask(0, 0, "0", 0), ask(1, 0, "0", 0)].concat());
    c.board.save[BACKUP..].fill(0);
    go(&mut c, 40);
    assert_eq!(at(&c, 0x10_0080, 3), [0x81, 0, 0]);
    assert!(c.board.save[BACKUP..] == neo_core::card::blank(1), "just as a new one is");
}

#[test]
fn when_it_goes_wrong() {
    let mut c = machine(2, false, 1, " move.w 1,d0");
    go(&mut c, 30);
    let text: String = (14..34).map(|x| c.board.lspc.vram[0x7000 + (x - 4) * 32 + 14]).map(|w| (w as u8) as char).collect();
    assert!(text.starts_with("ADDRESS ERROR"), "{text}");
    // Nothing in, or nothing it knows.
    let mut c = Console::new(Arc::new(Cart::new(&{ let mut g = game(2, ""); g[4096 + 0x100] = b'X'; g }).unwrap()), Arc::new(system::built_in(false, 1)), 0);
    assert!(c.as_mut().err().unwrap().contains("encrypted"));
}

#[test]
fn states_know_which_system() {
    let mut home = machine(2, false, 1, "");
    go(&mut home, 40);
    let s = home.save_state();
    assert!(machine(2, true, 1, "").load_state(&s).unwrap_err().contains("BIOS"));
    machine(2, false, 1, "").load_state(&s).unwrap();
}

// MARK: Cartridges

/// A ZIP, with nothing in it compressed.
fn zip(files: &[(&str, &[u8])]) -> Vec<u8> {
    let (mut out, mut list) = (vec![], vec![]);
    for (n, d) in files {
        let at = out.len() as u32;
        let mut c = flate2::Crc::new();
        c.update(d);
        let mut common = vec![20, 0, 0, 0, 0, 0, 0, 0, 0, 0];
        common.extend(c.sum().to_le_bytes());
        common.extend([(d.len() as u32).to_le_bytes(), (d.len() as u32).to_le_bytes()].concat());
        common.extend([(n.len() as u16).to_le_bytes(), [0, 0]].concat());
        out.extend(b"PK\x03\x04");
        out.extend(&common);
        out.extend(n.as_bytes());
        out.extend(*d);
        list.extend(b"PK\x01\x02\x14\0");
        list.extend(&common);
        list.extend([0; 10]);
        list.extend(at.to_le_bytes());
        list.extend(n.as_bytes());
    }
    let at = out.len() as u32;
    let n = (files.len() as u16).to_le_bytes();
    out.extend(&list);
    out.extend(b"PK\x05\x06\0\0\0\0");
    out.extend([n, n].concat());
    out.extend((list.len() as u32).to_le_bytes());
    out.extend(at.to_le_bytes());
    out.extend([0, 0]);
    out
}

#[test]
fn sets_of_roms() {
    let neo = Cart::new(&game(2, "")).unwrap();
    assert_eq!((neo.title.as_str(), neo.maker.as_str(), neo.year, neo.ngh, neo.kind), ("Test Game", "Nobody", 2026, 1234, "neo"));
    // The same, as chips: with the bytes of the program the other way round, as they're dumped, and the sprites in two halves.
    let program: Vec<u8> = neo.rom.chunks(2).flat_map(|w| [w[1], w[0]]).collect();
    let (one, two): (Vec<u8>, Vec<u8>) = ((0..512).map(|i| i as u8).collect(), (0..512).map(|i| (i * 7) as u8).collect());
    let v = vec![0x80u8; 1024];
    let set = [("999-p1.p1", &program[..]), ("999-s1.s1", &neo.fix[..]), ("999-m1.m1", &neo.sound[..]), ("999-v1.v1", &v[..]), ("999-c1.c1", &one[..]), ("999-c2.c2", &two[..])];
    let c = Cart::new(&zip(&set)).unwrap();
    assert_eq!((c.kind, c.rom == neo.rom, c.fix == neo.fix, c.samples[0].len(), c.needs.clone()), ("set", true, true, 1024, None));
    let back = neo_core::lspc::encode_tiles(&c.tiles);
    assert!((0..512).all(|i| (back[i * 2], back[i * 2 + 1]) == (one[i], two[i])));
    // Written out as a .neo, it's the same cartridge.
    let again = Cart::new(&c.to_neo()).unwrap();
    assert_eq!((again.id, &again.rom == &c.rom, again.tiles == c.tiles), (c.id, true, true));
    // And one of those in a ZIP is that.
    assert_eq!(Cart::new(&zip(&[("readme.txt", b"hello"), ("game.neo", &game(2, ""))])).unwrap().id, neo.id);
    // What's missing, or no good, it says.
    let error = |s: &[(&str, &[u8])]| Cart::new(&zip(s)).map(|c| c.needs.unwrap_or_default()).unwrap_or_else(|e| e);
    assert!(error(&set[..3]).contains("no C ROMs"), "{}", error(&set[..3]));
    assert!(error(&set[..5]).contains("odd number"));
    assert!(error(&set[1..]).contains("no P ROM"));
    assert!(error(&[set[0], set[2], set[3], set[4], set[5]]).contains("encrypted"));
    assert!(error(&[("sp-s2.sp1", &v[..])]).contains("Settings"));
    assert!(error(&[("notes.txt", &v[..])]).contains("nothing in the ZIP"));
    assert!(Cart::new(b"no").is_err() && Cart::new(&game(2, "")[..4500]).is_err());
}

#[test]
fn settings() {
    let d = Cart::new(&game(2, "")).unwrap().dips(1).unwrap();
    assert_eq!(d.game, "TEST GAME");
    let s: Vec<_> = d.settings.iter().map(|s| (s.name.as_str(), s.kind, s.normal, s.choices.len(), s.most)).collect();
    assert_eq!(s, [("TIME", "time", 0x130, 0, 0), ("LIVES", "count", 5, 0, 99), ("LEVEL", "choice", 1, 2, 1), ("SOUND", "choice", 0, 3, 2)]);
    assert_eq!(d.settings[2].choices, ["EASY", "HARD"]);
}
