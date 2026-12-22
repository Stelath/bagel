//! Trial pictures of a generated world, written as PPM.

const std = @import("std");
const image = @import("image.zig");
const Image = image.Image;
const Ground = @import("../ground.zig").Ground;
const stream = @import("../stream.zig");
const placement = @import("../placement.zig");
const density = @import("../density.zig");
const World = @import("../world.zig").World;
const render = @import("render.zig");
const terrain = @import("../terrain.zig");

/// What the pictures read, gathered from a World.
const Input = struct {
    ground: Ground,
    /// Drainage area in square metres on the map grid.
    area: []const f32,
    stream: stream.Stream,
    water: stream.Index,
    m: usize,
    maps: []const []u8,
    /// The same density maps as placement reads them, in world coordinates.
    density: placement.Maps,
    placed: placement.Placed,
    size: f32,
    seed: u32,
};

var side: usize = 1024;
const green = [_][3]f32{ .{ 0.35, 0.5, 0.25 }, .{ 0.6, 0.62, 0.38 }, .{ 0.75, 0.68, 0.55 }, .{ 0.95, 0.93, 0.9 } };

pub fn all(gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, w: World) !void {
    const in: Input = .{ .ground = w.ground, .area = w.area, .stream = w.stream, .water = w.water, .m = w.m, .maps = &w.maps, .density = w.densityMaps(), .placed = w.placed, .size = w.size, .seed = w.seed };
    side = @min(1024, w.m);
    const g = in.ground;
    // Before erosion: the uplift noise stretched over the final height range, plus the small noise.
    const initial = try gpa.alloc(f32, g.n * g.n);
    defer gpa.free(initial);
    @memset(initial, 0);
    terrain.field(initial, g.n, g.spacing, 0, in.seed, terrain.uplift);
    var lo = std.math.inf(f32);
    var hi = -std.math.inf(f32);
    for (g.h) |v| {
        lo = @min(lo, v);
        hi = @max(hi, v);
    }
    for (initial) |*v| v.* = lo + v.* * (hi - lo);
    terrain.field(initial, g.n, g.spacing, 0, in.seed, terrain.detail);
    const before = try image.relief(gpa, initial, g.n, g.spacing, side, 1);
    defer gpa.free(before);
    const after = try image.relief(gpa, g.h, g.n, g.spacing, side, 1);
    defer gpa.free(after);
    const f = g.n / side;
    var img = try Image.init(gpa, side, side);
    defer img.deinit(gpa);

    for ([2][]const f32{ initial, g.h }, [2][]const f32{ before, after }, [2][]const u8{ "relief_before.ppm", "relief_after.ppm" }) |h, shade, name| {
        for (0..side) |y| for (0..side) |x| {
            const t = (h[y * f * g.n + x * f] - lo) / (hi - lo);
            img.set(x, y, image.scale(image.ramp(t, &green), 0.25 + 0.95 * shade[y * side + x]));
        };
        try img.write(io, dir, name);
    }

    // Slope: green under 10 degrees, yellow by 25, red beyond 35.
    for (0..side) |y| for (0..side) |x| {
        var sum: f32 = 0;
        for (0..f) |dz| for (0..f) |dx| {
            sum += slopeAt(g, x * f + dx, y * f + dz);
        };
        const deg = std.math.radiansToDegrees(std.math.atan(sum / @as(f32, @floatFromInt(f * f))));
        const c = image.ramp(deg / 35, &.{ .{ 0.1, 0.45, 0.1 }, .{ 0.35, 0.75, 0.25 }, .{ 0.85, 0.85, 0.2 }, .{ 0.95, 0.75, 0.15 }, .{ 0.9, 0.1, 0.1 } });
        img.set(x, y, image.scale(c, 0.55 + 0.6 * after[y * side + x]));
    };
    try img.write(io, dir, "slope.ppm");

    // Flow: largest drainage area in each pixel, on a log scale, the stream in red.
    const fm = in.m / side;
    for (0..side) |y| for (0..side) |x| {
        var most: f32 = 1;
        for (0..fm) |dz| for (0..fm) |dx| {
            most = @max(most, in.area[(y * fm + dz) * in.m + x * fm + dx] / (g.spacing * g.spacing));
        };
        const t = @log10(most) / @log10(@as(f32, @floatFromInt(g.n * g.n / 4)));
        img.set(x, y, image.mixColour(image.scale(.{ 1, 1, 1 }, 0.3 + 0.5 * after[y * side + x]), .{ 0.05, 0.25, 0.9 }, std.math.clamp(t * 1.6 - 0.35, 0, 1)));
    };
    drawStream(img, in.stream, in.size, .{ 1, 0.1, 0.1 });
    try img.write(io, dir, "flow.ppm");

    // Moisture: brown dry to blue wet.
    try mapImage(&img, in.m, in.maps[density.kinds.len], after, &.{ .{ 0.6, 0.45, 0.25 }, .{ 0.55, 0.7, 0.35 }, .{ 0.15, 0.45, 0.85 } });
    try img.write(io, dir, "moisture.ppm");

    const ramps = [_][]const [3]f32{
        &.{ .{ 0.9, 0.9, 0.85 }, .{ 0.1, 0.55, 0.1 } },
        &.{ .{ 0.9, 0.9, 0.85 }, .{ 0.0, 0.3, 0.25 } },
        &.{ .{ 0.9, 0.9, 0.85 }, .{ 0.45, 0.55, 0.1 } },
        &.{ .{ 0.9, 0.9, 0.85 }, .{ 0.35, 0.3, 0.3 } },
        &.{ .{ 0.9, 0.9, 0.85 }, .{ 0.3, 0.75, 0.2 } },
        &.{ .{ 0.9, 0.9, 0.85 }, .{ 0.95, 0.8, 0.0 } },
    };
    for (density.kinds, ramps) |k, r| {
        try mapImage(&img, in.m, in.maps[@backingInt(k)], after, r);
        var name: [32]u8 = undefined;
        try img.write(io, dir, try std.fmt.bufPrint(&name, "density_{t}.ppm", .{k}));
    }

    try placementImage(gpa, io, dir, in, lo, hi);
    try cropImage(gpa, io, dir, in);
    try render.views(gpa, io, dir, .{ .ground = g, .density = in.density, .placed = in.placed, .stream = in.stream, .water = in.water });
}

fn slopeAt(g: Ground, x: usize, z: usize) f32 {
    const l = if (x == 0) x else x - 1;
    const r = if (x == g.n - 1) x else x + 1;
    const u = if (z == 0) z else z - 1;
    const d = if (z == g.n - 1) z else z + 1;
    const gx = (g.h[z * g.n + r] - g.h[z * g.n + l]) / (@as(f32, @floatFromInt(r - l)) * g.spacing);
    const gz = (g.h[d * g.n + x] - g.h[u * g.n + x]) / (@as(f32, @floatFromInt(d - u)) * g.spacing);
    return @sqrt(gx * gx + gz * gz);
}

fn mapImage(img: *Image, m: usize, map: []const u8, shade: []const f32, r: []const [3]f32) !void {
    const f = m / side;
    for (0..side) |y| for (0..side) |x| {
        var sum: f32 = 0;
        for (0..f) |dz| for (0..f) |dx| {
            sum += @floatFromInt(map[(y * f + dz) * m + x * f + dx]);
        };
        const t = sum / @as(f32, @floatFromInt(f * f)) / 255;
        img.set(x, y, image.scale(image.ramp(t, r), 0.55 + 0.55 * shade[y * side + x]));
    };
}

fn drawStream(img: Image, s: stream.Stream, size: f32, c: [3]f32) void {
    const px = @as(f32, @floatFromInt(img.w)) / size;
    for (s.lines) |line| for (line) |p| {
        const x: usize = @intFromFloat(@min(p.x * px, @as(f32, @floatFromInt(img.w - 1))));
        const y: usize = @intFromFloat(@min(p.z * px, @as(f32, @floatFromInt(img.h - 1))));
        img.set(x, y, c);
    };
}

const kind_colours = [_][3]f32{ .{ 0.2, 0.65, 0.1 }, .{ 0.05, 0.25, 0.45 }, .{ 0.75, 0.7, 0.35 }, .{ 0.75, 0.2, 0.15 } };

/// Every instance as one pixel at 4 m a pixel over the shaded relief, trees drawn last.
fn placementImage(gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, in: Input, lo: f32, hi: f32) !void {
    const big: usize = @min(2048, in.ground.n);
    const g = in.ground;
    const shade = try image.relief(gpa, g.h, g.n, g.spacing, big, 1);
    defer gpa.free(shade);
    var img = try Image.init(gpa, big, big);
    defer img.deinit(gpa);
    const f = g.n / big;
    for (0..big) |y| for (0..big) |x| {
        const t = (g.h[y * f * g.n + x * f] - lo) / (hi - lo);
        _ = t;
        img.set(x, y, image.scale(.{ 0.85, 0.83, 0.75 }, 0.35 + 0.75 * shade[y * big + x]));
    };
    const half = in.size / 2;
    const px = @as(f32, @floatFromInt(big)) / in.size;
    for ([_]placement.Kind{ .shrub, .rock, .broadleaf, .conifer }) |want| {
        for (in.placed.instances, in.placed.kinds) |inst, k| if (k == want) {
            const x: usize = @intFromFloat((inst.position[0] + half) * px);
            const y: usize = @intFromFloat((inst.position[2] + half) * px);
            img.set(@min(x, big - 1), @min(y, big - 1), image.scale(kind_colours[@backingInt(k)], 0.6 + 0.5 * shade[@min(y, big - 1) * big + @min(x, big - 1)]));
        };
    }
    drawStream(img, in.stream, in.size, .{ 0.1, 0.35, 1 });
    try img.write(io, dir, "placement.ppm");
}

/// 500 m by 500 m at half a metre a pixel, around the point of the main stream with the most even
/// mix of forest and meadow, every instance drawn as a disc of roughly its crown.
fn cropImage(gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, in: Input) !void {
    const extent: f32 = 500;
    const res = 1000;
    const g = in.ground;
    const half = in.size / 2;
    const main = in.stream.lines[0];
    var best: usize = 0;
    var best_score = std.math.inf(f32);
    var k: usize = 0;
    while (k < main.len) : (k += 200) {
        const p = main[k];
        if (p.x < extent or p.z < extent or p.x > in.size - extent or p.z > in.size - extent) continue;
        var forest: f32 = 0;
        var samples: f32 = 0;
        var dz: f32 = -extent / 2;
        while (dz < extent / 2) : (dz += 20) {
            var dx: f32 = -extent / 2;
            while (dx < extent / 2) : (dx += 20) {
                forest += in.density.at(.broadleaf, p.x + dx - half, p.z + dz - half) + in.density.at(.conifer, p.x + dx - half, p.z + dz - half);
                samples += 1;
            }
        }
        const score = @abs(forest / samples - 0.45);
        if (score < best_score) {
            best_score = score;
            best = k;
        }
    }
    const x0 = main[best].x - extent / 2;
    const z0 = main[best].z - extent / 2;
    var img = try Image.init(gpa, res, res);
    defer img.deinit(gpa);
    const mpp = extent / res;
    for (0..res) |y| for (0..res) |x| {
        const wx = x0 + (@as(f32, @floatFromInt(x)) + 0.5) * mpp;
        const wz = z0 + (@as(f32, @floatFromInt(y)) + 0.5) * mpp;
        const e = 0.5;
        const hx = g.height(wx + e - half, wz - half) - g.height(wx - e - half, wz - half);
        const hz = g.height(wx - half, wz + e - half) - g.height(wx - half, wz - e - half);
        const gx = hx / (2 * e);
        const gz = hz / (2 * e);
        const sh = @max(0, (0.5 * gx + 0.7071 + 0.5 * gz) / @sqrt(gx * gx + gz * gz + 1));
        const grass = in.density.at(.grass, wx - half, wz - half);
        const flowers = in.density.at(.flowers, wx - half, wz - half);
        var c = image.mixColour(.{ 0.45, 0.4, 0.3 }, .{ 0.4, 0.62, 0.25 }, grass);
        c = image.mixColour(c, .{ 0.9, 0.8, 0.15 }, flowers * 0.8);
        img.set(x, y, image.scale(c, 0.35 + 0.8 * sh));
    };
    // The water, from the stream's points.
    for (in.stream.lines) |line| for (line) |p| {
        disc(img, x0, z0, mpp, p.x, p.z, p.half_width, .{ 0.15, 0.35, 0.8 });
    };
    const radius = [_]f32{ 2.6, 1.8, 0.9, 0.6 };
    for ([_]placement.Kind{ .rock, .shrub, .broadleaf, .conifer }) |want| {
        for (in.placed.instances, in.placed.kinds) |inst, kk| if (kk == want) {
            const x = inst.position[0] + half;
            const z = inst.position[2] + half;
            if (x < x0 - 5 or z < z0 - 5 or x > x0 + extent + 5 or z > z0 + extent + 5) continue;
            disc(img, x0, z0, mpp, x, z, radius[@backingInt(kk)] * inst.scale, kind_colours[@backingInt(kk)]);
        };
    }
    try img.write(io, dir, "crop.ppm");
}

fn disc(img: Image, x0: f32, z0: f32, mpp: f32, x: f32, z: f32, r: f32, c: [3]f32) void {
    const cx = (x - x0) / mpp;
    const cz = (z - z0) / mpp;
    const rp = r / mpp;
    var y = @max(0, @floor(cz - rp));
    while (y <= @min(@as(f32, @floatFromInt(img.h - 1)), cz + rp)) : (y += 1) {
        var xx = @max(0, @floor(cx - rp));
        while (xx <= @min(@as(f32, @floatFromInt(img.w - 1)), cx + rp)) : (xx += 1) {
            const dx = xx + 0.5 - cx;
            const dy = y + 0.5 - cz;
            const d2 = dx * dx + dy * dy;
            if (d2 > rp * rp) continue;
            // Lit from the north-west so crowns read as rounded.
            const lit = 0.75 + 0.35 * (-(dx + dy) / (rp * 1.41));
            img.set(@intFromFloat(xx), @intFromFloat(y), image.scale(c, lit));
        }
    }
}
