const std = @import("std");
const bagel = @import("bagel");
const math = @import("math");
const grains = @import("grains.zig");
const gpu = bagel.gpu;
const Shading = bagel.Shading;

pub const Detail = struct {
    cell: f32 = 0.01,
    grains: f32 = 1,
};

pub const Desc = struct {
    corner: [2]f32,
    spacing: f32,
    size: [2]u32,
    heights: []const f32,
    deep: f32 = 0.3,
    colour: [3]f32,
    roughness: f32 = 0.9,
    uneven: f32 = 0.002,
    lies: f32 = 0.78,
    stands: f32 = 1.7,
    packs: f32 = 0.45,
    weighs: f32 = 120,
    flies: []const Flyer = &.{},
};

pub const Flyer = extern struct {
    kind: u32 = 0,
    part: f32 = 0,
    size: [2]f32 = @splat(0),
};

const Row = extern struct {
    ground: [4]f32,
    look: [4]f32,
    ways: [4]f32,
    corner: [2]i32 = @splat(0),
    size: [2]u32,
    solids: u32 = 0,
    seconds: f32 = 0,
    frame: u32 = 0,
    fresh: u32 = 1,
    uneven: f32,
    weighs: f32,
    flyers: u32,
    cell: f32 = 0,
    flies: [4]Flyer,
    detail: f32 = 1,
    _pad: [3]u32 = @splat(0),
};

const side = 2048;
const tile = 16;
const tiles = side / tile;
const moving = 4096;
const slides = 6;
const settles = 180;
const calm = 4;
const lifts = 24576;

const quads = 32;
const quad_px = 2.4;
const levels = 11;
const finest = 0.25;
const max_nodes = 16384;

const Node = [4]f32;

const Laid = struct {
    desc: Desc,
    row: Row,
    steepest: f32,

    fn of(allocator: std.mem.Allocator, desc: Desc) !Laid {
        const n = desc.size;
        if (n[0] < 2 or n[1] < 2 or desc.heights.len != @as(usize, n[0]) * n[1]) return error.PackHeights;
        const own_heights = try allocator.dupe(f32, desc.heights);
        var steepest: f32 = 0;
        for (0..n[1] - 1) |z| for (0..n[0] - 1) |x| {
            const h = own_heights[z * n[0] + x];
            steepest = @max(steepest, @abs(own_heights[z * n[0] + x + 1] - h), @abs(own_heights[(z + 1) * n[0] + x] - h));
        };
        var own = desc;
        own.heights = own_heights;
        return .{ .desc = own, .steepest = steepest / desc.spacing, .row = .{
            .ground = .{ desc.corner[0], desc.corner[1], desc.spacing, 1 / desc.spacing },
            .look = desc.colour ++ .{desc.roughness},
            .ways = .{ desc.lies, desc.stands, desc.packs, desc.deep },
            .size = n,
            .uneven = desc.uneven,
            .weighs = desc.weighs,
            .flyers = @intCast(@min(desc.flies.len, 4)),
            .flies = flies: {
                var rows: [4]Flyer = @splat(.{});
                for (rows[0..@min(desc.flies.len, 4)], desc.flies[0..@min(desc.flies.len, 4)]) |*to, from| to.* = from;
                break :flies rows;
            },
        } };
    }
};

pub const Pack = struct {
    desc: Desc,
    row: Row,
    flies: [4]Flyer,
    steepest: f32,
    uniform: gpu.Buffer,
    heights: gpu.Texture,
    shape: gpu.Texture,
    farther: gpu.Texture,
    solid_rows: gpu.Buffer,
    heaps: gpu.Buffer,
    fallen: gpu.Buffer,
    lively: gpu.Buffer,
    places: gpu.Buffer,
    listed: gpu.Buffer,
    tile_args: gpu.Buffer,
    inner: [3]gpu.Buffer,
    wake: Pass,
    list: Pass,
    press: Pass,
    traded: ?Traded = null,
    send: Pass,
    take: Pass,
    shape_pass: Pass,
    clear: Pass,
    nodes: std.ArrayList(Node) = .empty,
    node_rows: gpu.Buffer,
    indices: gpu.Buffer,
    args: gpu.Buffer,
    id: gpu.RenderPipeline,
    id_group: gpu.BindGroup,
    shade: [2]Shading,
    shade_group: gpu.BindGroup,
    solids: [grains.max_solids]grains.SolidRow = undefined,
    awake: u32 = settles,

    const Traded = struct { with: gpu.Buffer, press: Pass, landed: Pass, meet: Pass, lift: Pass };
    const Pass = struct { pipeline: gpu.ComputePipeline, group: gpu.BindGroup };

    pub fn init(r: *bagel.Renderer, allocator: std.mem.Allocator, desc: Desc) !Pack {
        if (bagel.in_browser) return error.PackOnTheWeb;
        const d = r.device;
        const sky_bindings = &bagel.light_bindings;
        const sky = &r.steps.lights().resources();
        const laid: Laid = try .of(allocator, desc);
        errdefer allocator.free(laid.desc.heights);
        const n = desc.size;
        const uniform = try d.createBuffer(.{ .size = @sizeOf(Row), .usage = .{ .uniform = true, .copy_dst = true } });
        const heights = try d.createTexture(.{ .width = n[0], .height = n[1], .format = .r32_float, .usage = .{ .sampled = true, .copy_dst = true } });
        d.writeTexture(heights, 0, 0, std.mem.sliceAsBytes(laid.desc.heights));
        const picture: gpu.TextureDesc = .{ .width = side, .height = side, .format = .rgba16_float, .usage = .{ .storage = true, .sampled = true } };
        const shape = try d.createTexture(picture);
        const farther = try d.createTexture(picture);
        const storage: gpu.BufferUsage = .{ .storage = true };
        const solid_rows = try d.createBuffer(.{ .size = grains.max_solids * @sizeOf(grains.SolidRow), .usage = .{ .storage = true, .copy_dst = true } });
        const places = try d.createBuffer(.{ .size = tiles * tiles * 8, .usage = storage });
        const lively = try d.createBuffer(.{ .size = tiles * tiles * 4, .usage = storage });
        const stirred = try d.createBuffer(.{ .size = tiles * tiles * 4, .usage = storage });
        const runs = try d.createBuffer(.{ .size = tiles * tiles * 4, .usage = storage });
        const list = try d.createBuffer(.{ .size = tiles * tiles * 4, .usage = storage });
        const heaps = try d.createBuffer(.{ .size = side * side * 8, .usage = storage });
        const fallen = try d.createBuffer(.{ .size = side * side * 4, .usage = storage });
        const flows = try d.createBuffer(.{ .size = moving * tile * tile * 16, .usage = storage });
        const tile_args = try d.createBuffer(.{ .size = 12, .usage = .{ .storage = true, .indirect = true, .copy_dst = true, .copy_src = true } });

        const node_rows = try d.createBuffer(.{ .size = max_nodes * @sizeOf(Node), .usage = .{ .storage = true, .copy_dst = true } });
        const args = try d.createBuffer(.{ .size = @sizeOf(bagel.DrawArgs), .usage = .{ .indirect = true, .copy_dst = true } });
        var corners: [quads * quads * 6]u32 = undefined;
        for (0..quads) |k| for (0..quads) |i| {
            const a: u32 = @intCast(k * (quads + 1) + i);
            const s = a + quads + 1;
            corners[(k * quads + i) * 6 ..][0..6].* = .{ a, s, s + 1, a, s + 1, a + 1 };
        };
        const indices = try d.createBuffer(.{ .size = @sizeOf(@TypeOf(corners)), .usage = .{ .index = true, .copy_dst = true } });
        d.writeBuffer(indices, 0, std.mem.asBytes(&corners));
        var bindings: [32]gpu.Binding = undefined;
        const drawn = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture, .texture, .sampler, .storage };
        @memcpy(bindings[0..drawn.len], &drawn);
        @memcpy(bindings[drawn.len..][0..sky_bindings.len], sky_bindings);
        const module = try d.createShaderModule(@embedFile("shaders/packdraw"));
        const id = try d.createRenderPipeline(.{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_id",
            .color_format = .r32_uint,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .back,
            .bindings = &drawn,
        });
        const shading: gpu.RenderPipelineDesc = .{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .back,
            .bindings = bindings[0 .. drawn.len + sky_bindings.len],
        };
        const plain: Shading = try .with(d, shading, @embedFile("shaders/packdraw"), if (Shading.guides) @embedFile("shaders/packdraw_raw") else "");
        const stormy: Shading = try .with(d, shading, @embedFile("shaders/packdraw_weather"), if (Shading.guides) @embedFile("shaders/packdraw_weather_raw") else "");
        var resources: [32]gpu.Resource = undefined;
        const own = [_]gpu.Resource{ .{ .buffer = r.steps.solids.view_buffer }, .{ .buffer = uniform }, .{ .texture = heights }, .{ .texture = shape }, .{ .texture = farther }, .{ .sampler = try d.createSampler(.{}) }, .{ .buffer = node_rows } };
        @memcpy(resources[0..own.len], &own);
        @memcpy(resources[own.len..][0..sky.len], sky);
        return .{
            .desc = laid.desc,
            .row = laid.row,
            .flies = laid.row.flies,
            .steepest = laid.steepest,
            .uniform = uniform,
            .heights = heights,
            .shape = shape,
            .farther = farther,
            .solid_rows = solid_rows,
            .heaps = heaps,
            .fallen = fallen,
            .lively = lively,
            .places = places,
            .listed = list,
            .tile_args = tile_args,
            .inner = .{ stirred, runs, flows },
            .wake = try passOf(d, @embedFile("shaders/packtiles"), 64, &.{ .uniform, .texture, .storage, .storage, .storage, .storage, .storage }, &.{ .{ .buffer = uniform }, .{ .texture = heights }, .{ .buffer = solid_rows }, .{ .buffer = places }, .{ .buffer = lively }, .{ .buffer = stirred }, .{ .buffer = fallen } }),
            .list = try passOf(d, @embedFile("shaders/packtiles_list"), 64, &.{ .uniform, .storage, .storage, .storage, .storage }, &.{ .{ .buffer = uniform }, .{ .buffer = stirred }, .{ .buffer = runs }, .{ .buffer = list }, .{ .buffer = tile_args } }),
            .press = try passOf(d, @embedFile("shaders/packpress"), 256, &.{ .uniform, .texture, .texture, .storage, .storage, .storage, .storage, .storage, .storage }, &.{ .{ .buffer = uniform }, .{ .texture = heights }, .{ .texture = farther }, .{ .buffer = solid_rows }, .{ .buffer = places }, .{ .buffer = list }, .{ .buffer = heaps }, .{ .buffer = fallen }, .{ .buffer = lively } }),
            .send = try passOf(d, @embedFile("shaders/packflow"), 256, &.{ .uniform, .texture, .storage, .storage, .storage, .storage, .storage, .storage }, &.{ .{ .buffer = uniform }, .{ .texture = heights }, .{ .buffer = places }, .{ .buffer = list }, .{ .buffer = runs }, .{ .buffer = heaps }, .{ .buffer = flows }, .{ .buffer = lively } }),
            .take = try passOf(d, @embedFile("shaders/packflow_move"), 256, &.{ .uniform, .texture, .storage, .storage, .storage, .storage, .storage }, &.{ .{ .buffer = uniform }, .{ .texture = heights }, .{ .buffer = places }, .{ .buffer = list }, .{ .buffer = runs }, .{ .buffer = flows }, .{ .buffer = heaps } }),
            .shape_pass = try passOf(d, @embedFile("shaders/packshape"), 256, &.{ .storage, .storage, .storage, .image, .image }, &.{ .{ .buffer = places }, .{ .buffer = list }, .{ .buffer = heaps }, .{ .texture = shape }, .{ .texture = farther } }),
            .clear = try passOf(d, @embedFile("shaders/packshape_clear"), 256, &.{.image}, &.{.{ .texture = farther }}),
            .node_rows = node_rows,
            .indices = indices,
            .args = args,
            .id = id,
            .id_group = try d.createBindGroup(id, &own),
            .shade = .{ plain, stormy },
            .shade_group = try d.createBindGroup(plain.light, resources[0 .. own.len + sky.len]),
        };
    }

    pub fn again(self: *Pack, d: *gpu.Device, allocator: std.mem.Allocator, desc: Desc) !void {
        const laid: Laid = try .of(allocator, desc);
        allocator.free(self.desc.heights);
        d.writeTexture(self.heights, 0, 0, std.mem.sliceAsBytes(laid.desc.heights));
        const old = self.row;
        self.desc = laid.desc;
        self.row = laid.row;
        self.flies = laid.row.flies;
        self.steepest = laid.steepest;
        self.row.cell = old.cell;
        self.row.frame = old.frame;
        self.awake = settles;
    }

    pub fn restart(self: *Pack) void {
        self.row.solids = 0;
        self.row.fresh = 1;
        self.awake = settles;
    }

    pub fn deinit(self: *Pack, d: *gpu.Device, allocator: std.mem.Allocator) void {
        for ([_]gpu.Texture{ self.heights, self.shape, self.farther }) |t| d.destroyTexture(t);
        for ([_]gpu.Buffer{ self.uniform, self.solid_rows, self.heaps, self.fallen, self.lively, self.places, self.listed, self.tile_args, self.node_rows, self.indices, self.args } ++ self.inner) |b| d.destroyBuffer(b);
        allocator.free(self.desc.heights);
        self.nodes.deinit(allocator);
    }

    pub fn setSolids(self: *Pack, solids: []const grains.Solid) void {
        self.row.solids = @intCast(@min(solids.len, grains.max_solids));
        for (solids[0..self.row.solids], self.solids[0..self.row.solids]) |s, *row| row.* = .of(s);
        if (solids.len > 0) self.awake = settles;
    }

    pub fn throws(self: *const Pack, wind: f32) bool {
        return self.row.flyers > 0 and (self.awake > 0 or wind > calm);
    }

    fn trade(self: *Pack, d: *gpu.Device, g: *const grains.Grains) !Traded {
        if (self.traded) |t| if (std.meta.eql(t.with, g.births)) return t;
        const u: gpu.Resource = .{ .buffer = self.uniform };
        const f: gpu.Resource = .{ .buffer = g.uniform };
        const heights: gpu.Resource = .{ .texture = self.heights };
        const shape: gpu.Resource = .{ .texture = self.shape };
        const farther: gpu.Resource = .{ .texture = self.farther };
        const fallen: gpu.Resource = .{ .buffer = self.fallen };
        const lively: gpu.Resource = .{ .buffer = self.lively };
        const births: gpu.Resource = .{ .buffer = g.births };
        const tally: gpu.Resource = .{ .buffer = g.tally };
        self.traded = .{
            .with = g.births,
            .press = try passOf(d, @embedFile("shaders/packpress_throw"), 256, &.{ .uniform, .texture, .texture, .storage, .storage, .storage, .storage, .storage, .storage, .uniform, .storage, .storage }, &.{ u, heights, farther, .{ .buffer = self.solid_rows }, .{ .buffer = self.places }, .{ .buffer = self.listed }, .{ .buffer = self.heaps }, fallen, lively, f, births, tally }),
            .landed = try passOf(d, @embedFile("shaders/packtake_landed"), 64, &.{ .uniform, .uniform, .texture, .texture, .storage, .storage, .storage, .storage }, &.{ u, f, heights, shape, fallen, lively, .{ .buffer = g.landings }, tally }),
            .meet = try passOf(d, @embedFile("shaders/packtake"), 64, &.{ .uniform, .uniform, .texture, .texture, .storage, .storage, .storage }, &.{ u, f, heights, shape, fallen, lively, .{ .buffer = g.grains } }),
            .lift = try passOf(d, @embedFile("shaders/packlift"), 64, &.{ .uniform, .uniform, .texture, .texture, .texture, .storage, .storage, .uniform, .storage }, &.{ u, f, heights, shape, farther, births, tally, .{ .buffer = g.air.uniform }, .{ .buffer = g.air.handed } }),
        };
        return self.traded.?;
    }

    pub fn move(self: *Pack, s: *const bagel.Stage, detail: Detail, flying: ?*const grains.Grains) !void {
        const d = s.device;
        const view = s.view.lod;
        const p = &self.row;
        try self.select(s.allocator, view, detail.cell);
        d.writeBuffer(self.node_rows, 0, std.mem.sliceAsBytes(self.nodes.items));
        d.writeBuffer(self.args, 0, std.mem.asBytes(&bagel.DrawArgs{ .index_count = quads * quads * 6, .instance_count = @intCast(self.nodes.items.len) }));
        if (p.cell != detail.cell) {
            p.cell = detail.cell;
            p.fresh = 1;
            self.awake = settles;
        }
        p.detail = detail.grains;
        for (p.flies[0..p.flyers], self.flies[0..p.flyers]) |*to, from| to.size = grains.sized(from.size, p.detail);
        const metres = p.cell * tile;
        const corner = [2]i32{ @intFromFloat(@round(view.eye[0] / metres) - tiles / 2), @intFromFloat(@round(view.eye[2] / metres) - tiles / 2) };
        const moved = p.fresh != 0 or !std.meta.eql(corner, p.corner);
        p.corner = corner;
        p.seconds = @min(s.seconds, 0.05);
        p.frame += 1;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(p));
        const traded = if (flying) |g| try self.trade(d, g) else null;
        if (flying) |g| {
            const t = traded.?;
            run(s, t.landed, grains.max_landings / 64);
            run(s, t.meet, (g.flight.total + 63) / 64);
            const w = g.flight.wind;
            if (p.flyers > 0 and w[0] * w[0] + w[2] * w[2] > calm * calm) run(s, t.lift, @intFromFloat(@as(f32, lifts / 64) * p.detail));
        }
        if (self.awake == 0 and !moved and traded == null) return;
        self.awake -|= 1;
        if (p.solids > 0) d.writeBuffer(self.solid_rows, 0, std.mem.sliceAsBytes(self.solids[0..p.solids]));
        d.writeBuffer(self.tile_args, 0, std.mem.sliceAsBytes(&[3]u32{ 0, 1, 1 }));
        if (p.fresh != 0) run(s, self.clear, side * side / 256);
        run(s, self.wake, tiles * tiles / 64);
        run(s, self.list, tiles * tiles / 64);
        self.each(s, if (traded) |t| t.press else self.press);
        for (0..slides) |_| {
            self.each(s, self.send);
            self.each(s, self.take);
        }
        self.each(s, self.shape_pass);
        p.fresh = 0;
    }

    pub fn draw(self: *const Pack, pass: *gpu.RenderPass, variant: ?bagel.Variant) void {
        pass.setPipeline(if (variant) |v| self.shade[@intFromBool(v.weather)].of(v.guides) else self.id);
        pass.setBindGroup(if (variant != null) self.shade_group else self.id_group);
        pass.setIndexBuffer(self.indices);
        pass.drawIndexedIndirect(self.args, 0);
    }

    fn select(self: *Pack, allocator: std.mem.Allocator, view: bagel.LodView, cell: f32) !void {
        self.nodes.clearRetainingCapacity();
        const s = quads * cell * finest * @as(f32, 1 << (levels - 1));
        const a = self.desc;
        const wide = [2]f32{ @as(f32, @floatFromInt(a.size[0] - 1)) * a.spacing, @as(f32, @floatFromInt(a.size[1] - 1)) * a.spacing };
        var z = @floor(a.corner[1] / s) * s;
        while (z < a.corner[1] + wide[1]) : (z += s) {
            var x = @floor(a.corner[0] / s) * s;
            while (x < a.corner[0] + wide[0]) : (x += s) try self.descend(allocator, view, cell, x, z, levels - 1);
        }
    }

    fn descend(self: *Pack, allocator: std.mem.Allocator, view: bagel.LodView, cell: f32, x: f32, z: f32, level: u5) !void {
        const a = self.desc;
        const between = cell * finest * @as(f32, @floatFromInt(@as(u32, 1) << level));
        const s = quads * between;
        for ([_]f32{ x, z }, a.corner, a.size) |at, first, n| if (at + s <= first or at >= first + @as(f32, @floatFromInt(n - 1)) * a.spacing) return;
        const middle: math.Vec3 = .{ x + s / 2, self.height(x + s / 2, z + s / 2), z + s / 2 };
        const radius = 0.7072 * s * @sqrt(1 + 2 * self.steepest * self.steepest) + 0.6;
        for (view.planes) |p| if (p[0] * middle[0] + p[1] * middle[1] + p[2] * middle[2] + p[3] < -radius) return;
        const dx = @max(@abs(view.eye[0] - middle[0]) - s / 2, 0);
        const dz = @max(@abs(view.eye[2] - middle[2]) - s / 2, 0);
        const reach = between * view.proj_px / (quad_px * view.threshold_px);
        if (level > 0 and @sqrt(dx * dx + dz * dz) < reach / 2) {
            for (0..4) |k| try self.descend(allocator, view, cell, x + s / 2 * @as(f32, @floatFromInt(k & 1)), z + s / 2 * @as(f32, @floatFromInt(k >> 1)), level - 1);
            return;
        }
        if (self.nodes.items.len < max_nodes) try self.nodes.append(allocator, .{ x, z, between, reach });
    }

    pub fn height(self: *const Pack, x: f32, z: f32) f32 {
        var at: [2]usize = undefined;
        for (&at, [_]f32{ x, z }, self.desc.corner, self.desc.size) |*i, p, first, n| i.* = @intFromFloat(std.math.clamp(@round((p - first) / self.desc.spacing), 0, @as(f32, @floatFromInt(n - 1))));
        return self.desc.heights[at[1] * self.desc.size[0] + at[0]];
    }

    fn each(self: *const Pack, s: *const bagel.Stage, what: Pass) void {
        var pass = s.frame.beginComputePass();
        s.passes.label("pack");
        pass.setPipeline(what.pipeline);
        pass.setBindGroup(what.group);
        pass.dispatchIndirect(self.tile_args, 0);
        pass.end();
    }
};

fn run(s: *const bagel.Stage, what: Pack.Pass, count: u32) void {
    var pass = s.frame.beginComputePass();
    s.passes.label("pack");
    pass.setPipeline(what.pipeline);
    pass.setBindGroup(what.group);
    pass.dispatch(count);
    pass.end();
}

fn passOf(d: *gpu.Device, code: []const u8, size: u32, bindings: []const gpu.Binding, resources: []const gpu.Resource) !Pack.Pass {
    const pipeline = try d.createComputePipeline(.{ .module = try d.createShaderModule(code), .entry = "cs_main", .workgroup_size = size, .bindings = bindings });
    return .{ .pipeline = pipeline, .group = try d.createBindGroup(pipeline, resources) };
}

test "shaders repeat these constants" {
    try bagel.expectConstants("pack.slang", @embedFile("pack.slang"), .{ .{ "PACK_SIDE", side }, .{ "PACK_TILE", tile }, .{ "PACK_MOVING", moving } });
}

test "the shaders read the structs as they are written" {
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const press = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/packpress/" ++ format), .{});
        defer press.deinit();
        try bagel.expectLayout(Row, press.value, "pack");
    }
}
