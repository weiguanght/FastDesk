use scrap::{ImageFormat, ImageRgb};
use std::{ffi::CString, os::raw::c_char};

extern "C" {
    fn fastdesk_ios_texture_present(
        key: *const c_char,
        pixels: *const u8,
        length: usize,
        width: i32,
        height: i32,
        stride: i32,
    ) -> i32;
}

pub fn present(key: &str, rgb: &ImageRgb) -> i32 {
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
        fastdesk_ios_texture_present(
            key.as_ptr(),
            rgb.raw.as_ptr(),
            rgb.raw.len(),
            rgb.w as _,
            rgb.h as _,
            stride as _,
        )
    }
}
