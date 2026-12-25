//! What stands in the garden: the models tools/import.py made of the film's, each where that put it, or without them
//! the floor plan in plain boxes.
const std = @import("std");
const bagel = @import("bagel");
const math = bagel.math;
const film = @import("film.zig");

const upright: math.Quat = .{ 0, 0, 0, 1 };
/// By the importer: for each mesh the length of its name, its name, how many of it there are and their `bagel.Instance`s.
const placed = @embedFile("placed");
/// By the importer: how many panes there are, the door's last, each as 16 numbers in the order of `bagel.Pane`, then the map of their dirt.
const panes = @embedFile("panes");
var door_pane: struct { i: usize, rest: bagel.Pane } = undefined;

const Part = struct { id: bagel.InstanceId, rest: bagel.Instance };
var leaf: ?Part = null;
var levers: [2]?Part = @splat(null);
var swung = [2]f32{ -1, -1 };
/// The man as he is in a frame of the film, put out of sight under the ground but about that time. On his feet
/// he keeps under his own eyes, which stand over him so in `frame`: they would pass through his hips on their way there.
const Pose = struct { name: []const u8, frame: ?f32 = null, from: f32, to: f32, part: ?Part = null, shown: bool = true };
var poses = [_]Pose{ .{ .name = "body_18", .from = 0, .to = 2.5 }, .{ .name = "body_603", .frame = 603, .from = 19, .to = 22.2 } };

/// Whether the build found any of the models.
pub fn present() bool {
    return bagel.mesh_names.len > 0;
}

/// Height of what is walked on: the floor, the step down to the patio, the lawn.
pub fn floor(x: f32, z: f32) f32 {
    if (z > 0 and z < 8.2 and x > -4 and x < 5) return 0;
    return if (z > -3.6 and @abs(x) < 8) -0.15 else -0.19;
}

pub fn build(app: *bagel.App) !void {
    if (comptime !present()) return boxes(app);
    var at: usize = 0;
    while (at < placed.len) {
        const length = placed[at];
        const name = placed[at + 1 ..][0..length];
        at += 1 + length;
        const count = std.mem.readInt(u32, placed[at..][0..4], .little);
        at += 4;
        const bytes = placed[at..][0 .. count * @sizeOf(bagel.Instance)];
        at += bytes.len;
        // Placed, but its file was not there when the build was configured.
        for (bagel.mesh_names) |known| {
            if (std.mem.eql(u8, known, name)) break;
        } else continue;
        const instances = try app.allocator.alloc(bagel.Instance, count);
        defer app.allocator.free(instances);
        @memcpy(std.mem.sliceAsBytes(instances), bytes);
        const look = Look.of(name);
        const mesh = if (look.voxels) try app.addBakedMesh(name) else try app.addDetailMesh(name, .{ .minimum_px = look.minimum_px });
        if (look.voxels and !look.far) app.renderer.setSwitch(mesh, -1);
        if (look.wind) |w| for (app.renderer.baked.items[app.renderer.meshes.items[mesh].baked].materials, 0..) |m, i| {
            app.renderer.setWind(mesh, @intCast(i), if (m.alpha_cutoff != 0 or m.two_sided != 0) w[1] else w[0]);
        };
        const part = for (&poses) |*p| {
            if (std.mem.eql(u8, name, p.name)) break &p.part;
        } else if (std.mem.eql(u8, name, "door_leaf")) &leaf else if (std.mem.eql(u8, name, "door_lever_in")) &levers[0] else if (std.mem.eql(u8, name, "door_lever_out")) &levers[1] else {
            try app.addInstances(mesh, instances);
            continue;
        };
        part.* = .{ .id = try app.addInstance(mesh, instances[0]), .rest = instances[0] };
    }
    const count = std.mem.readInt(u32, panes[0..4], .little);
    const list = try app.allocator.alloc(bagel.Pane, count);
    defer app.allocator.free(list);
    for (list, 0..) |*p, i| {
        var v: [16]f32 = undefined;
        @memcpy(std.mem.asBytes(&v), panes[4 + 64 * i ..][0..64]);
        p.* = .{ .corner = v[0..3].*, .across = v[3..6].*, .up = v[6..9].*, .sheets = v[9], .map = v[10..14].*, .dirt = v[14], .screen = v[15] };
    }
    try app.drawPanes(list, panes[4 + 64 * count ..]);
    door_pane = .{ .i = count - 1, .rest = list[count - 1] };
}

/// How a model is drawn, by the start of its name.
const Look = struct {
    prefix: []const u8,
    /// Whether it dims and colours the bounced light; the renderer has room for a score of such models.
    voxels: bool = false,
    /// Whether those voxels are also drawn in its place once it is small.
    far: bool = false,
    minimum_px: f32 = 0,
    /// Of what is solid, then of leaves.
    wind: ?[2]bagel.WindResponse = null,

    const still: bagel.WindResponse = .{};
    const looks = [_]Look{
        .{ .prefix = "shell_crumbs" },
        .{ .prefix = "shell_", .voxels = true },
        .{ .prefix = "out_walls", .voxels = true },
        .{ .prefix = "out_siding", .voxels = true },
        .{ .prefix = "out_roof", .voxels = true },
        .{ .prefix = "yard_fence", .voxels = true },
        .{ .prefix = "yard_shed", .voxels = true },
        .{ .prefix = "tree_leaf", .wind = .{ still, .{ .flutter = 0.6 } } },
        .{ .prefix = "tree_", .voxels = true },
        // Shoots hang from a tree that stands still, so they only stir about where they grow.
        .{ .prefix = "trees_", .minimum_px = 2, .wind = .{ .{ .branch = 0.4 }, .{ .branch = 0.4, .flutter = 0.7 } } },
        .{ .prefix = "lawn_p_", .minimum_px = 4, .wind = .{ still, .{ .bend = 150, .branch = 0.3 } } },
        .{ .prefix = "lawn_trees", .minimum_px = 3 },
        .{ .prefix = "live_sofa", .voxels = true },
        .{ .prefix = "live_chair", .voxels = true },
        .{ .prefix = "live_things", .voxels = true },
        .{ .prefix = "cook_units", .voxels = true },
        .{ .prefix = "cook_table", .voxels = true },
        .{ .prefix = "plants_t_", .minimum_px = 3 },
        .{ .prefix = "plants_chip", .minimum_px = 3 },
        .{ .prefix = "plants_", .wind = .{ .{ .bend = 12, .branch = 0.5 }, .{ .bend = 12, .branch = 0.5, .flutter = 0.5 } } },
        .{ .prefix = "exterior_", .minimum_px = 3 },
        .{ .prefix = "horizon_lod", .voxels = true, .far = true },
        .{ .prefix = "horizon_", .wind = .{ .{ .bend = 0.5, .branch = 0.5 }, .{ .bend = 0.5, .branch = 0.5, .flutter = 0.5 } } },
    };

    fn of(name: []const u8) Look {
        for (looks) |l| if (std.mem.startsWith(u8, name, l.prefix)) return l;
        return .{ .prefix = "" };
    }
};

/// Shows the man if he is in sight `time` seconds into the film; null for no film.
pub fn pose(app: *bagel.App, time: ?f32) !void {
    for (&poses) |*p| if (p.part) |part| {
        const shown = if (time) |t| t >= p.from and t < p.to else false;
        if (shown == p.shown and (!shown or p.frame == null)) continue;
        p.shown = shown;
        var now = part.rest;
        if (!shown) now.position[1] -= 50 else if (p.frame) |frame| {
            const eye = film.at(time.?).eye;
            const then = film.at(frame / film.rate).eye;
            now.position[0] += eye[0] - then[0];
            now.position[2] += eye[2] - then[2];
        }
        try app.updateInstance(part.id, now);
    };
}

/// Turns the door `angle` radians into the room, its lever `press` radians down.
pub fn swing(app: *bagel.App, angle: f32, press: f32) !void {
    const l = leaf orelse return;
    // The film's door never quite stands still, and each move has the light about it worked out again.
    if (@abs(swung[0] - angle) < 1e-3 and @abs(swung[1] - press) < 1e-3) return;
    swung = .{ angle, press };
    const turn = math.axisAngle(.{ 0, 1, 0 }, angle);
    var now = l.rest;
    now.rotation = quat(turn, l.rest.rotation);
    try app.updateInstance(l.id, now);
    const hinge: math.Vec3 = l.rest.position;
    var pane = door_pane.rest;
    pane.corner = hinge + math.rotate(turn, pane.corner - hinge);
    pane.across = math.rotate(turn, pane.across);
    app.setPane(door_pane.i, pane);
    for (levers) |lever| if (lever) |part| {
        now = part.rest;
        now.position = hinge + math.rotate(turn, @as(math.Vec3, part.rest.position) - hinge);
        now.rotation = quat(turn, quat(math.axisAngle(.{ 0, 0, 1 }, -press), part.rest.rotation));
        try app.updateInstance(part.id, now);
    };
}

/// The turn `b`, then `a`.
fn quat(a: [4]f32, b: [4]f32) [4]f32 {
    return .{
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
    };
}

/// The floor plan: a room with a door and two windows on a patio, a fenced lawn, a shed and two trees.
fn boxes(app: *bagel.App) !void {
    const wall = [3]f32{ 0.72, 0.70, 0.66 };
    const wood = [3]f32{ 0.33, 0.20, 0.12 };
    const fence = [3]f32{ 0.30, 0.24, 0.18 };
    const leaves = [3]f32{ 0.08, 0.16, 0.04 };
    // Each from its least corner to its greatest: x to the right of the door, y up, z into the house.
    for ([_]struct { [3]f32, [3]f32, [3]f32 }{
        .{ .{ -3.6, -0.3, 0 }, .{ 4.4, 0, 5.66 }, wood },
        .{ .{ -4.1, 2.55, -0.5 }, .{ 4.9, 2.8, 6.2 }, wall },
        .{ .{ -3.75, 0, 0 }, .{ -3.6, 2.55, 5.8 }, wall },
        .{ .{ 4.4, 0, 0 }, .{ 4.55, 2.55, 5.8 }, wall },
        .{ .{ -3.6, 0, 5.66 }, .{ 4.4, 2.55, 5.8 }, wall },
        // The wall to the garden, about the window, the door and the kitchen's window.
        .{ .{ -3.6, 0, 0 }, .{ -3.15, 2.55, 0.16 }, wall },
        .{ .{ -3.15, 0, 0 }, .{ -1.45, 0.62, 0.16 }, wall },
        .{ .{ -3.15, 2.05, 0 }, .{ -1.45, 2.55, 0.16 }, wall },
        .{ .{ -1.45, 0, 0 }, .{ -0.455, 2.55, 0.16 }, wall },
        .{ .{ -0.455, 2.03, 0 }, .{ 0.455, 2.55, 0.16 }, wall },
        .{ .{ 0.455, 0, 0 }, .{ 2.45, 2.55, 0.16 }, wall },
        .{ .{ 2.45, 0, 0 }, .{ 3.65, 1.08, 0.16 }, wall },
        .{ .{ 2.45, 2.05, 0 }, .{ 3.65, 2.55, 0.16 }, wall },
        .{ .{ 3.65, 0, 0 }, .{ 4.4, 2.55, 0.16 }, wall },
        // Sofa, table, armchair, counter.
        .{ .{ -3.5, 0, 1.6 }, .{ -2.6, 0.75, 3.6 }, .{ 0.4, 0.36, 0.28 } },
        .{ .{ -2.3, 0.36, 2.2 }, .{ -1.8, 0.42, 3.2 }, wood },
        .{ .{ -2.15, 0, 4.2 }, .{ -1.35, 0.43, 4.8 }, .{ 0.2, 0.22, 0.1 } },
        .{ .{ 1.75, 0, 0.16 }, .{ 4.4, 0.91, 0.78 }, wood },
        // Outside.
        .{ .{ -4, -0.45, -3.6 }, .{ 4, -0.15, 0 }, .{ 0.5, 0.49, 0.46 } },
        .{ .{ -8.05, -0.3, -17 }, .{ -8, 1.63, 0 }, fence },
        .{ .{ 8, -0.3, -17 }, .{ 8.05, 1.63, 0 }, fence },
        .{ .{ -8, -0.3, -17.05 }, .{ 8, 1.63, -17 }, fence },
        .{ .{ 5.1, -0.3, -15.85 }, .{ 7.5, 2.1, -13.95 }, .{ 0.35, 0.4, 0.42 } },
        .{ .{ -4.36, -0.3, -10.66 }, .{ -4.04, 4, -10.34 }, wood },
        .{ .{ -7, 2.8, -13.2 }, .{ -1.4, 8, -7.8 }, leaves },
        .{ .{ 2.5, -0.3, -14.8 }, .{ 2.7, 2.4, -14.6 }, wood },
        .{ .{ 1.1, 1.8, -16.2 }, .{ 4.1, 4.8, -13.2 }, leaves },
    }) |b| {
        const lo: math.Vec3 = b[0];
        const hi: math.Vec3 = b[1];
        var vertices: [bagel.shapes.box.vertices.len]bagel.Vertex = undefined;
        for (&vertices, bagel.shapes.box.vertices) |*v, from| v.* = .{ .position = (@as(math.Vec3, from.position) + splat(0.5)) * (hi - lo) + lo, .normal = from.normal };
        try app.addInstances(try app.addMesh(.{ .vertices = &vertices, .indices = bagel.shapes.box.indices, .color = b[2] }), &.{.{ .position = @splat(0), .scale = 1, .rotation = upright }});
    }
}

fn splat(x: f32) math.Vec3 {
    return @splat(x);
}
