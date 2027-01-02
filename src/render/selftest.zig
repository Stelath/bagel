const std = @import("std");
const baked = @import("baked");
const gpu = @import("../gpu.zig");
const math = @import("math");
const cull = @import("cull.zig");
const lod = @import("lod.zig");
const shared = @import("shared.zig");
const render = @import("realistic.zig");
const View = @import("view.zig").View;
const mesh = @import("mesh.zig");
const files = @import("files.zig");
const Environment = @import("environment.zig").Environment;
const skyIlluminance = @import("environment.zig").skyIlluminance;
const sky = @import("sky.zig");
const WorldTest = @import("worldtest.zig").WorldTest;
const occlusion_test = @import("occlusiontest.zig");
const FarTest = @import("fartest.zig").FarTest;
const ShadowTest = @import("shadowtest.zig").ShadowTest;
const DepthTest = @import("depthtest.zig").DepthTest;
const VolumeTest = @import("volumetest.zig").VolumeTest;
const VolumeLightTest = @import("volumelighttest.zig").VolumeLightTest;
const extra_tests = @import("extras.zig").tests;
const TaaTest = @import("taatest.zig").TaaTest;
const GiTest = @import("gitest.zig").GiTest;
const RoomTest = @import("roomtest.zig").RoomTest;
const WeatherTest = @import("weathertest.zig").WeatherTest;
const WindTest = @import("windtest.zig").WindTest;

const environment: Environment = .{};

const instance_count = 1_000_000;

const box_bounds = mesh.boundingSphere(mesh.box.vertices);

const Camera = struct { eye: math.Vec3, target: math.Vec3 };

const cameras = [_]Camera{
    .{ .eye = .{ 0, 40, -120 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ -900, 5, -900 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ 300, 150, 300 }, .target = .{ 250, 0, 200 } },
};

const lod_cameras = [_]Camera{
    .{ .eye = .{ 0, 8, -110 }, .target = .{ 0, 6, 0 } },
    .{ .eye = .{ 150, 120, 150 }, .target = .{ 0, 0, 0 } },
    .{ .eye = .{ 12.5, 4, 12.5 }, .target = .{ 60, 6, 40 } },
};

const forest_side = 7;
const lone: math.Vec3 = .{ 0, 0, -10_000 };
const distance_steps = 10;
const first_distance = 12;
const tiny_capacity = 100;
const max_coverage_loss = 0.2;

const reference_cameras = [_]usize{ 0, 2 };
const differ_by = 8;
const max_differing = 0.001;

const grid_side = 4;
const grid_camera: Camera = .{ .eye = .{ 0.3, 0.6, 2.2 }, .target = .{ 0, 0, 0 } };
const edge_margin = 1;

const probe_side = 1;
const probe_spacing = 1000;
const probe_distance = 3;
const white_material: baked.Material = .{ .metallic_factor = 0, .roughness_factor = 1 };
const leaf_color = [4]f32{ 0.2, 0.5, 0.1, 1 };
const leaf_material: baked.Material = .{ .base_color_factor = leaf_color, .metallic_factor = 0, .roughness_factor = 0.6, .alpha_cutoff = 0.5, .two_sided = 1 };
const card_material: baked.Material = .{ .base_color_factor = leaf_color, .metallic_factor = 0, .roughness_factor = 0.6 };
const energy_tolerance = 0.01;
const furnace_limit = 1.001;
const furnace_values = 256 + 64 + 2;
const output_tolerance = 2;
const min_transmitted = 0.5;

const texture_size: usize = 64;
const texture_levels = std.math.log2_int(usize, texture_size) + 1;
const texture_layers = 3;
const color_tolerance = 2;
const blend_alpha = 0.25;
const quads_clear: [4]f64 = .{ 0.05, 0.05, 0.08, 1 };

const Quad = extern struct { rect: [4]f32, layer: u32, unused: [3]u32 = @splat(0) };

fn texel(level: usize, layer: usize) [4]u8 {
    return .{ @intCast(255 - level * 36), @intCast(layer * 120), 188, 255 };
}

fn quadRect(level: usize, layer: usize) [4]f32 {
    var x: f32 = 8;
    for (0..level) |l| x += @floatFromInt((texture_size >> @intCast(l)) + 8);
    const side: f32 = @floatFromInt(texture_size >> @intCast(level));
    return .{ x, @floatFromInt(8 + layer * (texture_size + 8)), side, side };
}

const quadrant_texels = [2][4][4]u8{
    .{ .{ 255, 0, 0, 255 }, .{ 0, 255, 0, 255 }, .{ 0, 0, 255, 255 }, .{ 255, 255, 0, 255 } },
    .{ .{ 255, 255, 255, 0 }, .{ 0, 255, 255, 255 }, .{ 255, 255, 255, 255 }, .{ 255, 255, 255, 0 } },
};
const quadrant_channels = [2][4]u3{ .{ 0b100, 0b010, 0b001, 0b110 }, .{ 0b000, 0b001, 0b101, 0b000 } };
const channel_present = 0.25;
const material_layer_size = 16;
const material_texture_sides = [2]u32{ 32, 8 };
const quad_x = [2]f32{ -0.55, 0.55 };
const quad_side: f32 = 0.9;
const material_instances = [2]math.Vec3{ .{ 0, 0.55, 0 }, .{ 0, -0.55, 0 } };
const material_camera: Camera = .{ .eye = .{ 0, 0, 3.2 }, .target = .{ 0, 0, 0 } };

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
            const at = if (reversed) 1 - i else i;
            const x = quad_x[i];
            const corners = [4][2]f32{ .{ x - h, h }, .{ x + h, h }, .{ x - h, -h }, .{ x + h, -h } };
            for (corners, 0..) |c, k| m.vertices[i * 4 + k] = .{ .position = .{ c[0], c[1], 0 }, .normal = .{ 0, 0, 1 }, .u = @floatFromInt(k % 2), .v = @floatFromInt(k / 2) };
            const v: u32 = @intCast(i * 4);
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

fn facing(n: math.Vec3) math.Quat {
    const z: math.Vec3 = .{ 0, 0, 1 };
    return math.axisAngle(math.normalize(math.cross(z, n)), std.math.acos(math.dot(z, n)));
}

const sky_eye: math.Vec3 = .{ 0, 1.7, 0 };
const sunset: Environment = .{ .time_of_day = 19.5, .sky_light = 3 };
/// From a CPU port of the reference implementation's model (Hillaire 2020, sebh/UnrealEngineSkyAtmosphere).
const sky_reference = struct {
    const noon = [4]math.Vec3{ .{ 0.009472, 0.017917, 0.038748 }, .{ 0.043205, 0.074435, 0.109604 }, .{ 0.040043, 0.069760, 0.104000 }, .{ 0.065561, 0.084613, 0.099843 } };
    const sunset = [4]math.Vec3{ .{ 0.0017785, 0.0022254, 0.0038599 }, .{ 0.090423, 0.039432, 0.014216 }, .{ 0.021617, 0.015655, 0.0082518 }, .{ 0.018006, 0.0072147, 0.0030541 } };
    const haze = [2]math.Vec3{ .{ 112.60, 225.85, 514.11 }, .{ 1056.4, 2048.9, 4294.2 } };
    const sky_to_sun = 0.0899;
};
const sky_tolerance = 0.05;
const haze_tolerance = 0.1;
const transmittance_probes = [_][2]f32{ .{ 0, 1 }, .{ 0, 0.5 }, .{ 0, 0 }, .{ 2000, 1 }, .{ 2000, 0.5 }, .{ 2000, 0 }, .{ 99_000, -0.135 }, .{ 99_000, -0.16 } };
const haze_distances = [_]f32{ 0, 100, 300, 1000, 3000, 10_000, 30_000 };
const haze_colour: [4]f32 = .{ 0.25, 0.5, 1, 0 };
const seam_step = 0.25 * std.math.rad_per_deg;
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

const no_occlusion: shared.Culling = .{ .instances = false, .clusters = false };

const Read = enum { none, buffer, pixels, ids, scene, probes };

const turns = [_]type{ FarTest, ShadowTest, TaaTest, GiTest, RoomTest, WeatherTest, WindTest } ++ extra_tests ++ [_]type{WorldTest};

pub const SelfTest = struct {
    pub const frame_limit = 4000 + FarTest.frame_allowance + RoomTest.frame_allowance;

    allocator: std.mem.Allocator,
    device: *gpu.Device,
    renderer: render.Renderer,
    instances: []shared.Instance,
    material_renderer: render.Renderer,
    raster_renderer: render.Renderer,
    probe_renderer: render.Renderer,
    lod_renderer: ?render.Renderer = null,
    opaque_renderer: ?render.Renderer = null,
    lod_blob: []const u8 = &.{},
    lod_mesh: baked.Mesh = undefined,
    lod_instances: []shared.Instance = &.{},
    index: usize = 0,
    step: Step = .count,
    pending: bool = false,
    first_pixels: []u8 = &.{},
    triangles: u32 = 0,
    last_triangles: u32 = std.math.maxInt(u32),
    first_triangles: u32 = 0,
    frozen_args: [2 * shared.list_count]shared.ClusterArgs = undefined,
    frozen_pairs: []shared.Pair = &.{},
    energy: math.Vec3 = @splat(0),
    leaf_back: f32 = 0,
    covered: usize = 0,
    card_back: f32 = 0,
    failed: bool = false,
    quads: struct { pipeline: gpu.RenderPipeline, group: gpu.BindGroup, blend: gpu.RenderPipeline, blend_group: gpu.BindGroup, screen: gpu.Buffer, indices: gpu.Buffer, args: gpu.Buffer },
    occlusion: ?occlusion_test.OcclusionTest = null,
    occlusion_shots: []occlusion_test.Shot = &.{},
    turn: usize = 0,
    running: ?*anyopaque = null,
    held: usize = 0,
    io: std.Io,
    volume_test: ?VolumeTest = null,
    volume_light_test: ?VolumeLightTest = null,
    depth_test: ?DepthTest,
    furnace: struct { pipeline: gpu.ComputePipeline, group: gpu.BindGroup, albedo: gpu.Buffer },
    probe: struct { pipeline: gpu.RenderPipeline, group: gpu.BindGroup, probes: gpu.Buffer, target: gpu.Texture },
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

    /// Made on the stack and returned by value, its copies overflowed the browser's.
    pub fn init(self: *SelfTest, allocator: std.mem.Allocator, io: std.Io, device: *gpu.Device) !void {
        self.* = .{ .allocator = allocator, .io = io, .device = device, .renderer = undefined, .instances = undefined, .material_renderer = undefined, .raster_renderer = undefined, .probe_renderer = undefined, .quads = undefined, .furnace = undefined, .probe = undefined, .depth_test = null };
        self.renderer = try render.Renderer.init(device);
        const renderer = &self.renderer;
        errdefer renderer.deinit(allocator);
        renderer.steps.smoothing.on = false;
        renderer.steps.bounce.settings.enabled = false;
        const box = try renderer.steps.solids.addMesh(allocator, .{ .vertices = mesh.box.vertices, .indices = mesh.box.indices, .bounds = box_bounds });
        const instances = try allocator.alloc(shared.Instance, instance_count);
        errdefer allocator.free(instances);
        var prng: std.Random.DefaultPrng = .init(3);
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
        const passing = try device.createBuffer(.{ .size = 256, .usage = .{ .storage = true, .copy_dst = true } });
        device.writeBuffer(passing, 0, &@as([256]u8, @splat(1)));
        device.destroyBuffer(passing);

        self.material_renderer = try render.Renderer.init(device);
        const material_renderer = &self.material_renderer;
        errdefer material_renderer.deinit(allocator);
        material_renderer.steps.smoothing.on = false;
        material_renderer.steps.bounce.settings.enabled = false;
        material_renderer.steps.solids.texture_size = material_layer_size;
        material_renderer.steps.solids.removeMesh(allocator, try material_renderer.steps.solids.addBakedMesh(allocator, (MaterialMesh.init(false)).mesh()));
        for ([_]bool{ true, false }, material_instances) |reversed, position| {
            const m: MaterialMesh = .init(reversed);
            const id = try material_renderer.steps.solids.addBakedMesh(allocator, m.mesh());
            try material_renderer.addInstances(allocator, id, &.{.{ .position = position, .scale = 1, .rotation = .{ 0, 0, 0, 1 } }});
        }

        self.raster_renderer = try render.Renderer.init(device);
        const raster_renderer = &self.raster_renderer;
        errdefer raster_renderer.deinit(allocator);
        raster_renderer.steps.smoothing.on = false;
        raster_renderer.steps.bounce.settings.enabled = false;
        const grid: GridMesh(grid_side) = .init(2, white_material);
        _ = try raster_renderer.steps.solids.addBakedMesh(allocator, grid.mesh());
        try raster_renderer.addInstances(allocator, 0, &.{.{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = math.axisAngle(.{ 0.6, 0.8, 0 }, 0.5) }});

        self.probe_renderer = try render.Renderer.init(device);
        const probe_renderer = &self.probe_renderer;
        errdefer probe_renderer.deinit(allocator);
        probe_renderer.steps.smoothing.on = false;
        probe_renderer.steps.bounce.settings.enabled = false;
        const sun = environment.sunDirection();
        for ([_]baked.Material{ white_material, leaf_material, card_material }, 0..) |material, i| {
            const quad: GridMesh(1) = .init(probe_side, material);
            const id = try probe_renderer.steps.solids.addBakedMesh(allocator, quad.mesh());
            const normal = if (i == 0) sun else -sun;
            try probe_renderer.addInstances(allocator, id, &.{.{ .position = probePosition(i), .scale = 1, .rotation = facing(normal) }});
        }

        self.instances = instances;
        self.quads = try initQuads(device);
        self.furnace = try initFurnace(device);
        self.volume_test = try .init(device);
        self.volume_light_test = try .init(device);
        self.depth_test = try .init(device);
        self.probe = try initProbe(device, &self.probe_renderer.steps.sky);

        if (files.names.len == 0) {
            std.log.info("self-test clustered LOD: skipped: the game has no baked mesh", .{});
            return;
        }
        const blob = try files.load(io, allocator, files.names[0]);
        errdefer files.free(allocator, blob);
        self.lod_mesh = baked.read(blob) catch unreachable;
        const trees = try allocator.alloc(shared.Instance, forest_side * forest_side + 1);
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
        lod_renderer.steps.smoothing.on = false;
        lod_renderer.steps.bounce.settings.enabled = false;
        _ = try lod_renderer.steps.solids.addBakedMesh(allocator, self.lod_mesh);
        try lod_renderer.addInstances(allocator, 0, trees);
        lod_renderer.steps.solids.far.switch_px = 0;
        var opaque_renderer = try render.Renderer.init(device);
        errdefer opaque_renderer.deinit(allocator);
        opaque_renderer.steps.smoothing.on = false;
        opaque_renderer.steps.bounce.settings.enabled = false;
        const materials = try allocator.alloc(baked.Material, self.lod_mesh.materials.len);
        defer allocator.free(materials);
        for (materials, self.lod_mesh.materials) |*to, from| {
            to.* = from;
            to.alpha_cutoff = 0;
        }
        var opaque_mesh = self.lod_mesh;
        opaque_mesh.materials = materials;
        _ = try opaque_renderer.steps.solids.addBakedMesh(allocator, opaque_mesh);
        try opaque_renderer.addInstances(allocator, 0, trees);
        opaque_renderer.steps.solids.far.switch_px = 0;
        lod_renderer.steps.shadows.settings.cache = false;
        opaque_renderer.steps.shadows.settings.cache = false;
        self.lod_renderer = lod_renderer;
        self.opaque_renderer = opaque_renderer;
        self.lod_blob = blob;
        self.lod_instances = trees;
        self.occlusion_shots = try forestShots(allocator, self.lod_mesh, trees[forest_side * forest_side / 2], trees[forest_side / 2]);
    }

    pub fn deinit(self: *SelfTest) void {
        self.end();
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

    pub fn frame(self: *SelfTest) !?bool {
        if (self.volume_test) |*t| {
            const passed = try t.frame() orelse return null;
            self.failed = self.failed or !passed;
            self.volume_test = null;
            return null;
        }
        if (self.volume_light_test) |*t| {
            const passed = try t.frame(self.device, &self.probe_renderer) orelse return null;
            self.failed = self.failed or !passed;
            self.volume_light_test = null;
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
                self.lod_renderer.?.steps.solids.far = .{};
                self.lod_renderer.?.steps.solids.reference = false;
                self.occlusion = try .init(self.allocator, self.device, &self.lod_renderer.?, "forest", self.occlusion_shots);
            }
            const passed = try self.occlusion.?.frame() orelse return null;
            self.failed = self.failed or !passed;
            self.allocator.free(self.occlusion_shots);
            self.occlusion_shots = &.{};
            return null;
        }
        if (self.step == .done) return self.takeTurn();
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
                pass.dispatch((furnace_values + 63) / 64);
                pass.end();
            },
            .done => {},
            else => {
                r.steps.solids.capacity = if (s == .overflow) tiny_capacity else shared.pair_capacity;
                r.steps.solids.reference = s == .reference_image;
                r.steps.solids.culling = switch (s) {
                    .pairs, .detail_image, .lod_image, .overflow, .distance_count, .distance_image, .raster => no_occlusion,
                    else => .{},
                };
                try r.render(self.allocator, &f, self.view(), environment);
            },
        }
        if (s != .done and !self.pending) {
            self.pending = true;
            const t = r.steps.solids.targets;
            switch (readOf(s)) {
                .none => unreachable,
                .buffer => switch (s) {
                    .count => f.readBuffer(self.renderer.steps.solids.sets.items[0].args, @offsetOf(shared.DrawArgs, "instance_count"), 4),
                    .id_pairs => f.readBuffer(r.steps.solids.stream.?.draws, 0, shared.list_count * shared.pair_capacity * @sizeOf(shared.Pair)),
                    .furnace => f.readBuffer(self.furnace.albedo, 0, furnace_values * 4),
                    else => f.readBuffer(r.steps.solids.stream.?.args, 0, @sizeOf(shared.Counts)),
                },
                .pixels => f.readPixels(),
                .ids => f.readTexture(t.?.ids),
                .scene => f.readTexture(t.?.scene),
                .probes => f.readTexture(self.probe.target),
            }
            if (s == .id_args) r.steps.solids.freeze = true;
        }
        f.present();
        return null;
    }

    fn takeTurn(self: *SelfTest) !?bool {
        switch (self.turn) {
            inline 0...turns.len - 1 => |i| {
                if (comptime files.names.len == 0 and readsFiles(turns[i])) {
                    self.turn += 1;
                    return null;
                }
                const t: *turns[i] = if (self.running) |p| @ptrCast(@alignCast(p)) else {
                    self.held = self.device.mark();
                    if (try self.make(turns[i])) |made| self.running = made else self.turn += 1;
                    return null;
                };
                const passed = try t.frame() orelse return null;
                self.failed = self.failed or !passed;
                self.end();
                return null;
            },
            else => return !self.failed,
        }
    }

    fn readsFiles(comptime T: type) bool {
        inline for (@typeInfo(@TypeOf(T.init)).@"fn".param_types) |P| if (P == std.Io or P == baked.Mesh) return true;
        return false;
    }

    /// On the heap, as one more renderer in this struct overflows the browser's stack.
    fn make(self: *SelfTest, comptime T: type) !?*T {
        const a = self.allocator;
        const t = try a.create(T);
        errdefer a.destroy(t);
        var args: std.meta.ArgsTuple(@TypeOf(T.init)) = undefined;
        inline for (&args) |*arg| arg.* = switch (@TypeOf(arg.*)) {
            *T => t,
            std.mem.Allocator => a,
            std.Io => self.io,
            *gpu.Device => self.device,
            baked.Mesh => self.lod_mesh,
            else => |P| @compileError(@typeName(T) ++ ".init takes " ++ @typeName(P) ++ ", which the self-test doesn't have"),
        };
        const made = try @call(.auto, T.init, args);
        if (@TypeOf(made) == void) return t;
        t.* = if (@typeInfo(@TypeOf(made)) != .optional) made else made orelse {
            std.log.info("self-test: {s} left out, as this game has no world or ground for it", .{@typeName(T)});
            a.destroy(t);
            return null;
        };
        return t;
    }

    fn end(self: *SelfTest) void {
        const p = self.running orelse return;
        switch (self.turn) {
            inline 0...turns.len - 1 => |i| {
                const t: *turns[i] = @ptrCast(@alignCast(p));
                t.deinit();
                self.allocator.destroy(t);
            },
            else => unreachable,
        }
        self.running = null;
        self.turn += 1;
        self.device.freeSince(self.held);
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

    fn view(self: *SelfTest) View {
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
        var v: View = .init(self.device.size(), c.eye, c.target, std.math.pi / 3.0, 0.1);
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
                const drawn = pixels - countEqual(bytes, bytes[0..4]);
                self.index += 1;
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
                    first_covered += @intFromBool(x != shared.no_id);
                    covered += @intFromBool(y != shared.no_id);
                    differ += @intFromBool((x != shared.no_id) != (y != shared.no_id));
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
                const want = lod.countPairs(v.lod, self.lodWalk(), self.lod_renderer.?.steps.solids.farOf(0), self.lodBounds(), self.lod_instances);
                self.report(got.pairs == want and got.kept == got.pairs, "lod camera {d}: pairs: GPU {d} ({d} kept, {d} triangles), CPU {d}", .{ i, got.pairs, got.kept, got.triangles, want });
                self.step = .detail_image;
            },
            .overflow => {
                const want = lod.countPairs(v.lod, self.lodWalk(), self.lod_renderer.?.steps.solids.farOf(0), self.lodBounds(), self.lod_instances);
                var exact = true;
                var overflowed = false;
                for (std.mem.bytesAsSlice(shared.ClusterArgs, bytes[0 .. 2 * shared.list_count * @sizeOf(shared.ClusterArgs)])) |a| {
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
                const covered = std.mem.bytesAsSlice(u32, bytes).len - countEqual(bytes, std.mem.asBytes(&@as(u32, shared.no_id)));
                const triangles = self.triangles;
                const per_pixel = @as(f64, @floatFromInt(triangles)) / @as(f64, @floatFromInt(@max(covered, 1)));
                const pass = triangles <= self.last_triangles and triangles > 0 and (i + 1 < distance_steps or triangles < self.first_triangles);
                self.report(pass, "lone instance at {d} m: {d} triangles, {d} pixels covered, {d:.1} triangles per pixel", .{ distance(i), triangles, covered, per_pixel });
                self.last_triangles = triangles;
                self.index += 1;
                self.step = if (self.index < distance_steps) .distance_count else .id_args;
            },
            .id_args => {
                self.frozen_args = std.mem.bytesToValue([2 * shared.list_count]shared.ClusterArgs, bytes);
                self.step = .id_pairs;
            },
            .id_pairs => {
                self.frozen_pairs = try self.allocator.dupe(shared.Pair, @alignCast(std.mem.bytesAsSlice(shared.Pair, bytes)));
                self.step = .id_image;
            },
            .id_image => {
                self.checkIds(std.mem.bytesAsSlice(u32, bytes));
                self.lod_renderer.?.steps.solids.freeze = false;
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
                self.covered = std.mem.bytesAsSlice(u32, bytes).len - countEqual(bytes, std.mem.asBytes(&@as(u32, shared.no_id)));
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
                    if (ids[p] != shared.no_id) inline for (0..3) |c| {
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
                const values = std.mem.bytesAsSlice(f32, bytes);
                const albedo = values[0..256];
                var most: f32 = 0;
                var least: f32 = 1;
                var at: usize = 0;
                for (albedo, 0..) |a, k| {
                    if (a > most) at = k;
                    most = @max(most, a);
                    least = @min(least, a);
                }
                self.report(most <= furnace_limit and least > 0, "white furnace of the specular lobe over 16 roughnesses and 16 view angles: albedo from {d:.3} to {d:.6} (at roughness {d:.3}, n.v {d:.3}), at most {d} allowed", .{ least, most, @as(f32, @floatFromInt(at / 16 + 1)) / 16, (@as(f32, @floatFromInt(at % 16)) + 0.5) / 16, furnace_limit });
                most = 0;
                least = 1;
                var sound = values[320] < 0.001 and values[321] < 0.001;
                for (values[256..320]) |a| {
                    sound = sound and a > 0 and a <= furnace_limit;
                    most = @max(most, a);
                    least = @min(least, a);
                }
                self.report(sound, "white furnace of a brushed surface's lobe, 0.8 at roughness 0.2 and 0.6, seen across its lines and along them: albedo from {d:.3} to {d:.6}, at most {d} allowed; not brushed, it is the round lobe within {d:.6} and {d:.6}", .{ least, most, furnace_limit, values[320], values[321] });
                self.step = .leaf_back;
            },
            .leaf_back, .card_back => {
                const l = luminance(scenePixel(bytes, centre(size)));
                if (self.step == .leaf_back) self.leaf_back = l else self.card_back = l;
                self.step = if (self.step == .leaf_back) .card_back else .leaf_front;
            },
            .leaf_front => {
                const front = luminance(scenePixel(bytes, centre(size)));
                const unit: f32 = shared.light_unit;
                self.report(self.leaf_back > self.card_back and self.leaf_back <= front and self.leaf_back >= min_transmitted * front, "light through leaves: a leaf lit from behind reads {d:.0} lux per steradian, an opaque card in its place {d:.0}, the leaf lit from the front {d:.0} (from behind at least {d:.0}% of it)", .{ self.leaf_back * unit, self.card_back * unit, front * unit, min_transmitted * 100 });
                self.step = .done;
            },
            .done => unreachable,
        }
    }

    fn checkIds(self: *SelfTest, ids: []align(1) const u32) void {
        var drawn: usize = 0;
        var bad: usize = 0;
        var first_bad: ?u32 = null;
        for (ids) |id| {
            if (id == shared.no_id) continue;
            drawn += 1;
            const pair = id >> 7;
            const list = pair / shared.pair_capacity;
            const ok = ok: {
                if (list >= shared.list_count) break :ok false;
                const at = pair % shared.pair_capacity;
                if (at >= self.frozen_args[list].draw.instance_count and at < shared.pair_capacity - self.frozen_args[shared.list_count + list].draw.instance_count) break :ok false;
                const p = self.frozen_pairs[pair];
                if (p.instance >= self.lod_instances.len or p.cluster >= self.lodWalk().clusters.len) break :ok false;
                const c = self.lodWalk().clusters[p.cluster & shared.cluster_mask];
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
        self.report(drawn > 0 and bad == 0, "visibility ids, lod camera 2: {d} pixels drawn from {d} pairs in {d} lists, {d} name no kept pair and triangle (first {?x})", .{ drawn, kept, shared.list_count, bad, first_bad });
    }

    fn checkRaster(self: *SelfTest, v: View, size: [2]u32, ids: []align(1) const u32) void {
        const grid: GridMesh(grid_side) = .init(2, white_material);
        const inst = self.raster_renderer.steps.solids.baked_instances.items[0];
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
            var want: ?u32 = null;
            var clear = true;
            for (tris, 0..) |t, k| {
                const d = edgeDistance(t, p);
                if (d > edge_margin) want = @intCast(k);
                clear = clear and d < -edge_margin;
            }
            if (want == null and !clear) continue;
            const expect = want orelse shared.no_id;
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

    fn checkEnergy(self: *SelfTest, output: [4]u8) void {
        const unit: f32 = shared.light_unit;
        const sun = environment.sunLight(self.view().lod.eye[1]);
        const irradiance = self.sky_irradiance * @as(math.Vec3, @splat(unit));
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

    fn checkSky(self: *SelfTest, got: [probe_count]math.Vec3, noon: bool) void {
        const e = if (noon) environment else sunset;
        const name = if (noon) "noon" else "sunset";
        const unit: math.Vec3 = @splat(shared.light_unit);
        const top: math.Vec3 = @splat(e.sun_illuminance);
        if (!noon) {
            var worst: f32 = 0;
            for (transmittance_probes, got[Probes.transmittance..][0..transmittance_probes.len]) |p, g|
                worst = @max(worst, relative(g, e.atmosphere.transmittance(p[0], p[1])));
            self.report(worst <= 0.01, "atmosphere transmittance table at 0 m and 2 km, up, 60 degrees off and level, and through the air's edge from outside, against the CPU's: at most {d:.2}% apart, 1% allowed", .{worst * 100});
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

        const up = got[Probes.up];
        const down = got[Probes.down];
        const level_sun = sun_cpu * top / unit * @as(math.Vec3, @splat(@max(e.sunDirection()[1], 0)));
        const bounce = e.ground_albedo * (level_sun + up / @as(math.Vec3, @splat(e.overhead())));
        var seam: f32 = 0;
        for (0..6) |k| seam = @max(seam, relative(got[Probes.seams + 2 * k], got[Probes.seams + 2 * k + 1]));
        const meter = @abs(e.sun_illuminance * skyIlluminance(e.sunDirection()[1]) * e.overhead() / shared.light_unit / luminance(up) - 1);
        if (noon) {
            const ratio = luminance(up) / luminance(level_sun);
            self.report(@abs(ratio / sky_reference.sky_to_sun - 1) <= 0.1 and luminance(up + level_sun) > luminance(down) and relative(down, bounce) <= 0.05 and seam <= 0.01 and meter <= 0.05, "sky irradiance at noon: level ground gets {any} lux from the sky, {d:.4} of the sun's (reference port {d}, 10% allowed); facing down {any}, the ground's albedo times sun and sky (5% allowed) and less than up's sun and sky; across its seams at most {d:.2}% apart, 1% allowed; the exposure meter's sky {d:.1}% off it, 5% allowed", .{ up * unit, ratio, sky_reference.sky_to_sun, down * unit, seam * 100, meter * 100 });
            self.sky_irradiance = got[Probes.facing_sun];
        } else self.report(luminance(up) > luminance(down) and relative(down, bounce) <= 0.05 and seam <= 0.01 and meter <= 0.05, "sky irradiance at sunset, three times as strong overhead: up {any} lux, more than down {any}, the ground's albedo times sun and sky (5% allowed); across its seams at most {d:.2}% apart, 1% allowed; the exposure meter's sky {d:.1}% off it, 5% allowed", .{ up * unit, down * unit, seam * 100, meter * 100 });
    }

    fn skyProbes(e: Environment) [probe_count]shared.Probe {
        var p: [probe_count]shared.Probe = @splat(.{ .at = @splat(0), .kind = .radiance });
        const a = e.atmosphere;
        for (transmittance_probes, p[Probes.transmittance..][0..transmittance_probes.len]) |t, *q|
            q.* = .{ .kind = .transmittance, .at = .{ (a.ground_radius + t[0]) / 1000, t[1], a.ground_radius / 1000, a.top_radius / 1000 } };
        const sun = e.sunDirection();
        p[Probes.sun] = .{ .kind = .transmittance, .at = .{ (a.ground_radius + sky_eye[1]) / 1000, sun[1], a.ground_radius / 1000, a.top_radius / 1000 } };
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
            .bindings = &([_]gpu.Binding{ .storage, .texture } ++ sky.bindings),
        });
        const probes = try device.createBuffer(.{ .size = probe_count * @sizeOf(shared.Probe), .usage = .{ .storage = true, .copy_dst = true } });
        return .{
            .pipeline = pipeline,
            .group = try device.createBindGroup(pipeline, &([_]gpu.Resource{ .{ .buffer = probes }, .{ .texture = s.transmittance } } ++ s.resources())),
            .probes = probes,
            .target = try device.createTexture(.{ .width = probe_count, .height = 1, .format = .rgba16_float, .usage = .{ .render_target = true, .copy_src = true } }),
        };
    }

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
        const albedo = try device.createBuffer(.{ .size = furnace_values * 4, .usage = .{ .storage = true, .copy_src = true } });
        return .{ .pipeline = pipeline, .group = try device.createBindGroup(pipeline, &.{.{ .buffer = albedo }}), .albedo = albedo };
    }

    fn lodWalk(self: *const SelfTest) baked.Mesh {
        return self.lod_renderer.?.steps.solids.baked.items[0];
    }

    fn lodBounds(self: *const SelfTest) []const lod.Bounds {
        return self.lod_renderer.?.steps.solids.bounds.items[0];
    }

    fn freeFirst(self: *SelfTest) void {
        self.allocator.free(self.first_pixels);
        self.first_pixels = &.{};
    }

    fn report(self: *SelfTest, pass: bool, comptime fmt: []const u8, args: anytype) void {
        std.log.info("self-test " ++ fmt ++ ": {s}", args ++ .{if (pass) "pass" else "FAIL"});
        if (!pass) self.failed = true;
    }
};

fn forestShots(allocator: std.mem.Allocator, model: baked.Mesh, tree: shared.Instance, edge: shared.Instance) ![]occlusion_test.Shot {
    var shots: std.ArrayList(occlusion_test.Shot) = .empty;
    errdefer shots.deinit(allocator);
    for (lod_cameras, [_][]const u8{ "cut to the forest's edge", "cut to above the forest", "cut to inside the forest" }) |c, name| try shots.append(allocator, .{ .eye = c.eye, .target = c.target, .name = name, .again = true, .reference = true });
    try turnShots(allocator, &shots, lod_cameras[2].eye);
    try trunkShots(allocator, &shots, tree);
    const side: ?f32 = if (model.voxel_levels.len == 0) null else model.voxel_levels[0].voxel_size * @as(f32, @floatFromInt(@reduce(.Max, @as(@Vector(3, u32), model.voxel_levels[0].dims))));
    inline for (.{ 1.2, 1.0, 0.5, 0.4 }) |z| {
        const eye = @as(math.Vec3, edge.position) + math.Vec3{ 0, 1.5 * edge.scale, -z * edge.scale };
        try shots.append(allocator, .{ .eye = eye, .target = eye + math.Vec3{ 0.05, 0, 1 }, .name = std.fmt.comptimePrint("{d} m before a trunk at the forest's edge", .{z}), .again = z == 1.0 or z == 0.4, .reference = z == 1.0 or z == 0.4, .voxels_under = if (side) |s| s / 75 else null });
    }
    return shots.toOwnedSlice(allocator);
}

pub fn turnShots(allocator: std.mem.Allocator, shots: *std.ArrayList(occlusion_test.Shot), eye: math.Vec3) !void {
    inline for (1..9) |k| {
        const a = @as(f32, @floatFromInt(k)) * std.math.pi / 2.0;
        try shots.append(allocator, .{ .eye = eye, .target = eye + math.Vec3{ @cos(a), -0.05, @sin(a) }, .name = std.fmt.comptimePrint("turned {d} degrees", .{k * 90}), .reference = k == 4 });
    }
}

pub fn trunkShots(allocator: std.mem.Allocator, shots: *std.ArrayList(occlusion_test.Shot), tree: shared.Instance) !void {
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

fn sum(bytes: []const u8) struct { pairs: u32, kept: u32, triangles: u32 } {
    var s: @typeInfo(@TypeOf(sum)).@"fn".return_type.? = .{ .pairs = 0, .kept = 0, .triangles = 0 };
    for (std.mem.bytesAsSlice(shared.ClusterArgs, bytes[0 .. 2 * shared.list_count * @sizeOf(shared.ClusterArgs)])) |a| {
        s.pairs += a.pairs;
        s.kept += a.draw.instance_count;
        s.triangles += a.triangles;
    }
    return s;
}

fn countEqual(bytes: []const u8, pixel: []const u8) usize {
    var n: usize = 0;
    for (0..bytes.len / 4) |p| n += @intFromBool(std.mem.eql(u8, bytes[p * 4 ..][0..4], pixel));
    return n;
}

fn centre(size: [2]u32) usize {
    return size[1] / 2 * size[0] + size[0] / 2;
}

fn pixelOf(v: View, size: [2]u32, world: math.Vec3) usize {
    const clip = math.mulVec(v.view_proj, .{ world[0], world[1], world[2], 1 });
    const x: usize = @intFromFloat((clip[0] / clip[3] + 1) / 2 * @as(f32, @floatFromInt(size[0])));
    const y: usize = @intFromFloat((1 - clip[1] / clip[3]) / 2 * @as(f32, @floatFromInt(size[1])));
    return y * size[0] + x;
}

fn scenePixel(bytes: []const u8, p: usize) math.Vec3 {
    const h = std.mem.bytesAsSlice(f16, bytes[p * 8 ..][0..8]);
    return .{ h[0], h[1], h[2] };
}

fn luminance(c: math.Vec3) f32 {
    return math.dot(c, .{ 0.2126, 0.7152, 0.0722 });
}

fn edgeDistance(t: [3][2]f32, p: [2]f32) f32 {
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

fn rowTimes(v: math.Vec3, m: [3]math.Vec3) math.Vec3 {
    return m[0] * @as(math.Vec3, @splat(v[0])) + m[1] * @as(math.Vec3, @splat(v[1])) + m[2] * @as(math.Vec3, @splat(v[2]));
}

fn direction(azimuth: f32, elevation: f32) [4]f32 {
    return .{ @cos(elevation) * @cos(azimuth), @sin(elevation), @cos(elevation) * @sin(azimuth), 0 };
}

fn vec4(v: math.Vec3) [4]f32 {
    return .{ v[0], v[1], v[2], 0 };
}

fn awayFromSun(e: Environment) math.Vec3 {
    const sun = e.sunDirection();
    return math.normalize(math.Vec3{ -sun[0], 0, -sun[2] });
}

fn relative(a: math.Vec3, b: math.Vec3) f32 {
    return @reduce(.Max, @abs(a - b) / b);
}
