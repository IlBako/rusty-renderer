# rusty_renderer

An interactive GPU path tracer written in Rust with [wgpu](https://wgpu.rs/) and WGSL. The GPU setup, resource management and rendering are written by hand: no game engine or rendering framework.

🚧 Work in progress.

![Path-traced spheres on a ground plane, lit by a sky and two directional lights](docs/screenshot.png)

## Why

A project to learn GPU programming from first principles: how a graphics API is structured, how work and data move between CPU and GPU, and how a renderer turns geometry and light into an image. Each layer is built and understood before the next one is added.

## Current features

- Monte Carlo path tracing in a WGSL compute shader: rays bounce between surfaces (up to 8 bounces), so light reflected by one object colours its neighbours
- Progressive rendering: one sample per pixel per frame, averaged over frames until the image converges, and restarted when the camera or scene changes
- Anti-aliasing by sampling a random point inside each pixel
- The sky lights the scene, and multiple directional lights are sampled explicitly at every bounce, each casting its own shadows
- Energy-conserving Lambertian (diffuse) materials
- HDR output with adjustable exposure and the Khronos PBR Neutral tone mapper
- Scene defined in Rust (spheres, materials, lights, sky) and uploaded to GPU buffers
- Scene editing at runtime: add and remove spheres while the renderer is running
- Blender-style orbit camera with orbit, pan and zoom
- Window resizing and minimising handled without recreating the pipeline

## Technical highlights

- **Path tracing loop without recursion:** WGSL has no recursion, so each path is a loop carrying its throughput. Bounce directions are cosine-weighted (Malley's method on a concentric disk mapping, with a branchless orthonormal basis), so each diffuse bounce multiplies the throughput by exactly the surface albedo.
- **Next-event estimation:** directional lights can never be hit by a random ray, so every path vertex sends a shadow ray to each light. The direct light is weighted by the true Lambertian BRDF (albedo/π).
- **Validated energy conservation:** a "furnace" test scene (a single sphere under a uniform sky) checks that a sphere of albedo 1 disappears and one of albedo 0.5 appears as a flat disc at half the sky's brightness.
- **GPU random numbers:** a PCG hash seeded from the pixel coordinates and a never-resetting frame index gives every pixel an independent random stream each frame, with no generator state stored between frames.
- **Progressive accumulation:** a float storage buffer holds the running mean of each pixel's samples and is updated in place. The first sample after a reset has weight 1 and overwrites the old value, so the buffer never needs clearing.
- **Tone mapping after averaging:** the compute pass writes the unclamped HDR mean to a half-float texture; exposure and tone mapping happen only in the display pass, so changing exposure never restarts the accumulation.
- **Explicit GPU resource management:** hand-written bind group and pipeline layouts, with resources grouped by update frequency: per frame (output image, camera, frame counters, accumulation buffer) and per scene (spheres, materials, lights, scene settings).
- **Growable GPU storage buffers:** scene buffers grow with spare capacity when the scene grows, and the shader reads the real object counts, so unused capacity is never rendered.
- **CPU–GPU data layout:** Rust structs matched byte-for-byte to WGSL alignment rules, with sizes checked at compile time.
- **Type-safe scene references:** objects refer to materials through IDs that only the scene can create, so an object can never point at a missing material.
- **Linear-light pipeline:** all shading is done in linear space; colours picked in sRGB are converted on input, and sRGB encoding happens only when writing to the screen.
- **Quaternion orbit camera:** yaw about the world vertical axis and pitch about the camera's local axis, with no gimbal-lock singularity.
- **Modular architecture:** window and event handling, GPU context, path tracer, display pass, camera and scene are separate modules.

## How a frame is rendered

```text
scene change ─► storage buffers (spheres, materials, lights) + scene settings uniform
camera update ─► camera uniform
every frame  ─► frame index + sample count uniform
                      │
compute pass:   one invocation per pixel traces one jittered path
                ─► running mean in the accumulation buffer (f32)
                ─► HDR output texture (half float, linear)
                      │
render pass:    fullscreen triangle reads the texture,
                applies exposure and PBR Neutral tone mapping ─► window surface (sRGB)
                      │
present
```

## Controls

| Action | Input |
|---|---|
| Orbit | Middle mouse drag |
| Pan | Shift + middle mouse drag |
| Zoom | Mouse wheel |
| Reset camera | Space |
| Add a random sphere | Enter |
| Remove the last sphere | Backspace |
| Exposure up / down (one stop) | P / M |

## Build and run

Requirements:
- Rust 1.85 or newer (the crate uses edition 2024)
- A GPU with DirectX 12 support

```
cargo run --release
```

The wgpu backend is currently set to DX12, so the renderer runs on Windows. wgpu also supports Vulkan and Metal; the backend is selected in `src/main.rs`.

## Project structure

The code is split into two halves: `scene/` describes what is rendered and knows nothing about the GPU, while `render/` owns every GPU resource and converts the scene into GPU layouts.

| Module | Responsibility |
|---|---|
| `main.rs` | Event loop and GPU instance |
| `app.rs` | Window events and input handling |
| `state.rs` | Owns the per-window resources and coordinates each frame |
| `scene.rs` | Scene container, type-safe material IDs, the demo scene and the furnace test scene |
| `scene/camera.rs` | Orbit camera (orbit, pan, dolly) |
| `scene/sphere.rs`, `material.rs`, `light.rs`, `environment.rs` | Scene primitives, materials, lights and sky |
| `scene/color.rs` | sRGB to linear colour conversion |
| `render/gpu.rs` | Surface, device, queue and swapchain configuration |
| `render/tracer.rs` | Compute pipeline, bind groups, accumulation buffer, frame and sample counters, camera and scene uploads |
| `render/display.rs` | Render pipeline that presents the traced image with exposure and tone mapping |
| `render/display_settings.rs` | Display-only settings (exposure) |
| `render/gpu_types.rs` | GPU-side struct layouts, size checks and conversions from scene types |
| `render/storage_buffer.rs` | Storage buffer that grows with the scene |
| `render/output.rs` | HDR output texture shared by the compute and display passes |
| `render/shaders/` | WGSL compute (path tracing) and display (tone mapping) shaders |
| `utils/rng.rs` | Small random number generator (CPU side) |
| `utils/fps.rs` | Frame-rate counter |

## Roadmap

- **Materials:** metal with roughness, glass with refraction, emissive surfaces
- **Lights:** point, spot and area lights, and environment lighting from HDR images
- **Triangle meshes** with per-object position and orientation
- **BVH acceleration structure** for models with hundreds of thousands of triangles
- **Model loading** (glTF)
- **Scene description file** and **export of finished renders** to image files

## References

- M. Pharr, W. Jakob, G. Humphreys, *Physically Based Rendering*, 3rd and 4th editions ([pbr-book.org](https://pbr-book.org/)): Monte Carlo integration and hemisphere sampling
- M. Jarzynski, M. Olano, "Hash Functions for GPU Rendering", *JCGT* 9(3), 2020: the PCG hash
- T. Duff et al., "Building an Orthonormal Basis, Revisited", *JCGT* 6(1), 2017
- Khronos Group, [PBR Neutral tone mapper](https://github.com/KhronosGroup/ToneMapping/tree/main/PBR_Neutral)

## License

MIT
