//! What `bagel.planet` (shaders/planet.slang) reads besides the sky's own, bound after it in every pipeline that shades and
//! only in games that use the package: `Environment.planet` with its air, that air's tables, the maps of its weather and the
//! volume of what is too small for them.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const environment = @import("environment.zig");
const flow = @import("flow.zig");

pub const bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .texture, .sampler, .texture };

/// As in shaders/planetnoise.slang.
const side = 128;
/// As in shaders/planetweather.slang: cells a side, the finest's km, and how many levels.
const map_side = 1024;
const map_cell = 1;
const map_levels = 5;
/// The part of the way round the planet, in radians, that the eye goes before the maps are made again about the place below it.
/// shortcut: all at once, some ms in one frame; spread over several once a flight shows it.
const map_reach = 0.025;

/// shaders/planet.slang's.
pub const World = extern struct {
    air: shared.Air,
    turn: [4]f32,
    clouds: [4]f32,
    cirrus: [4]f32,
    map_right: [4]f32,
    map_ahead: [4]f32,
    map_up: [4]f32,
    sea: [4]f32,
};

/// shaders/planetweather.slang's.
const Stretch = extern struct {
    right: [4]f32,
    up: [4]f32,
    ahead: [4]f32,
    weather: [4]f32,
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
    /// What the maps hold.
    made: ?Stretch = null,
    /// The tables of the air, which are the sky's.
    tables: [3]gpu.Texture,
    filled: bool = false,
    /// Last frame's turn and km from the middle to the eye.
    last: ?Place = null,
    /// What `changed` last said it looks like.
    seen: ?environment.Planet = null,
    /// How it moved since then, for what is kept from frame to frame: `shared.Taa.ball_turn` and `ball`.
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

    /// Whether it looks otherwise from afar than when this last said so: by its weather, or since 5 km of it went by below `eye`.
    pub fn changed(self: *Planet, e: environment.Environment, eye: math.Vec3) bool {
        var now = e.planet;
        if (now) |*p| {
            p.turn = p.under(eye, e.atmosphere.ground_radius);
            p.altitude = 0;
            if (self.seen) |s| {
                const off = p.turn - s.turn;
                if (@reduce(.Add, off * off) < 0.0004 * 0.0004) p.turn = s.turn;
            }
        }
        defer self.seen = now;
        return !std.meta.eql(self.seen, now);
    }

    /// For the frame whose eye stands `air.camera_radius` from the planet's middle and has `pixel` radians to a pixel.
    pub fn update(self: *Planet, d: *gpu.Device, frame: *gpu.Frame, e: environment.Environment, air: shared.Air, eye: math.Vec3, pixel: f32) void {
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
        }));
        const again = e.planet != null and !std.meta.eql(old, self.made);
        if (self.filled and !again) return;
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

    /// The maps for a planet turned by `turn`: those there are while their weather still holds and their middle is near.
    fn stretchFor(self: *const Planet, p: environment.Planet, turn: math.Quat, radius: f32) Stretch {
        const up = math.rotate(turn, .{ 0, 1, 0 });
        const weather: [4]f32 = .{ p.weather.cloud_cover, p.weather.wind_speed, p.stillness, 0 };
        if (self.made) |m| if (std.meta.eql(m.weather, weather) and m.right[3] == radius / 1000 and math.dot(up, m.up[0..3].*) > @cos(map_reach)) return m;
        const right = math.rotate(turn, .{ 1, 0, 0 });
        const ahead = math.rotate(turn, .{ 0, 0, 1 });
        return .{ .right = .{ right[0], right[1], right[2], radius / 1000 }, .up = .{ up[0], up[1], up[2], map_cell }, .ahead = .{ ahead[0], ahead[1], ahead[2], 0 }, .weather = weather };
    }
};

/// What shaders/taa.slang's `lastSeen` asks: the turn from this frame's directions to the last's, then km from the middle to
/// the eye, to what is taken to be seen (`high` over the ground) and to where the air ends, and how far the eye rose.
fn moved(last_turn: math.Quat, last_radius: f32, turn: math.Quat, air: shared.Air, high: f32) [2][4]f32 {
    return .{ math.product(.{ -last_turn[0], -last_turn[1], -last_turn[2], last_turn[3] }, turn), .{ air.camera_radius, air.ground_radius + high, air.top_radius, air.camera_radius - last_radius } };
}
