//! Dashboard state: history, peaks and per-slot rate derivation.

use std::collections::{HashMap, VecDeque};
use std::time::Instant;

use crate::host::HostSnap;
use crate::llama::{LlamaSnap, SlotSnap};

pub const HIST_LEN: usize = 120;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Phase {
    Prompt,
    Gen,
    Idle,
}

pub struct LiveLlama {
    pub model: String,
    pub ftype: String,
    pub n_ctx: u64,
    pub total_slots: u32,
    pub decode: f32,
    pub prompt: f32,
    pub deferred: u32,
    pub processing: u32,
    pub metrics_ok: bool,
    pub slots_ok: bool,
}

pub struct SlotView {
    pub id: u64,
    pub phase: Phase,
    pub prompt_done: u64,
    pub prompt_total: u64,
    pub gen: u64,
    pub ctx_used: u64,
    pub ctx_total: u64,
    pub tps: Option<f32>,
}

struct Track {
    task: i64,
    win_start: Instant,
    win_nd: u64,
    rate: Option<f32>,
}

impl Track {
    fn new(sl: &SlotSnap, now: Instant) -> Self {
        Self {
            task: sl.task,
            win_start: now,
            win_nd: sl.gen,
            rate: None,
        }
    }
}

pub struct AppState {
    pub llama: Option<LiveLlama>,
    pub hist: VecDeque<f32>,
    pub peak: f32,
    pub slots: Vec<SlotView>,
    pub host: HostSnap,
    pub now: Option<Instant>,
    tracks: HashMap<u64, Track>,
}

impl AppState {
    pub fn new() -> Self {
        Self {
            llama: None,
            hist: VecDeque::with_capacity(HIST_LEN),
            peak: 0.0,
            slots: Vec::new(),
            host: HostSnap::default(),
            now: None,
            tracks: HashMap::new(),
        }
    }

    fn push_hist(&mut self, v: f32) {
        if self.hist.len() == HIST_LEN {
            self.hist.pop_front();
        }
        self.hist.push_back(v);
    }

    pub fn seed_history(&mut self, vals: &[f32]) {
        self.hist.clear();
        for &v in vals.iter().rev().take(HIST_LEN).rev() {
            self.hist.push_back(v);
            self.peak = self.peak.max(v);
        }
    }

    pub fn avg(&self) -> f32 {
        if self.hist.is_empty() {
            return 0.0;
        }
        self.hist.iter().sum::<f32>() / self.hist.len() as f32
    }

    pub fn ingest(&mut self, llama: Option<LlamaSnap>, host: HostSnap, now: Instant) {
        self.host = host;
        self.now = Some(now);
        match llama {
            Some(s) => {
                self.push_hist(s.decode);
                self.peak = self.peak.max(s.decode);
                let mut rows = Vec::with_capacity(s.slots.len());
                let mut seen = Vec::with_capacity(s.slots.len());
                for sl in &s.slots {
                    seen.push(sl.id);
                    let ctx_total = if sl.ctx_total > 0 { sl.ctx_total } else { s.n_ctx };
                    let ctx_used = (sl.prompt_done + sl.gen).min(ctx_total.max(1));
                    if !sl.processing {
                        self.tracks.remove(&sl.id);
                        rows.push(SlotView {
                            id: sl.id,
                            phase: Phase::Idle,
                            prompt_done: 0,
                            prompt_total: 0,
                            gen: 0,
                            ctx_used: 0,
                            ctx_total,
                            tps: None,
                        });
                        continue;
                    }
                    if !matches!(self.tracks.get(&sl.id), Some(t) if t.task == sl.task) {
                        self.tracks.insert(sl.id, Track::new(sl, now));
                    }
                    let tr = self.tracks.get_mut(&sl.id).unwrap();
                    let dt = now.duration_since(tr.win_start).as_secs_f32();
                    if dt >= 5.0 {
                        let d = sl.gen.saturating_sub(tr.win_nd);
                        tr.rate = Some(d as f32 / dt);
                        tr.win_start = now;
                        tr.win_nd = sl.gen;
                    }
                    let phase = if sl.gen == 0 && sl.prompt_done < sl.prompt_total {
                        Phase::Prompt
                    } else {
                        Phase::Gen
                    };
                    rows.push(SlotView {
                        id: sl.id,
                        phase,
                        prompt_done: sl.prompt_done,
                        prompt_total: sl.prompt_total,
                        gen: sl.gen,
                        ctx_used,
                        ctx_total,
                        tps: tr.rate,
                    });
                }
                self.tracks.retain(|id, _| seen.contains(id));
                self.slots = rows;
                self.llama = Some(LiveLlama {
                    model: s.model,
                    ftype: s.ftype,
                    n_ctx: s.n_ctx,
                    total_slots: s.total_slots,
                    decode: s.decode,
                    prompt: s.prompt,
                    deferred: s.deferred,
                    processing: s.processing,
                    metrics_ok: s.metrics_ok,
                    slots_ok: s.slots_ok,
                });
            }
            None => {
                self.push_hist(0.0);
                self.llama = None;
                self.slots.clear();
                self.tracks.clear();
            }
        }
    }
}
