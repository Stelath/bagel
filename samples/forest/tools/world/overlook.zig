//! Two authored places in the reference world. `vista` is a hilltop meadow above a wooded valley, with a long
//! cliff a kilometre away and layered hills behind it. `bank` is a steep flowering hillside over a gully.
//! Each is laid out in polar coordinates about its viewpoint: heights in metres above the ground at the
//! viewpoint, by azimuth (clockwise in degrees, 0 at `heading`) and by range in metres.
const std = @import("std");
const noise = @import("noise.zig");
const pool = @import("pool.zig");
const erosion = @import("erosion.zig");
const Kind = @import("placement.zig").Kind;

const Polar = struct { a: f32, r: f32 };

pub const Site = struct {
    eye: [2]f32,
    /// World direction of azimuth 0, degrees clockwise from north (-z).
    heading: f32,
    /// Height of the ground at the viewpoint.
    base: f32,

    fn polar(s: Site, x: f32, z: f32) Polar {
        const dx = x - s.eye[0];
        const dz = z - s.eye[1];
        const turn = std.math.atan2(dx, -dz) * std.math.deg_per_rad - s.heading;
        return .{ .a = @mod(turn, 360), .r = @sqrt(dx * dx + dz * dz) };
    }

    pub fn at(s: Site, a: f32, r: f32) [2]f32 {
        const t = (a + s.heading) * std.math.rad_per_deg;
        return .{ s.eye[0] + r * @sin(t), s.eye[1] - r * @cos(t) };
    }
};

pub const vista: Site = .{ .eye = .{ -1000, 1400 }, .heading = 150, .base = 320 };
pub const bank: Site = .{ .eye = .{ 2600, -2700 }, .heading = 290, .base = 160 };

const vale_range = [_]f32{ 0, 12, 25, 45, 75, 110, 155, 220, 320, 480, 700, 1000, 1400 };
const vale = [_][13]f32{
    .{ 0, -3, -6.8, -12.7, -19.9, -27.4, -38.2, -58.1, -93.2, -148.2, -203.2, -243.2, -253.2 },
    .{ 0, -3.2, -7, -12.9, -19.9, -27.2, -39.8, -57.8, -96.2, -148.2, -203.2, -248.2, -260.2 },
    .{ 0, -2.6, -6.1, -12.7, -21.6, -31.2, -43.2, -64.1, -98.2, -148.2, -203.2, -248.2, -260.2 },
    .{ 0, -2.1, -5.4, -11.7, -20.5, -30.2, -42.2, -61.9, -93.2, -138.2, -188.2, -228.2, -238.2 },
    .{ 0, -1.5, -3.8, -9.2, -16.5, -25.2, -38.4, -58.2, -86.4, -128.2, -178.2, -220.2, -228.2 },
    .{ 0, -0.6, -2, -4.2, -8.6, -14.2, -21.9, -33.2, -51, -78.2, -110.4, -148.2, -188.2 },
    .{ 0, 0.2, 0.6, 0.8, -0.4, -3.2, -8.6, -18.2, -31.5, -48.2, -60.4, -68.2, -68.2 },
    .{ 0, 0.5, 1.4, 2.8, 3.8, 1.8, -2, -8.2, -16.8, -28.2, -39.9, -48.2, -48.2 },
    .{ 0, 0.9, 2.2, 4.5, 7.8, 8.8, 6.9, 1.8, -6.2, -18.2, -29.9, -38.2, -38.2 },
    .{ 0, 1.4, 3.3, 6.6, 11.8, 12.8, 11, 5.8, -3.6, -18.2, -30.1, -38.2, -38.2 },
    .{ 0, 1.7, 4.6, 9.3, 14.4, 16.8, 14.1, 9.5, 1.8, -12, -28.2, -38.2, -38.2 },
    .{ 0, 2, 5.4, 11, 16.9, 18.2, 15.1, 9.9, 1.8, -11.5, -30.2, -43.2, -43.2 },
    .{ 0, 2.2, 5.9, 12, 19.4, 20.5, 16.8, 10.9, 1.8, -12, -30.6, -43.2, -43.2 },
    .{ 0, 2.3, 6.1, 12.6, 20.6, 21.2, 16.8, 10, -0.2, -14, -31.6, -43.2, -43.2 },
    .{ 0, 1.9, 5.1, 10.7, 17.1, 17.8, 13.8, 7.1, -3.2, -16.3, -32.6, -43.2, -43.2 },
    .{ 0, 0.8, 2.7, 7.1, 12, 12, 7.8, 0.9, -10.2, -25.8, -38.2, -38.2, -38.2 },
    .{ 0, 0.6, 2, 5, 7.1, 6.2, 1.8, -6, -18.2, -31.6, -43.2, -48.2, -48.2 },
    .{ 0, -0.2, 0.4, 1.6, 2.3, 1.3, -2.2, -8.8, -20.2, -35.8, -48.2, -48.2, -48.2 },
    .{ 0, -1.3, -2.3, -3.5, -4.2, -4.2, -2.6, -5.2, -23.2, -41.1, -58.2, -73.2, -73.2 },
    .{ 0, -1.9, -4.2, -7.6, -9.2, -8.5, -6.7, -8.2, -28.2, -53.2, -73.2, -83.2, -88.2 },
    .{ 0, -2.2, -5.7, -11.7, -13.6, -13, -10.6, -9.9, -28.2, -56.2, -83.2, -98.2, -98.2 },
    .{ 0, -2.5, -5.7, -10.9, -16.1, -19, -19.3, -16.2, -38.2, -70.2, -98.2, -113.2, -108.2 },
    .{ 0, -2.7, -6, -11.2, -17.1, -22.2, -25.4, -27.1, -56.4, -108.2, -148.2, -158.2, -148.2 },
    .{ 0, -2.8, -6.4, -12, -19, -25.2, -29.3, -31, -63.4, -128.2, -188.2, -213.2, -218.2 },
};
const upland_range = [_]f32{ 600, 800, 1000, 1300, 1700, 2200, 2800, 3500, 4400 };
const upland = [_][9]f32{
    .{ -78.2, -58.2, -33.1, 7.8, 43.6, 107.1, 168.8, 181.8, 181.8 },
    .{ -48.2, -38.2, -28.2, -8.1, 55.7, 154.7, 238.7, 241.8, 241.8 },
    .{ -56.2, -46.2, -36.2, -21.8, 31.8, 134.6, 197.6, 191.8, 191.8 },
    .{ -193.2, -159.9, -126.6, -76.6, 1.8, 158.6, 171.8, 171.8, 171.8 },
    .{ -283.2, -233.2, -183.2, -108.2, -8.2, 137.1, 151.8, 151.8, 151.8 },
    .{ -388.2, -334.9, -281.6, -201.6, -95.2, 53.6, 111.8, 111.8, 111.8 },
    .{ -213.8, -217, -220.2, -226.2, -223.8, -188.2, -88.2, -88.2, -88.2 },
    .{ -150.2, -164.2, -178.2, -203.3, -215.9, -220.6, -223.1, -223.2, -223.2 },
    .{ -58.2, -97.2, -128.2, -153.4, -176.9, -194.2, -207.1, -208.2, -208.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -38.2, -50.8, -58.2, -58.3, -58.2, -58.2, -58.2, -58.2, -58.2 },
    .{ -35.8, 24.4, 89.7, 87.2, 32.8, 1.8, 1.8, 1.8, 1.8 },
    .{ -28.2, 54.1, 124.4, 117.7, 57.3, 31.8, 31.8, 31.8, 31.8 },
    .{ -51.6, 16.1, 81.8, 131.1, 96.8, 61.8, 61.8, 61.8, 61.8 },
    .{ -51.6, -4.7, 41.8, 112.4, 132, 101.8, 101.8, 101.8, 101.8 },
    .{ -58.2, -28.2, 1.8, 46.5, 116.7, 131.2, 121.8, 121.8, 121.8 },
    .{ -101.2, -87.2, -73.2, -54.7, 4.2, 40.1, 74.5, 181.8, 291.8 },
    .{ -97.5, -90.4, -83.2, -74.7, -58.2, 71.8, 87.4, 191.8, 326.8 },
    .{ -120.2, -104.2, -88.2, -66, -22.8, 61.8, 188.5, 191.8, 191.8 },
    .{ -78.2, -89.4, -98.2, -72, 2.8, 74.6, 154.4, 181.8, 181.8 },
    .{ -93.2, -101.4, -79.6, -16.4, 11.8, 96.5, 123.8, 151.8, 151.8 },
    .{ -83.2, -103.2, -108.2, -93.2, 47.3, 113.9, 91.8, 61.8, 61.8 },
    .{ -70.2, -43.2, -14, 56, 76.8, 41.8, 81.8, 101.8, 101.8 },
    .{ -88.2, -46, 6, 18, 27.7, 41.8, 71.8, 216.8, 216.8 },
    .{ -56, -40, 4, 6, 27.7, 76.8, 126.8, 191.8, 191.8 },
};
const slope_range = [_]f32{ 0, 5, 9, 14, 20, 28, 40, 60, 100, 160, 240, 350, 500, 800, 1200 };
const slope = [_][15]f32{
    .{ 0, 1, 2.1, 3.7, 5.7, 8.4, 12.4, 19.9, 36.2, 60.7, 92.2, 112.5, 125.3, 131.9, 131.9 },
    .{ 0, 1.2, 2.5, 4.2, 6.4, 9.2, 12.9, 20.2, 35.5, 57.2, 84, 102.3, 115.1, 121.9, 121.9 },
    .{ 0, 1.3, 2.6, 4.4, 6.6, 9.3, 12.9, 19.8, 33.8, 52.8, 76.4, 90.3, 98.1, 101.9, 101.9 },
    .{ 0, 1.3, 2.4, 3.9, 5.5, 7.7, 10.9, 16.4, 27.3, 42.1, 59, 70.2, 77.8, 81.9, 81.9 },
    .{ 0, 0.9, 1.7, 2.6, 3.6, 4.9, 6.9, 10, 15.6, 23.1, 32.7, 38.1, 40.7, 41.9, 41.9 },
    .{ 0, 0.5, 1, 1.4, 1.7, 2.1, 2.9, 4, 5.6, 7.2, 10.6, 11.9, 11.9, 11.9, 11.9 },
    .{ 0, -0.1, -0.1, -0.1, -0.4, -0.7, -1.1, -2.1, -4.1, -6.3, -7.7, -8.1, -8.1, -8.1, -8.1 },
    .{ 0, -0.6, -1.1, -1.7, -2.5, -3.5, -5.1, -7.3, -10.8, -14.5, -17.3, -18.1, -18.1, -18.1, -18.1 },
    .{ 0, -1, -2, -3.2, -4.5, -6.2, -8.6, -11.6, -16.2, -20.5, -23.3, -24.1, -24.1, -24.1, -24.1 },
    .{ 0, -1.3, -2.6, -4.1, -5.8, -7.9, -10.6, -14.3, -19.4, -23.2, -23.9, -21.6, -8.1, -8.1, -8.1 },
    .{ 0, -1.5, -3, -4.8, -6.6, -9, -12.1, -16.2, -21.2, -24.1, -21.6, -10, 21.9, 21.9, 21.9 },
    .{ 0, -1.6, -3.1, -5, -7, -9.6, -13.1, -17, -21.5, -24, -16.9, 3.8, 41.9, 41.9, 41.9 },
    .{ 0, -1.6, -3.1, -5.4, -7.2, -9.1, -12.9, -17.2, -21.4, -23.9, -11.2, 31.9, 51.9, 51.9, 51.9 },
    .{ 0, -1.6, -3.1, -5.5, -7.3, -9.3, -13.7, -17.5, -20.9, -23.9, -6, 38.6, 56.9, 56.9, 56.9 },
    .{ 0, -1.6, -3.1, -5.6, -7.5, -9.5, -14.3, -17.1, -20.1, -24.1, -1.3, 48.9, 61.9, 91.9, 99.4 },
    .{ 0, -1.7, -3.3, -6.1, -8.4, -10.8, -12.9, -15.1, -19.1, -22.6, -6.3, 39.9, 48.5, 91.9, 99.5 },
    .{ 0, -1.8, -3.4, -6.1, -7.9, -9.5, -8.9, -12.1, -18.1, -21.6, -9, 8.2, 38.9, 113.9, 115.2 },
    .{ 0, -1.9, -3.5, -5.7, -7.8, -7.9, -1.6, 0.4, -10.1, -12.1, 1.9, 26.9, 65.9, 144.9, 144.1 },
    .{ 0, -1.7, -3.1, -5.1, -5.9, -5.5, 0.2, 7.1, 4.9, 9.3, 31.5, 64.5, 98.5, 121.9, 116.9 },
    .{ 0, -1.3, -2.5, -4.5, -6, -3.7, 1.9, 9.6, 17, 26.4, 45.3, 66, 80.1, 97.9, 101.9 },
    .{ 0, -0.8, -1.6, -3.4, -4, -2.3, 2.9, 10.5, 23.3, 45.5, 76.4, 98.4, 113.7, 121.9, 121.9 },
    .{ 0, -0.7, -0.9, -1.5, -0.7, 1.8, 6.1, 13.8, 30.5, 55.8, 86.9, 108.4, 123.7, 131.9, 131.9 },
    .{ 0, 0, 0.6, 1, 2.9, 5.6, 9.9, 17.7, 34.7, 61, 95.4, 118.5, 133.8, 141.9, 141.9 },
    .{ 0, 0.5, 1.8, 3.2, 4.9, 7.4, 11.4, 18.9, 35.4, 61, 95.3, 118.5, 133.8, 141.9, 141.9 },
};

/// `[azimuth, value]` pairs in rising order, joined smoothly around the circle.
fn around(comptime points: []const [2]f32, a: f32) f32 {
    var i: usize = points.len - 1;
    for (points, 0..) |p, k| {
        if (p[0] > a) break;
        i = k;
    }
    if (a < points[0][0]) i = points.len - 1;
    const p = points[i];
    const q = points[(i + 1) % points.len];
    const span = @mod(q[0] - p[0], 360);
    const t = @mod(a - p[0], 360) / span;
    return std.math.lerp(p[1], q[1], t * t * (3 - 2 * t));
}

/// Monotone cubic between a row's knots, level beyond them.
fn along(knots: []const f32, row: []const f32, r: f32) f32 {
    const last = knots.len - 1;
    if (r <= knots[0]) return row[0];
    if (r >= knots[last]) return row[last];
    var i: usize = 0;
    while (knots[i + 1] <= r) i += 1;
    const Slope = struct {
        fn at(x: []const f32, y: []const f32, k: usize) f32 {
            if (k == 0) return (y[1] - y[0]) / (x[1] - x[0]);
            if (k == x.len - 1) return 0;
            const a = (y[k] - y[k - 1]) / (x[k] - x[k - 1]);
            const b = (y[k + 1] - y[k]) / (x[k + 1] - x[k]);
            return if (a * b <= 0) 0 else 2 * a * b / (a + b);
        }
    };
    const h = knots[i + 1] - knots[i];
    const t = (r - knots[i]) / h;
    const u = 1 - t;
    return u * u * (1 + 2 * t) * row[i] + t * t * (3 - 2 * t) * row[i + 1] +
        h * t * u * (u * Slope.at(knots, row, i) - t * Slope.at(knots, row, i + 1));
}

fn surface(knots: []const f32, rows: anytype, p: Polar) f32 {
    const n = rows.len;
    const f = p.a / 360 * @as(f32, @floatFromInt(n));
    const i: usize = @intFromFloat(@floor(f));
    const t = f - @floor(f);
    var v: [4]f32 = undefined;
    for (&v, 0..) |*o, k| o.* = along(knots, &rows[(i + n + k - 1) % n], p.r);
    // Catmull-Rom around the circle.
    return v[1] + 0.5 * t * (v[2] - v[0] + t * (2 * v[0] - 5 * v[1] + 4 * v[2] - v[3] + t * (3 * (v[1] - v[2]) + v[3] - v[0])));
}

/// Range of the foot of the upland, and how many metres it takes to climb onto it: a cliff ahead, slopes elsewhere.
const edge_range = [_][2]f32{ .{ 0, 950 }, .{ 5, 1010 }, .{ 10, 1090 }, .{ 15, 1190 }, .{ 19, 1290 }, .{ 26, 1390 }, .{ 30, 1450 }, .{ 45, 1600 }, .{ 70, 1500 }, .{ 100, 800 }, .{ 260, 800 }, .{ 300, 900 }, .{ 320, 700 }, .{ 333, 600 }, .{ 340, 640 }, .{ 347, 700 }, .{ 352, 790 }, .{ 357, 900 } };
const edge_width = [_][2]f32{ .{ 0, 26 }, .{ 36, 26 }, .{ 60, 500 }, .{ 312, 500 }, .{ 326, 26 } };

/// Chutes worn into the face: azimuth, degrees across, and metres they cut back.
const chutes = [_][3]f32{ .{ 17.8, 0.8, 42 }, .{ 25.2, 1.1, 52 }, .{ 27.9, 0.8, 46 }, .{ 9.5, 0.5, 20 }, .{ 34.5, 0.9, 34 }, .{ 358, 1.0, 40 } };
/// How far the face is cut back at azimuth `a`, metres.
fn chute(a: f32) f32 {
    var cut: f32 = 0;
    for (chutes) |c| {
        const turn = (@mod(a - c[0] + 180, 360) - 180) / c[1];
        cut = @max(cut, c[2] * @exp(-turn * turn));
    }
    return cut;
}

/// Metres past the cliff's lip, which buttresses and flutes break up.
fn beyondCliff(p: Polar) f32 {
    const foot = around(&edge_range, p.a);
    const run = p.a * std.math.rad_per_deg * foot;
    const width = around(&edge_width, p.a);
    const rough = noise.smoothstep(200, 40, width);
    const buttress = 46 * noise.fbm(run / 170, 3.1, 611, 2, 0.5) + 11 * noise.ridged(run / 60, 7.7, 612, 2, 0.5);
    return p.r - foot - rough * buttress;
}

fn vistaHeight(p: Polar, x: f32, z: f32) f32 {
    const past = beyondCliff(p);
    // A chute leans back as far as it cuts, over its foot, which stays in line.
    const width = around(&edge_width, p.a) + chute(p.a);
    const low = surface(&vale_range, vale, p);
    // The brow rounds off over a dozen metres: the height samples draw a sharp one as a saw.
    const brow = if (width < 100) std.math.clamp(21 + chute(p.a) - past, 0, 12) else 0;
    const high = surface(&upland_range, upland, p) - 0.07 * brow * brow;
    const talus = 34 * noise.smoothstep(-150, 0, past) * noise.smoothstep(200, 40, width);
    // The face leans back a little below its lip.
    const t = std.math.clamp((past - 0.5 * chute(p.a)) / width + 0.5, 0, 1);
    const face = std.math.lerp(low + talus, high, if (width < 100) 0.86 * t + 0.14 * noise.smoothstep(0, 1, t) else noise.smoothstep(0, 1, t));
    const far = noise.smoothstep(230, 700, p.r);
    const hills = 26 * noise.warped(x / 520, z / 520, 621, 4, 0.6) + 5 * noise.fbm(x / 90, z / 90, 622, 3, 0.5);
    const sward = 0.32 * noise.fbm(x / 24, z / 24, 623, 3, 0.5);
    return face + far * hills + sward;
}

fn bankHeight(p: Polar, x: f32, z: f32) f32 {
    const far = noise.smoothstep(90, 500, p.r);
    const hills = 20 * noise.warped(x / 380, z / 380, 631, 4, 0.6) + 4 * noise.fbm(x / 80, z / 80, 632, 3, 0.5);
    return surface(&slope_range, slope, p) + far * hills + 0.34 * noise.fbm(x / 13, z / 13, 633, 3, 0.5) * noise.smoothstep(2, 8, p.r);
}

// How far each place reaches before the world's own terrain returns, clear of the main stream to the north.
const vista_reach = [_][2]f32{ .{ 0, 4000 }, .{ 60, 3000 }, .{ 80, 1500 }, .{ 100, 900 }, .{ 200, 900 }, .{ 225, 1500 }, .{ 240, 1700 }, .{ 250, 1850 }, .{ 256, 2150 }, .{ 262, 2700 }, .{ 270, 3700 }, .{ 280, 4900 }, .{ 330, 4900 } };
/// The share of the reach that is all authored. Out of sight it gives way early, to run gently into the old hills.
const vista_core = [_][2]f32{ .{ 0, 0.8 }, .{ 60, 0.7 }, .{ 85, 0.35 }, .{ 200, 0.35 }, .{ 225, 0.75 }, .{ 330, 0.8 } };

const Shape = struct { weight: f32, height: f32 };
fn shape(x: f32, z: f32) Shape {
    const ragged = 1 - 0.32 * noise.smoothstep(-0.4, 0.4, noise.fbm(x / 620, z / 620, 601, 3, 0.5));
    const v = vista.polar(x, z);
    const reach = around(&vista_reach, v.a) * ragged;
    if (v.r < reach) return .{ .weight = noise.smoothstep(reach, around(&vista_core, v.a) * reach, v.r), .height = vista.base + vistaHeight(v, x, z) };
    const b = bank.polar(x, z);
    const end = 1390 * ragged;
    if (b.r < end) return .{ .weight = noise.smoothstep(end, 0.6 * end, b.r), .height = bank.base + bankHeight(b, x, z) };
    return .{ .weight = 0, .height = 0 };
}

/// Lays both places over `h` (n by n samples), then lets water cut the authored hills on `coarse` cells, so that
/// their slopes carry gullies and spurs. The meadows and the cliff keep their drawn shape.
pub fn terrain(gpa: std.mem.Allocator, h: []f32, n: usize, spacing: f32) !void {
    const half = @as(f32, @floatFromInt(n)) * spacing / 2;
    const factor = 8;
    const m = n / factor;
    const cell = spacing * factor;
    const drawn = try gpa.alloc(f32, m * m);
    defer gpa.free(drawn);
    const Coarse = struct { h: []const f32, out: []f32, n: usize, m: usize, cell: f32, half: f32 };
    pool.forRows(m, Coarse{ .h = h, .out = drawn, .n = n, .m = m, .cell = cell, .half = half }, struct {
        fn row(c: Coarse, k: usize) void {
            for (0..c.m) |i| {
                const s = shape((@as(f32, @floatFromInt(i)) + 0.5) * c.cell - c.half, (@as(f32, @floatFromInt(k)) + 0.5) * c.cell - c.half);
                c.out[k * c.m + i] = std.math.lerp(c.h[(k * factor + factor / 2) * c.n + i * factor + factor / 2], s.height, s.weight);
            }
        }
    }.row);
    const cut = try gpa.dupe(f32, drawn);
    defer gpa.free(cut);
    const flat = try gpa.alloc(f32, m * m);
    defer gpa.free(flat);
    @memset(flat, 0);
    try erosion.erode(gpa, cut, flat, flat, m, cell, .{ .iterations = 60, .k_dt = 0.009, .uplift_dt = 0, .d_dt = 16, .diffusion_steps = 1 });
    // Only the cutting: what settles in hollows would flatten the valley floors.
    for (cut, drawn) |*c, d| c.* = @min(0, c.* - d);
    const Fine = struct { h: []f32, cut: []const f32, n: usize, m: usize, spacing: f32, half: f32 };
    pool.forRows(n, Fine{ .h = h, .cut = cut, .n = n, .m = m, .spacing = spacing, .half = half }, struct {
        fn row(c: Fine, k: usize) void {
            const z = @as(f32, @floatFromInt(k)) * c.spacing - c.half;
            for (0..c.n) |i| {
                const x = @as(f32, @floatFromInt(i)) * c.spacing - c.half;
                const s = shape(x, z);
                if (s.weight == 0) continue;
                c.h[k * c.n + i] = std.math.lerp(c.h[k * c.n + i], s.height + carved(c.cut, c.m, i, k) * wild(x, z), s.weight);
            }
        }
        fn carved(d: []const f32, side: usize, i: usize, k: usize) f32 {
            const fx = std.math.clamp((@as(f32, @floatFromInt(i)) - factor / 2) / factor, 0, @as(f32, @floatFromInt(side)) - 1.001);
            const fz = std.math.clamp((@as(f32, @floatFromInt(k)) - factor / 2) / factor, 0, @as(f32, @floatFromInt(side)) - 1.001);
            const ix: usize = @intFromFloat(fx);
            const iz: usize = @intFromFloat(fz);
            const u = noise.smoothstep(0, 1, fx - @floor(fx));
            const v = noise.smoothstep(0, 1, fz - @floor(fz));
            const j = iz * side + ix;
            return std.math.lerp(std.math.lerp(d[j], d[j + 1], u), std.math.lerp(d[j + side], d[j + side + 1], u), v);
        }
    }.row);
}

/// Where erosion may cut: not in the near meadows, nor within a stone's throw of the cliff.
fn wild(x: f32, z: f32) f32 {
    const v = vista.polar(x, z);
    if (v.r < around(&vista_reach, v.a)) return noise.smoothstep(260, 520, v.r) * @max(noise.smoothstep(30, 160, @abs(beyondCliff(v))), noise.smoothstep(40, 200, around(&edge_width, v.a)));
    return noise.smoothstep(120, 260, bank.polar(x, z).r);
}

pub const Cover = struct { weight: f32 = 0, wood: f32 = 0, shrub: f32 = 0, rock: f32 = 0, grass: f32 = 0, flowers: f32 = 0, tangle: f32 = 0 };

/// Range at which the open meadow around each viewpoint gives way to trees.
const vista_field = [_][2]f32{ .{ 0, 152 }, .{ 15, 158 }, .{ 30, 154 }, .{ 33, 48 }, .{ 36, 27 }, .{ 45, 22 }, .{ 57, 18 }, .{ 66, 19 }, .{ 75, 25 }, .{ 90, 28 }, .{ 110, 32 }, .{ 122, 38 }, .{ 135, 47 }, .{ 146, 74 }, .{ 158, 92 }, .{ 170, 108 }, .{ 180, 150 }, .{ 240, 300 }, .{ 255, 340 }, .{ 270, 390 }, .{ 300, 420 }, .{ 315, 400 }, .{ 330, 350 }, .{ 345, 335 }, .{ 352, 190 } };
const bank_field = [_][2]f32{ .{ 0, 45 }, .{ 30, 48 }, .{ 90, 60 }, .{ 120, 120 }, .{ 210, 190 }, .{ 225, 178 }, .{ 240, 172 }, .{ 255, 112 }, .{ 268, 74 }, .{ 285, 72 }, .{ 300, 58 }, .{ 312, 40 }, .{ 330, 36 }, .{ 345, 40 } };

const Glade = struct { a: f32, r: f32, across: f32, deep: f32, rough: f32 = 0.3 };
/// Fields in the far woods: azimuth and range of the middle, half width across and in depth in metres, and how far the
/// wood's edge wanders: little about a mown field, enough about the openings on the hill to break them up.
const vista_glades = [_]Glade{
    .{ .a = 337.5, .r = 880, .across = 62, .deep = 48 },
    .{ .a = 341, .r = 915, .across = 70, .deep = 66 },
    .{ .a = 344.6, .r = 960, .across = 60, .deep = 44 },
    .{ .a = 330, .r = 1130, .across = 62, .deep = 52 },
    .{ .a = 357, .r = 1230, .across = 130, .deep = 60 },
    .{ .a = 5, .r = 1330, .across = 80, .deep = 40 },
    .{ .a = 310, .r = 1330, .across = 150, .deep = 95 },
    .{ .a = 329, .r = 700, .across = 45, .deep = 20 },
    .{ .a = 31, .r = 1580, .across = 46, .deep = 95, .rough = 0.8 },
    .{ .a = 29.4, .r = 1700, .across = 44, .deep = 75, .rough = 1 },
    .{ .a = 32.6, .r = 1770, .across = 52, .deep = 90, .rough = 1 },
    .{ .a = 34.4, .r = 1920, .across = 56, .deep = 110, .rough = 1 },
    .{ .a = 36.2, .r = 2080, .across = 56, .deep = 110, .rough = 1 },
    .{ .a = 38.4, .r = 2250, .across = 66, .deep = 105, .rough = 0.8 },
    .{ .a = 40.8, .r = 1950, .across = 26, .deep = 90, .rough = 0.8 },
    .{ .a = 27, .r = 1960, .across = 24, .deep = 45, .rough = 0.8 },
    .{ .a = 24, .r = 2080, .across = 30, .deep = 34, .rough = 0.8 },
    .{ .a = 19, .r = 1720, .across = 24, .deep = 40, .rough = 0.8 },
    .{ .a = 7, .r = 2650, .across = 130, .deep = 60 },
    .{ .a = 253, .r = 1520, .across = 80, .deep = 60 },
    .{ .a = 247, .r = 1290, .across = 60, .deep = 40 },
    .{ .a = 258, .r = 1230, .across = 60, .deep = 35 },
    .{ .a = 232, .r = 1090, .across = 55, .deep = 30 },
};
const bank_glades = [_]Glade{ .{ .a = 216, .r = 262, .across = 48, .deep = 26 }, .{ .a = 226, .r = 300, .across = 26, .deep = 14 } };

/// Metres the turf runs in under a wood's outer crowns, so that no bare soil shows below them.
const under = 9;

/// How open the glades of `list` leave the wood at `p`, and how far their turf does.
fn glade(list: []const Glade, p: Polar, ragged: f32, wander: f32) [2]f32 {
    var open = [2]f32{ 0, 0 };
    for (list) |g| {
        const turn = @mod(p.a - g.a + 180, 360) - 180;
        const u = turn * std.math.rad_per_deg * p.r / g.across;
        const v = (p.r - g.r) / g.deep;
        const size = @min(g.across, g.deep);
        // Metres outside the edge, about.
        const out = (@sqrt(u * u + v * v) - 1) * size + g.rough * (10 * ragged + 70 * wander);
        open[0] = @max(open[0], noise.smoothstep(4, -4, out));
        open[1] = @max(open[1], noise.smoothstep(under + 4, under - 4, out));
    }
    return open;
}

/// The gravel floor of the gully, `[azimuth, range]` along it from the viewpoint of `bank`.
const gully = [_][2]f32{ .{ 306, 15 }, .{ 285, 16 }, .{ 265, 17 }, .{ 248, 19 }, .{ 232, 24 }, .{ 222, 33 }, .{ 217, 47 }, .{ 214, 70 }, .{ 212, 104 } };
pub fn gravel(x: f32, z: f32) f32 {
    if (@abs(x - bank.eye[0]) > 130 or @abs(z - bank.eye[1]) > 130) return 0;
    var nearest: f32 = 1e9;
    var width: f32 = 0;
    for (gully[0 .. gully.len - 1], gully[1..], 0..) |p, q, i| {
        const a = bank.at(p[0], p[1]);
        const b = bank.at(q[0], q[1]);
        const d = [2]f32{ b[0] - a[0], b[1] - a[1] };
        const t = std.math.clamp(((x - a[0]) * d[0] + (z - a[1]) * d[1]) / (d[0] * d[0] + d[1] * d[1]), 0, 1);
        const u = x - a[0] - t * d[0];
        const v = z - a[1] - t * d[1];
        const away = @sqrt(u * u + v * v);
        if (away < nearest) {
            nearest = away;
            width = 0.8 + 0.2 * (@as(f32, @floatFromInt(i)) + t);
        }
    }
    return noise.smoothstep(width + 0.9, width - 0.5, nearest + 0.8 * noise.gradient(x / 3.1, z / 3.1, 641));
}

/// How much of the turf of the flowering bank gives way to a leafy tangle: from a few steps out, over the gully and
/// up to the foot of the trees, in patches, thickest beside the gravel.
fn tangle(p: Polar, x: f32, z: f32) f32 {
    if (p.r > 60) return 0;
    const patch = 7 * noise.fbm(x / 9, z / 9, 655, 3, 0.55);
    const ahead = noise.smoothstep(214, 232, p.a) * noise.smoothstep(338, 318, p.a);
    return ahead * noise.smoothstep(7, 13, p.r + patch) * noise.smoothstep(37, 25, p.r + patch);
}

pub fn cover(x: f32, z: f32) Cover {
    const ragged = noise.fbm(x / 26, z / 26, 651, 3, 0.55);
    const patch = noise.fbm(x / 14, z / 14, 652, 3, 0.55);
    const drift = noise.smoothstep(-0.25, 0.3, noise.fbm(x / 19, z / 11, 653, 3, 0.55));
    const v = vista.polar(x, z);
    const reach = around(&vista_reach, v.a);
    if (v.r < reach) {
        const field = around(&vista_field, v.a);
        const loose = @min(1, field / 120);
        const past_field = v.r - field + 22 * loose * ragged;
        const outside = noise.smoothstep(-2, 5 + 7 * loose, past_field);
        const glades = glade(&vista_glades, v, ragged, noise.fbm(x / 88, z / 88, 654, 2, 0.5));
        const open = @max(1 - outside, glades[0]);
        const turf = @max(noise.smoothstep(under + 5, under - 4, past_field), glades[1]);
        const past = beyondCliff(v);
        const wall = noise.smoothstep(200, 40, around(&edge_width, v.a));
        const cliff = noise.smoothstep(-30, -18, past) * noise.smoothstep(25, 21, past - chute(v.a)) * wall;
        // Turf holds the lip, where trees would hang over the drop. It starts clear of the face, which a texel would smear it down.
        const lip = noise.smoothstep(16, 19, past - chute(v.a)) * wall * @as(f32, if (past - chute(v.a) < 25) 1 else 0);
        const margin = 4 * open * (1 - open);
        return .{
            .weight = noise.smoothstep(reach, 0.86 * reach, v.r),
            .wood = (1 - open) * (1 - cliff),
            .shrub = (1 - cliff) * (0.5 * margin + (1 - open) * 0.1 * noise.smoothstep(0, 0.4, patch)),
            .grass = @max(turf * (1 - cliff), lip * (1 - (1 - open) * (1 - cliff))),
            .flowers = open * (0.14 + 0.40 * drift) * noise.smoothstep(170, 60, v.r),
        };
    }
    const b = bank.polar(x, z);
    if (b.r < 1350) {
        const field = around(&bank_field, b.a);
        const outside = noise.smoothstep(-2, 6, b.r - field + 9 * ragged);
        const glades = glade(&bank_glades, b, ragged, 0);
        const open = @max(1 - outside, glades[0]);
        const bed = gravel(x, z);
        const turf = (1 - bed) * @max(noise.smoothstep(under + 5, under - 4, b.r - field + 9 * ragged), glades[1]);
        const leafy = 0.8 * tangle(b, x, z);
        return .{
            .weight = noise.smoothstep(1350, 1100, b.r),
            .wood = 1 - open,
            .shrub = (1 - bed) * (2 * open * (1 - open) + (1 - open) * 0.12 * noise.smoothstep(0, 0.4, patch) + open * 0.05 * noise.smoothstep(0.2, 0.5, patch)),
            .rock = 0.5 * bed,
            .grass = turf * (1 - leafy),
            .tangle = turf * leafy,
            .flowers = open * (1 - bed) * (0.45 + 0.55 * drift),
        };
    }
    return .{};
}

pub const Tree = struct { site: Site, a: f32, r: f32, kind: Kind, scale: f32 };
/// The trees and bushes that stand alone or frame the view.
/// A tree's place in the list sets its turn: the broad one stands where its open side faces the overlook.
pub const trees = [_]Tree{
    .{ .site = vista, .a = 199, .r = 74, .kind = .bush_tree, .scale = 1.75 },
    // The group right of the overlook: a dense round tree, a broad one with its fork showing, an open one on the rise behind, and bushes at their feet.
    .{ .site = vista, .a = 50.7, .r = 25, .kind = .layered_tree, .scale = 0.90 },
    .{ .site = vista, .a = 32, .r = 28.5, .kind = .bush_tree, .scale = 0.85 },
    .{ .site = vista, .a = 36.3, .r = 27.6, .kind = .dome_tree, .scale = 0.93 },
    .{ .site = vista, .a = 43.5, .r = 33, .kind = .layered_tree, .scale = 0.68 },
    .{ .site = vista, .a = 47, .r = 19.5, .kind = .bush_tree, .scale = 0.30 },
    .{ .site = vista, .a = 53.5, .r = 19, .kind = .bush_tree, .scale = 0.34 },
    .{ .site = vista, .a = 60, .r = 31, .kind = .airy_tree, .scale = 1.05 },
    .{ .site = vista, .a = 64.5, .r = 24, .kind = .layered_tree, .scale = 0.58 },
    .{ .site = vista, .a = 70, .r = 24, .kind = .dome_tree, .scale = 0.90 },
    .{ .site = bank, .a = 280, .r = 34, .kind = .field_beech, .scale = 0.82 },
    .{ .site = bank, .a = 302, .r = 29, .kind = .field_beech, .scale = 0.80 },
    .{ .site = bank, .a = 311, .r = 34, .kind = .field_beech, .scale = 0.74 },
    .{ .site = bank, .a = 232.5, .r = 33, .kind = .field_beech, .scale = 0.60 },
    .{ .site = bank, .a = 214, .r = 49, .kind = .bush_tree, .scale = 1.30 },
};

/// The share of its full size a wood's tree has: the woods around the vista are young and those on its far hills old, and
/// the one over the bank grows taller up the slope, so its heads stack.
pub fn growth(x: f32, z: f32) f32 {
    const from_vista = vista.polar(x, z).r;
    const from_bank = bank.polar(x, z).r;
    const v = noise.smoothstep(330, 70, from_vista);
    const old = noise.smoothstep(1000, 1500, from_vista);
    const b = noise.smoothstep(190, 110, from_bank);
    return 1 - 0.38 * v + 0.2 * old * (1 - b) + b * std.math.lerp(0.08, 0.6, noise.smoothstep(35, 85, from_bank));
}

/// Room kept free around the listed trees.
pub fn reserved(x: f32, z: f32) bool {
    for (trees) |t| {
        const p = t.site.at(t.a, t.r);
        const dx = x - p[0];
        const dz = z - p[1];
        if (dx * dx + dz * dz < 9 * (0.4 + t.scale) * (0.4 + t.scale)) return true;
    }
    return false;
}

test "polar coordinates invert, and both viewpoints stand at their base height" {
    for ([_]Site{ vista, bank }) |s| {
        const p = s.at(75, 320);
        const q = s.polar(p[0], p[1]);
        try std.testing.expectApproxEqAbs(@as(f32, 75), q.a, 0.01);
        try std.testing.expectApproxEqAbs(@as(f32, 320), q.r, 0.01);
        const here = shape(s.eye[0], s.eye[1]);
        try std.testing.expectEqual(1, here.weight);
        try std.testing.expectApproxEqAbs(s.base, here.height, 0.5);
        try std.testing.expect(cover(s.eye[0], s.eye[1]).grass > 0.9);
    }
}

test "the tangle takes its ground from the turf, on the bank alone" {
    var most: f32 = 0;
    for (0..60) |k| {
        const p = bank.at(235 + @as(f32, @floatFromInt(k)), 22);
        const c = cover(p[0], p[1]);
        most = @max(most, c.tangle);
        try std.testing.expectApproxEqAbs((1 - c.wood) * (1 - gravel(p[0], p[1])), c.grass + c.tangle, 1e-5);
        const v = vista.at(@floatFromInt(k), 22);
        try std.testing.expectEqual(0, cover(v[0], v[1]).tangle);
    }
    try std.testing.expect(most > 0.5);
}

test "the cliff stands over the valley and the places leave the rest of the world alone" {
    const foot = vista.at(12, 1000);
    const lip = vista.at(12, 1260);
    try std.testing.expect(shape(lip[0], lip[1]).height > shape(foot[0], foot[1]).height + 180);
    try std.testing.expectEqual(0, shape(-2950, -2500).weight);
    try std.testing.expectEqual(0, cover(-2950, -2500).weight);
    try std.testing.expectEqual(@as(f32, 10), around(&.{ .{ 20, 10 }, .{ 200, 30 } }, 20));
    try std.testing.expectApproxEqAbs(@as(f32, 20), around(&.{ .{ 20, 10 }, .{ 200, 30 } }, 290), 1e-3);
}
