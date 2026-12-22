//! The beach's ground sets: `sand <output folder>` writes, for each of `sets`, four tiling 2048x2048 PNGs (base colour,
//! normal, roughness, height) as the forest's ground.zig does. Six metres a tile, so that a repeat holds a stretch of
//! walked beach and a texel is still about a coarse grain; the engine blends in a second repeat, larger and turned.

const std = @import("std");
const ground = @import("ground");

pub const side = 2048;
pub const metres = 6.0;

pub const Set = struct {
    name: []const u8,
    /// Linear, of the sand as it lies and of what is dug up or blown dry.
    colour: [3]f32,
    dry: [3]f32,
    roughness: f32,
    /// Metres high.
    ripples: f32,
    /// Footprints and scraps of weed and shell in the tile.
    prints: u32,
    scraps: u32,
    /// How much of the surface is a thin dry crust, pitted and broken at its edges.
    crust: f32,
};

pub const sets = [_]Set{
    .{ .name = "sand", .colour = .{ 0.086, 0.071, 0.063 }, .dry = .{ 0.186, 0.147, 0.118 }, .roughness = 0.98, .ripples = 0.0016, .prints = 260, .scraps = 110, .crust = 0 },
    .{ .name = "crust", .colour = .{ 0.108, 0.088, 0.075 }, .dry = .{ 0.182, 0.143, 0.112 }, .roughness = 0.98, .ripples = 0.0012, .prints = 80, .scraps = 150, .crust = 1 },
};

/// Linear, of sand a foot has scuffed loose from the hard beach: dry through, and nearly white beside it.
const loose = [3]f32{ 0.37, 0.3, 0.21 };

const Texel = struct { height: f32 = 0, dry: f32 = 0, dark: f32 = 0, loose: f32 = 0 };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) return error.Usage;
    var dir = try std.Io.Dir.cwd().createDirPathOpen(init.io, args[1], .{});
    defer dir.close(init.io);
    for (sets, 0..) |set, seed| {
        const images = try generate(init.gpa, set, @intCast(100 * (seed + 1)));
        defer for (images) |image| init.gpa.free(image);
        for (images, ground.maps) |image, map| {
            const file = try ground.png(init.gpa, image);
            defer init.gpa.free(file);
            try dir.writeFile(init.io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}_{s}.png", .{ set.name, map }), .data = file });
        }
    }
}

/// Adds `mark` around (x, y) metres, over `reach` metres either way and round the tile's edges.
fn stamp(field: []Texel, x: f32, y: f32, reach: f32, mark: anytype) void {
    const texel = metres / @as(f32, side);
    const r: i32 = @intFromFloat(@ceil(reach / texel));
    const cx: i32 = @intFromFloat(@floor(x / texel));
    const cy: i32 = @intFromFloat(@floor(y / texel));
    var j = -r;
    while (j <= r) : (j += 1) {
        var i = -r;
        while (i <= r) : (i += 1) {
            const at: usize = @intCast(@mod(cy + j, side) * side + @mod(cx + i, side));
            mark.at((@as(f32, @floatFromInt(cx + i)) + 0.5) * texel - x, (@as(f32, @floatFromInt(cy + j)) + 0.5) * texel - y, &field[at]);
        }
    }
}

/// A print on hard sand: it hardly gives, but its skin breaks and dries pale in crumbs along the edge of the sole, most
/// where the foot pushed off, and here and there under it.
const Print = struct {
    cos: f32,
    sin: f32,
    depth: f32,
    /// 1 where the toes pushed off, -1 where the heel came down hardest.
    push: f32,
    seed: u32,

    fn at(p: Print, dx: f32, dy: f32, t: *Texel) void {
        const u = @mod(dx * 0.7 + 0.5, 1);
        const v = @mod(dy * 0.7 + 0.5, 1);
        const slump = 0.09 * (ground.fbm(u, v, 8, 1, 2, p.seed) - 0.5);
        const along = dx * p.cos + dy * p.sin + slump;
        const across = dy * p.cos - dx * p.sin + slump;
        const ball = std.math.hypot((along - 0.065) / 0.085, across / 0.052);
        const heel = std.math.hypot((along + 0.085) / 0.062, across / 0.043);
        const d = @min(ball, heel);
        const bowl = 1 - ground.smooth(0.35, 1.25, d);
        const rim = ground.smooth(0.95, 1.35, d) * (1 - ground.smooth(1.35, 2.3, d)) * (0.6 + 0.4 * ground.smooth(-0.1, 0.15, along));
        t.height += p.depth * (0.45 * rim - bowl);
        const crumbs = ground.smooth(0.44, 0.58, ground.fbm(u, v, 24, 1, 3, p.seed +% 1) + 0.16 * ground.smooth(-0.12, 0.12, along * p.push));
        t.loose = @max(t.loose, crumbs * @max(ground.smooth(0.55, 0.95, d) * (1 - ground.smooth(1.15, 1.55, d)), 0.4 * bowl));
    }
};

/// A scrap of weed, wood or shell.
const Scrap = struct {
    cos: f32,
    sin: f32,
    long: f32,
    wide: f32,
    dark: f32,

    fn at(s: Scrap, dx: f32, dy: f32, t: *Texel) void {
        const along = dx * s.cos + dy * s.sin;
        const across = dy * s.cos - dx * s.sin + 0.25 * s.long * @sin(along / s.long * 2.2);
        const d = std.math.hypot(along / s.long, across / s.wide);
        const in = 1 - ground.smooth(0.7, 1.1, d);
        t.height += 0.7 * s.wide * in;
        t.dark = @max(t.dark, s.dark * in);
    }
};

/// The set's four images, RGBA, `side` square, in ground.maps' order.
pub fn generate(gpa: std.mem.Allocator, set: Set, seed: u32) ![4][]u8 {
    const field = try gpa.alloc(Texel, side * side);
    defer gpa.free(field);
    const fbm = ground.fbm;
    var rng = std.Random.DefaultPrng.init(seed);
    const random = rng.random();
    for (0..side) |y| for (0..side) |x| {
        const u = (@as(f32, @floatFromInt(x)) + 0.5) / side;
        const v = (@as(f32, @floatFromInt(y)) + 0.5) / side;
        const swell = fbm(u, v, 5, 1, 4, seed);
        const grain = fbm(u, v, 512, 1, 2, seed + 10);
        const lumps = fbm(u, v, 60, 1, 3, seed + 12);
        const patch = ground.smooth(0.42, 0.62, fbm(u, v, 6, 1, 4, seed + 20));
        // Low ridges a hand apart, bent by a slow noise that repeats with the tile, dying out in patches.
        const bend = 2.1 * fbm(u, v, 4, 1, 3, seed + 30) + 0.22 * fbm(u, v, 19, 1, 2, seed + 33);
        const wave = @sin(2 * std.math.pi * (@as(f32, 58) * v + 11 * u + bend * 4));
        const ripple = 0.5 + 0.5 * wave - 0.18 * wave * wave;
        const pits = ground.smooth(0.56, 0.72, fbm(u, v, 100, 1, 2, seed + 40)) * set.crust;
        const plates = ground.smooth(0.44, 0.50, fbm(u, v, 15, 1, 4, seed + 42)) * set.crust;
        // Each texel a grain of its own: one in twenty dark, one in twenty pale.
        const pick = random.float(f32);
        const tone: f32 = if (pick < 0.05) 0.6 else if (pick > 0.95) -0.6 else 0.5 * (random.float(f32) - 0.5);
        // Clumps of a few, which last a little further off.
        const clump = fbm(u, v, 1024, 1, 1, seed + 50) - 0.5;
        field[y * side + x] = .{
            .height = 0.016 * swell + set.ripples * ripple * (0.25 + 0.75 * patch) + 0.0018 * lumps + 0.0009 * grain + 0.0004 * random.float(f32) + 0.0012 * clump + 0.002 * plates - 0.0016 * pits,
            .dry = std.math.clamp(0.30 * patch * ripple + 0.55 * plates + 0.5 * (lumps - 0.5) + 0.35 * (swell - 0.5), 0, 1),
            .dark = 0.35 * pits + 0.30 * (grain - 0.5) + tone - 0.9 * clump,
        };
    };
    const tau = 2 * std.math.pi;
    // Most prints follow each other in strides; the rest are a few steps left of older walks.
    var left = set.prints;
    while (left > 0) {
        const steps = @min(left, random.intRangeAtMost(u32, 3, 11));
        left -= steps;
        var heading = tau * random.float(f32);
        var x = metres * random.float(f32);
        var y = metres * random.float(f32);
        const depth = 0.0006 + 0.0014 * random.float(f32);
        const push: f32 = if (random.boolean()) 1 else -1;
        for (0..steps) |k| {
            heading += 0.16 * (random.float(f32) - 0.5);
            x += 0.68 * @cos(heading);
            y += 0.68 * @sin(heading);
            const foot: f32 = if (k % 2 == 0) 0.09 else -0.09;
            const turn = heading + 1.2 * foot;
            stamp(field, x - foot * @sin(heading), y + foot * @cos(heading), 0.3, Print{ .cos = @cos(turn), .sin = @sin(turn), .depth = depth * (0.7 + 0.6 * random.float(f32)), .push = push, .seed = random.int(u16) });
        }
    }
    for (0..set.scraps) |_| {
        const a = tau * random.float(f32);
        const size = std.math.pow(f32, random.float(f32), 3);
        stamp(field, metres * random.float(f32), metres * random.float(f32), 0.14, Scrap{ .cos = @cos(a), .sin = @sin(a), .long = 0.012 + 0.09 * size, .wide = 0.006 + 0.007 * random.float(f32), .dark = 0.5 + 0.45 * random.float(f32) });
    }

    var lo = std.math.inf(f32);
    var hi = -std.math.inf(f32);
    for (field) |t| {
        lo = @min(lo, t.height);
        hi = @max(hi, t.height);
    }
    var images: [4][]u8 = undefined;
    for (&images) |*image| image.* = try gpa.alloc(u8, side * side * 4);
    const texel = metres / @as(f32, side);
    for (0..side) |y| for (0..side) |x| {
        const i = y * side + x;
        const t = field[i];
        const dry = std.math.clamp(t.dry, 0, 1);
        const shade = 1 - std.math.clamp(t.dark, -0.8, 0.9);
        for (0..3) |c| {
            const lying = set.colour[c] + (set.dry[c] - set.colour[c]) * dry;
            images[0][i * 4 + c] = ground.srgb((lying + (loose[c] - lying) * t.loose) * shade);
        }
        images[0][i * 4 + 3] = 255;
        const dx = (field[y * side + (x + 1) % side].height - field[y * side + (x + side - 1) % side].height) / (2 * texel);
        const up = (field[((y + side - 1) % side) * side + x].height - field[((y + 1) % side) * side + x].height) / (2 * texel);
        const len = @sqrt(dx * dx + up * up + 1);
        images[1][i * 4 ..][0..4].* = .{ ground.unorm(0.5 - 0.5 * dx / len), ground.unorm(0.5 - 0.5 * up / len), ground.unorm(0.5 + 0.5 / len), 255 };
        const r = ground.unorm(set.roughness + 0.08 * (dry - 0.4));
        images[2][i * 4 ..][0..4].* = .{ r, r, r, 255 };
        const h = ground.unorm((t.height - lo) / (hi - lo));
        images[3][i * 4 ..][0..4].* = .{ h, h, h, 255 };
    };
    return images;
}

test "the sand tiles: its edges step no more than its inside" {
    const gpa = std.testing.allocator;
    const images = try generate(gpa, sets[0], 100);
    defer for (images) |image| gpa.free(image);
    const h = images[3];
    var inside: i16 = 0;
    var edge: i16 = 0;
    for (0..side) |y| {
        for (0..side - 1) |x| inside = @max(inside, @as(i16, @intCast(@abs(@as(i16, h[(y * side + x) * 4]) - h[(y * side + x + 1) * 4]))));
        edge = @max(edge, @as(i16, @intCast(@abs(@as(i16, h[(y * side + side - 1) * 4]) - h[y * side * 4]))));
    }
    try std.testing.expect(edge <= inside);
}
