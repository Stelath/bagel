//! Loose ground that lies on firm ground and gives way: snow, sand, mud. What moves through it ploughs it aside, it packs
//! down under weight, piles up in lumps and slides where it is too steep, and what became of it stays. It is a layer of its
//! own over any scene: a surface the game gives as heights, `deep` metres over what the game draws beneath.
//!
//! It is cells of 1 cm in a square of 20 m that goes with the eye (`Loose`: as fine as the quality has it), in tiles of 16,
//! of which only those run that something touches or that still slide (shaders/packtiles.slang, packpress.slang,
//! packflow.slang), and four times as wide ones in one of 82 m that remember what went on further off (packshape.slang).
//! It is drawn as squares of a grid, finer the nearer (packdraw.slang), in the visibility pass and again to shade it, with
//! the terrain's id.
//!
//! shortcut: past the 82 m tracks are forgotten; keep them in the game's own heights once a scene comes back to one.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const lod = @import("lod.zig");
const render = @import("renderer.zig");
const grains = @import("grains.zig");
const shared = @import("shared.zig");

/// What loose ground and grains may cost: `App.setQuality` picks these.
pub const Loose = struct {
    /// Metres along a cell of loose ground. A change of it starts the ground anew, without its tracks.
    cell: f32 = 0.01,
    /// Fine grains thrown for each that a game asks for, wider where fewer; clods stay as many.
    grains: f32 = 1,
};

pub const Desc = struct {
    /// World x and z of the first height, metres between them, and how many along x and along z.
    corner: [2]f32,
    spacing: f32,
    size: [2]u32,
    /// Of the undisturbed surface, a row along x at a time. Drawn rounded off between them.
    heights: []const f32,
    /// Metres down to the firm ground.
    deep: f32 = 0.3,
    /// The share of light it sends on, linear: 0.8 to 0.9 for fresh snow.
    colour: [3]f32,
    roughness: f32 = 0.9,
    /// Metres the undisturbed surface goes up and down over a few centimetres, as wind and sun leave it.
    uneven: f32 = 0.002,
    /// Rise over run that loose matter stays on, and settled matter; what was pressed stands steeper.
    lies: f32 = 0.78,
    stands: f32 = 1.7,
    /// The share of what is pressed that packs down and is not ploughed aside: fresh powder half, wet sand next to none.
    packs: f32 = 0.45,
    /// Kilograms a cubic metre of it, loose: 60 to 150 for fresh snow, 1500 for dry sand.
    weighs: f32 = 120,
    /// What flies off it, up to four, finest first. Whatever grains come down on it lie on it from then on, and wind over
    /// about 5 m/s drives the first two along its surface.
    flies: []const Flyer = &.{},
};

/// Grains that fly off where it is ploughed fast.
pub const Flyer = extern struct {
    /// Into the kinds `App.drawGrains` was given.
    kind: u32 = 0,
    /// The share of what is ploughed aside.
    part: f32 = 0,
    /// Radii in metres, smallest and largest.
    size: [2]f32 = @splat(0),
};

/// Mirrors `Pack` in shaders/pack.slang.
pub const Row = extern struct {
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
/// Times a frame that it slides.
const slides = 6;
/// Frames it goes on after the last solid was given.
const settles = 180;
/// Metres a second of wind below which none of it moves, and places a frame that a stronger one is tried at.
const calm = 4;
const lifts = 24576;

/// Quads along each square drawn, and the most pixels one may be wide for each that `threshold_px` allows to be off.
const quads = 32;
const quad_px = 2.4;
const levels = 11;
/// Of a cell, the narrowest quad: the surface runs smoothly from cell to cell, and steep walls show the quads.
const finest = 0.25;
const max_nodes = 16384;

/// A square drawn: its first corner, metres between vertices, how far off the next coarser takes over.
const Node = [4]f32;

/// What laying a `Desc` takes, its heights copied.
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
    /// As the game gave them.
    flies: [4]Flyer,
    steepest: f32,
    uniform: gpu.Buffer,
    heights: gpu.Texture,
    shape: gpu.Texture,
    farther: gpu.Texture,
    solid_rows: gpu.Buffer,
    /// The cells, `Heap` in shaders/pack.slang, what falls on each, and their tiles.
    heaps: gpu.Buffer,
    fallen: gpu.Buffer,
    lively: gpu.Buffer,
    places: gpu.Buffer,
    listed: gpu.Buffer,
    tile_args: gpu.Buffer,
    /// What only its passes know.
    inner: [3]gpu.Buffer,
    wake: Pass,
    list: Pass,
    press: Pass,
    /// With grains about: the same that throws some, what takes in those that landed or came down unseen, and the wind.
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
    /// Without and with weather.
    shade: [2]gpu.RenderPipeline,
    shade_group: gpu.BindGroup,
    solids: [grains.max_solids]grains.SolidRow = undefined,
    /// Frames left to run.
    awake: u32 = settles,

    const Traded = struct { with: gpu.Buffer, press: Pass, landed: Pass, meet: Pass, lift: Pass };
    const Pass = struct { pipeline: gpu.ComputePipeline, group: gpu.BindGroup };

    /// `view` is the renderer's own.
    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, desc: Desc, view: gpu.Buffer, sky_bindings: []const gpu.Binding, sky: []const gpu.Resource) !Pack {
        if (@import("build_options").gpu == .webgpu) return error.PackOnTheWeb; // its heights are 32-bit floats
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
        const args = try d.createBuffer(.{ .size = @sizeOf(shared.DrawArgs), .usage = .{ .indirect = true, .copy_dst = true } });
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
        var shading: gpu.RenderPipelineDesc = .{
            .module = module,
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            // Over the depth the id pipeline left, from the same vertex shader.
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .back,
            .bindings = bindings[0 .. drawn.len + sky_bindings.len],
        };
        const plain = try d.createRenderPipeline(shading);
        shading.module = try d.createShaderModule(@embedFile("shaders/packdraw_weather"));
        var resources: [32]gpu.Resource = undefined;
        const own = [_]gpu.Resource{ .{ .buffer = view }, .{ .buffer = uniform }, .{ .texture = heights }, .{ .texture = shape }, .{ .texture = farther }, .{ .sampler = try d.createSampler(.{}) }, .{ .buffer = node_rows } };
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
            .shade = .{ plain, try d.createRenderPipeline(shading) },
            .shade_group = try d.createBindGroup(plain, resources[0 .. own.len + sky.len]),
        };
    }

    /// Lays `desc`, of as many heights, in its place and in its memory.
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

    pub fn deinit(self: *Pack, d: *gpu.Device, allocator: std.mem.Allocator) void {
        for ([_]gpu.Texture{ self.heights, self.shape, self.farther }) |t| d.destroyTexture(t);
        for ([_]gpu.Buffer{ self.uniform, self.solid_rows, self.heaps, self.fallen, self.lively, self.places, self.listed, self.tile_args, self.node_rows, self.indices, self.args } ++ self.inner) |b| d.destroyBuffer(b);
        allocator.free(self.desc.heights);
        self.nodes.deinit(allocator);
    }

    /// In place of any before, as `Grains.setSolids`.
    pub fn setSolids(self: *Pack, solids: []const grains.Solid) void {
        self.row.solids = @intCast(@min(solids.len, grains.max_solids));
        for (solids[0..self.row.solids], self.solids[0..self.row.solids]) |s, *row| row.* = .of(s);
        if (solids.len > 0) self.awake = settles;
    }

    /// Whether it may throw grains this frame, for which those must move.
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
            .lift = try passOf(d, @embedFile("shaders/packlift"), 64, &.{ .uniform, .uniform, .texture, .texture, .texture, .storage, .storage, .uniform, .storage }, &.{ u, f, heights, shape, farther, births, tally, .{ .buffer = g.flow.uniform }, .{ .buffer = g.flow.handed } }),
        };
        return self.traded.?;
    }

    /// What `view` sees of it, and what has happened to it in the `seconds` since the last frame; `grainy` when grains have
    /// just moved.
    pub fn move(self: *Pack, d: *gpu.Device, allocator: std.mem.Allocator, frame: *gpu.Frame, r: *render.Renderer, view: lod.View, seconds: f32, grainy: bool) !void {
        const p = &self.row;
        try self.select(allocator, view, r.loose.cell);
        d.writeBuffer(self.node_rows, 0, std.mem.sliceAsBytes(self.nodes.items));
        d.writeBuffer(self.args, 0, std.mem.asBytes(&shared.DrawArgs{ .index_count = quads * quads * 6, .instance_count = @intCast(self.nodes.items.len) }));
        if (p.cell != r.loose.cell) {
            p.cell = r.loose.cell;
            p.fresh = 1;
            self.awake = settles;
        }
        p.detail = r.loose.grains;
        for (p.flies[0..p.flyers], self.flies[0..p.flyers]) |*to, from| to.size = grains.sized(from.size, p.detail);
        const metres = p.cell * tile;
        const corner = [2]i32{ @intFromFloat(@round(view.eye[0] / metres) - tiles / 2), @intFromFloat(@round(view.eye[2] / metres) - tiles / 2) };
        const moved = p.fresh != 0 or !std.meta.eql(corner, p.corner);
        p.corner = corner;
        p.seconds = @min(seconds, 0.05);
        p.frame += 1;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(p));
        const traded = if (grainy) try self.trade(d, &r.grains.?) else null;
        if (traded) |t| {
            run(frame, r, t.landed, grains.max_landings / 64);
            run(frame, r, t.meet, (r.grains.?.flight.total + 63) / 64);
            const w = r.grains.?.flight.wind;
            if (p.flyers > 0 and w[0] * w[0] + w[2] * w[2] > calm * calm) run(frame, r, t.lift, @intFromFloat(@as(f32, lifts / 64) * p.detail));
        }
        if (self.awake == 0 and !moved and traded == null) return;
        self.awake -|= 1;
        if (p.solids > 0) d.writeBuffer(self.solid_rows, 0, std.mem.sliceAsBytes(self.solids[0..p.solids]));
        d.writeBuffer(self.tile_args, 0, std.mem.sliceAsBytes(&[3]u32{ 0, 1, 1 }));
        if (p.fresh != 0) run(frame, r, self.clear, side * side / 256);
        run(frame, r, self.wake, tiles * tiles / 64);
        run(frame, r, self.list, tiles * tiles / 64);
        self.each(frame, r, if (traded) |t| t.press else self.press);
        for (0..slides) |_| {
            self.each(frame, r, self.send);
            self.each(frame, r, self.take);
        }
        self.each(frame, r, self.shape_pass);
        p.fresh = 0;
    }

    /// With its id, or shaded: `weather` then.
    pub fn draw(self: *const Pack, pass: *gpu.RenderPass, weather: ?bool) void {
        pass.setPipeline(if (weather) |w| self.shade[@intFromBool(w)] else self.id);
        pass.setBindGroup(if (weather != null) self.shade_group else self.id_group);
        pass.setIndexBuffer(self.indices);
        pass.drawIndexedIndirect(self.args, 0);
    }

    fn select(self: *Pack, allocator: std.mem.Allocator, view: lod.View, cell: f32) !void {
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

    fn descend(self: *Pack, allocator: std.mem.Allocator, view: lod.View, cell: f32, x: f32, z: f32, level: u5) !void {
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

    /// Of the undisturbed surface, near enough.
    fn height(self: *const Pack, x: f32, z: f32) f32 {
        var at: [2]usize = undefined;
        for (&at, [_]f32{ x, z }, self.desc.corner, self.desc.size) |*i, p, first, n| i.* = @intFromFloat(std.math.clamp(@round((p - first) / self.desc.spacing), 0, @as(f32, @floatFromInt(n - 1))));
        return self.desc.heights[at[1] * self.desc.size[0] + at[0]];
    }

    fn each(self: *const Pack, frame: *gpu.Frame, r: *render.Renderer, what: Pass) void {
        var pass = frame.beginComputePass();
        r.label("pack");
        pass.setPipeline(what.pipeline);
        pass.setBindGroup(what.group);
        pass.dispatchIndirect(self.tile_args, 0);
        pass.end();
    }
};

fn run(frame: *gpu.Frame, r: *render.Renderer, what: Pack.Pass, count: u32) void {
    var pass = frame.beginComputePass();
    r.label("pack");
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
    try shared.expectMirrored("pack.slang", .{ .{ "PACK_SIDE", side }, .{ "PACK_TILE", tile }, .{ "PACK_MOVING", moving } });
}
