//! What a foot has and the model leaves out: its toes, which the model runs together, their nails and folds, tendons and veins.
//! All of it is laid out from the ball's joint of a foot as it stands.

const std = @import("std");
const vec = @import("material").space;
const surface = @import("surface.zig");
const hand = @import("hand.zig");
const V = vec.V;
const splat = vec.splat;
const smooth = vec.smooth;
const line = hand.line;

/// Metres out from the ball's joint and ahead of it, on a foot whose ankle is `long` from there: where the gap between two toes
/// begins, and where it ends.
const gaps = [4][2][2]f32{
    .{ .{ -0.012, 0.020 }, .{ -0.005, 0.068 } },
    .{ .{ 0.002, 0.026 }, .{ 0.007, 0.066 } },
    .{ .{ 0.015, 0.018 }, .{ 0.019, 0.060 } },
    .{ .{ 0.028, 0.005 }, .{ 0.032, 0.050 } },
};
const long = 0.148;
/// The toes' tips, and how wide and long half a nail and a nail are.
const tips = [5]struct { at: [2]f32, nail: [2]f32 }{
    .{ .at = .{ -0.0155, 0.0665 }, .nail = .{ 0.0078, 0.0125 } },
    .{ .at = .{ 0.000, 0.0650 }, .nail = .{ 0.0046, 0.0070 } },
    .{ .at = .{ 0.013, 0.0605 }, .nail = .{ 0.0043, 0.0064 } },
    .{ .at = .{ 0.0255, 0.0510 }, .nail = .{ 0.0040, 0.0058 } },
    .{ .at = .{ 0.0395, 0.0345 }, .nail = .{ 0.0036, 0.0052 } },
};
/// Half as wide as the toes on either side of a gap, and how deep it is.
const round = 0.0068;
const depth = 0.0070;

pub const Foot = struct {
    ankle: V,
    ball: V,
    lean: f32,
    seed: u32,

    /// Of the skin at `p`, which faces along `n`, as it stands.
    pub fn at(f: Foot, p: V, n: V) hand.Marks {
        var out: hand.Marks = .{};
        const side = std.math.sign(f.ball[0]);
        const size = vec.length(f.ball - f.ankle) / long;
        const x = side * (p[0] - f.ball[0]) / size;
        const z = (p[2] - f.ball[2]) / size;
        if (@abs(x) > 0.08 or z < -0.20 or z > 0.12) return out;
        const top = n[1];
        const wave = vec.noise(p * splat(330), f.seed + 1);
        out.palm = smooth(-0.3, -0.7, top);

        var toe: usize = 0;
        for (gaps, 0..) |g, k| {
            const t = (z - g[0][1]) / (g[1][1] - g[0][1]);
            const from = x - std.math.lerp(g[0][0], g[1][0], t);
            if (from > 0) toe = k + 1;
            // Two toes are two rounds that touch.
            const near = 1 - @min(@abs(from) / round, 1);
            const begun = smooth(-0.10, 0.30, t);
            out.swell -= depth * begun * (1 - @sqrt(1 - 0.92 * near * near)) / (1 - @sqrt(0.08));
            out.shade = @max(out.shade, smooth(-0.02, 0.25, t) * smooth(0.35, 0.95, near));
        }
        const tip = tips[toe];
        const back = tip.at[1] - z;
        // How far along the toe, from its tip to where it leaves the foot.
        const root = tip.at[1] - gaps[@min(toe, 3)][0][1];
        const on = smooth(root, 0.7 * root, back);
        const mid = if (toe == 0) 0.62 * root else 0.52 * root;
        const over = on * smooth(0.2, 0.7, top);
        const across = x - tip.at[0] + 0.12 * back;
        const joint = @exp(-(back - mid) * (back - mid) / (0.0055 * 0.0055)) * over;
        out.swell += 0.0014 * joint;
        out.knuckle += joint;
        out.crease += 0.00028 * joint * line(@mod((back - mid + 0.0006 * wave) / 0.0021, 1) - 0.5, 0.17);
        hand.nail(&out, across / tip.nail[0], (back - 0.0022) / tip.nail[1], tip.nail, smooth(0.05, 0.4, top), if (toe == 0) 1 else 0);

        // Tendons run from the ankle's front to each toe, and veins cross over them.
        const behind = smooth(0.030, 0.005, z) * smooth(0.2, 0.7, top);
        const share = std.math.clamp((z + 0.10) / 0.12, 0, 1);
        for (tips) |t| out.swell += f.lean * 0.0009 * behind * share * line(x - std.math.lerp(-0.012, t.at[0], share), 0.0021);
        out.vein = f.lean * behind * hand.veins(V{ x, 0, z }, f.seed + 2);
        out.swell += 0.0009 * out.vein;
        return out;
    }
};

/// Pushes toes and all into the points of `s`.
pub fn shape(s: surface.Surface, feet: *const [2]Foot) void {
    for (s.points, s.normals) |*p, n| if (p[1] < 0.2) {
        p.* += n * splat(feet[if (p[0] > 0) 0 else 1].at(p.*, n).swell);
    };
}

test "five toes with a nail each, and gaps between them that go in" {
    const f: Foot = .{ .ankle = .{ 0.172, 0.080, -0.049 }, .ball = .{ 0.189, 0.016, 0.084 }, .lean = 1, .seed = 5 };
    const up: V = .{ 0, 1, 0 };
    for (tips) |t| try std.testing.expect(f.at(f.ball + V{ t.at[0], 0.01, t.at[1] - 0.006 }, up).nail > 0.9);
    for (gaps) |g| {
        const x = f.at(f.ball + V{ 0.5 * (g[0][0] + g[1][0]), 0.01, 0.5 * (g[0][1] + g[1][1]) }, up);
        try std.testing.expect(x.swell < -0.004 and x.nail == 0);
    }
    try std.testing.expect(f.at(f.ball + V{ 0, -0.015, 0 }, -up).palm > 0.9);
}
