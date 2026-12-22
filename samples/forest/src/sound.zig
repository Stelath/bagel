//! What the forest sounds like: the engine's open air (src/audio/nature.zig) told of this world's plants, ground and
//! streams, and the keys for its volume.
const std = @import("std");
const bagel = @import("bagel");
const nature = bagel.nature;
const lerp = std.math.lerp;

/// The brook in the gravel gully under the flowering bank (`gully` in tools/world/overlook.zig), too small for the
/// world's stream lines: x and z, downstream.
const brook = blk: {
    const heading = 290;
    const polar = [_][2]f32{ .{ 306, 15 }, .{ 285, 16 }, .{ 265, 17 }, .{ 248, 19 }, .{ 232, 24 }, .{ 222, 33 }, .{ 217, 47 }, .{ 214, 70 }, .{ 212, 104 } };
    var out: [polar.len][2]f32 = undefined;
    for (polar, &out) |p, *o| {
        const a = (p[0] + heading) * std.math.rad_per_deg;
        o.* = .{ 2600 + p[1] * @sin(a), -2700 - p[1] * @cos(a) };
    }
    break :blk out;
};

var forest: nature.Nature = undefined;

/// Reads what the sound needs of the world, which then owns it. `reference` for the world with the two clip places.
pub fn init(app: *bagel.App, w: *bagel.World, reference: bool) !void {
    const m = app.audio orelse return;
    const a = w.arena.allocator();
    const side: usize = w.index.texels;
    var maps: nature.Maps = .{ .side = side, .spacing = w.index.map_spacing };
    inline for (.{ .{ "grass", "ground_meadow" }, .{ "litter", "ground_litter" }, .{ "gravel", "ground_pebbles" }, .{ "rock", "ground_rock" }, .{ "shrubs", "density_shrub" }, .{ "flowers", "density_flowers" } }) |n| @field(maps, n[0]) = try w.readMap(a, n[1]);
    const shape = try w.readMap(app.allocator, "canopy_shape");
    defer app.allocator.free(shape);
    if (shape.len != 16 * side * side) return error.UnexpectedCanopy;
    const broadleaf = try w.readMap(app.allocator, "density_broadleaf");
    defer app.allocator.free(broadleaf);
    const conifer = try w.readMap(a, "density_conifer");
    const cover = try a.alloc(u8, side * side);
    const crowns = try a.alloc(u8, side * side);
    for (cover, crowns, conifer, broadleaf, 0..) |*c, *top, *share, broad, i| {
        c.* = bagel.world_format.canopyCover(shape, side, i);
        top.* = shape[8 * (i % side) + 16 * side * (i / side)];
        share.* = @intCast(@as(u32, share.*) * 255 / @max(@as(u32, share.*) + broad, 1));
    }
    maps.cover = cover;
    maps.conifer = conifer;
    maps.crowns = crowns;

    var runs = try nature.streams(a, w.stream);
    var pools: std.ArrayList(bagel.math.Vec3) = .empty;
    for (runs.items) |r| if (r.riffle < 0.02 and r.width > 3) try pools.append(a, r.at);
    if (reference) for (brook[0 .. brook.len - 1], brook[1..]) |p, q| {
        const length = std.math.hypot(q[0] - p[0], q[1] - p[1]);
        const parts: usize = @intFromFloat(@ceil(length / 3.5));
        for (0..parts) |i| {
            const t = (@as(f32, @floatFromInt(i)) + 0.5) / @as(f32, @floatFromInt(parts));
            const x = lerp(p[0], q[0], t);
            const z = lerp(p[1], q[1], t);
            // Steep and stony all the way down.
            try runs.append(a, .{ .at = .{ x, w.ground.height(x, z), z }, .strength = 7 * length / @as(f32, @floatFromInt(parts)), .riffle = 0.8 });
        }
    };
    forest = try .init(a, m, .{ .ground = w.ground, .maps = maps, .runs = runs.items, .pools = pools.items });
}

var mute_held = false;

/// Once a frame, after the camera has moved.
pub fn update(app: *bagel.App, walking: bool, dt: f32) void {
    const m = app.audio orelse return;
    const mute = app.input.held(.m);
    if (mute and !mute_held) m.muted.store(!m.muted.raw, .monotonic);
    mute_held = mute;
    const turn = 0.5 * dt * @as(f32, if (app.input.held(.up)) 1 else if (app.input.held(.down)) -1 else 0);
    if (turn != 0) m.volume.store(std.math.clamp(m.volume.raw + turn, 0, 1), .monotonic);
    forest.update(m, app.camera.position, app.camera.target, app.environment, walking, dt);
}
