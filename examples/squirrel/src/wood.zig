//! What grows and lies where: every mesh of the wood, strewn by the numbers here.

const std = @import("std");
const bagel = @import("bagel");
const layout = @import("layout.zig");
const place = @import("place.zig");
const stand = place.stand;
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;

/// The wood itself keeps still, or it would move under the squirrel's feet.
const leaves_sway: bagel.WindResponse = .{ .flutter = 0.8 };

const Strewer = struct {
    app: *bagel.App,
    random: std.Random,
    list: std.ArrayList(bagel.Instance) = .empty,

    fn put(w: *Strewer, i: bagel.Instance) !void {
        try w.list.append(w.app.allocator, i);
    }
    /// Gives `mesh` all that has been put since the last time.
    fn done(w: *Strewer, mesh: bagel.MeshId) !void {
        try w.app.addInstances(mesh, w.list.items);
        w.list.clearRetainingCapacity();
    }
    fn between(w: Strewer, a: f32, b: f32) f32 {
        return a + (b - a) * w.random.float(f32);
    }
    fn turn(w: Strewer) f32 {
        return std.math.tau * w.random.float(f32);
    }
    fn gauss(w: Strewer, spread: f32) f32 {
        return spread * w.random.floatNorm(f32);
    }
    /// A place on the ground near where the squirrel runs.
    fn spot(w: Strewer) V {
        return onGround(w.between(-0.6, 4.7), w.between(-3.7, 1.0));
    }
    /// A place on the ground `along` the run and `left` of it, give or take `spread`.
    fn near(w: Strewer, along: f32, left: f32, spread: f32) V {
        const p = layout.beside(along, left);
        return onGround(p[0] + w.gauss(spread), p[2] + w.gauss(spread));
    }
    /// Up, give or take `lean`.
    fn up(w: Strewer, lean: f32) V {
        return unit(V{ w.gauss(lean), 1, w.gauss(lean) });
    }
};

fn onGround(x: f32, z: f32) V {
    return .{ x, layout.ground(x, z), z };
}

/// A place on the floor of the hollow, within `reach` of its middle.
fn inHollow(w: *Strewer, reach: f32) V {
    const a = w.turn();
    const d = reach * @sqrt(w.random.float(f32));
    var p: V = layout.hole.room + V{ d * @cos(a) - 0.03, 0, d * @sin(a) };
    while (layout.distance(p) > 0.002) p[1] -= 0.002;
    return p;
}

/// `p` brought down, or up, onto the wood.
fn onto(p0: V) V {
    var p = p0;
    for (0..6) |_| p -= layout.normal(p) * splat(layout.distance(p));
    return p;
}

/// Metres from `p` to the acorn's first place, and to the oak's middle, along the ground.
fn toAcorn(p: V) f32 {
    return std.math.hypot(p[0] - layout.acorn[0], p[2] - layout.acorn[2]);
}
/// Metres from `p` to the run between `from` and `to` along it.
fn toPath(p: V, from: f32, to: f32) f32 {
    const a = p - layout.path_start;
    const q = layout.beside(std.math.clamp(layout.dot(a * V{ 1, 0, 1 }, layout.path_way), from, to), 0);
    return std.math.hypot(p[0] - q[0], p[2] - q[2]);
}
fn toOak(p: V) f32 {
    return std.math.hypot(p[0], p[2]);
}
const run = layout.acorn_run;

/// The meshes that there is more of than what grows here: the acorn to carry and leaves to fall.
pub const Loose = struct { acorn: bagel.MeshId, leaves: [2]bagel.MeshId };

pub fn grow(app: *bagel.App) !Loose {
    var seed: std.Random.DefaultPrng = .init(11);
    var w: Strewer = .{ .app = app, .random = seed.random() };
    defer w.list.deinit(app.allocator);
    for ([_][]const u8{ "home", "limb", "landing", "neighbour", "room", "floor", "log" }) |name| {
        const mesh = try app.addBakedMesh(name);
        const neighbour = std.mem.eql(u8, name, "neighbour");
        if (neighbour or std.mem.eql(u8, name, "home")) app.renderer.setWind(mesh, 1, leaves_sway);
        try w.put(if (neighbour) tree(layout.neighbour) else place.still);
        try w.done(mesh);
    }
    try trees(&w);
    // Each its own numbers, so that more moss does not move the ferns.
    seed = .init(12);
    try mosses(&w);
    seed = .init(13);
    const leaves = try litter(&w);
    seed = .init(16);
    try plants(&w);
    seed = .init(15);
    return .{ .acorn = try hoard(&w), .leaves = leaves };
}

fn tree(t: layout.Tree) bagel.Instance {
    return .{ .position = onGround(t.x, t.z), .scale = t.scale, .rotation = .{ 0, @sin(t.turn / 2), 0, @cos(t.turn / 2) } };
}

fn trees(w: *Strewer) !void {
    // Oaks out to where the hills hide the rest, no two in each other's way.
    var far: [1500]layout.Tree = undefined;
    var n: usize = 0;
    while (n < far.len) {
        const d = std.math.lerp(layout.near_wood, 170, w.random.float(f32));
        const a = w.turn();
        const t: layout.Tree = .{ .x = d * @cos(a), .z = d * @sin(a), .turn = w.turn(), .scale = w.between(0.85, 1.3), .kind = @intCast(1 + n % 3) };
        for (far[0..n]) |o| {
            if (std.math.hypot(o.x - t.x, o.z - t.z) < 3) break;
        } else {
            far[n] = t;
            n += 1;
        }
    }
    for ([_][]const u8{ "oak_a", "oak_b", "oak_c" }, 1..) |name, kind| {
        for (layout.trees[1..]) |t| if (t.kind == kind) try w.put(tree(t));
        for (far) |t| if (t.kind == kind) try w.put(tree(t));
        const mesh = try w.app.addBakedMesh(name);
        w.app.renderer.setWind(mesh, 1, leaves_sway);
        try w.done(mesh);
    }
    for ([_][]const u8{ "sapling_a", "sapling_b" }) |name| {
        const close = 110;
        var k: usize = 0;
        while (k < close + 500) {
            const d = if (k < close) w.between(4, 38) else w.between(33, 125);
            const a = w.turn();
            const p = onGround(d * @cos(a), d * @sin(a));
            if (!layout.open(p[0], p[2], 1.7, 7)) continue;
            try w.put(stand(p, w.up(0.03), w.turn(), w.between(0.7, 1.3)));
            k += 1;
        }
        const mesh = try w.app.addBakedMesh(name);
        w.app.renderer.setWind(mesh, 1, leaves_sway);
        try w.done(mesh);
    }
    // Leafy shoots along both limbs: how far along, the way they point round and up, and their size.
    const On = struct { s: f32, round: f32, up: f32, scale: f32 };
    const home = [_]On{ .{ .s = 1.62, .round = 1.9, .up = -0.1, .scale = 0.9 }, .{ .s = 2.12, .round = -1.75, .up = 0.15, .scale = 1 }, .{ .s = 2.60, .round = 1.5, .up = 0.05, .scale = 1.05 }, .{ .s = 3.02, .round = -1.35, .up = 0.25, .scale = 1 }, .{ .s = 3.38, .round = 1.15, .up = 0.2, .scale = 1.1 }, .{ .s = 3.72, .round = -1.05, .up = 0.1, .scale = 1.05 }, .{ .s = 4.02, .round = 0.95, .up = 0.3, .scale = 1 }, .{ .s = 4.28, .round = -0.85, .up = 0.35, .scale = 1 }, .{ .s = 4.50, .round = 0.7, .up = 0.05, .scale = 1 }, .{ .s = 4.62, .round = -0.55, .up = 0.28, .scale = 0.95 }, .{ .s = 4.72, .round = 0.25, .up = 0.15, .scale = 0.95 }, .{ .s = 4.74, .round = -0.1, .up = -0.25, .scale = 0.9 } };
    const away = [_]On{ .{ .s = 0, .round = -2.7, .up = 0.2, .scale = 0.9 }, .{ .s = 0.05, .round = 2.4, .up = 0.1, .scale = 0.95 }, .{ .s = 0.35, .round = -2.2, .up = 0.4, .scale = 1 }, .{ .s = 0.6, .round = 2, .up = 0.3, .scale = 1.05 }, .{ .s = 0.9, .round = -1.7, .up = 0.2, .scale = 1 }, .{ .s = 1.3, .round = 1.6, .up = 0.3, .scale = 1 }, .{ .s = 1.8, .round = -1.4, .up = 0.3, .scale = 1 }, .{ .s = 2.3, .round = 1.3, .up = 0.2, .scale = 1 } };
    for ([_][]const u8{ "shoot_0", "shoot_1", "shoot_2", "shoot_3" }, 0..) |name, kind| {
        for (home, 0..) |o, i| if (i % 4 == kind) try w.put(pointing(layout.limb(o.s), 0.8 * layout.limbRadius(o.s), o.round, o.up, o.scale));
        for (away, 0..) |o, i| if ((i + 3) % 4 == kind) try w.put(pointing(layout.landing(o.s), 0, o.round, o.up, o.scale));
        const mesh = try w.app.addDetailMesh(name, .{});
        w.app.renderer.setWind(mesh, 0, leaves_sway);
        try w.done(mesh);
    }
    // Branches off both trunks and off the limb, that frame what the eye sees.
    const Off = struct { at: V, round: f32, up: f32, scale: f32, kind: u8 };
    const branches = [_]Off{ .{ .at = .{ 0.15, 7.35, -0.22 }, .round = -1.05, .up = 0.25, .scale = 0.95, .kind = 0 }, .{ .at = .{ 0.15, 7.55, 0.20 }, .round = 0.95, .up = 0.30, .scale = 1, .kind = 1 }, .{ .at = .{ -0.05, 5.6, -0.25 }, .round = -1.75, .up = 0.1, .scale = 1, .kind = 2 }, .{ .at = .{ 0.05, 5.2, 0.25 }, .round = 1.35, .up = 0.05, .scale = 1.1, .kind = 0 }, .{ .at = .{ 9.95, 7.3, -0.1 }, .round = -2.55, .up = 0.15, .scale = 1.15, .kind = 1 }, .{ .at = .{ 9.95, 7.1, 0.2 }, .round = 2.5, .up = 0.15, .scale = 1.15, .kind = 0 }, .{ .at = .{ 9.9, 8.1, 0.1 }, .round = -3.1, .up = 0.2, .scale = 1.1, .kind = 2 }, .{ .at = .{ 9.98, 5.4, -0.15 }, .round = -2.7, .up = 0, .scale = 1.1, .kind = 0 }, .{ .at = .{ 9.95, 5.2, 0.35 }, .round = 2.7, .up = 0.05, .scale = 1.1, .kind = 1 } };
    for ([_][]const u8{ "branch_0", "branch_1", "branch_2" }, 0..) |name, kind| {
        for (branches, 0..) |o, i| if (o.kind == kind) try w.put(stand(o.at, toward(o.round, o.up), 1.7 * @as(f32, @floatFromInt(i)), o.scale));
        const mesh = try w.app.addDetailMesh(name, .{});
        w.app.renderer.setWind(mesh, 0, leaves_sway);
        try w.done(mesh);
    }
}

/// Unit, `round` radians from x towards z and `up` over the level.
fn toward(round: f32, up: f32) V {
    return .{ @cos(round) * @cos(up), @sin(up), @sin(round) * @cos(up) };
}

/// Something that lies along its x, from `off` metres beside `p` out along `toward`.
fn pointing(p: V, off: f32, round: f32, up: f32, scale: f32) bagel.Instance {
    const x = toward(round, up);
    const z = unit(cross(x, .{ 0, 1, 0 }));
    return place.frame(p + x * splat(off), x, cross(z, x), z, scale);
}

/// On the tops of the limbs and the log, round the roots and in patches on the ground.
fn mosses(w: *Strewer) !void {
    for ([_][]const u8{ "moss_0", "moss_1", "moss_2", "moss_3" }) |name| {
        for (0..9000) |i| {
            var p: V = undefined;
            const ground = i % 20 < 12;
            const across = w.random.float(f32) + w.random.float(f32) - 1;
            switch (i % 20) {
                0...10 => p = w.spot(),
                // Thicker where the acorn lies, which is seen from a hand's breadth.
                11 => p = layout.acorn + V{ 0.34 * w.between(-1, 1), 0, 0.34 * w.between(-1, 1) },
                12...15 => {
                    const s = w.between(0.36, 4.7);
                    p = layout.limb(s) + V{ 0, 0.09, 1.2 * layout.limbRadius(s) * across };
                },
                16 => {
                    const s = w.between(0.3, layout.landing_length);
                    p = layout.landing(s) + V{ 0, 0.07, 1.2 * layout.landingRadius(s) * across };
                },
                17 => p = layout.log.from + (layout.log.to - layout.log.from) * splat(w.random.float(f32)) + V{ 0.06 * w.between(-1, 1), 0.09, 0.06 * w.between(-1, 1) },
                else => {
                    const a = w.turn();
                    const y = 1.4 * w.random.float(f32) * w.random.float(f32);
                    const r = layout.radius(y, a) + 0.06;
                    p = V{ r * @cos(a), y + 0.02, r * @sin(a) };
                },
            }
            if (ground) {
                if (w.random.float(f32) > layout.mossy(p[0], p[2]) or toOak(p) < 0.37) continue;
                // It would hide the acorn.
                if (toAcorn(p) < 0.055 or layout.distance(p + V{ 0, 0.03, 0 }) < 0.015) continue;
                try w.put(stand(p + V{ 0, 0.0015, 0 }, w.up(0.16), w.turn(), w.between(0.8, 1.55)));
                continue;
            }
            p = onto(p);
            const n = layout.normal(p);
            const thick = layout.moss(p, n);
            if (thick < 0.0112 * w.random.float(f32) or thick < 0.0015) continue;
            try w.put(stand(p + n * splat(thick - 0.001), unit(n + V{ w.gauss(0.2), 0.3, w.gauss(0.2) }), w.turn(), w.between(0.5, 1.0)));
        }
        try w.done(try w.app.addDetailMesh(name, .{ .minimum_px = 2 }));
    }
}

/// Leaves about the acorn: metres past it along the run and left of it, which shape, and how it lies.
const Laid = struct { along: f32, left: f32, kind: u8, up: f32 = 0.008, turn: f32, lean: [2]f32 = .{ 0, 0 }, scale: f32 = 1 };
const laid = [_]Laid{
    .{ .along = 0.020, .left = -0.030, .kind = 19, .up = 0.004, .turn = 0.9, .scale = 0.80 },
    .{ .along = -0.035, .left = 0.095, .kind = 8, .up = 0.016, .turn = 2.2, .lean = .{ 0.35, 0.3 }, .scale = 0.95 },
    .{ .along = 0.075, .left = 0.100, .kind = 21, .up = 0.010, .turn = 4.1, .lean = .{ -0.2, 0.3 } },
    .{ .along = 0.090, .left = 0.035, .kind = 5, .up = 0.012, .turn = 5.6, .lean = .{ -0.3, 0 }, .scale = 0.8 },
    .{ .along = -0.045, .left = -0.105, .kind = 12, .up = 0.014, .turn = 0.3, .lean = .{ 0.2, -0.4 } },
    .{ .along = 0.055, .left = -0.095, .kind = 25, .up = 0.018, .turn = 3.3, .lean = .{ 0.5, -0.2 }, .scale = 0.9 },
    .{ .along = -0.085, .left = 0.062, .kind = 24, .up = 0.006, .turn = 1.2, .scale = 0.75 },
    .{ .along = 0.005, .left = 0.150, .kind = 14, .up = 0.012, .turn = 5.0, .lean = .{ 0.1, 0.3 } },
};

/// Gives back two of its leaves, a yellow one and an orange one.
fn litter(w: *Strewer) ![2]bagel.MeshId {
    // The old brown ones are the most. By age, as materials/oak_leaves.zig counts.
    const often = [_]f32{ 0, 0, 0.35, 0.5, 1.3, 1.5, 1.0, 0.9 };
    var all: f32 = 0;
    for (layout.fallen) |age| all += often[age];
    var some: [2]bagel.MeshId = undefined;
    for (layout.fallen, 0..) |age, i| {
        const count: usize = @intFromFloat(11000 * often[age] / all);
        for (0..count) |_| {
            var p = w.spot();
            if (toOak(p) < 0.36 or toAcorn(p) < 0.062 or w.random.float(f32) < 0.82 * layout.mossy(p[0], p[2])) continue;
            if (layout.distance(p + V{ 0, 0.03, 0 }) < 0.01) continue;
            // Not up against its eye where it stops to look.
            if (toPath(p, 0.80, 1.12) < 0.06 or toPath(p, run - 0.20, run - 0.03) < 0.045) continue;
            p[1] += w.between(0.001, 0.016);
            try w.put(stand(p, w.up(0.2), w.turn(), w.between(0.68, 1.25)));
        }
        // The run is strewn as thick as the rest.
        for (0..@intFromFloat(520 * often[age] / all)) |_| {
            var p = w.near(w.between(0.1, run - 0.22), 0, 0.13);
            if (toPath(p, 0.80, 1.12) < 0.06 or layout.distance(p + V{ 0, 0.03, 0 }) < 0.01) continue;
            p[1] += w.between(0.004, 0.022);
            try w.put(stand(p, w.up(0.35), w.turn(), w.between(0.75, 1.3)));
        }
        // Some have blown into the hollow, or been carried.
        if (i > 4) {
            const p = inHollow(w, 0.10);
            try w.put(stand(p + V{ 0, 0.004, 0 }, unit(layout.normal(p) + V{ w.gauss(0.3), 0, w.gauss(0.3) }), w.turn(), w.between(0.35, 0.6)));
        }
        // By the acorn, as the film has them.
        for (laid) |l| if (l.kind == i) {
            const p = layout.beside(run + l.along, l.left);
            try w.put(stand(onGround(p[0], p[2]) + V{ 0, l.up, 0 }, unit(V{ l.lean[0], 1, l.lean[1] }), l.turn, l.scale));
        };
        var buffer: [16]u8 = undefined;
        const mesh = try w.app.addDetailMesh(try std.fmt.bufPrint(&buffer, "fallen_{d}", .{i}), .{ .minimum_px = 3 });
        try w.done(mesh);
        if (i == 3) some[0] = mesh;
        if (i == 6) some[1] = mesh;
    }
    // The rest of the wood is carpeted.
    for ([_][]const u8{ "carpet_0", "carpet_1", "carpet_2" }, 0..) |name, kind| {
        const reach = 37;
        const step = 1.18;
        for (0..2 * reach) |j| for (0..2 * reach) |i| {
            if ((i * 7 + j * 5 + i * j) % 3 != kind) continue;
            const x = 2 + step * (@as(f32, @floatFromInt(i)) - reach) + w.between(-0.2, 0.2);
            const z = -1.3 + step * (@as(f32, @floatFromInt(j)) - reach) + w.between(-0.2, 0.2);
            const near = x > -1.2 and x < 5.3 and z > -4.3 and z < 1.6;
            if (near or std.math.hypot(x, z) > step * reach) continue;
            const n = layout.normal(onGround(x, z));
            try w.put(stand(onGround(x, z), if (n[1] > 0.8) n else .{ 0, 1, 0 }, w.turn(), w.between(0.95, 1.1)));
        };
        try w.done(try w.app.addBakedMesh(name));
    }
    // Bare soil shows along the run and where the acorn is dug for.
    for ([_][]const u8{ "crumbs_0", "crumbs_1", "crumbs_2" }, 0..) |name, kind| {
        for (0..7) |j| for (0..7) |i| {
            if ((i + 2 * j) % 3 != kind) continue;
            const x = layout.acorn[0] - 0.33 + 0.105 * @as(f32, @floatFromInt(i));
            const z = layout.acorn[2] - 0.31 + 0.105 * @as(f32, @floatFromInt(j));
            const n = unit(V{ layout.ground(x - 0.05, z) - layout.ground(x + 0.05, z), 0.1, layout.ground(x, z - 0.05) - layout.ground(x, z + 0.05) });
            try w.put(stand(onGround(x, z), n, w.turn(), 1));
        };
        for (0..21) |i| for (0..4) |j| {
            if ((i + 2 * j) % 3 != kind) continue;
            const p = w.near(0.10 + 0.1 * @as(f32, @floatFromInt(i)), 0.1 * @as(f32, @floatFromInt(j)) - 0.15, 0.008);
            if (layout.distance(p + V{ 0, 0.03, 0 }) > 0.01) try w.put(stand(p, layout.normal(p), w.turn(), 1));
        };
        for (0..34) |_| {
            const p = inHollow(w, 0.13);
            if (layout.normal(p)[1] > 0.5) try w.put(stand(p, layout.normal(p), w.turn(), w.between(0.2, 0.42)));
        }
        try w.done(try w.app.addDetailMesh(name, .{ .minimum_px = 2 }));
    }
    return some;
}

fn plants(w: *Strewer) !void {
    // Ferns either side of the run and behind the acorn, where they frame it: along, left, size, fronds. Then anywhere.
    const by_the_run = [_][4]f32{ .{ 0.98, 0.30, 0.46, 9 }, .{ 1.75, 0.50, 0.50, 9 }, .{ run + 0.52, 0.16, 0.44, 10 }, .{ run + 0.75, -0.40, 0.50, 9 }, .{ 1.55, -0.55, 0.50, 9 }, .{ 0.30, 0.62, 0.52, 9 }, .{ 0.25, -0.62, 0.44, 8 }, .{ 2.45, -0.62, 0.50, 9 }, .{ 2.35, 0.72, 0.5, 8 }, .{ run + 1.0, 0.35, 0.55, 10 }, .{ -0.55, 0.55, 0.45, 8 }, .{ 0.95, -0.95, 0.55, 9 } };
    var fronds: [4]std.ArrayList(bagel.Instance) = @splat(.empty);
    defer for (&fronds) |*f| f.deinit(w.app.allocator);
    for (0..by_the_run.len + 520) |i| {
        var clump: [4]f32 = undefined;
        var at: V = undefined;
        if (i < by_the_run.len) {
            clump = by_the_run[i];
            at = w.near(clump[0], clump[1], 0);
        } else {
            const d = 1.5 + 30 * std.math.pow(f32, w.random.float(f32), 0.75);
            const a = w.turn();
            at = onGround(4 + d * @cos(a), -1 + d * @sin(a));
            if (layout.offPath(at[0], at[2]) < 1.2 or toOak(at) < 0.8 or layout.distance(at + V{ 0, 0.06, 0 }) < 0.03) continue;
            clump = .{ 0, 0, w.between(0.38, 0.72), w.between(5, 11) };
        }
        const first = w.turn();
        for (0..@intFromFloat(clump[3])) |k| {
            const turn = first + 2.4 * @as(f32, @floatFromInt(k)) + w.between(-0.2, 0.2);
            const mesh = &fronds[w.random.uintLessThan(usize, 4)];
            try mesh.append(w.app.allocator, pointing(at - V{ 0, 0.01, 0 }, 0.018, turn, w.between(-0.30, 0.28), clump[2] * w.between(0.72, 1.1)));
        }
    }
    for ([_][]const u8{ "frond_0", "frond_1", "frond_2", "frond_3" }, fronds) |name, f| {
        const mesh = try w.app.addDetailMesh(name, .{ .minimum_px = 2 });
        w.app.renderer.setWind(mesh, 0, .{ .flutter = 0.4 });
        try w.app.addInstances(mesh, f.items);
    }

    const beds = [_][4]f32{ .{ run - 0.30, 0.30, 0.20, 120 }, .{ run + 0.30, -0.26, 0.24, 130 }, .{ 1.32, -0.34, 0.20, 90 }, .{ 0.72, 0.34, 0.18, 80 }, .{ 2.0, 0.62, 0.3, 110 }, .{ run + 0.55, 0.42, 0.3, 110 }, .{ 0.10, -0.42, 0.22, 70 }, .{ 1.7, -0.72, 0.3, 110 } };
    for ([_][]const u8{ "sorrel_0", "sorrel_1", "sorrel_2" }) |name| {
        for (beds) |bed| for (0..@intFromFloat(bed[3] / 3)) |_| {
            const p = w.near(bed[0], bed[1], 0.55 * bed[2]);
            if (layout.offPath(p[0], p[2]) < 0.085 or toAcorn(p) < 0.15 or toOak(p) < 0.5) continue;
            try w.put(stand(p - V{ 0, 0.002, 0 }, w.up(0.1), w.turn(), w.between(0.8, 1.35)));
        };
        try w.done(try w.app.addDetailMesh(name, .{ .minimum_px = 2 }));
    }
    for ([_][]const u8{ "stick_0", "stick_1", "stick_2", "stick_3" }) |name| {
        for (0..40) |_| {
            const p = w.spot();
            if (toOak(p) < 0.5 or toAcorn(p) < 0.1 or layout.offPath(p[0], p[2]) < 0.05) continue;
            try w.put(stand(p + V{ 0, w.between(0.006, 0.020), 0 }, w.up(0.07), w.turn(), w.between(0.6, 1.2)));
        }
        try w.done(try w.app.addDetailMesh(name, .{ .minimum_px = 2 }));
    }
    for ([_][]const u8{ "grass_0", "grass_1" }) |name| {
        for (0..75) |_| {
            const p = w.spot();
            if (toOak(p) < 0.5 or layout.offPath(p[0], p[2]) < 0.16 or toAcorn(p) < 0.6) continue;
            try w.put(stand(p - V{ 0, 0.004, 0 }, w.up(0.08), w.turn(), w.between(0.6, 1.35)));
        }
        try w.done(try w.app.addDetailMesh(name, .{ .minimum_px = 2 }));
    }
    // Troops of bonnets, and a few stout ones.
    for ([_][]const u8{ "bonnet_0", "bonnet_1" }) |name| {
        for ([_][4]f32{ .{ 0.56, -0.135, 0.038, 7 }, .{ 1.40, 0.20, 0.03, 4 }, .{ run + 0.20, 0.17, 0.032, 5 } }) |troop| {
            for (0..@intFromFloat(troop[3])) |_| {
                const p = w.near(troop[0], troop[1], troop[2]);
                if (layout.offPath(p[0], p[2]) < 0.055) continue;
                try w.put(stand(p - V{ 0, 0.002, 0 }, w.up(0.1), w.turn(), w.between(0.75, 1.35)));
            }
        }
        try w.done(try w.app.addDetailMesh(name, .{ .minimum_px = 2 }));
    }
    for ([_][3]f32{ .{ run + 0.34, -0.10, 0.92 }, .{ run + 0.40, -0.165, 0.62 }, .{ run + 0.285, -0.18, 0.45 } }) |b| try w.put(stand(w.near(b[0], b[1], 0), w.up(0.08), w.turn(), b[2]));
    try w.done(try w.app.addDetailMesh("bolete", .{}));
    for ([_][3]f32{ .{ 1.98, -0.20, 1.05 }, .{ 2.13, -0.30, 0.70 } }) |b| try w.put(stand(w.near(b[0], b[1], 0), w.up(0.06), w.turn(), b[2]));
    try w.done(try w.app.addDetailMesh("agaric", .{}));
}

/// Acorns on the ground, and the hoard on the floor of the hollow.
fn hoard(w: *Strewer) !bagel.MeshId {
    for (0..60) |_| {
        const p = w.spot();
        if (layout.distance(p + V{ 0, 0.06, 0 }) < 0.03 or layout.offPath(p[0], p[2]) < 0.12) continue;
        try w.put(stand(p + V{ 0, 0.012, 0 }, unit(V{ w.gauss(1), w.between(-0.3, 0.3), w.gauss(1) }), w.turn(), w.between(0.9, 1.1)));
    }
    for (0..40) |_| {
        const p = inHollow(w, 0.085) + V{ -0.03, w.between(0.008, 0.020), 0 };
        if (layout.distance(p) < 0.006) continue;
        try w.put(stand(p, unit(V{ w.gauss(1), w.between(-0.3, 0.5), w.gauss(1) }), 0, w.between(0.9, 1.1)));
    }
    const mesh = try w.app.addDetailMesh("acorn", .{ .minimum_px = 2 });
    try w.done(mesh);
    return mesh;
}
