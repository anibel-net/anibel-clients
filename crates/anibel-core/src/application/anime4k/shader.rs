use super::{Layer, Renderer, Result, invalid_model};
use std::fmt::Write;

impl Renderer {
    pub(super) fn gl_shader(self, source: &str) -> String {
        if self == Self::Gles {
            format!(
                "#version 300 es\nprecision highp float;\nprecision highp int;\nprecision highp sampler2D;\n{source}"
            )
        } else {
            format!("#version 330 core\n{source}")
        }
    }

    pub(super) fn shader(self, index: usize, count: usize, factor: u8, body: &str) -> String {
        let mut inputs = String::new();
        let mut coordinates = String::new();
        for n in 0..count {
            match self {
                Self::Metal => writeln!(inputs, "\n    texture2d<float, access::read> image{n} [[texture({n})]],"),
                Self::Gl | Self::Gles => writeln!(inputs, "uniform sampler2D image{n};"),
                Self::Direct2D => {
                    write!(coordinates, ", float4 uv{n} : TEXCOORD{n}").unwrap();
                    writeln!(inputs, "Texture2D image{n} : register(t{n});\nSamplerState point{n} : register(s{n});")
                }
            }.unwrap();
        }
        let template = match self {
            Self::Metal => include_str!("stage.metal")
                .replace("LAYER", &index.to_string())
                .replace("COUNT", &count.to_string()),
            Self::Gl | Self::Gles => self.gl_shader(include_str!("stage.glsl")),
            Self::Direct2D => include_str!("stage.hlsl").replace("COORDINATES", &coordinates),
        };
        template
            .replace("INPUTS", &inputs)
            .replace("FACTOR", &factor.to_string())
            .replace("FILTER", body)
    }

    fn tap(self, input: usize, offset: &str) -> String {
        match self {
            Self::Metal => {
                format!("image{input}.read(uint2(clamp(pos + int2({offset}), int2(0), limit)))")
            }
            Self::Gl | Self::Gles => format!(
                "texelFetch(image{input}, clamp(pos + ivec2({offset}), ivec2(0), limit), 0)"
            ),
            Self::Direct2D => format!(
                "image{input}.Sample(point{input}, uv{input}.xy + float2({offset}) * uv{input}.zw)"
            ),
        }
    }

    pub(super) fn convolve(self, layer: &Layer, planes: usize, first: bool) -> Result<String> {
        // Nine column-major matrices for each signed input plane.
        if layer.weights.len() != 16 * 9 * planes * if first { 1 } else { 2 } {
            return Err(invalid_model());
        }
        let mut code = format!("V sum = {};\n", vector(&layer.bias));
        for plane in 0..planes {
            for tap in 0..9 {
                let x = (tap / 3) as i32 - 1;
                let y = (tap % 3) as i32 - 1;
                // Media3 has a bottom-left origin. Flip both the filter
                // and the selection of the subpixel at the end.
                let y = if self == Self::Gles { -y } else { y };
                let sample = self.tap(plane, &format!("{x}, {y}"));
                let positive = plane * 9 + tap;
                let negative = (!first).then_some(positive + planes * 9);
                layer.accumulate(&mut code, &sample, positive, negative);
            }
        }
        Ok(code)
    }

    pub(super) fn project(
        self,
        layer: &Layer,
        planes: usize,
        start: usize,
        count: usize,
    ) -> Result<String> {
        if layer.weights.len() != 7 * planes * 2 * 16 || start * planes + count > 7 * planes {
            return Err(invalid_model());
        }
        let base = if start == 0 {
            vector(&layer.bias)
        } else {
            self.tap(count, "0, 0")
        };
        let mut code = format!("V sum = {base};\n");
        for i in 0..count {
            let positive = (start + i / planes) * 2 * planes + i % planes;
            layer.accumulate(
                &mut code,
                &self.tap(i, "0, 0"),
                positive,
                Some(positive + planes),
            );
        }
        Ok(code)
    }

    pub(super) fn combine(self, restore: bool, small: bool) -> String {
        if restore {
            return format!(
                "V sum = V(clamp({}.rgb + {}.rgb, 0.0, 1.0), 1.0);",
                self.tap(0, "0, 0"),
                self.tap(1, "0, 0")
            );
        }
        // The two output texels lie a quarter pixel on either side of
        // the source center. S is bilinear. M and L use Catmull-Rom.
        let weights: &[(i32, f32)] = if small {
            &[(0, 0.75), (1, 0.25)]
        } else {
            &[
                (-1, -9. / 128.),
                (0, 111. / 128.),
                (1, 29. / 128.),
                (2, -3. / 128.),
            ]
        };
        let step = if self == Self::Direct2D { 2 } else { 1 };
        let mut code = format!(
            "int dx = (pixel.x & 1) * 2 - 1;\n    int dy = (pixel.y & 1) * 2 - 1;\n    int channel = ((pixel.x & 1) + 2 * (pixel.y & 1)) ^ {};\n    V base = V(0.0, 0.0, 0.0, 0.0);\n",
            if self == Self::Gles { 2 } else { 0 }
        );
        for &(y, wy) in weights {
            for &(x, wx) in weights {
                let sample = self.tap(0, &format!("dx * {}, dy * {}", step * x, step * y));
                writeln!(code, "    base += {sample} * {:?};", wx * wy).unwrap();
            }
        }
        let residual = |i| format!("{}[channel]", self.tap(i, "0, 0"));
        let correction = if small {
            residual(1)
        } else {
            format!(
                "V({}, {}, {}, 0.0).rgb",
                residual(1),
                residual(2),
                residual(3)
            )
        };
        write!(
            code,
            "    V sum = V(clamp(base.rgb + {correction}, 0.0, 1.0), 1.0);"
        )
        .unwrap();
        code
    }
}

impl Layer {
    fn accumulate(
        &self,
        code: &mut String,
        sample: &str,
        positive: usize,
        negative: Option<usize>,
    ) {
        writeln!(code, "    {{ V v = {sample};").unwrap();
        if negative.is_some() {
            code.push_str("      V p = max(v, 0.0), n = max(-v, 0.0);\n");
        } else {
            code.push_str("      V p = v;\n");
        }
        for (matrix, part) in [(Some(positive), "p"), (negative, "n")] {
            let Some(matrix) = matrix else { break };
            for (channel, suffix) in ["r", "g", "b", "a"].iter().enumerate() {
                let start = matrix * 16 + channel * 4;
                let column = &self.weights[start..start + 4];
                if column.iter().any(|weight| *weight != 0.0) {
                    writeln!(code, "      sum += {part}.{suffix} * {};", vector(column)).unwrap();
                }
            }
        }
        code.push_str("    }\n");
    }
}

fn vector(v: &[f32]) -> String {
    format!("V({:?}, {:?}, {:?}, {:?})", v[0], v[1], v[2], v[3])
}
