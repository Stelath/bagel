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

    pub fn of(s: surface.Surface, look: Look) Painter {
        var front: f32 = -9;
        for (s.quads) |q| front = @max(front, s.points[q[0]][2]);
        return .{ .look = look, .front = front };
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
        var color = V{ 0.70, 0.645, 0.545 } * splat(1 + 0.05 * stain);
        color = vec.mix(color, V{ 0.60, 0.48, 0.30 }, 0.45 * neck + 0.25 * dark + 0.4 * old);
        const flesh = V{ 0.46, 0.155, 0.135 } * splat(1 + 0.12 * vec.noise(x.p * splat(520), seed + 1));
        color = vec.mix(flesh, color, tooth);
        // What lies further back gets little light, and lips that part do not say so to `shut`.
        const back = smooth(0.010, 0.045, s.front - x.p[2]);
        return .{
            .color = color * splat(1 - 0.75 * back),
            .height = 0.00002 * vec.noise(x.p * V{ 900, 160, 900 }, seed + 2) * tooth + 0.00005 * vec.noise(x.p * splat(700), seed + 3) * (1 - tooth),
            .roughness = std.math.lerp(0.34, 0.24, tooth) + 0.03 * stain,
            .mask = 0,
            .shut = 0.75 * back,
        };
    }
};

test "teeth are paler than the gums they stand in, and dark at the back" {
    var place: surface.Place = .{ .p = .{ 0, 1.5, 0.1 }, .n = .{ 0, 0, 1 }, .uv = @splat(0), .region = @splat(0) };
    const p: Painter = .{ .look = .{ .seed = 1 }, .front = 0.1 };
    const gum = p.at(place);
    for (@import("model.zig").regions, &place.region) |name, *r| if (std.mem.eql(u8, name, "teeth")) {
        r.* = 1;
    };
    const tooth = p.at(place);
    place.p[2] = 0.04;
    try std.testing.expect(tooth.color[1] > 2 * gum.color[1] and p.at(place).color[1] < 0.5 * tooth.color[1]);
}
