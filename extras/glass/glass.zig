const std = @import("std");
const bagel = @import("bagel");
const math = @import("math");
const gpu = bagel.gpu;
const Instance = bagel.Instance;
const Vertex = bagel.Vertex;

pub const Glass = struct {
    colour: [3]f32 = .{ 0.93, 0.96, 0.94 },
    roughness: f32 = 0,
    thickness: f32 = 0.004,
    refraction: f32 = 1.5,
    round: bool = false,
    /// How much of the sky a mirrored ray meets where the picture doesn't show what is there. Lower it inside a room.
    open: f32 = 1,
    wear: Wear = .{},
    film: ?Film = null,
};

/// What use leaves on a pane: scratches that flash round the sun, and a veil of finer ones.
pub const Wear = struct {
    scratches: f32 = 0,
    veil: f32 = 0,
    /// The share of the scratches that run along `way`, which is in the mesh's own space.
    wiped: f32 = 0,
    way: [3]f32 = .{ 1, 0, 0 },
    /// The share of the sun, by colour, that an `Atmosphere.eclipse` leaves for the wear to catch.
    uncovered: [3]f32 = @splat(0),
};

/// A square sRGB picture on the pane: the colour is light it gives off, such as the mirror image of what the picture doesn't show, and alpha is dirt. `map` is where in it each vertex of the mesh lies.
pub const Film = struct {
    texels: []const u8,
    map: []const [2]f32,
    light: f32 = 0,
};

pub const Id = u32;

const Corner = extern struct { position: [3]f32, normal: [3]f32, map: [3]f32 };

const Uniform = extern struct {
    place: [4]f32,
    rotation: [4]f32,
    colour: [4]f32,
    body: [4]f32,
    wear: [4]f32,
    wipe: [4]f32,
    open: [4]f32,
};

const max_groups = 6;
const own_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture, .texture };

const Piece = struct {
    vertices: gpu.Buffer,
    indices: gpu.Buffer,
    args: gpu.Buffer,
    uniform: gpu.Buffer,
    film: gpu.Texture,
    glass: Glass,
    box: Box,
    placed: Box,
};

const Box = struct {
    middle: math.Vec3,
    half: [3]math.Vec3,

    fn of(vertices: []const Vertex) Box {
        var lo: math.Vec3 = @splat(std.math.inf(f32));
        var hi: math.Vec3 = @splat(-std.math.inf(f32));
        for (vertices) |v| {
            lo = @min(lo, @as(math.Vec3, v.position));
            hi = @max(hi, @as(math.Vec3, v.position));
        }
        const h = (hi - lo) * @as(math.Vec3, @splat(0.5));
        return .{ .middle = lo + h, .half = .{ .{ h[0], 0, 0 }, .{ 0, h[1], 0 }, .{ 0, 0, h[2] } } };
    }

    fn at(b: Box, i: Instance) Box {
        const scale: math.Vec3 = @splat(i.scale);
        var to: Box = .{ .middle = @as(math.Vec3, i.position) + math.rotate(i.rotation, b.middle) * scale, .half = undefined };
        for (&to.half, b.half) |*h, from| h.* = math.rotate(i.rotation, from) * scale;
        return to;
    }

    fn radius(b: Box) f32 {
        return @sqrt(math.dot(b.half[0], b.half[0]) + math.dot(b.half[1], b.half[1]) + math.dot(b.half[2], b.half[2]));
    }

    fn before(a: Box, b: Box, eye: math.Vec3) ?bool {
        for ([_][2]Box{ .{ a, b }, .{ b, a } }, [_]bool{ true, false }) |two, first| for (two[0].half) |side| for ([_]f32{ 1, -1 }) |way| {
            const out = side * @as(math.Vec3, @splat(way));
            const face = math.dot(out, out);
            var near = math.dot(two[1].middle - two[0].middle, out) - face;
            for (two[1].half) |h| near -= @abs(math.dot(h, out));
            if (face == 0 or near < -1e-3 * face) continue;
            return if (math.dot(eye - two[0].middle, out) > face) !first else first;
        };
        return null;
    }
};

const Seen = struct {
    piece: u32,
    at: [2]f32,
    radius: f32,
    distance: f32,

    fn covers(a: Seen, b: Seen) bool {
        return std.math.hypot(a.at[0] - b.at[0], a.at[1] - b.at[1]) < a.radius + b.radius;
    }
    fn farther(_: void, a: Seen, b: Seen) bool {
        return a.distance > b.distance;
    }
};

pub const Layer = struct {
    pieces: std.ArrayList(Piece) = .empty,
    seen: std.ArrayList(Seen) = .empty,
    pipelines: ?struct { copy: gpu.RenderPipeline, glass: [2]gpu.RenderPipeline } = null,
    pictures: ?struct { colour: [2]gpu.Texture, depth: gpu.Texture } = null,
    under: std.ArrayList(Under) = .empty,
    renewed: u32 = 0,
    on: bool = true,

    pub const see_through = true;

    const Under = struct { colour: gpu.Texture, depth: gpu.Texture, copies: [3]gpu.BindGroup, pieces: [][3]gpu.BindGroup };

    pub fn deinit(self: *Layer, d: *gpu.Device, allocator: std.mem.Allocator) void {
        self.forget(d, allocator);
        self.under.deinit(allocator);
        self.pieces.deinit(allocator);
        self.seen.deinit(allocator);
    }

    pub fn add(self: *Layer, app: *bagel.App, m: bagel.Mesh, glass: Glass, instances: []const Instance) !Id {
        try m.validate();
        const d = app.renderer.device;
        const allocator = app.allocator;
        if (glass.film) |f| if (f.map.len != m.vertices.len) return error.FilmMap;
        const corners = try allocator.alloc(Corner, m.vertices.len);
        defer allocator.free(corners);
        for (corners, m.vertices, 0..) |*c, v, i| c.* = .{ .position = v.position, .normal = v.normal, .map = if (glass.film) |f| f.map[i] ++ .{0} else @splat(0) };
        const vertices = try upload(d, std.mem.sliceAsBytes(corners), .{ .vertex = true, .copy_dst = true });
        const indices = try upload(d, std.mem.sliceAsBytes(m.indices), .{ .index = true, .copy_dst = true });
        const args = try upload(d, std.mem.asBytes(&bagel.DrawArgs{ .index_count = @intCast(m.indices.len), .instance_count = 1 }), .{ .indirect = true, .copy_dst = true });
        const texels: []const u8 = if (glass.film) |f| f.texels else &@as([4]u8, @splat(0));
        const side = std.math.sqrt(texels.len / 4);
        if (side == 0 or texels.len != 4 * @as(usize, side) * side) return error.FilmSize;
        const film = try bagel.mipTexture(d, allocator, texels, side, .rgba8_unorm_srgb, false);
        try self.pieces.ensureUnusedCapacity(allocator, instances.len);
        try self.seen.ensureTotalCapacity(allocator, self.pieces.items.len + instances.len);
        self.forget(d, allocator);
        const first: Id = @intCast(self.pieces.items.len);
        for (instances, first..) |i, id| {
            const uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
            self.pieces.appendAssumeCapacity(.{ .vertices = vertices, .indices = indices, .args = args, .uniform = uniform, .film = film, .glass = glass, .box = .of(m.vertices), .placed = undefined });
            self.place(d, @intCast(id), i);
        }
        return first;
    }

    pub fn addBaked(self: *Layer, app: *bagel.App, mesh_name: []const u8, glass: Glass, instances: []const Instance) !Id {
        const m = try app.readMesh(app.allocator, mesh_name);
        defer app.allocator.free(m.vertices);
        defer app.allocator.free(m.indices);
        return self.add(app, m, glass, instances);
    }

    pub fn move(self: *Layer, app: *bagel.App, id: Id, to: Instance) error{InvalidGlass}!void {
        if (id >= self.pieces.items.len) return error.InvalidGlass;
        self.place(app.renderer.device, id, to);
    }

    pub fn seeThrough(self: *Layer, s: *const bagel.Stage, light: bagel.Lighting, scene: *bagel.Scene) !void {
        if (self.pieces.items.len == 0) return;
        if (self.renewed != s.renewed) self.forget(s.device, s.allocator);
        const under = try self.below(s, light, scene.*);
        const ray = s.view.ray;
        if (!self.prepare(s.view.lod, math.normalize(ray[0]), math.normalize(ray[1]), ray[2])) return;
        for (0..self.passes()) |_| s.passes.label("glass");
        scene.colour = self.pictures.?.colour[self.draw(s.frame, under, s.weather)];
    }

    fn place(self: *Layer, d: *gpu.Device, id: Id, to: Instance) void {
        const p = &self.pieces.items[id];
        const glass = p.glass;
        d.writeBuffer(p.uniform, 0, std.mem.asBytes(&Uniform{
            .place = to.position ++ .{to.scale},
            .rotation = to.rotation,
            .colour = glass.colour ++ .{glass.roughness},
            .body = .{ glass.thickness * to.scale, glass.refraction, @floatFromInt(@intFromBool(glass.round)), 0 },
            .wear = .{ glass.wear.scratches, glass.wear.wiped, glass.wear.veil, if (glass.film) |f| f.light / bagel.light_unit else 0 },
            .wipe = @as([3]f32, math.normalize(glass.wear.way)) ++ .{0},
            .open = .{glass.open} ++ glass.wear.uncovered,
        }));
        p.placed = p.box.at(to);
    }

    fn forget(self: *Layer, d: *gpu.Device, allocator: std.mem.Allocator) void {
        for (self.under.items) |u| allocator.free(u.pieces);
        self.under.clearRetainingCapacity();
        if (self.pictures) |p| for ([_]gpu.Texture{ p.colour[0], p.colour[1], p.depth }) |texture| d.destroyTexture(texture);
        self.pictures = null;
    }

    fn below(self: *Layer, s: *const bagel.Stage, light: bagel.Lighting, scene: bagel.Scene) !Under {
        for (self.under.items) |u| if (std.meta.eql(u.colour, scene.colour) and std.meta.eql(u.depth, scene.depth)) return u;
        const d = s.device;
        if (self.pipelines == null) self.pipelines = .{ .copy = try copyPipeline(d), .glass = .{ try glassPipeline(d, @embedFile("shaders/glass")), try glassPipeline(d, @embedFile("shaders/glass_weather")) } };
        if (self.pictures == null) {
            self.pictures = .{ .colour = .{ try picture(s, .rgba16_float), try picture(s, .rgba16_float) }, .depth = try picture(s, .depth32_float) };
            self.renewed = s.renewed;
        }
        const pipelines = self.pipelines.?;
        const made = self.pictures.?.colour;
        try self.under.ensureUnusedCapacity(s.allocator, 1);
        var u: Under = .{ .colour = scene.colour, .depth = scene.depth, .copies = undefined, .pieces = try s.allocator.alloc([3]gpu.BindGroup, self.pieces.items.len) };
        errdefer s.allocator.free(u.pieces);
        for ([_]gpu.Texture{ scene.colour, made[0], made[1] }, 0..) |source, k| {
            u.copies[k] = try d.createBindGroup(pipelines.copy, &.{.{ .texture = source }});
            for (self.pieces.items, u.pieces) |p, *groups| groups[k] = try d.createBindGroup(pipelines.glass[0], &([_]gpu.Resource{
                .{ .buffer = s.uniform }, .{ .buffer = p.uniform }, .{ .texture = source }, .{ .texture = scene.depth }, .{ .texture = p.film },
            } ++ light.resources()));
        }
        self.under.appendAssumeCapacity(u);
        return u;
    }

    fn prepare(self: *Layer, v: bagel.LodView, right: math.Vec3, up: math.Vec3, forward: math.Vec3) bool {
        self.seen.clearRetainingCapacity();
        if (!self.on) return false;
        pieces: for (self.pieces.items, 0..) |p, i| {
            const radius = p.placed.radius();
            if (radius == 0) continue;
            for (v.planes) |plane| if (math.dot(math.xyz(plane), p.placed.middle) + plane[3] < -radius) continue :pieces;
            const to = p.placed.middle - v.eye;
            const ahead = math.dot(to, forward);
            const px = v.proj_px / @max(ahead, v.near);
            self.seen.appendAssumeCapacity(.{
                .piece = @intCast(i),
                .at = .{ math.dot(to, right) * px, math.dot(to, up) * px },
                .radius = if (ahead < 2 * radius) std.math.inf(f32) else 1.2 * radius * px,
                .distance = math.length(to),
            });
        }
        std.mem.sort(Seen, self.seen.items, {}, Seen.farther);
        const all = self.seen.items;
        for (0..all.len) |done| {
            const next = for (all[done..], done..) |a, i| {
                for (all[done..]) |b| {
                    if (a.piece != b.piece and a.covers(b) and self.pieces.items[a.piece].placed.before(self.pieces.items[b.piece].placed, v.eye) orelse false) break;
                } else break i;
            } else done;
            const first = all[next];
            std.mem.copyBackwards(Seen, all[done + 1 .. next + 1], all[done..next]);
            all[done] = first;
        }
        return all.len > 0;
    }

    fn draw(self: *const Layer, frame: *gpu.Frame, under: Under, weather: bool) usize {
        const pipelines = self.pipelines.?;
        const pictures = self.pictures.?;
        var rest = self.seen.items;
        var source: usize = 0;
        var group: usize = 1;
        while (rest.len > 0) : (group += 1) {
            const n = if (group == max_groups) rest.len else apart(rest);
            const to: usize = if (source == 1) 1 else 0;
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = pictures.colour[to] }, .depth = .{ .texture = pictures.depth } });
            pass.setPipeline(pipelines.copy);
            pass.setBindGroup(under.copies[source]);
            pass.draw(3, 1);
            pass.setPipeline(pipelines.glass[@intFromBool(weather)]);
            for (rest[0..n]) |s| {
                const p = self.pieces.items[s.piece];
                pass.setBindGroup(under.pieces[s.piece][source]);
                pass.setVertexBuffer(p.vertices);
                pass.setIndexBuffer(p.indices);
                pass.drawIndexedIndirect(p.args, 0);
            }
            pass.end();
            rest = rest[n..];
            source = to + 1;
        }
        return source - 1;
    }

    fn passes(self: *const Layer) usize {
        var rest = self.seen.items;
        var count: usize = 0;
        while (rest.len > 0) {
            count += 1;
            rest = if (count == max_groups) rest[rest.len..] else rest[apart(rest)..];
        }
        return count;
    }
};

fn apart(seen: []const Seen) usize {
    for (seen[1..], 1..) |s, i| for (seen[0..i]) |before| if (s.covers(before)) return i;
    return seen.len;
}

fn copyPipeline(d: *gpu.Device) !gpu.RenderPipeline {
    return d.createRenderPipeline(.{
        .module = try d.createShaderModule(bagel.copy_shader),
        .vertex_entry = "vs_main",
        .fragment_entry = "fs_main",
        .color_format = .rgba16_float,
        .depth = .{ .compare = .always, .write = false },
        .cull_mode = .none,
        .bindings = &.{.texture},
    });
}

fn glassPipeline(d: *gpu.Device, code: []const u8) !gpu.RenderPipeline {
    return d.createRenderPipeline(.{
        .module = try d.createShaderModule(code),
        .vertex_entry = "vs_main",
        .fragment_entry = "fs_main",
        .vertex = .{ .stride = @sizeOf(Corner), .attributes = &.{
            .{ .format = .float32x3, .offset = @offsetOf(Corner, "position"), .location = 0 },
            .{ .format = .float32x3, .offset = @offsetOf(Corner, "normal"), .location = 1 },
            .{ .format = .float32x3, .offset = @offsetOf(Corner, "map"), .location = 2 },
        } },
        .color_format = .rgba16_float,
        .depth = .{ .compare = .greater, .write = true },
        .cull_mode = .back,
        .bindings = &(own_bindings ++ bagel.light_bindings),
    });
}

fn picture(s: *const bagel.Stage, format: gpu.TextureFormat) !gpu.Texture {
    const colour = format != .depth32_float;
    return s.device.createTexture(.{ .width = s.size[0], .height = s.size[1], .format = format, .usage = .{ .render_target = true, .sampled = colour, .copy_src = colour } });
}

fn upload(d: *gpu.Device, bytes: []const u8, usage: gpu.BufferUsage) !gpu.Buffer {
    const b = try d.createBuffer(.{ .size = bytes.len, .usage = usage });
    d.writeBuffer(b, 0, bytes);
    return b;
}

test "a window is behind the bottle before it, however far to the side" {
    const window: Box = .{ .middle = .{ 0, 0, 0 }, .half = .{ .{ 3, 0, 0 }, .{ 0, 2, 0 }, .{ 0, 0, 0.004 } } };
    const eye: math.Vec3 = .{ 0, 0, 2 };
    for ([_]f32{ 0, 1.5, 2.8 }) |x| {
        const bottle: Box = .{ .middle = .{ x, 0, 0.3 }, .half = .{ .{ 0.05, 0, 0.05 }, .{ 0, 0.15, 0 }, .{ -0.05, 0, 0.05 } } };
        try std.testing.expectEqual(false, window.before(bottle, eye));
        try std.testing.expectEqual(true, bottle.before(window, eye));
        try std.testing.expectEqual(true, window.before(bottle, -eye));
    }
    try std.testing.expectEqual(null, window.before(window, eye));
}

test "pieces that cover each other are drawn one after the other" {
    const seen = [_]Seen{
        .{ .piece = 0, .at = .{ 0, 0 }, .radius = 10, .distance = 9 },
        .{ .piece = 1, .at = .{ 30, 0 }, .radius = 10, .distance = 8 },
        .{ .piece = 2, .at = .{ 15, 0 }, .radius = 10, .distance = 7 },
    };
    try std.testing.expectEqual(2, apart(&seen));
    try std.testing.expectEqual(1, apart(seen[2..]));
}

test "the shader reads a piece as it is written" {
    inline for (.{ "metal", "spirv", "wgsl" }) |format| {
        const reflection = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, @embedFile("reflection/glass/" ++ format), .{});
        defer reflection.deinit();
        try bagel.expectLayout(Uniform, reflection.value, "piece");
    }
}
