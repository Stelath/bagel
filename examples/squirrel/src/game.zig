//! An oak wood at a squirrel's height, after Daniel Zambrini's film "Squirrel View" (README.md). It clings to whatever
//! `layout.distance` says is solid: W runs, up a trunk as well, Space leaps, E takes an acorn and lays it down.

const std = @import("std");
const bagel = @import("bagel");
const layout = @import("layout.zig");
const Squirrel = @import("squirrel.zig");
const V = layout.V;
const splat = layout.splat;
const unit = layout.unit;
const cross = layout.cross;
const dot = layout.dot;

const View = struct { from: V, to: V };
/// `--view 0` and on, and keys 1 to 7.
const views = [_]View{
    .{ .from = layout.hole.room - V{ 0.07, -0.02, 0 }, .to = .{ 1, 6.61, -0.09 } }, // in the hollow, looking out
    .{ .from = .{ 0.75, 6.62, -0.02 }, .to = .{ 3, 6.62, -0.05 } }, // on the limb
    .{ .from = .{ 4.45, 6.86, 0.0 }, .to = .{ 6.6, 6.2, 0.05 } }, // at its end, before the leap
    .{ .from = .{ 7.4, 6.36, 0.0 }, .to = .{ 0, 6.6, 0 } }, // from the neighbour's limb, looking home
    .{ .from = .{ 2.75, 0.16, -2.35 }, .to = .{ layout.acorn[0], 0.02, layout.acorn[2] } }, // the acorn
    .{ .from = .{ 1.3, 0.14, 1.0 }, .to = .{ 0, 0.75, -0.3 } }, // the foot of the oak
    .{ .from = .{ -3.5, 1.7, 4.5 }, .to = .{ 4, 3.5, -2 } }, // the wood at a person's height
};

var me: Squirrel = .{ .at = views[0].from };
var yaw: f32 = 0;
var pitch: f32 = 0;
var shown: ?u32 = null;
var pressed: std.EnumSet(bagel.Key) = .empty;
var acorn: struct { id: bagel.InstanceId, at: V, carried: bool = false } = undefined;

const Falling = struct { id: bagel.InstanceId, from: V, phase: f32, drop: f32 };
var falling: [70]Falling = undefined;
var clock: f32 = 0;

const Wood = struct {
    app: *bagel.App,
    random: std.Random,

    fn add(w: Wood, mesh: bagel.MeshId, list: []const bagel.Instance) !void {
        try w.app.addInstances(mesh, list);
    }
    fn between(w: Wood, a: f32, b: f32) f32 {
        return a + (b - a) * w.random.float(f32);
    }
    /// A place on the ground `reach` metres round (`x`, `z`), denser to the middle.
    fn spot(w: Wood, x: f32, z: f32, reach: f32) V {
        const d = reach * w.random.float(f32);
        const turn = std.math.tau * w.random.float(f32);
        const p = [2]f32{ x + d * @cos(turn), z + d * @sin(turn) };
        return .{ p[0], layout.ground(p[0], p[1]), p[1] };
    }
};

/// Its y along `n`, then turned `turn` about it.
fn stand(p: V, n: V, turn: f32, scale: f32) bagel.Instance {
    const side = unit(cross(if (@abs(n[1]) < 0.9) V{ 0, 1, 0 } else V{ 1, 0, 0 }, n));
    const front = cross(side, n);
    const x = side * splat(@cos(turn)) + front * splat(@sin(turn));
    return frame(p, x, n, cross(x, n), scale);
}

/// The turn that brings the axes to `x`, `y` and `z`, as Shepperd's quaternion.
fn frame(p: V, x: V, y: V, z: V, scale: f32) bagel.Instance {
    const t = x[0] + y[1] + z[2];
    var q: [4]f32 = undefined;
    if (t > 0) {
        q = .{ y[2] - z[1], z[0] - x[2], x[1] - y[0], 1 + t };
    } else if (x[0] > y[1] and x[0] > z[2]) {
        q = .{ 1 + x[0] - y[1] - z[2], x[1] + y[0], z[0] + x[2], y[2] - z[1] };
    } else if (y[1] > z[2]) {
        q = .{ x[1] + y[0], 1 + y[1] - x[0] - z[2], y[2] + z[1], z[0] - x[2] };
    } else {
        q = .{ z[0] + x[2], y[2] + z[1], 1 + z[2] - x[0] - y[1], x[1] - y[0] };
    }
    const size = @sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    for (&q) |*v| v.* /= size;
    return .{ .position = p, .scale = scale, .rotation = q };
}

pub fn init(app: *bagel.App) !void {
    const a = app.allocator;
    var seed: std.Random.DefaultPrng = .init(11);
    const w: Wood = .{ .app = app, .random = seed.random() };
    const still: bagel.Instance = .{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } };
    // Light goes through a blade.
    const blade: bagel.Finish = .{ .skin = .{ 0.10, 0.16, 0.02 }, .skin_depth = 0.01 };
    // The wood itself keeps still, or it would move under the squirrel's feet.
    const leaves_sway: bagel.WindResponse = .{ .flutter = 0.8 };
    const rough: bagel.Finish = .{ .vary = 1.1 };
    for ([_][]const u8{ "home", "room", "limb", "landing", "floor", "log" }) |name| {
        // The engine gathers indirect light in cells a metre wide: what is smaller would darken all around it.
        const large = std.mem.eql(u8, name, "home") or std.mem.eql(u8, name, "floor");
        const mesh = if (large) try app.addBakedMesh(name) else try app.addDetailMesh(name, .{});
        if (std.mem.eql(u8, name, "home")) app.renderer.setWind(mesh, 1, leaves_sway);
        if (!std.mem.eql(u8, name, "room")) try app.setFinish(mesh, 0, rough);
        try w.add(mesh, &.{still});
    }
    var list: std.ArrayList(bagel.Instance) = .empty;
    defer list.deinit(a);
    for ([_][]const u8{ "oak_a", "oak_b", "oak_c" }, 0..) |name, kind| {
        list.clearRetainingCapacity();
        for (layout.trees) |t| if (t.kind == kind) try list.append(a, .{
            .position = .{ t.x, layout.ground(t.x, t.z), t.z },
            .scale = t.scale,
            .rotation = .{ 0, @sin(t.turn / 2), 0, @cos(t.turn / 2) },
        });
        const mesh = try app.addBakedMesh(name);
        app.renderer.setWind(mesh, 1, leaves_sway);
        try w.add(mesh, list.items);
    }
    // Leafy shoots along the limbs, out to the sides and up.
    for ([_][]const u8{ "twig_a", "twig_b", "twig_c" }) |name| {
        list.clearRetainingCapacity();
        for (0..16) |i| {
            const home = i % 2 == 0;
            const s = if (home) w.between(1.2, 4.8) else w.between(0.05, 2.6);
            const p = if (home) layout.limb(s) else layout.landing(s);
            const r = if (home) layout.limbRadius(s) else layout.landingRadius(s);
            const side: f32 = if (w.random.boolean()) 1 else -1;
            const out = unit(V{ if (home) 0.5 else -0.5, w.between(-0.15, 0.5), side });
            const n = unit(cross(cross(out, .{ 0, 1, 0 }), out));
            try list.append(a, frame(p + out * splat(0.8 * r), cross(n, out), n, out, w.between(0.8, 1.3)));
        }
        const mesh = try app.addDetailMesh(name, .{});
        app.renderer.setWind(mesh, 0, leaves_sway);
        try w.add(mesh, list.items);
    }
    // Moss: on the tops of the limbs and the log, and in cushions round the roots.
    for ([_][]const u8{ "tuft_a", "tuft_b" }) |name| {
        list.clearRetainingCapacity();
        for (0..5200) |i| {
            var p: V = undefined;
            switch (i % 8) {
                0...3 => {
                    const s = w.between(0.3, 4.4);
                    p = layout.limb(s) + V{ 0, 0.09, 1.1 * layout.limbRadius(s) * (w.random.float(f32) + w.random.float(f32) - 1) };
                },
                4, 5 => {
                    const s = w.between(1, layout.landing_length);
                    p = layout.landing(s) + V{ 0, 0.09, 1.1 * layout.landingRadius(s) * (w.random.float(f32) + w.random.float(f32) - 1) };
                },
                6 => p = layout.log.from + (layout.log.to - layout.log.from) * splat(w.random.float(f32)) + V{ 0.09 * (2 * w.random.float(f32) - 1), 0.16, 0.09 * (2 * w.random.float(f32) - 1) },
                else => {
                    const turn = std.math.tau * w.random.float(f32);
                    const y = 0.45 * w.random.float(f32) * w.random.float(f32);
                    const r = layout.radius(y, turn) + 0.06;
                    p = V{ r * @cos(turn), y + 0.02, r * @sin(turn) };
                },
            }
            // Down onto the wood.
            for (0..6) |_| p -= layout.normal(p) * splat(layout.distance(p));
            const n = layout.normal(p);
            try list.append(a, stand(p + n * splat(0.002), unit(n + V{ 0, 0.5, 0 }), std.math.tau * w.random.float(f32), w.between(0.7, 1.5)));
        }
        const mesh = try app.addDetailMesh(name, .{ .minimum_px = 2 });
        try app.setFinish(mesh, 0, blade);
        try w.add(mesh, list.items);
    }
    for ([_][]const u8{ "leaf_a", "leaf_b", "leaf_c", "leaf_d" }, [_]usize{ 400, 2600, 5200, 7000 }) |name, count| {
        list.clearRetainingCapacity();
        for (0..count) |i| {
            var p = w.spot(1.6, -0.6, if (i % 3 == 0) 14 else 5);
            const out = @sqrt(p[0] * p[0] + p[2] * p[2]);
            if (out < 0.33 or std.math.hypot(p[0] - layout.acorn[0], p[2] - layout.acorn[2]) < 0.07) continue;
            if (layout.distance(p + V{ 0, 0.03, 0 }) < 0.01) continue;
            p[1] += w.between(0.004, 0.02);
            const n = unit(layout.normal(p) + V{ w.between(-0.25, 0.25), 0, w.between(-0.25, 0.25) });
            try list.append(a, stand(p, n, std.math.tau * w.random.float(f32), w.between(0.7, 1.15)));
        }
        try w.add(try app.addDetailMesh(name, .{ .minimum_px = 3 }), list.items);
    }
    for (falling[0..], 0..) |*f, i| {
        f.* = .{ .id = try app.addInstance(try leafMesh(app, i), still), .from = .{ w.between(-3, 11), 0, w.between(-4, 4) }, .phase = w.random.float(f32), .drop = w.between(0.35, 0.8) };
    }
    const Plant = struct { name: []const u8, count: usize, reach: f32, clear: f32, scale: [2]f32 };
    for ([_]Plant{
        .{ .name = "fern", .count = 260, .reach = 26, .clear = 0.9, .scale = .{ 0.7, 1.5 } },
        .{ .name = "grass", .count = 1100, .reach = 18, .clear = 0.4, .scale = .{ 0.5, 1.1 } },
        .{ .name = "stick", .count = 420, .reach = 8, .clear = 0.35, .scale = .{ 0.5, 1.6 } },
        .{ .name = "mushroom", .count = 46, .reach = 3.4, .clear = 0.05, .scale = .{ 0.5, 1.3 } },
        .{ .name = "acorn", .count = 60, .reach = 4.5, .clear = 0.05, .scale = .{ 0.9, 1.1 } },
    }) |plant| {
        list.clearRetainingCapacity();
        const acorns = std.mem.eql(u8, plant.name, "acorn");
        for (0..plant.count) |_| {
            var p = w.spot(1.6, -0.8, plant.reach);
            if (layout.distance(p + V{ 0, 0.06, 0 }) < 0.03) continue;
            // Nothing tall in the way to the acorn.
            if (plant.clear > 0.5 and p[0] > -0.5 and p[0] < 5 and p[2] > -3.2 and p[2] < 1.2) continue;
            const n: V = if (acorns) unit(V{ w.between(-1, 1), w.between(-0.2, 0.3), w.between(-1, 1) }) else unit(V{ w.between(-0.2, 0.2), 1, w.between(-0.2, 0.2) });
            if (acorns) p[1] += 0.014;
            try list.append(a, stand(p, n, std.math.tau * w.random.float(f32), w.between(plant.scale[0], plant.scale[1])));
        }
        const mesh = try app.addDetailMesh(plant.name, .{ .minimum_px = 2 });
        if (acorns) {
            // The hoard, on the floor of the hollow, and the one to fetch.
            try app.setFinish(mesh, 0, .{ .coat = 0.35, .coat_roughness = 0.28 });
            for (0..42) |_| {
                const turn = std.math.tau * w.random.float(f32);
                const d = 0.10 * @sqrt(w.random.float(f32));
                var p: V = layout.hole.room + V{ d * @cos(turn) - 0.03, 0, d * @sin(turn) };
                while (layout.distance(p) > 0.009) p[1] -= 0.003;
                p[1] += 0.012 * w.random.float(f32);
                try list.append(a, stand(p, unit(V{ w.between(-1, 1), w.between(-0.3, 0.5), w.between(-1, 1) }), 0, w.between(0.9, 1.1)));
            }
            const p = layout.acorn;
            acorn = .{ .id = try app.addInstance(mesh, still), .at = .{ p[0], layout.ground(p[0], p[2]) + 0.022, p[2] } };
        }
        if (std.mem.eql(u8, plant.name, "grass")) try app.setFinish(mesh, 0, blade);
        if (std.mem.eql(u8, plant.name, "mushroom")) {
            const flesh: bagel.Finish = .{ .skin = .{ 0.5, 0.3, 0.16 }, .skin_depth = 0.03, .coat = 0.5, .coat_roughness = 0.3 };
            try app.setFinish(mesh, 0, flesh);
            try app.setFinish(mesh, 1, flesh);
        }
        try w.add(mesh, list.items);
    }
    // Dew on the moss of the limb and the log.
    list.clearRetainingCapacity();
    for (0..46) |i| {
        const s = w.between(0.5, 4.3);
        var p = if (i % 3 != 0) layout.limb(s) + V{ 0, 0.1, w.between(-0.04, 0.04) } else layout.log.from + (layout.log.to - layout.log.from) * splat(w.random.float(f32)) + V{ w.between(-0.06, 0.06), 0.17, 0 };
        for (0..6) |_| p -= layout.normal(p) * splat(layout.distance(p));
        try list.append(a, .{ .position = p + layout.normal(p) * splat(0.012), .scale = w.between(0.0016, 0.0038), .rotation = .{ 0, 0, 0, 1 } });
    }
    try app.addBakedGlass("drop", .{ .colour = @splat(0.99), .thickness = 2, .refraction = 1.33, .round = true }, list.items);

    const e = &app.environment;
    e.latitude = 48;
    e.day_of_year = 262;
    e.time_of_day = 9.4;
    e.foliage_variation = 0.2;
    e.ground_albedo = .{ 0.12, 0.10, 0.06 };
    e.weather.fog_density = 0.007;
    e.weather.fog_falloff = 25;
    e.weather.fog_shadow_range = 40;
    e.weather.wind_speed = 2;
    e.tone_curve = .agx_contrast;
    // The shade of a wood is lit by its leaves, not the blue sky alone.
    e.grade.white = .{ 1.08, 1.0, 0.84 };
    e.follow_scene = 0.95;
    e.exposure_compensation = 1.7;
    e.exposure = e.meteredExposure();
    app.camera.near = 0.006;
    app.camera.fov_y = 1.2;
    app.setEffects(.{ .fine_casters = true });
    look(views[0]);
}

var leaves: [2]?bagel.MeshId = .{ null, null };
fn leafMesh(app: *bagel.App, i: usize) !bagel.MeshId {
    const k = i % 2;
    if (leaves[k] == null) leaves[k] = try app.addDetailMesh(if (k == 0) "leaf_b" else "leaf_c", .{});
    return leaves[k].?;
}

fn look(v: View) void {
    me = .{ .at = v.from, .up = layout.normal(v.from) };
    const way = unit(v.to - v.from);
    yaw = std.math.atan2(way[2], way[0]);
    pitch = std.math.asin(way[1]);
}

fn once(in: *const bagel.Input, key: bagel.Key) bool {
    const now = in.held(key);
    defer pressed.setPresent(key, now);
    return now and !pressed.contains(key);
}

pub fn update(app: *bagel.App, dt0: f32) !void {
    const dt = @min(dt0, 0.05);
    const in = &app.input;
    clock += dt;
    if (app.bench_view) |v| {
        if (v >= views.len) return error.InvalidView;
        if (shown != v) look(views[v]);
        shown = v;
    } else {
        for ([_]bagel.Key{ .@"1", .@"2", .@"3", .@"4", .@"5", .@"6", .@"7" }, views) |key, v| if (once(in, key)) {
            look(v);
            app.cameraCut();
        };
        if (in.held(.left)) app.environment.time_of_day = @max(5, app.environment.time_of_day - dt);
        if (in.held(.right)) app.environment.time_of_day = @min(20, app.environment.time_of_day + dt);
        app.environment.exposure = app.environment.meteredExposure();
        if (in.buttonHeld(.right)) {
            yaw += in.mouse_delta[0] * 0.003;
            pitch = std.math.clamp(pitch - in.mouse_delta[1] * 0.003, -1.45, 1.45);
        }
    }
    const ahead: V = .{ @cos(pitch) * @cos(yaw), @sin(pitch), @cos(pitch) * @sin(yaw) };
    const side = unit(cross(ahead, .{ 0, 1, 0 }));
    if (app.bench_view == null) {
        var want: V = @splat(0);
        if (in.held(.w)) want += ahead;
        if (in.held(.s)) want -= ahead;
        if (in.held(.d)) want += side;
        if (in.held(.a)) want -= side;
        if (once(in, .space)) me.leap(ahead);
        me.move(want, if (in.held(.left_shift)) 2.2 else 1, dt);
    }
    const at = if (app.bench_view == null) me.head() else me.at;
    app.camera.position = at;
    app.camera.target = app.camera.position + ahead * splat(16);

    if (once(in, .e)) {
        if (acorn.carried) {
            acorn.carried = false;
            acorn.at = at + ahead * splat(0.05);
            // It rolls to where it lies.
            for (0..400) |_| {
                if (layout.distance(acorn.at) < 0.01) break;
                acorn.at[1] -= 0.004;
            }
            for (0..20) |_| acorn.at += layout.normal(acorn.at) * splat(0.01 - layout.distance(acorn.at));
        } else if (layout.length(acorn.at - at) < 0.6) acorn.carried = true;
    }
    if (acorn.carried) {
        const over = cross(side, ahead);
        acorn.at = at + ahead * splat(0.052) - over * splat(0.026);
        try app.updateInstance(acorn.id, frame(acorn.at - side * splat(0.012), over, side, cross(over, side), 1));
    } else try app.updateInstance(acorn.id, stand(acorn.at - V{ 0.012, 0.005, 0 }, unit(.{ 0.9, 0.12, 0.35 }), 0, 1));

    for (&falling) |*f| {
        // Round and round from the crowns to the ground, rocking as it goes.
        const height: f32 = 9.5;
        const t = @mod(f.phase + clock * f.drop / height, 1);
        const rock = 2.4 * clock + 40 * f.phase;
        const x = f.from[0] + 0.25 * @sin(rock) + 1.4 * t;
        const z = f.from[2] + 0.25 * @cos(0.8 * rock);
        const n = unit(V{ 0.8 * @cos(rock), 1, 0.7 * @sin(0.8 * rock) });
        try app.updateInstance(f.id, stand(.{ x, layout.ground(x, z) + 0.01 + height * (1 - t), z }, n, 1.7 * clock + 9 * f.phase, 0.9));
    }
}
