const std = @import("std");
const bagel = @import("bagel");
const nature = @import("nature");
const Footsteps = @import("footsteps").Footsteps;
const lerp = std.math.lerp;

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

var scene: bagel.audio.Scene = undefined;
var land: nature.Land = undefined;
var elements: nature.Elements = undefined;
var life: nature.Life = undefined;
var footsteps: Footsteps = undefined;

pub fn init(app: *bagel.App, w: *bagel.World, reference: bool) !void {
    const m = app.audio orelse return;
    const a = w.arena.allocator();
    const side: usize = w.index.texels;
    footsteps = .{ .grid = w.index.grid(), .wet = wet };
    inline for (.{ .{ "grass", "ground_meadow" }, .{ "litter", "ground_litter" }, .{ "gravel", "ground_pebbles" }, .{ "rock", "ground_rock" }, .{ "shrubs", "density_shrub" }, .{ "flowers", "density_flowers" } }) |n| @field(footsteps, n[0]) = try w.readMap(a, n[1]);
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
            try runs.append(a, .{ .at = .{ x, w.ground.height(x, z), z }, .strength = 7 * length / @as(f32, @floatFromInt(parts)), .riffle = 0.8 });
        }
    };
    scene = .init(m, w.ground);
    land = .{ .grid = footsteps.grid, .grass = footsteps.grass, .flowers = footsteps.flowers, .cover = cover, .conifer = conifer, .crowns = crowns, .runs = runs.items };
    elements = try .init(a, &land);
    life = .{ .land = &land, .pools = pools.items };
}

fn wet(s: *const bagel.audio.Scene) bagel.audio.Wet {
    return land.wetness(s);
}

pub fn update(app: *bagel.App, walking: bool, dt: f32) void {
    const m = app.audio orelse return;
    if (app.input.pressed(.m)) m.muted.store(!m.muted.raw, .monotonic);
    const turn = 0.5 * dt * @as(f32, if (app.input.held(.up)) 1 else if (app.input.held(.down)) -1 else 0);
    if (turn != 0) m.volume.store(std.math.clamp(m.volume.raw + turn, 0, 1), .monotonic);
    scene.update(app.camera.position, app.camera.target, app.conditions(), walking, dt, .{ &elements, &footsteps, &life });
}
