//! llama-server HTTP client: /props for identity, /metrics for the
//! instantaneous gauges (the handler resets its bucket on every scrape,
//! so a 1 Hz poll is the averaging window), /slots for per-slot state.

use std::collections::HashMap;

use serde_json::Value;

use crate::http;

#[derive(Clone)]
pub struct SlotSnap {
    pub id: u64,
    pub task: i64,
    pub processing: bool,
    pub prompt_done: u64,
    pub prompt_total: u64,
    pub gen: u64,
    pub ctx_total: u64,
}

pub struct LlamaSnap {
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
    pub slots: Vec<SlotSnap>,
}

pub fn fetch(base: &str) -> Option<LlamaSnap> {
    let base = base.trim_end_matches('/');
    let props_txt = http::get(&format!("{base}/props"))?;
    let props: Value = serde_json::from_str(&props_txt).ok()?;

    let metrics_txt = http::get(&format!("{base}/metrics")).unwrap_or_default();
    let slots_txt = http::get(&format!("{base}/slots")).unwrap_or_default();

    let model = props["model_alias"]
        .as_str()
        .filter(|s| !s.is_empty())
        .map(str::to_string)
        .or_else(|| {
            props["model_path"]
                .as_str()
                .map(|p| p.rsplit('/').next().unwrap_or(p).to_string())
        })
        .unwrap_or_else(|| "(unknown)".into());
    let ftype = props["model_ftype"].as_str().unwrap_or("").to_string();
    let n_ctx = props["default_generation_settings"]["n_ctx"]
        .as_u64()
        .or_else(|| props["n_ctx"].as_u64())
        .unwrap_or(0);
    let total_slots = props["total_slots"].as_u64().unwrap_or(0) as u32;

    let mut metrics = HashMap::new();
    let mut metrics_ok = false;
    for line in metrics_txt.lines() {
        if line.starts_with('#') || line.trim().is_empty() {
            continue;
        }
        let mut it = line.split_whitespace();
        if let (Some(k), Some(v)) = (it.next(), it.next()) {
            if let Ok(v) = v.parse::<f64>() {
                metrics.insert(k, v);
                metrics_ok = true;
            }
        }
    }

    let slots = parse_slots(&slots_txt);
    let slots_ok = !slots_txt.trim().is_empty() && slots_txt.trim_start().starts_with('[');

    Some(LlamaSnap {
        model,
        ftype,
        n_ctx,
        total_slots,
        decode: mval(&metrics, "llamacpp:predicted_tokens_seconds") as f32,
        prompt: mval(&metrics, "llamacpp:prompt_tokens_seconds") as f32,
        deferred: mval(&metrics, "llamacpp:requests_deferred").max(0.0) as u32,
        processing: mval(&metrics, "llamacpp:requests_processing").max(0.0) as u32,
        metrics_ok,
        slots_ok,
        slots,
    })
}

/// `urls` is a comma-separated list. Show the server that is busy right now;
/// when none is, stay on the last busy one (`last` is its index).
// ponytail: polls every server each tick; fine for 2-3 local servers.
pub fn fetch_any(urls: &str, last: &mut usize) -> (Option<LlamaSnap>, String) {
    let list: Vec<&str> = urls.split(',').map(str::trim).filter(|u| !u.is_empty()).collect();
    let snaps: Vec<Option<LlamaSnap>> = list.iter().map(|u| fetch(u)).collect();
    let busy = snaps.iter().position(|s| {
        s.as_ref().is_some_and(|s| s.processing > 0 || s.slots.iter().any(|sl| sl.processing))
    });
    if let Some(i) = busy {
        *last = i;
    } else if snaps.get(*last).is_none_or(|s| s.is_none()) {
        *last = snaps.iter().position(|s| s.is_some()).unwrap_or(0);
    }
    let url = list.get(*last).copied().unwrap_or("").to_string();
    let snap = snaps.into_iter().nth(*last).flatten();
    (snap, url)
}

fn mval(m: &HashMap<&str, f64>, key: &str) -> f64 {
    m.get(key).copied().unwrap_or(0.0)
}

fn parse_slots(txt: &str) -> Vec<SlotSnap> {
    let Ok(v) = serde_json::from_str::<Value>(txt) else {
        return Vec::new();
    };
    let Some(arr) = v.as_array() else {
        return Vec::new();
    };
    arr.iter()
        .map(|s| SlotSnap {
            id: s["id"].as_u64().unwrap_or(0),
            task: s["id_task"].as_i64().unwrap_or(-1),
            processing: s["is_processing"].as_bool().unwrap_or(false),
            prompt_done: s["n_prompt_tokens_processed"].as_u64().unwrap_or(0),
            prompt_total: s["n_prompt_tokens"].as_u64().unwrap_or(0),
            gen: s["next_token"][0]["n_decoded"].as_u64().unwrap_or(0),
            ctx_total: s["n_ctx"].as_u64().unwrap_or(0),
        })
        .collect()
}
