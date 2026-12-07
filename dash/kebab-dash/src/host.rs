//! Host sensors: Adreno clock/busy/temperature, CPU thermal zones,
//! battery, RAM, load, uptime and the wlp1s0 IPv4 address.
//!
//! All sources are the ones validated in research/adreno-llama/side/screen.md:
//! devfreq for the clock, thermal_zone types for temperatures, drm-engine-gpu
//! deltas from /proc/<pid>/fdinfo for busy (max per client, then summed).

use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Instant;

use std::str::FromStr;

#[derive(Default, Clone)]
pub struct HostSnap {
    pub gpu_mhz: Option<u32>,
    pub gpu_temp: Option<f32>,
    pub gpu_busy: f32,
    pub cpu_temp: Option<f32>,
    pub batt_temp: Option<f32>,
    pub batt_pct: Option<u32>,
    pub batt_status: String,
    pub batt_v: Option<f32>,
    pub batt_a: Option<f32>,
    pub mem_used_kb: u64,
    pub mem_total_kb: u64,
    pub load: (f32, f32, f32),
    pub ip: Option<String>,
    pub uptime_s: u64,
}

pub struct Host {
    gpu_zones: Vec<PathBuf>,
    cpu_zones: Vec<PathBuf>,
    batt_zone: Option<PathBuf>,
    devfreq: Option<PathBuf>,
    battery: Option<PathBuf>,
    busy: GpuBusy,
    slow_n: u32,
    slow: Slow,
}

#[derive(Default)]
struct Slow {
    gpu_temp: Option<f32>,
    cpu_temp: Option<f32>,
    batt_temp: Option<f32>,
    batt_pct: Option<u32>,
    batt_status: String,
    batt_v: Option<f32>,
    batt_a: Option<f32>,
    ip: Option<String>,
}

impl Host {
    pub fn new() -> Self {
        let mut gpu_zones = Vec::new();
        let mut cpu_zones = Vec::new();
        let mut batt_zone = None;
        if let Ok(rd) = fs::read_dir("/sys/class/thermal") {
            for e in rd.flatten() {
                let name = e.file_name();
                if !name.to_string_lossy().starts_with("thermal_zone") {
                    continue;
                }
                let p = e.path();
                let ty = read_str(&p.join("type")).unwrap_or_default();
                if ty.contains("gpu") {
                    gpu_zones.push(p);
                } else if ty.starts_with("cpu") || ty.starts_with("cluster") {
                    cpu_zones.push(p);
                } else if ty == "bq28z610-0" {
                    batt_zone = Some(p);
                }
            }
        }

        let mut devfreq = None;
        let fixed = PathBuf::from("/sys/class/devfreq/3d00000.gpu");
        if fixed.join("cur_freq").exists() {
            devfreq = Some(fixed);
        } else if let Ok(rd) = fs::read_dir("/sys/class/devfreq") {
            for e in rd.flatten() {
                let p = e.path();
                let name = read_str(&p.join("name")).unwrap_or_default();
                if name.contains("gpu") || name.contains("adreno") {
                    devfreq = Some(p);
                    break;
                }
            }
        }

        let mut battery = None;
        let fixed = PathBuf::from("/sys/class/power_supply/bq28z610-0");
        if fixed.join("capacity").exists() {
            battery = Some(fixed);
        } else if let Ok(rd) = fs::read_dir("/sys/class/power_supply") {
            for e in rd.flatten() {
                let p = e.path();
                if read_str(&p.join("type")).as_deref() == Some("Battery") {
                    battery = Some(p);
                    break;
                }
            }
        }

        Self {
            gpu_zones,
            cpu_zones,
            batt_zone,
            devfreq,
            battery,
            busy: GpuBusy::default(),
            slow_n: 0,
            slow: Slow::default(),
        }
    }

    pub fn sample(&mut self) -> HostSnap {
        let mut s = HostSnap::default();

        if let Some(d) = &self.devfreq {
            if let Some(f) = read_num::<u64>(&d.join("cur_freq")) {
                s.gpu_mhz = Some((f / 1_000_000) as u32);
            }
        }
        if self.slow_n % 5 == 0 {
            self.slow.gpu_temp = max_temp(&self.gpu_zones);
            self.slow.cpu_temp = max_temp(&self.cpu_zones);
            self.slow.batt_temp = self.batt_zone.as_ref().and_then(|z| zone_temp(z));
            if let Some(b) = &self.battery {
                self.slow.batt_pct = read_num::<u32>(&b.join("capacity"));
                self.slow.batt_status = read_str(&b.join("status")).unwrap_or_default();
                self.slow.batt_v =
                    read_num::<i64>(&b.join("voltage_now")).map(|v| v as f32 / 1_000_000.0);
                self.slow.batt_a =
                    read_num::<i64>(&b.join("current_now")).map(|v| v as f32 / 1_000_000.0);
            }
            self.slow.ip = ipv4("wlp1s0");
        }
        self.slow_n = self.slow_n.wrapping_add(1);
        s.gpu_temp = self.slow.gpu_temp;
        s.cpu_temp = self.slow.cpu_temp;
        s.batt_temp = self.slow.batt_temp;
        s.batt_pct = self.slow.batt_pct;
        s.batt_status = self.slow.batt_status.clone();
        s.batt_v = self.slow.batt_v;
        s.batt_a = self.slow.batt_a;
        s.ip = self.slow.ip.clone();

        if let Ok(mem) = fs::read_to_string("/proc/meminfo") {
            let mut avail = 0u64;
            for line in mem.lines() {
                let mut it = line.split_whitespace();
                match it.next() {
                    Some("MemTotal:") => {
                        s.mem_total_kb = it.next().and_then(|v| v.parse().ok()).unwrap_or(0)
                    }
                    Some("MemAvailable:") => {
                        avail = it.next().and_then(|v| v.parse().ok()).unwrap_or(0)
                    }
                    _ => {}
                }
            }
            s.mem_used_kb = s.mem_total_kb.saturating_sub(avail);
        }

        if let Ok(load) = fs::read_to_string("/proc/loadavg") {
            let mut it = load.split_whitespace();
            let a = it.next().and_then(|v| v.parse().ok()).unwrap_or(0.0);
            let b = it.next().and_then(|v| v.parse().ok()).unwrap_or(0.0);
            let c = it.next().and_then(|v| v.parse().ok()).unwrap_or(0.0);
            s.load = (a, b, c);
        }

        if let Ok(up) = fs::read_to_string("/proc/uptime") {
            if let Some(first) = up.split_whitespace().next() {
                s.uptime_s = first.parse::<f64>().unwrap_or(0.0) as u64;
            }
        }

        s.gpu_busy = self.busy.sample();
        s
    }
}

fn read_str(p: &Path) -> Option<String> {
    fs::read_to_string(p).ok().map(|s| s.trim().to_string())
}

fn read_num<T: FromStr>(p: &Path) -> Option<T> {
    read_str(p).and_then(|s| s.parse().ok())
}

fn zone_temp(z: &Path) -> Option<f32> {
    read_num::<i64>(&z.join("temp")).map(|v| v as f32 / 1000.0)
}

fn max_temp(zones: &[PathBuf]) -> Option<f32> {
    zones.iter().filter_map(|z| zone_temp(z)).reduce(f32::max)
}

#[derive(Default)]
struct GpuBusy {
    prev: Option<(Instant, HashMap<u32, u64>)>,
    pct: f32,
    clients: Vec<u32>,
    last_scan: Option<Instant>,
}

impl GpuBusy {
    /// Percentage of wall time the GPU was busy across all llama*
    /// clients since the previous sample. Each client contributes its
    /// max over fdinfo fds (dup'ed fds repeat one per-file_priv
    /// counter), and the per-client deltas are summed and clamped.
    fn sample(&mut self) -> f32 {
        let now = Instant::now();
        let interval = if self.clients.is_empty() { 2.0 } else { 5.0 };
        let due = self
            .last_scan
            .map(|t| now.duration_since(t).as_secs_f32() >= interval)
            .unwrap_or(true);
        if due {
            self.clients = scan_pids();
            self.last_scan = Some(now);
        }
        let cur = read_counters(&self.clients);
        if let Some((t0, prev)) = &self.prev {
            let dt = now.duration_since(*t0).as_nanos().max(1) as f64;
            let mut ns = 0u64;
            for (pid, v) in &cur {
                if let Some(p) = prev.get(pid) {
                    if v >= p {
                        ns += v - p;
                    }
                }
            }
            self.pct = ((ns as f64 / dt) * 100.0).clamp(0.0, 100.0) as f32;
        }
        self.prev = Some((now, cur));
        self.pct
    }
}

fn scan_pids() -> Vec<u32> {
    let mut out = Vec::new();
    let Ok(rd) = fs::read_dir("/proc") else {
        return out;
    };
    for e in rd.flatten() {
        let name = e.file_name();
        let Some(pid) = name.to_str().and_then(|s| s.parse::<u32>().ok()) else {
            continue;
        };
        if let Ok(comm) = fs::read_to_string(format!("/proc/{pid}/comm")) {
            if comm.contains("llama") {
                out.push(pid);
            }
        }
    }
    out
}

fn read_counters(pids: &[u32]) -> HashMap<u32, u64> {
    let mut out = HashMap::new();
    for &pid in pids {
        let Ok(fds) = fs::read_dir(format!("/proc/{pid}/fdinfo")) else {
            continue;
        };
        let mut max = 0u64;
        for fd in fds.flatten() {
            let Ok(txt) = fs::read_to_string(fd.path()) else {
                continue;
            };
            for line in txt.lines() {
                if let Some(rest) = line.strip_prefix("drm-engine-gpu:") {
                    if let Some(v) = rest.split_whitespace().next() {
                        if let Ok(v) = v.parse::<u64>() {
                            max = max.max(v);
                        }
                    }
                }
            }
        }
        if max > 0 {
            out.insert(pid, max);
        }
    }
    out
}

fn ipv4(ifname: &str) -> Option<String> {
    unsafe {
        let mut ifap: *mut libc::ifaddrs = std::ptr::null_mut();
        if libc::getifaddrs(&mut ifap) != 0 {
            return None;
        }
        let mut found = None;
        let mut p = ifap;
        while !p.is_null() {
            let ifa = &*p;
            if !ifa.ifa_addr.is_null() {
                let sa = &*ifa.ifa_addr;
                if sa.sa_family as i32 == libc::AF_INET {
                    let name = std::ffi::CStr::from_ptr(ifa.ifa_name).to_string_lossy();
                    if name == ifname {
                        let sin = &*(ifa.ifa_addr as *const libc::sockaddr_in);
                        let b = sin.sin_addr.s_addr.to_ne_bytes();
                        found = Some(format!("{}.{}.{}.{}", b[0], b[1], b[2], b[3]));
                        break;
                    }
                }
            }
            p = ifa.ifa_next;
        }
        libc::freeifaddrs(ifap);
        found
    }
}
