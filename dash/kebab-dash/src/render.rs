//! Portrait layout for the 1080x2400 panel. Static chrome (cards,
//! labels, rules) is rendered once into a base layer; each tick copies
//! that layer and paints only the live values, which keeps the 1 Hz
//! redraw cheap.

use crate::canvas::Canvas;
use crate::font::TextEngine;
use crate::state::{AppState, Phase};
use crate::theme::*;

const MX: i32 = 64;
const CARD_R: i32 = 26;

fn cw(c: &Canvas) -> i32 {
    c.w - 2 * MX
}

fn txt(
    t: &mut TextEngine,
    c: &mut Canvas,
    s: &str,
    x: f32,
    baseline: f32,
    px: f32,
    bold: bool,
    color: u32,
) -> f32 {
    t.draw(c, s, x, baseline, px, bold, color)
}

fn txt_r(
    t: &mut TextEngine,
    c: &mut Canvas,
    s: &str,
    x_right: f32,
    baseline: f32,
    px: f32,
    bold: bool,
    color: u32,
) {
    let w = t.measure(s, px, bold);
    t.draw(c, s, x_right - w, baseline, px, bold, color);
}

fn card(c: &mut Canvas, x: i32, y: i32, w: i32, h: i32) {
    c.panel(x, y, w, h, CARD_R, MANTLE, SURFACE0);
}

fn label(t: &mut TextEngine, c: &mut Canvas, s: &str, x: i32, baseline: i32) {
    txt(t, c, s, x as f32, baseline as f32, 22.0, true, BLUE);
}

fn sub(t: &mut TextEngine, c: &mut Canvas, s: &str, x: f32, baseline: f32, color: u32) {
    txt(t, c, s, x, baseline, 20.0, false, color);
}

/// Everything that never changes between ticks.
pub fn static_frame(c: &mut Canvas, t: &mut TextEngine) {
    c.fill_rect(0, 0, c.w, c.h, CRUST);
    let cwv = cw(c);

    txt(t, c, "KEBAB", MX as f32, 190.0, 46.0, true, MAUVE);
    txt(t, c, "STATUS DASHBOARD", MX as f32, 228.0, 24.0, false, OVERLAY1);
    c.fill_rect(MX, 254, cwv, 2, SURFACE0);

    label(t, c, "MODEL", MX, 300);
    label(t, c, "DECODE", MX, 436);

    // sparkline card
    card(c, MX, 786, cwv, 168);
    sub(t, c, "DECODE HISTORY · 2 MIN", (MX + 24) as f32, 822.0, SUBTEXT0);

    // three stat cards
    let c3 = (cwv - 40) / 3;
    let xs = [MX, MX + c3 + 20, MX + 2 * (c3 + 20)];
    for x in xs {
        card(c, x, 984, c3, 188);
    }
    label(t, c, "PREFILL", xs[0] + 24, 1018);
    label(t, c, "QUEUE", xs[1] + 24, 1018);
    label(t, c, "CONTEXT", xs[2] + 24, 1018);
    sub(t, c, "prompt tokens / s", (xs[0] + 24) as f32, 1148.0, OVERLAY1);
    sub(t, c, "per slot", (xs[2] + 24) as f32, 1148.0, OVERLAY1);

    // GPU
    card(c, MX, 1202, cwv, 258);
    label(t, c, "GPU · ADRENO 650", MX + 24, 1238);
    sub(
        t,
        c,
        "GPU BUSY · drm-engine-gpu · max per client",
        (MX + 24) as f32,
        1446.0,
        OVERLAY1,
    );

    // battery
    card(c, MX, 1492, cwv, 196);
    label(t, c, "BATTERY", MX + 24, 1528);

    // system
    card(c, MX, 1720, cwv, 208);
    label(t, c, "SOC", MX + 24, 1756);
    label(t, c, "RAM", xs[1] + 24, 1756);
    label(t, c, "LOAD", xs[2] + 24, 1756);
    label(t, c, "NET", MX + 24, 1908);

    // slots
    card(c, MX, 1960, cwv, 276);
    label(t, c, "SLOTS", MX + 24, 1996);
}

fn uptime(s: u64) -> String {
    let d = s / 86400;
    let h = (s % 86400) / 3600;
    format!("up {d}d {h:02}h")
}

pub fn clock() -> (String, String) {
    let mut t: libc::time_t = 0;
    unsafe {
        libc::time(&mut t);
    }
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe {
        libc::localtime_r(&t, &mut tm);
    }
    let time = format!("{:02}:{:02}:{:02}", tm.tm_hour, tm.tm_min, tm.tm_sec);
    let wd = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
    let mo = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ];
    let w = wd[(tm.tm_wday.clamp(0, 6)) as usize];
    let m = mo[(tm.tm_mon.clamp(0, 11)) as usize];
    (time, format!("{w} {:02} {m}", tm.tm_mday))
}

fn spark(c: &mut Canvas, x: i32, y: i32, w: i32, h: i32, hist: &std::collections::VecDeque<f32>, max: f32) {
    for frac in [0.0f32, 0.5, 1.0] {
        let gy = y + (h as f32 * (1.0 - frac)) as i32;
        c.fill_rect(x, gy, w, 1, SURFACE0);
    }
    let n = hist.len();
    if n < 2 {
        return;
    }
    let max = max.max(0.1);
    let mut prev: Option<(i32, i32)> = None;
    for i in 0..w {
        let pos = (i as f32 / (w - 1) as f32) * (n - 1) as f32;
        let i0 = pos.floor() as usize;
        let i1 = (i0 + 1).min(n - 1);
        let f = pos - i0 as f32;
        let v = hist[i0] * (1.0 - f) + hist[i1] * f;
        let yv = y + h - ((v / max).clamp(0.0, 1.0) * h as f32) as i32;
        let yv = yv.clamp(y, y + h - 1);
        if yv < y + h {
            c.blend_rect(x + i, yv, 1, y + h - yv, MAUVE, 38);
        }
        let gy = yv - 1;
        if let Some((px, py)) = prev {
            let (a, b) = if py < gy { (py, gy) } else { (gy, py) };
            if px == x + i - 1 {
                c.fill_rect(px, a, 1, b - a + 1, MAUVE);
            }
        }
        c.fill_rect(x + i, gy, 1, 4, MAUVE);
        prev = Some((x + i, gy));
    }
    if let Some((px, py)) = prev {
        c.circle(px, py + 1, 5, MAUVE);
    }
}


pub fn live_frame(c: &mut Canvas, base: &Canvas, t: &mut TextEngine, s: &AppState, url: &str) {
    c.copy_from(base);
    let cwv = cw(c);
    let right = (c.w - MX) as f32;
    let (time, date) = clock();

    txt_r(t, c, &time, right, 190.0, 46.0, true, TEXT);
    txt_r(t, c, &date, right, 228.0, 24.0, false, OVERLAY1);

    let live = s.llama.is_some();
    let (st_txt, st_col) = if live { ("LIVE", GREEN) } else { ("NO SERVER", RED) };
    let sw = t.measure("STATUS DASHBOARD", 24.0, false);
    let dot_x = MX as f32 + sw + 18.0;
    c.circle(dot_x as i32 + 6, 221, 6, st_col);
    txt(t, c, st_txt, dot_x + 18.0, 228.0, 24.0, true, st_col);

    // model identity
    if let Some(l) = &s.llama {
        let chip_w = if l.ftype.is_empty() {
            0.0
        } else {
            t.measure(&l.ftype, 24.0, true) + 44.0
        };
        let px = t.fit(&l.model, (cwv as f32) - 330.0 - chip_w, 56.0, 30.0, true);
        let nw = txt(t, c, &l.model, MX as f32, 362.0, px, true, TEXT);
        if !l.ftype.is_empty() {
            let chip_x = MX as f32 + nw + 16.0;
            let tw = t.measure(&l.ftype, 24.0, true);
            c.round_rect(chip_x as i32, 330, (tw + 28.0) as i32, 38, 10, SURFACE0);
            txt(t, c, &l.ftype, chip_x + 14.0, 357.0, 24.0, true, PEACH);
        }
        txt_r(
            t,
            c,
            &format!(
                "ctx {} · {} {}",
                l.n_ctx,
                l.total_slots,
                if l.total_slots == 1 { "slot" } else { "slots" }
            ),
            right,
            362.0,
            26.0,
            false,
            SUBTEXT0,
        );
    } else {
        txt(t, c, "no llama-server", MX as f32, 362.0, 56.0, true, OVERLAY1);
    }

    // hero decode number
    let (val, col, start) = match &s.llama {
        Some(l) => (format!("{:.2}", l.decode), MAUVE, 320.0),
        None => ("0.00".to_string(), OVERLAY1, 240.0),
    };
    let px = t.fit_tight(&val, (cwv - 190) as f32, start, 120.0);
    let nw = t.draw_tight(c, &val, MX as f32, 706.0, px, true, col);
    txt(t, c, "t/s", MX as f32 + nw + 16.0, 706.0, 72.0, false, SUBTEXT0);

    if let Some(l) = &s.llama {
        txt(
            t,
            c,
            &format!("PEAK {:.2} t/s", s.peak),
            MX as f32,
            752.0,
            26.0,
            false,
            SUBTEXT0,
        );
        if l.metrics_ok {
            txt_r(
                t,
                c,
                &format!("AVG {:.2} t/s", s.avg()),
                right,
                752.0,
                26.0,
                false,
                OVERLAY1,
            );
        } else {
            txt_r(t, c, "no /metrics (start with --metrics)", right, 752.0, 22.0, false, PEACH);
        }
    } else {
        txt(
            t,
            c,
            &format!("no server at {url}"),
            MX as f32,
            752.0,
            26.0,
            false,
            OVERLAY1,
        );
    }

    // sparkline
    let max = ((s.peak.max(1.0) * 2.0).ceil() / 2.0).max(0.5);
    txt_r(
        t,
        c,
        &format!("MAX {max:.1} t/s"),
        (c.w - MX - 24) as f32,
        822.0,
        20.0,
        false,
        OVERLAY1,
    );
    spark(c, MX + 24, 844, cwv - 48, 96, &s.hist, max);

    // stat cards
    let c3 = (cwv - 40) / 3;
    let xs = [MX, MX + c3 + 20, MX + 2 * (c3 + 20)];
    if let Some(l) = &s.llama {
        let pv = format!("{:.1}", l.prompt);
        let px = t.fit(&pv, (c3 - 48) as f32, 84.0, 40.0, true);
        txt(t, c, &pv, (xs[0] + 24) as f32, 1108.0, px, true, TEXT);
        let dv = l.deferred.to_string();
        let dpx = t.fit(&dv, (c3 - 48) as f32, 84.0, 40.0, true);
        txt(
            t,
            c,
            &dv,
            (xs[1] + 24) as f32,
            1108.0,
            dpx,
            true,
            if l.deferred > 0 { PEACH } else { TEXT },
        );
        let cv = l.n_ctx.to_string();
        let cpx = t.fit(&cv, (c3 - 48) as f32, 84.0, 40.0, true);
        txt(t, c, &cv, (xs[2] + 24) as f32, 1108.0, cpx, true, TEXT);
        txt(
            t,
            c,
            &format!("{} processing", l.processing),
            (xs[1] + 24) as f32,
            1148.0,
            20.0,
            false,
            OVERLAY1,
        );
    } else {
        for x in xs {
            txt(t, c, "n/a", (x + 24) as f32, 1108.0, 48.0, true, OVERLAY1);
        }
    }

    // GPU
    let g = &s.host;
    let busy = g.gpu_busy.clamp(0.0, 100.0);
    txt(
        t,
        c,
        &format!("{busy:.0}%"),
        (MX + 24) as f32,
        1352.0,
        96.0,
        true,
        tier(busy),
    );
    let mhz = g
        .gpu_mhz
        .map(|m| format!("{m} MHz"))
        .unwrap_or_else(|| "— MHz".into());
    txt_r(t, c, &mhz, right - 24.0, 1298.0, 44.0, false, TEXT);
    let (temp, tcol) = match g.gpu_temp {
        Some(v) => (format!("{v:.1}°C"), temp_tier(v)),
        None => ("—".into(), OVERLAY1),
    };
    txt_r(t, c, &temp, right - 24.0, 1358.0, 44.0, true, tcol);
    c.bar(MX + 24, 1382, cwv - 48, 28, busy, SURFACE0, tier(busy));

    // battery
    let (pct, pcol) = match g.batt_pct {
        Some(p) => (p as f32, battery_tier(p as f32)),
        None => (0.0, OVERLAY1),
    };
    let ptxt = match g.batt_pct {
        Some(p) => format!("{p}%"),
        None => "—".to_string(),
    };
    txt(t, c, &ptxt, (MX + 24) as f32, 1630.0, 88.0, true, pcol);
    let (bs, bc) = match (g.batt_pct.is_some(), g.batt_status.as_str()) {
        (false, _) => ("—", OVERLAY1),
        (_, "Charging") => ("CHARGING", GREEN),
        (_, "Discharging") => ("ON BATTERY", SUBTEXT0),
        (_, "Full") => ("FULL", GREEN),
        _ => ("IDLE", OVERLAY1),
    };
    txt_r(t, c, bs, right - 24.0, 1560.0, 28.0, true, bc);
    if let Some(v) = g.batt_v {
        txt_r(t, c, &format!("{v:.2} V"), right - 24.0, 1608.0, 34.0, false, TEXT);
    }
    if let Some(a) = g.batt_a {
        txt_r(t, c, &format!("{:.2} A", a.abs()), right - 24.0, 1652.0, 34.0, false, TEXT);
    }
    c.bar(MX + 24, 1664, cwv - 48, 12, pct, SURFACE0, pcol);

    // system
    let (cpu, cc) = match g.cpu_temp {
        Some(v) => (format!("{v:.1}°C"), temp_tier(v)),
        None => ("—".into(), OVERLAY1),
    };
    txt(t, c, &cpu, (MX + 24) as f32, 1848.0, 44.0, true, cc);
    let used = g.mem_used_kb as f32 / 1048576.0;
    let total = g.mem_total_kb as f32 / 1048576.0;
    txt(
        t,
        c,
        &format!("{used:.1}/{total:.1}G"),
        (xs[1] + 24) as f32,
        1848.0,
        40.0,
        true,
        TEXT,
    );
    txt(
        t,
        c,
        &format!("{:.2}", g.load.0),
        (xs[2] + 24) as f32,
        1848.0,
        44.0,
        true,
        TEXT,
    );
    txt(
        t,
        c,
        g.ip.as_deref().unwrap_or("—"),
        (MX + 88) as f32,
        1908.0,
        32.0,
        false,
        TEXT,
    );

    // slots
    let total_slots = s.llama.as_ref().map(|l| l.total_slots).unwrap_or(0);
    let busy_slots = s
        .slots
        .iter()
        .filter(|x| x.phase != Phase::Idle)
        .count();
    let more = if s.slots.len() > 2 {
        format!(" · +{} more", s.slots.len() - 2)
    } else {
        String::new()
    };
    txt_r(
        t,
        c,
        &format!("{busy_slots} / {total_slots} BUSY{more}"),
        right - 24.0,
        1996.0,
        24.0,
        true,
        if busy_slots > 0 { GREEN } else { OVERLAY1 },
    );

    if s.llama.is_none() {
        txt(
            t,
            c,
            "no server — start llama-server (slots are on by default)",
            (MX + 24) as f32,
            2072.0,
            26.0,
            false,
            OVERLAY1,
        );
    } else if !s.llama.as_ref().map(|l| l.slots_ok).unwrap_or(false) {
        txt(
            t,
            c,
            "no /slots — start llama-server without --no-slots",
            (MX + 24) as f32,
            2072.0,
            26.0,
            false,
            PEACH,
        );
    } else if s.slots.is_empty() {
        txt(
            t,
            c,
            "no slots reported",
            (MX + 24) as f32,
            2072.0,
            26.0,
            false,
            OVERLAY1,
        );
    } else {
        for (i, sl) in s.slots.iter().take(2).enumerate() {
            slot_row(c, t, sl, MX + 24, 2020 + i as i32 * 98, cwv - 48);
        }
    }

    // footer
    txt(
        t,
        c,
        &format!("{url} · {}", uptime(g.uptime_s)),
        MX as f32,
        2308.0,
        24.0,
        false,
        OVERLAY1,
    );
    txt_r(t, c, &format!("kebab-dash 0.1  ·  {time}"), right, 2308.0, 24.0, false, OVERLAY1);
}

fn kfmt(n: u64) -> String {
    if n >= 10_000 {
        format!("{}k", n / 1024)
    } else {
        n.to_string()
    }
}

fn slot_row(c: &mut Canvas, t: &mut TextEngine, sl: &crate::state::SlotView, x: i32, y: i32, w: i32) {
    let (phase, pcol) = match sl.phase {
        Phase::Gen => ("GEN", GREEN),
        Phase::Prompt => ("PROMPT", PEACH),
        Phase::Idle => ("IDLE", OVERLAY1),
    };
    txt(t, c, &format!("#{}", sl.id), x as f32, (y + 34) as f32, 30.0, true, MAUVE);
    let chipw = t.measure(phase, 20.0, true);
    c.round_rect(x + 56, y + 10, (chipw + 20.0) as i32, 30, 8, SURFACE0);
    txt(t, c, phase, (x + 66) as f32, (y + 34) as f32, 20.0, true, pcol);

    if sl.phase != Phase::Idle {
        txt(
            t,
            c,
            &format!("{} tok", sl.gen),
            (x + 200) as f32,
            (y + 34) as f32,
            26.0,
            false,
            TEXT,
        );
    }
    let rate = sl
        .tps
        .map(|v| format!("{v:.2} t/s"))
        .unwrap_or_else(|| "— t/s".into());
    txt_r(
        t,
        c,
        &rate,
        (x + w - 230) as f32,
        (y + 34) as f32,
        28.0,
        true,
        if sl.phase == Phase::Idle { OVERLAY1 } else { GREEN },
    );
    txt_r(
        t,
        c,
        &format!("ctx {}/{}", kfmt(sl.ctx_used), kfmt(sl.ctx_total)),
        (x + w) as f32,
        (y + 34) as f32,
        22.0,
        false,
        SUBTEXT0,
    );

    if sl.phase != Phase::Idle {
        let pct = if sl.prompt_total > 0 {
            sl.prompt_done as f32 / sl.prompt_total as f32 * 100.0
        } else {
            100.0
        };
        c.bar(x, y + 54, w, 8, pct, SURFACE0, MAUVE);
        if sl.prompt_total > 0 {
            txt(
                t,
                c,
                &format!("prompt {}/{}", sl.prompt_done, sl.prompt_total),
                x as f32,
                (y + 86) as f32,
                20.0,
                false,
                OVERLAY1,
            );
        }
    }
}
