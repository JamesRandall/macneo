//! A memory card: 2K of memory with a battery, on half of the bus.

pub const CARD: usize = 0x800;
/// The memory in an arcade machine that keeps its settings, scores and credits.
pub const BACKUP: usize = 0x1_0000;

/// A card as it comes out of the machine's own FORMAT: a header, no files, and two maps of what's used.
pub fn blank(region: u8) -> Vec<u8> {
    let mut c = vec![0; CARD];
    c[0xA] = 0x10;
    for (i, b) in b"NEO-GEO\x80".iter().enumerate() {
        c[0x20 + i * 2] = *b;
    }
    c[0x30] = region;
    c[64..192].fill(0xFF);
    // The first five blocks are the header, the directory and the maps.
    for map in [192, 256] {
        c[map..map + 5].fill(2);
    }
    let sum = c[192..256].iter().fold(0u8, |s, b| s.wrapping_add(*b));
    (c[0xD], c[0xE]) = (sum, sum);
    c
}
