//! The tile a material is made on, and by name all that can be done there. Each step is a function of its own file that
//! takes the `Maker` first.

const std = @import("std");
const fields = @import("field.zig");
const noises = @import("noise.zig");
const patterns = @import("pattern.zig");
const breaks = @import("joint.zig");
const surfaces = @import("surface.zig");
const growths = @import("growth.zig");

/// One number for each texel of a square tile that repeats, row after row from the top: a height, a mask, how rough.
pub const Field = []f32;

/// What a material's `make` is given. Every size is in metres, and everything repeats with the tile.
pub const Maker = struct {
    /// An arena: nothing made is freed before it is.
    gpa: std.mem.Allocator,
    /// Texels a side.
    side: usize,
    /// Metres across and down.
    size: [2]f32,

    /// A field to fill.
    pub fn field(m: Maker) !Field {
        return m.gpa.alloc(f32, m.side * m.side);
    }

    /// A colour for each texel to fill.
    pub fn colors(m: Maker) ![]surfaces.Color {
        return m.gpa.alloc(surfaces.Color, m.side * m.side);
    }

    /// A surface whose height, colour and roughness are there to fill.
    pub fn surface(m: Maker) !surfaces.Surface {
        return .{ .height = try m.field(), .color = try m.colors(), .roughness = try m.field() };
    }

    /// Where the middle of texel `i` is, 0 to 1 from the tile's left and from its bottom.
    pub fn place(m: Maker, i: usize) [2]f32 {
        const side: f32 = @floatFromInt(m.side);
        return .{ (@as(f32, @floatFromInt(i % m.side)) + 0.5) / side, 1 - (@as(f32, @floatFromInt(i / m.side)) + 0.5) / side };
    }

    /// Metres from one texel to the next, across and down.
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
