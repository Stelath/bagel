//! The stream's water (milestone 13): a ribbon along each of the world's stream lines (`World.stream`), flat across
//! at the water's level and reaching to each side as far as the world's bake says, drawn by shaders/water.slang after
//! the opaque scene is shaded. Banks hide what of it is behind them by depth. The CPU drops the ribbon's chunks that
//! are outside the frustum, past `range` or hidden by the height field, and the pass is skipped when none is left.
//! The pass copies the scene into a target of its own (shaders/watercopy.slang) and draws the ribbon over the copy,
//! reading the scene's colour and depth; what reads the scene afterwards reads that target in its place.
//! A sea (src/render/sea.zig) is drawn in the same pass, before the ribbon; it adds a depth of its own.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const format = @import("world_format");
const lod = @import("lod.zig");
const Sea = @import("sea.zig").Sea;
const Live = @import("live.zig").Live;
const Detail = @import("live.zig").Detail;
const Terrain = @import("terrain.zig").Terrain;
const View = @import("renderer.zig").View;

/// What a game names for its water, per metre, by colour.
pub const Medium = struct { absorption: [3]f32, scattering: [3]f32 };

/// shaders/watermedium.slang's `Water`.
pub const Uniform = extern struct {
    absorption: [4]f32,
    scattering: [4]f32,
    time: f32,
    ripples: f32,
    responsive: f32,
    _pad0: u32 = 0,

    pub fn of(m: Medium, time: f32, ripples: bool) Uniform {
        return .{
            .absorption = m.absorption ++ [1]f32{0},
            .scattering = m.scattering ++ [1]f32{0},
            .time = time,
            .ripples = if (ripples) 1 else 0,
            .responsive = responsive,
        };
    }
};

/// A section of the ribbon every this many points of a line, which lie about 0.44 m apart: about a metre.
const point_step = 2;
pub const chunk_sections = 64;
/// Metres from the eye past which a chunk is dropped: the stream is under a pixel wide there.
pub const range = 1500;
/// A chunk is tested against the height field at points on its centre line this far over the water, every
/// `probe_every` sections and at its end; the ground is sampled every `hill_step` metres from the eye to a point,
/// and hides it where it stands more than `hill_margin` over the line between them.
const probe_every = 16;
const probe_height = 0.3;
const hill_step = 4;
const hill_margin = 0.5;
/// The flow's speed from the level's fall s, in metres a metre over `fall_span` points each side: `speed_scale`
/// sqrt(s) m/s, as Manning's formula grows with the slope, within `speed_range`.
const fall_span = 16;
const speed_scale = 6;
const speed_range = .{ 0.2, 1.5 };
/// The share of the current frame the anti-aliasing takes at least where the water moves (Unreal's responsive flag).
const responsive = 0.55;
/// Seconds the water's clock steps each rendered frame, whatever the frame's real time, so runs repeat.
pub const clock_step = 1.0 / 60.0;
const ripple_side = 256;
const ripple_waves = 48;

/// Of shaders/water.slang: 10 sampled textures and 1 storage buffer with the sky's.
pub const own_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .texture, .texture, .texture, .sampler, .texture, .texture, .uniform, .texture, .texture };

/// A run of up to `chunk_sections` sections of one line: its bounds, its indices and the points the height field is
/// tested at.
pub const Chunk = struct {
    min: math.Vec3,
    max: math.Vec3,
    first: u32,
    count: u32,
    probes: [chunk_sections / probe_every + 1]math.Vec3 = undefined,
    probe_count: u32 = 0,
};

/// The ribbon on the CPU: per section four vertices (edge, centre twice, edge), each two float4s as
/// shaders/water.slang reads them; two quads a pair of sections, as triangles.
pub const Ribbon = struct {
    vertices: [][2][4]f32,
    indices: []u32,
    chunks: []Chunk,
    sections: u32,

    pub fn deinit(r: Ribbon, allocator: std.mem.Allocator) void {
        allocator.free(r.vertices);
        allocator.free(r.indices);
        allocator.free(r.chunks);
    }
};

/// The ribbon of `lines`: a section at every `point_step`th point and at each line's last, and one at the reach
/// upstream of its source; each section flat across at its point's level, from `left` to `right` across it. The
/// flow runs down the line.
pub fn ribbon(allocator: std.mem.Allocator, lines: []const format.StreamLine) !Ribbon {
    var vertices: std.ArrayList([2][4]f32) = .empty;
    defer vertices.deinit(allocator);
    var indices: std.ArrayList(u32) = .empty;
    defer indices.deinit(allocator);
    var chunks: std.ArrayList(Chunk) = .empty;
    defer chunks.deinit(allocator);
    var sections: u32 = 0;
    for (lines) |line| {
        const points = line.points;
        if (points.len < 2) continue;
        const a0 = format.across(points, 0);
        // Upstream of the source, then down the line.
        const ahead: [2]f32 = .{ a0[1], -a0[0] };
        var chunk: ?Chunk = null;
        var in_chunk: u32 = 0;
        var k: usize = 0;
        var n: usize = 0;
        while (k < points.len) : (n += 1) {
            const p = points[k];
            const c = format.across(points, k);
            var x = p.x;
            var z = p.z;
            if (n == 0 and line.source_reach > 0) {
                x -= ahead[0] * line.source_reach;
                z -= ahead[1] * line.source_reach;
            }
            const before = points[k -| fall_span];
            const after = points[@min(k + fall_span, points.len - 1)];
            const run = @sqrt((after.x - before.x) * (after.x - before.x) + (after.z - before.z) * (after.z - before.z));
            const fall = if (run > 0) @max(before.level - after.level, 0) / run else 0;
            const speed = std.math.clamp(speed_scale * @sqrt(fall), speed_range[0], speed_range[1]);
            const flow: [2]f32 = .{ c[1] * speed, -c[0] * speed };
            const left: math.Vec3 = .{ x - c[0] * p.left, p.level, z - c[1] * p.left };
            const right: math.Vec3 = .{ x + c[0] * p.right, p.level, z + c[1] * p.right };
            // The last word is metres to the ribbon's edge, so the centre is there twice, once for each side.
            // Fade reflection and wetness at the artificial upstream extension.
            const flow4: [4]f32 = .{ flow[0], flow[1], if (n == 0 and line.source_reach > 0) 0 else 1, 0 };
            try vertices.appendSlice(allocator, &.{
                .{ .{ left[0], p.level, left[2], 0 }, flow4 },
                .{ .{ x, p.level, z, p.left }, flow4 },
                .{ .{ x, p.level, z, p.right }, flow4 },
                .{ .{ right[0], p.level, right[2], 0 }, flow4 },
            });
            const v: u32 = @intCast(vertices.items.len - 4);
            const probe: math.Vec3 = .{ x, p.level + probe_height, z };
            if (chunk == null) {
                chunk = .{ .min = @min(left, right), .max = @max(left, right), .first = @intCast(indices.items.len), .count = 0 };
            } else {
                const q = v - 4;
                try indices.appendSlice(allocator, &.{ q, q + 1, v + 1, q, v + 1, v, q + 2, q + 3, v + 3, q + 2, v + 3, v + 2 });
                in_chunk += 1;
            }
            const ch = &chunk.?;
            ch.min = @min(ch.min, left, right);
            ch.max = @max(ch.max, left, right);
            const last = k == points.len - 1;
            if (in_chunk % probe_every == 0 or last) {
                ch.probes[ch.probe_count] = probe;
                ch.probe_count += 1;
            }
            if (in_chunk == chunk_sections or last) {
                ch.count = @as(u32, @intCast(indices.items.len)) - ch.first;
                try chunks.append(allocator, ch.*);
                // The next chunk starts at this section.
                ch.* = .{ .min = @min(left, right), .max = @max(left, right), .first = @intCast(indices.items.len), .count = 0 };
                ch.probes[0] = probe;
                ch.probe_count = 1;
                in_chunk = 0;
            }
            sections += 1;
            // The upstream section stands before the first point's own.
            if (n == 0 and line.source_reach > 0) continue;
            k = if (k + point_step < points.len or last) k + point_step else points.len - 1;
        }
    }
    return .{ .vertices = try vertices.toOwnedSlice(allocator), .indices = try indices.toOwnedSlice(allocator), .chunks = try chunks.toOwnedSlice(allocator), .sections = sections };
}

/// Whether `ground` hides `q` from `eye`: it stands over the segment between them by `hill_margin` somewhere,
/// sampled every `hill_step` metres.
/// shortcut: only the height field hides, not trees or rocks; test against the depth pyramid if stream views in a
/// forest pay for chunks they do not show.
fn hidden(ground: format.Ground, eye: math.Vec3, q: math.Vec3) bool {
    const d = q - eye;
    const steps: u32 = @intFromFloat(@min(math.length(d) / hill_step, range / hill_step));
    var k: u32 = 1;
    while (k < steps) : (k += 1) {
        const p = eye + d * @as(math.Vec3, @splat(@as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(steps))));
        if (ground.height(p[0], p[2]) > p[1] + hill_margin) return true;
    }
    return false;
}

/// Whether the box is on the inner side of every plane, by its corner furthest along each plane's normal.
pub fn inFrustum(min: math.Vec3, max: math.Vec3, planes: [6]math.Vec4) bool {
    for (planes) |p| {
        const corner: math.Vec3 = .{ if (p[0] >= 0) max[0] else min[0], if (p[1] >= 0) max[1] else min[1], if (p[2] >= 0) max[2] else min[2] };
        if (math.dot(math.xyz(p), corner) + p[3] < 0) return false;
    }
    return true;
}

/// The chunks of `chunks` the view may see: in the frustum, within `range` and not hidden by `ground` (when not
/// null) at all their probes. Writes their indices into `out` and returns how many.
pub fn visibleChunks(chunks: []const Chunk, ground: ?format.Ground, v: lod.View, out: []u32) usize {
    var count: usize = 0;
    for (chunks, 0..) |c, i| {
        const nearest = @min(@max(v.eye, c.min), c.max);
        if (math.length(nearest - v.eye) > range or !inFrustum(c.min, c.max, v.planes)) continue;
        if (ground) |g| {
            for (c.probes[0..c.probe_count]) |q| {
                if (!hidden(g, v.eye, q)) break;
            } else continue;
        }
        out[count] = @intCast(i);
        count += 1;
    }
    return count;
}

/// Conservative upper surface per 4 m ground-cover tile. The actual ribbon includes
/// a cap at each source and extends beyond the bed the placement maps describe.
/// Use the highest corner of any overlapping triangle, including at confluences.
pub const Levels = std.AutoHashMapUnmanaged([2]i32, f32);
pub const level_side = 4;

fn indexLevels(allocator: std.mem.Allocator, r: Ribbon) !Levels {
    var result: Levels = .empty;
    errdefer result.deinit(allocator);
    var triangles = std.mem.window(u32, r.indices, 3, 3);
    while (triangles.next()) |tri| {
        var lo = [2]i32{ std.math.maxInt(i32), std.math.maxInt(i32) };
        var hi = [2]i32{ std.math.minInt(i32), std.math.minInt(i32) };
        var top = -std.math.inf(f32);
        for (tri) |idx| {
            const v = r.vertices[idx][0];
            top = @max(top, v[1]);
            for ([_]f32{ v[0], v[2] }, 0..) |coord, axis| {
                const cell: i32 = @intFromFloat(@floor(coord / level_side));
                lo[axis] = @min(lo[axis], cell);
                hi[axis] = @max(hi[axis], cell);
            }
        }
        var z = lo[1];
        while (z <= hi[1]) : (z += 1) {
            var x = lo[0];
            while (x <= hi[0]) : (x += 1) {
                const e = try result.getOrPut(allocator, .{ x, z });
                e.value_ptr.* = if (e.found_existing) @max(e.value_ptr.*, top) else top;
            }
        }
    }
    return result;
}

pub const Water = struct {
    levels: Levels,
    /// Off, the pass is never drawn.
    on: bool = true,
    /// Off, the water lies flat.
    ripples: bool = true,
    /// Fixed time step for captures. The interactive loop supplies elapsed time.
    step: f32 = clock_step,
    time: f32 = 0,
    /// Off, chunks the height field hides are drawn too.
    hills: bool = true,
    medium: Medium,
    lines: []const format.StreamLine,
    ground: format.Ground,
    chunks: []Chunk,
    sections: u32,
    triangles: u32,
    /// The chunks the last `prepare` kept, the first `visible_count` of them.
    visible: []u32,
    visible_count: usize = 0,
    vertices: gpu.Buffer,
    indices: gpu.Buffer,
    /// One `shared.DrawArgs` per chunk.
    args: gpu.Buffer,
    ripple_map: gpu.Texture,
    ripple_sampler: gpu.Sampler,
    uniform: gpu.Buffer,
    pipeline: gpu.RenderPipeline,
    /// `pipeline` under weather (shaders/water.slang built with WEATHER), with the same group.
    weather_pipeline: gpu.RenderPipeline,
    copy_pipeline: gpu.RenderPipeline,
    sea: ?Sea,
    /// The water near the eye, which moves by itself.
    live: Live,

    /// The water's target at the scene's size and the groups that read it, rebuilt with the renderer's targets.
    pub const Target = struct {
        texture: gpu.Texture,
        copy_group: gpu.BindGroup,
        group: gpu.BindGroup,
        /// The tone pass's and the exposure meter's, reading `texture` in the scene's place.
        tone_group: gpu.BindGroup,
        meter_group: gpu.BindGroup,
        sea: ?Sea.Target,
    };

    /// What reads the scene after the water: the tone pass and the exposure meter, with what else they bind.
    pub const Readers = struct { tone: gpu.RenderPipeline, meter: gpu.ComputePipeline, tone_uniform: gpu.Buffer, adapted: gpu.Buffer };

    /// The water along `lines` over `ground`, both of which must outlive it, and `terrain`, which draws that ground; `sky` is the sky's bindings, last in
    /// the water's pipeline. `sea` goes with it; its pass has a depth, which the ribbon neither tests nor writes.
    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, lines: []const format.StreamLine, ground: format.Ground, terrain: *const Terrain, medium: Medium, sea: ?Sea, detail: Detail, comptime sky: anytype) !Water {
        const r = try ribbon(allocator, lines);
        defer allocator.free(r.vertices);
        defer allocator.free(r.indices);
        errdefer allocator.free(r.chunks);
        var levels = try indexLevels(allocator, r);
        errdefer levels.deinit(allocator);
        const args = try allocator.alloc([5]u32, @max(r.chunks.len, 1));
        defer allocator.free(args);
        @memset(args, .{ 0, 0, 0, 0, 0 });
        for (args[0..r.chunks.len], r.chunks) |*a, c| a.* = .{ c.count, 1, c.first, 0, 0 };
        const visible = try allocator.alloc(u32, r.chunks.len);
        errdefer allocator.free(visible);
        var shading: gpu.RenderPipelineDesc = .{
            .module = try d.createShaderModule(@embedFile("shaders/water")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .cull_mode = .none,
            .depth = if (sea != null) .{ .compare = .always, .write = false } else null,
            .bindings = &(own_bindings ++ sky),
        };
        const pipeline = try d.createRenderPipeline(shading);
        shading.module = try d.createShaderModule(@embedFile("shaders/water_weather"));
        const vertices = try upload(d, if (r.vertices.len > 0) std.mem.sliceAsBytes(r.vertices) else &@as([32]u8, @splat(0)), .{ .storage = true, .copy_dst = true });
        return .{
            .live = try .init(d, ground, .{ .uniform = terrain.uniform_buffer, .heights = terrain.heights }, vertices, if (sea) |s| s.shore_map else null, detail),
            .levels = levels,
            .sea = sea,
            .medium = medium,
            .lines = lines,
            .ground = ground,
            .chunks = r.chunks,
            .sections = r.sections,
            .triangles = @intCast(r.indices.len / 3),
            .visible = visible,
            .vertices = vertices,
            .indices = try upload(d, if (r.indices.len > 0) std.mem.sliceAsBytes(r.indices) else &@as([4]u8, @splat(0)), .{ .index = true, .copy_dst = true }),
            .args = try upload(d, std.mem.sliceAsBytes(args), .{ .indirect = true, .copy_dst = true }),
            .ripple_map = try rippleMap(d, allocator),
            .ripple_sampler = try d.createSampler(.{ .max_anisotropy = 8 }),
            .uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } }),
            .pipeline = pipeline,
            .weather_pipeline = try d.createRenderPipeline(shading),
            .copy_pipeline = try d.createRenderPipeline(.{
                .module = try d.createShaderModule(@embedFile("shaders/watercopy")),
                .vertex_entry = "vs_main",
                .fragment_entry = "fs_main",
                .color_format = .rgba16_float,
                .cull_mode = .none,
                .bindings = &.{.texture},
            }),
        };
    }

    pub fn deinit(self: *Water, allocator: std.mem.Allocator) void {
        self.levels.deinit(allocator);
        allocator.free(self.chunks);
        allocator.free(self.visible);
    }

    /// The water's target for a scene target `scene` of `size` with its `depth`, and the groups reading it.
    pub fn target(self: *const Water, d: *gpu.Device, size: [2]u32, scene: gpu.Texture, depth: gpu.Texture, view: gpu.Buffer, canopy: ?@import("canopy.zig").Canopy, sky: anytype, readers: Readers) !Target {
        const texture = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
        return .{
            .texture = texture,
            .sea = if (self.sea) |*s| try s.target(d, size, view, scene, depth, &self.live, sky) else null,
            .copy_group = try d.createBindGroup(self.copy_pipeline, &.{.{ .texture = scene }}),
            .group = try d.createBindGroup(self.pipeline, &([_]gpu.Resource{
                .{ .buffer = view },                 .{ .buffer = self.uniform },                                     .{ .buffer = self.vertices },
                .{ .texture = scene },               .{ .texture = depth },                                           .{ .texture = self.ripple_map },
                .{ .sampler = self.ripple_sampler }, .{ .texture = if (canopy) |c| c.horizons else self.ripple_map }, .{ .texture = if (canopy) |c| c.look else self.ripple_map },
                .{ .buffer = self.live.uniform },    .{ .texture = self.live.shape },                                 .{ .texture = self.live.flow },
            } ++ sky)),
            .tone_group = try d.createBindGroup(readers.tone, &.{ .{ .buffer = readers.tone_uniform }, .{ .texture = texture }, .{ .buffer = readers.adapted } }),
            .meter_group = try d.createBindGroup(readers.meter, &.{ .{ .buffer = readers.tone_uniform }, .{ .texture = texture }, .{ .buffer = readers.adapted } }),
        };
    }

    /// Steps the clock, and the sea to `seconds` of the environment's, and keeps the chunks `view` may see; true when the pass is to be drawn.
    pub fn prepare(self: *Water, d: *gpu.Device, view: View, seconds: f64) bool {
        const v = view.lod;
        self.time += self.step;
        self.visible_count = if (self.on) visibleChunks(self.chunks, if (self.hills) self.ground else null, v, self.visible) else 0;
        const sea = if (self.sea) |*s| self.on and s.prepare(d, view, seconds, self.ripples) else false;
        if (self.visible_count == 0 and !sea) return false;
        _ = self.live.prepare(d, v.eye, view.ray[2], seconds, if (self.sea) |*s| s.state(seconds) else null, &self.levels);
        if (self.visible_count == 0) return true;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&Uniform.of(self.medium, self.time, self.ripples)));
        return true;
    }

    /// The copy of the scene and the ribbon's kept chunks over it, into `t.texture`, in one pass; with the weather
    /// variant if `weather`.
    pub fn draw(self: *const Water, frame: *gpu.Frame, t: Target, weather: bool) void {
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = t.texture }, .depth = if (t.sea) |s| .{ .texture = s.depth } else null });
        if (self.sea) |*s| s.draw(&pass, t.sea.?, weather) else {
            pass.setPipeline(self.copy_pipeline);
            pass.setBindGroup(t.copy_group);
            pass.draw(3, 1);
        }
        if (self.visible_count == 0) return pass.end();
        pass.setPipeline(if (weather) self.weather_pipeline else self.pipeline);
        pass.setBindGroup(t.group);
        pass.setIndexBuffer(self.indices);
        for (self.visible[0..self.visible_count]) |c| pass.drawIndexedIndirect(self.args, @as(u64, c) * 20);
        pass.end();
    }
};

fn upload(d: *gpu.Device, bytes: []const u8, usage: gpu.BufferUsage) !gpu.Buffer {
    const b = try d.createBuffer(.{ .size = bytes.len, .usage = usage });
    d.writeBuffer(b, 0, bytes);
    return b;
}

/// The tiling slope map: rg the slopes along x and z (0.5 flat) of a height field summed from `ripple_waves` sines
/// whose whole numbers of waves a tile make it tile, with amplitudes falling as the wavelength squared, scaled so the
/// steepest is 1; b a smooth noise that tiles, for the flow's phase. Mip levels average the level above.
fn rippleMap(d: *gpu.Device, allocator: std.mem.Allocator) !gpu.Texture {
    const n = ripple_side;
    const levels = std.math.log2_int(u32, n) + 1;
    const texture = try d.createTexture(.{ .width = n, .height = n, .mip_levels = levels, .format = .rgba8_unorm, .usage = .{ .sampled = true, .copy_dst = true } });
    var waves: [ripple_waves][4]f32 = undefined; // wave numbers along x and z, amplitude, phase
    var rng = std.Random.DefaultPrng.init(13);
    const random = rng.random();
    for (&waves) |*w| {
        const a, const b = while (true) {
            const a = random.intRangeAtMost(i32, -18, 18);
            const b = random.intRangeAtMost(i32, -18, 18);
            if (a * a + b * b >= 9) break .{ a, b };
        };
        const k2: f32 = @floatFromInt(a * a + b * b);
        w.* = .{ @floatFromInt(a), @floatFromInt(b), 1 / k2, random.float(f32) * std.math.tau };
    }
    const texels = try allocator.alloc([4]f32, n * n);
    defer allocator.free(texels);
    var most: f32 = 0;
    for (texels, 0..) |*t, i| {
        const u = @as(f32, @floatFromInt(i % n)) / n;
        const v = @as(f32, @floatFromInt(i / n)) / n;
        var s: [2]f32 = .{ 0, 0 };
        for (waves) |w| {
            const c = std.math.tau * w[2] * @cos(std.math.tau * (w[0] * u + w[1] * v) + w[3]);
            s[0] += c * w[0];
            s[1] += c * w[1];
        }
        t.* = .{ s[0], s[1], 0.5 + 0.25 * @sin(std.math.tau * (2 * u + v) + 1.3) + 0.25 * @sin(std.math.tau * (3 * v - u) + 0.4), 1 };
        most = @max(most, @abs(s[0]), @abs(s[1]));
    }
    for (texels) |*t| t.* = .{ t[0] / most, t[1] / most, t[2], 1 };
    const bytes = try allocator.alloc([4]u8, n * n);
    defer allocator.free(bytes);
    var side: usize = n;
    for (0..levels) |level| {
        for (bytes[0 .. side * side], texels[0 .. side * side]) |*b, t| b.* = .{
            @intFromFloat(@round(std.math.clamp(t[0] * 127.5 + 127.5, 0, 255))),
            @intFromFloat(@round(std.math.clamp(t[1] * 127.5 + 127.5, 0, 255))),
            @intFromFloat(@round(std.math.clamp(t[2] * 255, 0, 255))),
            255,
        };
        d.writeTexture(texture, @intCast(level), 0, std.mem.sliceAsBytes(bytes[0 .. side * side]));
        const half = @max(1, side / 2);
        for (0..half) |y| for (0..half) |x| {
            var sum: [4]f32 = @splat(0);
            for (0..2) |dy| for (0..2) |dx| {
                const t = texels[@min(2 * y + dy, side - 1) * side + @min(2 * x + dx, side - 1)];
                for (&sum, t) |*s, c| s.* += c / 4;
            };
            texels[y * half + x] = sum;
        };
        side = half;
    }
    return texture;
}

const testing = std.testing;

fn testLine(points: []format.StreamPoint, reach: f32) format.StreamLine {
    for (points, 0..) |*p, i| p.* = .{ .x = 0.5 * @as(f32, @floatFromInt(i)), .z = 0, .bed = 0, .half_width = 1, .level = 0.3 - 0.001 * @as(f32, @floatFromInt(i)), .left = 2, .right = 3 };
    return .{ .source_reach = reach, .points = points };
}

test "the ribbon: a section every other point and at the ends, chunks of 64 with bounds and probes" {
    var points: [301]format.StreamPoint = undefined;
    const lines = [_]format.StreamLine{testLine(&points, 4)};
    const r = try ribbon(testing.allocator, &lines);
    defer r.deinit(testing.allocator);
    // The upstream end, points 0, 2, ..., 300.
    try testing.expectEqual(@as(u32, 1 + 151), r.sections);
    try testing.expectEqual(@as(usize, 4 * 152), r.vertices.len);
    try testing.expectEqual(@as(usize, 12 * 151), r.indices.len);
    try testing.expectEqual(@as(usize, 3), r.chunks.len);
    // The upstream section: 4 m before the first point, edges `left` and `right` across it, at its level.
    try testing.expectEqual([4]f32{ -4, 0.3, -2, 0 }, r.vertices[0][0]);
    try testing.expectEqual([4]f32{ -4, 0.3, 0, 2 }, r.vertices[1][0]);
    try testing.expectEqual([4]f32{ -4, 0.3, 3, 0 }, r.vertices[3][0]);
    // The flow runs down the line.
    try testing.expect(r.vertices[0][1][0] > 0 and r.vertices[0][1][1] == 0);
    var indices: usize = 0;
    for (r.chunks, 0..) |c, i| {
        try testing.expectEqual(indices, c.first);
        indices += c.count;
        try testing.expect(c.count <= 12 * chunk_sections);
        for (r.indices[c.first..][0..c.count]) |v| {
            const p: math.Vec3 = r.vertices[v][0][0..3].*;
            try testing.expect(@reduce(.And, p >= c.min) and @reduce(.And, p <= c.max));
        }
        try testing.expect(c.probe_count >= 2);
        if (i + 1 < r.chunks.len) try testing.expectEqual(@as(u32, 12 * chunk_sections), c.count);
    }
    try testing.expectEqual(r.indices.len, indices);
    // The last section is the last point's.
    try testing.expectEqual(@as(f32, 150), r.vertices[r.vertices.len - 1][0][0]);
}

test "chunks: dropped outside the frustum, past the range and behind the hills" {
    var points: [301]format.StreamPoint = undefined;
    const lines = [_]format.StreamLine{testLine(&points, 0)};
    const r = try ribbon(testing.allocator, &lines);
    defer r.deinit(testing.allocator);
    const size: [2]u32 = .{ 640, 480 };
    var out: [8]u32 = undefined;
    const along: View = .init(size, .{ -10, 1.7, 0 }, .{ 0, 1.7, 0 }, std.math.pi / 3.0, 0.1);
    try testing.expectEqual(@as(usize, 3), visibleChunks(r.chunks, null, along.lod, &out));
    const away: View = .init(size, .{ -10, 1.7, 0 }, .{ -20, 1.7, 0 }, std.math.pi / 3.0, 0.1);
    try testing.expectEqual(@as(usize, 0), visibleChunks(r.chunks, null, away.lod, &out));
    const far: View = .init(size, .{ -2000, 1.7, 0 }, .{ 0, 1.7, 0 }, std.math.pi / 3.0, 0.1);
    try testing.expectEqual(@as(usize, 0), visibleChunks(r.chunks, null, far.lod, &out));
    // A ridge 8 m high across x = 100 to 110 m hides what lies wholly past it: chunks 0 and 1 (x 0 to 128) are seen.
    var h: [257 * 257]f32 = undefined;
    for (&h, 0..) |*y, i| {
        const x = @as(f32, @floatFromInt(i % 257)) - 128;
        y.* = if (x >= 100 and x <= 110) 8 else 0;
    }
    const g: format.Ground = .{ .n = 257, .spacing = 1, .origin = -128, .h = &h };
    try testing.expectEqual(@as(usize, 2), visibleChunks(r.chunks, g, along.lod, &out));
}

test "water exclusion covers negative tile coordinates and overlapping surfaces" {
    const a = std.testing.allocator;
    var verts = std.mem.zeroes([4][2][4]f32);
    verts[0][0] = .{ -1, 1, -1, 0 };
    verts[1][0] = .{ 1, 2, 1, 0 };
    verts[2][0] = .{ 1, 2, -1, 0 };
    verts[3][0] = .{ 1, 3, 0, 0 };
    var ids = [_]u32{ 0, 1, 2, 1, 2, 3 };
    var levels = try indexLevels(a, .{ .vertices = &verts, .indices = &ids, .chunks = &.{}, .sections = 0 });
    defer levels.deinit(a);
    try std.testing.expectEqual(@as(f32, 2), levels.get(.{ -1, -1 }).?);
    try std.testing.expectEqual(@as(f32, 3), levels.get(.{ 0, 0 }).?);
    try std.testing.expect(levels.get(.{ 1, 1 }) == null);
}
