const std = @import("std");
const fields = @import("field.zig");
const noises = @import("noise.zig");
const patterns = @import("pattern.zig");
const breaks = @import("joint.zig");
const surfaces = @import("surface.zig");
const growths = @import("growth.zig");

pub const Field = []f32;

pub const Maker = struct {
    gpa: std.mem.Allocator,
    side: usize,
    size: [2]f32,

    pub fn field(m: Maker) !Field {
        return m.gpa.alloc(f32, m.side * m.side);
    }

    pub fn colors(m: Maker) ![]surfaces.Color {
        return m.gpa.alloc(surfaces.Color, m.side * m.side);
    }

    pub fn surface(m: Maker) !surfaces.Surface {
        return .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    }

    pub fn place(m: Maker, i: usize) [2]f32 {
        const side: f32 = @floatFromInt(m.side);
        return .{ (@as(f32, @floatFromInt(i % m.side)) + 0.5) / side, 1 - (@as(f32, @floatFromInt(i / m.side)) + 0.5) / side };
    }

    pub fn texel(m: Maker) [2]f32 {
        const side: f32 = @floatFromInt(m.side);
        return .{ m.size[0] / side, m.size[1] / side };
    }

    pub const noise = noises.noise;
    pub const cells = noises.cells;
    pub const tiles = patterns.tiles;
    pub const weave = patterns.weave;
    pub const scatter = patterns.scatter;
    pub const patches = patterns.patches;
    pub const joints = breaks.joints;
    pub const scale = fields.scale;
    pub const bend = fields.bend;
    pub const blur = fields.blur;
    pub const openness = fields.openness;
    pub const distance = fields.distance;
    pub const ranked = fields.ranked;
    pub const drip = fields.drip;
    pub const sample = fields.sample;
    pub const layer = surfaces.layer;
    pub const crust = growths.crust;
    pub const crumbs = growths.crumbs;
    pub const moss = growths.moss;
};
