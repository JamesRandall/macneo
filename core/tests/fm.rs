//! The FM channels against Nuked OPN2, which was made from photographs of a chip that has the same
//! ones (and two more, of which this machine's sound chip has the first of each three missing). In data/fm
//! are scripts that set up voices at random and play notes on them; and with each the number of samples
//! and a digest of what Nuked OPN2 played.

use neo_core::fm::Fm;

/// That chip's own way out, which this one hasn't got: nine bits to a channel with a step in the
/// middle, and a sixth channel that can be numbers from the program instead.
#[derive(Default)]
struct Out {
    on: bool,
    dac: i16,
}
impl Out {
    fn write(&mut self, r: u8, v: u8) {
        match r {
            0x2A => self.dac = self.dac & 1 | (v as i8 as i16 ^ -128) << 1,
            0x2B => self.on = v & 0x80 != 0,
            0x2C => self.dac = self.dac & !1 | (v >> 3 & 1) as i16,
            _ => {}
        }
    }
    fn mix(&self, y: &Fm) -> (i32, i32) {
        let (mut l, mut r) = (0, 0);
        for (n, c) in y.channels.iter().enumerate() {
            let v = if n == 5 && self.on { self.dac as i32 } else { c.heard().fold(0, |t, v| (t + (v as i32 >> 5)).clamp(-256, 255)) };
            let (v, sign) = if v >= 0 { (v + 1, 1) } else { (v, -1) };
            l += 3 * sign + if c.left { v } else { sign };
            r += 3 * sign + if c.right { v } else { sign };
        }
        (l, r)
    }
}

fn play(script: &str) -> Vec<(i32, i32)> {
    let (mut y, mut o) = (Fm::default(), Out::default());
    let mut out = vec![];
    let mut sample = |y: &mut Fm, o: &Out| {
        y.sample();
        out.push(o.mix(y));
    };
    for l in script.lines() {
        let w: Vec<&str> = l.split_whitespace().collect();
        let n = |i: usize| w[i].parse::<u32>().unwrap();
        match w[0] {
            "w" => {
                // (Its data takes effect as the second of the two samples that writing takes ends.)
                y.write(n(1) as u8 * 2, n(2) as u8);
                sample(&mut y, &o);
                sample(&mut y, &o);
                y.write(n(1) as u8 * 2 + 1, n(3) as u8);
                if n(1) == 0 {
                    o.write(n(2) as u8, n(3) as u8);
                }
            }
            "s" => (0..n(1)).for_each(|_| sample(&mut y, &o)),
            _ => {}
        }
    }
    out
}

#[test]
fn the_same_as_nuked_opn2() {
    let mut n = 0;
    for f in std::fs::read_dir(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/data/fm")).unwrap() {
        let p = f.unwrap().path();
        let text = std::fs::read_to_string(&p).unwrap();
        // "is SAMPLES DIGEST"
        let want: Vec<&str> = text.lines().next().unwrap().split_whitespace().collect();
        let out = play(&text);
        let count: usize = want[1].parse().unwrap();
        let sum = out[..count].iter().flat_map(|s| [s.0, s.1]).fold(0xCBF2_9CE4_8422_2325u64, |h, v| (h ^ v as u32 as u64).wrapping_mul(0x100_0000_01B3));
        assert_eq!(format!("{sum:016x}"), want[2], "{}", p.display());
        n += 1;
    }
    assert!(n >= 11);
}
