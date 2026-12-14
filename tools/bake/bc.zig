//! Block compression for the bake: BC7 in mode 6 for colour and metallic-roughness, BC5 for normal maps. Each
//! 4x4 block is encoded on its own in integer arithmetic only, so the bytes are the same on every machine and
//! whichever thread encodes it. The decoders, which the engine also uses, are in src/render/baked.zig.

const std = @import("std");
const baked = @import("baked");

/// What the texels are read for, which the encoder spends its precision on.
pub const Use = struct {
    /// BC7: the channels a shader reads; the others may come back as anything. BC5 keeps red and green.
    channels: [4]bool = .{ true, true, true, true },
    /// BC7: the alpha an alpha test compares with; the encoder avoids moving a texel's alpha across it, so the
    /// test keeps its coverage.
    alpha_threshold: ?u8 = null,
};

/// Threads one level is encoded on at most.
const max_threads = 16;

/// Encodes one level of `w` x `h` RGBA texels into `out`, `format`'s blocks row by row; a level smaller than
/// a block repeats its last row and column to fill one. Rows of blocks are shared out among threads. Returns the
/// squared error per channel read, over the level's own texels.
pub fn encodeLevel(format: baked.Format, pixels: []const u8, w: u32, h: u32, out: []u8, use: Use) [4]u64 {
    const rows = (h + 3) / 4;
    const threads: u32 = @intCast(@min(rows, max_threads, std.Thread.getCpuCount() catch 1));
    var sse: [max_threads][4]u64 = @splat(@splat(0));
    var running: [max_threads]?std.Thread = @splat(null);
    for (0..threads) |t| {
        const job: Rows = .{ .format = format, .pixels = pixels, .w = w, .h = h, .out = out, .use = use, .first = @intCast(rows * t / threads), .end = @intCast(rows * (t + 1) / threads) };
        if (t + 1 < threads) running[t] = std.Thread.spawn(.{}, Rows.run, .{ job, &sse[t] }) catch null;
        if (running[t] == null) job.run(&sse[t]);
    }
    for (running[0..threads]) |r| if (r) |thread| thread.join();
    var total: [4]u64 = @splat(0);
    for (sse[0..threads]) |e| for (&total, e) |*a, b| {
        a.* += b;
    };
    return total;
}

const Rows = struct {
    format: baked.Format,
    pixels: []const u8,
    w: u32,
    h: u32,
    out: []u8,
    use: Use,
    /// The rows of blocks to encode.
    first: u32,
    end: u32,

    fn run(j: Rows, sse: *[4]u64) void {
        const blocks_wide = (j.w + 3) / 4;
        const channels: [4]bool = if (j.format == .bc5_unorm) .{ true, true, false, false } else j.use.channels;
        for (j.first..j.end) |by| for (0..blocks_wide) |bx| {
            var texels: [16][4]u8 = undefined;
            for (&texels, 0..) |*t, i| {
                const x = @min(bx * 4 + i % 4, j.w - 1);
                const y = @min(by * 4 + i / 4, j.h - 1);
                t.* = j.pixels[(y * j.w + x) * 4 ..][0..4].*;
            }
            const block = j.out[(by * blocks_wide + bx) * 16 ..][0..16];
            block.* = if (j.format == .bc5_unorm) bc5(texels) else bc7(texels, j.use);
            const decoded = if (j.format == .bc5_unorm) baked.decodeBc5(block) else baked.decodeBc7(block);
            for (texels, decoded, 0..) |t, d, i| if (bx * 4 + i % 4 < j.w and by * 4 + i / 4 < j.h) for (0..4) |c| if (channels[c]) {
                const e = @as(i32, t[c]) - d[c];
                sse[c] += @intCast(e * e);
            };
        };
    }
};

/// An endpoint of BC7 mode 6: 7 bits a channel and the low bit shared by all four.
const Endpoint = struct { high: [4]u8, low: u1 };

fn expand(e: Endpoint) [4]i32 {
    var v: [4]i32 = undefined;
    for (&v, e.high) |*x, h| x.* = @as(i32, h) << 1 | e.low;
    return v;
}

const Fit = struct { ends: [2]Endpoint, indices: [16]u4, err: u64 };

/// One block in mode 6: endpoints first at the two texels farthest apart along the principal axis of the
/// channels read, then refitted by least squares to the indices twice; each candidate tried with all four
/// choices of shared bits.
fn bc7(texels: [16][4]u8, use: Use) [16]u8 {
    var mask: [4]i64 = undefined;
    for (&mask, use.channels) |*m, c| m.* = @intFromBool(c);
    var sum: [4]i64 = @splat(0);
    for (texels) |t| for (&sum, t) |*s, c| {
        s.* += c;
    };
    // 16 times each texel's offset from the mean, and their covariance.
    var offsets: [16][4]i64 = undefined;
    var cov: [4][4]i64 = @splat(@splat(0));
    for (texels, &offsets) |t, *o| {
        for (o, t, sum, mask) |*x, c, s, m| x.* = (16 * @as(i64, c) - s) * m;
        for (0..4) |a| for (0..4) |b| {
            cov[a][b] += o[a] * o[b];
        };
    }
    // Power iteration from the channel that varies most, rescaled each step to stay within 13 bits.
    var axis: [4]i64 = @splat(0);
    var widest: usize = 0;
    for (0..4) |c| if (cov[c][c] > cov[widest][widest]) {
        widest = c;
    };
    axis[widest] = 4096;
    for (0..8) |_| {
        var next: [4]i64 = @splat(0);
        for (0..4) |a| for (0..4) |b| {
            next[a] += cov[a][b] * axis[b];
        };
        var largest: i64 = 0;
        for (next) |x| largest = @max(largest, @as(i64, @intCast(@abs(x))));
        if (largest == 0) break;
        for (&axis, next) |*x, n| x.* = @divTrunc(n * 4096, largest);
    }
    var lo: usize = 0;
    var hi: usize = 0;
    var projections: [16]i64 = undefined;
    for (offsets, &projections, 0..) |o, *p, i| {
        p.* = o[0] * axis[0] + o[1] * axis[1] + o[2] * axis[2] + o[3] * axis[3];
        if (p.* < projections[lo]) lo = i;
        if (p.* > projections[hi]) hi = i;
    }
    var ends: [2][4]i32 = .{ toI32(texels[lo]), toI32(texels[hi]) };
    var best: Fit = .{ .ends = undefined, .indices = undefined, .err = std.math.maxInt(u64) };
    for (0..3) |round| {
        for (0..4) |bits| {
            const fit = evaluate(texels, .{ quantize(ends[0], @intCast(bits & 1)), quantize(ends[1], @intCast(bits >> 1)) }, mask, use.alpha_threshold);
            if (fit.err < best.err) best = fit;
        }
        if (best.err == 0 or round == 2) break;
        ends = refit(texels, best.indices) orelse break;
    }
    return pack(best);
}

fn toI32(t: [4]u8) [4]i32 {
    return .{ t[0], t[1], t[2], t[3] };
}

/// The endpoint with shared bit `low` nearest `v`.
fn quantize(v: [4]i32, low: u1) Endpoint {
    var e: Endpoint = .{ .high = undefined, .low = low };
    for (&e.high, v) |*h, x| h.* = @intCast(std.math.clamp(@divFloor(x - low + 1, 2), 0, 127));
    return e;
}

/// What crossing the alpha threshold costs a texel, as an error of 64 in one channel would.
const crossing_penalty = 64 * 64;

/// The indices that best fit the channels `mask` keeps of `texels` to the palette of `ends`, and the squared
/// error they leave, plus `crossing_penalty` for each texel whose alpha lands on the other side of
/// `alpha_threshold`. Each texel's index is estimated from its projection on the line between the endpoints,
/// then it and its two neighbours are tried.
fn evaluate(texels: [16][4]u8, ends: [2]Endpoint, mask: [4]i64, alpha_threshold: ?u8) Fit {
    const e0 = expand(ends[0]);
    const e1 = expand(ends[1]);
    var palette: [16][4]i32 = undefined;
    for (&palette, baked.bc7_weights) |*p, w| for (p, e0, e1) |*c, a, b| {
        c.* = ((64 - @as(i32, @intCast(w))) * a + @as(i32, @intCast(w)) * b + 32) >> 6;
    };
    var d: [4]i64 = undefined;
    var dd: i64 = 0;
    for (&d, e0, e1, mask) |*x, a, b, m| {
        x.* = (b - a) * m;
        dd += x.* * x.*;
    }
    var fit: Fit = .{ .ends = ends, .indices = undefined, .err = 0 };
    for (texels, &fit.indices) |t, *index| {
        var guess: i64 = 0;
        if (dd > 0) {
            var along: i64 = 0;
            for (t, e0, d) |c, a, x| along += (@as(i64, c) - a) * x;
            guess = std.math.clamp(@divFloor(along * 30 + dd, 2 * dd), 0, 15);
        }
        var best: u64 = std.math.maxInt(u64);
        var k = @max(guess, 1) - 1;
        while (k <= @min(guess + 1, 15)) : (k += 1) {
            var e: u64 = 0;
            for (t, palette[@intCast(k)], mask) |c, p, m| {
                const x = (@as(i32, c) - p) * @as(i32, @intCast(m));
                e += @intCast(x * x);
            }
            if (alpha_threshold) |a| if ((t[3] >= a) != (palette[@intCast(k)][3] >= a)) {
                e += crossing_penalty;
            };
            if (e < best) {
                best = e;
                index.* = @intCast(k);
            }
        }
        fit.err += best;
    }
    return fit;
}

/// Endpoints that minimise the squared error for `indices`, by least squares per channel, rounded and clamped;
/// null when every texel has the same weight.
fn refit(texels: [16][4]u8, indices: [16]u4) ?[2][4]i32 {
    var aa: i64 = 0;
    var ab: i64 = 0;
    var bb: i64 = 0;
    var ra: [4]i64 = @splat(0);
    var rb: [4]i64 = @splat(0);
    for (texels, indices) |t, i| {
        const b: i64 = baked.bc7_weights[i];
        const a = 64 - b;
        aa += a * a;
        ab += a * b;
        bb += b * b;
        for (&ra, &rb, t) |*x, *y, c| {
            x.* += a * 64 * @as(i64, c);
            y.* += b * 64 * @as(i64, c);
        }
    }
    const det = aa * bb - ab * ab;
    if (det == 0) return null;
    var ends: [2][4]i32 = undefined;
    for (0..4) |c| {
        ends[0][c] = @intCast(std.math.clamp(divRound(bb * ra[c] - ab * rb[c], det), 0, 255));
        ends[1][c] = @intCast(std.math.clamp(divRound(aa * rb[c] - ab * ra[c], det), 0, 255));
    }
    return ends;
}

/// n / d to the nearest integer, d > 0.
fn divRound(n: i64, d: i64) i64 {
    return @divFloor(2 * n + d, 2 * d);
}

/// The mode 6 block of `fit`. The first texel's index is stored without its top bit, so when that bit is set the
/// endpoints are swapped and every index flipped, which gives the same palette in reverse.
fn pack(fit: Fit) [16]u8 {
    var ends = fit.ends;
    var indices = fit.indices;
    if (indices[0] >= 8) {
        std.mem.swap(Endpoint, &ends[0], &ends[1]);
        for (&indices) |*i| i.* = 15 - i.*;
    }
    var bits: u128 = 1 << 6;
    for (0..4) |c| for (0..2) |k| {
        bits |= @as(u128, ends[k].high[c]) << @intCast(7 + c * 14 + k * 7);
    };
    bits |= @as(u128, ends[0].low) << 63 | @as(u128, ends[1].low) << 64;
    bits |= @as(u128, indices[0]) << 65;
    for (1..16) |i| bits |= @as(u128, indices[i]) << @intCast(64 + i * 4);
    var block: [16]u8 = undefined;
    std.mem.writeInt(u128, &block, bits, .little);
    return block;
}

/// Red and green, each as BC4.
fn bc5(texels: [16][4]u8) [16]u8 {
    var r: [16]u8 = undefined;
    var g: [16]u8 = undefined;
    for (texels, &r, &g) |t, *x, *y| {
        x.* = t[0];
        y.* = t[1];
    }
    return bc4(r) ++ bc4(g);
}

/// One channel's block: the best of the eight-value palette between the extremes moved inwards by up to 3 each,
/// and the six-value palette with 0 and 255 between the extremes of the other values.
fn bc4(v: [16]u8) [8]u8 {
    const lo = std.mem.min(u8, &v);
    const hi = std.mem.max(u8, &v);
    var best = bc4Fit(v, hi, lo);
    for (0..4) |a| for (0..4) |b| {
        const r0 = @as(i32, hi) - @as(i32, @intCast(a));
        const r1 = @as(i32, lo) + @as(i32, @intCast(b));
        // Within 0 to 255 whenever r0 > r1, since lo <= r1 < r0 <= hi.
        if (r0 <= r1) continue;
        const fit = bc4Fit(v, @intCast(r0), @intCast(r1));
        if (fit.err < best.err) best = fit;
    };
    var inner_lo: u8 = 255;
    var inner_hi: u8 = 0;
    for (v) |x| if (x != 0 and x != 255) {
        inner_lo = @min(inner_lo, x);
        inner_hi = @max(inner_hi, x);
    };
    if (inner_lo <= inner_hi) {
        const fit = bc4Fit(v, inner_lo, inner_hi);
        if (fit.err < best.err) best = fit;
    }
    return best.block;
}

fn bc4Fit(v: [16]u8, r0: u8, r1: u8) struct { block: [8]u8, err: u32 } {
    const palette = baked.bc4Palette(r0, r1);
    var bits: u48 = 0;
    var err: u32 = 0;
    for (v, 0..) |x, i| {
        var best: u32 = std.math.maxInt(u32);
        var index: u48 = 0;
        for (palette, 0..) |p, k| {
            const d = @as(i32, x) - p;
            if (@as(u32, @intCast(d * d)) < best) {
                best = @intCast(d * d);
                index = @intCast(k);
            }
        }
        bits |= index << @intCast(i * 3);
        err += best;
    }
    var block: [8]u8 = .{ r0, r1, 0, 0, 0, 0, 0, 0 };
    std.mem.writeInt(u48, block[2..8], bits, .little);
    return .{ .block = block, .err = err };
}

const testing = std.testing;

/// The largest difference in any channel between `texels` and their block after a round trip through `format`.
fn roundTrip(format: baked.Format, texels: [16][4]u8) u8 {
    var block: [16]u8 = undefined;
    _ = encodeLevel(format, std.mem.sliceAsBytes(&texels), 4, 4, &block, .{});
    const decoded = if (format == .bc5_unorm) baked.decodeBc5(&block) else baked.decodeBc7(&block);
    var worst: u8 = 0;
    for (texels, decoded) |t, d| for (0..if (format == .bc5_unorm) 2 else 4) |c| {
        worst = @max(worst, @max(t[c], d[c]) - @min(t[c], d[c]));
    };
    return worst;
}

test "known blocks survive a round trip within a stated error" {
    var flat: [16][4]u8 = @splat(.{ 93, 140, 37, 255 });
    var gradient: [16][4]u8 = undefined;
    var reversed: [16][4]u8 = undefined;
    var two_colour: [16][4]u8 = undefined;
    var alpha_ramp: [16][4]u8 = undefined;
    for (0..16) |i| {
        const s: u8 = @intCast(i * 17);
        gradient[i] = .{ s, s / 2, 255 - s, 255 };
        reversed[15 - i] = gradient[i];
        two_colour[i] = if ((i % 4 + i / 4) % 2 == 0) .{ 201, 31, 61, 255 } else .{ 21, 181, 91, 255 };
        alpha_ramp[i] = .{ 60, 120, 30, s };
    }
    // BC7 mode 6: a flat colour comes within 1 (the shared low bit), two colours whose channels are all odd
    // exactly, ramps across the whole range within 3 (the weights are not evenly spaced). Measured: 1, 0, 3, 3, 3.
    try testing.expect(roundTrip(.bc7_unorm, flat) <= 1);
    try testing.expectEqual(@as(u8, 0), roundTrip(.bc7_unorm, two_colour));
    try testing.expect(roundTrip(.bc7_unorm, gradient) <= 3);
    try testing.expect(roundTrip(.bc7_unorm, reversed) <= 3);
    try testing.expect(roundTrip(.bc7_unorm, alpha_ramp) <= 3);
    // BC5: flat and two values exactly, a ramp over 0 to 255 within half a step of 8 values. Measured: 0, 0, 14.
    flat[0] = flat[1];
    try testing.expectEqual(@as(u8, 0), roundTrip(.bc5_unorm, flat));
    try testing.expectEqual(@as(u8, 0), roundTrip(.bc5_unorm, two_colour));
    try testing.expect(roundTrip(.bc5_unorm, gradient) <= 255 / 7 / 2 + 1);
}

test "encoding is deterministic: a fixed hash" {
    const gpa = testing.allocator;
    // 64 x 36 texels of integer noise over smooth ramps, so no float rounding enters the input.
    const w = 64;
    const h = 36;
    var pixels: [w * h * 4]u8 = undefined;
    var state: u32 = 1;
    for (&pixels, 0..) |*p, i| {
        state = state *% 1103515245 +% 12345;
        p.* = @truncate((i / 4 % w) * 3 + (i / 4 / w) * 5 + (state >> 27) + (i % 4) * 40);
    }
    var hash: std.hash.Fnv1a_64 = .init();
    for ([_]baked.Format{ .bc7_srgb, .bc5_unorm }) |format| {
        const out = try gpa.alloc(u8, (w / 4) * (h / 4) * 16);
        defer gpa.free(out);
        _ = encodeLevel(format, &pixels, w, h, out, .{});
        hash.update(out);
    }
    try testing.expectEqual(@as(u64, 7680019083373901098), hash.final());
}
