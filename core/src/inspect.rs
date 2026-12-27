//! The machine described as JSON, for the debugger and for agents; and its video memory as pictures.

use crate::board::{Board, HZ, WATCHDOG};
use crate::cart::Cart;
use crate::console::{Console, Region};
use crate::fm::{Channel, PHASES};
use crate::lspc::{self, Lspc};
use crate::pads::{BUTTONS, PORTS};
use crate::sound::{CHANNELS, VOICES};
use crate::system::System;
use serde_json::{json, Value};
use std::sync::Arc;

pub fn registers(c: &Console) -> Value {
    let z = &c.cpu;
    let s = &c.board.z80;
    let (usp, ssp) = z.stacks();
    let r = |n: &str, v: u32, bits: u32| json!({"name": n, "value": v, "bits": bits});
    let letters = |v: u32, names: &str| names.chars().rev().enumerate().map(|(i, c)| if v >> i & 1 != 0 { c.to_ascii_uppercase() } else { c.to_ascii_lowercase() }).collect::<Vec<_>>().into_iter().rev().collect::<String>();
    let main: Vec<Value> = (0..8).map(|i| r(&format!("D{i}"), z.d[i], 32)).chain((0..8).map(|i| r(&format!("A{i}"), z.a[i], 32))).chain([r("PC", z.pc, 24), r("SR", z.sr() as u32, 16), r("USP", usp, 32), r("SSP", ssp, 32)]).collect();
    json!({
        "pc": z.pc, "sr": z.sr(), "flags": letters(z.ccr() as u32, "xnzvc"), "supervisor": z.s, "mask": z.mask, "stopped": z.stopped, "halted": z.halted, "instructions": z.instructions, "interrupts": z.interrupts, "exceptions": z.exceptions,
        "main": main,
        "sound": [
            r("Z_PC", s.pc as u32, 16), r("Z_AF", s.af() as u32, 16), r("Z_BC", s.bc() as u32, 16), r("Z_DE", s.de() as u32, 16), r("Z_HL", s.hl() as u32, 16), r("Z_IX", s.ix as u32, 16), r("Z_IY", s.iy as u32, 16), r("Z_SP", s.sp as u32, 16),
        ],
        "soundFlags": letters(s.af() as u32 & 0xFF, "szyhxpnc"),
    })
}

/// What the sound chip's own clock is.
const CHIP: f64 = HZ as f64 / 3.0;

/// An FM channel's note in hertz: `f` and `block` as it's told them.
fn hertz(f: u16, block: u8) -> f64 {
    f as f64 * (1u32 << block) as f64 * CHIP / 144.0 / (1 << 21) as f64
}

fn fm(i: usize, c: &Channel, muted: bool) -> Value {
    let carriers: &[usize] = match c.algorithm { 0..=3 => &[3], 4 => &[1, 3], 5 | 6 => &[1, 2, 3], _ => &[0, 1, 2, 3] };
    // (They're kept in the chip's order: 1, 3, 2, 4.)
    let op = |n: usize| &c.ops[[0, 2, 1, 3][n]];
    // It's as loud as the loudest of what's heard.
    let loud = carriers.iter().map(|&n| op(n)).min_by_key(|o| o.envelope as u32 + ((o.level as u32) << 3)).unwrap();
    let quiet = (loud.envelope as u32 + ((loud.level as u32) << 3)).min(1023);
    let on = quiet < 1000;
    json!({
        "voice": i, "name": VOICES[i], "kind": "fm", "phase": if !on { "off" } else { PHASES[loud.state as usize & 3] }, "level": 1023 - quiet, "volume": [c.left as u8 * 127, c.right as u8 * 127],
        "hz": hertz(c.frequency, c.block), "output": c.out, "muted": muted,
        "algorithm": c.algorithm, "feedback": c.feedback, "tremolo": c.tremolo, "vibrato": c.vibrato, "frequency": c.frequency, "block": c.block,
        "operators": (0..4).map(|n| { let o = op(n); json!({
            "key": o.key, "phase": PHASES[o.state as usize & 3], "envelope": o.envelope, "level": o.level, "multiple": o.multiple, "detune": o.detune, "attack": o.attack, "decay": o.decay, "sustain": o.sustain, "sustainLevel": o.sustain_level,
            "release": o.release, "keyScale": o.key_scale, "tremolo": o.tremolo, "ssg": o.ssg, "heard": carriers.contains(&n),
        }) }).collect::<Vec<_>>(),
    })
}

/// All fourteen of the sound chip's.
fn voices(b: &Board) -> Vec<Value> {
    let s = &b.sound;
    let muted = |i: usize| s.muted >> i & 1 != 0;
    let mut v: Vec<Value> = CHANNELS.iter().enumerate().map(|(i, &c)| fm(i, &s.fm.channels[c], muted(i))).collect();
    v.extend((0..3).map(|i| {
        let (tone, noise, enveloped) = (s.ssg.tone_on(i), s.ssg.noise_on(i), s.ssg.regs[8 + i] & 16 != 0);
        let level = s.ssg.volume(i) as u32;
        json!({
            "voice": 4 + i, "name": VOICES[4 + i], "kind": "ssg", "phase": if level == 0 { "off" } else { "on" }, "level": level * 33, "volume": [127, 127], "hz": CHIP / 2.0 / 16.0 / s.ssg.period(i).max(1) as f64, "output": s.ssg.out(i),
            "muted": muted(4 + i), "tone": tone, "noise": noise, "enveloped": enveloped, "period": s.ssg.period(i),
        })
    }));
    let bytes = |a: u16, b: u16| [(a as u32) << 8, (b as u32) << 8 | 0xFF];
    v.extend(s.adpcm.a.iter().enumerate().map(|(i, a)| {
        let level = if a.on { (a.level as u32 & 31) + (s.adpcm.total as u32 & 63) } else { 0 };
        json!({
            "voice": 7 + i, "name": VOICES[7 + i], "kind": "adpcmA", "phase": if a.on { "on" } else { "off" }, "level": level * 1023 / 94, "volume": [a.left as u8 * 127, a.right as u8 * 127], "hz": 18_518.5, "output": a.out,
            "muted": muted(7 + i), "sample": bytes(a.start, a.end), "at": a.at, "ended": s.adpcm.ended >> i & 1 != 0,
        })
    }));
    let k = &s.adpcm.b;
    v.push(json!({
        "voice": 13, "name": VOICES[13], "kind": "adpcmB", "phase": if k.on { "on" } else { "off" }, "level": if k.on { k.volume as u32 * 4 } else { 0 }, "volume": [k.left as u8 * 127, k.right as u8 * 127], "hz": k.rate as f64 / 65536.0 * CHIP / 144.0, "output": k.out,
        "muted": muted(13), "sample": bytes(k.start, k.end), "at": k.at, "ended": s.adpcm.ended & 0x80 != 0, "repeats": k.control & 0x10 != 0,
    }));
    v
}

pub fn hardware(c: &Console) -> Value {
    let b = &c.board;
    let v = &b.lspc;
    let picture = json!({
        "width": lspc::WIDTH, "height": lspc::HEIGHT, "vblank": v.vblank(), "line": v.line, "lines": lspc::LINES, "raster": v.raster(), "dot": v.dot(b.now), "frame": v.frame_number, "refresh": b.refresh_rate(),
        "backdropColour": colour(v, v.palettes[(v.bank as usize) << 12 | 0xFFF]), "shadow": v.shadow, "paletteBank": v.bank as u8, "fixFrom": if v.cart_fix { "cartridge" } else { "system" }, "hidden": v.hidden,
        "address": v.address, "modulo": v.modulo, "mode": v.mode, "animation": {"stopped": v.mode & 8 != 0, "count": v.animation, "every": (v.mode >> 8) as u32 + 1},
    });
    let pads: Vec<Value> = b.ports.iter().map(|p| json!({"kind": PORTS[p.kind as usize & 1], "buttons": BUTTONS.iter().enumerate().filter(|(i, _)| p.buttons >> i & 1 != 0).map(|x| *x.1).collect::<Vec<_>>()})).collect();
    let y = &b.sound.fm;
    let shown = v.sprites().filter(|(_, s)| s.size != 0 && on_screen(s)).count();
    let banks = [0x8000, 0xC000, 0xE000, 0xF000].map(|a| b.z_offset(a));
    let digits = b.digits.map(|d| format!("{d:02X}"));
    json!({
        "picture": picture, "sprites": {"shown": shown, "limit": lspc::SPRITES, "perLine": lspc::PER_LINE, "tooMany": v.crowded_before},
        "timer": {"on": v.mode & 0x10 != 0, "reload": v.reload, "left": v.timer_count(b.now), "onWrite": v.mode & 0x20 != 0, "onFrame": v.mode & 0x40 != 0, "onZero": v.mode & 0x80 != 0},
        "interrupts": {"verticalWaiting": v.waiting & lspc::VBLANK_IRQ != 0, "timerWaiting": v.waiting & lspc::TIMER_IRQ != 0, "resetWaiting": v.waiting & lspc::RESET_IRQ != 0, "level": v.level()},
        "machine": {
            "arcade": b.arcade, "country": country(b.system.country), "vectors": if b.cart_vectors { "cartridge" } else { "system" }, "bank": if b.cart.rom.len() > 0x10_0000 { json!(b.banker.at) } else { Value::Null },
            "backupLocked": b.backup_locked, "cardLocked": b.card_locks[0] || b.card_locks[1], "credits": digits, "watchdog": 1.0 - (b.now - b.kicked).min(WATCHDOG) as f64 / WATCHDOG as f64, "restarts": c.barked, "time": b.clock.seconds(b.now), "switches": b.switches,
        },
        "pads": pads,
        "z80": {
            "running": true, "pc": b.z80.pc, "halted": b.z80.halted, "banks": banks, "command": b.command, "asked": b.asked, "reply": b.reply, "nmi": b.nmi_on,
            "from": if b.arcade && !v.cart_fix { "system" } else { "cartridge" },
        },
        "sound": {"voices": voices(b), "special": y.mode >> 6, "timers": [{"count": y.count_a, "over": y.flags & 1 != 0}, {"count": y.count_b, "over": y.flags & 2 != 0}], "noise": b.sound.ssg.regs[6] & 31, "envelope": b.sound.ssg.envelope_period(), "registers": [b.sound.regs[0].to_vec(), b.sound.regs[1].to_vec()]},
    })
}

fn country(n: u8) -> &'static str {
    [Region::Japan, Region::America, Region::Europe][n.min(2) as usize].name()
}

pub fn cart(c: &Cart) -> Value {
    json!({
        "title": c.title, "set": c.set, "maker": c.maker, "year": c.year, "ngh": format!("{:04}", c.ngh), "kind": c.kind, "layout": c.layout_name(), "supported": c.needs.is_none(), "needs": c.needs,
        "size": c.rom.len(), "sizes": {"program": c.rom.len(), "fix": c.fix.len(), "sound": c.sound.len(), "samples": c.samples[0].len() + if Arc::ptr_eq(&c.samples[0], &c.samples[1]) { 0 } else { c.samples[1].len() }, "sprites": c.tiles.len() * 8},
        "files": c.files.iter().map(|f| json!({"name": f.0, "is": f.1})).collect::<Vec<_>>(), "backup": c.backup().1, "battery": true, "id": format!("{:08x}", c.id),
    })
}
pub fn system(s: &System) -> Value {
    json!({"name": s.name, "ours": s.ours, "arcade": s.arcade, "country": country(s.country), "id": format!("{:08x}", s.id)})
}

fn on_screen(s: &lspc::Sprite) -> bool {
    let tall = if s.size > 32 { 512 } else { s.size as u16 * 16 };
    (s.x < 320 || s.x + s.across as u16 >= 512) && (s.y < 224 || s.y + tall > 512)
}

/// Every sprite there's anything of: one that others are stuck to has them with it.
pub fn sprites(c: &Console) -> Value {
    let v = &c.board.lspc;
    let mut out: Vec<Value> = vec![];
    let mut wide = 0;
    for (n, s) in v.sprites() {
        if s.stuck {
            wide += s.across as u32 + 1;
            if let Some(o) = out.last_mut().filter(|o| o["columns"].as_u64().is_some_and(|k| o["number"].as_u64() == Some(n as u64 - k))) {
                o["columns"] = json!(o["columns"].as_u64().unwrap() + 1);
                o["width"] = json!(wide);
                if on_screen(&s) {
                    o["visible"] = json!(true);
                }
            }
            continue;
        }
        if s.size == 0 {
            continue;
        }
        wide = s.across as u32 + 1;
        let (tile, more) = v.tile(n, 0);
        let round = |v: u16, from: u16| if v >= from { v as i32 - 512 } else { v as i32 };
        let tall = if s.size > 32 { 512 } else { s.size as u32 * 16 };
        out.push(json!({
            "number": n, "x": round(s.x, 320), "y": round(s.y, 256), "width": wide, "height": tall, "columns": 1, "tiles": s.size, "tile": tile, "palette": more >> 8,
            "across": s.across, "down": s.down, "flipX": more & 1 != 0, "flipY": more & 2 != 0, "animated": if more & 8 != 0 { 8 } else if more & 4 != 0 { 4 } else { 0 }, "visible": on_screen(&s),
        }));
    }
    json!(out)
}

const CLEAR: u32 = 0;

fn colour(v: &Lspc, w: u16) -> u32 {
    lspc::tables().colours[v.shadow as usize][w as usize]
}

/// Video memory as a picture: `tiles`, `map`, `sprites`, `sprite`, `palette` or `screen`. RGBA, clear where there's nothing.
pub fn picture(c: &Console, what: &str, a: &Value) -> Result<(usize, usize, Vec<u32>), String> {
    let v = &c.board.lspc;
    let number = |k: &str, or: u64| a[k].as_u64().unwrap_or(or) as usize;
    let own = |k: usize| colour(v, v.palettes[(v.bank as usize) << 12 | k & 0xFFF]);
    // One of a sprite's tiles.
    let tile = |out: &mut Vec<u32>, w: usize, ox: usize, oy: usize, t: u32, more: u16| {
        for y in 0..16 {
            let row = v.dots(t, if more & 2 != 0 { 15 - y } else { y });
            for x in 0..16 {
                let k = (row >> (if more & 1 != 0 { 15 - x } else { x } * 4)) as usize & 15;
                if k != 0 && ox + x < w {
                    if let Some(o) = out.get_mut((oy + y) * w + ox + x) {
                        *o = own((more as usize >> 8) << 4 | k);
                    }
                }
            }
        }
    };
    Ok(match what {
        "screen" => (v.frame.width, v.frame.height, v.frame.pixels.clone()),
        // Both banks, if it's asked for the other.
        "palette" => {
            let bank = number("bank", v.bank as u64) & 1;
            (16, 256, (0..4096).map(|i| colour(v, v.palettes[bank << 12 | i])).collect())
        }
        "tiles" => {
            let palette = number("palette", 0) & 255;
            let (columns, rows) = (number("columns", 16).clamp(1, 64), number("rows", 16).clamp(1, 128));
            let first = number("first", 0);
            if a["layer"].as_str() == Some("fix") {
                let cart = a["from"].as_str().map_or(v.cart_fix, |f| f == "cartridge");
                let w = columns * 8;
                let mut out = vec![CLEAR; w * rows * 8];
                for (i, o) in out.iter_mut().enumerate() {
                    let (x, y) = (i % w, i / w);
                    let k = v.fix_dots(cart, first + y / 8 * columns + x / 8, y & 7) >> ((x & 7) * 4) & 15;
                    if k != 0 {
                        *o = own((palette & 15) << 4 | k as usize);
                    }
                }
                (w, rows * 8, out)
            } else {
                let w = columns * 16;
                let mut out = vec![CLEAR; w * rows * 16];
                (0..columns * rows).for_each(|t| tile(&mut out, w, t % columns * 16, t / columns * 16, (first + t) as u32, (palette as u16) << 8));
                (w, rows * 16, out)
            }
        }
        "map" => {
            let mut out = vec![CLEAR; 320 * 256];
            for (i, o) in out.iter_mut().enumerate() {
                let (x, y) = (i % 320, i / 320);
                let (t, palette) = v.fix_tile(x / 8, y / 8);
                let k = v.fix_dots(v.cart_fix, t, y & 7) >> ((x & 7) * 4) & 15;
                if k != 0 {
                    *o = own((palette as usize) << 4 | k as usize);
                }
            }
            (320, 256, out)
        }
        // One, with all that's stuck to it, as large as they were drawn.
        "sprite" => {
            let n = number("number", 1).clamp(1, lspc::SPRITES);
            let all: Vec<_> = v.sprites().skip(n - 1).enumerate().take_while(|(i, (_, s))| *i == 0 || s.stuck).take(32).map(|x| x.1).collect();
            let tall = (all[0].1.size as usize).clamp(1, 32);
            let w = all.len() * 16;
            let mut out = vec![CLEAR; w * tall * 16];
            for (x, (n, _)) in all.iter().enumerate() {
                for y in 0..tall {
                    let (t, more) = v.tile(*n, y);
                    tile(&mut out, w, x * 16, y * 16, t, more);
                }
            }
            (w, tall * 16, out)
        }
        // The top four tiles of each, 32 to a row.
        "sprites" => {
            let mut out = vec![CLEAR; 512 * 12 * 64];
            for (n, s) in v.sprites() {
                for y in 0..(s.size as usize).min(4) {
                    let (t, more) = v.tile(n, y);
                    tile(&mut out, 512, n % 32 * 16, n / 32 * 64 + y * 16, t, more);
                }
            }
            (512, 12 * 64, out)
        }
        _ => return Err(format!("There’s no picture of “{what}”: it’s screen, tiles, map, sprites, sprite or palette.")),
    })
}
