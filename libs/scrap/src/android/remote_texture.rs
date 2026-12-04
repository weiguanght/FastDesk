use crate::{ARGBToABGR, ImageFormat, ImageRgb};
use jni::{
    objects::{JClass, JObject, JString},
    sys::jboolean,
    JNIEnv,
};
use std::{
    collections::HashMap,
    ffi::c_void,
    sync::{
        atomic::{AtomicBool, AtomicUsize, Ordering},
        Arc, Mutex,
    },
    time::Instant,
};

#[repr(C)]
struct WindowBuffer {
    width: i32,
    height: i32,
    stride: i32,
    format: i32,
    bits: *mut c_void,
    reserved: [u32; 6],
}

#[link(name = "android")]
extern "C" {
    fn ANativeWindow_fromSurface(
        env: *mut jni::sys::JNIEnv,
        surface: jni::sys::jobject,
    ) -> *mut c_void;
    fn ANativeWindow_release(window: *mut c_void);
    fn ANativeWindow_setBuffersGeometry(
        window: *mut c_void,
        width: i32,
        height: i32,
        format: i32,
    ) -> i32;
    fn ANativeWindow_lock(
        window: *mut c_void,
        buffer: *mut WindowBuffer,
        dirty: *mut c_void,
    ) -> i32;
    fn ANativeWindow_unlockAndPost(window: *mut c_void) -> i32;
}

struct Window(*mut c_void);
// The native reference outlives the Java Surface. Buffer access is serialized
// by SurfaceRenderer.state; removing a registry entry cannot free an in-use one.
unsafe impl Send for Window {}
unsafe impl Sync for Window {}
impl Drop for Window {
    fn drop(&mut self) {
        unsafe { ANativeWindow_release(self.0) };
    }
}

struct State {
    size: (usize, usize),
    failed: bool,
    since: Instant,
    posted: usize,
    dropped: usize,
    present_us: u128,
    copy_us: u128,
}

struct SurfaceRenderer {
    window: Window,
    state: Mutex<State>,
    pending: AtomicBool,
    consumed: AtomicUsize,
}

lazy_static::lazy_static! {
    static ref SURFACES: Mutex<HashMap<String, Arc<SurfaceRenderer>>> = Default::default();
}

pub enum PresentResult {
    Unavailable,
    Pending,
    Posted,
}

pub fn present(key: &str, rgb: &ImageRgb) -> PresentResult {
    let renderer = SURFACES.lock().unwrap().get(key).cloned();
    let Some(renderer) = renderer else {
        return PresentResult::Unavailable;
    };
    let mut state = renderer.state.lock().unwrap();
    if state.failed {
        return PresentResult::Unavailable;
    }
    // Only one unconsumed picture: a paused Flutter engine must not fill the
    // BufferQueue and block the video thread in ANativeWindow_lock.
    if renderer.pending.swap(true, Ordering::AcqRel) {
        state.dropped += 1;
        return PresentResult::Pending;
    }
    let start = Instant::now();
    match write_frame(&renderer.window, &mut state, rgb) {
        Ok(copy_us) => {
            state.posted += 1;
            state.copy_us += copy_us;
            state.present_us += start.elapsed().as_micros();
            if state.since.elapsed().as_secs() >= 1 {
                log::info!("video_probe_android_texture size={}x{} posted={} consumed={} dropped={} present_avg_us={} copy_avg_us={} window_ms={}",
                    rgb.w, rgb.h, state.posted, renderer.consumed.swap(0, Ordering::Relaxed), state.dropped,
                    state.present_us / state.posted as u128, state.copy_us / state.posted as u128,
                    state.since.elapsed().as_millis());
                state.since = Instant::now();
                state.posted = 0;
                state.dropped = 0;
                state.present_us = 0;
                state.copy_us = 0;
            }
            PresentResult::Posted
        }
        Err(error) => {
            renderer.pending.store(false, Ordering::Release);
            state.failed = true;
            log::warn!("Android texture unavailable ({error}); using RGBA image rendering");
            PresentResult::Unavailable
        }
    }
}

fn write_frame(window: &Window, state: &mut State, rgb: &ImageRgb) -> Result<u128, &'static str> {
    let row = rgb.w.checked_mul(4).ok_or("invalid width")?;
    let align = rgb.align().max(1);
    let stride = row.checked_add(align - 1).ok_or("invalid stride")? / align * align;
    if rgb.w == 0
        || rgb.h == 0
        || rgb.w > i32::MAX as usize / 4
        || rgb.h > i32::MAX as usize
        || stride > i32::MAX as usize
        || rgb.raw.len() < stride.checked_mul(rgb.h).ok_or("invalid size")?
    {
        return Err("invalid image buffer");
    }
    if state.size != (rgb.w, rgb.h) {
        if unsafe { ANativeWindow_setBuffersGeometry(window.0, rgb.w as _, rgb.h as _, 1) } != 0 {
            return Err("setBuffersGeometry");
        }
        state.size = (rgb.w, rgb.h);
    }
    let mut buffer = WindowBuffer {
        width: 0,
        height: 0,
        stride: 0,
        format: 0,
        bits: std::ptr::null_mut(),
        reserved: [0; 6],
    };
    if unsafe { ANativeWindow_lock(window.0, &mut buffer, std::ptr::null_mut()) } != 0 {
        return Err("lock");
    }
    let start = Instant::now();
    let valid = buffer.width == rgb.w as i32
        && buffer.height == rgb.h as i32
        && buffer.stride >= buffer.width
        && buffer.stride <= i32::MAX / 4
        && buffer.format == 1
        && !buffer.bits.is_null();
    let copied = if valid {
        unsafe {
            match rgb.fmt() {
                ImageFormat::ARGB => {
                    ARGBToABGR(
                        rgb.raw.as_ptr(),
                        stride as _,
                        buffer.bits.cast(),
                        buffer.stride * 4,
                        rgb.w as _,
                        rgb.h as _,
                    ) == 0
                }
                ImageFormat::ABGR => {
                    for y in 0..rgb.h {
                        std::ptr::copy_nonoverlapping(
                            rgb.raw.as_ptr().add(y * stride),
                            buffer.bits.cast::<u8>().add(y * buffer.stride as usize * 4),
                            row,
                        );
                    }
                    true
                }
                _ => false,
            }
        }
    } else {
        false
    };
    let copy_us = start.elapsed().as_micros();
    let posted = unsafe { ANativeWindow_unlockAndPost(window.0) };
    if !copied || posted != 0 {
        return Err("copy/post");
    }
    Ok(copy_us)
}

#[no_mangle]
pub extern "system" fn Java_ffi_FFI_setRemoteSurface(
    mut env: JNIEnv,
    _: JClass,
    key: JString,
    surface: JObject,
) -> jboolean {
    let key: String = match env.get_string(&key) {
        Ok(key) => key.into(),
        Err(error) => {
            log::warn!("Android texture key: {error}");
            return 0;
        }
    };
    if surface.is_null() {
        SURFACES.lock().unwrap().remove(&key);
        return 1;
    }
    let window = unsafe { ANativeWindow_fromSurface(env.get_native_interface(), surface.as_raw()) };
    if window.is_null() {
        return 0;
    }
    SURFACES.lock().unwrap().insert(
        key,
        Arc::new(SurfaceRenderer {
            window: Window(window),
            state: Mutex::new(State {
                size: (0, 0),
                failed: false,
                since: Instant::now(),
                posted: 0,
                dropped: 0,
                present_us: 0,
                copy_us: 0,
            }),
            pending: AtomicBool::new(false),
            consumed: AtomicUsize::new(0),
        }),
    );
    1
}

#[no_mangle]
pub extern "system" fn Java_ffi_FFI_onRemoteFrameConsumed(
    mut env: JNIEnv,
    _: JClass,
    key: JString,
) {
    let key: String = match env.get_string(&key) {
        Ok(key) => key.into(),
        Err(error) => {
            log::trace!("Android texture consumed: {error}");
            return;
        }
    };
    if let Some(renderer) = SURFACES.lock().unwrap().get(&key) {
        renderer.consumed.fetch_add(1, Ordering::Relaxed);
        renderer.pending.store(false, Ordering::Release);
    }
}
