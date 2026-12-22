//! Traces the falls' water (src/falls.zig) against the rock standing there, whatever it is, and the ground, and writes
//! what the game embeds as `water`: each strand's `falling.Paths`, then the veils where water runs down the rock and the
//! wet hollow it gathers in, as `Sheet`s.

const std = @import("std");
const format = @import("world_format");
const falling = format.falling;
const baked = @import("baked");
const water = @import("water");
const world = @import("world.zig");
const site = @import("site.zig");

const Vec3 = @Vector(3, f32);

/// The rock's triangles by the cells of a grid they touch, over the ground.
const Rock = struct {
    ground: format.Ground,
    triangles: std.ArrayList([3]Vec3) = .empty,
    cells: std.AutoHashMapUnmanaged([3]i32, std.ArrayList(u32)) = .empty,

    const cell = 0.5;
    /// Metres of the mesh's own simplification that water does not notice.
    const coarse = 0.03;

    fn cellOf(p: Vec3) [3]i32 {
        return @as(@Vector(3, i32), @intFromFloat(@floor(p / splat(cell))));
    }

    fn add(r: *Rock, gpa: std.mem.Allocator, mesh: baked.Mesh, i: format.Instance) !void {
        for (mesh.clusters) |c| {
            if (c.self_error * i.scale > coarse or c.parent_error * i.scale <= coarse) continue;
            for (0..c.triangleCount()) |t| {
                var corners: [3]Vec3 = undefined;
                for (&corners, 0..) |*p, k| {
                    const v: Vec3 = mesh.vertices[mesh.indices[c.index_offset + 3 * t + k]].position;
                    p.* = rotated(i.rotation, v * splat(i.scale)) + @as(Vec3, i.position);
                }
                const index: u32 = @intCast(r.triangles.items.len);
                try r.triangles.append(gpa, corners);
                const lo = cellOf(@min(corners[0], corners[1], corners[2]));
                const hi = cellOf(@max(corners[0], corners[1], corners[2]));
                var x = lo[0];
                while (x <= hi[0]) : (x += 1) {
                    var y = lo[1];
                    while (y <= hi[1]) : (y += 1) {
                        var z = lo[2];
                        while (z <= hi[2]) : (z += 1) {
                            const entry = try r.cells.getOrPutValue(gpa, .{ x, y, z }, .empty);
                            try entry.value_ptr.append(gpa, index);
                        }
                    }
                }
            }
        }
    }

    pub fn hit(r: *const Rock, from: Vec3, to: Vec3) ?falling.Hit {
        var best = r.hitRock(from, to);
        const over = from[1] - r.ground.height(from[0], from[2]);
        const under = r.ground.height(to[0], to[2]) - to[1];
        if (under > 0) {
            const share = std.math.clamp(over / (over + under), 0, 1);
            if (best == null or share < best.?.share) best = .{ .share = share, .normal = r.ground.normal(to[0], to[2]) };
        }
        return best;
    }

    /// For lines of a metre or so: it looks through every cell their box touches.
    fn hitRock(r: *const Rock, from: Vec3, to: Vec3) ?falling.Hit {
        const d = to - from;
        const lo = cellOf(@min(from, to));
        const hi = cellOf(@max(from, to));
        var best: ?falling.Hit = null;
        var x = lo[0];
        while (x <= hi[0]) : (x += 1) {
            var y = lo[1];
            while (y <= hi[1]) : (y += 1) {
                var z = lo[2];
                while (z <= hi[2]) : (z += 1) {
                    const list = r.cells.get(.{ x, y, z }) orelse continue;
                    for (list.items) |k| {
                        const t = r.triangles.items[k];
                        const share = cross3(from, d, t) orelse continue;
                        if (best != null and best.?.share <= share) continue;
                        const n = cross(t[1] - t[0], t[2] - t[0]);
                        // Water that wells up inside the lip comes out through its back.
                        if (dot(n, d) >= 0) continue;
                        best = .{ .share = share, .normal = n / splat(@max(length(n), 1e-9)) };
                    }
                }
            }
        }
        return best;
    }
};

/// The share of the way along `d` from `p` at which it meets the triangle (Moller and Trumbore 1997).
fn cross3(p: Vec3, d: Vec3, t: [3]Vec3) ?f32 {
    const a = t[1] - t[0];
    const b = t[2] - t[0];
    const q = cross(d, b);
    const det = dot(a, q);
    if (@abs(det) < 1e-12) return null;
    const s = p - t[0];
    const u = dot(s, q) / det;
    const r = cross(s, a);
    const v = dot(d, r) / det;
    const share = dot(b, r) / det;
    return if (u < 0 or v < 0 or u + v > 1 or share < 0 or share > 1) null else share;
}

const Sheet = extern struct { from: [3]f32, to: [3]f32, outward: [3]f32, width: f32, foam: f32 };

/// `files` are the baked meshes of `scene.kinds`, null for kinds water does not notice.
pub fn write(gpa: std.mem.Allocator, io: std.Io, scene: *const world.Scene, files: []const ?[]const u8, frame: site.Frame, path: []const u8) !void {
    var rock: Rock = .{ .ground = scene.ground };
    for (files, 0..) |file, kind| {
        var blob: ?[]const u8 = null;
        for (scene.placed.items) |p| if (p.kind == kind) {
            const local = frame.local(p.instance.position[0], p.instance.position[2]);
            if (@abs(local[0]) > 60 or @abs(local[1] - 50) > 60) continue;
            if (blob == null) blob = try std.Io.Dir.cwd().readFileAlloc(io, file orelse break, gpa, .unlimited);
            try rock.add(gpa, try baked.read(blob.?), p.instance);
        };
        if (blob) |b| gpa.free(b);
    }

    var out: std.ArrayList(u8) = .empty;
    var runs: std.ArrayList(Run) = .empty;
    var landed: std.ArrayList(Vec3) = .empty;
    const level = scene.ground.height(frame.x, frame.z);
    for (water.strands, 0..) |s, i| {
        const w = frame.world(s.at[0], s.at[1]);
        const ahead = frame.world(s.at[0] + s.speed[0], s.at[1] + s.speed[1]);
        var rng = std.Random.DefaultPrng.init(i + 1);
        const paths = falling.trace(.{
            .from = spring(&rock, .{ w[0], level + s.at[2], w[1] }, .{ ahead[0] - w[0], 0, ahead[1] - w[1] }, frame),
            .velocity = .{ ahead[0] - w[0], 0, ahead[1] - w[1] },
            .width = s.width,
            .spread = s.spread,
            .threads = s.threads,
        }, rng.random(), rock);
        try out.appendSlice(gpa, std.mem.asBytes(&paths));
        for (&paths) |*p| {
            try landed.append(gpa, p.place(p.life));
            try gather(gpa, &runs, p, @as(f32, @floatFromInt(s.drops)) / falling.per_strand);
        }
    }
    for (try veils(gpa, runs.items)) |v| try out.appendSlice(gpa, std.mem.asBytes(&v));
    try out.appendSlice(gpa, std.mem.asBytes(&hollow(landed.items)));
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.items });
}

/// Where the water at `at` leaves the rock: the furthest out the lip bulges within a metre or so under it, looked for from
/// the camera's side so that it stays in its column of the picture. Water with some speed runs on over what stands out
/// further down until it can fall a few metres; a trickle keeps to the face.
fn spring(rock: *const Rock, at: Vec3, velocity: Vec3, frame: site.Frame) Vec3 {
    var toward: Vec3 = .{ frame.x - at[0], 0, frame.z - at[2] };
    toward /= splat(length(toward));
    var edge: ?Vec3 = null;
    var down: f32 = 0;
    while (down < 3) : (down += 0.1) {
        if (edge != null and down > 1.2) break;
        var ahead: f32 = 4;
        while (ahead > -3) : (ahead -= 0.25) {
            const a = at + toward * splat(ahead) - Vec3{ 0, down, 0 };
            const b = a - toward * splat(0.25);
            const h = rock.hitRock(a, b) orelse continue;
            const face = a + (b - a) * splat(h.share) + toward * splat(0.05);
            if (edge == null or dot(face - edge.?, toward) > 0.03) edge = face;
            break;
        }
    }
    const from = edge orelse return at;
    if (length(velocity) < 0.25) return from;
    var out: f32 = 0;
    while (out < 1.5) : (out += 0.1) if (clear(rock, from + toward * splat(out), velocity)) return from + toward * splat(out);
    return from;
}

fn clear(rock: *const Rock, from: Vec3, velocity: Vec3) bool {
    var p = from;
    var t: f32 = 0;
    while (t < 0.9) : (t += 0.03) {
        const q = from + velocity * splat(t) - Vec3{ 0, 0.5 * falling.gravity * t * t, 0 };
        if (rock.hitRock(p, q) != null) return false;
        p = q;
    }
    return true;
}

/// One stretch of a path down the rock.
const Run = struct { from: Vec3, to: Vec3, normal: Vec3, drops: f32 };

fn gather(gpa: std.mem.Allocator, runs: *std.ArrayList(Run), p: *const falling.Path, drops: f32) !void {
    var open: ?Run = null;
    for (p.steps, 0..) |s, i| {
        if (s.start >= p.life) break;
        // What slips over the lip itself is a thread, not yet a veil.
        if (s.kind != .rock or s.start < 0.3) {
            if (open) |r| try runs.append(gpa, r);
            open = null;
            continue;
        }
        const end = s.place(@min(p.life, if (i + 1 < p.steps.len) p.steps[i + 1].start else p.life));
        if (open) |*r| {
            r.to = end;
            r.normal += s.drift;
        } else open = .{ .from = s.at, .to = end, .normal = s.drift, .drops = drops };
    }
    if (open) |r| try runs.append(gpa, r);
}

/// One sheet for the runs that begin near each other.
fn veils(gpa: std.mem.Allocator, runs: []const Run) ![]Sheet {
    var sheets: std.ArrayList(Sheet) = .empty;
    const taken = try gpa.alloc(bool, runs.len);
    @memset(taken, false);
    for (runs, 0..) |first, i| {
        if (taken[i]) continue;
        var from: Vec3 = @splat(0);
        var to: Vec3 = @splat(0);
        var normal: Vec3 = @splat(0);
        var drops: f32 = 0;
        for (runs[i..], taken[i..]) |r, *t| {
            if (t.* or length(r.from - first.from) >= 1.3) continue;
            t.* = true;
            from += r.from * splat(r.drops);
            to += r.to * splat(r.drops);
            normal += r.normal * splat(r.drops);
            drops += r.drops;
        }
        from /= splat(drops);
        to /= splat(drops);
        const line = to - from;
        const reach = length(line);
        if (reach < 0.4 or drops < 500) continue;
        const along = line / splat(reach);
        normal -= along * splat(dot(normal, along));
        if (length(normal) < 1e-3) continue;
        normal /= splat(length(normal));
        const across = cross(normal, along);
        var wide: f32 = 0;
        for (runs) |r| if (length(r.from - first.from) < 1.3) {
            wide = @max(wide, @abs(dot(r.from - from, across)), @abs(dot(r.to - from, across)));
        };
        const width = 2 * wide + 0.9;
        // A sheet fades in at its head and out from three quarters of its way.
        try sheets.append(gpa, .{
            .from = from - line * splat(0.1),
            .to = to + line * splat(0.2),
            .outward = normal,
            .width = width,
            .foam = std.math.clamp(0.42 + 0.0001 * drops / width, 0, 0.6),
        });
    }
    return sheets.toOwnedSlice(gpa);
}

/// The wet ground under what landed: a strip along the longest line through it, as wide as nearly all of it.
fn hollow(landed: []const Vec3) Sheet {
    const count = splat(@floatFromInt(landed.len));
    var mean: Vec3 = @splat(0);
    for (landed) |p| mean += p / count;
    var xx: f32 = 0;
    var xz: f32 = 0;
    var zz: f32 = 0;
    for (landed) |p| {
        const d = p - mean;
        xx += d[0] * d[0];
        xz += d[0] * d[2];
        zz += d[2] * d[2];
    }
    const angle = 0.5 * std.math.atan2(2 * xz, xx - zz);
    const along: Vec3 = .{ @cos(angle), 0, @sin(angle) };
    var lo: f32 = 0;
    var hi: f32 = 0;
    var spread: f32 = 0;
    var low = mean[1];
    for (landed) |p| {
        const d = p - mean;
        lo = @min(lo, dot(d, along));
        hi = @max(hi, dot(d, along));
        const aside = dot(d, .{ -along[2], 0, along[0] });
        spread += aside * aside / count[0];
        low = @min(low, p[1]);
    }
    mean[1] = low;
    return .{ .from = mean + along * splat(lo - 2), .to = mean + along * splat(hi + 2), .outward = .{ 0, 1, 0 }, .width = 4 * @sqrt(spread) + 2, .foam = 0.1 };
}

fn rotated(q: [4]f32, v: Vec3) Vec3 {
    const axis: Vec3 = .{ q[0], q[1], q[2] };
    const t = splat(2) * cross(axis, v);
    return v + splat(q[3]) * t + cross(axis, t);
}
fn splat(x: f32) Vec3 {
    return @splat(x);
}
fn dot(a: Vec3, b: Vec3) f32 {
    return @reduce(.Add, a * b);
}
fn cross(a: Vec3, b: Vec3) Vec3 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}
fn length(a: Vec3) f32 {
    return @sqrt(dot(a, a));
}

test "a line meets a triangle where it should, from either side" {
    const t = [3]Vec3{ .{ 0, 0, 0 }, .{ 1, 0, 0 }, .{ 0, 0, 1 } };
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), cross3(.{ 0.2, 1, 0.2 }, .{ 0, -4, 0 }, t).?, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), cross3(.{ 0.2, -1, 0.2 }, .{ 0, 4, 0 }, t).?, 1e-5);
    try std.testing.expect(cross3(.{ 0.8, 1, 0.8 }, .{ 0, -4, 0 }, t) == null);
}
