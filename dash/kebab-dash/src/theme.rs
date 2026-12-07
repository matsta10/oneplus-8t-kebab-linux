//! Catppuccin Macchiato palette, borrowed from LlamaStash's theme
//! (`src/theme/macchiato.rs`, MIT). Colours are packed 0x00RRGGBB.

pub const CRUST: u32 = 0x181926;
pub const MANTLE: u32 = 0x1E2030;
pub const SURFACE0: u32 = 0x363A4F;
pub const OVERLAY1: u32 = 0x8B90A8;
pub const SUBTEXT0: u32 = 0xA5ADCB;
pub const TEXT: u32 = 0xCAD3F5;
pub const MAUVE: u32 = 0xC6A0F6;
pub const GREEN: u32 = 0xA6DA95;
pub const PEACH: u32 = 0xF5A97F;
pub const RED: u32 = 0xED8796;
pub const BLUE: u32 = 0x8AADF4;

/// LlamaStash's gauge tiers: green <= 60 %, yellow 60-85 %, red >= 85 %.
pub fn tier(pct: f32) -> u32 {
    if pct >= 85.0 {
        RED
    } else if pct >= 60.0 {
        PEACH
    } else {
        GREEN
    }
}

/// Battery is inverted: low charge is the alarming end.
pub fn battery_tier(pct: f32) -> u32 {
    if pct <= 15.0 {
        RED
    } else if pct <= 30.0 {
        PEACH
    } else {
        GREEN
    }
}

pub fn temp_tier(c: f32) -> u32 {
    if c >= 80.0 {
        RED
    } else if c >= 65.0 {
        PEACH
    } else {
        GREEN
    }
}
