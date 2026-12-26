//! Paints teeth, gums and tongue.

const std = @import("std");
const vec = @import("material").space;
const surface = @import("surface.zig");
const skin = @import("skin.zig");
const Look = @import("person.zig").Look;
const V = vec.V;
const smooth = vec.smooth;
const splat = vec.splat;

pub const Painter = struct {
    look: Look,
    /// How far forward the teeth stand.
    front: f32,
    /// The height at which the upper and the lower ones meet.
    meet: f32,

    pub fn of(s: surface.Surface, look: Look) Painter {
        var out: Painter = .{ .look = look, .front = -9, .meet = 0 };
        for (s.quads) |q| {
            out.front = @max(out.front, s.points[q[0]][2]);
            out.meet += s.points[q[0]][1] / @as(f32, @floatFromInt(s.quads.len));
        }
        return out;
    }

    pub fn at(s: Painter, x: surface.Place) surface.Texel {
        const seed: u32 = @truncate(s.look.seed +% 2100);
        const tooth = smooth(0.35, 0.75, skin.of(x.region, "teeth"));
        const stain = vec.noise(x.p * splat(260), seed);
        // Dentine shows through towards the gum, and nothing but the mouth's dark through a thin edge.
        const neck = smooth(1.0, 0.72, skin.of(x.region, "teeth"));
        const old = smooth(20, 80, s.look.age);
        // The ones at the corners are yellower.
        const dark = smooth(0.013, 0.020, @abs(x.p[0]));
        // No two are of quite the same white.
        const own = vec.noise(.{ x.p[0] * 125, if (x.p[1] > s.meet) 3.5 else 9.5, 0.5 }, seed + 4);
        var color = V{ 0.50, 0.445, 0.345 } * splat(1 + 0.05 * stain + 0.10 * own);
        color = vec.mix(color, V{ 0.42, 0.32, 0.19 }, 0.45 * neck + 0.25 * dark + 0.4 * old);
        const flesh = V{ 0.46, 0.155, 0.135 } * splat(1 + 0.12 * vec.noise(x.p * splat(520), seed + 1));
        color = vec.mix(flesh, color, tooth);
        // What lies further back gets little light, and lips that part do not say so to `shut`.
        const back = @max(smooth(0.004, 0.032, s.front - x.p[2]), 1 - x.open);
        return .{
            .color = color * splat(1 - 0.85 * back),
            .height = 0.00002 * vec.noise(x.p * V{ 900, 160, 900 }, seed + 2) * tooth + 0.00005 * vec.noise(x.p * splat(700), seed + 3) * (1 - tooth),
            .roughness = std.math.lerp(0.34, 0.24, tooth) + 0.03 * stain,
            .mask = 0,
            .shut = 0.8 * back,
        };
    }
};

test "teeth are paler than the gums they stand in, and dark at the back" {
    var place: surface.Place = .{ .p = .{ 0, 1.5, 0.1 }, .n = .{ 0, 0, 1 }, .uv = @splat(0), .region = @splat(0) };
    const p: Painter = .{ .look = .{ .seed = 1 }, .front = 0.1, .meet = 1.5 };
    const gum = p.at(place);
    for (@import("model.zig").regions, &place.region) |name, *r| if (std.mem.eql(u8, name, "teeth")) {
        r.* = 1;
    };
    const tooth = p.at(place);
    place.p[2] = 0.04;
    try std.testing.expect(tooth.color[1] > 2 * gum.color[1] and p.at(place).color[1] < 0.5 * tooth.color[1]);
}
