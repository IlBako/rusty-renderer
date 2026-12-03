struct DisplaySettings {
    exposure: f32,
}

@group(0) @binding(0)
var output_texture: texture_2d<f32>;

@group(0) @binding(1)
var<uniform> display_settings: DisplaySettings;


struct VertexOutput{
    @builtin(position) clip_position: vec4<f32>,
}

@vertex
fn vs_main(@builtin(vertex_index) in_vertex_index: u32) -> VertexOutput {
    var out: VertexOutput;

    // Generate UV coordinates for an oversized full-screen triangle: (0,0), (2,0), (0,2)
    let uv = vec2<f32>(
        f32((in_vertex_index << 1u) & 2u),
        f32(in_vertex_index & 2u)
    );

    // Map UVs to clip space
    out.clip_position = vec4<f32>(uv*2.0 - 1.0, 0.0, 1.0);

    return out;
}

// Fragment shader
@fragment
fn fs_main(in: VertexOutput) -> @location(0) vec4<f32> {
    let pixel_coords = vec2<i32>(in.clip_position.xy);
    let texel = textureLoad(output_texture, pixel_coords, 0);

    // 1. Scale radiance by exposure (2^EV)
    let exposure_multiplier = exp2(display_settings.exposure);
    let exposed_color = texel.rgb * exposure_multiplier;

    // 2. Apply Khronos PBR Neutral tone mapping
    let mapped_color = pbr_neutral(exposed_color);

    // Return linear RGB; the render target surface handles sRGB encoding
    return vec4<f32>(mapped_color, texel.a);
}

fn pbr_neutral(color_in: vec3<f32>) -> vec3<f32> {
    const start_compression: f32 = 0.8 - 0.04;
    const desaturation: f32 = 0.15;

    var color = color_in;

    // Toe: lift/offset the darkest channel to remove a slight color cast near black
    let x = min(color.r, min(color.g, color.b));
    let offset = select(0.04, x - 6.25 * x * x, x < 0.08);
    color -= offset;

    // Below the compression threshold, the curve is linear (identity after offset)
    let peak = max(color.r, max(color.g, color.b));
    if (peak < start_compression) {
        return color;
    }

    // Shoulder: compress the peak channel, scale the others to preserve hue
    let d = 1.0 - start_compression;
    let new_peak = 1.0 - d * d / (peak + d - start_compression);
    color *= new_peak / peak;

    // Desaturate toward white as highlights are compressed
    let g = 1.0 - 1.0 / (desaturation * (peak - new_peak) + 1.0);
    return mix(color, vec3<f32>(new_peak), g);
}
