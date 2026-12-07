//! fontdue-backed text rendering with a rasterisation cache. The two
//! embedded faces are JetBrains Mono (OFL); see LICENSES/.

use std::collections::HashMap;

use fontdue::{Font, FontSettings};

use crate::canvas::Canvas;

static REGULAR: &[u8] = include_bytes!("../assets/JetBrainsMono-Regular.ttf");
static BOLD: &[u8] = include_bytes!("../assets/JetBrainsMono-Bold.ttf");

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
struct Key {
    bold: bool,
    ch: char,
    px: u32,
}

struct Glyph {
    w: i32,
    h: i32,
    xmin: i32,
    ymin: i32,
    adv: f32,
    bmp: Vec<u8>,
}

pub struct TextEngine {
    regular: Font,
    bold: Font,
    cache: HashMap<Key, Glyph>,
}

impl TextEngine {
    pub fn new() -> Self {
        let settings = FontSettings::default();
        Self {
            regular: Font::from_bytes(REGULAR, settings).expect("regular font"),
            bold: Font::from_bytes(BOLD, settings).expect("bold font"),
            cache: HashMap::new(),
        }
    }

    fn font(&self, bold: bool) -> &Font {
        if bold {
            &self.bold
        } else {
            &self.regular
        }
    }

    fn glyph(&mut self, ch: char, px: f32, bold: bool) -> &Glyph {
        let key = Key {
            bold,
            ch,
            px: px.round().max(1.0) as u32,
        };
        if !self.cache.contains_key(&key) {
            let (m, bmp) = self.font(bold).rasterize(ch, px.round().max(1.0));
            let g = Glyph {
                w: m.width as i32,
                h: m.height as i32,
                xmin: m.xmin,
                ymin: m.ymin,
                adv: m.advance_width,
                bmp,
            };
            self.cache.insert(key, g);
        }
        self.cache.get(&key).unwrap()
    }

    /// Draw one line; `baseline` is the text baseline. Returns the
    /// advance width actually used.
    pub fn draw(
        &mut self,
        c: &mut Canvas,
        text: &str,
        x: f32,
        baseline: f32,
        px: f32,
        bold: bool,
        color: u32,
    ) -> f32 {
        let mut pen = x;
        for ch in text.chars() {
            let g = self.glyph(ch, px, bold);
            let gx = pen.round() as i32 + g.xmin;
            let gy = baseline.round() as i32 - (g.ymin + g.h);
            c.blit(&g.bmp, gx, gy, g.w, g.h, color);
            pen += g.adv;
        }
        pen - x
    }

    pub fn measure(&mut self, text: &str, px: f32, bold: bool) -> f32 {
        let mut w = 0.0;
        for ch in text.chars() {
            w += self.glyph(ch, px, bold).adv;
        }
        w
    }

    /// Tighter advances for the hero number: monospace cells make a
    /// decimal point float, and "1" carries a lot of side bearing.
    fn tight_advance(ch: char, px: f32) -> f32 {
        match ch {
            '.' | ',' => px * 0.34,
            '1' => px * 0.52,
            _ => px * 0.58,
        }
    }

    pub fn measure_tight(&mut self, text: &str, px: f32) -> f32 {
        text.chars().map(|ch| Self::tight_advance(ch, px)).sum()
    }

    pub fn draw_tight(
        &mut self,
        c: &mut Canvas,
        text: &str,
        x: f32,
        baseline: f32,
        px: f32,
        bold: bool,
        color: u32,
    ) -> f32 {
        let mut pen = x;
        for ch in text.chars() {
            let g = self.glyph(ch, px, bold);
            let adv = Self::tight_advance(ch, px);
            let gx = (pen + (adv - g.adv) / 2.0).round() as i32 + g.xmin;
            let gy = baseline.round() as i32 - (g.ymin + g.h);
            c.blit(&g.bmp, gx, gy, g.w, g.h, color);
            pen += adv;
        }
        pen - x
    }

    pub fn fit_tight(&mut self, text: &str, max_w: f32, start: f32, floor: f32) -> f32 {
        let mut px = start;
        while px > floor && self.measure_tight(text, px) > max_w {
            px -= 4.0;
        }
        px
    }

    /// Largest size <= `start` that keeps `text` inside `max_w`, down to
    /// `floor`.
    pub fn fit(&mut self, text: &str, max_w: f32, start: f32, floor: f32, bold: bool) -> f32 {
        let mut px = start;
        while px > floor && self.measure(text, px, bold) > max_w {
            px -= 4.0;
        }
        px
    }
}
