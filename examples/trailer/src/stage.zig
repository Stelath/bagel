//! What a shot is set up with: shapes in plain colours, people and machines made of them, and a camera on keys.
//! Metres; a shot's first camera stands near the origin and looks along -z, x to its right.
const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const Shot = @import("shots.zig").Shot;
pub const place = @import("place.zig");
const camera = @import("camera.zig");

pub const V = math.Vec3;
pub const shots = @import("shots.zig").all.len;
pub const Colour = [3]f32;
const rad = std.math.rad_per_deg;

/// Every kind of grain the film throws, for `App.drawGrains`, which takes them all at once. The snow's come first: its shots count from 0.
pub const grains = @import("snow.zig").grains ++ @import("sea.zig").spray ++ @import("craft.zig").flecks ++ @import("land.zig").flakes;
/// The number `own`, a list that stands in `grains`, begins at there.
pub fn firstOf(comptime own: []const bagel.GrainKind) u32 {
    const at = comptime for (0..grains.len - own.len + 1) |i| {
        if (std.meta.eql(grains[i..][0..own.len].*, own[0..own.len].*)) break i;
    } else @compileError("not among the film's grains");
    return at;
}

pub fn splat(x: f32) V {
    return @splat(x);
}

/// Smooth noise about 0, of about one bump a unit and within 1 of it.
pub fn noise(x: f32, z: f32) f32 {
    const fx = @floor(x);
    const fz = @floor(z);
    const u = x - fx;
    const w = z - fz;
    const su = u * u * (3 - 2 * u);
    const sw = w * w * (3 - 2 * w);
    const i: i32 = @intFromFloat(fx);
    const k: i32 = @intFromFloat(fz);
    return std.math.lerp(std.math.lerp(hash(i, k), hash(i + 1, k), su), std.math.lerp(hash(i, k + 1), hash(i + 1, k + 1), su), sw);
}

/// -1 to 1, the same for the same cell.
pub fn hash(i: i32, k: i32) f32 {
    var h: u32 = @as(u32, @bitCast(i)) *% 0x9E3779B1 ^ @as(u32, @bitCast(k)) *% 0x85EBCA77;
    h = (h ^ (h >> 15)) *% 0x2C1B3C6D;
    h = (h ^ (h >> 12)) *% 0x297A2D39;
    return @as(f32, @floatFromInt((h ^ (h >> 15)) & 0xffffff)) / 0x7fffff - 1;
}

/// Six octaves of `noise`, or their ridges.
pub fn hills(x: f32, z: f32) f32 {
    var sum: f32 = 0;
    var size: f32 = 1;
    for (0..6) |i| {
        sum += size * noise(x / size + 17 * @as(f32, @floatFromInt(i)), z / size);
        size *= 0.47;
    }
    return sum;
}
pub fn ridges(x: f32, z: f32) f32 {
    var sum: f32 = 0;
    var size: f32 = 1;
    for (0..7) |i| {
        const r = 1 - @abs(noise(x / size + 31 * @as(f32, @floatFromInt(i)), z / size));
        sum += size * r * r;
        size *= 0.48;
    }
    return sum;
}

pub fn smooth(a: f32, b: f32, x: f32) f32 {
    const t = std.math.clamp((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

/// Triangles that share a colour, added to until `Stage.add` takes them.
pub const Shape = struct {
    a: std.mem.Allocator,
    vertices: std.ArrayList(bagel.Vertex) = .empty,
    indices: std.ArrayList(u32) = .empty,

    /// An `n` by `m` sheet of points of `at(u, v)`, both 0 to 1, seen from the side of du x dv.
    pub fn sheet(s: *Shape, n: u32, m: u32, context: anytype, comptime at: fn (@TypeOf(context), f32, f32) V) !void {
        const first: u32 = @intCast(s.vertices.items.len);
        for (0..m + 1) |k| for (0..n + 1) |i| {
            const u = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
            const v = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(m));
            const h = 0.2 / @as(f32, @floatFromInt(@max(n, m)));
            const across = math.cross(at(context, u + h, v) - at(context, u - h, v), at(context, u, v + h) - at(context, u, v - h));
            const size = math.length(across);
            try s.vertices.append(s.a, .{ .position = at(context, u, v), .normal = if (size > 1e-12) across / splat(size) else .{ 0, 1, 0 } });
        };
        for (0..m) |k| for (0..n) |i| {
            const p: u32 = first + @as(u32, @intCast(k)) * (n + 1) + @as(u32, @intCast(i));
            try s.indices.appendSlice(s.a, &.{ p, p + 1, p + n + 2, p, p + n + 2, p + n + 1 });
        };
    }

    /// Ground of heights `height(x, z)` over a square `size` across about (x, z), its cells finer towards the middle.
    pub fn ground(s: *Shape, x: f32, z: f32, size: f32, n: u32, comptime height: fn (f32, f32) f32) !void {
        try s.sheet(n, n, [3]f32{ x, z, size / 2 }, struct {
            fn at(c: [3]f32, u: f32, v: f32) V {
                const a = 2 * u - 1;
                const b = 1 - 2 * v;
                const px = c[0] + c[2] * a * (0.1 + 0.9 * a * a);
                const pz = c[1] + c[2] * b * (0.1 + 0.9 * b * b);
                return .{ px, height(px, pz), pz };
            }
        }.at);
    }

    pub fn ball(s: *Shape, centre: V, radii: V) !void {
        try s.sheet(20, 12, [2]V{ centre, radii }, struct {
            fn at(c: [2]V, u: f32, v: f32) V {
                const a = -std.math.tau * u;
                const b = std.math.pi * std.math.clamp(v, 0, 1);
                return c[0] + c[1] * V{ @sin(b) * @cos(a), -@cos(b), @sin(b) * @sin(a) };
            }
        }.at);
    }

    /// Through `points`, as thick at each as `radii` says (the last goes on).
    pub fn tube(s: *Shape, points: []const V, radii: []const f32) !void {
        for (points[0 .. points.len - 1], points[1..], 0..) |a, b, i| {
            const ra = radii[@min(i, radii.len - 1)];
            const rb = radii[@min(i + 1, radii.len - 1)];
            const way = math.normalize(b - a);
            const side = math.normalize(math.cross(way, if (@abs(way[1]) < 0.9) V{ 0, 1, 0 } else V{ 1, 0, 0 }));
            const c = .{ a, b, side, math.cross(side, way), ra, rb };
            try s.sheet(10, 6, c, struct {
                fn at(e: @TypeOf(c), u: f32, v: f32) V {
                    // Rounded off at both ends.
                    const w = std.math.clamp(v, 0, 1) * 3;
                    const t = std.math.clamp(w - 1, 0, 1);
                    const out: f32 = if (w < 1) 1 - w else if (w > 2) w - 2 else 0;
                    const r = std.math.lerp(e[4], e[5], t);
                    const angle = std.math.tau * u;
                    const axis = math.normalize(e[1] - e[0]);
                    const end = axis * splat(r * @sin(out * std.math.pi / 2) * (if (w < 1) @as(f32, -1) else 1));
                    return e[0] + (e[1] - e[0]) * splat(t) + end + (e[2] * splat(@cos(angle)) + e[3] * splat(@sin(angle))) * splat(r * @cos(out * std.math.pi / 2));
                }
            }.at);
        }
    }

    pub fn ring(s: *Shape, centre: V, axis: V, radius: f32, thick: f32) !void {
        const side = math.normalize(math.cross(axis, if (@abs(axis[1]) < 0.9) V{ 0, 1, 0 } else V{ 1, 0, 0 }));
        const c = .{ centre, side, math.cross(math.normalize(axis), side), radius, thick, math.normalize(axis) };
        try s.sheet(40, 8, c, struct {
            fn at(e: @TypeOf(c), u: f32, v: f32) V {
                const out = e[1] * splat(@cos(std.math.tau * u)) + e[2] * splat(@sin(std.math.tau * u));
                const b = std.math.tau * v;
                return e[0] + out * splat(e[3] + e[4] * @cos(b)) + e[5] * splat(e[4] * @sin(b));
            }
        }.at);
    }

    /// A box turned as `turn` says about its centre.
    pub fn box(s: *Shape, centre: V, size: V, turn: math.Quat) !void {
        const first: u32 = @intCast(s.vertices.items.len);
        for (bagel.shapes.box.vertices) |v| try s.vertices.append(s.a, .{
            .position = centre + math.rotate(turn, @as(V, v.position) * size),
            .normal = math.rotate(turn, @as(V, v.normal)),
        });
        for (bagel.shapes.box.indices) |i| try s.indices.append(s.a, first + i);
    }

    /// Everything in `other` as `by` places it.
    pub fn copy(s: *Shape, other: Shape, by: bagel.Instance) !void {
        const first: u32 = @intCast(s.vertices.items.len);
        for (other.vertices.items) |v| try s.vertices.append(s.a, .{
            .position = @as(V, by.position) + math.rotate(by.rotation, @as(V, v.position)) * splat(by.scale),
            .normal = math.rotate(by.rotation, @as(V, v.normal)),
        });
        for (other.indices.items) |i| try s.indices.append(s.a, first + i);
    }
};

pub const no_turn: math.Quat = .{ 0, 0, 0, 1 };
pub const turned = camera.turned;
pub const times = camera.times;
pub const Key = camera.Key;

/// The models there are, by name, and the number of the last shot that asked for each.
var models: std.StringHashMapUnmanaged(struct { id: ?bagel.MeshId, user: usize }) = .empty;
var people: std.StringHashMapUnmanaged(?bagel.Person) = .empty;
/// The plain shapes of the shot, which go with it.
var plain: [2]std.ArrayList(bagel.MeshId) = @splat(.empty);

pub const Stage = struct {
    app: *bagel.App,
    a: std.mem.Allocator,
    shot: Shot,
    /// The shot's number.
    number: usize,
    /// How the reel's own camera turned since the shot's first frame, frame by frame, if known.
    turns: []const [4]f32 = &.{},
    keys: []const Key = &.{.{}},
    /// How the wearer's body leans.
    lean: math.Quat = no_turn,
    parts: std.ArrayList(Part) = .empty,
    environment: bagel.Environment = .{},
    sea: ?bagel.WorldSea = null,
    strands: []const bagel.Strand = &.{},
    sheets: []const bagel.Sheet = &.{},
    lamps: []bagel.Lamp = &.{},
    /// Whether the light that comes off things lights others.
    /// It has loose snow of its own.
    snows: bool = false,
    bounce: bool = true,
    /// Moves what moves, by frames into the shot.
    move: ?*const fn (*Stage, f32) anyerror!void = null,
    /// Slots for `move`, and the first of its sparks.
    movers: [40]usize = undefined,
    sparks: usize = 0,

    /// What it goes with, if it does not stand: the camera, or the wearer's body, which turns with the camera but stays upright.
    pub const With = enum { ground, camera, body };
    pub const Part = struct { id: bagel.InstanceId, at: bagel.Instance, with: With = .ground, from: bagel.Instance = place.still };

    pub fn shape(s: *Stage) Shape {
        return .{ .a = s.a };
    }

    /// Shows `what` in `colour`, linear, and returns its number for `put`.
    pub fn add(s: *Stage, colour: Colour, what: Shape) !usize {
        return s.addAt(try s.solid(colour, what), place.still);
    }

    pub fn solid(s: *Stage, colour: Colour, what: Shape) !bagel.MeshId {
        const id = try s.app.addMesh(.{ .vertices = what.vertices.items, .indices = what.indices.items, .color = colour });
        try plain[1].append(std.heap.page_allocator, id);
        return id;
    }

    pub fn addAt(s: *Stage, mesh: bagel.MeshId, at: bagel.Instance) !usize {
        try s.parts.append(s.a, .{ .id = try s.app.addInstance(mesh, at), .at = at });
        return s.parts.items.len - 1;
    }

    /// A model of the assets, given once to the engine however many shots in a row have it; null without it.
    pub fn model(s: *Stage, name: []const u8) !?bagel.MeshId {
        return s.load(name, null);
    }

    /// The same for something small that lies or grows about by the thousand, left out where it is under `minimum_px` tall.
    pub fn detail(s: *Stage, name: []const u8, minimum_px: f32) !?bagel.MeshId {
        return s.load(name, minimum_px);
    }

    fn load(s: *Stage, name: []const u8, minimum_px: ?f32) !?bagel.MeshId {
        const known = try models.getOrPut(std.heap.page_allocator, name);
        if (!known.found_existing) known.value_ptr.id = (if (minimum_px) |px| s.app.addDetailMesh(name, .{ .minimum_px = px }) else s.app.addBakedMesh(name)) catch |e| if (e == error.FileNotFound) null else return e;
        known.value_ptr.user = s.number;
        return known.value_ptr.id;
    }

    /// Somebody whom the build's `makePerson` made and `App.stand` moves, by no more than `far` metres. Null without him.
    /// shortcut: he stays once a shot has asked for him, as nothing yet lets go of what bends a mesh; when more than one shot has such.
    pub fn person(s: *Stage, name: []const u8, far: f32) !?bagel.Person {
        const known = try people.getOrPut(std.heap.page_allocator, name);
        if (!known.found_existing) known.value_ptr.* = s.app.addPerson(name, far) catch |e| if (e == error.FileNotFound) null else return e;
        return known.value_ptr.*;
    }

    /// The same, put at `at` or worn there on the body or held before the camera. False without it.
    pub fn use(s: *Stage, name: []const u8, with: With, at: bagel.Instance) !bool {
        const part = try s.addAt(try s.model(name) orelse return false, at);
        s.parts.items[part].with = with;
        s.parts.items[part].from = at;
        return true;
    }

    /// What grows there: `rows` holds a place, a size, a turn (x, y, z, w) and a kind for each, as the scripts of assets/ write them, and each kind has two of its sort to take in turn. None of them if one is missing.
    pub fn plant(s: *Stage, kinds: []const [2][]const u8, rows: []align(4) const u8) !void {
        for (kinds) |two| for (two) |name| if (try s.model(name) == null) return;
        for (std.mem.bytesAsSlice([9]f32, rows), 0..) |p, i| _ = try s.use(kinds[@intFromFloat(p[8])][i % 2], .ground, .{ .position = p[0..3].*, .scale = p[3], .rotation = p[4..8].* });
    }

    /// One of the plants or stones that a script of assets/ wrote as six numbers: which of `kinds`, place, size, degrees it is turned. A kind is a model and how much larger or smaller than that it is.
    pub fn stand(s: *Stage, kinds: []const struct { []const u8, f32 }, row: *const [6]f32) !void {
        const kind = kinds[@intFromFloat(row[0])];
        _ = try s.use(kind[0], .ground, .{ .position = row[1..4].*, .scale = row[4] * kind[1], .rotation = turned(row[5], 0, 0) });
    }

    /// Something that shines by itself: a box `size` metres a side, or a rod that long along x.
    pub const Glow = struct { at: V, size: f32, turn: math.Quat = no_turn };
    pub const Form = enum { box, rod };

    /// All of `glows` in one of four lights, `light` in nits.
    pub fn glow(s: *Stage, form: Form, comptime which: u2, light: V, glows: []const Glow) !void {
        const first = try s.glowing(form, which, light, glows.len);
        for (glows, first..) |g, part| try s.put(part, .{ .position = g.at, .scale = g.size, .rotation = g.turn });
    }

    /// `count` of them to be put somewhere, by the number of the first.
    pub fn glowing(s: *Stage, form: Form, comptime which: u2, light: V, count: usize) !usize {
        const names = [_][2][]const u8{ .{ "glow_box_0", "glow_rod_0" }, .{ "glow_box_1", "glow_rod_1" }, .{ "glow_box_2", "glow_rod_2" }, .{ "glow_box_3", "glow_rod_3" } };
        const mesh = (try s.model(names[which][@backingInt(form)])).?;
        try s.app.setFinish(mesh, 0, .{ .glow = light });
        for (0..count) |_| _ = try s.addAt(mesh, place.still);
        return s.parts.items.len - count;
    }

    /// A rod `long` at `at` that lies along `way`.
    pub fn along(_: *const Stage, at: V, way: V, long: f32) bagel.Instance {
        const x = math.normalize(way);
        const y = math.normalize(math.cross(x, if (@abs(x[1]) < 0.9) V{ 0, 1, 0 } else V{ 0, 0, 1 }));
        return place.frame(at, x, y, math.cross(x, y), long);
    }

    /// The same, riding with the camera: x right, y up and -z ahead of it.
    pub fn hold(s: *Stage, colour: Colour, what: Shape) !void {
        s.parts.items[try s.add(colour, what)].with = .camera;
    }

    pub fn put(s: *Stage, part: usize, at: bagel.Instance) !void {
        s.parts.items[part].at = at;
        try s.app.updateInstance(s.parts.items[part].id, at);
    }

    pub fn eye(s: *const Stage, t: f32) camera.Eye {
        return camera.eye(s.keys, s.turns, t);
    }

    /// The turn that faces the way `e` does, level.
    pub fn upright(_: *const Stage, e: camera.Eye) math.Quat {
        // The way ahead is between where he looks and the top of the picture, even as he looks straight down.
        const ahead = math.rotate(e.turn, V{ 0, 1, -1 });
        return turned(std.math.atan2(ahead[0], -ahead[2]) / rad, 0, 0);
    }

    /// The place `far` metres off that the picture shows `t` frames in, `x` of its width from the left and `y` of its height from the top.
    pub fn seen(s: *const Stage, t: f32, x: f32, y: f32, far: f32) V {
        const e = s.eye(t);
        return e.at + math.rotate(e.turn, camera.towards(s.shot.fov, s.shot.bend, s.shot.wide, x, y)) * splat(far);
    }

    /// The sun `to_right` degrees from straight ahead of the shot's -z and `up` degrees high, under `weather`.
    pub fn sun(s: *Stage, to_right: f32, up: f32, weather: bagel.Weather) void {
        const e = &s.environment;
        const at = camera.sunAt(to_right, up);
        // At an equinox every place in the sky is some latitude's and hour's.
        e.day_of_year = 81.25;
        e.latitude = at.latitude;
        e.time_of_day = at.hour;
        e.weather = weather;
        e.exposure = e.meteredExposure();
    }

    pub fn show(s: *Stage, t: f32) !void {
        if (s.move) |f| try f(s, t);
        const e = s.eye(t);
        const body = times(s.upright(e), s.lean);
        for (s.parts.items, 0..) |p, i| if (p.with != .ground) {
            const by = if (p.with == .camera) e.turn else body;
            try s.put(i, .{ .position = e.at + math.rotate(by, p.from.position), .scale = p.from.scale, .rotation = times(by, p.from.rotation) });
        };
        s.look(e);
    }

    pub fn look(s: *Stage, e: camera.Eye) void {
        const c = &s.app.camera;
        c.position = e.at;
        c.target = e.at + math.rotate(e.turn, V{ 0, 0, -1 });
        c.up = math.rotate(e.turn, V{ 0, 1, 0 });
        c.fov_y = s.shot.fov * rad;
    }

    /// Takes it all off.
    pub fn strike(s: *Stage) !void {
        for (s.parts.items) |p| try s.app.removeInstance(p.id);
    }

    /// Lets go of what only the shots before it had.
    pub fn clear(s: *Stage) !void {
        if (s.app.renderer.plume != null) try s.app.drawPlume(null);
        for (plain[0].items) |mesh| try s.app.removeMesh(mesh);
        plain[0].clearRetainingCapacity();
        std.mem.swap(std.ArrayList(bagel.MeshId), &plain[0], &plain[1]);
        var all = models.iterator();
        while (all.next()) |m| if (m.value_ptr.user != s.number) {
            if (m.value_ptr.id) |id| try s.app.removeMesh(id);
            models.removeByPtr(m.key_ptr);
            all = models.iterator();
        };
    }
};
