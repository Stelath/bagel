//! What `bagel.planet` (shaders/planet.slang) reads besides the sky's own, bound after it in every pipeline that shades and
//! only in games that use the package: `Environment.planet` with its air, that air's tables, and the volume its clouds are
//! cut from.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const environment = @import("environment.zig");
const flow = @import("flow.zig");

pub const bindings = [_]gpu.Binding{ .uniform, .texture, .texture, .texture, .texture, .sampler };

/// As in shaders/planetnoise.slang.
const side = 128;

/// shaders/planet.slang's.
pub const World = extern struct {
    air: shared.Air,
    turn: [4]f32,
    clouds: [4]f32,
    cirrus: [4]f32,
    sea: [4]f32,
};

const Place = struct { turn: math.Quat, radius: f32 };

pub const Planet = struct {
    uniform: gpu.Buffer,
    volume: gpu.Texture,
    sampler: gpu.Sampler,
    fill: gpu.ComputePipeline,
    group: gpu.BindGroup,
    /// The tables of the air, which are the sky's.
    tables: [3]gpu.Texture,
    filled: bool = false,
    /// Last frame's turn and km from the middle to the eye.
    last: ?Place = null,
    /// How it moved since then, for what is kept from frame to frame: `shared.Taa.ball_turn` and `ball`.
    motion: [2][4]f32 = @splat(@splat(0)),

    pub fn init(d: *gpu.Device, tables: [3]gpu.Texture) !Planet {
        const volume = try d.createTexture(.{ .width = side, .height = side, .layers = side, .dimension = .@"3d", .format = .rgba16_float, .usage = .{ .storage = true, .sampled = true } });
        const fill = try flow.compute(d, @embedFile("shaders/planetnoise"), &.{.image}, &.{});
        return .{
            .uniform = try d.createBuffer(.{ .size = @sizeOf(World), .usage = .{ .uniform = true, .copy_dst = true } }),
            .volume = volume,
            .sampler = try d.createSampler(.{}),
            .fill = fill,
            .group = try d.createBindGroup(fill, &.{.{ .texture = volume }}),
            .tables = tables,
        };
    }

    pub fn resources(self: *const Planet) [bindings.len]gpu.Resource {
        return .{ .{ .buffer = self.uniform }, .{ .texture = self.tables[0] }, .{ .texture = self.tables[1] }, .{ .texture = self.tables[2] }, .{ .texture = self.volume }, .{ .sampler = self.sampler } };
    }

    /// For the frame whose eye stands `air.camera_radius` from the planet's middle and has `pixel` radians to a pixel.
    pub fn update(self: *Planet, d: *gpu.Device, frame: *gpu.Frame, e: environment.Environment, air: shared.Air, eye: math.Vec3, pixel: f32) void {
        const p = e.planet orelse environment.Planet{};
        const turn: math.Quat = if (e.planet != null) p.under(eye, e.atmosphere.ground_radius) else @splat(0);
        const now: Place = .{ .turn = turn, .radius = air.camera_radius };
        const last = self.last orelse now;
        self.motion = if (e.planet == null) @splat(@splat(0)) else moved(last.turn, last.radius, turn, air, (p.weather.cloud_height + 0.3 * p.weather.cloud_thickness) / 1000);
        self.last = if (e.planet == null) null else now;
        d.writeBuffer(self.uniform, 0, std.mem.asBytes(&World{
            .air = air,
            .turn = turn,
            .clouds = .{ p.weather.cloud_cover, p.weather.cloud_height / 1000, @max(p.weather.cloud_thickness, 1) / 1000, p.weather.cloud_depth / @max(p.weather.cloud_thickness, 1) * 1000 },
            .cirrus = .{ p.weather.cirrus, p.weather.cirrus_cover, p.cirrus_height / 1000, pixel },
            .sea = .{ p.sea[0], p.sea[1], p.sea[2], 0.003 + 0.00512 * @max(0, p.weather.wind_speed) },
        }));
        if (self.filled) return;
        self.filled = true;
        var pass = frame.beginComputePass();
        pass.setPipeline(self.fill);
        pass.setBindGroup(self.group);
        pass.dispatch(side * side * side / 64);
        pass.end();
    }
};

/// What shaders/taa.slang's `lastSeen` asks: the turn from this frame's directions to the last's, then km from the middle to
/// the eye, to what is taken to be seen (`high` over the ground) and to where the air ends, and how far the eye rose.
fn moved(last_turn: math.Quat, last_radius: f32, turn: math.Quat, air: shared.Air, high: f32) [2][4]f32 {
    return .{ math.product(.{ -last_turn[0], -last_turn[1], -last_turn[2], last_turn[3] }, turn), .{ air.camera_radius, air.ground_radius + high, air.top_radius, air.camera_radius - last_radius } };
}
