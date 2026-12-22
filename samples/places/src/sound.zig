//! What the three places sound like: the engine's open air (src/audio/nature.zig) told of the ground, the sea's edge, the
//! strands of the falls, and the trees and flowers each view shows.
const std = @import("std");
const bagel = @import("bagel");
const nature = bagel.nature;

/// Where a view's camera stands and looks, as its site's frame in tools/sites.
pub const Frame = struct { x: f32, z: f32, yaw: f32 };

/// Metres right of a frame's camera and ahead of it, and across, of what stands there: a wood or bushes so high, or
/// tall flowers.
const Patch = struct { right: f32, ahead: f32, radius: f32, height: f32, conifer: bool = false };
const trees = [3][]const Patch{
    // The scrub on the dune, too low for a bird to be heard from but not for the wind.
    &.{ .{ .right = 62, .ahead = 90, .radius = 14, .height = 3 }, .{ .right = 58, .ahead = 130, .radius = 14, .height = 3 } },
    &.{.{ .right = 31, .ahead = 58, .radius = 4, .height = 7, .conifer = true }},
    // Round the glade and along the top of the cliff.
    &.{ .{ .right = 6, .ahead = 60, .radius = 24, .height = 12 }, .{ .right = 34, .ahead = 42, .radius = 16, .height = 14 }, .{ .right = 22, .ahead = 8, .radius = 13, .height = 15 }, .{ .right = -30, .ahead = 40, .radius = 14, .height = 12 }, .{ .right = -34, .ahead = 70, .radius = 14, .height = 16, .conifer = true }, .{ .right = -20, .ahead = -12, .radius = 16, .height = 14 } },
};
const flowers = [3][]const Patch{ &.{}, &.{ .{ .right = 2, .ahead = 12, .radius = 14, .height = 1 }, .{ .right = 16, .ahead = 24, .radius = 14, .height = 1 } }, &.{} };

/// The waves that run in at each view: metres high and seconds apart. Those of the sea that is drawn.
/// shortcut: written twice; take them from the views' own sea once it is drawn.
const seas = [3]nature.Sea{ .{ .swell = 0.22, .period = 4.6 }, .{ .swell = 0.05, .period = 5 }, .{ .swell = 0.05, .period = 5 } };

pub var air: nature.Nature = undefined;

pub fn init(app: *bagel.App, w: *bagel.World, frames: [3]Frame) !void {
    const m = app.audio orelse return;
    const a = w.arena.allocator();
    const side: usize = w.index.texels;
    var maps: nature.Maps = .{ .side = side, .spacing = w.index.map_spacing };
    inline for (.{ .{ "grass", "ground_meadow" }, .{ "litter", "ground_litter" }, .{ "rock", "ground_rock" }, .{ "sand", "ground_sand" } }) |n| @field(maps, n[0]) = try w.readMap(a, n[1]);
    const cover = try map(a, w, frames, trees, false, .cover);
    maps.cover = cover;
    maps.conifer = try map(a, w, frames, trees, true, .cover);
    maps.crowns = try map(a, w, frames, trees, false, .height);
    maps.flowers = try map(a, w, frames, flowers, false, .cover);
    var falls: std.ArrayList(nature.Fall) = .empty;
    if (app.renderer.falls) |f| for (f.strands) |s| {
        const height = s.from[1] - s.foot;
        // Of the drops in the air, each some 0.07 ml, those that land in a second; and most land on wet rock.
        const flow = 7e-5 * @as(f32, @floatFromInt(s.drops)) / @sqrt(2 * height / 9.81);
        const t = @sqrt(2 * height / 9.81);
        try falls.append(a, .{ .foot = .{ s.from[0] + s.velocity[0] * t, s.foot, s.from[2] + s.velocity[1] * t }, .height = height, .flow = flow, .pool = 0.3 });
    };
    air = try .init(a, m, .{
        .ground = w.ground,
        .maps = maps,
        .falls = falls.items,
        .shore = try nature.shore.shores(a, w.ground, 0, 4),
        .calls = &.{ .song, .trill, .seesaw, .tumble, .dove, .owl, .flute, .cuckoo, .drum, .lark, .gull, .mew, .piper, .sandpiper },
    });
}

/// Once a frame, after the camera has moved. M mutes. Holding R brings rain on, harder the longer, with thunder once it pours.
pub fn update(app: *bagel.App, view: usize, dt: f32) void {
    const m = app.audio orelse return;
    const mute = app.input.held(.m);
    if (mute and !mute_held) m.muted.store(!m.muted.raw, .monotonic);
    mute_held = mute;
    air.sea = seas[view];
    air.rain = if (app.input.held(.r)) @min(60, @max(air.rain, 1) * @exp(0.13 * dt)) else if (air.rain < 0.1) 0 else air.rain * @exp(-0.4 * dt);
    if (air.rain > 12) {
        next_flash -= dt;
        if (next_flash < 0) {
            next_flash = 11;
            air.thunder(m, app.camera.position + bagel.math.Vec3{ 30_000 / air.rain, 0, 600 });
        }
    }
    air.update(m, app.camera.position, app.camera.target, app.environment, true, dt);
}
var next_flash: f32 = 2;
var mute_held = false;

/// `patches` laid on the world's maps: how much they cover, or how high they are in `canopy_height_unit`s.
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
