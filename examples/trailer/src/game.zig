//! A film of seventy-odd short shots, each a small scene of its own, played live (README.md). Space stops and starts it,
//! the arrows go a shot back or on; `--view N` is shot N, from 1000 on the film's frame N - 1000, `--film FRAME` starts there and steps a frame a picture,
//! with `--run-up N` after N frames of the way there, in which snow gets into the air, and with `--slices N` it takes N pictures for each. `--set NAME=VALUE,…` tries values of a shot's light (`sets`).
const std = @import("std");
const bagel = @import("bagel");
const shots = @import("shots.zig");
const Stage = @import("stage.zig").Stage;
const camera = @import("camera.zig");
const snow = @import("snow.zig");

/// The film's frame, and whether time runs.
var frame: f32 = 0;
var runs = true;
/// Set by `--film`: every update is a frame.
var stepped = false;
/// How many pictures a frame of the film is drawn in, `--slices`.
var slices: f32 = 1;
/// Frames of `--run-up` still to go.
var early: f32 = 0;
/// Whether the shot shown has loose snow.
var snowed = false;

var showing: ?usize = null;
var stage: *Stage = undefined;
var pressed: std.EnumSet(bagel.Key) = .empty;
/// What the shot is made of, and what the next will be: one at a time is kept.
var kept: [2]std.heap.ArenaAllocator = @splat(.init(std.heap.page_allocator));
var next: usize = 0;
const turns align(4) = @embedFile("turns").*;

/// Set by `--set grade.power.2=0.9,sun_illuminance=9e4`: values of a shot's environment to try without a build.
var sets: []const u8 = "";

fn set(target: anytype, path: []const u8, value: f32) !void {
    const T = @TypeOf(target.*);
    const dot = std.mem.indexOfScalar(u8, path, '.') orelse path.len;
    const rest = path[@min(dot + 1, path.len)..];
    switch (@typeInfo(T)) {
        .float => target.* = value,
        .@"enum" => target.* = std.enums.fromInt(T, @as(u32, @intFromFloat(value))) orelse return error.NoSuchValue,
        .array => |a| {
            const i = try std.fmt.parseInt(usize, path[0..dot], 10);
            if (i >= a.len) return error.NoSuchValue;
            try set(&target[i], rest, value);
        },
        .optional => if (target.*) |*x| try set(x, path, value) else return error.NoSuchValue,
        .vector => |v| {
            var all: [v.len]v.child = target.*;
            try set(&all, path, value);
            target.* = all;
        },
        .@"struct" => |t| inline for (t.field_names) |f| {
            if (std.mem.eql(u8, f, path[0..dot])) return set(&@field(target, f), rest, value);
        } else return error.NoSuchValue,
        else => return error.NoSuchValue,
    }
}

test set {
    var e: bagel.Environment = .{};
    try set(&e, "grade.power.2", 0.5);
    try set(&e, "atmosphere.rayleigh_scattering.0", 2);
    try set(&e, "exposure", 9);
    try std.testing.expectEqual([3]f32{ 1, 1, 0.5 }, e.grade.power);
    try std.testing.expectEqual(2, e.atmosphere.rayleigh_scattering[0]);
    try std.testing.expectEqual(9, e.exposure);
    try std.testing.expectError(error.NoSuchValue, set(&e, "grade.none", 1));
    try std.testing.expectError(error.NoSuchValue, set(&e, "planet.altitude", 1));
    e.planet = .{};
    try set(&e, "planet.weather.cirrus", 0.5);
    try std.testing.expectEqual(0.5, e.planet.?.weather.cirrus);
}

/// Called by the entry point for an option that is not the engine's own.
pub fn option(name: []const u8, value: []const u8) !bool {
    if (std.mem.eql(u8, name, "--run-up")) {
        early += try std.fmt.parseFloat(f32, value);
        return true;
    }
    if (std.mem.eql(u8, name, "--set")) {
        sets = value;
        return true;
    }
    if (std.mem.eql(u8, name, "--slices")) {
        slices = try std.fmt.parseFloat(f32, value);
        return true;
    }
    if (!std.mem.eql(u8, name, "--film")) return false;
    frame = try std.fmt.parseFloat(f32, value);
    // What is drawn while the scene settles is the frame before, for the first picture to have its motion blur.
    early += 1;
    stepped = true;
    return true;
}

pub fn init(app: *bagel.App) !void {
    _ = try app.openWorld(600);
    try app.drawWorld(.{ .kinds = &.{}, .ground = &.{.{ .set = "bed", .map = "bed" }} });
    app.renderer.terrain.?.on = false;
    app.setQuality(.native);
    // The voxels that stand in for what is small know nothing of a finish, such as snow, and make a car a bush.
    app.setEffects(.{ .shadows = true, .soft_shadows = true, .leaf_folds = true, .voxel_switch_px = 3 });
    app.camera.near = 0.03;
    try app.drawGrains(&@import("stage.zig").grains);
}

fn once(in: *const bagel.Input, key: bagel.Key) bool {
    const now = in.held(key);
    defer pressed.setPresent(key, now);
    return now and !pressed.contains(key);
}

pub fn update(app: *bagel.App, dt: f32) !void {
    if (app.bench_view) |v| if (dt == 0 and !stepped) {
        if (v >= 1000 + shots.frames or v >= shots.all.len and v < 1000) return error.InvalidView;
        frame = @floatFromInt(if (v < 1000) shots.all[v].from else v - 1000);
        app.frame_seconds = 1.0 / (shots.rate * slices);
    };
    if (once(&app.input, .space)) runs = !runs;
    const now = shots.at(frame);
    if (once(&app.input, .right)) frame = @floatFromInt(shots.end(now) % shots.frames);
    if (once(&app.input, .left)) frame = @floatFromInt(shots.all[now -| 1].from);
    if (stepped) {
        app.frame_seconds = 1.0 / (shots.rate * slices);
        if (dt > 0 or app.input.fresh.count() > 0) {
            if (early > 0) early -= 1 / slices else frame += 1 / slices;
        }
    } else if (runs) frame += dt * shots.rate;
    // The benchmark of a shot is of that shot alone.
    if (app.bench_view) |v| if (v < shots.all.len and shots.at(frame) != v) {
        frame = @floatFromInt(shots.all[v].from);
    };
    if (frame >= shots.frames) frame = 0;
    try show(app);
}

fn show(app: *bagel.App) !void {
    const i = shots.at(frame);
    const from = shots.all[i].from;
    const cut = showing != i;
    if (cut) {
        // The next goes up before the last comes down, so that what both have is not loaded again.
        if (showing != null) {
            if (stage.strands.len + stage.sheets.len > 0) try app.drawFalls(&.{}, &.{});
            app.renderer.grains.?.sweep();
            try stage.strike();
        }
        const s = try build(app, i);
        try s.clear();
        next = 1 - next;
        _ = kept[next].reset(.free_all);
        stage = s;
        try app.setSea(s.sea);
        if (s.sea != null) {
            const live = &app.renderer.water.?.live;
            live.setPours(&.{});
            live.restart();
        }
        if (s.strands.len + s.sheets.len > 0) try app.drawFalls(s.strands, s.sheets);
        app.error_px = 1 - 0.7 * s.shot.bend; // the lens draws the middle that much larger
        app.renderer.gi.enabled = s.bounce;
        if (snowed and !s.snows) {
            app.setSolids(&.{});
            try app.layPack(null);
        }
        snowed = s.snows;
        showing = i;
    }
    const elapsed = app.environment.seconds;
    app.environment = stage.environment;
    app.environment.lamps = stage.lamps;
    const t = frame - @as(f32, @floatFromInt(from)) - early;
    if (stage.sea != null or stage.strands.len + stage.sheets.len > 0) app.environment.seconds = if (cut) @max(0, t) / shots.rate else elapsed;
    if (cut) {
        stage.look(stage.eye(t - 1));
        app.cameraCutFrom(app.camera);
    }
    try stage.show(t);
}

fn build(app: *bagel.App, i: usize) !*Stage {
    const a = kept[next].allocator();
    const s = try a.create(Stage);
    const shot = shots.all[i];
    const known: []const [4]f32 = std.mem.bytesAsSlice([4]f32, turns[0 .. turns.len / 16 * 16]);
    s.* = .{ .app = app, .a = a, .shot = shot, .number = i, .turns = if (known.len >= shots.frames) known[shot.from..shots.end(i)] else &.{} };
    s.environment.lens = .{ .distortion = shot.bend, .wide = shot.wide, .glare = 0.02, .corner_softness = 0.6 };
    s.environment.tone_curve = .agx_contrast;
    s.environment.grade.saturation = 1.1;
    app.renderer.shadows.reach = .{};
    app.renderer.shadows.reach.near = 12;
    app.renderer.shadows.wide = 1;
    app.renderer.gi.ray_detail = null;
    app.renderer.shadows.contact = false;
    try shot.build(s);
    var all = std.mem.tokenizeScalar(u8, sets, ',');
    while (all.next()) |one| {
        const is = std.mem.indexOfScalar(u8, one, '=') orelse return error.NoSuchValue;
        const value = try std.fmt.parseFloat(f32, one[is + 1 ..]);
        if (std.mem.startsWith(u8, one, "light.")) {
            // One light by itself, for trailer/lights.py: the shot's own go out; numbers 0 to 7 stand low all round, 8 to 15 half up, 16 overhead.
            const n = try std.fmt.parseInt(u32, one[6..is], 10);
            try s.app.setFinish((try s.model("glow_box_0")).?, 0, .{ .glow = @splat(0) });
            const turn = camera.turned(@floatFromInt(45 * (n % 8)), if (n < 8) 5 else if (n < 16) 48 else 90, 0);
            try s.glow(.box, 1, @splat(value), &.{.{ .at = bagel.math.rotate(turn, .{ 0, 0, -80 }), .size = 48, .turn = turn }});
        } else try set(&s.environment, one[0..is], value);
    }
    if (s.environment.lens.shutter == 0) s.environment.lens.shutter = camera.shutter(s.environment.exposure);
    return s;
}
