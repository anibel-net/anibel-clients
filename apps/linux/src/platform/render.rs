//! One libmpv software surface. GTK scales the completed frame for display.
//! Keep the render API on GTK; blocking media commands use Engine's worker.
use gtk::{gdk, glib};
use mpv::Mpv;
use mpv_sys as ffi;
use std::{ffi::c_void, ptr::NonNull, sync::Arc};

pub(super) struct Renderer {
    context: NonNull<ffi::mpv_render_context>,
    updates: Box<async_channel::Sender<()>>,
    _mpv: Arc<Mpv>,
}
unsafe extern "C" fn update(data: *mut c_void) {
    // SAFETY: The boxed sender stays at this address until context_free has
    // stopped callbacks. No native media calls run inside the callback.
    let send = unsafe { &*data.cast::<async_channel::Sender<()>>() };
    let _ = send.try_send(());
}
fn parameter<T>(kind: u32, value: &mut T) -> ffi::mpv_render_param {
    ffi::mpv_render_param {
        type_: kind,
        data: std::ptr::from_mut(value).cast(),
    }
}
fn end() -> ffi::mpv_render_param {
    ffi::mpv_render_param {
        type_: 0,
        data: std::ptr::null_mut(),
    }
}

impl Renderer {
    pub(super) fn new(
        mpv: Arc<Mpv>,
        send: async_channel::Sender<()>,
    ) -> Result<Self, glib::BoolError> {
        let mut advanced = 1i32;
        let mut parameters = [
            ffi::mpv_render_param {
                type_: ffi::mpv_render_param_type_MPV_RENDER_PARAM_API_TYPE,
                data: c"sw".as_ptr().cast_mut().cast(),
            },
            parameter(
                ffi::mpv_render_param_type_MPV_RENDER_PARAM_ADVANCED_CONTROL,
                &mut advanced,
            ),
            end(),
        ];
        let mut raw = std::ptr::null_mut();
        // SAFETY: Parameter data is live through this call. Renderer retains
        // the media owner and frees the context before releasing that owner.
        let status = unsafe {
            ffi::mpv_render_context_create(&mut raw, mpv.ctx.as_ptr(), parameters.as_mut_ptr())
        };
        if status < 0 {
            return Err(glib::bool_error!("Cannot create the media surface"));
        }
        let context =
            NonNull::new(raw).ok_or_else(|| glib::bool_error!("Missing media surface"))?;
        let mut renderer = Self {
            context,
            updates: Box::new(send),
            _mpv: mpv,
        };
        // SAFETY: Box fixes the callback address; Drop removes it before free.
        unsafe {
            ffi::mpv_render_context_set_update_callback(
                context.as_ptr(),
                Some(update),
                std::ptr::from_mut(renderer.updates.as_mut()).cast(),
            );
        }
        Ok(renderer)
    }

    pub(super) fn size(width: i32, height: i32) -> (i32, i32) {
        let width = width.clamp(1, 32768);
        let height = height.clamp(1, 32768);
        let scale = (1920.0 / f64::from(width))
            .min(1080.0 / f64::from(height))
            .min(1.0);
        (
            ((f64::from(width) * scale) as i32).max(1),
            ((f64::from(height) * scale) as i32).max(1),
        )
    }

    pub(super) fn pixels(&self, width: i32, height: i32) -> Option<Vec<u8>> {
        if Self::size(width, height) != (width, height) {
            return None;
        }
        let mut size = [width, height];
        let mut stride = (width as usize).checked_mul(4)?;
        let mut pixels = vec![0u8; stride.checked_mul(height as usize)?];
        let mut block = 0i32;
        let mut parameters = [
            parameter(
                ffi::mpv_render_param_type_MPV_RENDER_PARAM_SW_SIZE,
                &mut size,
            ),
            ffi::mpv_render_param {
                type_: ffi::mpv_render_param_type_MPV_RENDER_PARAM_SW_FORMAT,
                data: c"rgb0".as_ptr().cast_mut().cast(),
            },
            parameter(
                ffi::mpv_render_param_type_MPV_RENDER_PARAM_SW_STRIDE,
                &mut stride,
            ),
            ffi::mpv_render_param {
                type_: ffi::mpv_render_param_type_MPV_RENDER_PARAM_SW_POINTER,
                data: pixels.as_mut_ptr().cast(),
            },
            parameter(
                ffi::mpv_render_param_type_MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME,
                &mut block,
            ),
            end(),
        ];
        // SAFETY: The checked stride and height bound this writable allocation.
        // The native software renderer completes all writes before returning.
        let status = unsafe {
            ffi::mpv_render_context_update(self.context.as_ptr());
            ffi::mpv_render_context_render(self.context.as_ptr(), parameters.as_mut_ptr())
        };
        if status < 0 {
            return None;
        }
        Some(pixels)
    }

    pub(super) fn render(&self, width: i32, height: i32) -> Option<gdk::MemoryTexture> {
        let (width, height) = Self::size(width, height);
        let mut pixels = self.pixels(width, height)?;
        let stride = width as usize * 4;
        // rgb0's fourth byte is padding; GTK's RGBA surface needs opaque alpha.
        for pixel in pixels.chunks_exact_mut(4) {
            pixel[3] = 255;
        }
        Some(gdk::MemoryTexture::new(
            width,
            height,
            gdk::MemoryFormat::R8g8b8a8,
            &glib::Bytes::from_owned(pixels),
            stride,
        ))
    }
}
impl Drop for Renderer {
    fn drop(&mut self) {
        // SAFETY: Stop callbacks and free the context before its data and owner.
        unsafe {
            ffi::mpv_render_context_set_update_callback(
                self.context.as_ptr(),
                None,
                std::ptr::null_mut(),
            );
            ffi::mpv_render_context_free(self.context.as_ptr());
        }
    }
}
