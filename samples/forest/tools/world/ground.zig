//! The stored height map and the height and slope queries everything placed on it uses, so an
//! instance's height is exactly what the CPU query returns.
//!
//! `height.r16`: n by n unsigned 16-bit little-endian samples, no header, row by row from north (-z)
//! to south, each row from west (-x) to east. Sample (i, k) (column i, row k) stands at world
//! (origin + i * spacing, origin + k * spacing) with origin = -size / 2, so the last row and column lie
//! one spacing short of +size / 2. Height in metres = offset + value * scale. n, spacing, size, scale,
//! offset and the range of heights are in the index file (index.zig); today scale is 0.01 (centimetres)
//! and offset 0. Between samples the ground is bilinear in the two horizontal axes, and outside the
//! samples it is clamped to the nearest edge: `Ground.height` is the exact query an engine reader
//! should match.

const std = @import("std");

pub const units_per_metre = 100;
pub const scale: f32 = 1.0 / @as(f32, units_per_metre);
pub const offset: f32 = 0;

pub const Ground = struct {
    n: usize,
    spacing: f32,
    /// World position of sample (0, 0) on both axes; queries take world coordinates.
    origin: f32,
    /// Decoded heights in metres.
    h: []f32,

    pub fn fromSamples(gpa: std.mem.Allocator, samples: []const u16, n: usize, spacing: f32, origin: f32) !Ground {
        const h = try gpa.alloc(f32, samples.len);
        for (samples, h) |s, *v| v.* = offset + @as(f32, @floatFromInt(s)) * scale;
        return .{ .n = n, .spacing = spacing, .origin = origin, .h = h };
    }

    pub fn deinit(g: Ground, gpa: std.mem.Allocator) void {
        gpa.free(g.h);
    }

    const Cell = struct { i: usize, tx: f32, tz: f32 };

    fn cell(g: Ground, x: f32, z: f32) Cell {
        const max: f32 = @floatFromInt(g.n - 1);
        const fx = std.math.clamp((x - g.origin) / g.spacing, 0, max);
        const fz = std.math.clamp((z - g.origin) / g.spacing, 0, max);
        const ix: usize = @min(@as(usize, @intFromFloat(fx)), g.n - 2);
        const iz: usize = @min(@as(usize, @intFromFloat(fz)), g.n - 2);
        return .{ .i = iz * g.n + ix, .tx = fx - @as(f32, @floatFromInt(ix)), .tz = fz - @as(f32, @floatFromInt(iz)) };
    }

    /// Bilinear height at a point in world coordinates.
    pub fn height(g: Ground, x: f32, z: f32) f32 {
        const c = g.cell(x, z);
        const h = g.h;
        const a = h[c.i] + (h[c.i + 1] - h[c.i]) * c.tx;
        const b = h[c.i + g.n] + (h[c.i + g.n + 1] - h[c.i + g.n]) * c.tx;
        return a + (b - a) * c.tz;
    }

    /// Steepness (rise over run) of the bilinear surface at a point.
    pub fn slope(g: Ground, x: f32, z: f32) f32 {
        const c = g.cell(x, z);
        const h = g.h;
        const dx0 = h[c.i + 1] - h[c.i];
        const dx1 = h[c.i + g.n + 1] - h[c.i + g.n];
        const dz0 = h[c.i + g.n] - h[c.i];
        const dz1 = h[c.i + g.n + 1] - h[c.i + 1];
        const gx = (dx0 + (dx1 - dx0) * c.tz) / g.spacing;
        const gz = (dz0 + (dz1 - dz0) * c.tx) / g.spacing;
        return @sqrt(gx * gx + gz * gz);
    }
};

pub fn encode(h: f32) u16 {
    return @intFromFloat(@round(std.math.clamp(h * units_per_metre, 0, 65535)));
}

test Ground {
    var s = [_]u16{ 0, 200, 0, 200 };
    const g = try Ground.fromSamples(std.testing.allocator, &s, 2, 2, 0);
    defer g.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(f32, 1), g.height(1, 1));
    try std.testing.expectEqual(@as(f32, 1), g.slope(0.5, 1.5));
}
