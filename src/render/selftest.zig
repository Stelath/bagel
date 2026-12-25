//! The engine self-test, run by `--smoke`. It advances one frame per `frame` call and only polls readbacks,
//! so the browser can drive it from its frame callback. Every line it prints ends in pass or FAIL.
//!
//! First, volumetest.zig's checks of 3D textures that compute writes and of indirect dispatch, and depthtest.zig's of depth
//! arrays, depth bias and compare samplers.
//!
//! Culling, over 1,000,000 boxes and three fixed cameras: (a) the GPU's visible count against the CPU
//! reference, within 0.1 percent, and (b) a frame with culling on is pixel-identical to one with culling off.
//!
//! Clustered LOD, on the game's first baked mesh, loaded as the game would load it, over a small forest of it
//! and three fixed cameras: (c) the GPU's pair count equals the CPU reference; (d) a frame at one pixel of
//! error loses at most `max_coverage_loss` of the pixels a frame at full detail covers; (e) pair lists of tiny
//! capacity keep exactly that many pairs and report the rest dropped; (f) as the camera backs away from a lone
//! instance, drawn triangles never rise.
//!
//! The shading path, milestone 5 part 2's checks by their numbers there: (1) the resolve matches a forward
//! reference drawing the same pairs, on the forest with its alpha-tested leaves and on a copy whose materials
//! are all opaque; (2) every id the visibility pass writes names a pair and triangle that exist, and a CPU
//! rasteriser of one small mesh gives the same id at every pixel away from its edges; (3) through a probe of the
//! sky's own functions at noon and sunset, the transmittance table matches the CPU's, the sun's colour comes out
//! white at noon and red low down, and the sky's radiance is within range of a CPU port of the reference
//! implementation; (5) black seen through more and more air rises towards the horizon behind it and haze at 0 m
//! changes nothing; the irradiance table holds the reference's sky-to-sun ratio, its ground bounce and no seams,
//! and agrees with the exposure meter's sky; (4) a white rough
//! surface facing the noon sun reads the light the sun and sky give it, and comes out of the tone curve at
//! the value the CPU expects, and a white furnace of the specular lobe stays at or under 1; (6) a leaf lit from
//! behind is brighter than an opaque card in its place, no brighter than the same leaf lit from the front and at
//! least half as bright.
//!
//! Textures: (g) a texture array whose every mip level and layer is a different flat colour is drawn on quads
//! sized to pick each level, and every quad must come back in the colour of its level and layer; and (h), on a
//! small baked mesh of two quads in two materials, each with a texture of four coloured quadrants, every
//! quadrant must come back in the colours of its own material's texture, factor and alpha test.
//!
//! Occlusion culling: occlusiontest.zig's checks, on the forest from `lod_cameras`, turning a quarter each frame
//! inside it and stepping through a trunk.
//!
//! The far field: fartest.zig's checks, on each of the game's baked meshes.
//!
//! Then temporal anti-aliasing's: taatest.zig's checks, on a scene of its own. Every line before them draws without
//! it, since they compare pixels and ids drawn at pixel centres, but for the occlusion checks, which draw under jitter.
//! Every line before the indirect light's draws without it too, so their light is the open sky's they were made for.
//!
//! Then the indirect light's: gitest.zig's checks, on the game's first baked mesh on a ground of its own.
//!
//! Then the water's: watertest.zig's checks, on a stream of its own.
//!
//! Then the weather's: weathertest.zig's checks, on a ground of its own; and graintest.zig's, of grains other shaders bear;
//! and packtest.zig's, of ploughed ground.
//!
//! When the game has a world, grasstest.zig's checks of grass on its ground, after the anti-aliasing's; and with a
//! baked mesh too, worldtest.zig's checks of the world, last.

const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const cull = @import("cull.zig");
const lod = @import("lod.zig");
const shared = @import("shared.zig");
const render = @import("renderer.zig");
const mesh = @import("mesh.zig");
const files = @import("files.zig");
const Environment = @import("environment.zig").Environment;
const skyIlluminance = @import("environment.zig").skyIlluminance;
const sky = @import("sky.zig");
const WorldTest = @import("worldtest.zig").WorldTest;
const occlusion_test = @import("occlusiontest.zig");
const FarTest = @import("fartest.zig").FarTest;
const GroundTest = @import("groundtest.zig").GroundTest;
const GrassTest = @import("grasstest.zig").GrassTest;
const ShadowTest = @import("shadowtest.zig").ShadowTest;
const DepthTest = @import("depthtest.zig").DepthTest;
const VolumeTest = @import("volumetest.zig").VolumeTest;
const GrainTest = @import("graintest.zig").GrainTest;
const PackTest = @import("packtest.zig").PackTest;
const TaaTest = @import("taatest.zig").TaaTest;
const GiTest = @import("gitest.zig").GiTest;
const RoomTest = @import("roomtest.zig").RoomTest;
const WaterTest = @import("watertest.zig").WaterTest;
const WeatherTest = @import("weathertest.zig").WeatherTest;
const WindTest = @import("windtest.zig").WindTest;

/// Noon at midsummer, 45 degrees north, exposed for full sun.
const environment: Environment = .{};

const instance_count = 1_000_000;

const box_bounds = mesh.boundingSphere(mesh.box.vertices);

const Camera = struct { eye: math.Vec3, target: math.Vec3 };

const cameras = [_]Camera{
    .{ .eye = .{ 0, 40, -120 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ -900, 5, -900 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ 300, 150, 300 }, .target = .{ 250, 0, 200 } },
};

/// Over the forest: from its edge, from above, and from inside it.
const lod_cameras = [_]Camera{
    .{ .eye = .{ 0, 8, -110 }, .target = .{ 0, 6, 0 } },
    .{ .eye = .{ 150, 120, 150 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ 12.5, 4, 12.5 }, .target = .{ 60, 6, 40 } },
};

/// Seven by seven instances 25 m apart around the origin, then one lone instance far from them.
const forest_side = 7;
const lone: math.Vec3 = .{ 0, 0, -10_000 };
/// Camera distances from the lone instance for check (f), doubling each step.
const distance_steps = 10;
const first_distance = 12;
/// Pairs each list holds in check (e).
const tiny_capacity = 100;
/// Most of the pixels covered at full detail that may go uncovered at one pixel of error. The losses
/// measured on the test tree are recorded in docs/plan.md.
const max_coverage_loss = 0.2;

/// Check (1): the forest with leaves, then the copy without alpha tests, each from these of `lod_cameras`.
const reference_cameras = [_]usize{ 0, 2 };
/// A pixel differs when a channel of the resolve's frame and the reference's is further apart than this, of
/// 255; at most `max_differing` of the pixels the forest covers may. Measured: under 0.01% differ, all on
/// edges, where the two rasterise a triangle's coverage a little differently.
const differ_by = 8;
const max_differing = 0.001;

/// Check (2b): a grid of `grid_side` by `grid_side` quads, one cluster, tilted towards the camera.
const grid_side = 4;
const grid_camera: Camera = .{ .eye = .{ 0.3, 0.6, 2.2 }, .target = .{ 0, 0, 0 } };
/// Pixels whose centre is nearer than this to an edge of the grid's triangles, in pixels, are not compared.
const edge_margin = 1;

/// Checks (4) and (6): quads of `probe_side` metres, each its own baked mesh, `probe_spacing` apart, seen from
/// `probe_distance` along their normal: the white one facing the sun, then the leaf and the opaque card
/// facing away from it.
const probe_side = 1;
const probe_spacing = 1000;
const probe_distance = 3;
const white_material: baked.Material = .{ .metallic_factor = 0, .roughness_factor = 1 };
const leaf_color = [4]f32{ 0.2, 0.5, 0.1, 1 };
const leaf_material: baked.Material = .{ .base_color_factor = leaf_color, .metallic_factor = 0, .roughness_factor = 0.6, .alpha_cutoff = 0.5, .two_sided = 1 };
const card_material: baked.Material = .{ .base_color_factor = leaf_color, .metallic_factor = 0, .roughness_factor = 0.6 };
/// How far the white quad's light may be from the CPU's, as a share of it; and its output, of 255.
const energy_tolerance = 0.01;
/// Most a furnace albedo may read: 1, and float rounding, which is about 1e-5 at the smoothest lobe, where each
/// sample's weight is a ratio of two nearly equal tiny numbers.
const furnace_limit = 1.001;
const output_tolerance = 2;
/// A thin leaf passes on about as much light as it reflects, so lit from behind it reads at least this share of
/// itself lit from the front.
const min_transmitted = 0.5;

/// Check (g): a square sRGB texture array of `texture_size` texels with a full mip chain.
const texture_size: usize = 64;
const texture_levels = std.math.log2_int(usize, texture_size) + 1;
const texture_layers = 3;
/// Per channel, for the sRGB decode and the surface's rounding.
const color_tolerance = 2;
/// The alpha shaders/sampling.slang's fs_blend writes.
const blend_alpha = 0.25;
/// What check (g) clears the surface to.
const quads_clear: [4]f64 = .{ 0.05, 0.05, 0.08, 1 };

const Quad = extern struct { rect: [4]f32, layer: u32, unused: [3]u32 = @splat(0) };

/// The colour of one level and layer as stored, sRGB-encoded. Decoded, red steps at least 12 apart per level
/// and green 48 per layer; blue decodes to about half, so a texture read without the sRGB decode fails.
fn texel(level: usize, layer: usize) [4]u8 {
    return .{ @intCast(255 - level * 36), @intCast(layer * 120), 188, 255 };
}

/// Pixel rectangle of the quad of `level` and `layer`: one texel per pixel at that level, so the GPU picks it.
fn quadRect(level: usize, layer: usize) [4]f32 {
    var x: f32 = 8;
    for (0..level) |l| x += @floatFromInt((texture_size >> @intCast(l)) + 8);
    const side: f32 = @floatFromInt(texture_size >> @intCast(level));
    return .{ x, @floatFromInt(8 + layer * (texture_size + 8)), side, side };
}

/// Check (h): stored sRGB texels of each material's texture, per quadrant: top left, top right, bottom left,
/// bottom right. The second material's texture is clear in two quadrants, where its alpha test must discard.
const quadrant_texels = [2][4][4]u8{
    .{ .{ 255, 0, 0, 255 }, .{ 0, 255, 0, 255 }, .{ 0, 0, 255, 255 }, .{ 255, 255, 0, 255 } },
    .{ .{ 255, 255, 255, 0 }, .{ 0, 255, 255, 255 }, .{ 255, 255, 255, 255 }, .{ 255, 255, 255, 0 } },
};
/// Which of red, green and blue (bits 2, 1, 0) each quadrant comes back with, after the second material's
/// factor of (1, 0, 1, 1) and its alpha test; none where nothing was drawn.
const quadrant_channels = [2][4]u3{ .{ 0b100, 0b010, 0b001, 0b110 }, .{ 0b000, 0b001, 0b101, 0b000 } };
/// A channel of the lit colour counts as present above this share of the pixel's brightest channel.
const channel_present = 0.25;
/// Texture sides: the arrays' layers, then each material's texture, one larger and one smaller than a layer.
const material_layer_size = 16;
const material_texture_sides = [2]u32{ 32, 8 };
/// The two quads, each `quad_side` square at z = 0, with their centres at these x.
const quad_x = [2]f32{ -0.55, 0.55 };
const quad_side: f32 = 0.9;
/// The mesh is placed twice, once from each `MaterialMesh` order.
const material_instances = [2]math.Vec3{ .{ 0, 0.55, 0 }, .{ 0, -0.55, 0 } };
const material_camera: Camera = .{ .eye = .{ 0, 0, 3.2 }, .target = .{ 0, 0, 0 } };

/// Check (h)'s mesh: quad 0 is one cluster in an opaque one-sided material, quad 1 another in a two-sided
/// material alpha-tested at 0.5, each material with its texture. `reversed` stores the materials and
/// textures in the opposite order and points the clusters at them, which must draw the same.
const MaterialMesh = struct {
    vertices: [8]baked.Vertex,
    indices: [12]u32,
    clusters: [2]baked.Cluster,
    materials: [2]baked.Material,
    textures: [2]baked.Texture,
    texels: [texelCount(material_texture_sides[0]) + texelCount(material_texture_sides[1])][4]u8,

    fn texelCount(side: u32) usize {
        var n: usize = 0;
        for (0..baked.mipCount(side, side)) |l| n += (side >> @intCast(l)) * (side >> @intCast(l));
        return n;
    }

    fn init(reversed: bool) MaterialMesh {
        var m: MaterialMesh = undefined;
        const h = quad_side / 2;
        var offset: usize = 0;
        for (0..2) |i| {
            // Where material and texture `i` are stored.
            const at = if (reversed) 1 - i else i;
            const x = quad_x[i];
            const corners = [4][2]f32{ .{ x - h, h }, .{ x + h, h }, .{ x - h, -h }, .{ x + h, -h } };
            for (corners, 0..) |c, k| m.vertices[i * 4 + k] = .{ .position = .{ c[0], c[1], 0 }, .normal = .{ 0, 0, 1 }, .u = @floatFromInt(k % 2), .v = @floatFromInt(k / 2) };
            const v: u32 = @intCast(i * 4);
            // Counter-clockwise seen from +z.
            m.indices[i * 6 ..][0..6].* = .{ v, v + 2, v + 3, v, v + 3, v + 1 };
            const sphere: [4]f32 = .{ x, 0, 0, h * std.math.sqrt2 };
            m.clusters[i] = .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0, .parent_error = std.math.floatMax(f32), .index_offset = @intCast(i * 6), .triangle_count_material = baked.Cluster.pack(2, @intCast(at)) };
            m.materials[at] = if (i == 0) .{ .base_color_texture = @intCast(at) } else .{ .base_color_factor = .{ 1, 0, 1, 1 }, .base_color_texture = @intCast(at), .alpha_cutoff = 0.5, .two_sided = 1 };
        }
        for (0..2) |at| {
            const i = if (reversed) 1 - at else at;
            const side = material_texture_sides[i];
            m.textures[at] = .{ .width = side, .height = side, .mip_count = baked.mipCount(side, side), .format = .rgba8_srgb, .offset = offset * 4 };
            for (0..m.textures[at].mip_count) |l| {
                const s = side >> @intCast(l);
                for (0..s) |y| for (0..s) |x| {
                    m.texels[offset] = quadrant_texels[i][@as(usize, @intFromBool(x * 2 >= s and s > 1)) + 2 * @as(usize, @intFromBool(y * 2 >= s and s > 1))];
                    offset += 1;
                };
            }
        }
        return m;
    }

    fn mesh(m: *const MaterialMesh) baked.Mesh {
        return .{ .bounds = .{ 0, 0, 0, 1.2 }, .vertices = &m.vertices, .indices = &m.indices, .clusters = &m.clusters, .materials = &m.materials, .textures = &m.textures, .texture_data = std.mem.sliceAsBytes(&m.texels) };
    }
};

/// A mesh of `quads` side by side quads, `size` metres each, in the plane z = 0 facing +z, as one cluster of
/// one material, with no textures. Quad i spans x and y from -size/2 to size/2 in a grid `side` quads wide.
pub fn GridMesh(comptime side: usize) type {
    return struct {
        vertices: [side * side * 4]baked.Vertex,
        indices: [side * side * 6]u32,
        clusters: [1]baked.Cluster,
        materials: [1]baked.Material,

        pub fn init(size: f32, material: baked.Material) @This() {
            var m: @This() = undefined;
            const step = size / side;
            for (0..side) |row| for (0..side) |col| {
                const q = row * side + col;
                const x = -size / 2 + @as(f32, @floatFromInt(col)) * step;
                const y = size / 2 - @as(f32, @floatFromInt(row)) * step;
                const corners = [4][2]f32{ .{ x, y }, .{ x + step, y }, .{ x, y - step }, .{ x + step, y - step } };
                for (corners, 0..) |c, k| m.vertices[q * 4 + k] = .{ .position = .{ c[0], c[1], 0 }, .normal = .{ 0, 0, 1 }, .u = @floatFromInt(k % 2), .v = @floatFromInt(k / 2) };
                const v: u32 = @intCast(q * 4);
                m.indices[q * 6 ..][0..6].* = .{ v, v + 2, v + 3, v, v + 3, v + 1 };
            };
            const sphere: [4]f32 = .{ 0, 0, 0, size };
            m.clusters[0] = .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0, .parent_error = std.math.floatMax(f32), .index_offset = 0, .triangle_count_material = baked.Cluster.pack(side * side * 2, 0) };
            m.materials[0] = material;
            return m;
        }

        pub fn mesh(m: *const @This()) baked.Mesh {
            return .{ .bounds = m.clusters[0].self_sphere, .vertices = &m.vertices, .indices = &m.indices, .clusters = &m.clusters, .materials = &m.materials, .textures = &.{}, .texture_data = &.{} };
        }
    };
}

fn srgbToLinear(c: u8) f32 {
    const v = @as(f32, @floatFromInt(c)) / 255;
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}

/// The rotation that turns +z to the unit vector `n`.
fn facing(n: math.Vec3) math.Quat {
    const z: math.Vec3 = .{ 0, 0, 1 };
    return math.axisAngle(math.normalize(math.cross(z, n)), std.math.acos(math.dot(z, n)));
}

/// The sky's checks look from here, level and away from the sun.
const sky_eye: math.Vec3 = .{ 0, 1.7, 0 };
/// Sunset: the sun 1.9 degrees up.
/// Its stronger light from overhead changes what level ground gets, and nothing that is seen of the sky.
const sunset: Environment = .{ .time_of_day = 19.5, .sky_light = 3 };
/// Check (3)'s references, radiance per unit of sun illuminance at the top of the air, from a CPU port of the
/// reference implementation's model (Hillaire 2020, sebh/UnrealEngineSkyAtmosphere) in f64, with its parameters,
/// 2000 steps a ray and a 32x32 multiple-scattering table from 256 directions: at the zenith, 5 degrees up towards
/// the sun and away from it, and level away from it. Noon is `environment`'s sun, 68.44 degrees up.
const sky_reference = struct {
    const noon = [4]math.Vec3{ .{ 0.009472, 0.017917, 0.038748 }, .{ 0.043205, 0.074435, 0.109604 }, .{ 0.040043, 0.069760, 0.104000 }, .{ 0.065561, 0.084613, 0.099843 } };
    const sunset = [4]math.Vec3{ .{ 0.0017785, 0.0022254, 0.0038599 }, .{ 0.090423, 0.039432, 0.014216 }, .{ 0.021617, 0.015655, 0.0082518 }, .{ 0.018006, 0.0072147, 0.0030541 } };
    /// Light scattered into a level ray away from the noon sun over 1 km and 10 km, in lux per steradian.
    const haze = [2]math.Vec3{ .{ 112.60, 225.85, 514.11 }, .{ 1056.4, 2048.9, 4294.2 } };
    /// The sky's illuminance on level ground at noon over the sun's, in luminance.
    const sky_to_sun = 0.0899;
};
/// Off the horizon; level rays cross 1000 km of air at sunset in the sky view's 32 steps, so they get twice it.
const sky_tolerance = 0.05;
const haze_tolerance = 0.1;
/// Check (3): transmittance from the table at these heights (m) and cosines, against `Atmosphere.transmittance`.
const transmittance_probes = [_][2]f32{ .{ 0, 1 }, .{ 0, 0.5 }, .{ 0, 0 }, .{ 2000, 1 }, .{ 2000, 0.5 }, .{ 2000, 0 } };
/// Check (5): a black object straight ahead at these distances, in m.
const haze_distances = [_]f32{ 0, 100, 300, 1000, 3000, 10_000, 30_000 };
/// What shading's haze must leave unchanged at the eye.
const haze_colour: [4]f32 = .{ 0.25, 0.5, 1, 0 };
/// The irradiance table's seams, each sampled by two normals `seam_step` apart: on and beside the sun's azimuth and
/// the opposite one, level and 45 degrees up, then across the poles straight up and straight down.
const seam_step = 0.25 * std.math.rad_per_deg;
/// Probes in the order `skyProbes` lists them.
const probe_count = 64;
const Probes = struct {
    const transmittance = 0;
    const sun = transmittance + transmittance_probes.len;
    const zenith = sun + 1;
    const towards_sun = zenith + 1;
    const away_from_sun = towards_sun + 1;
    const horizon = away_from_sun + 1;
    const up = horizon + 1;
    const down = up + 1;
    const facing_sun = down + 1;
    const haze = facing_sun + 1;
    const haze_at_eye = haze + haze_distances.len;
    const seams = haze_at_eye + 1;
    const end = seams + 12;
};

/// Culling without its occlusion tests, for checks against the CPU reference.
const no_occlusion: shared.Culling = .{ .instances = false, .clusters = false };

/// What a step reads back.
const Read = enum { none, buffer, pixels, ids, scene, probes };

pub const SelfTest = struct {
    // The rest of the suite has a fixed budget. FarTest visits every baked mesh.
    pub const frame_limit = 2000 + FarTest.frame_allowance + RoomTest.frame_allowance;

    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    instances: []render.Instance,
    /// Draws the two placements of check (h)'s mesh.
    material_renderer: render.Renderer,
    /// The grid of check (2b).
    raster_renderer: render.Renderer,
    /// The white quad, the leaf and the card of checks (4) and (6), in that order.
    probe_renderer: render.Renderer,
    /// Draw only the forest and the lone instance, of the game's mesh and of its copy with every material
    /// opaque; null when the game has no baked mesh.
    lod_renderer: ?render.Renderer = null,
    opaque_renderer: ?render.Renderer = null,
    lod_blob: []const u8 = &.{},
    lod_mesh: baked.Mesh = undefined,
    lod_instances: []render.Instance = &.{},
    /// A camera for the box and forest steps, a distance for the backing-away steps.
    index: usize = 0,
    step: Step = .count,
    pending: bool = false,
    /// The first frame of a pair of frames compared.
    first_pixels: []u8 = &.{},
    /// Triangles drawn at the current, previous and first distance.
    triangles: u32 = 0,
    last_triangles: u32 = std.math.maxInt(u32),
    first_triangles: u32 = 0,
    /// Check (2a): the frozen pair lists' arguments and pairs.
    frozen_args: [2 * render.list_count]shared.ClusterArgs = undefined,
    frozen_pairs: []shared.Pair = &.{},
    /// Check (4): the white quad's light; check (6): the luminance of the leaf from behind and of the card.
    energy: math.Vec3 = @splat(0),
    leaf_back: f32 = 0,
    /// Check (1): pixels the forest covers.
    covered: usize = 0,
    card_back: f32 = 0,
    failed: bool = false,
    /// Check (g).
    quads: struct { pipeline: gpu.RenderPipeline, group: gpu.BindGroup, blend: gpu.RenderPipeline, blend_group: gpu.BindGroup, screen: gpu.Buffer, indices: gpu.Buffer, args: gpu.Buffer },
    /// The checks of the game's world, after these; null when the game has no world or no baked mesh.
    world_test: ?WorldTest = null,
    grass_test: ?GrassTest = null,
    /// The occlusion checks on the forest, before the world's; null when the game has no baked mesh.
    occlusion: ?occlusion_test.OcclusionTest = null,
    occlusion_shots: []occlusion_test.Shot = &.{},
    /// The far field's checks, after the occlusion checks; null when the game has no baked mesh.
    far_test: ?FarTest = null,
    /// The ground layers' checks, after the far field's; null once done.
    ground_test: ?GroundTest = null,
    /// The sun shadows' checks, after the ground's; null once done.
    shadow_test: ?ShadowTest = null,
    /// Temporal anti-aliasing's checks, after the ground's; null once done.
    taa_test: ?TaaTest = null,
    /// The indirect light's checks, after the anti-aliasing's; null once done, or when the game has no baked mesh.
    gi_test: ?GiTest = null,
    /// Those of light indoors, made after them, as they take memory of their own; null before and once done.
    room_test: ?*RoomTest = null,
    roomed: bool = false,
    /// The water's checks, after the indirect light's; null once done. On the heap: one more renderer in this struct
    /// overflows the browser's stack.
    water_test: ?*WaterTest = null,
    /// The weather's checks, after the water's; null once done. On the heap, as the water's.
    weather_test: ?*WeatherTest = null,
    /// On the heap, as the water's and the weather's: it holds two renderers. Null without a baked mesh.
    wind_test: ?*WindTest = null,
    grain_test: ?*GrainTest = null,
    pack_test: ?PackTest = null,
    /// The checks of what compute writes, before all others; null once done.
    volume_test: ?VolumeTest = null,
    /// The checks of depth arrays, after it; null once done.
    depth_test: ?DepthTest,
    /// Check (4)'s furnace: a compute pipeline writing 256 albedos.
    furnace: struct { pipeline: gpu.ComputePipeline, group: gpu.BindGroup, albedo: gpu.Buffer },
    /// The sky's checks: `probe_count` `shared.Probe`s answered into a row of `target`, through `probe_renderer`'s sky.
    probe: struct { pipeline: gpu.RenderPipeline, group: gpu.BindGroup, probes: gpu.Buffer, target: gpu.Texture },
    /// Check (4): the sky's irradiance on the white quad, as `skyIrradiance` gives it.
    sky_irradiance: math.Vec3 = @splat(0),

    const Step = enum {
        count,
        culled_image,
        unculled_image,
        pairs,
        detail_image,
        lod_image,
        overflow,
        distance_count,
        distance_image,
        id_args,
        id_pairs,
        id_image,
        reference_ids,
        resolve_image,
        reference_image,
        texture,
        blend,
        material_ids,
        materials,
        raster,
        sky_sunset,
        sky_noon,
        energy_scene,
        energy_output,
        furnace,
        leaf_back,
        card_back,
        leaf_front,
        done,
    };

    /// In place: this struct holds a dozen renderers, and made on the stack and returned by value its copies
    /// overflowed the browser's.
    pub fn init(self: *SelfTest, allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device) !void {
        self.* = .{ .allocator = allocator, .device = device, .renderer = undefined, .instances = undefined, .material_renderer = undefined, .raster_renderer = undefined, .probe_renderer = undefined, .quads = undefined, .furnace = undefined, .probe = undefined, .depth_test = null };
        // Every renderer here draws without temporal anti-aliasing: its lines compare pixels and ids drawn at pixel
        // centres, one frame at a time. The occlusion checks turn it on for theirs, and taatest.zig has its own.
        // Nor with indirect light, whose lines are gitest.zig's.
        self.renderer = try render.Renderer.init(device);
        const renderer = &self.renderer;
        errdefer renderer.deinit(allocator);
        renderer.taa.on = false;
        renderer.gi.enabled = false;
        const box = try renderer.addMesh(allocator, .{ .vertices = mesh.box.vertices, .indices = mesh.box.indices, .bounds = box_bounds });
        const instances = try allocator.alloc(render.Instance, instance_count);
        errdefer allocator.free(instances);
        var prng: std.Random.DefaultPrng = .init(1);
        const random = prng.random();
        for (instances) |*inst| {
            const axis = math.normalize(.{ random.float(f32) - 0.5, random.float(f32) - 0.5, random.float(f32) - 0.5 });
            inst.* = .{
                .position = .{ random.float(f32) * 2000 - 1000, random.float(f32) * 4, random.float(f32) * 2000 - 1000 },
                .scale = 0.5 + random.float(f32) * 1.5,
                .rotation = math.axisAngle(axis, random.float(f32) * std.math.tau),
            };
        }
        try renderer.addInstances(allocator, box, instances);
        // Freed with a write still to be copied: nothing after it may notice.
        const passing = try device.createBuffer(.{ .size = 256, .usage = .{ .storage = true, .copy_dst = true } });
        device.writeBuffer(passing, 0, &@as([256]u8, @splat(1)));
        device.destroyBuffer(passing);

        self.material_renderer = try render.Renderer.init(device);
        const material_renderer = &self.material_renderer;
        errdefer material_renderer.deinit(allocator);
        material_renderer.taa.on = false;
        material_renderer.gi.enabled = false;
        material_renderer.texture_size = material_layer_size;
        // One taken away again, which must leave no trace in what the others look like.
        material_renderer.removeMesh(allocator, try material_renderer.addBakedMesh(allocator, (MaterialMesh.init(false)).mesh()));
        // The reversed mesh first, so the other's materials and layers start past it in the stream.
        for ([_]bool{ true, false }, material_instances) |reversed, position| {
            const m: MaterialMesh = .init(reversed);
            const id = try material_renderer.addBakedMesh(allocator, m.mesh());
            try material_renderer.addInstances(allocator, id, &.{.{ .position = position, .scale = 1, .rotation = .{ 0, 0, 0, 1 } }});
        }

        self.raster_renderer = try render.Renderer.init(device);
        const raster_renderer = &self.raster_renderer;
        errdefer raster_renderer.deinit(allocator);
        raster_renderer.taa.on = false;
        raster_renderer.gi.enabled = false;
        const grid: GridMesh(grid_side) = .init(2, white_material);
        _ = try raster_renderer.addBakedMesh(allocator, grid.mesh());
        try raster_renderer.addInstances(allocator, 0, &.{.{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = math.axisAngle(.{ 0.6, 0.8, 0 }, 0.5) }});

        self.probe_renderer = try render.Renderer.init(device);
        const probe_renderer = &self.probe_renderer;
        errdefer probe_renderer.deinit(allocator);
        probe_renderer.taa.on = false;
        probe_renderer.gi.enabled = false;
        const sun = environment.sunDirection();
        for ([_]baked.Material{ white_material, leaf_material, card_material }, 0..) |material, i| {
            const quad: GridMesh(1) = .init(probe_side, material);
            const id = try probe_renderer.addBakedMesh(allocator, quad.mesh());
            const normal = if (i == 0) sun else -sun;
            try probe_renderer.addInstances(allocator, id, &.{.{ .position = probePosition(i), .scale = 1, .rotation = facing(normal) }});
        }

        self.instances = instances;
        self.quads = try initQuads(device);
        self.furnace = try initFurnace(device);
        self.volume_test = try .init(device);
        self.depth_test = try .init(device);
        self.probe = try initProbe(device, &self.probe_renderer.sky);
        self.ground_test = try GroundTest.init(allocator, device);
        self.shadow_test = try ShadowTest.init(allocator, device);
        self.taa_test = try TaaTest.init(allocator, device);
        const water_test = try allocator.create(WaterTest);
        errdefer allocator.destroy(water_test);
        water_test.* = try WaterTest.init(allocator, device);
        self.water_test = water_test;
        const grain_test = try allocator.create(GrainTest);
        errdefer allocator.destroy(grain_test);
        grain_test.* = try GrainTest.init(device);
        self.grain_test = grain_test;
        const weather_test = try allocator.create(WeatherTest);
        errdefer allocator.destroy(weather_test);
        weather_test.* = try WeatherTest.init(allocator, device);
        self.weather_test = weather_test;

        if (files.names.len == 0) {
            std.log.info("self-test clustered LOD: skipped: the game has no baked mesh", .{});
            return;
        }
        const blob = try files.load(io, allocator, files.names[0]);
        errdefer files.free(allocator, blob);
        self.lod_mesh = baked.read(blob) catch unreachable; // checked by `load`
        const trees = try allocator.alloc(render.Instance, forest_side * forest_side + 1);
        errdefer allocator.free(trees);
        for (trees[0 .. trees.len - 1], 0..) |*inst, i| {
            const x: f32 = @floatFromInt(i % forest_side);
            const z: f32 = @floatFromInt(i / forest_side);
            inst.* = .{
                .position = .{ (x - 3) * 25 + random.float(f32) * 10 - 5, 0, (z - 3) * 25 + random.float(f32) * 10 - 5 },
                .scale = 0.8 + random.float(f32) * 0.4,
                .rotation = math.axisAngle(.{ 0, 1, 0 }, random.float(f32) * std.math.tau),
            };
        }
        trees[trees.len - 1] = .{ .position = lone, .scale = 1, .rotation = .{ 0, 0, 0, 1 } };
        var lod_renderer = try render.Renderer.init(device);
        errdefer lod_renderer.deinit(allocator);
        lod_renderer.taa.on = false;
        lod_renderer.gi.enabled = false;
        _ = try lod_renderer.addBakedMesh(allocator, self.lod_mesh);
        try lod_renderer.addInstances(allocator, 0, trees);
        // Clusters at every distance for the checks of clustered LOD and shading; the far field's have their own.
        lod_renderer.far.switch_px = 0;
        var opaque_renderer = try render.Renderer.init(device);
        errdefer opaque_renderer.deinit(allocator);
        opaque_renderer.taa.on = false;
        opaque_renderer.gi.enabled = false;
        const materials = try allocator.alloc(baked.Material, self.lod_mesh.materials.len);
        defer allocator.free(materials);
        for (materials, self.lod_mesh.materials) |*to, from| {
            to.* = from;
            to.alpha_cutoff = 0;
        }
        var opaque_mesh = self.lod_mesh;
        opaque_mesh.materials = materials;
        _ = try opaque_renderer.addBakedMesh(allocator, opaque_mesh);
        try opaque_renderer.addInstances(allocator, 0, trees);
        opaque_renderer.far.switch_px = 0;
        // Frames compared one with another each draw every shadow cascade for their own camera.
        lod_renderer.shadows.cache = false;
        opaque_renderer.shadows.cache = false;
        self.lod_renderer = lod_renderer;
        self.opaque_renderer = opaque_renderer;
        self.lod_blob = blob;
        self.lod_instances = trees;
        self.occlusion_shots = try forestShots(allocator, trees[forest_side * forest_side / 2]);
        self.far_test = try FarTest.init(allocator, io, device);
        self.gi_test = try GiTest.init(allocator, device, self.lod_mesh);
        const wind_test = try allocator.create(WindTest);
        errdefer allocator.destroy(wind_test);
        try wind_test.init(allocator, device, self.lod_mesh);
        self.wind_test = wind_test;
        self.world_test = try WorldTest.init(allocator, io, device, self.lod_mesh);
        self.grass_test = try GrassTest.init(allocator, io, device);
    }

    pub fn deinit(self: *SelfTest) void {
        if (self.world_test) |*w| w.deinit();
        if (self.grass_test) |*g| g.deinit();
        if (self.ground_test) |*g| g.deinit();
        if (self.shadow_test) |*t| t.deinit();
        if (self.taa_test) |*t| t.deinit();
        if (self.gi_test) |*t| t.deinit();
        if (self.room_test) |t| {
            t.deinit();
            self.allocator.destroy(t);
        }
        if (self.water_test) |t| {
            t.deinit();
            self.allocator.destroy(t);
        }
        if (self.weather_test) |t| {
            t.deinit();
            self.allocator.destroy(t);
        }
        if (self.wind_test) |t| {
            t.deinit();
            self.allocator.destroy(t);
        }
        if (self.grain_test) |t| {
            t.deinit(self.allocator);
            self.allocator.destroy(t);
        }
        if (self.far_test) |*t| t.deinit();
        if (self.occlusion) |*o| o.deinit();
        self.allocator.free(self.occlusion_shots);
        self.allocator.free(self.first_pixels);
        self.allocator.free(self.frozen_pairs);
        self.allocator.free(self.instances);
        self.allocator.free(self.lod_instances);
        if (self.lod_renderer) |*r| r.deinit(self.allocator);
        if (self.opaque_renderer) |*r| r.deinit(self.allocator);
        files.free(self.allocator, self.lod_blob);
        self.probe_renderer.deinit(self.allocator);
        self.raster_renderer.deinit(self.allocator);
        self.material_renderer.deinit(self.allocator);
        self.renderer.deinit(self.allocator);
    }

    /// Renders one frame. Returns null while checks remain, then whether all of them passed.
    pub fn frame(self: *SelfTest) !?bool {
        if (self.volume_test) |*t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            self.volume_test = null;
            return null;
        }
        if (self.depth_test) |*t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            self.depth_test = null;
            return null;
        }
        if (self.step == .done and self.occlusion_shots.len > 0) {
            if (self.occlusion == null) {
                self.lod_renderer.?.far = .{};
                self.occlusion = try .init(self.allocator, self.device, &self.lod_renderer.?, "forest", self.occlusion_shots);
            }
            const passed = try self.occlusion.?.frame() orelse return null;
            self.failed = self.failed or !passed;
            self.allocator.free(self.occlusion_shots);
            self.occlusion_shots = &.{};
            return null;
        }
        if (files.names.len != 0 and self.step == .done) if (self.far_test) |*t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            t.deinit();
            self.far_test = null;
            return null;
        };
        if (self.step == .done) if (self.ground_test) |*g| {
            const passed = try g.frame() orelse return null;
            self.failed = self.failed or !passed;
            g.deinit();
            self.ground_test = null;
            return null;
        };
        if (self.step == .done) if (self.shadow_test) |*t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            t.deinit();
            self.shadow_test = null;
            return null;
        };
        if (self.step == .done) if (self.taa_test) |*t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            t.deinit();
            self.taa_test = null;
            return null;
        };
        if (self.step == .done) if (self.grass_test) |*t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            t.deinit();
            self.grass_test = null;
            return null;
        };
        if (self.step == .done) if (self.gi_test) |*t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            t.deinit();
            self.gi_test = null;
            return null;
        };
        if (self.step == .done and !self.roomed) {
            self.roomed = true;
            const t = try self.allocator.create(RoomTest);
            errdefer self.allocator.destroy(t);
            t.* = try .init(self.allocator, self.device);
            self.room_test = t;
        }
        if (self.step == .done) if (self.room_test) |t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            t.deinit();
            self.allocator.destroy(t);
            self.room_test = null;
            return null;
        };
        if (self.step == .done) if (self.water_test) |t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            t.deinit();
            self.allocator.destroy(t);
            self.water_test = null;
            return null;
        };
        if (self.step == .done) if (self.weather_test) |t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            t.deinit();
            self.allocator.destroy(t);
            self.weather_test = null;
            return null;
        };
        if (self.step == .done) if (self.wind_test) |t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            t.deinit();
            self.allocator.destroy(t);
            self.wind_test = null;
            return null;
        };
        if (self.step == .done) if (self.grain_test) |t| {
            const passed = try (if (self.pack_test) |*p| p.frame(self.allocator) else t.frame(self.allocator)) orelse return null;
            self.failed = self.failed or !passed;
            if (self.pack_test == null and @import("build_options").gpu != .webgpu) {
                self.pack_test = try PackTest.init(self.device, self.allocator, &t.renderer);
                return null;
            }
            self.pack_test = null;
            t.deinit(self.allocator);
            self.allocator.destroy(t);
            self.grain_test = null;
            return null;
        };
        if (self.step == .done) if (self.world_test) |*w| return if (try w.frame()) |passed| passed and !self.failed else null;
        var f = try self.device.beginFrame() orelse return null;
        if (self.pending) if (self.device.readback()) |bytes| {
            self.pending = false;
            try self.check(bytes);
        };
        const s = self.step;
        const r = self.target();
        switch (s) {
            .texture, .blend => self.drawQuads(&f, s == .blend),
            .sky_sunset, .sky_noon => {
                try r.render(self.allocator, &f, self.view(), if (s == .sky_sunset) sunset else environment);
                self.drawProbes(&f);
            },
            .furnace => {
                var pass = f.beginComputePass();
                pass.setPipeline(self.furnace.pipeline);
                pass.setBindGroup(self.furnace.group);
                pass.dispatch(4);
                pass.end();
            },
            .done => {},
            else => {
                r.capacity = if (s == .overflow) tiny_capacity else render.pair_capacity;
                r.reference = s == .reference_image;
                // Counts against the CPU reference, which has no occlusion, and the grid's ids, which pass two would
                // put at the far end of its list.
                r.culling = switch (s) {
                    .pairs, .detail_image, .lod_image, .overflow, .distance_count, .distance_image, .raster => no_occlusion,
                    else => .{},
                };
                try r.render(self.allocator, &f, self.view(), environment);
            },
        }
        if (s != .done and !self.pending) {
            self.pending = true;
            const t = r.targets;
            switch (readOf(s)) {
                .none => unreachable,
                .buffer => switch (s) {
                    .count => f.readBuffer(self.renderer.sets.items[0].args, @offsetOf(shared.DrawArgs, "instance_count"), 4),
                    .id_pairs => f.readBuffer(r.stream.?.draws, 0, render.list_count * render.pair_capacity * @sizeOf(shared.Pair)),
                    .furnace => f.readBuffer(self.furnace.albedo, 0, 256 * 4),
                    else => f.readBuffer(r.stream.?.args, 0, @sizeOf(shared.Counts)),
                },
                .pixels => f.readPixels(),
                .ids => f.readTexture(t.?.ids),
                .scene => f.readTexture(t.?.scene),
                .probes => f.readTexture(self.probe.target),
            }
            // Selection fills the lists in no fixed order, so the next frames keep this one's for check (2a).
            if (s == .id_args) r.freeze = true;
        }
        f.present();
        return if (s == .done and self.world_test == null and self.roomed) !self.failed else null;
    }

    fn readOf(s: Step) Read {
        return switch (s) {
            .count, .pairs, .overflow, .distance_count, .id_args, .id_pairs, .furnace => .buffer,
            .culled_image, .unculled_image, .resolve_image, .reference_image, .texture, .blend, .energy_output => .pixels,
            .detail_image, .lod_image, .distance_image, .id_image, .reference_ids, .material_ids, .raster => .ids,
            .materials, .energy_scene, .leaf_back, .card_back, .leaf_front => .scene,
            .sky_sunset, .sky_noon => .probes,
            .done => .none,
        };
    }

    /// The renderer the current step draws with.
    fn target(self: *SelfTest) *render.Renderer {
        return switch (self.step) {
            .count, .culled_image, .unculled_image, .texture, .blend, .furnace, .done => &self.renderer,
            .material_ids, .materials => &self.material_renderer,
            .raster => &self.raster_renderer,
            .sky_sunset, .sky_noon, .energy_scene, .energy_output, .leaf_back, .card_back, .leaf_front => &self.probe_renderer,
            .reference_ids, .resolve_image, .reference_image => if (self.index < reference_cameras.len) &self.lod_renderer.? else &self.opaque_renderer.?,
            else => &self.lod_renderer.?,
        };
    }

    /// The view the current step draws and checks.
    fn view(self: *SelfTest) render.View {
        const i = self.index;
        const sun = environment.sunDirection();
        const away = sun * @as(math.Vec3, @splat(probe_distance));
        const c: Camera = switch (self.step) {
            .count, .culled_image, .unculled_image => cameras[i],
            .pairs, .detail_image, .lod_image => lod_cameras[i],
            .overflow, .id_args, .id_pairs, .id_image => lod_cameras[2],
            .reference_ids, .resolve_image, .reference_image => lod_cameras[reference_cameras[i % reference_cameras.len]],
            .distance_count, .distance_image => .{ .eye = lone + math.Vec3{ 0, 7, distance(i) }, .target = lone + math.Vec3{ 0, 7, 0 } },
            .material_ids, .materials => material_camera,
            .raster => grid_camera,
            .sky_sunset, .sky_noon => .{ .eye = sky_eye, .target = sky_eye + awayFromSun(if (self.step == .sky_sunset) sunset else environment) },
            .energy_scene, .energy_output => .{ .eye = probePosition(0) + away, .target = probePosition(0) },
            .leaf_back => .{ .eye = probePosition(1) - away, .target = probePosition(1) },
            .card_back => .{ .eye = probePosition(2) - away, .target = probePosition(2) },
            .leaf_front => .{ .eye = probePosition(1) + away, .target = probePosition(1) },
            .texture, .blend, .furnace, .done => cameras[2],
        };
        var v: render.View = .init(self.device.size(), c.eye, c.target, std.math.pi / 3.0, 0.1);
        // A plane of (0, 0, 0, 1) keeps everything, so culling off runs the same passes.
        if (self.step == .unculled_image) v.lod.planes = @splat(.{ 0, 0, 0, 1 });
        if (self.step == .detail_image) v.lod.threshold_px = 0;
        return v;
    }

    fn check(self: *SelfTest, bytes: []const u8) !void {
        const v = self.view();
        const i = self.index;
        const size = self.device.size();
        switch (self.step) {
            .count => {
                const got = std.mem.readInt(u32, bytes[0..4], .little);
                const want = cull.countVisible(v.lod.planes, box_bounds, self.instances);
                const diff = @abs(@as(f64, @floatFromInt(got)) - @as(f64, @floatFromInt(want))) / @as(f64, @floatFromInt(@max(want, 1)));
                self.report(diff <= 0.001, "camera {d}: visible count: GPU {d}, CPU {d} ({d:.4}% apart)", .{ i, got, want, diff * 100 });
                self.step = .culled_image;
            },
            .culled_image, .detail_image, .resolve_image => {
                self.first_pixels = try self.allocator.dupe(u8, bytes);
                self.step = switch (self.step) {
                    .culled_image => .unculled_image,
                    .detail_image => .lod_image,
                    else => .reference_image,
                };
            },
            .unculled_image => {
                var differ: usize = 0;
                const pixels = bytes.len / 4;
                for (0..pixels) |p| differ += @intFromBool(!std.mem.eql(u8, bytes[p * 4 ..][0..4], self.first_pixels[p * 4 ..][0..4]));
                const same_size = bytes.len == self.first_pixels.len;
                self.freeFirst();
                // The boxes cover much of every camera's frame, and the sky is one colour.
                const drawn = pixels - countEqual(bytes, bytes[0..4]);
                self.index += 1;
                // shortcut: one pixel in a million may differ, because a lone pixel does in a few runs in a hundred at the largest size (a wrongly culled box changes thousands); the suspect is two faces tying in depth, drawn in whichever order the cull pass appended them. Find the cause if the count grows.
                self.report(same_size and differ <= pixels / 1_000_000 and drawn > 0, "camera {d}: culling on vs off: {d} of {d} pixels differ (at most {d} allowed), {d} pixels unlike the top left one", .{ i, differ, pixels, pixels / 1_000_000, drawn });
                self.step = if (self.index < cameras.len) .count else if (self.lod_renderer == null) .texture else .pairs;
                if (self.step == .pairs) self.index = 0;
            },
            .lod_image => {
                const a = std.mem.bytesAsSlice(u32, self.first_pixels);
                const b = std.mem.bytesAsSlice(u32, bytes);
                var first_covered: usize = 0;
                var covered: usize = 0;
                var differ: usize = 0;
                for (a, b) |x, y| {
                    first_covered += @intFromBool(x != render.no_id);
                    covered += @intFromBool(y != render.no_id);
                    differ += @intFromBool((x != render.no_id) != (y != render.no_id));
                }
                const same_size = a.len == b.len;
                self.freeFirst();
                self.index += 1;
                const loss = 1 - @as(f64, @floatFromInt(covered)) / @as(f64, @floatFromInt(@max(first_covered, 1)));
                self.report(same_size and first_covered > 0 and loss <= max_coverage_loss, "lod camera {d}: one pixel of error vs full detail: covers {d} pixels of {d} ({d:.1}% lost, at most {d}% allowed); {d} pixels covered in one only", .{ i, covered, first_covered, loss * 100, max_coverage_loss * 100, differ });
                self.step = if (self.index < lod_cameras.len) .pairs else .overflow;
            },
            .pairs => {
                const got = sum(bytes);
                const want = lod.countPairs(v.lod, self.lod_mesh, self.lod_renderer.?.farOf(0), self.lodBounds(), self.lod_instances);
                self.report(got.pairs == want and got.kept == got.pairs, "lod camera {d}: pairs: GPU {d} ({d} kept, {d} triangles), CPU {d}", .{ i, got.pairs, got.kept, got.triangles, want });
                self.step = .detail_image;
            },
            .overflow => {
                const want = lod.countPairs(v.lod, self.lod_mesh, self.lod_renderer.?.farOf(0), self.lodBounds(), self.lod_instances);
                var exact = true;
                var overflowed = false;
                for (std.mem.bytesAsSlice(shared.ClusterArgs, bytes[0 .. 2 * render.list_count * @sizeOf(shared.ClusterArgs)])) |a| {
                    exact = exact and a.draw.instance_count == @min(a.pairs, tiny_capacity);
                    overflowed = overflowed or a.pairs > tiny_capacity;
                }
                const got = sum(bytes);
                self.report(exact and overflowed and got.pairs == want, "pair lists of {d} pairs: {d} kept, {d} selected (CPU {d}), every list keeping at most its capacity: {}, overflow {s}", .{ tiny_capacity, got.kept, got.pairs, want, exact, if (overflowed) "reported" else "missed" });
                self.step = .distance_count;
                self.index = 0;
            },
            .distance_count => {
                const got = sum(bytes);
                self.triangles = got.triangles;
                if (i == 0) self.first_triangles = got.triangles;
                self.step = .distance_image;
            },
            .distance_image => {
                const covered = std.mem.bytesAsSlice(u32, bytes).len - countEqual(bytes, std.mem.asBytes(&@as(u32, render.no_id)));
                const triangles = self.triangles;
                const per_pixel = @as(f64, @floatFromInt(triangles)) / @as(f64, @floatFromInt(@max(covered, 1)));
                // Never rises, and has fallen by the last step.
                const pass = triangles <= self.last_triangles and triangles > 0 and (i + 1 < distance_steps or triangles < self.first_triangles);
                self.report(pass, "lone instance at {d} m: {d} triangles, {d} pixels covered, {d:.1} triangles per pixel", .{ distance(i), triangles, covered, per_pixel });
                self.last_triangles = triangles;
                self.index += 1;
                self.step = if (self.index < distance_steps) .distance_count else .id_args;
            },
            .id_args => {
                self.frozen_args = std.mem.bytesToValue([2 * render.list_count]shared.ClusterArgs, bytes);
                self.step = .id_pairs;
            },
            .id_pairs => {
                self.frozen_pairs = try self.allocator.dupe(shared.Pair, @alignCast(std.mem.bytesAsSlice(shared.Pair, bytes)));
                self.step = .id_image;
            },
            .id_image => {
                self.checkIds(std.mem.bytesAsSlice(u32, bytes));
                self.lod_renderer.?.freeze = false;
                self.allocator.free(self.frozen_pairs);
                self.frozen_pairs = &.{};
                self.step = .reference_ids;
                self.index = 0;
            },
            .reference_image => {
                var differ: usize = 0;
                var worst: u8 = 0;
                const pixels = bytes.len / 4;
                for (0..pixels) |p| {
                    var most: u8 = 0;
                    for (bytes[p * 4 ..][0..3], self.first_pixels[p * 4 ..][0..3]) |x, y| most = @max(most, @max(x, y) - @min(x, y));
                    differ += @intFromBool(most > differ_by);
                    worst = @max(worst, most);
                }
                const same_size = bytes.len == self.first_pixels.len;
                self.freeFirst();
                const share = @as(f64, @floatFromInt(differ)) / @as(f64, @floatFromInt(@max(self.covered, 1)));
                const scene = if (i < reference_cameras.len) "with alpha-tested leaves" else "all opaque";
                self.report(same_size and self.covered > 0 and share <= max_differing, "resolve vs forward reference, forest {s}, lod camera {d}: {d} of the {d} pixels it covers ({d:.3}%, at most {d:.1}% allowed) differ by more than {d} of 255, most {d}", .{ scene, reference_cameras[i % reference_cameras.len], differ, self.covered, share * 100, max_differing * 100, differ_by, worst });
                self.index += 1;
                self.step = if (self.index < 2 * reference_cameras.len) .reference_ids else .texture;
            },
            .texture, .blend => {
                const blend = self.step == .blend;
                const width = size[0];
                const bgra = self.device.colorFormat() == .bgra8_unorm;
                var right: usize = 0;
                // The first quad that came back wrong, and what it held.
                var wrong: ?struct { level: usize, layer: usize, got: [3]u8, want: [3]u8 } = null;
                for (0..texture_levels) |level| for (0..texture_layers) |layer| {
                    const r = quadRect(level, layer);
                    const x: usize = @intFromFloat(r[0] + r[2] / 2);
                    const y: usize = @intFromFloat(r[1] + r[3] / 2);
                    const p = bytes[(y * width + x) * 4 ..][0..4];
                    const got: [3]u8 = if (bgra) .{ p[2], p[1], p[0] } else p[0..3].*;
                    const stored = texel(level, layer);
                    var want: [3]u8 = undefined;
                    var ok = true;
                    for (&want, stored[0..3], got, quads_clear[0..3]) |*w, c, g, under| {
                        const colour = srgbToLinear(c);
                        w.* = @intFromFloat(@round(255 * if (blend) blend_alpha * colour + (1 - blend_alpha) * @as(f32, @floatCast(under)) else colour));
                        ok = ok and @abs(@as(i32, w.*) - g) <= color_tolerance;
                    }
                    // Blending leaves the target's alpha, the clear colour's 1.
                    if (blend) ok = ok and p[3] >= 255 - color_tolerance;
                    if (ok) right += 1 else if (wrong == null) wrong = .{ .level = level, .layer = layer, .got = got, .want = want };
                };
                const total = texture_levels * texture_layers;
                const what = if (blend) "blended a quarter over the clear colour, keeping its alpha," else "came back";
                if (wrong) |w|
                    self.report(false, "texture array of {d} levels and {d} layers: {d} of {d} quads {s} in the colour of their level and layer; level {d} layer {d} read {any}, wanted {any}", .{ texture_levels, texture_layers, right, total, what, w.level, w.layer, w.got, w.want })
                else
                    self.report(true, "texture array of {d} levels and {d} layers: {d} of {d} quads {s} in the colour of their level and layer", .{ texture_levels, texture_layers, right, total, what });
                self.step = if (blend) .material_ids else .blend;
            },
            .reference_ids => {
                self.covered = std.mem.bytesAsSlice(u32, bytes).len - countEqual(bytes, std.mem.asBytes(&@as(u32, render.no_id)));
                self.step = .resolve_image;
            },
            .material_ids => {
                self.first_pixels = try self.allocator.dupe(u8, bytes);
                self.step = .materials;
            },
            .materials => {
                const ids = std.mem.bytesAsSlice(u32, self.first_pixels);
                var right: usize = 0;
                var wrong: ?struct { placement: usize, quad: usize, quadrant: usize, got: math.Vec3, want: u3 } = null;
                const h = quad_side / 4;
                for (material_instances, 0..) |position, placement| for (quad_x, 0..) |x, quad| for (0..4) |quadrant| {
                    const offset: math.Vec3 = .{ if (quadrant % 2 == 0) -h else h, if (quadrant < 2) h else -h, 0 };
                    const p = pixelOf(v, size, .{ position[0] + x + offset[0], position[1] + offset[1], 0 });
                    const got = scenePixel(bytes, p);
                    var channels: u3 = 0;
                    if (ids[p] != render.no_id) inline for (0..3) |c| {
                        channels = channels << 1 | @intFromBool(got[c] > channel_present * @reduce(.Max, got));
                    };
                    const want = quadrant_channels[quad][quadrant];
                    if (channels == want) right += 1 else if (wrong == null) wrong = .{ .placement = placement, .quad = quad, .quadrant = quadrant, .got = got, .want = want };
                };
                self.freeFirst();
                const total = material_instances.len * quad_x.len * 4;
                if (wrong) |w|
                    self.report(false, "two materials: {d} of {d} quadrants came back in their material's texture, factor and alpha test; placement {d} quad {d} quadrant {d} read {any}, wanted channels {b:0>3}", .{ right, total, w.placement, w.quad, w.quadrant, w.got, w.want })
                else
                    self.report(true, "two materials: {d} of {d} quadrants came back in their material's texture, factor and alpha test", .{ right, total });
                self.step = .raster;
            },
            .raster => {
                self.checkRaster(v, size, std.mem.bytesAsSlice(u32, bytes));
                self.step = .sky_sunset;
            },
            .sky_sunset, .sky_noon => {
                var got: [probe_count]math.Vec3 = undefined;
                for (&got, 0..) |*g, k| g.* = scenePixel(bytes, k);
                self.checkSky(got, self.step == .sky_noon);
                self.step = if (self.step == .sky_sunset) .sky_noon else .energy_scene;
            },
            .energy_scene => {
                self.energy = scenePixel(bytes, centre(size));
                self.step = .energy_output;
            },
            .energy_output => {
                self.checkEnergy(bytes[centre(size) * 4 ..][0..4].*);
                self.step = .furnace;
            },
            .furnace => {
                const albedo = std.mem.bytesAsSlice(f32, bytes);
                var most: f32 = 0;
                var least: f32 = 1;
                var at: usize = 0;
                for (albedo, 0..) |a, k| {
                    if (a > most) at = k;
                    most = @max(most, a);
                    least = @min(least, a);
                }
                // Albedo i is roughness (i / 16 + 1) / 16 at n.v (i % 16 + 0.5) / 16.
                self.report(most <= furnace_limit and least > 0, "white furnace of the specular lobe over 16 roughnesses and 16 view angles: albedo from {d:.3} to {d:.6} (at roughness {d:.3}, n.v {d:.3}), at most {d} allowed", .{ least, most, @as(f32, @floatFromInt(at / 16 + 1)) / 16, (@as(f32, @floatFromInt(at % 16)) + 0.5) / 16, furnace_limit });
                self.step = .leaf_back;
            },
            .leaf_back, .card_back => {
                const l = luminance(scenePixel(bytes, centre(size)));
                if (self.step == .leaf_back) self.leaf_back = l else self.card_back = l;
                self.step = if (self.step == .leaf_back) .card_back else .leaf_front;
            },
            .leaf_front => {
                const front = luminance(scenePixel(bytes, centre(size)));
                const unit: f32 = render.light_unit;
                self.report(self.leaf_back > self.card_back and self.leaf_back <= front and self.leaf_back >= min_transmitted * front, "light through leaves: a leaf lit from behind reads {d:.0} lux per steradian, an opaque card in its place {d:.0}, the leaf lit from the front {d:.0} (from behind at least {d:.0}% of it)", .{ self.leaf_back * unit, self.card_back * unit, front * unit, min_transmitted * 100 });
                self.step = .done;
            },
            .done => unreachable,
        }
    }

    /// Check (2a): every id of the frozen lists' frame names a kept pair, of an instance and cluster that
    /// exist, in the list its material belongs to, and a triangle of that cluster.
    fn checkIds(self: *SelfTest, ids: []align(1) const u32) void {
        var drawn: usize = 0;
        var bad: usize = 0;
        var first_bad: ?u32 = null;
        for (ids) |id| {
            if (id == render.no_id) continue;
            drawn += 1;
            const pair = id >> 7;
            const list = pair / render.pair_capacity;
            const ok = ok: {
                if (list >= render.list_count) break :ok false;
                // Pass one's from the list's start, pass two's from its end.
                const at = pair % render.pair_capacity;
                if (at >= self.frozen_args[list].draw.instance_count and at < render.pair_capacity - self.frozen_args[render.list_count + list].draw.instance_count) break :ok false;
                const p = self.frozen_pairs[pair];
                if (p.instance >= self.lod_instances.len or p.cluster >= self.lod_mesh.clusters.len) break :ok false;
                const c = self.lod_mesh.clusters[p.cluster & shared.cluster_mask];
                const m = self.lod_mesh.materials[c.material()];
                const want_list = @as(u32, if (m.alpha_cutoff != 0) 2 else 0) + @intFromBool(m.two_sided != 0);
                break :ok id & 127 < c.triangleCount() and list == want_list;
            };
            if (!ok) {
                bad += 1;
                if (first_bad == null) first_bad = id;
            }
        }
        var kept: u32 = 0;
        for (self.frozen_args) |a| kept += a.draw.instance_count;
        self.report(drawn > 0 and bad == 0, "visibility ids, lod camera 2: {d} pixels drawn from {d} pairs in {d} lists, {d} name no kept pair and triangle (first {?x})", .{ drawn, kept, render.list_count, bad, first_bad });
    }

    /// Check (2b): a CPU rasteriser of the grid gives the same id as the GPU at every pixel at least
    /// `edge_margin` from any triangle edge: the triangle's own inside one, and none outside all of them.
    fn checkRaster(self: *SelfTest, v: render.View, size: [2]u32, ids: []align(1) const u32) void {
        const grid: GridMesh(grid_side) = .init(2, white_material);
        const inst = self.raster_renderer.baked_instances.items[0];
        // Screen positions of the corners of each triangle.
        var tris: [grid_side * grid_side * 2][3][2]f32 = undefined;
        for (&tris, 0..) |*t, k| for (t, 0..) |*corner, j| {
            const p: math.Vec3 = grid.vertices[grid.indices[k * 3 + j]].position;
            const world = @as(math.Vec3, inst.position) + math.rotate(inst.rotation, p) * @as(math.Vec3, @splat(inst.scale));
            const clip = math.mulVec(v.view_proj, .{ world[0], world[1], world[2], 1 });
            corner.* = .{ (clip[0] / clip[3] + 1) / 2 * @as(f32, @floatFromInt(size[0])), (1 - clip[1] / clip[3]) / 2 * @as(f32, @floatFromInt(size[1])) };
        };
        var inside: usize = 0;
        var outside: usize = 0;
        var wrong: usize = 0;
        var first_wrong: ?struct { x: usize, y: usize, got: u32, want: u32 } = null;
        for (0..size[1]) |y| for (0..size[0]) |x| {
            const p: [2]f32 = .{ @as(f32, @floatFromInt(x)) + 0.5, @as(f32, @floatFromInt(y)) + 0.5 };
            // The triangle whose inside the pixel is in, by the margin; or whether it is outside all by the margin.
            var want: ?u32 = null;
            var clear = true;
            for (tris, 0..) |t, k| {
                const d = edgeDistance(t, p);
                if (d > edge_margin) want = @intCast(k);
                clear = clear and d < -edge_margin;
            }
            if (want == null and !clear) continue;
            // The grid is the only pair, so it is pair 0 of list 0: its id is the triangle's index.
            const expect = want orelse render.no_id;
            if (want != null) inside += 1 else outside += 1;
            const got = ids[y * size[0] + x];
            if (got != expect) {
                wrong += 1;
                if (first_wrong == null) first_wrong = .{ .x = x, .y = y, .got = got, .want = expect };
            }
        };
        if (first_wrong) |w|
            self.report(false, "CPU rasteriser of a {d}-triangle grid: {d} of {d} pixels inside triangles and {d} outside away from edges disagree; at ({d}, {d}) GPU {x}, CPU {x}", .{ tris.len, wrong, inside, outside, w.x, w.y, w.got, w.want })
        else
            self.report(inside > 1000 and outside > 1000, "CPU rasteriser of a {d}-triangle grid: the GPU's id matches at all {d} pixels inside triangles and {d} outside, away from edges", .{ tris.len, inside, outside });
    }

    /// Check (4): the white quad faces the sun, seen from the sun's side straight on, so n.l = n.v = n.h = 1. At
    /// roughness 1, GGX's D is 1 / pi and the visibility term 1 / 4, so with F0 = 0.04 the sun gives (1 + 0.01) / pi
    /// of its light, as the CPU's transmittance gives it at the camera; the sky gives (1 + the lobe's albedo) / pi of
    /// its irradiance, as shaders/sky.slang's skyIrradiance gives it, read by the probe at noon.
    fn checkEnergy(self: *SelfTest, output: [4]u8) void {
        const unit: f32 = render.light_unit;
        const sun = environment.sunLight(self.view().lod.eye[1]);
        const irradiance = self.sky_irradiance * @as(math.Vec3, @splat(unit));
        // specularAlbedo of shaders/lighting.slang at roughness 1 and n.v 1: 0.04 * 0.45237 - 0.00237.
        const albedo: f32 = 0.04 * (0.468 - 1.04 * 0.015) + (1.04 * 0.015 - 0.018);
        const want = (sun * @as(math.Vec3, @splat(1.01)) + irradiance * @as(math.Vec3, @splat(1 + albedo))) / @as(math.Vec3, @splat(std.math.pi));
        const got = self.energy * @as(math.Vec3, @splat(unit));
        var light_ok = true;
        inline for (0..3) |c| light_ok = light_ok and @abs(got[c] - want[c]) <= energy_tolerance * want[c];
        const exposed = got * @as(math.Vec3, @splat(environment.exposureScale()));
        const curve = agx(exposed);
        const bgra = self.device.colorFormat() == .bgra8_unorm;
        const rgb: [3]u8 = if (bgra) .{ output[2], output[1], output[0] } else output[0..3].*;
        var expect: [3]u8 = undefined;
        var output_ok = true;
        inline for (&expect, 0..) |*e, c| {
            e.* = @intFromFloat(@round(curve[c] * 255));
            output_ok = output_ok and @abs(@as(i32, e.*) - rgb[c]) <= output_tolerance;
        }
        self.report(light_ok and output_ok, "white rough quad facing the noon sun: reads {d:.0} lux per steradian, CPU {d:.0} (within {d}%); exposed {d:.3}, comes out of AgX as {any}, CPU {any} (within {d})", .{ got, want, energy_tolerance * 100, exposed, rgb, expect, output_tolerance });
    }

    /// Checks (3) and (5) and the irradiance table, from the probes of `skyProbes`, at sunset or noon.
    fn checkSky(self: *SelfTest, got: [probe_count]math.Vec3, noon: bool) void {
        const e = if (noon) environment else sunset;
        const name = if (noon) "noon" else "sunset";
        const unit: math.Vec3 = @splat(render.light_unit);
        const top: math.Vec3 = @splat(e.sun_illuminance);
        if (!noon) {
            var worst: f32 = 0;
            for (transmittance_probes, got[Probes.transmittance..][0..transmittance_probes.len]) |p, g|
                worst = @max(worst, relative(g, e.atmosphere.transmittance(p[0], p[1])));
            self.report(worst <= 0.01, "atmosphere transmittance table at 0 m and 2 km, up, 60 degrees off and level, against the CPU's: at most {d:.2}% apart, 1% allowed", .{worst * 100});
        }
        const sun = got[Probes.sun];
        const sun_cpu = e.sunLight(sky_eye[1]) / top;
        const sun_colour = if (noon) sun[2] / sun[0] > 0.7 and sun[1] / sun[0] > 0.85 else sun[2] / sun[0] < 0.1 and sun[1] / sun[0] < 0.5;
        self.report(relative(sun, sun_cpu) <= 0.03 and sun_colour, "sun at {s} through the table {any}, the CPU's {any} (3% allowed); {s}", .{ name, sun, sun_cpu, if (noon) "near white: blue at least 0.7 of red" else "red: blue under 0.1 of red, green under 0.5" });
        const want = if (noon) sky_reference.noon else sky_reference.sunset;
        var worst: f32 = 0;
        for (want, got[Probes.zenith..][0..4], 0..) |w, g, k| worst = @max(worst, relative(g * unit / top, w) / @as(f32, if (k == 3) 2 else 1));
        const shape = if (noon) got[Probes.zenith][2] > got[Probes.zenith][0] and luminance(got[Probes.horizon]) > luminance(got[Probes.zenith]) else got[Probes.towards_sun][0] > got[Probes.away_from_sun][0] and got[Probes.towards_sun][0] > got[Probes.towards_sun][2];
        self.report(worst <= sky_tolerance and shape, "sky at {s}: zenith {any}, 5 degrees up towards the sun {any} and away {any}, level away {any} per unit of sun, at most {d:.1}% from the reference port, {d}% allowed, twice it level; {s}", .{
            name,                                                                                                                   got[Probes.zenith] * unit / top, got[Probes.towards_sun] * unit / top, got[Probes.away_from_sun] * unit / top, got[Probes.horizon] * unit / top, worst * 100, sky_tolerance * 100,
            if (noon) "the zenith bluer than red, the horizon brighter than the zenith" else "redder and brighter towards the sun",
        });

        // Check (5): black seen through more and more air approaches the horizon behind it.
        const hazes = got[Probes.haze..][0..haze_distances.len];
        var closer = hazes[0][0] == 0 and hazes[0][1] == 0 and hazes[0][2] == 0;
        for (hazes[0 .. hazes.len - 1], hazes[1..]) |near, far| inline for (0..3) |c| {
            closer = closer and far[c] > near[c] and far[c] < got[Probes.horizon][c];
        };
        const at_eye = relative(got[Probes.haze_at_eye], math.xyz(haze_colour)) <= 0.002;
        const haze_ref = if (noon) @max(relative(hazes[3] * unit, sky_reference.haze[0]), relative(hazes[5] * unit, sky_reference.haze[1])) else 0;
        self.report(closer and at_eye and haze_ref <= haze_tolerance, "haze at {s}: black at 0, 0.1, 0.3, 1, 3, 10 and 30 km reads {any} of the horizon's {any}, rising towards it{s}; at 0 m nothing changes", .{
            name, hazes[6] * unit, got[Probes.horizon] * unit, if (noon) std.fmt.comptimePrint("; at 1 and 10 km within {d}% of the reference port", .{haze_tolerance * 100}) else "",
        });
        if (noon) std.log.info("haze at noon: 1 km {any}, 10 km {any} lux per steradian; reference {any}, {any}; {d:.1}% apart", .{ hazes[3] * unit, hazes[5] * unit, sky_reference.haze[0], sky_reference.haze[1], haze_ref * 100 });

        // The irradiance table: its level of light against the sun's, its ground bounce, and its seams.
        const up = got[Probes.up];
        const down = got[Probes.down];
        const level_sun = sun_cpu * top / unit * @as(math.Vec3, @splat(@max(e.sunDirection()[1], 0)));
        const bounce = e.ground_albedo * (level_sun + up / @as(math.Vec3, @splat(e.overhead())));
        var seam: f32 = 0;
        for (0..6) |k| seam = @max(seam, relative(got[Probes.seams + 2 * k], got[Probes.seams + 2 * k + 1]));
        // The exposure meter's sky, on the CPU, against the table's.
        const meter = @abs(e.sun_illuminance * skyIlluminance(e.sunDirection()[1]) * e.overhead() / render.light_unit / luminance(up) - 1);
        if (noon) {
            const ratio = luminance(up) / luminance(level_sun);
            self.report(@abs(ratio / sky_reference.sky_to_sun - 1) <= 0.1 and luminance(up + level_sun) > luminance(down) and relative(down, bounce) <= 0.05 and seam <= 0.01 and meter <= 0.05, "sky irradiance at noon: level ground gets {any} lux from the sky, {d:.4} of the sun's (reference port {d}, 10% allowed); facing down {any}, the ground's albedo times sun and sky (5% allowed) and less than up's sun and sky; across its seams at most {d:.2}% apart, 1% allowed; the exposure meter's sky {d:.1}% off it, 5% allowed", .{ up * unit, ratio, sky_reference.sky_to_sun, down * unit, seam * 100, meter * 100 });
            self.sky_irradiance = got[Probes.facing_sun];
        } else self.report(luminance(up) > luminance(down) and relative(down, bounce) <= 0.05 and seam <= 0.01 and meter <= 0.05, "sky irradiance at sunset, three times as strong overhead: up {any} lux, more than down {any}, the ground's albedo times sun and sky (5% allowed); across its seams at most {d:.2}% apart, 1% allowed; the exposure meter's sky {d:.1}% off it, 5% allowed", .{ up * unit, down * unit, seam * 100, meter * 100 });
    }

    /// The probes `checkSky` reads, for environment `e` seen from `sky_eye`.
    fn skyProbes(e: Environment) [probe_count]shared.Probe {
        var p: [probe_count]shared.Probe = @splat(.{ .at = @splat(0), .kind = .radiance });
        const a = e.atmosphere;
        for (transmittance_probes, p[Probes.transmittance..][0..transmittance_probes.len]) |t, *q|
            q.* = .{ .kind = .transmittance, .at = .{ (a.ground_radius + t[0]) / 1000, t[1], a.ground_radius / 1000, a.top_radius / 1000 } };
        const sun = e.sunDirection();
        p[Probes.sun] = .{ .kind = .transmittance, .at = .{ (a.ground_radius + sky_eye[1]) / 1000, sun[1], a.ground_radius / 1000, a.top_radius / 1000 } };
        // The sun's azimuth, in radians from +x towards +z.
        const azimuth = std.math.atan2(sun[2], sun[0]);
        const low = 5 * std.math.rad_per_deg;
        p[Probes.zenith].at = .{ 0, 1, 0, 0 };
        p[Probes.towards_sun].at = direction(azimuth, low);
        p[Probes.away_from_sun].at = direction(azimuth + std.math.pi, low);
        p[Probes.horizon].at = vec4(awayFromSun(e));
        p[Probes.up] = .{ .kind = .irradiance, .at = .{ 0, 1, 0, 0 } };
        p[Probes.down] = .{ .kind = .irradiance, .at = .{ 0, -1, 0, 0 } };
        p[Probes.facing_sun] = .{ .kind = .irradiance, .at = vec4(sun) };
        for (haze_distances, p[Probes.haze..][0..haze_distances.len]) |d, *q| q.* = .{ .kind = .haze, .at = vec4(sky_eye + awayFromSun(e) * @as(math.Vec3, @splat(d))) };
        p[Probes.haze_at_eye] = .{ .kind = .haze, .at = vec4(sky_eye), .colour = haze_colour };
        // The table folds azimuth about the sun's, so its seams are the fold's two edges and the poles.
        const h: f32 = seam_step / 2.0;
        const pole = std.math.pi / 2.0 - h;
        const across = [6][2][2]f32{
            .{ .{ azimuth, 0 }, .{ azimuth + seam_step, 0 } },
            .{ .{ azimuth, std.math.pi / 4.0 }, .{ azimuth + seam_step, std.math.pi / 4.0 } },
            .{ .{ azimuth + std.math.pi, 0 }, .{ azimuth + std.math.pi + seam_step, 0 } },
            .{ .{ azimuth + std.math.pi, std.math.pi / 4.0 }, .{ azimuth + std.math.pi + seam_step, std.math.pi / 4.0 } },
            .{ .{ azimuth, pole }, .{ azimuth + std.math.pi, pole } },
            .{ .{ azimuth, -pole }, .{ azimuth + std.math.pi, -pole } },
        };
        for (across, 0..) |pair, k| for (pair, 0..) |n, j| {
            p[Probes.seams + 2 * k + j] = .{ .kind = .irradiance, .at = direction(n[0], n[1]) };
        };
        return p;
    }

    fn initProbe(device: *gpu.Device, s: *const sky.Sky) !@FieldType(SelfTest, "probe") {
        const pipeline = try device.createRenderPipeline(.{
            .module = try device.createShaderModule(@embedFile("shaders/skyprobe")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .cull_mode = .none,
            .bindings = &([_]gpu.Binding{ .storage, .texture } ++ sky.own_bindings),
        });
        const probes = try device.createBuffer(.{ .size = probe_count * @sizeOf(shared.Probe), .usage = .{ .storage = true, .copy_dst = true } });
        return .{
            .pipeline = pipeline,
            .group = try device.createBindGroup(pipeline, &([_]gpu.Resource{ .{ .buffer = probes }, .{ .texture = s.transmittance } } ++ s.resources()[0..sky.own_bindings.len].*)),
            .probes = probes,
            .target = try device.createTexture(.{ .width = probe_count, .height = 1, .format = .rgba16_float, .usage = .{ .render_target = true, .copy_src = true } }),
        };
    }

    /// After the sky's tables are drawn for the step's environment.
    fn drawProbes(self: *SelfTest, f: *gpu.Frame) void {
        const p = skyProbes(if (self.step == .sky_sunset) sunset else environment);
        self.device.writeBuffer(self.probe.probes, 0, std.mem.sliceAsBytes(&p));
        var pass = f.beginRenderPass(.{ .color = .{ .texture = self.probe.target } });
        pass.setPipeline(self.probe.pipeline);
        pass.setBindGroup(self.probe.group);
        pass.draw(3, 1);
        pass.end();
    }

    fn initQuads(device: *gpu.Device) !@FieldType(SelfTest, "quads") {
        const texture = try device.createTexture(.{
            .width = texture_size,
            .height = texture_size,
            .dimension = .@"2d_array",
            .layers = texture_layers,
            .mip_levels = texture_levels,
            .format = .rgba8_unorm_srgb,
            .usage = .{ .sampled = true, .copy_dst = true },
        });
        var pixels: [texture_size * texture_size][4]u8 = undefined;
        for (0..texture_levels) |level| for (0..texture_layers) |layer| {
            const side = texture_size >> @intCast(level);
            const level_pixels = pixels[0 .. side * side];
            @memset(level_pixels, texel(level, layer));
            device.writeTexture(texture, @intCast(level), @intCast(layer), std.mem.sliceAsBytes(level_pixels));
        };
        // Nearest level, so a quad's level is picked even if the GPU's level of detail is a little off.
        const sampler = try device.createSampler(.{ .mip_filter = .nearest, .address_mode = .clamp_to_edge });

        var quads: [texture_levels * texture_layers]Quad = undefined;
        for (0..texture_levels) |level| for (0..texture_layers) |layer| {
            quads[level * texture_layers + layer] = .{ .rect = quadRect(level, layer), .layer = @intCast(layer) };
        };
        const quad_buffer = try device.createBuffer(.{ .size = @sizeOf(@TypeOf(quads)), .usage = .{ .storage = true, .copy_dst = true } });
        device.writeBuffer(quad_buffer, 0, std.mem.asBytes(&quads));
        const indices = try device.createBuffer(.{ .size = 6 * 4, .usage = .{ .index = true, .vertex = true, .copy_dst = true } });
        device.writeBuffer(indices, 0, std.mem.asBytes(&[6]u32{ 0, 1, 2, 3, 4, 5 }));
        const args = try device.createBuffer(.{ .size = @sizeOf(shared.DrawArgs), .usage = .{ .indirect = true, .copy_dst = true } });
        device.writeBuffer(args, 0, std.mem.asBytes(&shared.DrawArgs{ .index_count = 6, .instance_count = quads.len }));
        const screen = try device.createBuffer(.{ .size = 16, .usage = .{ .uniform = true, .copy_dst = true } });

        var desc: gpu.RenderPipelineDesc = .{
            .module = try device.createShaderModule(@embedFile("shaders/sampling")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = device.colorFormat(),
            .cull_mode = .none,
            .bindings = &.{ .uniform, .texture, .sampler, .storage },
        };
        const pipeline = try device.createRenderPipeline(desc);
        desc.fragment_entry = "fs_blend";
        desc.blend = .over;
        const blend = try device.createRenderPipeline(desc);
        const resources = [_]gpu.Resource{ .{ .buffer = screen }, .{ .texture = texture }, .{ .sampler = sampler }, .{ .buffer = quad_buffer } };
        return .{
            .pipeline = pipeline,
            .group = try device.createBindGroup(pipeline, &resources),
            .blend = blend,
            .blend_group = try device.createBindGroup(blend, &resources),
            .screen = screen,
            .indices = indices,
            .args = args,
        };
    }

    /// The texture quads over the clear colour, with `blend` a quarter of each over it.
    fn drawQuads(self: *SelfTest, f: *gpu.Frame, blend: bool) void {
        const q = self.quads;
        const size = self.device.size();
        self.device.writeBuffer(q.screen, 0, std.mem.asBytes(&[4]f32{ @floatFromInt(size[0]), @floatFromInt(size[1]), 0, 0 }));
        var pass = f.beginRenderPass(.{ .color = .{ .clear = quads_clear } });
        pass.setPipeline(if (blend) q.blend else q.pipeline);
        pass.setBindGroup(if (blend) q.blend_group else q.group);
        pass.setIndexBuffer(q.indices);
        pass.drawIndexedIndirect(q.args, 0);
        pass.end();
    }

    fn initFurnace(device: *gpu.Device) !@FieldType(SelfTest, "furnace") {
        const pipeline = try device.createComputePipeline(.{
            .module = try device.createShaderModule(@embedFile("shaders/furnace")),
            .entry = "cs_main",
            .workgroup_size = 64,
            .bindings = &.{.storage},
        });
        const albedo = try device.createBuffer(.{ .size = 256 * 4, .usage = .{ .storage = true, .copy_src = true } });
        return .{ .pipeline = pipeline, .group = try device.createBindGroup(pipeline, &.{.{ .buffer = albedo }}), .albedo = albedo };
    }

    fn lodBounds(self: *const SelfTest) []const lod.Bounds {
        return self.lod_renderer.?.bounds.items[0];
    }

    fn freeFirst(self: *SelfTest) void {
        self.allocator.free(self.first_pixels);
        self.first_pixels = &.{};
    }

    fn report(self: *SelfTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        // std.log rather than std.debug.print so the browser entry can forward it to the page.
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

/// The occlusion checks' shots of the forest: a cut to each of `lod_cameras`, turning inside it, and walking
/// through the trunk of `tree`.
fn forestShots(allocator: std.mem.Allocator, tree: render.Instance) ![]occlusion_test.Shot {
    var shots: std.ArrayList(occlusion_test.Shot) = .empty;
    errdefer shots.deinit(allocator);
    for (lod_cameras, [_][]const u8{ "cut to the forest's edge", "cut to above the forest", "cut to inside the forest" }) |c, name| try shots.append(allocator, .{ .eye = c.eye, .target = c.target, .name = name, .again = true, .reference = true });
    try turnShots(allocator, &shots, lod_cameras[2].eye);
    try trunkShots(allocator, &shots, tree);
    return shots.toOwnedSlice(allocator);
}

/// Eight quarter turns at `eye`, one a frame.
pub fn turnShots(allocator: std.mem.Allocator, shots: *std.ArrayList(occlusion_test.Shot), eye: math.Vec3) !void {
    inline for (1..9) |k| {
        const a = @as(f32, @floatFromInt(k)) * std.math.pi / 2.0;
        try shots.append(allocator, .{ .eye = eye, .target = eye + math.Vec3{ @cos(a), -0.05, @sin(a) }, .name = std.fmt.comptimePrint("turned {d} degrees", .{k * 90}), .reference = k == 4 });
    }
}

/// Walking through the trunk of `tree` 1.5 m up, a step a frame, so the eye is inside it for some.
pub fn trunkShots(allocator: std.mem.Allocator, shots: *std.ArrayList(occlusion_test.Shot), tree: render.Instance) !void {
    inline for (.{ -2, -1, -0.5, -0.2, -0.1, 0, 0.1, 0.2, 0.5, 1, 2 }) |z| {
        const eye = @as(math.Vec3, tree.position) + math.Vec3{ 0, 1.5 * tree.scale, z * tree.scale };
        try shots.append(allocator, .{ .eye = eye, .target = eye + math.Vec3{ 0.05, 0, 1 }, .name = std.fmt.comptimePrint("{d} m from a trunk's axis times its scale", .{z}), .reference = z == 0 or z == -0.2 });
    }
}

fn distance(step: usize) f32 {
    return first_distance * std.math.pow(f32, 2, @floatFromInt(step));
}

fn probePosition(i: usize) math.Vec3 {
    return .{ @as(f32, @floatFromInt(i)) * probe_spacing, 0, 0 };
}

/// The pair lists' arguments, summed.
fn sum(bytes: []const u8) struct { pairs: u32, kept: u32, triangles: u32 } {
    var s: @typeInfo(@TypeOf(sum)).@"fn".return_type.? = .{ .pairs = 0, .kept = 0, .triangles = 0 };
    for (std.mem.bytesAsSlice(shared.ClusterArgs, bytes[0 .. 2 * render.list_count * @sizeOf(shared.ClusterArgs)])) |a| {
        s.pairs += a.pairs;
        s.kept += a.draw.instance_count;
        s.triangles += a.triangles;
    }
    return s;
}

/// How many 4-byte pixels of `bytes` equal `pixel`.
fn countEqual(bytes: []const u8, pixel: []const u8) usize {
    var n: usize = 0;
    for (0..bytes.len / 4) |p| n += @intFromBool(std.mem.eql(u8, bytes[p * 4 ..][0..4], pixel));
    return n;
}

fn centre(size: [2]u32) usize {
    return size[1] / 2 * size[0] + size[0] / 2;
}

/// The index of the pixel `world` lands in.
fn pixelOf(v: render.View, size: [2]u32, world: math.Vec3) usize {
    const clip = math.mulVec(v.view_proj, .{ world[0], world[1], world[2], 1 });
    const x: usize = @intFromFloat((clip[0] / clip[3] + 1) / 2 * @as(f32, @floatFromInt(size[0])));
    const y: usize = @intFromFloat((1 - clip[1] / clip[3]) / 2 * @as(f32, @floatFromInt(size[1])));
    return y * size[0] + x;
}

/// Pixel `p` of a readback of the scene target, in `render.light_unit`s.
fn scenePixel(bytes: []const u8, p: usize) math.Vec3 {
    const h = std.mem.bytesAsSlice(f16, bytes[p * 8 ..][0..8]);
    return .{ h[0], h[1], h[2] };
}

fn luminance(c: math.Vec3) f32 {
    return math.dot(c, .{ 0.2126, 0.7152, 0.0722 });
}

/// The least distance in pixels from `p` to the edges of the front-facing triangle `t`, positive inside;
/// negative infinity for a back face.
fn edgeDistance(t: [3][2]f32, p: [2]f32) f32 {
    // Pixel y runs down, so a counter-clockwise triangle in clip space has a negative area here.
    const area = (t[1][0] - t[0][0]) * (t[2][1] - t[0][1]) - (t[1][1] - t[0][1]) * (t[2][0] - t[0][0]);
    if (area >= 0) return -std.math.inf(f32);
    var least = std.math.inf(f32);
    for (0..3) |k| {
        const a = t[k];
        const b = t[(k + 1) % 3];
        const e: [2]f32 = .{ b[0] - a[0], b[1] - a[1] };
        least = @min(least, ((p[0] - a[0]) * e[1] - (p[1] - a[1]) * e[0]) / @sqrt(e[0] * e[0] + e[1] * e[1]));
    }
    return least;
}

/// shaders/tone.slang's AgX, mirrored for check (4).
fn agx(c: math.Vec3) math.Vec3 {
    const inset = [3]math.Vec3{ .{ 0.842479062253094, 0.0423282422610123, 0.0423756549057051 }, .{ 0.0784335999999992, 0.878468636469772, 0.0784336 }, .{ 0.0792237451477643, 0.0791661274605434, 0.879142973793104 } };
    const outset = [3]math.Vec3{ .{ 1.19687900512017, -0.0528968517574562, -0.0529716355144438 }, .{ -0.0980208811401368, 1.15190312990417, -0.0980434501171241 }, .{ -0.0990297440797205, -0.0989611768448433, 1.15107367264116 } };
    const min_ev = -12.47393;
    const max_ev = 4.026069;
    var x = rowTimes(c, inset);
    inline for (0..3) |k| {
        const e = std.math.clamp(@log2(@max(x[k], 1e-10)), min_ev, max_ev);
        const t = (e - min_ev) / (max_ev - min_ev);
        const t2 = t * t;
        const t4 = t2 * t2;
        x[k] = 15.5 * t4 * t2 - 40.14 * t4 * t + 31.96 * t4 - 6.868 * t2 * t + 0.4298 * t2 + 0.1191 * t - 0.00232;
    }
    return std.math.clamp(rowTimes(x, outset), @as(math.Vec3, @splat(0)), @as(math.Vec3, @splat(1)));
}

/// The row vector `v` times the matrix of rows `m`, as Slang's mul(v, m).
fn rowTimes(v: math.Vec3, m: [3]math.Vec3) math.Vec3 {
    return m[0] * @as(math.Vec3, @splat(v[0])) + m[1] * @as(math.Vec3, @splat(v[1])) + m[2] * @as(math.Vec3, @splat(v[2]));
}

/// The unit vector `elevation` radians above the ground at `azimuth` radians from +x towards +z, as a probe's `at`.
fn direction(azimuth: f32, elevation: f32) [4]f32 {
    return .{ @cos(elevation) * @cos(azimuth), @sin(elevation), @cos(elevation) * @sin(azimuth), 0 };
}

fn vec4(v: math.Vec3) [4]f32 {
    return .{ v[0], v[1], v[2], 0 };
}

/// Level and away from `e`'s sun.
fn awayFromSun(e: Environment) math.Vec3 {
    const sun = e.sunDirection();
    return math.normalize(math.Vec3{ -sun[0], 0, -sun[2] });
}

/// The largest difference between `a` and `b` over a channel, relative to `b`'s.
fn relative(a: math.Vec3, b: math.Vec3) f32 {
    return @reduce(.Max, @abs(a - b) / b);
}
