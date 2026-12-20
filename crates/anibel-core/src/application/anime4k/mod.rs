//! Shared Anime4K models and GPU work order. Only bundled weights and a
//! closed set of modes can produce programs. Video frames stay in the host.
mod shader;

use anibel_domain::error::{AnibelError, Result};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::HashMap;

#[derive(Deserialize, Clone, Copy, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Renderer {
    Metal,
    Gl,
    Gles,
    Direct2D,
}

#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum Mode {
    Anime4K,
    Detail,
    Sharp,
    #[serde(rename = "4x")]
    Four,
}

#[derive(Deserialize)]
struct Request {
    renderer: Renderer,
    mode: Mode,
}

#[derive(Deserialize)]
struct Layer {
    #[serde(default)]
    weights: Vec<f32>,
    #[serde(default)]
    bias: [f32; 4],
}

#[derive(Deserialize)]
struct Model {
    layers: HashMap<String, Layer>,
}

impl Model {
    fn layer(&self, name: &str, plane: usize) -> Result<&Layer> {
        let key = if plane == 0 {
            name.to_owned()
        } else {
            format!("{name}{plane}")
        };
        self.layers.get(&key).ok_or_else(invalid_model)
    }
}

fn invalid_model() -> AnibelError {
    AnibelError::Internal("Invalid Anime4K weights".into())
}

#[derive(Serialize, Clone, Copy, PartialEq)]
struct Surface {
    scale: u8,
    color: bool,
}

struct Pass {
    inputs: Vec<usize>,
    output: Surface,
    shader: String,
}

struct Graph {
    renderer: Renderer,
    passes: Vec<Pass>,
}

pub(super) fn plan(args: &Value) -> Result<Value> {
    let Request { renderer, mode } = super::decode(args)?;
    let mut graph = Graph {
        renderer,
        passes: Vec::new(),
    };
    let start = if matches!(mode, Mode::Sharp) {
        graph.stage(0, Network::Restore)?
    } else {
        0
    };
    let network = if matches!(mode, Mode::Anime4K) {
        Network::Medium
    } else {
        Network::Large
    };
    let upscaled = graph.stage(start, network)?;
    if matches!(mode, Mode::Four) {
        graph.stage(upscaled, Network::Small)?;
    }
    Ok(graph.plan())
}

#[derive(Clone, Copy, PartialEq)]
enum Network {
    Small,
    Medium,
    Large,
    Restore,
}

impl Graph {
    fn scale(&self, id: usize) -> u8 {
        if id == 0 {
            1
        } else {
            self.passes[id - 1].output.scale
        }
    }

    fn add(&mut self, inputs: &[usize], color: bool, factor: u8, body: String) -> usize {
        let output = Surface {
            scale: self.scale(inputs[0]) * factor,
            color,
        };
        let shader = self
            .renderer
            .shader(self.passes.len(), inputs.len(), factor, &body);
        self.passes.push(Pass {
            inputs: inputs.to_vec(),
            output,
            shader,
        });
        self.passes.len()
    }

    fn stage(&mut self, source: usize, network: Network) -> Result<usize> {
        let (weights, projection) = match network {
            Network::Small => (include_str!("cnn-2x-s-an.json"), ""),
            Network::Medium => (include_str!("cnn-2x-m-an.json"), "conv2d_7_tf"),
            Network::Large => (include_str!("cnn-2x-l-an.json"), "conv2d_last_tf"),
            Network::Restore => (include_str!("cnn-restore-m-an.json"), "conv2d_out_tf"),
        };
        let model: Model = serde_json::from_str(weights).map_err(|_| invalid_model())?;
        let planes = if network == Network::Large { 2 } else { 1 };
        let depths = if network == Network::Small { 4 } else { 7 };
        let channels = if network == Network::Restore { 1 } else { 3 };
        let mut previous = vec![source];
        let mut features = Vec::new();
        let mut residual = Vec::new();
        for depth in 0..depths {
            let name = match depth {
                0 => "conv2d_tf".into(),
                3 if network == Network::Small => "conv2d_last_tf".into(),
                _ => format!("conv2d_{depth}_tf"),
            };
            let mut next = Vec::new();
            for plane in 0..planes {
                let layer = model.layer(&name, plane)?;
                let body = self.renderer.convolve(layer, previous.len(), depth == 0)?;
                next.push(self.add(&previous, false, 1, body));
            }
            previous = next;
            if network == Network::Small {
                continue;
            }
            // Project every depth into the final RGB correction. Split L's
            // fourteen planes into groups so each pass binds at most seven
            // textures, including a previous partial sum when needed.
            features.extend_from_slice(&previous);
            if depth + 1 == depths || features.len() == 6 && planes == 2 {
                let first_depth = depth + 1 - features.len() / planes;
                let mut partials = Vec::new();
                for channel in 0..channels {
                    let layer = model.layer(projection, channel)?;
                    let mut inputs = features.clone();
                    inputs.extend(residual.get(channel));
                    let body = self
                        .renderer
                        .project(layer, planes, first_depth, features.len())?;
                    partials.push(self.add(&inputs, false, 1, body));
                }
                residual = partials;
                features.clear();
            }
        }
        if network == Network::Small {
            residual = previous;
        }
        let mut inputs = vec![source];
        inputs.extend(residual);
        let restore = network == Network::Restore;
        let body = self.renderer.combine(restore, network == Network::Small);
        Ok(self.add(&inputs, true, if restore { 1 } else { 2 }, body))
    }

    fn plan(self) -> Value {
        // Slot zero means the decoded frame for reads, the host display for
        // writes. Reuse other textures only after their last consumer ran.
        let count = self.passes.len();
        let scale = self.scale(count);
        let mut last_use = vec![0; count + 1];
        for (step, pass) in self.passes.iter().enumerate() {
            for &input in &pass.inputs {
                last_use[input] = step;
            }
        }
        let mut slots = vec![0];
        let mut surfaces = Vec::new();
        let mut busy_through = Vec::new();
        let mut passes = Vec::new();
        for (step, pass) in self.passes.into_iter().enumerate() {
            let inputs: Vec<_> = pass.inputs.iter().map(|&id| slots[id]).collect();
            let target = if step + 1 == count {
                0
            } else {
                let slot = surfaces
                    .iter()
                    .enumerate()
                    .position(|(i, s)| *s == pass.output && busy_through[i] < step)
                    .unwrap_or_else(|| {
                        surfaces.push(pass.output);
                        busy_through.push(0);
                        surfaces.len() - 1
                    });
                busy_through[slot] = last_use[step + 1];
                slot + 1
            };
            slots.push(target);
            passes.push(json!({"inputs":inputs,"target":target,"shader":pass.shader}));
        }
        let vertex = matches!(self.renderer, Renderer::Gl | Renderer::Gles)
            .then(|| self.renderer.gl_shader(include_str!("quad.glsl")));
        json!({"maxWidth":1920,"maxHeight":1080,"scale":scale,
              "surfaces":surfaces,"passes":passes,"vertex":vertex})
    }
}
