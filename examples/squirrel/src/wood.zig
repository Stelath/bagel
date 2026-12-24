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
    /// A place on the ground within `reach` metres of (`x`, `z`), denser to the middle.
    fn spot(w: Strewer, x: f32, z: f32, reach: f32) V {
        const d = reach * w.random.float(f32);
        const a = w.turn();
        return onGround(x + d * @cos(a), z + d * @sin(a));
    }
    /// Up, give or take `lean`.
    fn up(w: Strewer, lean: f32) V {
        return unit(V{ w.between(-lean, lean), 1, w.between(-lean, lean) });
    }
};

fn onGround(x: f32, z: f32) V {
    return .{ x, layout.ground(x, z), z };
}

/// `p` brought down, or up, onto the wood.
fn onto(p0: V) V {
    var p = p0;
    for (0..6) |_| p -= layout.normal(p) * splat(layout.distance(p));
    return p;
}

/// Where the squirrel runs, from the oak's foot to the acorn: metres from (`x`, `z`) to that line.
fn offPath(x: f32, z: f32) f32 {
    const from = [2]f32{ 0.45, -0.15 };
    const run = [2]f32{ layout.acorn[0] - from[0], layout.acorn[2] - from[1] };
    const along = std.math.clamp(((x - from[0]) * run[0] + (z - from[1]) * run[1]) / (run[0] * run[0] + run[1] * run[1]), 0, 1);
    return std.math.hypot(x - from[0] - along * run[0], z - from[1] - along * run[1]);
}

/// 0 to 1 where moss has taken the ground.
fn mossy(x: f32, z: f32) f32 {
    const wave = @sin(2.9 * x + 1.7 * @sin(1.9 * z + 0.4)) * @cos(3.3 * z - 1.3 * @sin(2.3 * x)) + 0.35 * @sin(9 * x + 2) * @sin(8 * z + 1);
    const acorn = std.math.hypot(x - layout.acorn[0], z - layout.acorn[2]);
    // Its edge frays into single cushions.
    const frayed = 0.05 * @sin(37 * x + 3 * @sin(19 * z)) + 0.05 * @sin(41 * z + 2);
    const cushions = @sin(34 * x + 2 * @sin(23 * z)) * @cos(29 * z + 2 * @sin(19 * x)) + 6 * frayed;
    return @max(layout.smooth(0.55, 0.85, wave + 3 * frayed), layout.smooth(0.26, 0.10, acorn)) * layout.smooth(-0.35, 0.05, cushions);
}

/// The mesh that acorns are of, for the one to carry.
pub fn grow(app: *bagel.App) !bagel.MeshId {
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
    try litter(&w);
    seed = .init(16);
    try plants(&w);
    seed = .init(15);
    return hoard(&w);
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
    const Under = struct { name: []const u8, near: usize, far: usize, scale: [2]f32 };
    for ([_]Under{
        .{ .name = "sapling_a", .near = 46, .far = 160, .scale = .{ 0.7, 1.2 } },
        .{ .name = "sapling_b", .near = 80, .far = 260, .scale = .{ 0.7, 1.3 } },
        .{ .name = "bush", .near = 22, .far = 330, .scale = .{ 0.6, 1.4 } },
    }) |u| {
        var k: usize = 0;
        while (k < u.near + u.far) {
            const d = if (k < u.near) w.between(3, 36) else w.between(30, 135);
            const a = w.turn();
            const p = onGround(d * @cos(a), d * @sin(a));
            if (!layout.open(p[0], p[2], 1.7)) continue;
            try w.put(stand(p, w.up(0.05), w.turn(), w.between(u.scale[0], u.scale[1])));
            k += 1;
        }
        const mesh = try w.app.addBakedMesh(u.name);
        w.app.renderer.setWind(mesh, 1, leaves_sway);
        try w.done(mesh);
    }
    // Leafy shoots along the limbs, out to the sides and up.
    for ([_][]const u8{ "twig_a", "twig_b", "twig_c" }) |name| {
        for (0..16) |i| {
            const home = i % 2 == 0;
            const s = if (home) w.between(1.2, 4.8) else w.between(0.05, 2.6);
            const p = if (home) layout.limb(s) else layout.landing(s);
            const r = if (home) layout.limbRadius(s) else layout.landingRadius(s);
            const side: f32 = if (w.random.boolean()) 1 else -1;
            const out = unit(V{ if (home) 0.5 else -0.5, w.between(-0.25, 0.4), side });
            const face = unit(cross(cross(out, .{ 0, 1, 0 }), out));
            try w.put(place.frame(p + out * splat(0.8 * r), cross(face, out), face, out, w.between(0.8, 1.3)));
        }
        const mesh = try w.app.addDetailMesh(name, .{});
        w.app.renderer.setWind(mesh, 0, leaves_sway);
        try w.done(mesh);
    }
}

/// On the tops of the limbs and the log, round the roots, over the lip of the hollow and in patches on the ground.
fn mosses(w: *Strewer) !void {
    for ([_][]const u8{ "tuft_a", "tuft_b" }, 0..) |name, kind| {
        for (0..7600) |i| {
            var p: V = undefined;
            const across = w.random.float(f32) + w.random.float(f32) - 1;
            switch (i % 16) {
                0...4 => {
                    const s = w.between(0.3, 4.5);
                    p = layout.limb(s) + V{ 0, 0.09, 1.1 * layout.limbRadius(s) * across };
                },
                5, 6 => {
                    const s = w.between(0.9, layout.landing_length);
                    p = layout.landing(s) + V{ 0, 0.09, 1.1 * layout.landingRadius(s) * across };
                },
                7, 8 => p = layout.log.from + (layout.log.to - layout.log.from) * splat(w.random.float(f32)) + V{ 0.1 * w.between(-1, 1), 0.16, 0.1 * w.between(-1, 1) },
                9 => {
                    const a = w.turn();
                    const y = 0.5 * w.random.float(f32) * w.random.float(f32);
                    const r = layout.radius(y, a) + 0.06;
                    p = V{ r * @cos(a), y + 0.02, r * @sin(a) };
                },
                10 => {
                    if (i % 32 > 16) continue;
                    // More of it below, where the wet runs.
                    const a = w.turn();
                    const r = layout.hole.size + w.between(0.018, 0.055);
                    p = V{ layout.radius(layout.hole.y, 0) + 0.06, layout.hole.y + r * @sin(a), layout.axis(layout.hole.y)[2] + r * @cos(a) };
                    if (@sin(a) > w.between(-1, 0.2)) continue;
                },
                else => {
                    p = if (i % 2 == 0) w.spot(layout.acorn[0], layout.acorn[2], 0.6) else w.spot(1.8, -1, 3.4);
                    if (w.random.float(f32) > mossy(p[0], p[2])) continue;
                    // It would hide the acorn.
                    if (std.math.hypot(p[0] - layout.acorn[0], p[2] - layout.acorn[2]) < 0.05) continue;
                    p[1] += 0.03;
                    if (layout.distance(p) < 0.01) continue;
                },
            }
            p = onto(p);
            const n = layout.normal(p);
            var thick: f32 = w.between(-0.003, 0.003);
            if (i % 16 < 10) {
                thick = layout.moss(p, n);
                if (thick < 0.002) continue;
            }
            // Out from the cushion it grows on.
            var lean: V = @splat(0);
            if (i % 16 < 10) for ([_]V{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } }) |e| {
                lean -= e * splat((layout.moss(p + e * splat(0.006), n) - layout.moss(p - e * splat(0.006), n)) / 0.012);
            };
            try w.put(stand(p + n * splat(thick), unit(n + V{ 0, 0.3, 0 } + (lean - n * splat(layout.dot(lean, n)))), w.turn(), if (i % 16 < 11) w.between(0.65, 1.35) else w.between(1, 2.4)));
        }
        const mesh = try w.app.addDetailMesh(name, .{ .minimum_px = if (kind == 0) 2 else 3 });
        try w.done(mesh);
    }
}

fn litter(w: *Strewer) !void {
    for ([_][]const u8{ "leaf_a", "leaf_b", "leaf_c", "leaf_d", "leaf_e", "leaf_f" }, [_]usize{ 260, 1500, 3400, 4600, 2600, 3000 }, 0..) |name, count, kind| {
        for (0..count) |i| {
            var p = if (i % 16 == 1) w.spot(layout.acorn[0], layout.acorn[2], 0.9) else w.spot(1.7, -0.9, if (i % 3 == 0) 15 else 4);
            if (std.math.hypot(p[0], p[2]) < 0.33 or std.math.hypot(p[0] - layout.acorn[0], p[2] - layout.acorn[2]) < 0.11) continue;
            if (w.random.float(f32) < 0.5 * mossy(p[0], p[2])) continue;
            if (layout.distance(p + V{ 0, 0.03, 0 }) < 0.01) continue;
            p[1] += w.between(0.002, 0.018);
            // The curled ones lie any way round, but not where they would hide its paws.
            const lean: f32 = if (kind < 4) 0.35 else 1.1;
            if (offPath(p[0], p[2]) < @as(f32, if (kind < 4) 0.075 else 0.12)) continue;
            try w.put(stand(p, unit(layout.normal(p) + V{ w.between(-lean, lean), 0, w.between(-lean, lean) }), w.turn(), w.between(0.65, 1.2)));
        }
        const mesh = try w.app.addDetailMesh(name, .{ .minimum_px = 3 });
        try w.done(mesh);
    }
    for ([_][]const u8{ "crumb_a", "crumb_b" }) |name| {
        for (0..1500) |_| {
            const p = w.spot(1.8, -1.0, 2.8);
            if (layout.distance(p + V{ 0, 0.03, 0 }) < 0.02 or mossy(p[0], p[2]) > 0.1) continue;
            try w.put(stand(p, w.up(0.1), w.turn(), w.between(0.5, 1.1)));
        }
        try w.done(try w.app.addDetailMesh(name, .{ .minimum_px = 3 }));
    }
}

fn plants(w: *Strewer) !void {
    // Ferns either side of the run and behind the acorn, where they frame it, then anywhere.
    const by_the_run = [_][3]f32{ .{ 1.25, -0.25, 0.9 }, .{ 1.0, -1.35, 0.95 }, .{ 2.4, -0.55, 1 }, .{ 3.75, -2.15, 0.85 }, .{ 3.6, -2.75, 1 }, .{ 2.65, -2.75, 0.9 }, .{ 3.9, -1.45, 1 }, .{ 0.75, 0.85, 1 }, .{ 0.5, -1.0, 0.8 }, .{ 4.6, -2.6, 1.2 }, .{ 1.9, 0.5, 1.1 }, .{ 2.0, -3.4, 1.2 } };
    for ([_][]const u8{ "fern_a", "fern_b" }, 0..) |name, kind| {
        for (by_the_run, 0..) |f, i| if (i % 2 == kind) try w.put(stand(onGround(f[0], f[1]) - V{ 0, 0.01, 0 }, w.up(0.12), w.turn(), f[2]));
        for (0..330) |_| {
            const p = w.spot(1.6, -0.8, 34);
            if (offPath(p[0], p[2]) < 1.1 or layout.distance(p + V{ 0, 0.06, 0 }) < 0.03) continue;
            try w.put(stand(p, w.up(0.15), w.turn(), w.between(0.8, 1.7)));
        }
        const mesh = try w.app.addDetailMesh(name, .{ .minimum_px = 2 });
        w.app.renderer.setWind(mesh, 0, .{ .flutter = 0.4 });
        try w.done(mesh);
    }
    const Plant = struct { name: []const u8, count: usize, reach: f32, clear: f32, scale: [2]f32 };
    for ([_]Plant{
        .{ .name = "sorrel", .count = 260, .reach = 3.6, .clear = 0.10, .scale = .{ 0.7, 1.25 } },
        .{ .name = "grass", .count = 700, .reach = 20, .clear = 0.9, .scale = .{ 0.4, 1.0 } },
        .{ .name = "stick", .count = 420, .reach = 8, .clear = 0.10, .scale = .{ 0.5, 1.6 } },
    }) |plant| {
        for (0..plant.count) |_| {
            const p = w.spot(1.9, -1.0, plant.reach);
            if (offPath(p[0], p[2]) < plant.clear or layout.distance(p + V{ 0, 0.06, 0 }) < 0.03) continue;
            try w.put(stand(p, w.up(0.15), w.turn(), w.between(plant.scale[0], plant.scale[1])));
        }
        const mesh = try w.app.addDetailMesh(plant.name, .{ .minimum_px = 2 });
        try w.done(mesh);
    }
    // Troops of little mushrooms, and a few grown ones.
    for ([_][4]f32{ .{ 1.0, -0.72, 13, 0.38 }, .{ 1.75, -0.85, 8, 0.42 }, .{ 3.3, -2.28, 9, 0.40 }, .{ 3.45, -1.8, 3, 1.0 }, .{ 0.6, 0.45, 7, 0.45 } }) |troop| {
        for (0..@intFromFloat(troop[2])) |_| {
            const p = w.spot(troop[0], troop[1], 0.11);
            try w.put(stand(p, w.up(0.22), w.turn(), troop[3] * w.between(0.6, 1.3)));
        }
    }
    const mesh = try w.app.addDetailMesh("mushroom", .{ .minimum_px = 2 });
    try w.done(mesh);
}

/// Acorns on the ground, and the hoard on the floor of the hollow.
fn hoard(w: *Strewer) !bagel.MeshId {
    for (0..60) |_| {
        const p = w.spot(1.6, -0.8, 4.5);
        if (layout.distance(p + V{ 0, 0.06, 0 }) < 0.03 or offPath(p[0], p[2]) < 0.05) continue;
        try w.put(stand(p + V{ 0, 0.014, 0 }, unit(V{ w.between(-1, 1), w.between(-0.2, 0.3), w.between(-1, 1) }), w.turn(), w.between(0.9, 1.1)));
    }
    for (0..42) |_| {
        const a = w.turn();
        const d = 0.10 * @sqrt(w.random.float(f32));
        var p: V = layout.hole.room + V{ d * @cos(a) - 0.03, 0, d * @sin(a) };
        while (layout.distance(p) > 0.009) p[1] -= 0.003;
        p[1] += 0.012 * w.random.float(f32);
        try w.put(stand(p, unit(V{ w.between(-1, 1), w.between(-0.3, 0.5), w.between(-1, 1) }), 0, w.between(0.9, 1.1)));
    }
    const mesh = try w.app.addDetailMesh("acorn", .{ .minimum_px = 2 });
    try w.done(mesh);
    for (0..170) |i| {
        const a = w.turn();
        const d = 0.15 * @sqrt(w.random.float(f32));
        var p: V = layout.hole.room + V{ d * @cos(a), 0, d * @sin(a) };
        while (layout.distance(p) > 0.002) p[1] -= 0.002;
        if (layout.normal(p)[1] > 0.5) try w.put(stand(p, layout.normal(p), w.turn(), w.between(0.6, if (i % 7 == 0) 2.6 else 1.3)));
    }
    try w.done(try w.app.addDetailMesh("crumb_c", .{ .minimum_px = 3 }));
    return mesh;
}
