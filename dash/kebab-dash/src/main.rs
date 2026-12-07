//! kebab-dash: a 1080x2400 portrait dashboard for the OnePlus 8T.
//!
//! Renders directly to /dev/fb0 at 1 Hz. Data: llama-server /props,
//! /metrics and /slots; Adreno 650 clock/busy/temp; battery, RAM, IP.

mod canvas;
mod demo;
mod font;
mod host;
mod http;
mod llama;
mod render;
mod signals;
mod state;
mod theme;

#[cfg(target_os = "linux")]
mod fb;

use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};

use canvas::Canvas;
use font::TextEngine;
use host::Host;
use state::AppState;

type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;

struct Args {
    llama_url: String,
    snapshot: Option<PathBuf>,
    demo: bool,
    once: bool,
    hold: u64,
    tick: f64,
    tty: PathBuf,
    fb: PathBuf,
    activate: bool,
    bench: Option<u32>,
    record: Option<u32>,
    prefix: PathBuf,
    reset_vt: bool,
}

impl Default for Args {
    fn default() -> Self {
        Self {
            llama_url: std::env::var("LLAMA_URL").unwrap_or_else(|_| "http://127.0.0.1:8080".into()),
            snapshot: None,
            demo: false,
            once: false,
            hold: 0,
            tick: 1.0,
            tty: PathBuf::from(std::env::var("KEBAB_TTY").unwrap_or_else(|_| "/dev/tty1".into())),
            fb: PathBuf::from(std::env::var("KEBAB_FB").unwrap_or_else(|_| "/dev/fb0".into())),
            activate: false,
            bench: None,
            record: None,
            prefix: PathBuf::from("/tmp/kebab-frame"),
            reset_vt: false,
        }
    }
}

fn usage() -> &'static str {
    "kebab-dash - full-screen dashboard for the OnePlus 8T

USAGE:
  kebab-dash [OPTIONS]

OPTIONS:
  --llama-url URL   llama-server base URL   [env LLAMA_URL, default http://127.0.0.1:8080]
  --snapshot PATH   render one frame to a PNG and exit (no framebuffer access)
  --demo            use built-in demo data (with --snapshot: full history)
  --once            draw one frame to the panel, then exit
  --hold SECS       keep one frame on screen for SECS (implies --once)
  --bench N         render N frames off-screen, print ms/frame, exit
  --record N        run the live loop headless for N frames, writing PNGs
  --prefix PATH     PNG prefix for --record [default /tmp/kebab-frame]
  --reset-vt        restore VT_AUTO + KD_TEXT on the tty and exit (systemd ExecStopPost)
  --tick SECS       refresh interval [default 1.0; keep 1.0 for /metrics]
  --tty PATH        console VT to put in graphics mode [default /dev/tty1]
  --fb PATH         framebuffer device [default /dev/fb0]
  --activate        switch to the configured VT at startup
  -h, --help        print this help
  -V, --version     print version"
}

fn parse() -> std::result::Result<Option<Args>, String> {
    let mut a = Args::default();
    let mut it = std::env::args().skip(1);
    while let Some(arg) = it.next() {
        let (key, inline) = match arg.split_once('=') {
            Some((k, v)) => (k.to_string(), Some(v.to_string())),
            None => (arg.clone(), None),
        };
        let mut val = |flag: &str| -> std::result::Result<String, String> {
            inline
                .clone()
                .or_else(|| it.next())
                .ok_or_else(|| format!("{flag} needs a value"))
        };
        match key.as_str() {
            "--llama-url" => a.llama_url = val("--llama-url")?,
            "--snapshot" => a.snapshot = Some(PathBuf::from(val("--snapshot")?)),
            "--tty" => a.tty = PathBuf::from(val("--tty")?),
            "--fb" => a.fb = PathBuf::from(val("--fb")?),
            "--hold" => {
                a.hold = val("--hold")?
                    .parse()
                    .map_err(|_| "--hold needs an integer".to_string())?
            }
            "--tick" => {
                a.tick = val("--tick")?
                    .parse()
                    .map_err(|_| "--tick needs a number".to_string())?
            }
            "--bench" => {
                a.bench = Some(
                    val("--bench")?
                        .parse()
                        .map_err(|_| "--bench needs an integer".to_string())?,
                )
            }
            "--record" => {
                a.record = Some(
                    val("--record")?
                        .parse()
                        .map_err(|_| "--record needs an integer".to_string())?,
                )
            }
            "--prefix" => a.prefix = PathBuf::from(val("--prefix")?),
            "--demo" => a.demo = true,
            "--once" => a.once = true,
            "--activate" => a.activate = true,
            "--reset-vt" => a.reset_vt = true,
            "-h" | "--help" => {
                println!("{}", usage());
                return Ok(None);
            }
            "-V" | "--version" => {
                println!("kebab-dash {}", env!("CARGO_PKG_VERSION"));
                return Ok(None);
            }
            other => return Err(format!("unknown option {other}")),
        }
    }
    Ok(Some(a))
}

fn main() {
    match parse() {
        Ok(Some(args)) => {
            if let Err(e) = run(args) {
                eprintln!("kebab-dash: {e}");
                std::process::exit(1);
            }
        }
        Ok(None) => {}
        Err(e) => {
            eprintln!("kebab-dash: {e}\n\n{}", usage());
            std::process::exit(2);
        }
    }
}

fn sleep_interruptible(d: Duration) {
    let end = Instant::now() + d;
    while Instant::now() < end {
        if signals::STOP.load(Ordering::Relaxed)
            || signals::VT_DIRTY.load(Ordering::Relaxed)
        {
            return;
        }
        let left = end.saturating_duration_since(Instant::now());
        std::thread::sleep(left.min(Duration::from_millis(100)));
    }
}

fn run(args: Args) -> Result<()> {
    signals::install();

    #[cfg(target_os = "linux")]
    if args.reset_vt {
        fb::reset_vt(&args.tty).map_err(|e| -> Box<dyn std::error::Error + Send + Sync> { e.into() })?;
        return Ok(());
    }
    #[cfg(not(target_os = "linux"))]
    if args.reset_vt {
        return Err("--reset-vt is Linux-only".into());
    }

    #[cfg(target_os = "linux")]
    let mut fbdev = if args.snapshot.is_none() && args.bench.is_none() && args.record.is_none() {
        let f = fb::Framebuffer::open(&args.tty, &args.fb)?;
        if args.activate {
            f.activate();
        }
        Some(f)
    } else {
        None
    };

    #[cfg(target_os = "linux")]
    let (w, h) = match &fbdev {
        Some(f) => f.size(),
        None => (1080, 2400),
    };
    #[cfg(not(target_os = "linux"))]
    let (w, h) = (1080, 2400);

    let mut text = TextEngine::new();
    let mut canvas = Canvas::new(w, h, theme::CRUST);
    let mut base = Canvas::new(w, h, theme::CRUST);
    render::static_frame(&mut base, &mut text);

    let mut host = Host::new();

    if let Some(n) = args.bench {
        let mut st = demo::state();
        let t0 = Instant::now();
        for i in 0..n {
            demo::advance(&mut st, i as u64);
            render::live_frame(&mut canvas, &base, &mut text, &st, &args.llama_url);
        }
        let dt = t0.elapsed();
        println!(
            "{n} frames in {:.0} ms ({:.2} ms/frame, {:.0} fps)",
            dt.as_secs_f64() * 1000.0,
            dt.as_secs_f64() * 1000.0 / n as f64,
            n as f64 / dt.as_secs_f64()
        );
        return Ok(());
    }

    if let Some(path) = &args.snapshot {
        let st = if args.demo {
            demo::state()
        } else {
            let mut st = AppState::new();
            let (l, _) = llama::fetch_any(&args.llama_url, &mut 0);
            let hs = host.sample();
            st.ingest(l, hs, Instant::now());
            st
        };
        render::live_frame(&mut canvas, &base, &mut text, &st, &args.llama_url);
        canvas.write_png(path)?;
        println!("wrote {} ({}x{})", path.display(), w, h);
        return Ok(());
    }

    let mut st = if args.demo { demo::state() } else { AppState::new() };
    let mut step = 0u64;
    let mut cur = 0usize;
    let mut shown_url = args.llama_url.split(',').next().unwrap_or("").trim().to_string();
    let mut next = Instant::now();

    loop {
        if signals::STOP.load(Ordering::Relaxed) {
            break;
        }
        if signals::VT_PAUSED.load(Ordering::Relaxed) {
            std::thread::sleep(Duration::from_millis(100));
            continue;
        }
        signals::VT_DIRTY.store(false, Ordering::Relaxed);
        let now = Instant::now();
        if args.demo {
            demo::advance(&mut st, step);
        } else {
            let (l, u) = llama::fetch_any(&args.llama_url, &mut cur);
            shown_url = u;
            let hs = host.sample();
            st.ingest(l, hs, now);
        }
        render::live_frame(&mut canvas, &base, &mut text, &st, &shown_url);

        #[cfg(target_os = "linux")]
        if let Some(f) = &mut fbdev {
            f.present(&canvas)?;
        }

        if let Some(n) = args.record {
            if step < n as u64 {
                let path = PathBuf::from(format!("{}-{step:03}.png", args.prefix.display()));
                canvas.write_png(&path)?;
                println!("{}", path.display());
            }
            if step + 1 >= n as u64 {
                break;
            }
        }

        if args.once || args.hold > 0 {
            sleep_interruptible(Duration::from_secs(args.hold));
            break;
        }

        step += 1;
        next = next.max(Instant::now()) + Duration::from_secs_f64(args.tick.max(0.2));
        sleep_interruptible(next.saturating_duration_since(Instant::now()));
    }

    Ok(())
}
