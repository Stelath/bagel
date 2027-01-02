const std = @import("std");
const bagel = @import("bagel");
const nature = @import("nature");
const Footsteps = @import("footsteps").Footsteps;

pub const Frame = struct { x: f32, z: f32, yaw: f32 };

const Patch = struct { right: f32, ahead: f32, radius: f32, height: f32, conifer: bool = false };
const trees = [3][]const Patch{
    &.{ .{ .right = 62, .ahead = 90, .radius = 14, .height = 3 }, .{ .right = 58, .ahead = 130, .radius = 14, .height = 3 } },
    &.{.{ .right = 31, .ahead = 58, .radius = 4, .height = 7, .conifer = true }},
    &.{ .{ .right = 6, .ahead = 60, .radius = 24, .height = 12 }, .{ .right = 34, .ahead = 42, .radius = 16, .height = 14 }, .{ .right = 22, .ahead = 8, .radius = 13, .height = 15 }, .{ .right = -30, .ahead = 40, .radius = 14, .height = 12 }, .{ .right = -34, .ahead = 70, .radius = 14, .height = 16, .conifer = true }, .{ .right = -20, .ahead = -12, .radius = 16, .height = 14 } },
};
const flowers = [3][]const Patch{ &.{}, &.{ .{ .right = 2, .ahead = 12, .radius = 14, .height = 1 }, .{ .right = 16, .ahead = 24, .radius = 14, .height = 1 } }, &.{} };

var scene: bagel.audio.Scene = undefined;
var land: nature.Land = undefined;
var elements: nature.Elements = undefined;
var life: nature.Life = undefined;
var footsteps: Footsteps = undefined;
var rain: f32 = 0;

pub fn init(app: *bagel.App, w: *bagel.World, frames: [3]Frame) !void {
    const m = app.audio orelse return;
    const a = w.arena.allocator();
    footsteps = .{ .grid = w.index.grid(), .wet = wet };
    inline for (.{ .{ "grass", "ground_meadow" }, .{ "litter", "ground_litter" }, .{ "rock", "ground_rock" }, .{ "sand", "ground_sand" } }) |n| @field(footsteps, n[0]) = try w.readMap(a, n[1]);
    footsteps.flowers = try map(a, w, frames, flowers, false, .cover);
    var falls: std.ArrayList(nature.Fall) = .empty;
    if (app.extras().water.falls) |f| for (f.strands) |s| {
        const path = &s.paths[0];
        const foot = path.place(path.life);
        const flow = 7e-5 * @as(f32, @floatFromInt(s.drops)) / path.life;
        try falls.append(a, .{ .foot = foot, .height = path.steps[0].at[1] - foot[1], .flow = flow, .pool = 0.3 });
    };
    scene = .init(m, w.ground);
    land = .{
        .grid = footsteps.grid,
        .grass = footsteps.grass,
        .sand = footsteps.sand,
        .flowers = footsteps.flowers,
        .cover = try map(a, w, frames, trees, false, .cover),
        .conifer = try map(a, w, frames, trees, true, .cover),
        .crowns = try map(a, w, frames, trees, false, .height),
        .falls = falls.items,
        .shore = try nature.shores(a, w.ground, 0, 4),
    };
    elements = try .init(a, &land);
    life = .{ .land = &land, .species = &nature.birds.all };
}

fn wet(s: *const bagel.audio.Scene) bagel.audio.Wet {
    return land.wetness(s);
}

pub fn update(app: *bagel.App, sea: @import("water").Sea, dt: f32) void {
    const m = app.audio orelse return;
    if (app.input.pressed(.m)) m.muted.store(!m.muted.raw, .monotonic);
    land.sea = .{ .swell = sea.swell, .period = sea.period };
    rain = if (app.input.held(.r)) @min(60, @max(rain, 1) * @exp(0.13 * dt)) else if (rain < 0.1) 0 else rain * @exp(-0.4 * dt);
    if (rain > 12) {
        next_flash -= dt;
        if (next_flash < 0) {
            next_flash = 11;
            nature.thunder(&scene, app.camera.position + bagel.math.Vec3{ 30_000 / rain, 0, 600 });
        }
    }
    var conditions = app.conditions();
    conditions.rain = rain;
    scene.update(app.camera.position, app.camera.target, conditions, true, dt, .{ &elements, &footsteps, &life });
}
var next_flash: f32 = 2;

fn map(a: std.mem.Allocator, w: *const bagel.World, frames: [3]Frame, patches: [3][]const Patch, conifers: bool, comptime what: enum { cover, height }) ![]const u8 {
    const side: usize = w.index.texels;
    const out = try a.alloc(u8, side * side);
    for (out, 0..) |*o, i| {
        const x = w.ground.origin + w.index.map_spacing * @as(f32, @floatFromInt(i % side));
        const z = w.ground.origin + w.index.map_spacing * @as(f32, @floatFromInt(i / side));
        var most: f32 = 0;
        for (frames, patches) |f, list| for (list) |p| {
            if (conifers and !p.conifer) continue;
            const dx = x - f.x;
            const dz = z - f.z;
            const d = std.math.hypot(dz * @cos(f.yaw) - dx * @sin(f.yaw) - p.right, dx * @cos(f.yaw) + dz * @sin(f.yaw) - p.ahead);
            const share = std.math.clamp((p.radius - d) / 3 + 0.5, 0, 1);
            most = @max(most, if (what == .height) p.height / bagel.world_format.canopy_height_unit * share else 230 * share);
        };
        o.* = @intFromFloat(most);
    }
    return out;
}
