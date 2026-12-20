//! Optional GL pass over libmpv's software frame. GTK owns the output
//! framebuffer and context. No GPU readback or second playback clock.
use glow::{self as gl, HasContext};
use gtk::{gdk, prelude::*};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Plan {
    vertex: String,
    passes: [String; 5],
    max_width: i32,
    max_height: i32,
}

pub(super) struct Filter {
    context: gdk::GLContext,
    gl: gl::Context,
    programs: Vec<gl::Program>,
    textures: Vec<gl::Texture>,
    framebuffer: Option<gl::Framebuffer>,
    vertices: Option<gl::VertexArray>,
    size: (i32, i32),
    limit: (i32, i32),
}

impl Filter {
    pub(super) fn new(area: &gtk::GLArea, plan: Plan) -> Option<Self> {
        area.make_current();
        let context = area.context()?;
        if area.error().is_some() || context.version() < (3, 3) {
            return None;
        }
        // SAFETY: GTK links libepoxy for the process lifetime. Its exported GL
        // symbols are pointers to the current context's dispatch functions.
        let gl = unsafe {
            let gtk = libloading::os::unix::Library::this();
            // Do not initialize glow if a GTK backend lacks libepoxy.
            gtk.get::<*const *const std::ffi::c_void>(b"epoxy_glGetString")
                .ok()?;
            gl::Context::from_loader_function(|name| {
                gtk.get::<*const *const std::ffi::c_void>(format!("epoxy_{name}").as_bytes())
                    .map_or(std::ptr::null(), |symbol| **symbol)
            })
        };
        let mut result = Self {
            context,
            gl,
            programs: Vec::new(),
            textures: Vec::new(),
            framebuffer: None,
            vertices: None,
            size: (0, 0),
            limit: (plan.max_width, plan.max_height),
        };
        let gl = &result.gl;
        // SAFETY: This context is current on the GTK thread. Drop deletes even
        // partially constructed pipelines after a driver or compilation error.
        unsafe {
            if gl.get_parameter_i32(gl::MAX_TEXTURE_SIZE) < plan.max_width.max(plan.max_height) * 2
            {
                return None;
            }
            result.vertices = Some(gl.create_vertex_array().ok()?);
            result.framebuffer = Some(gl.create_framebuffer().ok()?);
            for _ in 0..4 {
                result.textures.push(gl.create_texture().ok()?);
            }
            for pass in &plan.passes {
                let program = gl.create_program().ok()?;
                result.programs.push(program);
                for (kind, source) in [
                    (gl::VERTEX_SHADER, &plan.vertex),
                    (gl::FRAGMENT_SHADER, pass),
                ] {
                    let shader = gl.create_shader(kind).ok()?;
                    gl.shader_source(shader, source);
                    gl.compile_shader(shader);
                    let compiled = gl.get_shader_compile_status(shader);
                    if compiled {
                        gl.attach_shader(program, shader);
                    }
                    gl.delete_shader(shader);
                    if !compiled {
                        return None;
                    }
                }
                gl.link_program(program);
                if !gl.get_program_link_status(program) {
                    return None;
                }
                gl.use_program(Some(program));
                gl.uniform_1_i32(gl.get_uniform_location(program, "image").as_ref(), 0);
                gl.uniform_1_i32(gl.get_uniform_location(program, "original").as_ref(), 1);
                gl.use_program(None);
            }
            if gl.get_error() != gl::NO_ERROR {
                return None;
            }
        }
        Some(result)
    }

    #[cfg(test)]
    pub(super) fn verify_pixels(&mut self, area: &gtk::GLArea) {
        #[derive(Deserialize)]
        struct Reference {
            input: [[u8; 3]; 6],
            expected: [[u8; 3]; 24],
        }
        let reference: Reference = serde_json::from_str(include_str!(
            "../../../../crates/anibel-core/tests/fixtures/anime4k.json"
        ))
        .unwrap();
        let pixels: Vec<_> = reference
            .input
            .iter()
            .flat_map(|&[r, g, b]| [r, g, b, 0])
            .collect();
        area.make_current();
        area.attach_buffers();
        assert!(self.draw(3, 2, &pixels));
        let mut out = [0u8; 6 * 4 * 4];
        // SAFETY: The current context has the 6 × 4 RGBA8 result bound.
        unsafe {
            self.gl.get_tex_image(
                gl::TEXTURE_2D,
                0,
                gl::RGBA,
                gl::UNSIGNED_BYTE,
                gl::PixelPackData::Slice(Some(&mut out)),
            );
        }
        for (sample, rgb) in out.chunks_exact(4).zip(reference.expected) {
            assert_eq!(sample[3], 255);
            assert!(
                sample.iter().zip(rgb).all(|(v, u)| v.abs_diff(u) <= 2),
                "{sample:?} vs {rgb:?}"
            );
        }
        area.queue_render();
    }

    pub(super) fn accepts(&self, width: i32, height: i32) -> bool {
        (1..=self.limit.0).contains(&width) && (1..=self.limit.1).contains(&height)
    }

    pub(super) fn draw(&mut self, width: i32, height: i32, rgba: &[u8]) -> bool {
        if !self.accepts(width, height)
            || rgba.len() != width as usize * height as usize * 4
            || gdk::GLContext::current().as_ref() != Some(&self.context)
        {
            return false;
        }
        // SAFETY: Called only inside GLArea's render callback. The core caps
        // frame dimensions at 1920 × 1080. GL reads one tightly packed slice.
        let gl = &self.gl;
        unsafe {
            let screen = gl.get_parameter_framebuffer(gl::DRAW_FRAMEBUFFER_BINDING);
            let mut viewport = [0; 4];
            gl.get_parameter_i32_slice(gl::VIEWPORT, &mut viewport);
            gl.disable(gl::BLEND);
            gl.disable(gl::DEPTH_TEST);
            gl.disable(gl::SCISSOR_TEST);
            gl.bind_vertex_array(self.vertices);
            gl.bind_framebuffer(gl::FRAMEBUFFER, self.framebuffer);
            gl.active_texture(gl::TEXTURE0);
            if self.size != (width, height) {
                for (i, &texture) in self.textures.iter().enumerate() {
                    let scale = if i == 3 { 2 } else { 1 };
                    let format = if matches!(i, 1 | 2) {
                        gl::RGBA16F
                    } else {
                        gl::RGBA8
                    };
                    gl.bind_texture(gl::TEXTURE_2D, Some(texture));
                    for key in [gl::TEXTURE_MIN_FILTER, gl::TEXTURE_MAG_FILTER] {
                        gl.tex_parameter_i32(gl::TEXTURE_2D, key, gl::LINEAR as i32);
                    }
                    for key in [gl::TEXTURE_WRAP_S, gl::TEXTURE_WRAP_T] {
                        gl.tex_parameter_i32(gl::TEXTURE_2D, key, gl::CLAMP_TO_EDGE as i32);
                    }
                    gl.tex_image_2d(
                        gl::TEXTURE_2D,
                        0,
                        format as i32,
                        width * scale,
                        height * scale,
                        0,
                        gl::RGBA,
                        gl::UNSIGNED_BYTE,
                        gl::PixelUnpackData::Slice(None),
                    );
                }
                self.size = (width, height);
            }
            let source = Some(self.textures[0]);
            gl.bind_texture(gl::TEXTURE_2D, source);
            gl.tex_sub_image_2d(
                gl::TEXTURE_2D,
                0,
                0,
                0,
                width,
                height,
                gl::RGBA,
                gl::UNSIGNED_BYTE,
                gl::PixelUnpackData::Slice(Some(rgba)),
            );
            gl.active_texture(gl::TEXTURE1);
            gl.bind_texture(gl::TEXTURE_2D, source);
            gl.active_texture(gl::TEXTURE0);
            gl.viewport(0, 0, width, height);
            for (&program, target) in self.programs.iter().zip([1, 2, 1, 2, 3]) {
                if target == 3 {
                    gl.viewport(0, 0, width * 2, height * 2);
                }
                let texture = Some(self.textures[target]);
                gl.framebuffer_texture_2d(
                    gl::FRAMEBUFFER,
                    gl::COLOR_ATTACHMENT0,
                    gl::TEXTURE_2D,
                    texture,
                    0,
                );
                gl.use_program(Some(program));
                gl.draw_arrays(gl::TRIANGLES, 0, 3);
                gl.bind_texture(gl::TEXTURE_2D, texture);
            }
            gl.use_program(None);
            gl.bind_vertex_array(None);
            gl.bind_framebuffer(gl::DRAW_FRAMEBUFFER, screen);
            let [x, y, w, h] = viewport;
            gl.viewport(x, y, w, h);
            gl.clear_color(0.0, 0.0, 0.0, 1.0);
            gl.clear(gl::COLOR_BUFFER_BIT);
            let scale = (f64::from(w) / f64::from(width)).min(f64::from(h) / f64::from(height));
            let dx = (w - (f64::from(width) * scale).round() as i32) / 2;
            let dy = (h - (f64::from(height) * scale).round() as i32) / 2;
            // libmpv writes the top row first, OpenGL displays the bottom first.
            gl.blit_framebuffer(
                0,
                height * 2,
                width * 2,
                0,
                x + dx,
                y + dy,
                x + w - dx,
                y + h - dy,
                gl::COLOR_BUFFER_BIT,
                gl::LINEAR,
            );
            gl.bind_framebuffer(gl::FRAMEBUFFER, screen);
            gl.get_error() == gl::NO_ERROR
        }
    }
}

impl Drop for Filter {
    fn drop(&mut self) {
        self.context.make_current();
        // SAFETY: Filter retains this context and exclusively owns these names.
        unsafe {
            for &program in &self.programs {
                self.gl.delete_program(program);
            }
            for &texture in &self.textures {
                self.gl.delete_texture(texture);
            }
            if let Some(fbo) = self.framebuffer {
                self.gl.delete_framebuffer(fbo);
            }
            if let Some(vao) = self.vertices {
                self.gl.delete_vertex_array(vao);
            }
        }
    }
}
