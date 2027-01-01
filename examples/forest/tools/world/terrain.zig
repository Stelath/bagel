const std = @import("std");
const noise = @import("noise.zig");
const pool = @import("pool.zig");

pub fn uplift(x: f32, z: f32, seed: u32) f32 {
    const hills = noise.warped(x * (1.0 / 3200.0), z * (1.0 / 3200.0), seed, 4, 0.35);
    return 0.12 + 0.88 * noise.smoothstep(-0.45, 0.55, hills);
}

pub fn hardness(x: f32, z: f32, seed: u32) f32 {
    return noise.smoothstep(0.05, 0.45, noise.warped(x * (1.0 / 1700.0), z * (1.0 / 1700.0), seed +% 606, 3, 0.8));
}

pub fn detail(x: f32, z: f32, seed: u32) f32 {
    const bumps = noise.fbm(x * (1.0 / 140.0), z * (1.0 / 140.0), seed +% 404, 3, 0.5);
    const ground = noise.fbm(x * (1.0 / 35.0), z * (1.0 / 35.0), seed +% 505, 3, 0.5);
    return 2.5 * bumps + 0.6 * ground;
}

pub fn crags(h: []f32, scratch: []f32, n: usize, spacing: f32, seed: u32) void {
    @memcpy(scratch, h);
    const Ctx = struct { h: []f32, s: []const f32, n: usize, spacing: f32, seed: u32 };
    pool.forRows(n, Ctx{ .h = h, .s = scratch, .n = n, .spacing = spacing, .seed = seed }, struct {
        fn row(c: Ctx, z: usize) void {
            const reach = 4;
            const u = z -| reach;
            const d = @min(c.n - 1, z + reach);
            for (0..c.n) |x| {
                const l = x -| reach;
                const r = @min(c.n - 1, x + reach);
                const gx = (c.s[z * c.n + r] - c.s[z * c.n + l]) / (@as(f32, @floatFromInt(r - l)) * c.spacing);
                const gz = (c.s[d * c.n + x] - c.s[u * c.n + x]) / (@as(f32, @floatFromInt(d - u)) * c.spacing);
                const slope = @sqrt(gx * gx + gz * gz);
                const wx = @as(f32, @floatFromInt(x)) * c.spacing;
                const wz = @as(f32, @floatFromInt(z)) * c.spacing;
                const v = c.s[z * c.n + x];
                var out = v;

                const band = noise.smoothstep(-0.1, 0.25, noise.warped(wx * (1.0 / 1300.0), wz * (1.0 / 1300.0), c.seed +% 707, 3, 0.9)) *
                    noise.smoothstep(0.08, 0.18, slope) * noise.smoothstep(-0.15, 0.2, noise.fbm(wx * (1.0 / 140.0), wz * (1.0 / 140.0), c.seed +% 710, 2, 0.5));
                if (band > 0) {
                    const step = 11 + 5 * noise.fbm(wx * (1.0 / 500.0), wz * (1.0 / 500.0), c.seed +% 708, 2, 0.5);
                    const level = 0.4 * v + 26 * noise.warped(wx * (1.0 / 180.0), wz * (1.0 / 180.0), c.seed +% 709, 3, 0.8);
                    const t = level / step;
                    const f = t - @floor(t);
                    out += 0.85 * band * step * (noise.smoothstep(0.78, 1, f) - f);
                }

                const knobs = noise.smoothstep(0.15, 0.45, noise.fbm(wx * (1.0 / 900.0), wz * (1.0 / 900.0), c.seed +% 711, 2, 0.5));
                if (knobs > 0) {
                    const k = noise.warped(wx * (1.0 / 45.0), wz * (1.0 / 45.0), c.seed +% 712, 3, 0.5);
                    out += knobs * (3 + 2 * noise.fbm(wx * (1.0 / 200.0), wz * (1.0 / 200.0), c.seed +% 713, 2, 0.5)) * noise.smoothstep(0.38, 0.5, k);
                }
                c.h[z * c.n + x] = out;
            }
        }
    }.row);
}

pub fn field(h: []f32, n: usize, spacing: f32, offset: f32, seed: u32, comptime f: fn (f32, f32, u32) f32) void {
    const Ctx = struct { h: []f32, n: usize, spacing: f32, offset: f32, seed: u32 };
    pool.forRows(n, Ctx{ .h = h, .n = n, .spacing = spacing, .offset = offset, .seed = seed }, struct {
        fn row(c: Ctx, z: usize) void {
            for (0..c.n) |x| {
                const fx = @as(f32, @floatFromInt(x)) + c.offset;
                const fz = @as(f32, @floatFromInt(z)) + c.offset;
                c.h[z * c.n + x] += f(fx * c.spacing, fz * c.spacing, c.seed);
            }
        }
    }.row);
}

fn bspline(t: f32) [4]f32 {
    const s = 1 - t;
    return .{ s * s * s / 6, (3 * t * t * t - 6 * t * t + 4) / 6, (-3 * t * t * t + 3 * t * t + 3 * t + 1) / 6, t * t * t / 6 };
}

pub fn addUpsampled(fine: []f32, n: usize, coarse: []const f32, m: usize, factor: usize, margin: usize) void {
    const Ctx = struct { fine: []f32, n: usize, coarse: []const f32, m: usize, f: usize, margin: f32 };
    pool.forRows(n, Ctx{ .fine = fine, .n = n, .coarse = coarse, .m = m, .f = factor, .margin = @floatFromInt(margin) }, struct {
        fn row(c: Ctx, z: usize) void {
            const cm: i32 = @intCast(c.m);
            const ff: f32 = @floatFromInt(c.f);
            const cz = (@as(f32, @floatFromInt(z)) + 0.5) / ff - 0.5 + c.margin;
            const z0 = @floor(cz);
            const wz = bspline(cz - z0);
            const iz: i32 = @intFromFloat(z0);
            for (0..c.n) |x| {
                const cx = (@as(f32, @floatFromInt(x)) + 0.5) / ff - 0.5 + c.margin;
                const x0 = @floor(cx);
                const wx = bspline(cx - x0);
                const ix: i32 = @intFromFloat(x0);
                var sum: f32 = 0;
                for (0..4) |j| {
                    const sz: usize = @intCast(std.math.clamp(iz - 1 + @as(i32, @intCast(j)), 0, cm - 1));
                    var line: f32 = 0;
                    for (0..4) |i| {
                        const sx: usize = @intCast(std.math.clamp(ix - 1 + @as(i32, @intCast(i)), 0, cm - 1));
                        line += wx[i] * c.coarse[sz * c.m + sx];
                    }
                    sum += wz[j] * line;
                }
                c.fine[z * c.n + x] += sum;
            }
        }
    }.row);
}
