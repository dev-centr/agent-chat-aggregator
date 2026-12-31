//! Reliable Win32 foreground activation and brief accent pulse glow for single-instance launches.

pub const DEFAULT_PULSE_GLOW_DURATION_MS: u32 = 750;

pub fn pulse_glow_envelope(t: f32) -> f32 {
    if !(t > 0.0) || !(t < 1.0) {
        return 0.0;
    }
    let base = (std::f32::consts::PI * t).sin();
    let swell = 0.85 - 0.15 * (2.0 * std::f32::consts::PI * t).cos();
    (base * swell).clamp(0.0, 1.0)
}

fn lerp_rgb24(a: u32, b: u32, t: f32) -> u32 {
    let u = t.clamp(0.0, 1.0);
    let v = 1.0 - u;
    let r = (((a >> 16) & 0xFF) as f32 * v + ((b >> 16) & 0xFF) as f32 * u + 0.5) as u32;
    let g = (((a >> 8) & 0xFF) as f32 * v + ((b >> 8) & 0xFF) as f32 * u + 0.5) as u32;
    let bl = ((a & 0xFF) as f32 * v + (b & 0xFF) as f32 * u + 0.5) as u32;
    (r << 16) | (g << 8) | bl
}

#[cfg(windows)]
mod win {
    use std::ffi::c_void;
    use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
    use std::time::{Duration, Instant};

    use super::{lerp_rgb24, pulse_glow_envelope, DEFAULT_PULSE_GLOW_DURATION_MS};

    const SW_SHOW: i32 = 5;
    const SW_RESTORE: i32 = 9;
    const SWP_NOSIZE: u32 = 0x0001;
    const SWP_NOMOVE: u32 = 0x0002;
    const SWP_NOZORDER: u32 = 0x0004;
    const SWP_NOACTIVATE: u32 = 0x0010;
    const SWP_SHOWWINDOW: u32 = 0x0040;
    const HWND_TOP: isize = 0;
    const HWND_TOPMOST: isize = -1;
    const HWND_NOTOPMOST: isize = -2;
    const MONITOR_DEFAULTTONULL: u32 = 0;
    const SPI_GETWORKAREA: u32 = 0x0030;
    const SPI_GETCLIENTAREAANIMATION: u32 = 0x1042;
    const DWMWA_EXTENDED_FRAME_BOUNDS: u32 = 9;
    const DWMWA_BORDER_COLOR: u32 = 34;
    const DWMWA_COLOR_DEFAULT: u32 = 0xFFFF_FFFF;
    const WS_EX_LAYERED: u32 = 0x0008_0000;
    const WS_EX_TRANSPARENT: u32 = 0x0000_0020;
    const WS_EX_TOOLWINDOW: u32 = 0x0000_0080;
    const WS_EX_NOACTIVATE: u32 = 0x0800_0000;
    const WS_POPUP: u32 = 0x8000_0000;
    const ULW_ALPHA: u32 = 0x0000_0002;

    static PULSE_GEN: AtomicU64 = AtomicU64::new(0);
    static HALO_REG: AtomicBool = AtomicBool::new(false);

    #[repr(C)]
    #[derive(Clone, Copy, Default)]
    struct Rect { left: i32, top: i32, right: i32, bottom: i32 }
    #[repr(C)]
    struct Point { x: i32, y: i32 }
    #[repr(C)]
    struct Size { cx: i32, cy: i32 }
    #[repr(C)]
    struct BlendFn { op: u8, flags: u8, alpha: u8, fmt: u8 }
    #[repr(C)]
    struct BmiHeader {
        bi_size: u32, bi_width: i32, bi_height: i32, bi_planes: u16, bi_bit_count: u16,
        bi_compression: u32, bi_size_image: u32, bi_x: i32, bi_y: i32, bi_used: u32, bi_imp: u32,
    }
    #[repr(C)]
    struct Bmi { header: BmiHeader, colors: [u32; 1] }
    #[repr(C)]
    struct WndClassExW {
        cb_size: u32, style: u32,
        lpfn_wnd_proc: Option<unsafe extern "system" fn(isize, u32, usize, isize) -> isize>,
        cb_cls_extra: i32, cb_wnd_extra: i32, h_instance: isize, h_icon: isize, h_cursor: isize,
        hbr_background: isize, lpsz_menu_name: *const u16, lpsz_class_name: *const u16, h_icon_sm: isize,
    }

    #[link(name = "user32")]
    extern "system" {
        fn AttachThreadInput(a: u32, b: u32, f: i32) -> i32;
        fn BringWindowToTop(hwnd: isize) -> i32;
        fn CreateWindowExW(ex: u32, cls: *const u16, title: *const u16, st: u32, x: i32, y: i32, w: i32, h: i32, p: isize, m: isize, inst: isize, lp: *mut c_void) -> isize;
        fn DefWindowProcW(hwnd: isize, msg: u32, wp: usize, lp: isize) -> isize;
        fn DestroyWindow(hwnd: isize) -> i32;
        fn GetDpiForWindow(hwnd: isize) -> u32;
        fn GetForegroundWindow() -> isize;
        fn GetWindowRect(hwnd: isize, r: *mut Rect) -> i32;
        fn GetWindowThreadProcessId(hwnd: isize, pid: *mut u32) -> u32;
        fn IsIconic(hwnd: isize) -> i32;
        fn IsWindow(hwnd: isize) -> i32;
        fn IsWindowVisible(hwnd: isize) -> i32;
        fn IsZoomed(hwnd: isize) -> i32;
        fn MonitorFromWindow(hwnd: isize, flags: u32) -> isize;
        fn RegisterClassExW(wc: *const WndClassExW) -> u16;
        fn SetActiveWindow(hwnd: isize) -> isize;
        fn SetForegroundWindow(hwnd: isize) -> i32;
        fn SetWindowPos(hwnd: isize, after: isize, x: i32, y: i32, cx: i32, cy: i32, f: u32) -> i32;
        fn ShowWindow(hwnd: isize, cmd: i32) -> i32;
        fn SystemParametersInfoW(act: u32, p: u32, pv: *mut c_void, ini: u32) -> i32;
        fn UpdateLayeredWindow(h: isize, hd: isize, pd: *const Point, ps: *const Size, hs: isize, pss: *const Point, cr: u32, pb: *const BlendFn, fl: u32) -> i32;
    }
    #[link(name = "kernel32")]
    extern "system" {
        fn GetCurrentThreadId() -> u32;
        fn GetModuleHandleW(name: *const u16) -> isize;
    }
    #[link(name = "gdi32")]
    extern "system" {
        fn CreateCompatibleDC(hdc: isize) -> isize;
        fn CreateDIBSection(hdc: isize, bmi: *const Bmi, u: u32, ppv: *mut *mut c_void, sec: isize, off: u32) -> isize;
        fn DeleteDC(hdc: isize) -> i32;
        fn DeleteObject(obj: isize) -> i32;
        fn SelectObject(hdc: isize, obj: isize) -> isize;
    }
    #[link(name = "dwmapi")]
    extern "system" {
        fn DwmGetWindowAttribute(hwnd: isize, attr: u32, pv: *mut c_void, cb: u32) -> i32;
        fn DwmSetWindowAttribute(hwnd: isize, attr: u32, pv: *const c_void, cb: u32) -> i32;
    }

    fn rgb_to_bgr(rgb: u32) -> u32 {
        ((rgb >> 16) & 0xFF) | (rgb & 0x00FF00) | ((rgb & 0xFF) << 16)
    }

    fn sdf_rr(px: f32, py: f32, cx: f32, cy: f32, hw: f32, hh: f32, r: f32) -> f32 {
        let dx = (px - cx).abs() - (hw - r);
        let dy = (py - cy).abs() - (hh - r);
        (dx.max(0.0).powi(2) + dy.max(0.0).powi(2)).sqrt() + dx.max(dy).min(0.0) - r
    }

    fn visual_rect(hwnd: isize) -> Rect {
        let mut rc = Rect::default();
        if unsafe { DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &mut rc as *mut _ as *mut c_void, 16) } != 0 {
            unsafe { GetWindowRect(hwnd, &mut rc); }
        }
        rc
    }

    fn cls_w() -> Vec<u16> { "DevCentrPulseHaloWnd\0".encode_utf16().collect() }

    unsafe fn render_halo(halo: isize, dc: isize, bits: *mut u32, w: i32, h: i32, pad: i32, r: f32, maxd: bool, rgb: u32, inten: f32, dx: i32, dy: i32) {
        let (cx, cy) = (w as f32 * 0.5, h as f32 * 0.5);
        let (hw, hh) = if maxd { (cx, cy) } else { ((cx - pad as f32).max(1.0), (cy - pad as f32).max(1.0)) };
        let rim = (pad as f32 * 0.14).max(1.25);
        let fall = (pad as f32).max(4.0);
        let (gr, gg, gb) = (((rgb >> 16) & 0xFF) as f32 / 255.0, ((rgb >> 8) & 0xFF) as f32 / 255.0, (rgb & 0xFF) as f32 / 255.0);
        for y in 0..h {
            let row = bits.add((y as usize) * (w as usize));
            let py = y as f32 + 0.5;
            for x in 0..w {
                let sd = sdf_rr(x as f32 + 0.5, py, cx, cy, hw, hh, r);
                let a = if !maxd {
                    if sd >= -rim && sd <= fall {
                        if sd < 0.0 { let e = 1.0 - (-sd / rim); 0.72 * e * e }
                        else if sd <= rim { 0.88 }
                        else { let u = (1.0 - (sd - rim) / (fall - rim)).clamp(0.0, 1.0); 0.68 * u * u * u }
                    } else { 0.0 }
                } else if sd <= 0.0 && sd >= -fall {
                    let d = -sd;
                    if d <= rim * 1.4 { 0.88 }
                    else { let u = (1.0 - (d - rim * 1.4) / (fall - rim * 1.4)).clamp(0.0, 1.0); 0.62 * u * u * u }
                } else { 0.0 };
                let ab = ((a * inten).clamp(0.0, 1.0) * 255.0 + 0.5) as u8;
                *row.add(x as usize) = if ab == 0 { 0 } else {
                    ((ab as u32) << 24)
                        | (((gr * ab as f32 + 0.5) as u32) << 16)
                        | (((gg * ab as f32 + 0.5) as u32) << 8)
                        | ((gb * ab as f32 + 0.5) as u32)
                };
            }
        }
        let bf = BlendFn { op: 0, flags: 0, alpha: 255, fmt: 1 };
        UpdateLayeredWindow(halo, 0, &Point { x: dx, y: dy }, &Size { cx: w, cy: h }, dc, &Point { x: 0, y: 0 }, 0, &bf, ULW_ALPHA);
    }

    pub fn bring_to_foreground_and_pulse(hwnd: isize, accent_rgb: u32) {
        if hwnd == 0 || unsafe { IsWindow(hwnd) == 0 } {
            return;
        }
        unsafe {
            if IsIconic(hwnd) != 0 {
                ShowWindow(hwnd, SW_RESTORE);
            } else if IsWindowVisible(hwnd) == 0 {
                ShowWindow(hwnd, SW_SHOW);
            }
            if MonitorFromWindow(hwnd, MONITOR_DEFAULTTONULL) == 0 {
                let mut wa = Rect::default();
                if SystemParametersInfoW(SPI_GETWORKAREA, 0, &mut wa as *mut _ as *mut c_void, 0) != 0 {
                    SetWindowPos(hwnd, 0, wa.left + 40, wa.top + 40, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
                }
            }
            BringWindowToTop(hwnd);
            SetForegroundWindow(hwnd);
            if GetForegroundWindow() != hwnd {
                let fg = GetForegroundWindow();
                let fg_tid = if fg != 0 { GetWindowThreadProcessId(fg, core::ptr::null_mut()) } else { 0 };
                let my_tid = GetCurrentThreadId();
                let attached = fg_tid != 0 && fg_tid != my_tid && AttachThreadInput(my_tid, fg_tid, 1) != 0;
                SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
                SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
                BringWindowToTop(hwnd);
                SetForegroundWindow(hwnd);
                SetActiveWindow(hwnd);
                if attached {
                    AttachThreadInput(my_tid, fg_tid, 0);
                }
            }
        }
        pulse_window_glow(hwnd, accent_rgb);
    }

    pub fn pulse_window_glow(hwnd: isize, accent_rgb: u32) {
        if hwnd == 0 || unsafe { IsWindow(hwnd) == 0 || IsWindowVisible(hwnd) == 0 } {
            return;
        }
        let gen = PULSE_GEN.fetch_add(1, Ordering::SeqCst) + 1;
        let mut anim_on: i32 = 1;
        unsafe { SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &mut anim_on as *mut _ as *mut c_void, 0); }
        let reduced = anim_on == 0;
        let eff_ms = if reduced { 380 } else { DEFAULT_PULSE_GLOW_DURATION_MS };
        let bright = lerp_rgb24(accent_rgb, 0xFFFFFF, 0.25);

        std::thread::spawn(move || unsafe {
            if IsWindow(hwnd) == 0 || IsWindowVisible(hwnd) == 0 { return; }
            let maxd = IsZoomed(hwnd) != 0;
            let vis = visual_rect(hwnd);
            let dscale = GetDpiForWindow(hwnd).max(96) as f32 / 96.0;
            let pad = (14.0 * dscale + 0.5).max(8.0) as i32;
            let cr = if maxd { 0.0 } else { (8.0 * dscale).max(4.0) };
            let (wx, wy) = if maxd { (vis.left, vis.top) } else { (vis.left - pad, vis.top - pad) };
            let (ww, wh) = if maxd { (vis.right - vis.left, vis.bottom - vis.top) } else { (vis.right - vis.left + pad * 2, vis.bottom - vis.top + pad * 2) };
            let (ww, wh) = (ww.max(1), wh.max(1));

            let cls = cls_w();
            if !HALO_REG.swap(true, Ordering::SeqCst) {
                let wc = WndClassExW {
                    cb_size: std::mem::size_of::<WndClassExW>() as u32, style: 0, lpfn_wnd_proc: Some(DefWindowProcW),
                    cb_cls_extra: 0, cb_wnd_extra: 0, h_instance: GetModuleHandleW(core::ptr::null()),
                    h_icon: 0, h_cursor: 0, hbr_background: 0, lpsz_menu_name: core::ptr::null(),
                    lpsz_class_name: cls.as_ptr(), h_icon_sm: 0,
                };
                RegisterClassExW(&wc);
            }
            let empty = [0u16];
            let halo = CreateWindowExW(
                WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
                cls.as_ptr(), empty.as_ptr(), WS_POPUP, wx, wy, ww, wh,
                0, 0, GetModuleHandleW(core::ptr::null()), core::ptr::null_mut(),
            );
            let (dc, dib, old, bits) = if halo != 0 {
                let dc = CreateCompatibleDC(0);
                let bmi = Bmi {
                    header: BmiHeader { bi_size: 40, bi_width: ww, bi_height: -wh, bi_planes: 1, bi_bit_count: 32, bi_compression: 0, bi_size_image: 0, bi_x: 0, bi_y: 0, bi_used: 0, bi_imp: 0 },
                    colors: [0],
                };
                let mut p: *mut c_void = core::ptr::null_mut();
                let dib = CreateDIBSection(dc, &bmi, 0, &mut p, 0, 0);
                let old = if dib != 0 { SelectObject(dc, dib) } else { 0 };
                SetWindowPos(halo, HWND_TOP, wx, wy, ww, wh, SWP_NOACTIVATE | SWP_SHOWWINDOW);
                (dc, dib, old, p as *mut u32)
            } else { (0, 0, 0, core::ptr::null_mut()) };

            let start = Instant::now();
            while PULSE_GEN.load(Ordering::SeqCst) == gen {
                if IsWindow(hwnd) == 0 || IsWindowVisible(hwnd) == 0 { break; }
                let prog = start.elapsed().as_secs_f32() * 1000.0 / eff_ms as f32;
                if prog >= 1.0 { break; }
                let inten = if reduced { 0.72 } else { pulse_glow_envelope(prog) };
                let bval = rgb_to_bgr(lerp_rgb24(accent_rgb, bright, inten));
                DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &bval as *const _ as *const c_void, 4);
                if halo != 0 && !bits.is_null() {
                    let cur = visual_rect(hwnd);
                    let cm = IsZoomed(hwnd) != 0;
                    render_halo(halo, dc, bits, ww, wh, pad, cr, cm, bright, inten,
                        if cm { cur.left } else { cur.left - pad }, if cm { cur.top } else { cur.top - pad });
                    SetWindowPos(halo, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
                }
                std::thread::sleep(Duration::from_millis(16));
            }
            if PULSE_GEN.load(Ordering::SeqCst) == gen {
                let def = DWMWA_COLOR_DEFAULT;
                DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &def as *const _ as *const c_void, 4);
            }
            if halo != 0 { DestroyWindow(halo); }
            if dib != 0 { SelectObject(dc, old); DeleteObject(dib); }
            if dc != 0 { DeleteDC(dc); }
        });
    }
}

#[cfg(not(windows))]
mod win {
    pub fn bring_to_foreground_and_pulse(_hwnd: isize, _accent_rgb: u32) {}
}

pub fn bring_to_foreground_and_pulse(hwnd: isize, accent_rgb: u32) {
    win::bring_to_foreground_and_pulse(hwnd, accent_rgb);
}

pub fn focus_and_pulse(window: &tauri::WebviewWindow, accent_rgb: u32) {
    let _ = window.set_skip_taskbar(false);
    let _ = window.show();
    if window.is_minimized().unwrap_or(false) {
        let _ = window.unminimize();
    }
    let _ = window.set_focus();
    #[cfg(windows)]
    if let Ok(hwnd) = window.hwnd() {
        bring_to_foreground_and_pulse(hwnd.0 as isize, accent_rgb);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pulse_envelope_valid() {
        assert_eq!(pulse_glow_envelope(0.0), 0.0);
        assert_eq!(pulse_glow_envelope(1.0), 0.0);
        let peak = (1..100).map(|i| pulse_glow_envelope(i as f32 / 100.0)).fold(0.0f32, f32::max);
        assert!(peak > 0.85);
    }
}
