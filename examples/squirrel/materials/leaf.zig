//! After `leafshape.py` of the film (README.md).

const std = @import("std");

const lobes = 4.6;
pub const left = -0.14;
pub const right = 1.04;
pub const half = 0.36;

pub fn width(along: f32, side: f32, kind: f32) f32 {
    const t = std.math.clamp(along, 0, 1);
    const whole = 0.703 * std.math.pow(f32, t, 0.8) * std.math.pow(f32, 1 - t, 0.6);
    const at_lobe = lobes * std.math.pow(f32, 0.96 * t, 1.08) + offset(side) + 0.05 * @sin(18.6 * t + 2.1 * kind + side);
    const gap = std.math.pow(f32, 0.5 + 0.5 * @cos(std.math.tau * at_lobe), 1.7);
    return @max(whole * (1 - 0.6 * @min(t / 0.22, 1) * (1 - 0.55 * t * t * t) * gap), 0.006);
}

fn offset(side: f32) f32 {
    return if (side > 0) 0.14 else -0.06;
}

pub fn at(along: f32, across: f32, kind: f32) [2]f32 {
    const w = width(along, if (across < 0) -1 else 1, kind);
    return .{ along + 0.42 * w * std.math.pow(f32, @abs(across), 1.15) * (1 - 0.75 * std.math.pow(f32, along, 4)), across * w };
}

pub fn lobe(j: f32, side: f32) f32 {
    return std.math.pow(f32, @max(j - offset(side), 0) / lobes, 1.0 / 1.08) / 0.96;
}

pub fn onImage(p: [2]f32, under: bool) [2]f32 {
    const u = std.math.clamp((p[0] - left) / (right - left), 0.002, 0.998);
    const v = std.math.clamp((p[1] + half) / (2 * half), 0.002, 0.998);
    return .{ u, 0.5 * v + @as(f32, if (under) 0.5 else 0) };
}
