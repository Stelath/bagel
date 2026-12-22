//! Uplift against fluvial erosion by the stream power law, E = K * sqrt(A) * S, solved implicitly
//! along the flow tree (Braun and Willett 2013; Cordonnier et al. 2016), alternated with hillslope
//! diffusion that rounds the crests. Run long enough, every cell drains to the border through a
//! connected valley network, and the uplift map decides where the hills stand.

const std = @import("std");
const flow = @import("flow.zig");
const pool = @import("pool.zig");

pub const Params = struct {
    iterations: u32 = 200,
    /// Erodibility times time step (unitless, since sqrt(A) / distance is).
    k_dt: f32 = 0.05,
    /// Uplift per iteration where the uplift map is 1, in metres. Steady-state channel slope is
    /// uplift / (k_dt * sqrt(A)), so this over k_dt sets the relief.
    uplift_dt: f32 = 1.2,
    /// Diffusivity times time step per diffusion sub-step, in m^2; stable while below cell^2 / 4.
    d_dt: f32 = 45,
    diffusion_steps: u32 = 2,
    /// See flow.receivers.
    jitter: f32 = 0.5,
    /// Where the hardness map is 1, erodibility and diffusivity are scaled by these, so channels and
    /// hillsides there hold steeper slopes.
    hard_k: f32 = 0.4,
    hard_d: f32 = 0.25,
};

/// Erodes `h` (n by n cells of `cell` metres) in place, raising it by `uplift` (in [0, 1]) each
/// iteration; the border is the base level and does not move. `hardness` (in [0, 1]) slows erosion.
/// Depressions are filled each iteration, which stands in for sediment settling in lakes.
pub fn erode(gpa: std.mem.Allocator, h: []f32, uplift: []const f32, hardness: []const f32, n: usize, cell: f32, p: Params) !void {
    const filled = try gpa.alloc(f32, h.len);
    defer gpa.free(filled);
    const order = try gpa.alloc(u32, h.len);
    defer gpa.free(order);
    const rcv = try gpa.alloc(u32, h.len);
    defer gpa.free(rcv);
    const area = try gpa.alloc(f32, h.len);
    defer gpa.free(area);

    for (0..p.iterations) |_| {
        for (1..n - 1) |z| for (1..n - 1) |x| {
            h[z * n + x] += p.uplift_dt * uplift[z * n + x];
        };
        try flow.fill(gpa, h, n, filled, order);
        flow.receivers(filled, n, p.jitter, rcv);
        flow.accumulate(order, rcv, area);
        @memcpy(h, filled);
        for (order) |i| {
            const r = rcv[i];
            if (r == i) continue;
            const dx = @as(i32, @intCast(i % n)) - @as(i32, @intCast(r % n));
            const dz = @as(i32, @intCast(i / n)) - @as(i32, @intCast(r / n));
            const dist = if (dx != 0 and dz != 0) cell * std.math.sqrt2 else cell;
            const f = p.k_dt * (1 + (p.hard_k - 1) * hardness[i]) * @sqrt(area[i]) * cell / dist;
            h[i] = (h[i] + f * h[r]) / (1 + f);
        }
        for (0..p.diffusion_steps) |_| diffuse(h, filled, hardness, n, p.d_dt / (cell * cell), p.hard_d);
    }
}

/// One explicit step of linear diffusion; `scratch` holds the previous values. The border stays.
fn diffuse(h: []f32, scratch: []f32, hardness: []const f32, n: usize, rate: f32, hard: f32) void {
    @memcpy(scratch, h);
    const Ctx = struct { h: []f32, s: []const f32, hardness: []const f32, n: usize, rate: f32, hard: f32 };
    pool.forRows(n, Ctx{ .h = h, .s = scratch, .hardness = hardness, .n = n, .rate = rate, .hard = hard }, struct {
        fn row(c: Ctx, z: usize) void {
            if (z == 0 or z == c.n - 1) return;
            for (1..c.n - 1) |x| {
                const up = z - 1;
                const down = z + 1;
                const left = x - 1;
                const right = x + 1;
                const centre = c.s[z * c.n + x];
                const lap = c.s[z * c.n + left] + c.s[z * c.n + right] + c.s[up * c.n + x] + c.s[down * c.n + x] - 4 * centre;
                c.h[z * c.n + x] = centre + c.rate * (1 + (c.hard - 1) * c.hardness[z * c.n + x]) * lap;
            }
        }
    }.row);
}
