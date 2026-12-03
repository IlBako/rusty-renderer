struct Camera {
    position: vec3<f32>,
    fov: f32,
    right: vec4<f32>,
    up: vec4<f32>,
    forward: vec4<f32>,
}

struct Ray {
    origin: vec3<f32>,
    dir: vec3<f32>,
}

struct RenderParams {
    frame_idx: u32,
    samples_count: u32,
}

struct Sphere {
    center: vec3<f32>,
    radius: f32,
    material_idx: u32,
}

struct Material {
    albedo: vec3<f32>
}

struct Light {
    color: vec3<f32>,
    intensity: f32,
    direction: vec3<f32>
}

struct SceneSettings {
    sky_color: vec3<f32>,
    sphere_count: u32,
    light_count: u32
}

struct Hit {
    // Distance along the ray, or NO_HIT
    t: f32,
    position: vec3<f32>,
    normal: vec3<f32>,
    material_idx: u32,
}

@group(0) @binding(0)
var output_texture: texture_storage_2d<rgba16float, write>;

@group(0) @binding(1)
var<uniform> camera: Camera;

@group(0) @binding(2)
var<uniform> render_params: RenderParams;

@group(0) @binding(3)
var<storage, read_write> accumulation_buffer: array<vec4f>;

@group(1) @binding(0)
var<storage, read> spheres: array<Sphere>;

@group(1) @binding(1)
var<storage, read> materials: array<Material>;

@group(1) @binding(2)
var<storage, read> lights: array<Light>;

@group(1) @binding(3)
var<uniform> scene_settings: SceneSettings;

// Ray limits
const T_MIN: f32 = 0.001;
const T_MAX: f32 = 1e30;
const NO_HIT: f32 = -1.0;
const EPSILON: f32 = 1e-3;

const MAX_BOUNCES: u32 = 8u;

const DEBUG_RNG: bool = false;

const PI: f32 = 3.141592653589793;

var<private> rng_state: u32;

@compute @workgroup_size(8, 8)
fn main(@builtin(global_invocation_id) global_id: vec3<u32>) {
    let bounds = textureDimensions(output_texture);
    if global_id.x >= bounds.x || global_id.y >= bounds.y {
        return;
    }

    // Seed once per invocation
    init_rng(global_id.xy, render_params.frame_idx);

    var color: vec3<f32>;

    if (DEBUG_RNG) {
        let r = rand_f32();
        let g = rand_f32();
        let b = rand_f32();
        color = vec3<f32>(r, g, b);
    } else {
        let offset = vec2(rand_f32(), rand_f32());
        var ray = camera_ray(global_id.xy, bounds, offset);
        
        var beta = vec3<f32>(1.0);

        for (var bounces = 0u; bounces <= MAX_BOUNCES; bounces++) {
            let hit = closest_hit(ray);

            // Escaped ray: collect sky radiance weighted by throughput and terminate
            if hit.t == NO_HIT {
                color += beta * scene_settings.sky_color;
                break;
            }

            // Ensure the normal faces against the incoming ray
            let normal = select(-hit.normal, hit.normal, dot(hit.normal, -ray.dir) > 0.0);

            // Collect direct light at this vertex BEFORE updating beta for the next bounce (theory §3)
            color += beta * shade(hit, normal);

            // Reached maximum bounces without escaping; no more bounces allowed
            if bounces == MAX_BOUNCES {
                break;
            }

            // Update path throughput (f_r * cos(theta) / p simplifies to albedo)
            beta *= materials[hit.material_idx].albedo;

            // Sample next bounce direction and offset origin to prevent self-intersection
            let next_dir = sample_cosine_hemisphere(normal, vec2<f32>(rand_f32(), rand_f32()));
            ray = Ray(hit.position + normal * EPSILON, next_dir);
        }
    }

    let sample = vec4f(color, 1.0);

    let idx = global_id.y * bounds.x + global_id.x;
    let weight = 1.0 / f32(render_params.samples_count);
    let mean = mix(accumulation_buffer[idx], sample, weight);
    accumulation_buffer[idx] = mean;

    textureStore(output_texture, global_id.xy, mean);
}

// PCG hash function to scramble bits without spatial patterns (stripes/diagonals)
fn pcg_hash(input: u32) -> u32{
    let state = input * 747796405u + 2891336453u;
    let word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

// Initializes the per-invocation seed from pixel coordinates and frame index
fn init_rng(pixel: vec2<u32>, frame_index: u32) {
    // Combine x, y, and frame_index using large primes and cascading hashes
    // to ensure asymmetry
    let seed = pcg_hash(pixel.x) ^ pcg_hash(pixel.y * 1973u) ^ pcg_hash(frame_index * 9277u);
    rng_state = pcg_hash(seed);
}

// Advances state and returns a uniform f32 strictly in [0.0, 1.0)
fn rand_f32() -> f32 {
    rng_state = pcg_hash(rng_state);
    // Keep only the top 24 bits (f32 has 23 mantissa bits + 1 implicit bit).
    // Max value is 16777215 / 16777216 = 0.99999994, so it can NEVER reach 1.0.
    return f32(rng_state >> 8u) / f32(1u << 24u);
}

fn sample_uniform_disk(point: vec2f) -> vec2f {
    let offset = 2*point - vec2f(1,1);
    if (offset.x == 0 && offset.y == 0){
        return vec2f(0,0);
    }

    var r: f32;
    var theta: f32;

    if (abs(offset.x) > abs(offset.y)) {
        r = offset.x;
        theta = PI/4.0 * (offset.y / offset.x);
    } else {
        r = offset.y;
        theta = PI/2.0 - PI/4.0 * (offset.x / offset.y);
    }

    return r * vec2f(cos(theta), sin(theta));
}

// Builds a right-handed orthonormal basis around a unit normal n
fn build_onb(n: vec3f) -> mat3x3f {
    let s = select(-1.0, 1.0, n.z >= 0.0);
    let a = -1.0 / (s + n.z);
    let b = n.x * n.y * a;
    let tangent = vec3f(1.0 + s * n.x * n.x * a, s * b, -s * n.x);
    let bitangent = vec3f(b, s + n.y * n.y * a, -n.y);
    return mat3x3f(tangent, bitangent, n);
}

// Implementation of Malley's method for Cosine-weighted hemisphere sampling
fn sample_cosine_hemisphere(normal: vec3f, point: vec2f) -> vec3f {
    let disk_sample = sample_uniform_disk(point);
    let z= sqrt(max(1.0 - disk_sample.x*disk_sample.x - disk_sample.y*disk_sample.y, 0));
    let local_dir = vec3f(disk_sample.xy, z);
    return build_onb(normal) * local_dir;
}

// Ray from the camera to the given pixel.
fn camera_ray(pixel: vec2<u32>, bounds: vec2<u32>, offset: vec2<f32>) -> Ray {
    let aspect_ratio = f32(bounds.x) / f32(bounds.y);

    // Sub-Pixel position
    let uv = (vec2f(pixel) + offset) / vec2f(bounds);

    // Point on the image plane at distance 1: [-1, 1] with y up,
    // scaled by the field of view and the aspect ratio
    var screen_pos = vec2f(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0) * tan(camera.fov / 2.0);
    screen_pos.x *= aspect_ratio;

    // x·right + y·up + forward
    let camera_ray = screen_pos.x * camera.right + screen_pos.y * camera.up + camera.forward;

    return Ray(camera.position, normalize(camera_ray.xyz));
}

// Nearest sphere hit along the ray. Returns a Hit with t = NO_HIT if nothing is hit.
fn closest_hit(ray: Ray) -> Hit {
    var closest_t = T_MAX;
    var closest_sphere: Sphere;
    var hit_anything = false;

    for (var i = 0u; i < scene_settings.sphere_count; i++) {
        // Passing closest_t as the upper limit only accepts hits nearer than the best so far
        let t = hit_sphere(spheres[i], ray, T_MIN, closest_t);
        if t != NO_HIT {
            closest_t = t;
            closest_sphere = spheres[i];
            hit_anything = true;
        }
    }

    if !hit_anything {
        return Hit(NO_HIT, vec3f(0.0), vec3f(0.0), 0);
    }

    let position = ray.origin + closest_t * ray.dir;
    let normal = (position - closest_sphere.center) / closest_sphere.radius;
    return Hit(closest_t, position, normal, closest_sphere.material_idx);
}

// True if anything blocks the path from `point` along `dir`.
// Stops at the first hit: a shadow ray only needs to know whether something is in the way.
fn in_shadow(point: vec3<f32>, dir: vec3<f32>) -> bool {
    let ray = Ray(point, dir);
    for (var i = 0u; i < scene_settings.sphere_count; i++) {
        if hit_sphere(spheres[i], ray, T_MIN, T_MAX) != NO_HIT {
            return true;
        }
    }
    return false;
}

fn shade(hit: Hit, normal: vec3<f32>) -> vec3<f32> {
    let brdf = materials[hit.material_idx].albedo / PI;
    var total_light = vec3<f32>(0.0);

    for (var i = 0u; i < scene_settings.light_count; i++) {
        let current_light = lights[i];
        let diffuse = max(dot(normal, current_light.direction), 0.0);

        // Start the shadow ray slightly off the surface so it does not hit its own sphere
        if (diffuse == 0.0 || in_shadow(hit.position + EPSILON * normal, current_light.direction)) {
            continue;
        }

        total_light += brdf * current_light.color * current_light.intensity * diffuse;
    }

    return total_light;
}

// Distance along the ray to the first intersection with the sphere in [t_min, t_max),
// or NO_HIT.
fn hit_sphere(s: Sphere, ray: Ray, t_min: f32, t_max: f32) -> f32 {
    let oc = ray.origin - s.center;
    let h = dot(ray.dir, oc);
    let c = dot(oc, oc) - s.radius * s.radius;
    let discriminant = h * h - c;

    if discriminant < 0.0 {
        return NO_HIT;
    }

    let sqd = sqrt(discriminant);

    var t = -h - sqd;
    if t >= t_min && t < t_max {
        return t;
    }

    t = -h + sqd;
    if t >= t_min && t < t_max {
        return t;
    }

    return NO_HIT;
}
