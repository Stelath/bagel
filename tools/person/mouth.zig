//! Paints teeth, gums and tongue.

const std = @import("std");
const vec = @import("material").space;
const surface = @import("surface.zig");
const skin = @import("skin.zig");
const Look = @import("person.zig").Look;
const V = vec.V;
const smooth = vec.smooth;
const splat = vec.splat;

/// Subdivision rounds the opposing lip surfaces away from each other. Seal near contacts in the rest mesh only.
pub fn seal(gpa: std.mem.Allocator, s: surface.Surface) !void {
    const used = try gpa.alloc(bool, s.points.len);
    defer gpa.free(used);
    const by = try gpa.alloc(f32, s.points.len);
    defer gpa.free(by);
    @memset(by, 0);
    inline for (.{ "upper_lip", "lower_lip" }, .{ "lower_lip", "upper_lip" }, .{ -1.0, 1.0 }) |lip, other, up| {
        for (used, s.regions, s.normals) |*u, r, n| u.* = skin.of(r, other) > 0.1 and n[1] * up < -0.35;
        const near = try @import("hair.zig").Near.init(gpa, s, used, 0.002);
        for (s.points, s.normals, s.regions, by) |p, n, r, *d| {
            if (skin.of(r, lip) <= 0.1 or n[1] * up < 0.35) continue;
            const i = near.vertex(p) orelse continue;
            const across = s.points[i] - p;
            const gap = vec.dot(across, n);
            if (gap > 0 and vec.dot(n, s.normals[i]) < -0.4)
                d.* = (gap * 0.5 + 0.00006) * smooth(0.002, 0.0012, vec.length(across));
        }
    }
    for (s.points, s.normals, by) |*p, n, d| p.* += n * splat(d);
}

test "subdivision gaps close but a parted mouth stays open" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var points = [_]V{ .{ 0, 0.00045, 0 }, .{ 0, -0.00045, 0 }, .{ 0, 0.005, 0 } };
    var normals = [_]V{ .{ 0, -1, 0 }, .{ 0, 1, 0 }, .{ 0, -1, 0 } };
    var regions: [3]@import("model.zig").Region = @splat(@splat(0));
    for (@import("model.zig").regions, 0..) |name, i| {
        if (std.mem.eql(u8, name, "upper_lip")) regions[0][i] = 1;
        if (std.mem.eql(u8, name, "lower_lip")) regions[1][i] = 1;
    }
    regions[2] = regions[0];
    try seal(arena.allocator(), .{ .points = &points, .normals = &normals, .regions = &regions, .quads = &.{}, .uvs = &.{} });
    try std.testing.expect(points[0][1] <= points[1][1] and points[2][1] == 0.005);
}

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
        var color = V{ 0.49, 0.45, 0.38 } * splat(1 + 0.05 * stain + 0.10 * own);
        color = vec.mix(color, V{ 0.50, 0.40, 0.27 }, 0.45 * neck + 0.25 * dark + 0.4 * old);
        const flesh = V{ 0.46, 0.155, 0.135 } * splat(1 + 0.12 * vec.noise(x.p * splat(520), seed + 1));
        color = vec.mix(flesh, color, tooth);
        // What lies further back gets little light, and lips that part do not say so to `shut`.
        const back = @max(smooth(0.003, 0.026, s.front - x.p[2]), 1 - x.open);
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
