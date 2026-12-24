//! Glass (shaders/glass.slang), drawn over the finished scene and its water: panes, bottles, lenses, ice. A game without
//! any makes and runs none of this. Pieces are drawn far to near in groups that do not cover each other on screen, each
//! group into a copy of the picture with the ones behind it, so a bottle shows through another. Two targets take turns.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const lod = @import("lod.zig");
const shared = @import("shared.zig");
const mesh = @import("mesh.zig");

pub const Glass = struct {
    /// The share of light that gets through, looking straight on.
    colour: [3]f32 = .{ 0.93, 0.96, 0.94 },
    /// 0 for clear; 0.5 is frosted.
    roughness: f32 = 0,
    /// Metres of it that light goes through, which move what is behind sideways: 0.004 for a window, a ball's width for a
    /// ball.
    thickness: f32 = 0.004,
    /// How much it bends light: 1.5 for glass, 1.31 for ice, 2.4 for diamond.
    refraction: f32 = 1.5,
    /// For a ball, a lens or a drop, solid and round: light turns again on its way out, so the world behind is upside down.
    round: bool = false,
};

pub const GlassId = u32;

/// shaders/glass.slang's `Piece`.
pub const Uniform = extern struct {
    place: [4]f32,
    rotation: [4]f32,
    colour: [4]f32,
    body: [4]f32,
};

/// Copies of the picture a frame makes at most; what covers more pieces than that lets fewer show through.
pub const max_groups = 6;
const own_bindings = [_]gpu.Binding{ .uniform, .uniform, .texture, .texture };

const Piece = struct {
    vertices: gpu.Buffer,
    indices: gpu.Buffer,
    args: gpu.Buffer,
    uniform: gpu.Buffer,
    glass: Glass,
    /// Its mesh's box, and that where it stands.
    box: Box,
    placed: Box,
    groups: [2][3]gpu.BindGroup = undefined,
};

/// A box turned any way: its middle, and half of each side as a vector.
pub const Box = struct {
    middle: math.Vec3,
    half: [3]math.Vec3,

    fn of(vertices: []const mesh.Vertex) Box {
        var lo: math.Vec3 = @splat(std.math.inf(f32));
        var hi: math.Vec3 = @splat(-std.math.inf(f32));
        for (vertices) |v| {
            lo = @min(lo, @as(math.Vec3, v.position));
            hi = @max(hi, @as(math.Vec3, v.position));
        }
        const h = (hi - lo) * @as(math.Vec3, @splat(0.5));
        return .{ .middle = lo + h, .half = .{ .{ h[0], 0, 0 }, .{ 0, h[1], 0 }, .{ 0, 0, h[2] } } };
    }

    fn at(b: Box, i: shared.Instance) Box {
        const scale: math.Vec3 = @splat(i.scale);
        var to: Box = .{ .middle = @as(math.Vec3, i.position) + math.rotate(i.rotation, b.middle) * scale, .half = undefined };
        for (&to.half, b.half) |*h, from| h.* = math.rotate(i.rotation, from) * scale;
        return to;
    }

    fn radius(b: Box) f32 {
        return @sqrt(math.dot(b.half[0], b.half[0]) + math.dot(b.half[1], b.half[1]) + math.dot(b.half[2], b.half[2]));
    }

    /// Whether `a` hides some of `b` from `eye`: true or false where a side of either has all of the other beyond it, by
    /// which of the two the eye is with; null where none has.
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

/// A piece's circle on screen, in pixels from the middle; its distance orders them.
pub const Seen = struct {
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
    /// Without and with weather.
    pipelines: [2]gpu.RenderPipeline,
    copy: gpu.RenderPipeline,
    on: bool = true,

    /// At the scene's size, rebuilt with the renderer's targets. `under` is the picture without glass: the scene, and the
    /// water's target over it if the world has any, each with its depth.
    pub const Target = struct {
        colour: [2]gpu.Texture,
        depth: gpu.Texture,
        copies: [2][3]gpu.BindGroup,
        tone: [2]gpu.BindGroup,
        meter: [2]gpu.BindGroup,
    };
    pub const Under = struct { colour: gpu.Texture, depth: gpu.Texture };

    pub fn init(d: *gpu.Device, comptime sky: anytype) !Layer {
        var self: Layer = .{ .pipelines = undefined, .copy = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/watercopy")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = .{ .compare = .always, .write = false },
            .cull_mode = .none,
            .bindings = &.{.texture},
        }) };
        for (&self.pipelines, [_][]const u8{ @embedFile("shaders/glass"), @embedFile("shaders/glass_weather") }) |*p, code| p.* = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(code),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .vertex = .{ .stride = @sizeOf(mesh.Vertex), .attributes = &.{
                .{ .format = .float32x3, .offset = @offsetOf(mesh.Vertex, "position"), .location = 0 },
                .{ .format = .float32x3, .offset = @offsetOf(mesh.Vertex, "normal"), .location = 1 },
            } },
            .color_format = .rgba16_float,
            .depth = .{ .compare = .greater, .write = true },
            .cull_mode = .back,
            .bindings = &(own_bindings ++ sky),
        });
        return self;
    }

    pub fn deinit(self: *Layer, allocator: std.mem.Allocator) void {
        self.pieces.deinit(allocator);
        self.seen.deinit(allocator);
    }

    pub fn add(self: *Layer, d: *gpu.Device, allocator: std.mem.Allocator, m: mesh.Mesh, glass: Glass, instances: []const shared.Instance) !GlassId {
        const vertices = try upload(d, std.mem.sliceAsBytes(m.vertices), .{ .vertex = true, .copy_dst = true });
        const indices = try upload(d, std.mem.sliceAsBytes(m.indices), .{ .index = true, .copy_dst = true });
        const args = try upload(d, std.mem.asBytes(&shared.DrawArgs{ .index_count = @intCast(m.indices.len), .instance_count = 1 }), .{ .indirect = true, .copy_dst = true });
        try self.pieces.ensureUnusedCapacity(allocator, instances.len);
        try self.seen.ensureTotalCapacity(allocator, self.pieces.items.len + instances.len);
        const first: GlassId = @intCast(self.pieces.items.len);
        for (instances, first..) |i, id| {
            const uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } });
            self.pieces.appendAssumeCapacity(.{ .vertices = vertices, .indices = indices, .args = args, .uniform = uniform, .glass = glass, .box = .of(m.vertices), .placed = undefined });
            self.move(d, @intCast(id), i);
        }
        return first;
    }

    pub fn move(self: *Layer, d: *gpu.Device, id: GlassId, to: shared.Instance) void {
        const p = &self.pieces.items[id];
        const glass = p.glass;
        d.writeBuffer(p.uniform, 0, std.mem.asBytes(&Uniform{
            .place = to.position ++ .{to.scale},
            .rotation = to.rotation,
            .colour = glass.colour ++ .{glass.roughness},
            .body = .{ glass.thickness * to.scale, glass.refraction, @floatFromInt(@intFromBool(glass.round)), 0 },
        }));
        p.placed = p.box.at(to);
    }

    /// `under[0]` without water, `under[1]` with. `readers` as `Water.Readers`.
    pub fn target(self: *Layer, d: *gpu.Device, size: [2]u32, view: gpu.Buffer, under: [2]Under, sky: anytype, readers: anytype) !Target {
        var t: Target = undefined;
        for (&t.colour) |*c| c.* = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true, .copy_src = true } });
        t.depth = try d.createTexture(.{ .width = size[0], .height = size[1], .format = .depth32_float, .usage = .{ .render_target = true } });
        for (&t.tone, &t.meter, t.colour) |*tone, *meter, c| {
            tone.* = try d.createBindGroup(readers.tone, &.{ .{ .buffer = readers.tone_uniform }, .{ .texture = c }, .{ .buffer = readers.adapted } });
            meter.* = try d.createBindGroup(readers.meter, &.{ .{ .buffer = readers.tone_uniform }, .{ .texture = c }, .{ .buffer = readers.adapted } });
        }
        for (under, 0..) |u, wet| for ([_]gpu.Texture{ u.colour, t.colour[0], t.colour[1] }, 0..) |source, k| {
            t.copies[wet][k] = try d.createBindGroup(self.copy, &.{.{ .texture = source }});
            for (self.pieces.items) |*p| p.groups[wet][k] = try d.createBindGroup(self.pipelines[0], &([_]gpu.Resource{
                .{ .buffer = view }, .{ .buffer = p.uniform }, .{ .texture = source }, .{ .texture = u.depth },
            } ++ sky));
        };
        return t;
    }

    /// Finds what `v` may see, far to near; true when there is any.
    pub fn prepare(self: *Layer, v: lod.View, right: math.Vec3, up: math.Vec3, forward: math.Vec3) bool {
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
                // Near the eye a circle says little: it covers all.
                .radius = if (ahead < 2 * radius) std.math.inf(f32) else 1.2 * radius * px,
                .distance = math.length(to),
            });
        }
        std.mem.sort(Seen, self.seen.items, {}, Seen.farther);
        // By its middle a large window can be nearer than the bottle before it: what another hides goes first.
        // shortcut: looks at every two that remain for each piece drawn; sort by region past a few hundred in view.
        const all = self.seen.items;
        for (0..all.len) |done| {
            const next = for (all[done..], done..) |a, i| {
                for (all[done..]) |b| {
                    if (a.piece != b.piece and a.covers(b) and self.pieces.items[a.piece].placed.before(self.pieces.items[b.piece].placed, v.eye) orelse false) break;
                } else break i;
            } else done; // each hides another
            const first = all[next];
            std.mem.copyBackwards(Seen, all[done + 1 .. next + 1], all[done..next]);
            all[done] = first;
        }
        return all.len > 0;
    }

    /// Draws them over the picture and returns which of `t.colour` has it.
    pub fn draw(self: *const Layer, frame: *gpu.Frame, t: Target, wet: bool, weather: bool) usize {
        var rest = self.seen.items;
        var source: usize = 0;
        var group: usize = 1;
        while (rest.len > 0) : (group += 1) {
            const n = if (group == max_groups) rest.len else apart(rest);
            const to: usize = if (source == 1) 1 else 0;
            var pass = frame.beginRenderPass(.{ .color = .{ .texture = t.colour[to] }, .depth = .{ .texture = t.depth } });
            pass.setPipeline(self.copy);
            pass.setBindGroup(t.copies[@intFromBool(wet)][source]);
            pass.draw(3, 1);
            pass.setPipeline(self.pipelines[@intFromBool(weather)]);
            for (rest[0..n]) |s| {
                const p = self.pieces.items[s.piece];
                pass.setBindGroup(p.groups[@intFromBool(wet)][source]);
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

    /// Passes the last `prepare` asks `draw` for.
    pub fn passes(self: *const Layer) usize {
        var rest = self.seen.items;
        var count: usize = 0;
        while (rest.len > 0) {
            count += 1;
            rest = if (count == max_groups) rest[rest.len..] else rest[apart(rest)..];
        }
        return count;
    }
};

/// How many from the start of `seen` cover none of each other.
pub fn apart(seen: []const Seen) usize {
    for (seen[1..], 1..) |s, i| for (seen[0..i]) |before| if (s.covers(before)) return i;
    return seen.len;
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
        // From the other side it is the other way round.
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
