//! Falling water (shaders/falls.slang), drawn over the shaded scene before the stream's water: strands of drops that
//! leave a lip and break up as they fall, with their spray and the mist at their foot, and sheets of water that run over
//! whatever surface they meet. The GPU works each drop out from the time and a hash, so nothing is kept from frame to
//! frame. The CPU leaves out strands outside the frustum and draws fewer, larger drops of those far off; the pass is
//! skipped when nothing is left.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const lod = @import("lod.zig");
const inFrustum = @import("water.zig").inFrustum;

/// Water that falls free from a point on a lip.
pub const Strand = struct {
    from: math.Vec3,
    /// Metres a second along x and z as it leaves the lip; it falls in front of the rock on that side.
    velocity: [2]f32,
    /// The height it lands at.
    foot: f32,
    /// Metres across at the lip.
    width: f32 = 0.3,
    /// Metres a second it widens by.
    spread: f32 = 0.35,
    /// In the air at once.
    drops: u32 = 2000,
    /// Ropes it leaves the lip in.
    threads: u32 = 5,
    /// How thick the mist at its foot is.
    mist: f32 = 0.1,
};

/// Water running from one point to another over whatever surface lies within `width` / 2 to each side of the line and
/// 1.6 m of it along `outward`: a veil down a rock face, or on level ground a wet hollow with standing water.
pub const Sheet = struct {
    from: math.Vec3,
    to: math.Vec3,
    /// Out of the surface, roughly.
    outward: math.Vec3,
    width: f32,
    /// 0 for only wet, 1 for white all over.
    foam: f32 = 0.5,
};

/// shaders/falls.slang's `Falls`.
pub const Uniform = extern struct {
    time: f32,
    strands: u32,
    _pad0: u32 = 0,
    _pad1: u32 = 0,
};

pub const max_strands = 64;
pub const max_sheets = 64;
const block = 256;
const max_blocks = 512;
const sheets_at = 4 * max_strands;
const blocks_at = sheets_at + 4 * max_sheets;
const gravity = 9.81;
const terminal = 13.0;
const sections = 12;
/// Every drop is drawn where a metre is this many pixels or more, a share of them in proportion where it is fewer.
const full_scale = 40.0;
/// Seconds after which the shader's clock starts again, so that a drop's time keeps its precision.
/// shortcut: the drops jump once each wrap, over an hour; blend two clocks if anyone sees it.
const clock = 4096.0;

/// Seconds to fall `h` metres against the air's drag: the inverse of the shader's `fallen`.
pub fn fallTime(h: f32) f32 {
    return terminal / gravity * std.math.acosh(@exp(@max(h, 0.01) * gravity / (terminal * terminal)));
}

/// The share of a strand's drops drawn where a metre is `px` pixels.
fn keptShare(px: f32) f32 {
    return std.math.clamp(px / full_scale, 0.05, 1);
}

const own_bindings = [_]gpu.Binding{ .uniform, .uniform, .storage, .texture };

pub const Falls = struct {
    strands: []const Strand,
    sheets: []const Sheet,
    /// What the last `prepare` kept.
    drops: u32 = 0,
    strand_count: u32 = 0,
    sheet_count: u32 = 0,
    uniform: gpu.Buffer,
    data: gpu.Buffer,
    /// Without and with weather (shaders/falls.slang built with WEATHER).
    pipelines: [2]Pipelines,
    mark: gpu.RenderPipeline,

    const Pipelines = struct { sheet: gpu.RenderPipeline, haze: gpu.RenderPipeline, drop: gpu.RenderPipeline };

    /// The groups that read the scene's depth, rebuilt with the renderer's targets.
    pub const Groups = struct { sheet: gpu.BindGroup, haze: gpu.BindGroup, drop: gpu.BindGroup, mark: gpu.BindGroup };

    /// `sky` is the sky's bindings, last in the pipelines.
    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, strands: []const Strand, sheets: []const Sheet, comptime sky: anytype) !Falls {
        var blocks: usize = 0;
        for (strands) |s| blocks += std.math.divCeil(usize, s.drops, block) catch unreachable;
        if (strands.len > max_strands or sheets.len > max_sheets or blocks > max_blocks) return error.TooMuchWater;
        var self: Falls = .{
            .strands = try allocator.dupe(Strand, strands),
            .sheets = undefined,
            .uniform = undefined,
            .data = undefined,
            .pipelines = undefined,
            .mark = undefined,
        };
        errdefer allocator.free(self.strands);
        self.sheets = try allocator.dupe(Sheet, sheets);
        errdefer allocator.free(self.sheets);
        self.uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
        self.data = try d.createBuffer(.{ .size = (blocks_at + max_blocks) * 16, .usage = .{ .storage = true, .copy_dst = true } });
        for (&self.pipelines, [_][]const u8{ @embedFile("shaders/falls"), @embedFile("shaders/falls_weather") }) |*p, code| {
            var desc: gpu.RenderPipelineDesc = .{
                .module = try d.createShaderModule(code),
                .vertex_entry = "vs_sheet",
                .fragment_entry = "fs_sheet",
                .color_format = .rgba16_float,
                .cull_mode = .back,
                .blend = .over,
                .bindings = &(own_bindings ++ sky),
            };
            p.sheet = try d.createRenderPipeline(desc);
            desc.cull_mode = .none;
            desc.vertex_entry = "vs_drop";
            desc.fragment_entry = "fs_drop";
            p.drop = try d.createRenderPipeline(desc);
            desc.blend = .add;
            desc.vertex_entry = "vs_haze";
            desc.fragment_entry = "fs_haze";
            p.haze = try d.createRenderPipeline(desc);
            desc.cull_mode = .back;
            desc.vertex_entry = "vs_sheet";
            desc.fragment_entry = "fs_mark";
            desc.bindings = &own_bindings;
            self.mark = try d.createRenderPipeline(desc);
        }
        return self;
    }

    pub fn deinit(self: *Falls, allocator: std.mem.Allocator) void {
        allocator.free(self.strands);
        allocator.free(self.sheets);
    }

    pub fn groups(self: *const Falls, d: *gpu.Device, view: gpu.Buffer, depth: gpu.Texture, sky: anytype) !Groups {
        const own = [_]gpu.Resource{ .{ .buffer = view }, .{ .buffer = self.uniform }, .{ .buffer = self.data }, .{ .texture = depth } };
        const p = self.pipelines[0];
        return .{
            .sheet = try d.createBindGroup(p.sheet, &(own ++ sky)),
            .haze = try d.createBindGroup(p.haze, &(own ++ sky)),
            .drop = try d.createBindGroup(p.drop, &(own ++ sky)),
            .mark = try d.createBindGroup(self.mark, &own),
        };
    }

    /// Sends what `v` may see at `seconds`; true when there is anything to draw.
    pub fn prepare(self: *Falls, d: *gpu.Device, v: lod.View, seconds: f64) bool {
        var data: [blocks_at + max_blocks][4]f32 = undefined;
        self.drops = 0;
        self.strand_count = 0;
        self.sheet_count = 0;
        var blocks: u32 = 0;
        for (self.strands, 0..) |s, i| {
            const time = fallTime(s.from[1] - s.foot);
            const speed = @sqrt(s.velocity[0] * s.velocity[0] + s.velocity[1] * s.velocity[1]);
            const reach = 1.5 + s.width + (speed + 3 * s.spread) * time;
            const min: math.Vec3 = .{ s.from[0] - reach, s.foot - 0.5, s.from[2] - reach };
            const max: math.Vec3 = .{ s.from[0] + reach, s.from[1] + 0.5, s.from[2] + reach };
            if (!inFrustum(min, max, v.planes)) continue;
            const nearest = @min(@max(v.eye, min), max);
            const share = keptShare(v.proj_px / @max(math.length(nearest - v.eye), 0.1));
            const kept = @max(@as(f32, @floatFromInt(s.drops)) * share, @min(block, @as(f32, @floatFromInt(s.drops))));
            const k = self.strand_count;
            data[4 * k ..][0..4].* = .{
                .{ s.from[0], s.from[1], s.from[2], s.width },
                .{ s.velocity[0], s.velocity[1], s.spread, s.mist },
                // As much water in fewer drops: each covers more, in both directions.
                .{ time, s.foot, kept, @sqrt(1 / share) },
                .{ @floatFromInt(@max(s.threads, 1)), @floatFromInt(i), @floatFromInt(s.drops), 0 },
            };
            const n: u32 = @intFromFloat(@ceil(kept / block));
            for (0..n) |b| data[blocks_at + blocks + b] = .{ @floatFromInt(k), @floatFromInt(b * block), 0, 0 };
            blocks += n;
            self.strand_count += 1;
        }
        self.drops = blocks * block;
        for (self.sheets, 0..) |s, i| {
            const line = s.to - s.from;
            const length = math.length(line);
            const along = line / @as(math.Vec3, @splat(length));
            const pad: math.Vec3 = @splat(s.width / 2 + 1.6);
            if (!inFrustum(@min(s.from, s.to) - pad, @max(s.from, s.to) + pad, v.planes)) continue;
            // Square to the line.
            const outward = math.normalize(s.outward - along * @as(math.Vec3, @splat(math.dot(s.outward, along))));
            data[sheets_at + 4 * self.sheet_count ..][0..4].* = .{
                .{ s.from[0], s.from[1], s.from[2], s.width / 2 },
                .{ along[0], along[1], along[2], length },
                .{ outward[0], outward[1], outward[2], s.foam },
                .{ @floatFromInt(i), 0, 0, 0 },
            };
            self.sheet_count += 1;
        }
        if (self.strand_count + self.sheet_count == 0) return false;
        const Part = struct { usize, usize };
        for ([_]Part{ .{ 0, 4 * self.strand_count }, .{ sheets_at, 4 * self.sheet_count }, .{ blocks_at, blocks } }) |p| {
            if (p[1] > 0) d.writeBuffer(self.data, p[0] * 16, std.mem.sliceAsBytes(data[p[0]..][0..p[1]]));
        }
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&Uniform{ .time = @floatCast(@mod(seconds, clock)), .strands = self.strand_count }));
        return true;
    }

    pub fn draw(self: *const Falls, frame: *gpu.Frame, scene: gpu.Texture, g: Groups, weather: bool) void {
        const p = self.pipelines[@intFromBool(weather)];
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = scene, .load = .load } });
        const Draw = struct { gpu.RenderPipeline, gpu.BindGroup, u32 };
        for ([_]Draw{
            .{ p.sheet, g.sheet, 36 * self.sheet_count },
            .{ self.mark, g.mark, 36 * self.sheet_count },
            .{ p.haze, g.haze, (6 * sections + 6) * self.strand_count },
            .{ p.drop, g.drop, 3 * self.drops },
        }) |one| if (one[2] > 0) {
            pass.setPipeline(one[0]);
            pass.setBindGroup(one[1]);
            pass.draw(one[2], 1);
        };
        pass.end();
    }
};

test "a drop lands when its strand says, and far strands keep their water in fewer drops" {
    for ([_]f32{ 0.5, 8, 12, 40 }) |h| {
        const t = fallTime(h);
        const down = terminal * terminal / gravity * @log(std.math.cosh(gravity * t / terminal));
        try std.testing.expectApproxEqRel(h, down, 1e-3);
        // Later than without the air.
        try std.testing.expect(t >= @sqrt(2 * h / gravity) * 0.999);
    }
    try std.testing.expectEqual(@as(f32, 1), keptShare(100));
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), keptShare(full_scale / 2.0), 1e-6);
    try std.testing.expect(keptShare(0) > 0);
}
