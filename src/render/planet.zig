const std = @import("std");
const gpu = @import("../gpu.zig");
const Passes = @import("passes.zig").Passes;
const math = @import("math");
const shared = @import("shared.zig");
const environment = @import("environment.zig");
const flow = @import("flow.zig");

pub const bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .texture, .sampler, .texture };

const side = 128;
const map_side = 1024;
const map_cell = 0.5;
const map_levels = 6;
const map_reach = 0.025;
const fronts = 96;

pub const World = extern struct {
    air: shared.Air,
    turn: [4]f32,
    clouds: [4]f32,
    cirrus: [4]f32,
    map_right: [4]f32,
    map_ahead: [4]f32,
    map_up: [4]f32,
    sea: [4]f32,
    pane: [4]f32,
    pane_light: [4]f32,
};

const Stretch = extern struct {
    right: [4]f32,
    up: [4]f32,
    ahead: [4]f32,
    weather: [4]f32,
    whirl: [4]f32,
    places: [fronts][4]f32,
    ends: [fronts][4]f32,
    brings: [fronts][4]f32,
};

const Place = struct { turn: math.Quat, radius: f32 };

pub const Planet = struct {
    uniform: gpu.Buffer,
    volume: gpu.Texture,
    sampler: gpu.Sampler,
    fill: gpu.ComputePipeline,
    group: gpu.BindGroup,
    maps: gpu.Texture,
    stretch: gpu.Buffer,
    forecast: gpu.ComputePipeline,
    forecast_group: gpu.BindGroup,
    made: ?Stretch = null,
    tables: [3]gpu.Texture,
    filled: bool = false,
    last: ?Place = null,
    motion: [2][4]f32 = @splat(@splat(0)),

    pub fn init(d: *gpu.Device, tables: [3]gpu.Texture) !Planet {
        const volume = try d.createTexture(.{ .width = side, .height = side, .layers = side, .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .storage = true, .sampled = true } });
        const fill = try flow.compute(d, @embedFile("shaders/planetnoise"), &.{.image}, &.{});
        const maps = try d.createTexture(.{ .width = map_side, .height = map_side, .layers = 2 * map_levels, .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .storage = true, .sampled = true } });
        const stretch = try d.createBuffer(.{ .size = @sizeOf(Stretch), .usage = .{ .uniform = true, .copy_dst = true } });
        const forecast = try flow.compute(d, @embedFile("shaders/planetweather"), &.{ .uniform, .image }, &.{});
        return .{
            .maps = maps,
            .stretch = stretch,
            .forecast = forecast,
            .forecast_group = try d.createBindGroup(forecast, &.{ .{ .buffer = stretch }, .{ .texture = maps } }),
            .uniform = try d.createBuffer(.{ .size = @sizeOf(World), .usage = .{ .uniform = true, .copy_dst = true } }),
            .volume = volume,
            .sampler = try d.createSampler(.{}),
            .fill = fill,
            .group = try d.createBindGroup(fill, &.{.{ .texture = volume }}),
            .tables = tables,
        };
    }

    pub fn resources(self: *const Planet) [bindings.len]gpu.Resource {
        return .{ .{ .buffer = self.uniform }, .{ .texture = self.tables[0] }, .{ .texture = self.tables[1] }, .{ .texture = self.tables[2] }, .{ .texture = self.volume }, .{ .sampler = self.sampler }, .{ .texture = self.maps } };
    }

    pub fn update(self: *Planet, d: *gpu.Device, passes: *Passes, frame: *gpu.Frame, e: environment.Environment, air: shared.Air, eye: math.Vec3, pixel: f32) void {
        const p = e.planet orelse environment.Planet{};
        const turn: math.Quat = if (e.planet != null) p.under(eye, e.atmosphere.ground_radius) else @splat(0);
        const now: Place = .{ .turn = turn, .radius = air.camera_radius };
        const last = self.last orelse now;
        self.motion = if (e.planet == null) @splat(@splat(0)) else moved(last.turn, last.radius, turn, air, (p.weather.cloud_height + 0.3 * p.weather.cloud_thickness) / 1000);
        self.last = if (e.planet == null) null else now;
        const stretch = self.stretchFor(p, turn, e.atmosphere.ground_radius);
        const old = self.made;
        if (e.planet != null) self.made = stretch;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&World{
            .air = air,
            .turn = turn,
            .clouds = .{ p.weather.cloud_cover, p.weather.cloud_height / 1000, @max(p.weather.cloud_thickness, 1) / 1000, p.weather.cloud_depth },
            .cirrus = .{ p.weather.cirrus, p.weather.cirrus_cover, p.cirrus_height / 1000, pixel },
            .map_right = stretch.right,
            .map_ahead = stretch.ahead,
            .map_up = stretch.up,
            .sea = .{ p.sea[0], p.sea[1], p.sea[2], 0.003 + 0.00512 * @max(0, p.weather.wind_speed) },
            .pane = @as([3]f32, math.normalize(p.pane.towards)) ++ .{1 / (p.pane.wide * p.pane.wide)},
            .pane_light = @as([3]f32, p.pane.light * @as(math.Vec3, @splat(1.0 / @as(f32, shared.light_unit)))) ++ .{0},
        }));
        const again = e.planet != null and !std.meta.eql(old, self.made);
        if (self.filled and !again) return;
        passes.label("planet");
        var pass = frame.beginComputePass();
        if (!self.filled) {
            pass.setPipeline(self.fill);
            pass.setBindGroup(self.group);
            pass.dispatch(side * side * side / 64);
            self.filled = true;
        }
        if (again) {
            d.writeBuffer(self.stretch, 0, std.mem.asBytes(&stretch));
            pass.setPipeline(self.forecast);
            pass.setBindGroup(self.forecast_group);
            pass.dispatch(map_side * map_side / 64);
        }
        pass.end();
    }

    fn stretchFor(self: *const Planet, p: environment.Planet, turn: math.Quat, radius: f32) Stretch {
        const up = math.rotate(turn, .{ 0, 1, 0 });
        const right = math.rotate(turn, .{ 1, 0, 0 });
        const ahead = math.rotate(turn, .{ 0, 0, 1 });
        var s: Stretch = .{ .right = .{ right[0], right[1], right[2], radius / 1000 }, .up = .{ up[0], up[1], up[2], map_cell }, .ahead = .{ ahead[0], ahead[1], ahead[2], @floatFromInt(p.fronts.len) }, .weather = .{ p.weather.cloud_cover, p.weather.wind_speed, p.stillness, p.wander }, .whirl = p.whirl ++ .{0}, .places = @splat(@splat(0)), .ends = @splat(@splat(0)), .brings = @splat(@splat(0)) };
        for (p.fronts, s.places[0..p.fronts.len], s.ends[0..p.fronts.len], s.brings[0..p.fronts.len]) |front, *place, *end, *brings| {
            place.* = @as([3]f32, math.normalize(front.over)) ++ .{front.reach};
            end.* = @as([3]f32, math.normalize(front.to orelse front.over)) ++ .{0};
            brings.* = .{ front.cover, front.stillness, front.ice, front.wind };
        }
        const m = self.made orelse return s;
        const same = std.meta.eql(.{ m.weather, m.whirl, m.places, m.ends, m.brings, m.right[3], m.ahead[3] }, .{ s.weather, s.whirl, s.places, s.ends, s.brings, s.right[3], s.ahead[3] });
        return if (same and math.dot(up, m.up[0..3].*) > @cos(map_reach)) m else s;
    }
};

fn moved(last_turn: math.Quat, last_radius: f32, turn: math.Quat, air: shared.Air, high: f32) [2][4]f32 {
    return .{ math.product(.{ -last_turn[0], -last_turn[1], -last_turn[2], last_turn[3] }, turn), .{ air.camera_radius, air.ground_radius + high, air.top_radius, air.camera_radius - last_radius } };
}

test "layouts match slangc's reflection" {
    try shared.expectLayouts("planet", .{.{ World, "world" }});
}
