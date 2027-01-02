const std = @import("std");
const bagel = @import("bagel");
const gpu = bagel.gpu;
const Passes = bagel.Passes;
const flow = bagel.flow;
const R = gpu.Resource;

pub const extent = [3]u32{ 3072, 360, 80 };
const cells = extent[0] * extent[1] * extent[2];
pub const wide_cells = cells / 64;
const finest = 0.06;
const widens = 860.0;
const stretch_parcels = 1 << 16;

pub fn spread(along: f32, ahead: f32) [2]f32 {
    return .{ along, extent[0] * (0.5 - 0.32 * std.math.clamp(ahead, -1, 1)) };
}

pub fn begins(weft: [2]f32, c: f32) f32 {
    return weft[0] + finest * widens * std.math.sinh((c - weft[1]) / widens);
}

fn begun(lots: u32, take: u32, takes: u32) u32 {
    return 5 * take * lots / (4 * takes) -| lots / 4;
}

test "the frames that share a step have all of the parcels between them, the first the fewest" {
    for (1..5) |takes| {
        try std.testing.expectEqual(0, begun(131072, 0, @intCast(takes)));
        try std.testing.expectEqual(131072, begun(131072, @intCast(takes), @intCast(takes)));
    }
    try std.testing.expectEqual(131072 / 16, begun(131072, 1, 4));
}

pub const Weave = struct {
    count: u32,
    parcels: gpu.Buffer,
    water: gpu.Buffer,
    push: gpu.Buffer,
    cloth: gpu.Texture,
    veer: gpu.Texture,
    torn: gpu.Buffer,
    veil: gpu.Texture,
    dims: [2]gpu.Texture,
    pipelines: [8]gpu.ComputePipeline,
    groups: [8]gpu.BindGroup,

    pub fn init(d: *gpu.Device, parcel_count: u32, uniform: gpu.Buffer, clamp: gpu.Sampler, noise: [2]R) !Weave {
        const count = std.mem.alignForward(u32, parcel_count, stretch_parcels);
        const parcels = try d.createBuffer(.{ .size = @as(u64, count) * 32, .usage = .{ .storage = true } });
        errdefer d.destroyBuffer(parcels);
        const water = try d.createBuffer(.{ .size = cells * 4, .usage = .{ .storage = true } });
        errdefer d.destroyBuffer(water);
        const push = try d.createBuffer(.{ .size = cells / 8 * 16, .usage = .{ .storage = true } });
        errdefer d.destroyBuffer(push);
        const cloth = try d.createTexture(.{ .width = extent[0], .height = extent[1], .layers = extent[2], .dimension = .@"3d", .format = .rg16_float, .usage = .{ .sampled = true, .storage = true } });
        errdefer d.destroyTexture(cloth);
        const veer = try d.createTexture(.{ .width = extent[0] / 2, .height = extent[1] / 2, .layers = extent[2] / 2, .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } });
        errdefer d.destroyTexture(veer);
        const torn = try d.createBuffer(.{ .size = cells / 64 * 4, .usage = .{ .storage = true } });
        errdefer d.destroyBuffer(torn);
        const veil = try d.createTexture(.{ .width = extent[0] / 4, .height = extent[1] / 4, .layers = extent[2] / 4, .dimension = .@"3d", .format = .r32_float, .usage = .{ .sampled = true, .storage = true } });
        errdefer d.destroyTexture(veil);
        var dims: [2]gpu.Texture = undefined;
        for (&dims, 0..) |*x, i| {
            errdefer for (dims[0..i]) |y| d.destroyTexture(y);
            x.* = try d.createTexture(.{ .width = extent[0] / 4, .height = extent[1] / 4, .layers = extent[2] / 4, .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .sampled = true, .storage = true } });
        }
        errdefer for (dims) |x| d.destroyTexture(x);
        const codes = [8][]const u8{ @embedFile("shaders/cascadeweave_clear"), @embedFile("shaders/cascadeweave_clear"), @embedFile("shaders/cascadeweave_clear"), @embedFile("shaders/cascadeparcel"), @embedFile("shaders/cascadeweave"), @embedFile("shaders/cascadeweave_veer"), @embedFile("shaders/cascadeweave_veil"), @embedFile("shaders/cascadeparcel_start") };
        const falls = [_]gpu.Binding{ .uniform, .storage, .texture, .sampler, .texture, .sampler, .storage, .storage, .storage };
        const own = [8][]const gpu.Binding{ &.{.storage}, &.{.storage}, &.{.storage}, &falls, &.{ .uniform, .storage, .image, .texture, .sampler }, &.{ .uniform, .storage, .image }, &.{ .uniform, .storage, .image }, &falls };
        const u = R{ .buffer = uniform };
        const fall = [_]R{ u, .{ .buffer = parcels }, .{ .texture = veer }, .{ .sampler = clamp } } ++ noise ++ .{ R{ .buffer = water }, R{ .buffer = push }, R{ .buffer = torn } };
        const bound = [8][]const R{ &.{.{ .buffer = water }}, &.{.{ .buffer = push }}, &.{.{ .buffer = torn }}, &fall, &.{ u, .{ .buffer = water }, .{ .texture = cloth }, .{ .texture = veil }, .{ .sampler = clamp } }, &.{ u, .{ .buffer = push }, .{ .texture = veer } }, &.{ u, .{ .buffer = torn }, .{ .texture = veil } }, &fall };
        var pipelines: [8]gpu.ComputePipeline = undefined;
        var groups: [8]gpu.BindGroup = undefined;
        for (&pipelines, &groups, codes, own, bound) |*p, *g, code, layout, resources| {
            p.* = try d.createComputePipeline(.{ .module = try d.createShaderModule(code), .entry = "cs_main", .workgroup_size = 256, .bindings = layout });
            g.* = try d.createBindGroup(p.*, resources);
        }
        return .{ .count = count, .parcels = parcels, .water = water, .push = push, .cloth = cloth, .veer = veer, .torn = torn, .veil = veil, .dims = dims, .pipelines = pipelines, .groups = groups };
    }

    pub fn deinit(self: *Weave, d: *gpu.Device) void {
        for ([_]gpu.Buffer{ self.parcels, self.water, self.push, self.torn }) |b| d.destroyBuffer(b);
        d.destroyTexture(self.cloth);
        d.destroyTexture(self.veer);
        d.destroyTexture(self.veil);
        for (self.dims) |x| d.destroyTexture(x);
    }

    pub fn step(self: *const Weave, passes: *Passes, frame: *gpu.Frame, run: ?u32) void {
        const steps = run orelse 0;
        for (0..steps + 1) |n| for ([7]u8{ 0, 1, 2, if (run != null and n == 0) 7 else 3, 5, 6, 4 }) |i| {
            if (n < steps and (i == 4 or i == 6)) continue;
            self.one(passes, frame, i);
        };
    }

    fn one(self: *const Weave, passes: *Passes, frame: *gpu.Frame, i: usize) void {
        const names = [8][]const u8{ "falls clear", "falls clear", "falls clear", "falls parcels", "falls cloth", "falls cloth", "falls cloth", "falls start" };
        const counts = [8]u32{ cells / 4, cells / 8, cells / 256, self.count, cells, cells / 8, cells / 64, self.count };
        flow.run(frame, passes, names[i], self.pipelines[i], self.groups[i], (counts[i] + 255) / 256);
    }

    pub fn fold(self: *const Weave, passes: *Passes, frame: *gpu.Frame, counted: bool) void {
        if (counted) for ([3]usize{ 5, 6, 4 }) |i| self.one(passes, frame, i);
        for (0..3) |i| self.one(passes, frame, i);
    }

    pub fn share(self: *const Weave, pass: *gpu.ComputePass, take: u32, takes: u32) void {
        pass.setPipeline(self.pipelines[3]);
        pass.setBindGroup(self.groups[3]);
        pass.dispatch(begun(self.count / 256, take + 1, takes) - begun(self.count / 256, take, takes));
    }
};

test "shaders repeat these constants" {
    try bagel.expectConstants("cascade.slang", @embedFile("cascade.slang"), .{ .{ "WEAVE", extent }, .{ "FINEST", finest }, .{ "WIDENS", widens }, .{ "STRETCH_PARCELS", stretch_parcels } });
}

test "the finest cells lie next to the eye, and most of the rest where it looks" {
    try std.testing.expectEqual([2]f32{ 30, 1536 }, spread(30, 0));
    try std.testing.expect(spread(0, 1)[1] < 600 and spread(0, 5)[1] == spread(0, 1)[1]);
}
