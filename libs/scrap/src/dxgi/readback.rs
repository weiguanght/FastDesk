use super::{wrap_hresult, ComPtr};
use std::{io, ptr};
use winapi::um::d3d11::{ID3D11Device, ID3D11Texture2D, D3D11_TEXTURE2D_DESC};

pub struct ReadbackTexture {
    texture: ComPtr<ID3D11Texture2D>,
    layout: Option<D3D11_TEXTURE2D_DESC>,
}

#[cfg(test)]
mod tests {
    use super::*;
    use winapi::{
        shared::dxgiformat::DXGI_FORMAT_B8G8R8A8_UNORM,
        um::{d3d11::*, d3dcommon::D3D_DRIVER_TYPE_WARP},
    };

    unsafe fn device() -> ComPtr<ID3D11Device> {
        let mut device = ptr::null_mut();
        wrap_hresult(D3D11CreateDevice(
            ptr::null_mut(),
            D3D_DRIVER_TYPE_WARP,
            ptr::null_mut(),
            0,
            ptr::null(),
            0,
            D3D11_SDK_VERSION,
            &mut device,
            ptr::null_mut(),
            ptr::null_mut(),
        ))
        .unwrap();
        ComPtr(device)
    }

    fn layout() -> D3D11_TEXTURE2D_DESC {
        let mut desc: D3D11_TEXTURE2D_DESC = unsafe { std::mem::zeroed() };
        desc.Width = 64;
        desc.Height = 32;
        desc.MipLevels = 1;
        desc.ArraySize = 1;
        desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.SampleDesc.Count = 1;
        desc.Usage = D3D11_USAGE_STAGING;
        desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        desc
    }

    #[test]
    fn reuses_matching_texture_and_recreates_after_resize() {
        unsafe {
            let device = device();
            let mut cache = ReadbackTexture::new();
            let mut desc = layout();
            let texture = cache.get(device.0, &desc).unwrap();
            assert_eq!(cache.get(device.0, &desc).unwrap(), texture);
            desc.Width = 128;
            let resized = cache.get(device.0, &desc).unwrap();
            let mut actual: D3D11_TEXTURE2D_DESC = std::mem::zeroed();
            (*resized).GetDesc(&mut actual);
            assert_eq!((actual.Width, actual.Height), (128, 32));
        }
    }

    #[test]
    fn failed_resize_keeps_the_usable_texture() {
        unsafe {
            let device = device();
            let mut cache = ReadbackTexture::new();
            let desc = layout();
            let texture = cache.get(device.0, &desc).unwrap();
            let mut invalid = desc;
            invalid.Width = 0;
            assert!(cache.get(device.0, &invalid).is_err());
            assert_eq!(cache.get(device.0, &desc).unwrap(), texture);
        }
    }
}

impl ReadbackTexture {
    pub fn new() -> Self {
        Self {
            texture: ComPtr(ptr::null_mut()),
            layout: None,
        }
    }

    pub unsafe fn get(
        &mut self,
        device: *mut ID3D11Device,
        desc: &D3D11_TEXTURE2D_DESC,
    ) -> io::Result<*mut ID3D11Texture2D> {
        if !self.layout.as_ref().is_some_and(|old| {
            old.Width == desc.Width
                && old.Height == desc.Height
                && old.MipLevels == desc.MipLevels
                && old.ArraySize == desc.ArraySize
                && old.Format == desc.Format
                && old.SampleDesc.Count == desc.SampleDesc.Count
                && old.SampleDesc.Quality == desc.SampleDesc.Quality
        }) {
            let mut texture = ptr::null_mut();
            wrap_hresult((*device).CreateTexture2D(desc, ptr::null(), &mut texture))?;
            if texture.is_null() {
                return Err(io::Error::new(
                    io::ErrorKind::Other,
                    "empty readback texture",
                ));
            }
            self.texture = ComPtr(texture);
            self.layout = Some(*desc);
        }
        Ok(self.texture.0)
    }
}
