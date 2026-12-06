use scrap::{ImageFormat, ImageRgb};
use std::{ffi::CString, os::raw::c_char, sync::OnceLock};

type PresentCallback = unsafe extern "C" fn(*const c_char, *const u8, isize, i32, i32, i32) -> i32;

static PRESENT: OnceLock<PresentCallback> = OnceLock::new();

// Register the app's immutable C callback instead of linking the Rust cdylib
// against a Swift symbol that only exists in the final Runner executable.
#[no_mangle]
pub extern "C" fn fastdesk_ios_register_texture_present(callback: Option<PresentCallback>) {
    if let Some(callback) = callback {
        PRESENT.get_or_init(|| callback);
    }
}

pub fn present(key: &str, rgb: &ImageRgb) -> i32 {
    let Some(callback) = PRESENT.get() else {
        return -1;
    };
    if !matches!(rgb.fmt(), ImageFormat::ARGB) || rgb.w == 0 || rgb.h == 0 {
        return -1;
    }
    let align = rgb.align().max(1);
    let Some(stride) = rgb
        .w
        .checked_mul(4)
        .and_then(|row| row.checked_add(align - 1))
        .map(|row| row / align * align)
    else {
        return -1;
    };
    if rgb.w > i32::MAX as usize
        || rgb.h > i32::MAX as usize
        || stride > i32::MAX as usize
        || !stride
            .checked_mul(rgb.h)
            .is_some_and(|size| size <= rgb.raw.len())
    {
        return -1;
    }
    let Ok(key) = CString::new(key) else {
        return -1;
    };
    unsafe {
        callback(
            key.as_ptr(),
            rgb.raw.as_ptr(),
            rgb.raw.len() as isize,
            rgb.w as _,
            rgb.h as _,
            stride as _,
        )
    }
}
