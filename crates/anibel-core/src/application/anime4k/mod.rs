//! Anime4K CNN 2× S. The core builds the same four convolutions for each
//! graphics API. Hosts own their graphics context, decoded frames and clocks.
//! Only the built-in model can become shader code. No media or remote input.
use anibel_domain::error::{AnibelError, Result};
use serde::Deserialize;
use serde_json::{Value, json};
use std::fmt::Write;

const MODEL: &str = include_str!("cnn-2x-s-an.json");

#[derive(Deserialize, Clone, Copy, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Renderer {
    Metal,
    Gl,
    Gles,
    Direct2D,
}

#[derive(Deserialize)]
struct Request {
    renderer: Renderer,
}

#[derive(Deserialize)]
struct Layer {
    weights: Vec<f32>,
    bias: [f32; 4],
}

#[derive(Deserialize)]
struct Model {
    layers: Layers,
}

#[derive(Deserialize)]
struct Layers {
    conv2d_tf: Layer,
    conv2d_1_tf: Layer,
    conv2d_2_tf: Layer,
    conv2d_last_tf: Layer,
}

pub(super) fn plan(args: &Value) -> Result<Value> {
    let Request { renderer } = super::decode(args)?;
    let model: Model = serde_json::from_str(MODEL).map_err(|_| invalid_model())?;
    let (conv, shuffle, vertex) = match renderer {
        Renderer::Metal => (
            include_str!("conv.metal"),
            include_str!("shuffle.metal"),
            None,
        ),
        Renderer::Gl | Renderer::Gles => (
            include_str!("conv.glsl"),
            include_str!("shuffle.glsl"),
            Some(gl_shader(renderer, include_str!("quad.glsl"))),
        ),
        Renderer::Direct2D => (
            include_str!("conv.hlsl"),
            include_str!("shuffle.hlsl"),
            None,
        ),
    };
    let mut passes = Vec::with_capacity(5);
    let layers = model.layers;
    for (index, layer) in [
        layers.conv2d_tf,
        layers.conv2d_1_tf,
        layers.conv2d_2_tf,
        layers.conv2d_last_tf,
    ]
    .into_iter()
    .enumerate()
    {
        let body = layer.convolution(index == 0, renderer == Renderer::Gles)?;
        let pass = conv
            .replace("FILTER", &body)
            .replace("LAYER", &index.to_string());
        passes.push(gl_shader(renderer, &pass));
    }
    passes.push(gl_shader(renderer, shuffle));
    // Two signed RGBA16F intermediate textures, reused on alternate passes.
    // Bound their total size to ~32 MiB, plus one 2× RGBA8 output per frame.
    Ok(json!({"maxWidth":1920,"maxHeight":1080,"passes":passes,"vertex":vertex}))
}

fn invalid_model() -> AnibelError {
    AnibelError::Internal("Invalid Anime4K weights".into())
}

fn gl_shader(renderer: Renderer, source: &str) -> String {
    match renderer {
        Renderer::Gl => format!("#version 330 core\n{source}"),
        // Media3's texture origin is at the bottom left. GDK and Metal use
        // top-first rows. Mirror both the kernel and the subpixel selection.
        Renderer::Gles => format!(
            "#version 300 es\nprecision highp float;\nprecision highp int;\nprecision highp sampler2D;\n#define BOTTOM_UP\n{source}"
        ),
        _ => source.into(),
    }
}

impl Layer {
    fn convolution(&self, first: bool, bottom_up: bool) -> Result<String> {
        // Weights are column-major. Each of the nine taps contributes one
        // matrix for positive values and (after layer zero) one for negatives.
        if self.weights.len() != if first { 144 } else { 288 } {
            return Err(invalid_model());
        }
        let mut code = format!("V sum = {};\n", vector(&self.bias));
        for tap in 0..9 {
            let x = (tap / 3) as i32 - 1;
            let y = (tap % 3) as i32 - 1;
            let y = if bottom_up { -y } else { y };
            writeln!(code, "    {{ V v = TAP({x}, {y});").unwrap();
            if first {
                code.push_str("      V p = v;\n");
            } else {
                code.push_str("      V p = max(v, 0.0), n = max(-v, 0.0);\n");
            }
            for (offset, part) in [(0, "p"), (9, "n")] {
                if first && offset != 0 {
                    break;
                }
                for (channel, suffix) in ["r", "g", "b", "a"].iter().enumerate() {
                    let start = (tap + offset) * 16 + channel * 4;
                    let column = &self.weights[start..start + 4];
                    if column.iter().any(|weight| *weight != 0.0) {
                        writeln!(code, "      sum += {part}.{suffix} * {};", vector(column))
                            .unwrap();
                    }
                }
            }
            code.push_str("    }\n");
        }
        Ok(code)
    }
}

fn vector(v: &[f32]) -> String {
    format!("V({:?}, {:?}, {:?}, {:?})", v[0], v[1], v[2], v[3])
}
