//! The canopy maps the engine draws the forest from past its hand-over (`readMap` in the engine's
//! src/world/format.zig): every placed instance of a kind with a voxel form stamped in from that form seen from
//! above. Per column of the form's finest level, the cover is one less the transmittance down through its voxels'
//! vertical coverage, the crown top the top of its highest covered voxel, and the albedo
//! is that of its voxels weighted by how much of each is seen from above. Overlapping crowns multiply their
//! transmittance; each texel keeps the highest crown top over it, and of the tree that top is on, where the texel lies
//! in its crown and its tint's hash: a crown is a few texels wide, so its round light and its own colour are told, not
//! found again from heights.

const std = @import("std");
const baked = @import("baked");
const format = @import("world_format");
const pool = @import("pool.zig");
const placement = @import("placement.zig");
const Ground = @import("ground.zig").Ground;

pub const names = [_][]const u8{ "canopy_shape", "canopy_look" };

/// One kind's voxel form seen from above: a column per voxel of its finest level along x and z, x fastest.
pub const Form = struct {
    /// Mesh space: x and z of column (0, 0)'s corner, and a column's side.
    origin: [2]f32,
    voxel: f32,
    nx: usize,
    nz: usize,
    /// Mesh units from the origin on x and z that every column lies within.
    reach: f32,
    /// Mesh units: the radius of a disc as large as the crown seen from above.
    crown: f32,
    columns: []Column,

    pub fn deinit(f: Form, gpa: std.mem.Allocator) void {
        gpa.free(f.columns);
    }
};

pub const Column = struct {
    cover: f32 = 0,
    /// Mesh y of the top of the highest voxel with cover.
    top: f32 = 0,
    /// What of the column's voxels is seen from above, and the sum of their linear albedo by it.
    weight: f32 = 0,
    albedo: [3]f32 = @splat(0),
};

/// `mesh`'s finest voxel level as columns; error.NoVoxelForm without one.
pub fn form(gpa: std.mem.Allocator, mesh: baked.Mesh) !Form {
    if (mesh.voxel_levels.len == 0) return error.NoVoxelForm;
    const l = mesh.voxel_levels[0];
    const nx: usize = l.dims[0];
    const ny: usize = l.dims[1];
    const nz: usize = l.dims[2];
    const columns = try gpa.alloc(Column, nx * nz);
    errdefer gpa.free(columns);
    @memset(columns, .{});
    // Every voxel's record, or null, densely.
    const records = try gpa.alloc(?baked.Voxel, nx * ny * nz);
    defer gpa.free(records);
    @memset(records, null);
    const bd = l.brickDims();
    for (0..bd[2]) |bz| for (0..bd[1]) |by| for (0..bd[0]) |bx| {
        const brick = mesh.bricks[l.first_brick + (bz * bd[1] + by) * bd[0] + bx];
        const bits = brick.bits();
        for (0..64) |bit| if (bits >> @intCast(bit) & 1 != 0) {
            const below = bits & ((@as(u64, 1) << @intCast(bit)) - 1);
            const x = bx * 4 + bit % 4;
            const y = by * 4 + bit / 4 % 4;
            const z = bz * 4 + bit / 16;
            records[(z * ny + y) * nx + x] = mesh.voxels[brick.base + @popCount(below)];
        };
    };
    var reach: f32 = 0;
    var seen: f32 = 0;
    for (0..nz) |z| for (0..nx) |x| {
        const c = &columns[z * nx + x];
        var t: f32 = 1;
        var y = ny;
        while (y > 0) {
            y -= 1;
            const v = records[(z * ny + y) * nx + x] orelse continue;
            const cover = unorm(v.coverage[1]);
            if (cover <= 0) continue;
            if (c.weight == 0) c.top = l.origin[1] + @as(f32, @floatFromInt(y + 1)) * l.voxel_size;
            const w = cover * t;
            t *= 1 - cover;
            c.weight += w;
            for (&c.albedo, v.albedo) |*a, s| a.* += w * srgbToLinear(s);
        }
        c.cover = 1 - t;
        seen += c.cover;
        if (c.weight > 0) for ([_]usize{ x, x + 1 }) |cx| for ([_]usize{ z, z + 1 }) |cz| {
            const px = l.origin[0] + @as(f32, @floatFromInt(cx)) * l.voxel_size;
            const pz = l.origin[2] + @as(f32, @floatFromInt(cz)) * l.voxel_size;
            reach = @max(reach, @sqrt(px * px + pz * pz));
        };
    };
    return .{ .origin = .{ l.origin[0], l.origin[2] }, .voxel = l.voxel_size, .nx = nx, .nz = nz, .reach = reach, .crown = @max(l.voxel_size, l.voxel_size * @sqrt(seen / std.math.pi)), .columns = columns };
}

/// Shape texel rows per band, each band stamped on its own.
const band_rows = 16;
/// Sub-points per shape texel side: each texel is the mean of `sub` by `sub` points of the forms.
const sub = 2;
/// Passes of filling texels without crowns from their neighbours, before the rest take the mean.
const fill_passes = 2;

pub const Maps = struct {
    /// (2 m) by (2 m) and m by m texels of four bytes, as `names` lists them.
    shape: []u8,
    look: []u8,

    pub fn deinit(m: Maps, gpa: std.mem.Allocator) void {
        gpa.free(m.shape);
        gpa.free(m.look);
    }
};

/// The canopy of `placed` on maps of `m` texels a side `spacing` apart from `origin`, from `forms` by kind (null:
/// a kind left out). shortcut: an instance's lean and any scale a game gives its kind are left out of
/// its stamp; stamp the full rotation and take the game's scales once a world leans its trees far or scales a kind.
pub fn build(gpa: std.mem.Allocator, placed: placement.Placed, ground: Ground, forms: [placement.kind_count]?Form, m: usize, spacing: f32, origin: f32) !Maps {
    const n = 2 * m;
    const shape = try gpa.alloc(u8, n * n * 4);
    errdefer gpa.free(shape);
    const look = try gpa.alloc(u8, m * m * 4);
    errdefer gpa.free(look);
    // Instances with a form, by z, so each band finds its own by bisection.
    var order: std.ArrayList(u32) = .empty;
    defer order.deinit(gpa);
    var reach: f32 = 0;
    for (placed.kinds, 0..) |k, i| if (forms[@backingInt(k)]) |f| {
        try order.append(gpa, @intCast(i));
        reach = @max(reach, f.reach * placed.instances[i].scale);
    };
    std.mem.sortUnstable(u32, order.items, placed.instances, struct {
        fn less(inst: []const placement.Instance, a: u32, b: u32) bool {
            const za = inst[a].position[2];
            const zb = inst[b].position[2];
            return za < zb or (za == zb and a < b);
        }
    }.less);
    // Per look texel: whether any crown is over it, for the fill.
    const filled = try gpa.alloc(bool, m * m);
    defer gpa.free(filled);
    var failed = std.atomic.Value(bool).init(false);
    const Ctx = struct { gpa: std.mem.Allocator, placed: placement.Placed, ground: Ground, forms: *const [placement.kind_count]?Form, order: []const u32, reach: f32, n: usize, h: f32, origin: f32, shape: []u8, look: []u8, filled: []bool, failed: *std.atomic.Value(bool) };
    const ctx: Ctx = .{ .gpa = gpa, .placed = placed, .ground = ground, .forms = &forms, .order = order.items, .reach = reach, .n = n, .h = spacing / 2, .origin = origin, .shape = shape, .look = look, .filled = filled, .failed = &failed };
    pool.forRows(n / band_rows, ctx, struct {
        fn f(c: Ctx, band: usize) void {
            stampBand(c, band) catch c.failed.store(true, .monotonic);
        }
    }.f);
    if (failed.load(.monotonic)) return error.OutOfMemory;
    try fill(gpa, shape, n, look, m, filled);
    return .{ .shape = shape, .look = look };
}

/// Whether the ground falls away faster than two in one within `h` metres of x, z.
fn sheer(ground: Ground, x: f32, z: f32, h: f32) bool {
    const g = ground.height(x, z);
    for ([_][2]f32{ .{ h, 0 }, .{ -h, 0 }, .{ 0, h }, .{ 0, -h } }) |d| if (g - ground.height(x + d[0], z + d[1]) > 2 * h) return true;
    return false;
}

const Texel = struct {
    t: [sub * sub]f32 = @splat(1),
    top: f32 = 0,
    column: Column = .{},
    /// Of the tree `top` is on: how far across its crown the texel lies, in crown radii, and its tint's hash.
    lean: [2]f32 = .{ 0, 0 },
    tint: f32 = 0,
};

fn stampBand(c: anytype, band: usize) !void {
    const n = c.n;
    const h = c.h;
    const k0 = band * band_rows;
    const texels = try c.gpa.alloc(Texel, band_rows * n);
    defer c.gpa.free(texels);
    @memset(texels, .{});
    const z_lo = c.origin + (@as(f32, @floatFromInt(k0)) - 0.5) * h - c.reach;
    const z_hi = c.origin + (@as(f32, @floatFromInt(k0 + band_rows)) - 0.5) * h + c.reach;
    const inst = c.placed.instances;
    // The first instance at or past z_lo.
    var at: usize = 0;
    var hi = c.order.len;
    while (at < hi) {
        const mid = (at + hi) / 2;
        if (inst[c.order[mid]].position[2] < z_lo) at = mid + 1 else hi = mid;
    }
    while (at < c.order.len and inst[c.order[at]].position[2] <= z_hi) : (at += 1) {
        const i = c.order[at];
        const p = inst[i];
        const f = c.forms[@backingInt(c.placed.kinds[i])].?;
        const r = f.reach * p.scale;
        const q = p.rotation;
        const i_lo: usize = @intFromFloat(@max(0, @floor((p.position[0] - r - c.origin) / h)));
        const i_hi: usize = @min(n - 1, @as(usize, @intFromFloat(@max(0, @ceil((p.position[0] + r - c.origin) / h)))));
        const k_lo: usize = @max(k0, @as(usize, @intFromFloat(@max(0, @floor((p.position[2] - r - c.origin) / h)))));
        const k_hi: usize = @min(k0 + band_rows - 1, @as(usize, @intFromFloat(@max(0, @ceil((p.position[2] + r - c.origin) / h)))));
        if (k_lo > k_hi) continue;
        for (k_lo..k_hi + 1) |k| for (i_lo..i_hi + 1) |ix| {
            const texel = &texels[(k - k0) * n + ix];
            const cx = c.origin + @as(f32, @floatFromInt(ix)) * h;
            const cz = c.origin + @as(f32, @floatFromInt(k)) * h;
            // A crown over the edge of a cliff would hang down its face, which the maps cannot tell from ground.
            if (p.position[1] - c.ground.height(cx, cz) > 6 or sheer(c.ground, cx, cz, h)) continue;
            for (0..sub) |sz| for (0..sub) |sx| {
                const dx = cx + ((@as(f32, @floatFromInt(sx)) + 0.5) / sub - 0.5) * h - p.position[0];
                const dz = cz + ((@as(f32, @floatFromInt(sz)) + 0.5) / sub - 0.5) * h - p.position[2];
                // Into mesh space by the conjugate rotation, about the vertical only.
                const l = rotateY(q, dx, dz);
                const fx = (l[0] / p.scale - f.origin[0]) / f.voxel;
                const fz = (l[1] / p.scale - f.origin[1]) / f.voxel;
                if (!(fx >= 0 and fz >= 0)) continue;
                const ux: usize = @intFromFloat(fx);
                const uz: usize = @intFromFloat(fz);
                if (ux >= f.nx or uz >= f.nz) continue;
                const col = f.columns[uz * f.nx + ux];
                if (col.weight == 0) continue;
                texel.t[sz * sub + sx] *= 1 - col.cover;
                const top = p.position[1] + col.top * p.scale - c.ground.height(cx, cz);
                if (top > texel.top) {
                    texel.top = top;
                    const across = f.crown * p.scale;
                    texel.lean = .{ (cx - p.position[0]) / across, (cz - p.position[2]) / across };
                    texel.tint = tintHash(p.position[0], p.position[2]);
                }
                const w: f32 = 1.0 / @as(f32, sub * sub);
                const s = &texel.column;
                s.weight += w * col.weight;
                for (&s.albedo, col.albedo) |*a, b| a.* += w * b;
            };
        };
    }
    for (0..band_rows) |row| for (0..n) |ix| {
        const texel = texels[row * n + ix];
        const s = texel.column;
        var t: f32 = 0;
        for (texel.t) |v| t += v;
        const out = c.shape[((k0 + row) * n + ix) * 4 ..][0..4];
        const has = s.weight > 0;
        out.* = .{
            if (has) byte(texel.top / format.canopy_height_unit) else 0,
            byte((1 - t / (sub * sub)) * 255),
            if (has) byte(127.5 + 127.5 * texel.lean[0]) else 0,
            if (has) byte(127.5 + 127.5 * texel.lean[1]) else 0,
        };
    };
    // Each look texel from its 2 by 2 shape texels, all in this band.
    const m = n / 2;
    for (0..band_rows / 2) |row| for (0..m) |ix| {
        var s: Column = .{};
        var tint: f32 = 0;
        for (0..2) |dz| for (0..2) |dx| {
            const texel = texels[(2 * row + dz) * n + 2 * ix + dx];
            const col = texel.column;
            s.weight += col.weight;
            for (&s.albedo, col.albedo) |*a, b| a.* += b;
            tint += col.weight * texel.tint;
        };
        const at_look = (k0 / 2 + row) * m + ix;
        const out = c.look[at_look * 4 ..][0..4];
        c.filled[at_look] = s.weight > 0;
        out.* = if (s.weight > 0) .{ linearToSrgb(s.albedo[0] / s.weight), linearToSrgb(s.albedo[1] / s.weight), linearToSrgb(s.albedo[2] / s.weight), byte(tint / s.weight * 255) } else @splat(0);
    };
}

/// Texels without crowns take their filled neighbours' mean, `fill_passes` times, then the mean of all filled
/// ones: the shape's place in its crown and the look, so filtering at a crown's edge blends in nothing else.
fn fill(gpa: std.mem.Allocator, shape: []u8, n: usize, look: []u8, m: usize, look_filled: []bool) !void {
    const shape_filled = try gpa.alloc(bool, n * n);
    defer gpa.free(shape_filled);
    for (shape_filled, 0..) |*f, i| f.* = shape[4 * i + 1] > 0;
    try fillMap(gpa, shape, n, shape_filled, .{ 2, 3 });
    try fillMap(gpa, look, m, look_filled, .{ 0, 4 });
}

fn fillMap(gpa: std.mem.Allocator, map: []u8, side: usize, filled: []bool, channels: [2]usize) !void {
    const next = try gpa.alloc(bool, filled.len);
    defer gpa.free(next);
    for (0..fill_passes) |_| {
        @memcpy(next, filled);
        for (0..side) |k| for (0..side) |i| {
            const at = k * side + i;
            if (filled[at]) continue;
            var sum: [4]u32 = @splat(0);
            var count: u32 = 0;
            for (k -| 1..@min(side, k + 2)) |kk| for (i -| 1..@min(side, i + 2)) |ii| if (filled[kk * side + ii]) {
                count += 1;
                for (channels[0]..channels[1]) |ch| sum[ch] += map[(kk * side + ii) * 4 + ch];
            };
            if (count == 0) continue;
            for (channels[0]..channels[1]) |ch| map[at * 4 + ch] = @intCast((sum[ch] + count / 2) / count);
            next[at] = true;
        };
        // Filled this pass from last pass's texels only: copy back after, so the order of the scan changes nothing.
        @memcpy(filled, next);
    }
    var sum: [4]u64 = @splat(0);
    var count: u64 = 0;
    for (filled, 0..) |f, at| if (f) {
        count += 1;
        for (channels[0]..channels[1]) |ch| sum[ch] += map[at * 4 + ch];
    };
    if (count == 0) return;
    for (filled, 0..) |f, at| if (!f) {
        for (channels[0]..channels[1]) |ch| map[at * 4 + ch] = @intCast((sum[ch] + count / 2) / count);
    };
}

/// World offset (dx, dz) turned by the conjugate of `q`'s turn about the vertical, as x and z.
fn rotateY(q: [4]f32, dx: f32, dz: f32) [2]f32 {
    // The turn's angle from the quaternion's y and w, leaving out the small lean.
    const len = @sqrt(q[1] * q[1] + q[3] * q[3]);
    const s = q[1] / len;
    const co = q[3] / len;
    // A turn by 2a about y: cos 2a = c^2 - s^2, sin 2a = 2 s c; its conjugate turns back.
    const c2 = co * co - s * s;
    const s2 = 2 * s * co;
    return .{ c2 * dx - s2 * dz, s2 * dx + c2 * dz };
}

/// shaders/shared.slang's `hash01` of the bits of an instance's x and z with `leafTint`'s salt, so a tree keeps its tint
/// past the hand-over.
fn tintHash(x: f32, z: f32) f32 {
    var h = (@as(u32, @bitCast(x)) *% 0x8da6b343) ^ (@as(u32, @bitCast(z)) *% 0xd8163841) ^ (311 *% @as(u32, 0xcb1ab31f));
    h ^= h >> 16;
    h *%= 0x7feb352d;
    h ^= h >> 15;
    h *%= 0x846ca68b;
    h ^= h >> 16;
    return @as(f32, @floatFromInt(h >> 8)) / 16777216.0;
}

fn unorm(v: u8) f32 {
    return @as(f32, @floatFromInt(v)) / 255;
}

fn byte(v: f32) u8 {
    return @intFromFloat(std.math.clamp(@round(v), 0, 255));
}

fn srgbToLinear(c: u8) f32 {
    const v = unorm(c);
    return if (v <= 0.04045) v / 12.92 else std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}

fn linearToSrgb(v: f32) u8 {
    const c = std.math.clamp(v, 0, 1);
    return byte(255 * (if (c <= 0.0031308) c * 12.92 else 1.055 * std.math.pow(f32, c, 1.0 / 2.4) - 0.055));
}

test "a lone form stamps its cover, crown top, place in the crown and turn" {
    const gpa = std.testing.allocator;
    // Two columns of 2 m, so the form is 4 m along x and 2 m along z, each three quarters covered from above.
    var columns: [2]Column = @splat(.{ .cover = 0.75, .top = 6, .weight = 0.75, .albedo = @splat(0.75 * 0.2) });
    var forms: [placement.kind_count]?Form = @splat(null);
    forms[0] = .{ .origin = .{ -2, -1 }, .voxel = 2, .nx = 2, .nz = 1, .reach = 3, .crown = 2, .columns = &columns };
    var kinds = [_]placement.Kind{ .broadleaf, .rock };
    const turn = std.math.sqrt1_2; // a quarter turn about y: the form's x along the world's z
    var instances = [_]placement.Instance{
        .{ .position = .{ 0, 10, 0 }, .scale = 1, .rotation = .{ 0, turn, 0, turn } },
        .{ .position = .{ 8, 10, 8 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 } },
    };
    const placed: placement.Placed = .{ .kinds = &kinds, .instances = &instances, .tree_candidates = 0, .tree_threshold = 0 };
    const h = try gpa.alloc(f32, 17 * 17);
    defer gpa.free(h);
    @memset(h, 10);
    const ground: Ground = .{ .n = 17, .spacing = 2, .origin = -16, .h = h };
    // 8 map texels of 4 m from -16: the shape's 16 texels of 2 m put texel 8 at the origin.
    const maps = try build(gpa, placed, ground, forms, 8, 4, -16);
    defer maps.deinit(gpa);
    for (0..16) |k| for (0..16) |i| {
        const t = maps.shape[(k * 16 + i) * 4 ..][0..4];
        // Texel 8 wholly under the form; 7 and 9 along z half under it, their sub-points 1.5 m and 2.5 m out.
        const want: u8 = if (i != 8 or k < 7 or k > 9) 0 else if (k == 8) byte(0.75 * 255) else byte(0.375 * 255);
        try std.testing.expectEqual(want, t[1]);
        if (want == 0) continue;
        try std.testing.expectEqual(@as(u8, 6 * 4), t[0]);
        // The trunk is in texel 8 along both, and a texel is a crown radius.
        try std.testing.expectEqual(byte(127.5), t[2]);
        try std.testing.expectEqual(byte(127.5 + 127.5 * (@as(f32, @floatFromInt(k)) - 8)), t[3]);
    };
    // The rock has no form and stamps nothing. Every look texel has the crown's colour, the rest filled with it.
    for (0..64) |i| try std.testing.expectEqualSlices(u8, &.{ linearToSrgb(0.2), linearToSrgb(0.2), linearToSrgb(0.2), byte(tintHash(0, 0) * 255) }, maps.look[i * 4 ..][0..4]);
}
