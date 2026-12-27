//! What the hardware's registers are called.

/// The 68000's side of everything.
pub const REGISTERS: [(u32, &str); 47] = [
    (0x30_0000, "REG_P1CNT"), (0x30_0001, "REG_DIPSW"), (0x30_0081, "REG_SYSTYPE"), (0x32_0000, "REG_SOUND"), (0x32_0001, "REG_STATUS_A"), (0x34_0000, "REG_P2CNT"), (0x38_0000, "REG_STATUS_B"),
    (0x38_0001, "REG_POUTPUT"), (0x38_0011, "REG_CRDBANK"), (0x38_0021, "REG_SLOT"), (0x38_0031, "REG_LEDLATCHES"), (0x38_0041, "REG_LEDDATA"), (0x38_0051, "REG_RTCCTRL"),
    (0x38_0061, "REG_RESETCC1"), (0x38_0063, "REG_RESETCC2"), (0x38_0065, "REG_RESETCL1"), (0x38_0067, "REG_RESETCL2"), (0x38_00E1, "REG_SETCC1"), (0x38_00E3, "REG_SETCC2"), (0x38_00E5, "REG_SETCL1"), (0x38_00E7, "REG_SETCL2"),
    (0x3A_0001, "REG_NOSHADOW"), (0x3A_0011, "REG_SHADOW"), (0x3A_0003, "REG_SWPBIOS"), (0x3A_0013, "REG_SWPROM"), (0x3A_0005, "REG_CRDUNLOCK1"), (0x3A_0015, "REG_CRDLOCK1"), (0x3A_0007, "REG_CRDLOCK2"), (0x3A_0017, "REG_CRDUNLOCK2"),
    (0x3A_0009, "REG_CRDREGSEL"), (0x3A_0019, "REG_CRDNORMAL"), (0x3A_000B, "REG_BRDFIX"), (0x3A_001B, "REG_CRTFIX"), (0x3A_000D, "REG_SRAMLOCK"), (0x3A_001D, "REG_SRAMUNLOCK"), (0x3A_000F, "REG_PALBANK1"), (0x3A_001F, "REG_PALBANK0"),
    (0x3C_0000, "REG_VRAMADDR"), (0x3C_0002, "REG_VRAMRW"), (0x3C_0004, "REG_VRAMMOD"), (0x3C_0006, "REG_LSPCMODE"), (0x3C_0008, "REG_TIMERHIGH"), (0x3C_000A, "REG_TIMERLOW"), (0x3C_000C, "REG_IRQACK"), (0x3C_000E, "REG_TIMERSTOP"),
    (0x2F_FFF0, "REG_PBANK"), (0x40_0000, "PALETTES"),
];

/// What games and the system ROM have between them: its calls, and where in memory it says things.
pub const SYSTEM: [(u32, &str); 57] = [
    (0xC0_0438, "SYSTEM_INT1"), (0xC0_043E, "SYSTEM_INT2"), (0xC0_0444, "SYSTEM_RETURN"), (0xC0_044A, "SYSTEM_IO"), (0xC0_0450, "CREDIT_CHECK"), (0xC0_0456, "CREDIT_DOWN"), (0xC0_045C, "READ_CALENDAR"), (0xC0_0462, "SETUP_CALENDAR"),
    (0xC0_0468, "CARD"), (0xC0_046E, "CARD_ERROR"), (0xC0_0474, "HOW_TO_PLAY"), (0xC0_04C2, "FIX_CLEAR"), (0xC0_04C8, "LSP_1ST"), (0xC0_04CE, "MESS_OUT"), (0xC0_04D4, "CONTROLLER_SETUP"),
    (0x10_FD80, "BIOS_SYSTEM_MODE"), (0x10_FD81, "BIOS_SYSRET_STATUS"), (0x10_FD82, "BIOS_MVS_FLAG"), (0x10_FD83, "BIOS_COUNTRY_CODE"), (0x10_FD84, "BIOS_GAME_DIP"), (0x10_FD94, "BIOS_P1STATUS"), (0x10_FD95, "BIOS_P1PREVIOUS"),
    (0x10_FD96, "BIOS_P1CURRENT"), (0x10_FD97, "BIOS_P1CHANGE"), (0x10_FD98, "BIOS_P1REPEAT"), (0x10_FD99, "BIOS_P1TIMER"), (0x10_FD9A, "BIOS_P2STATUS"), (0x10_FD9B, "BIOS_P2PREVIOUS"), (0x10_FD9C, "BIOS_P2CURRENT"), (0x10_FD9D, "BIOS_P2CHANGE"),
    (0x10_FD9E, "BIOS_P2REPEAT"), (0x10_FD9F, "BIOS_P2TIMER"), (0x10_FDAC, "BIOS_STATCURNT"), (0x10_FDAD, "BIOS_STATCHANGE"), (0x10_FDAE, "BIOS_USER_REQUEST"), (0x10_FDAF, "BIOS_USER_MODE"), (0x10_FDB0, "BIOS_CREDIT_DEC1"), (0x10_FDB1, "BIOS_CREDIT_DEC2"),
    (0x10_FDB4, "BIOS_START_FLAG"), (0x10_FDB6, "BIOS_PLAYER_MOD1"), (0x10_FDB7, "BIOS_PLAYER_MOD2"), (0x10_FDBE, "BIOS_MESS_POINT"), (0x10_FDC2, "BIOS_MESS_BUSY"), (0x10_FDC4, "BIOS_CARD_COMMAND"), (0x10_FDC6, "BIOS_CARD_ANSWER"),
    (0x10_FDC8, "BIOS_CARD_START"), (0x10_FDCC, "BIOS_CARD_SIZE"), (0x10_FDCE, "BIOS_CARD_FCB"), (0x10_FDD0, "BIOS_CARD_SUB"), (0x10_FDD2, "BIOS_YEAR"), (0x10_FDD3, "BIOS_MONTH"), (0x10_FDD4, "BIOS_DAY"), (0x10_FDD6, "BIOS_HOUR"),
    (0x10_FDDA, "BIOS_COMPULSION_TIMER"), (0x10_FE88, "BIOS_FRAME_COUNTER"), (0x10_FEE1, "BIOS_FRAME_SKIP"), (0x10_FF00, "BIOS_MESS_BUFFER"),
];

/// A register's name, for an address it's at.
pub fn hardware(a: u32) -> Option<String> {
    let a = a & 0xFF_FFFF;
    let find = |a: u32| REGISTERS.iter().chain(&SYSTEM).find(|r| r.0 == a).map(|r| r.1.to_string());
    match a >> 16 {
        0x30 | 0x32 | 0x34 | 0x38 | 0x3A | 0x10 | 0xC0 | 0x40 | 0x2F => find(a),
        // (Either half of a word's as good.)
        0x3C => find(0x3C_0000 | a & 14),
        _ => None,
    }
}
pub fn address(n: &str) -> Option<u32> {
    all().find(|r| r.0.eq_ignore_ascii_case(n)).map(|r| r.1)
}
pub fn all() -> impl Iterator<Item = (String, u32)> {
    REGISTERS.iter().chain(&SYSTEM).map(|r| (r.1.to_string(), r.0))
}
/// What the 68000 stopped for, by the number of its vector.
pub fn vector(v: u8) -> String {
    match v {
        0 | 1 => "Reset".into(),
        2 => "Bus error".into(),
        3 => "Address error".into(),
        4 => "Illegal instruction".into(),
        5 => "Division by zero".into(),
        6 => "CHK out of range".into(),
        7 => "TRAPV".into(),
        8 => "Privilege violation".into(),
        9 => "Trace".into(),
        10 => "Line A instruction".into(),
        11 => "Line F instruction".into(),
        24 => "Spurious interrupt".into(),
        25 => "Vertical interrupt".into(),
        26 => "Timer interrupt".into(),
        27 => "Reset interrupt".into(),
        28..=31 => format!("Level {} interrupt", v - 24),
        32..=47 => format!("TRAP #{}", v - 32),
        _ => format!("Vector {v}"),
    }
}
