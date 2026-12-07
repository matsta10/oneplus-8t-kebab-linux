//! Direct /dev/fb0 output. The console VT is switched to KD_GRAPHICS so
//! fbcon stops painting; every frame is blitted from our own buffer,
//! honouring the framebuffer's (padded) line stride.
//!
//! This is deliberately smaller than a DRM/KMS client: msmdrmfb already
//! owns the CRTC, the format is XRGB8888, and at 1 Hz a 10 MB memcpy is
//! cheaper than an atomic modeset.

use std::fs::{File, OpenOptions};
use std::os::unix::io::AsRawFd;
use std::path::Path;
use std::ptr;
use std::sync::atomic::Ordering;

use crate::canvas::Canvas;
use crate::signals;

const FBIOGET_VSCREENINFO: libc::c_ulong = 0x4600;
const FBIOGET_FSCREENINFO: libc::c_ulong = 0x4602;
const KDSETMODE: libc::c_ulong = 0x4b3a;
const KD_TEXT: libc::c_int = 0x00;
const KD_GRAPHICS: libc::c_int = 0x01;
const VT_GETSTATE: libc::c_ulong = 0x5603;
const VT_SETMODE: libc::c_ulong = 0x5602;
const VT_RELDISP: libc::c_ulong = 0x5605;
const VT_ACTIVATE: libc::c_ulong = 0x5606;
const VT_AUTO: u8 = 0;
const VT_PROCESS: u8 = 1;

#[repr(C)]
#[derive(Clone, Copy)]
struct VtMode {
    mode: u8,
    waitv: u8,
    relsig: i16,
    acqsig: i16,
    frsig: i16,
}

impl Default for VtMode {
    fn default() -> Self {
        unsafe { std::mem::zeroed() }
    }
}

/// VT_PROCESS handshake: the kernel refuses VT_AUTO switches away from a
/// KD_GRAPHICS console (`set_console()` returns -EINVAL), so a dashboard
/// holding KD_GRAPHICS must ask for VT_PROCESS and ack release requests.
fn install_vt_signals() {
    unsafe {
        libc::signal(libc::SIGUSR1, vt_release as libc::sighandler_t);
        libc::signal(libc::SIGUSR2, vt_acquire as libc::sighandler_t);
    }
}

extern "C" fn vt_release(_: libc::c_int) {
    let fd = signals::TTY_FD.load(Ordering::Relaxed);
    if fd >= 0 {
        unsafe {
            libc::ioctl(fd, KDSETMODE, KD_TEXT as libc::c_int);
            libc::ioctl(fd, VT_RELDISP, 1 as libc::c_int);
        }
    }
    signals::VT_PAUSED.store(true, Ordering::Relaxed);
    signals::VT_DIRTY.store(true, Ordering::Relaxed);
}

extern "C" fn vt_acquire(_: libc::c_int) {
    let fd = signals::TTY_FD.load(Ordering::Relaxed);
    if fd >= 0 {
        unsafe {
            libc::ioctl(fd, KDSETMODE, KD_GRAPHICS as libc::c_int);
        }
    }
    signals::VT_PAUSED.store(false, Ordering::Relaxed);
    signals::VT_DIRTY.store(true, Ordering::Relaxed);
}

fn set_vt_mode(fd: libc::c_int, mode: u8) -> bool {
    let mut m = VtMode {
        mode,
        waitv: 0,
        relsig: if mode == VT_PROCESS {
            libc::SIGUSR1 as i16
        } else {
            0
        },
        acqsig: if mode == VT_PROCESS {
            libc::SIGUSR2 as i16
        } else {
            0
        },
        frsig: 0,
    };
    unsafe { libc::ioctl(fd, VT_SETMODE, &mut m as *mut VtMode) >= 0 }
}

/// Restore VT_AUTO + KD_TEXT without a Framebuffer instance. Used by
/// `--reset-vt` as systemd ExecStopPost, including after a SIGKILL.
pub fn reset_vt(tty_path: &Path) -> Result<(), String> {
    let tty = OpenOptions::new()
        .read(true)
        .write(true)
        .open(tty_path)
        .map_err(|e| format!("open {}: {e}", tty_path.display()))?;
    let fd = tty.as_raw_fd();
    unsafe {
        libc::ioctl(fd, KDSETMODE, KD_TEXT as libc::c_int);
    }
    if !set_vt_mode(fd, VT_AUTO) {
        return Err(format!(
            "VT_SETMODE VT_AUTO on {}: {}",
            tty_path.display(),
            std::io::Error::last_os_error()
        ));
    }
    Ok(())
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Bitfield {
    offset: u32,
    length: u32,
    msb_right: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
struct FbVar {
    xres: u32,
    yres: u32,
    xres_virtual: u32,
    yres_virtual: u32,
    xoffset: u32,
    yoffset: u32,
    bits_per_pixel: u32,
    grayscale: u32,
    red: Bitfield,
    green: Bitfield,
    blue: Bitfield,
    transp: Bitfield,
    nonstd: u32,
    activate: u32,
    height: u32,
    width: u32,
    accel_flags: u32,
    pixclock: u32,
    left_margin: u32,
    right_margin: u32,
    upper_margin: u32,
    lower_margin: u32,
    hsync_len: u32,
    vsync_len: u32,
    sync: u32,
    vmode: u32,
    rotate: u32,
    colorspace: u32,
    reserved: [u32; 4],
}

impl Default for FbVar {
    fn default() -> Self {
        unsafe { std::mem::zeroed() }
    }
}

#[repr(C)]
#[derive(Clone, Copy)]
struct FbFix {
    id: [u8; 16],
    smem_start: libc::c_ulong,
    smem_len: u32,
    type_: u32,
    type_aux: u32,
    visual: u32,
    xpanstep: u16,
    ypanstep: u16,
    ywrapstep: u16,
    line_length: u32,
    mmio_start: libc::c_ulong,
    mmio_len: u32,
    accel: u32,
    capabilities: u16,
    reserved: [u16; 2],
}

impl Default for FbFix {
    fn default() -> Self {
        unsafe { std::mem::zeroed() }
    }
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct VtStat {
    v_active: u16,
    v_signal: u16,
    v_state: u16,
}

pub struct Framebuffer {
    tty: File,
    _fb: File,
    map: *mut u8,
    len: usize,
    line_len: usize,
    w: i32,
    h: i32,
    vt: i32,
    graphics: bool,
    frame: Vec<u8>,
}

impl Framebuffer {
    pub fn open(tty_path: &Path, fb_path: &Path) -> Result<Self, String> {
        let tty = OpenOptions::new()
            .read(true)
            .write(true)
            .open(tty_path)
            .map_err(|e| format!("open {}: {e}", tty_path.display()))?;
        let vt = vt_number(tty_path);

        install_vt_signals();
        signals::TTY_FD.store(tty.as_raw_fd(), Ordering::Relaxed);
        if !set_vt_mode(tty.as_raw_fd(), VT_PROCESS) {
            signals::TTY_FD.store(-1, Ordering::Relaxed);
            return Err(format!(
                "VT_SETMODE VT_PROCESS on {}: {}",
                tty_path.display(),
                std::io::Error::last_os_error()
            ));
        }
        if unsafe { libc::ioctl(tty.as_raw_fd(), KDSETMODE, KD_GRAPHICS as libc::c_int) } < 0 {
            set_vt_mode(tty.as_raw_fd(), VT_AUTO);
            signals::TTY_FD.store(-1, Ordering::Relaxed);
            return Err(format!(
                "KDSETMODE KD_GRAPHICS on {}: {}",
                tty_path.display(),
                std::io::Error::last_os_error()
            ));
        }

        let fb = match OpenOptions::new().read(true).write(true).open(fb_path) {
            Ok(f) => f,
            Err(e) => {
                unsafe { libc::ioctl(tty.as_raw_fd(), KDSETMODE, KD_TEXT as libc::c_int) };
                set_vt_mode(tty.as_raw_fd(), VT_AUTO);
                signals::TTY_FD.store(-1, Ordering::Relaxed);
                return Err(format!("open {}: {e}", fb_path.display()));
            }
        };

        let mut var = FbVar::default();
        if unsafe { libc::ioctl(fb.as_raw_fd(), FBIOGET_VSCREENINFO, &mut var as *mut FbVar) } < 0 {
            unsafe { libc::ioctl(tty.as_raw_fd(), KDSETMODE, KD_TEXT as libc::c_int) };
            return Err(format!(
                "FBIOGET_VSCREENINFO: {}",
                std::io::Error::last_os_error()
            ));
        }
        let mut fix = FbFix::default();
        if unsafe { libc::ioctl(fb.as_raw_fd(), FBIOGET_FSCREENINFO, &mut fix as *mut FbFix) } < 0 {
            unsafe { libc::ioctl(tty.as_raw_fd(), KDSETMODE, KD_TEXT as libc::c_int) };
            return Err(format!(
                "FBIOGET_FSCREENINFO: {}",
                std::io::Error::last_os_error()
            ));
        }

        if var.bits_per_pixel != 32 {
            unsafe { libc::ioctl(tty.as_raw_fd(), KDSETMODE, KD_TEXT as libc::c_int) };
            return Err(format!("unsupported fb depth: {}bpp", var.bits_per_pixel));
        }
        if var.red.offset != 16 || var.green.offset != 8 || var.blue.offset != 0 {
            unsafe { libc::ioctl(tty.as_raw_fd(), KDSETMODE, KD_TEXT as libc::c_int) };
            return Err("unsupported fb pixel format (want XRGB8888)".into());
        }
        let len = fix.smem_len as usize;
        let map = unsafe {
            libc::mmap(
                ptr::null_mut(),
                len,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_SHARED,
                fb.as_raw_fd(),
                0,
            )
        };
        if map == libc::MAP_FAILED {
            unsafe { libc::ioctl(tty.as_raw_fd(), KDSETMODE, KD_TEXT as libc::c_int) };
            return Err(format!("mmap fb: {}", std::io::Error::last_os_error()));
        }

        Ok(Self {
            tty,
            _fb: fb,
            map: map as *mut u8,
            len,
            line_len: fix.line_length as usize,
            w: var.xres as i32,
            h: var.yres as i32,
            vt,
            graphics: true,
            frame: Vec::new(),
        })
    }

    pub fn size(&self) -> (i32, i32) {
        (self.w, self.h)
    }

    pub fn activate(&self) {
        if self.vt > 0 && !self.is_active() {
            unsafe {
                libc::ioctl(self.tty.as_raw_fd(), VT_ACTIVATE, self.vt as libc::c_int);
            }
        }
    }

    fn is_active(&self) -> bool {
        if self.vt <= 0 {
            return true;
        }
        let mut st = VtStat::default();
        if unsafe {
            libc::ioctl(
                self.tty.as_raw_fd(),
                VT_GETSTATE,
                &mut st as *mut VtStat,
            )
        } < 0
        {
            return true;
        }
        st.v_active as i32 == self.vt
    }

    pub fn present(&mut self, canvas: &Canvas) -> Result<(), String> {
        if canvas.w != self.w || canvas.h != self.h {
            return Err(format!(
                "canvas {}x{} does not match fb {}x{}",
                canvas.w, canvas.h, self.w, self.h
            ));
        }
        if !self.is_active() {
            return Ok(());
        }
        let stride_px = self.line_len / 4;
        if stride_px < self.w as usize || self.line_len * self.h as usize > self.len {
            return Err("fb geometry/stride mismatch".into());
        }
        // ponytail: pwrite, not the mmap. msmdrmfb drives a command-mode DSI
        // panel that only refreshes on fbdev damage, and only write() marks
        // damage; stores through the mmap never reach the glass.
        let row = self.line_len;
        self.frame.resize(row * self.h as usize, 0);
        for y in 0..self.h as usize {
            let src = &canvas.px[y * self.w as usize..(y + 1) * self.w as usize];
            let dst = &mut self.frame[y * row..y * row + self.w as usize * 4];
            // u32 XRGB8888 in native (LE) order == fb byte order
            let bytes = unsafe { std::slice::from_raw_parts(src.as_ptr() as *const u8, src.len() * 4) };
            dst.copy_from_slice(bytes);
        }
        let n = unsafe {
            libc::pwrite(
                self._fb.as_raw_fd(),
                self.frame.as_ptr() as *const libc::c_void,
                self.frame.len(),
                0,
            )
        };
        if n < 0 {
            return Err(format!("write fb: {}", std::io::Error::last_os_error()));
        }
        Ok(())
    }
}

impl Drop for Framebuffer {
    fn drop(&mut self) {
        set_vt_mode(self.tty.as_raw_fd(), VT_AUTO);
        signals::TTY_FD.store(-1, Ordering::Relaxed);
        if self.graphics {
            unsafe {
                libc::ioctl(self.tty.as_raw_fd(), KDSETMODE, KD_TEXT as libc::c_int);
            }
            self.graphics = false;
        }
        if !self.map.is_null() {
            unsafe {
                libc::munmap(self.map as *mut libc::c_void, self.len);
            }
            self.map = ptr::null_mut();
        }
    }
}

fn vt_number(path: &Path) -> i32 {
    let s = path.to_string_lossy();
    let digits: String = s.chars().filter(|c| c.is_ascii_digit()).collect();
    digits.parse().unwrap_or(0)
}
