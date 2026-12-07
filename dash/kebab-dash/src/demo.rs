//! Deterministic demo data for screenshots and offline UI work.

use crate::host::HostSnap;
use crate::state::{AppState, LiveLlama, Phase, SlotView, HIST_LEN};

pub fn history() -> Vec<f32> {
    (0..HIST_LEN)
        .map(|i| {
            let t = i as f32;
            let base = 1.06 + 0.18 * (t * 0.21).sin() + 0.05 * (t * 0.83).sin();
            let v = if i % 37 < 4 { base * 0.12 } else { base };
            if i == HIST_LEN - 1 {
                1.24
            } else {
                v.max(0.0)
            }
        })
        .collect()
}

pub fn state() -> AppState {
    let mut st = AppState::new();
    st.seed_history(&history());
    st.peak = 1.46;
    st.host = HostSnap {
        gpu_mhz: Some(670),
        gpu_temp: Some(50.5),
        gpu_busy: 82.0,
        cpu_temp: Some(45.5),
        batt_temp: Some(34.6),
        batt_pct: Some(87),
        batt_status: "Discharging".into(),
        batt_v: Some(8.12),
        batt_a: Some(-0.42),
        mem_used_kb: 5_869_568,
        mem_total_kb: 11_690_240,
        load: (1.99, 1.44, 0.76),
        ip: Some("192.0.2.10".into()),
        uptime_s: 88_400,
    };
    st.llama = Some(LiveLlama {
        model: "LFM2.5-8B-A1B".into(),
        ftype: "Q4_0".into(),
        n_ctx: 8192,
        total_slots: 2,
        decode: 1.24,
        prompt: 101.8,
        deferred: 0,
        processing: 1,
        metrics_ok: true,
        slots_ok: true,
    });
    st.slots = vec![
        SlotView {
            id: 0,
            phase: Phase::Gen,
            prompt_done: 128,
            prompt_total: 128,
            gen: 213,
            ctx_used: 341,
            ctx_total: 8192,
            tps: Some(1.24),
        },
        SlotView {
            id: 1,
            phase: Phase::Idle,
            prompt_done: 0,
            prompt_total: 0,
            gen: 0,
            ctx_used: 0,
            ctx_total: 8192,
            tps: None,
        },
    ];
    st
}

/// Cheap animation for `--demo` without a server.
pub fn advance(st: &mut AppState, step: u64) {
    let t = step as f32;
    let v = 1.06 + 0.22 * (t * 0.35).sin() + 0.05 * (t * 1.1).sin();
    if st.hist.len() == HIST_LEN {
        st.hist.pop_front();
    }
    st.hist.push_back(v);
    st.peak = st.peak.max(v);
    if let Some(l) = &mut st.llama {
        l.decode = v;
        l.prompt = 101.8 + 4.0 * (t * 0.09).sin();
        l.processing = 1;
    }
    if let Some(sl) = st.slots.first_mut() {
        sl.gen += (v / 4.0) as u64;
        sl.ctx_used = 128 + sl.gen;
        sl.tps = Some(v);
    }
    st.host.gpu_busy = (70.0 + 22.0 * (t * 0.21).sin()).clamp(0.0, 100.0);
    st.host.gpu_mhz = Some(if t as u64 % 9 < 3 { 587 } else { 670 });
    st.host.gpu_temp = Some(49.0 + 2.5 * (t * 0.13).sin());
    st.host.batt_pct = Some(87);
    st.host.uptime_s += 1;
}

