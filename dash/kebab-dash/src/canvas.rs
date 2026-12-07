//! A plain 32-bit RGB pixel canvas with the handful of primitives the
//! dashboard needs: rectangles, rounded panels, bars, circles and alpha
//! blitting. Everything is integer/`f32` math and single-threaded; a
//! full 1080x2400 frame costs a few milliseconds on an A55.

use std::fs::File;
use std::io::{BufWriter, Result};
use std::path::Path;

pub struct Canvas {
    pub w: i32,
    pub h: i32,
    pub px: Vec<u32>,
}

#[inline]
fn unpack(c: u32) -> (u32, u32, u32) {
    ((c >> 16) & 0xff, (c >> 8) & 0xff, c & 0xff)
}

impl Canvas {
    pub fn new(w: i32, h: i32, bg: u32) -> Self {
        Self {
            w,
            h,
            px: vec![bg; (w as usize) * (h as usize)],
        }
    }

    pub fn copy_from(&mut self, other: &Canvas) {
        self.px.copy_from_slice(&other.px);
    }

    pub fn fill_rect(&mut self, x: i32, y: i32, w: i32, h: i32, c: u32) {
        if w <= 0 || h <= 0 {
            return;
        }
        let x0 = x.max(0);
        let x1 = (x + w).min(self.w);
        let y0 = y.max(0);
        let y1 = (y + h).min(self.h);
        if x0 >= x1 || y0 >= y1 {
            return;
        }
        for yy in y0..y1 {
            let row = &mut self.px[(yy as usize) * (self.w as usize)..];
            for p in &mut row[x0 as usize..x1 as usize] {
                *p = c;
            }
        }
    }

    pub fn blend_rect(&mut self, x: i32, y: i32, w: i32, h: i32, c: u32, a: u32) {
        if w <= 0 || h <= 0 || a == 0 {
            return;
        }
        let x0 = x.max(0);
        let x1 = (x + w).min(self.w);
        let y0 = y.max(0);
        let y1 = (y + h).min(self.h);
        if x0 >= x1 || y0 >= y1 {
            return;
        }
        let (sr, sg, sb) = unpack(c);
        let ia = 255 - a;
        for yy in y0..y1 {
            let row = &mut self.px[(yy as usize) * (self.w as usize)..];
            for p in &mut row[x0 as usize..x1 as usize] {
                let (dr, dg, db) = unpack(*p);
                let r = (sr * a + dr * ia) / 255;
                let g = (sg * a + dg * ia) / 255;
                let b = (sb * a + db * ia) / 255;
                *p = (r << 16) | (g << 8) | b;
            }
        }
    }

    /// Filled rounded rectangle. The horizontal inset per scanline is
    /// solved from the corner circle, which is smooth enough at 28 px
    /// radii and avoids per-pixel distance tests.
    pub fn round_rect(&mut self, x: i32, y: i32, w: i32, h: i32, r: i32, c: u32) {
        if w <= 0 || h <= 0 {
            return;
        }
        let r = r.max(0).min(w / 2).min(h / 2);
        if r == 0 {
            self.fill_rect(x, y, w, h, c);
            return;
        }
        let rf = r as f32;
        for row in 0..h {
            let yy = row as f32 + 0.5;
            let inset = if yy < rf {
                let dy = rf - yy;
                rf - (rf * rf - dy * dy).sqrt()
            } else if yy > (h - r) as f32 {
                let dy = yy - (h - r) as f32;
                rf - (rf * rf - dy * dy).sqrt()
            } else {
                0.0
            };
            let ix = inset as i32;
            self.fill_rect(x + ix, y + row, w - 2 * ix, 1, c);
        }
    }

    /// Bordered card: border-coloured pillow with a fill-coloured inset.
    pub fn panel(&mut self, x: i32, y: i32, w: i32, h: i32, r: i32, fill: u32, border: u32) {
        self.round_rect(x, y, w, h, r, border);
        self.round_rect(x + 2, y + 2, w - 4, h - 4, (r - 2).max(0), fill);
    }

    pub fn bar(&mut self, x: i32, y: i32, w: i32, h: i32, pct: f32, track: u32, fill: u32) {
        self.round_rect(x, y, w, h, h / 2, track);
        let pct = pct.clamp(0.0, 100.0);
        let fw = ((pct / 100.0) * w as f32).round() as i32;
        if fw > 0 && pct > 0.0 {
            self.round_rect(x, y, fw.max(h / 2).min(w), h, h / 2, fill);
        }
    }

    pub fn circle(&mut self, cx: i32, cy: i32, r: i32, c: u32) {
        if r <= 0 {
            return;
        }
        let rf = r as f32;
        for dy in -r..r {
            let dx = ((rf * rf - (dy as f32) * (dy as f32)).max(0.0)).sqrt() as i32;
            self.fill_rect(cx - dx, cy + dy, 2 * dx, 1, c);
        }
    }

    /// Alpha-blend a single-channel glyph bitmap. `x`,`y` is the top-left
    /// of the bitmap (not the baseline).
    #[allow(clippy::too_many_arguments)]
    pub fn blit(&mut self, bmp: &[u8], x: i32, y: i32, w: i32, h: i32, c: u32) {
        if w <= 0 || h <= 0 {
            return;
        }
        let x0 = x.max(0);
        let x1 = (x + w).min(self.w);
        let y0 = y.max(0);
        let y1 = (y + h).min(self.h);
        if x0 >= x1 || y0 >= y1 {
            return;
        }
        let (sr, sg, sb) = unpack(c);
        let src_off_x = (x0 - x) as usize;
        for py in y0..y1 {
            let src_row =
                &bmp[((py - y) as usize) * (w as usize) + src_off_x..((py - y) as usize) * (w as usize) + (x1 - x) as usize];
            let dst = &mut self.px[(py as usize) * (self.w as usize)..];
            for (p, &a) in dst[x0 as usize..x1 as usize].iter_mut().zip(src_row.iter()) {
                if a == 0 {
                    continue;
                }
                if a == 255 {
                    *p = c;
                    continue;
                }
                let ia = 255 - a as u32;
                let a = a as u32;
                let (dr, dg, db) = unpack(*p);
                let r = (sr * a + dr * ia) / 255;
                let g = (sg * a + dg * ia) / 255;
                let b = (sb * a + db * ia) / 255;
                *p = (r << 16) | (g << 8) | b;
            }
        }
    }

    pub fn write_png(&self, path: &Path) -> Result<()> {
        let file = File::create(path)?;
        let w = BufWriter::new(file);
        let mut enc = png::Encoder::new(w, self.w as u32, self.h as u32);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        let mut writer = enc.write_header()?;
        let mut data = Vec::with_capacity(self.px.len() * 4);
        for &p in &self.px {
            data.push(((p >> 16) & 0xff) as u8);
            data.push(((p >> 8) & 0xff) as u8);
            data.push((p & 0xff) as u8);
            data.push(255);
        }
        writer.write_image_data(&data)?;
        Ok(())
    }
}
