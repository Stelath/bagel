//! How a wave turns over and falls on itself: a steep wave over a level bed, from the exact equations of ideal water, its
//! surface followed by markers that go with the water (Longuet-Higgins and Cokelet 1976, as a vortex sheet after Baker,
//! Meiron and Orszag 1982). In numbers without a size: gravity, the wave's radians a metre and the water's density are 1.
//! A wave whose length is `l` metres is `l / tau` times as large and takes the root of that over gravity as long.
const std = @import("std");
const C = std.math.Complex(f64);

/// Markers along one wave.
pub const count = 256;
const spread = std.math.tau / @as(comptime_float, count);

pub const Shape = struct {
    /// Of still water, and how high the wave starts, of its length over tau. Together they set how far the lip is thrown:
    /// steep waves over deep water throw a thin one far.
    depth: f64 = 1.5,
    height: f64 = 0.47,
};

/// Where the markers are, and the flow's potential there.
pub const State = struct {
    at: [count]C,
    potential: [count]f64,

    /// A sine wave of that height with the flow of a small one, its crest in the middle.
    pub fn start(s: Shape) State {
        var out: State = undefined;
        const speed = @sqrt(std.math.tanh(s.depth));
        for (&out.at, &out.potential, 0..) |*z, *p, i| {
            const a = spread * @as(f64, @floatFromInt(i));
            z.* = .init(a, -s.height * @cos(a));
            p.* = s.height * speed * std.math.cosh(z.im + s.depth) / std.math.sinh(s.depth) * -@sin(a);
        }
        return out;
    }
};

pub const Rates = struct {
    velocity: [count]C,
    potential: [count]f64,
};

/// Of its samples one apart, the slope, to the eighth order; `turn` is what it gains in one round.
fn slope(comptime T: type, f: *const [count]T, i: usize, turn: f64) T {
    const weights = [4]f64{ 4.0 / 5.0, -1.0 / 5.0, 4.0 / 105.0, -1.0 / 280.0 };
    var sum: T = if (T == C) .init(0, 0) else 0;
    for (weights, 1..) |w, k| {
        const after = f[(i + k) % count];
        const before = f[(i + count - k) % count];
        const wraps = turn * (@as(f64, if (i + k >= count) 1 else 0) + @as(f64, if (i < k) 1 else 0));
        if (T == C) sum = .init(sum.re + w * (after.re - before.re + wraps), sum.im + w * (after.im - before.im)) else sum += w * (after - before);
    }
    return sum;
}

pub const Wave = struct {
    depth: f64,
    state: State,
    /// The strength of the vortex sheet, a good guess for the next.
    sheet: [count]f64 = @splat(0),
    time: f64 = 0,

    const lanes = 4;
    const V = @Vector(lanes, f64);

    pub fn init(s: Shape) Wave {
        return .{ .depth = s.depth, .state = .start(s) };
    }

    /// How the markers move, and their potential with them: the sheet that gives the flow along the surface its known rise of
    /// potential, by turns, then the flow at the surface that it makes with its image under the bed.
    pub fn rates(self: *Wave, s: *const State) Rates {
        var tangent: [count]C = undefined;
        var rise: [count]f64 = undefined;
        // exp(i z), of the markers and of their images: the cotangent of half a difference is i (w + w') / (w - w').
        var wr: [count]f64 = undefined;
        var wi: [count]f64 = undefined;
        var ur: [count]f64 = undefined;
        var ui: [count]f64 = undefined;
        const under = @exp(2 * self.depth);
        for (0..count) |i| {
            tangent[i] = slope(C, &s.at, i, std.math.tau);
            rise[i] = slope(f64, &s.potential, i, 0);
            const c = @cos(s.at[i].re);
            const n = @sin(s.at[i].re);
            const up = @exp(-s.at[i].im);
            wr[i] = up * c;
            wi[i] = up * n;
            ur[i] = under * c / up;
            ui[i] = under * n / up;
        }
        // The flow at i for a sheet of 1 at j, over the markers' distance: conjugate velocity, real and imaginary.
        const S = struct {
            var re: [count][count]f64 = undefined;
            var im: [count][count]f64 = undefined;
        };
        for (0..count) |i| {
            const ar: V = @splat(wr[i]);
            const ai: V = @splat(wi[i]);
            var j: usize = 0;
            while (j < count) : (j += lanes) {
                const br: V = wr[j..][0..lanes].*;
                const bi: V = wi[j..][0..lanes].*;
                const cr: V = ur[j..][0..lanes].*;
                const ci: V = ui[j..][0..lanes].*;
                // Every other marker, twice as heavy: the sum leaves out where it would be infinite (Shelley 1992).
                var own: V = undefined;
                inline for (0..lanes) |l| own[l] = if ((i + j + l) % 2 == 1) 2 else 0;
                const dr = ar - br;
                const di = ai - bi;
                const over = own / @max(dr * dr + di * di, @as(V, @splat(1e-300)));
                const er = ar - cr;
                const ei = ai - ci;
                const beneath = @as(V, @splat(1)) / (er * er + ei * ei);
                // i (w + w') / (w - w') / (4 pi i) = (w + w') conj(w - w') / (4 pi |w - w'|^2)
                const k: V = @splat(1.0 / (2.0 * count));
                S.re[i][j..][0..lanes].* = k * (((ar + br) * dr + (ai + bi) * di) * over - ((ar + cr) * er + (ai + ci) * ei) * beneath);
                S.im[i][j..][0..lanes].* = k * (((ai + bi) * dr - (ar + br) * di) * over - ((ai + ci) * er - (ar + cr) * ei) * beneath);
            }
        }
        for (0..60) |_| {
            var most: f64 = 0;
            for (0..count) |i| {
                const f = flow(&S.re[i], &S.im[i], &self.sheet);
                const next = 2 * (rise[i] / spread - (tangent[i].re * f.re - tangent[i].im * f.im) / spread);
                most = @max(most, @abs(next - self.sheet[i]));
                self.sheet[i] = next;
            }
            if (most < 1e-9) break;
        }
        var out: Rates = undefined;
        for (0..count) |i| {
            const f = flow(&S.re[i], &S.im[i], &self.sheet);
            const t = tangent[i];
            const own = 0.5 * self.sheet[i] * spread / (t.re * t.re + t.im * t.im);
            const u = f.re + own * t.re;
            const v = -(f.im - own * t.im);
            out.velocity[i] = .init(u, v);
            out.potential[i] = 0.5 * (u * u + v * v) - s.at[i].im;
        }
        return out;
    }

    fn flow(re: *const [count]f64, im: *const [count]f64, sheet: *const [count]f64) C {
        var a: V = @splat(0);
        var b: V = @splat(0);
        var j: usize = 0;
        while (j < count) : (j += lanes) {
            const g: V = sheet[j..][0..lanes].*;
            a += g * @as(V, re[j..][0..lanes].*);
            b += g * @as(V, im[j..][0..lanes].*);
        }
        return .init(@reduce(.Add, a), @reduce(.Add, b));
    }

    fn after(s: *const State, r: *const Rates, seconds: f64) State {
        var out: State = undefined;
        for (0..count) |i| {
            out.at[i] = .init(s.at[i].re + seconds * r.velocity[i].re, s.at[i].im + seconds * r.velocity[i].im);
            out.potential[i] = s.potential[i] + seconds * r.potential[i];
        }
        return out;
    }

    /// On to `until`; false when the markers no longer follow the water.
    pub fn advance(self: *Wave, until: f64) bool {
        while (self.time < until - 1e-9) {
            const s = self.state;
            const a = self.rates(&s);
            var longest: f64 = @min(0.02, until - self.time);
            for (0..count) |i| {
                const next = s.at[(i + 1) % count];
                const gap = std.math.hypot(next.re - s.at[i].re + @as(f64, if (i + 1 == count) std.math.tau else 0), next.im - s.at[i].im);
                longest = @min(longest, 0.5 * gap / @max(std.math.hypot(a.velocity[i].re, a.velocity[i].im), 0.3));
            }
            if (!(longest > 1e-5)) return false;
            const b = self.rates(&after(&s, &a, longest / 2));
            const c = self.rates(&after(&s, &b, longest / 2));
            const d = self.rates(&after(&s, &c, longest));
            var mean: Rates = undefined;
            for (0..count) |i| {
                mean.velocity[i] = .init((a.velocity[i].re + 2 * b.velocity[i].re + 2 * c.velocity[i].re + d.velocity[i].re) / 6, (a.velocity[i].im + 2 * b.velocity[i].im + 2 * c.velocity[i].im + d.velocity[i].im) / 6);
                mean.potential[i] = (a.potential[i] + 2 * b.potential[i] + 2 * c.potential[i] + d.potential[i]) / 6;
            }
            self.state = smooth(&after(&s, &mean, longest));
            self.time += longest;
            for (self.state.at) |z| if (!(@abs(z.im) < 2)) return false;
        }
        return true;
    }

    /// Takes what turns from marker to marker, which the equations would let grow.
    fn smooth(s: *const State) State {
        var out = s.*;
        const weights = [4]f64{ -20, 15, -6, 1 };
        for (0..count) |i| {
            var x: f64 = 0;
            var y: f64 = 0;
            var p: f64 = 0;
            for (weights, 0..) |w, k| for (0..if (k == 0) 1 else 2) |side| {
                const at = if (side == 0) (i + k) % count else (i + count - k) % count;
                const wraps: f64 = if (side == 0 and i + k >= count) std.math.tau else if (side == 1 and i < k) -std.math.tau else 0;
                x += w * (s.at[at].re + wraps);
                y += w * s.at[at].im;
                p += w * s.potential[at];
            };
            out.at[i] = .init(s.at[i].re + x / 64, s.at[i].im + y / 64);
            out.potential[i] = s.potential[i] + p / 64;
        }
        return out;
    }

    /// Its energy, which nothing takes away: that of the flow, by the potential and what crosses the surface, and that of height.
    fn energy(self: *Wave) f64 {
        const r = self.rates(&self.state);
        var sum: f64 = 0;
        for (0..count) |i| {
            const t = slope(C, &self.state.at, i, std.math.tau);
            const v = r.velocity[i];
            sum += 0.5 * self.state.potential[i] * (v.im * t.re - v.re * t.im) + 0.5 * self.state.at[i].im * self.state.at[i].im * t.re;
        }
        return sum;
    }
};

/// Ages of a wave that `Table` holds, and how far apart they are.
pub const ages = 128;
pub const apart = 0.05;

/// A wave's whole life in a frame that goes with it: the surface at each age, from a swell to its lip on the water, then the
/// tube it leaves standing while the water goes on round it.
/// Written by tools/wave.zig, read by plunge.zig.
pub const Table = extern struct {
    /// Along and up from the foot of the wave, and the marker that is there: where the water at that place lay when all was still.
    points: [ages][count][4]f32,
    /// When the lip comes down, in ages, and how high the wave stands then.
    landed: f32,
    high: f32,

    const Row = [count][4]f32;
    /// Where along the lip comes down.
    pub const touch = 3.9;
    /// How far back along the surface from its tip the lip is on its own.
    const sheet = 0.6;

    /// The `i`th point of a surface that repeats.
    fn at(row: *const Row, i: usize) [3]f32 {
        const p = row[i % count];
        const round = std.math.tau * @as(f32, @floatFromInt(i / count));
        return .{ p[0] + round, p[1], p[2] + round };
    }

    /// Where the lip is: the last point before the surface turns back under it. Null for a wave that has not turned over.
    fn tip(row: *const Row) ?usize {
        for (0..count) |i| if (at(row, i + 1)[0] < at(row, i)[0]) return i;
        return null;
    }

    /// How high the lip is over the water before it.
    fn clear(row: *const Row, lip: usize) f32 {
        const over = at(row, lip);
        var i = lip + 1;
        while (at(row, i)[0] < over[0]) i += 1;
        const a = at(row, i - 1);
        const b = at(row, i);
        return over[1] - std.math.lerp(a[1], b[1], (over[0] - a[0]) / @max(b[0] - a[0], 1e-6));
    }

    pub fn make(allocator: std.mem.Allocator, s: Shape) !*Table {
        const out = try allocator.create(Table);
        const wave = try allocator.create(Wave);
        defer allocator.destroy(wave);
        wave.* = .init(s);
        const speed: f32 = @floatCast(@sqrt(std.math.tanh(s.depth)));
        // The last ones, as the end is only known when it is past.
        var kept: [3]Rates = undefined;
        var row: usize = 0;
        while (row < ages) : (row += 1) {
            if (row > 0 and down(&out.points[row - 1])) break;
            if (!wave.advance(apart * @as(f64, @floatFromInt(row))) or bent(&wave.state)) break;
            kept[row % kept.len] = wave.rates(&wave.state);
            for (&out.points[row], wave.state.at, 0..) |*p, z, i| p.* = .{ @floatCast(z.re), @floatCast(z.im), @floatCast(spread * @as(f64, @floatFromInt(i))), 0 };
        }
        // The thin end of the lip is then finer than the markers. It is in free fall, and draws out a sheet; the rest looks the
        // same from the wave from now on, while its water goes along its sides.
        const whole = row - 2;
        row = whole;
        const last = &kept[(whole - 1) % kept.len];
        const base = out.points[whole - 1];
        const lip = tip(&base) orelse return error.DoesNotBreak;
        var flies: [count]f32 = @splat(0);
        for ([2]usize{ 1, count - 1 }) |way| {
            var gone: f32 = 0;
            var i = lip;
            flies[lip] = 1;
            while (gone < sheet) {
                const next = (i + way) % count;
                gone += std.math.hypot(base[next][0] - base[i][0], base[next][1] - base[i][1]);
                flies[next] = ease(1 - gone / sheet);
                i = next;
            }
        }
        while (row < ages and (row == whole or !down(&out.points[row - 1]))) : (row += 1) {
            const on = apart * @as(f32, @floatFromInt(row - whole + 1));
            for (&out.points[row], base, last.velocity, flies) |*p, from, v, free| p.* = .{
                from[0] + on * (speed + free * (@as(f32, @floatCast(v.re)) - speed)),
                from[1] + free * (on * @as(f32, @floatCast(v.im)) - 0.5 * on * on),
                from[2],
                0,
            };
        }
        const landing = row - 1;
        out.landed = @floatFromInt(landing);
        // Into the frame that goes with the wave, where the markers fall behind: from the one that is at its back on, one round.
        const over = if (tip(&out.points[landing])) |t| at(&out.points[landing], t)[0] else return error.DoesNotBreak;
        var first: usize = 0;
        for (out.points[0..row], 0..) |*r, n| {
            const from = over - touch + speed * apart * (@as(f32, @floatFromInt(n)) - out.landed);
            const was = r.*;
            first = 0;
            var rounds: f32 = 0;
            // The markers start a little before the frame's back or some way behind it.
            while (was[0][0] + rounds > from) rounds -= std.math.tau;
            while (at(&was, first)[0] + rounds < from) first += 1;
            for (r, 0..) |*p, i| {
                const q = at(&was, first + i);
                p.* = .{ q[0] + rounds - from, q[1], q[2] + rounds, 0 };
            }
        }
        // Once down, the tube stands.
        // shortcut: it does not close; let it once a shot sees its end.
        for (out.points[row..]) |*r| r.* = out.points[row - 1];
        for (whole..ages) |n| for (&out.points[n], 0..) |*p, i| {
            const was = &out.points[n - 1];
            const a = was[i -| 1];
            const b = was[@min(i + 1, count - 1)];
            const tx = 0.5 * (b[0] - a[0]);
            const ty = 0.5 * (b[1] - a[1]);
            const v = last.velocity[(first + i) % count];
            const steps = apart * (1 - flies[(first + i) % count]) * ((@as(f32, @floatCast(v.re)) - speed) * tx + @as(f32, @floatCast(v.im)) * ty) / @max(tx * tx + ty * ty, 1e-8);
            const from = @as(f32, @floatFromInt(i + count)) - std.math.clamp(steps, -8, 8);
            const cell: usize = @trunc(from);
            p[2] = std.math.lerp(at(was, cell)[2], at(was, cell + 1)[2], from - @floor(from)) - std.math.tau;
        };
        // Up from its foot, and gone at both ends, where the sea takes over, and before it has grown.
        for (&out.points, 0..) |*r, n| {
            var foot: f32 = std.math.inf(f32);
            for (r) |p| foot = @min(foot, p[1]);
            const grown = ease(@as(f32, @floatFromInt(n)) / (0.85 * out.landed));
            for (r) |*p| p[1] = (p[1] - foot) * grown * ease((p[0] - 0.1) / 0.7) * ease((std.math.tau - 0.1 - p[0]) / 0.7);
        }
        out.high = 0;
        for (out.points[landing]) |p| out.high = @max(out.high, p[1]);
        return out;
    }

    fn down(row: *const Row) bool {
        return if (tip(row)) |t| clear(row, t) < 0.01 else false;
    }

    /// Whether the surface turns by much more than a radian from one marker to the next: they no longer show its shape.
    fn bent(s: *const State) bool {
        for (1..count - 1) |i| {
            const a = s.at[i].sub(s.at[i - 1]);
            const b = s.at[i + 1].sub(s.at[i]);
            if (@abs(std.math.atan2(a.re * b.im - a.im * b.re, a.re * b.re + a.im * b.im)) > 1.3) return true;
        }
        return false;
    }
};

fn ease(x: f32) f32 {
    const u = std.math.clamp(x, 0, 1);
    return u * u * (3 - 2 * u);
}

test "a low wave runs on at the speed of small waves, and a steep one turns over without gaining energy" {
    var low: Wave = .init(.{ .depth = 1.5, .height = 0.01 });
    try std.testing.expect(low.advance(1));
    var top: usize = 0;
    for (low.state.at, 0..) |z, i| if (z.im > low.state.at[top].im) {
        top = i;
    };
    try std.testing.expectApproxEqAbs(@sqrt(std.math.tanh(@as(f64, 1.5))), low.state.at[top].re - std.math.pi, 1.5 * spread);
    var steep: Wave = .init(.{});
    const before = steep.energy();
    try std.testing.expect(steep.advance(3.4));
    try std.testing.expectApproxEqRel(before, steep.energy(), 0.01);
    var back: usize = 0;
    for (0..count - 1) |i| back += @intFromBool(steep.state.at[i + 1].re < steep.state.at[i].re);
    try std.testing.expect(back > 10);
}

test "its lip comes down before it, thrown clear of a tube wider than high" {
    // As the build has worked it out: here it would take most of a minute.
    const t = std.mem.bytesToValue(Table, @embedFile("wave"));
    try std.testing.expect(t.landed > 70 and t.landed < 100);
    const row = &t.points[ages - 1];
    const at = Table.tip(row).?;
    try std.testing.expectApproxEqAbs(Table.touch, row[at][0], 0.01);
    try std.testing.expect(@abs(Table.clear(row, at)) < 0.05);
    // The tube: from the lip back to where the surface comes out under it.
    var low = row[at];
    var high = row[at];
    var i = at;
    while (i < count and (i == at or row[i][0] < row[at][0])) : (i += 1) for (0..2) |k| {
        low[k] = @min(low[k], row[i][k]);
        high[k] = @max(high[k], row[i][k]);
    };
    const wide = high[0] - low[0];
    const tall = high[1] - low[1];
    try std.testing.expect(wide > 0.4 and wide > 1.2 * tall and wide < 2.4 * tall);
}
