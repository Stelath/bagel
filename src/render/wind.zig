//! The wind in the trees, bushes and grass: what the wind variants of the shaders read (`shared.Wind`), from the
//! environment's weather and clock. The displacement itself is shaders/shared.slang's `windAt` and `windOffset`.
const std = @import("std");
const math = @import("../math/math.zig");
const shared = @import("shared.zig");
const Environment = @import("environment.zig").Environment;

/// How much a material moves in the wind, 1 for the sample's trees: its bend with the whole, its branches' bob, its
/// leaves' flutter. All 0, the default, for one that does not move.
pub const Response = struct {
    bend: f32 = 0,
    branch: f32 = 0,
    flutter: f32 = 0,
    /// For what is no tree, in place of `bend`, which is a tree's of 10 m: the share of its own height that its top goes over in
    /// 10 m/s. Grass gives about a half, a stiff herb a tenth.
    limp: f32 = 0,

    pub const still: Response = .{};
    /// Trunks and branches: they bend and bob but do not flutter.
    pub const wood: Response = .{ .bend = 1, .branch = 1 };
    pub const foliage: Response = .{ .bend = 1, .branch = 1, .flutter = 1 };

    /// `r` for a plant `tall` metres high, its `limp` turned into the `bend` that takes its top so far.
    pub fn of(r: Response, tall: f32) Response {
        var own = r;
        own.limp = 0;
        if (r.limp > 0 and tall > 0) own.bend += r.limp / (bend_at_10 / 100.0 * tall);
        return own;
    }

    pub fn moves(r: Response) bool {
        return r.bend != 0 or r.branch != 0 or r.flutter != 0;
    }

    pub fn vector(r: Response) [4]f32 {
        return .{ r.bend, r.branch, r.flutter, 0 };
    }
};

/// shaders/shared.slang's BEND: metres that a top 10 m up goes over at strength 1 and a response of 1, less by the square below.
const bend_at_10 = 0.4;
/// Metres per second the bend's strength is 1 at.
const unit_speed = 10;
/// Seconds of the clock's round: every beat in the shader is a whole number of cycles of it.
const round = 64;
/// shaders/shared.slang's GUST_CELL times GUST_PERIOD: the gust field's tile, which its scroll wraps by.
const gust_tile = 40 * 64;

/// The wind of `e` for a view from `eye` whose focal length spans `proj_px` pixels, by which what would move too little to be
/// seen keeps still; all zero, no wind, when it is still.
pub fn of(e: Environment, eye: math.Vec3, proj_px: f32) shared.Wind {
    const w = e.weather;
    if (!(w.wind_speed > 0)) return .{};
    const scroll = e.cloudOffset(gust_tile);
    return .{
        .field = .{ @cos(w.wind_direction), w.wind_speed / unit_speed, @sin(w.wind_direction), 0 },
        .drift = .{ scroll[0], scroll[1], @floatCast(@mod(e.seconds, round) / round), 0 },
        .eye = .{ eye[0], eye[1], eye[2], proj_px },
    };
}

/// Whether `w` moves anything, and so whether the wind variants draw.
pub fn on(w: shared.Wind) bool {
    return w.field[1] > 0;
}

/// `was`, a wind that something was drawn in, with where shaders/windstand.slang left what it does if that was this frame's wind
/// `now` or `last` frame's: of any other nothing lies there any more.
pub fn told(was: shared.Wind, now: shared.Wind, last: shared.Wind) shared.Wind {
    var w = was;
    for ([_]shared.Wind{ now, last }) |x| {
        w.field[3] = x.field[3];
        w.drift[3] = x.drift[3];
        if (std.meta.eql(w, x)) return w;
    }
    w.field[3] = 0;
    return w;
}

test told {
    var now: shared.Wind = .{ .field = .{ 1, 1, 0, 7 }, .drift = .{ 0, 0, 0.5, 0 } };
    const last: shared.Wind = .{ .field = .{ 1, 1, 0, 7 }, .drift = .{ 0, 0, 0.4, 1 } };
    var older = now;
    older.drift[2] = 0.3;
    try std.testing.expectEqual(now, told(now, now, last));
    // As it was kept while it was this frame's.
    var kept = last;
    kept.drift[3] = 0;
    try std.testing.expectEqual(last, told(kept, now, last));
    try std.testing.expectEqual(0, told(older, now, last).field[3]);
    now.field[3] = 0; // nothing answers the wind
    try std.testing.expectEqual(0, told(now, now, last).field[3]);
}

/// Metres, about, that what the wind moves goes from `was` to `now`: a tall top or a bough's end, one a second at strength 1.
pub fn way(was: shared.Wind, now: shared.Wind) f32 {
    return @max(was.field[1], now.field[1]) * @mod(now.drift[2] - was.drift[2], 1) * round + @abs(now.field[1] - was.field[1]);
}

/// `shared.BakedMesh.wind` of a mesh whose materials respond as `responses`: the bend's middle and half its range,
/// the most branch and flutter.
pub fn meshWind(responses: []const Response) [4]f32 {
    if (responses.len == 0) return @splat(0);
    var lo: f32 = std.math.inf(f32);
    var hi: f32 = 0;
    var branch: f32 = 0;
    var flutter: f32 = 0;
    for (responses) |r| {
        lo = @min(lo, r.bend);
        hi = @max(hi, r.bend);
        branch = @max(branch, r.branch);
        flutter = @max(flutter, r.flutter);
    }
    return .{ (lo + hi) / 2, (hi - lo) / 2, branch, flutter };
}

/// The most that the wind can move the branches of cluster `c`, at scale 1, as a share of shaders/shared.slang's BRANCH_MOST: on an
/// upright mesh in 255ths, and in the high byte what each radian that it leans adds, in 32nds, both rounded up. That one gives every point the longest limb there is at the edge of a wide crown, some
/// metres in a gale; here each goes by the length its own limbs have and by how far out they stand. `vertices` are
/// `attachments`'; a part's cluster stands at `place`.
/// shortcut: every index of every placed cluster is read, once a parts' cluster would do if loading shows it.
pub fn branchShare(m: baked.Mesh, vertices: []const shared.FoliageVertex, c: baked.Cluster, place: ?baked.Place) u16 {
    // As in BRANCH_MOST: the spins together, a limb's sway in place of a bough's, a twig's beat times its share. A bough's reach
    // more, where it stands square to the wind and slanting; there the sway's room to spare covers it, here nothing may.
    const spins = 1.53;
    const bough_spins = 1.59;
    const limb_sway = 0.8;
    const twig_share = 0.3;
    const wanders = 1.3;
    const gives: [4]f32 = .{ 0.07, 0.3, 0.8, 1 }; // LIMB_GIVES
    const all = spins * (1 + limb_sway) + wanders * twig_share;
    var most: f32 = 0;
    var leaning: f32 = 0;
    var last: ?baked.Joints = null;
    for (m.indices[c.index_offset..][0 .. 3 * c.triangleCount()]) |i| {
        const j = vertices[i].joints;
        const known = j.bough > baked.Joints.none;
        if (known) if (last) |l| if (l.bough == j.bough and l.twig == j.twig) continue;
        last = j;
        const guessed = j.bough == baked.Joints.unknown;
        var goes: f32 = if (known) bough_spins * gives[j.bough & 3] else 0;
        if (j.twig > baked.Joints.none) goes += wanders * @min(twig_share * @as(f32, if (guessed) 0.4 else 1), 1.5 * gives[j.twig & 3]);
        // The crown's sway takes a bough by its foot, and what is on none by where it is itself.
        var foot: math.Vec3 = if (known) baked.Joints.footOf(j.bough) else vertices[i].position;
        if (place) |p| foot = @as(math.Vec3, p.position) + math.rotate(p.rotation, foot) * @as(math.Vec3, @splat(p.scale));
        const reach = std.math.hypot(foot[0], foot[2]);
        const arm = std.math.hypot(reach, @max(0.35 * reach, -foot[1]));
        // 1.15 for the turn's second order, which adds to what is moved at right angles: enough up to a turn of 1.1.
        const sway = 1.15 * spins * @as(f32, if (guessed) 1 else limb_sway);
        most = @max(most, goes + sway * @min(arm / 3.5, 1) * @min(reach / 4, 1));
        // Leaning, a foot stands farther out by its height times the lean; the two shares above grow by at most 0.54 a metre.
        leaning = @max(leaning, sway * 0.54 * @abs(foot[1]));
    }
    return @as(u16, @intFromFloat(@ceil(@min(most / all, 1) * 255))) | @as(u16, @intFromFloat(@ceil(@min(leaning / all * 32, 255)))) << 8;
}

test "a cluster's branches go by the length of its limbs and by how far out they stand" {
    var verts: [3]shared.FoliageVertex = undefined;
    var c = std.mem.zeroes(baked.Cluster);
    c.triangle_count_material = baked.Cluster.pack(1, 0);
    var m = std.mem.zeroes(baked.Mesh);
    m.clusters = &.{c};
    m.indices = &.{ 0, 1, 2 };
    const of_bough = struct {
        fn share(mesh: baked.Mesh, v: *[3]shared.FoliageVertex, foot: [3]f32, long: f32, place: ?baked.Place) u16 {
            v.* = @splat(.{ .position = @splat(0), .u = 0, .normal = .{ 0, 1, 0 }, .v = 0, .joints = .{ .twig = baked.Joints.none, .bough = baked.Joints.limb(foot, long) } });
            return branchShare(mesh, v, mesh.clusters[0], place) & 0xff;
        }
    }.share;
    // On the trunk itself nothing but the bough's own length counts, 0.8 of 1.59 out of 3.144.
    const inner = of_bough(m, &verts, .{ 0, 2, 0 }, 1.6, null);
    try std.testing.expectApproxEqAbs(@as(f32, 0.8 * 1.59 / 3.144), @as(f32, @floatFromInt(inner)) / 255, 5e-3);
    try std.testing.expect(of_bough(m, &verts, .{ 0, 2, 0 }, 1, null) < inner);
    const outer = of_bough(m, &verts, .{ 5, 2, 0 }, 1.6, null);
    try std.testing.expect(outer > inner);
    try std.testing.expect(of_bough(m, &verts, .{ 5, 2, 0 }, 6, null) > outer);
    // A part counts from where it is put.
    try std.testing.expectEqual(outer, of_bough(m, &verts, .{ 0, 0, 0 }, 1.6, .{ .position = .{ 5, 2, 0 }, .scale = 1, .rotation = .{ 0, 0, 0, 1 }, .part = 0 }));
    // A foot 2 m up goes out by 2 m a radian: 1.15 of 1.53 of 0.8, times 0.54 a metre, out of 3.144.
    _ = of_bough(m, &verts, .{ 0, 2, 0 }, 1.6, null);
    try std.testing.expectApproxEqAbs(@as(f32, 1.4076 * 0.54 * 2 / 3.144), @as(f32, @floatFromInt(branchShare(m, &verts, m.clusters[0], null) >> 8)) / 32, 1.0 / 32.0);
}

test "still air is no wind, and phases stay exact far into a run" {
    try std.testing.expect(!on(of(.{}, @splat(0), 935)));
    var e: Environment = .{ .weather = .{ .wind_speed = 10 } };
    e.seconds = 1e9 + 1;
    const w = of(e, @splat(0), 935);
    try std.testing.expect(on(w));
    // A billion seconds is a whole number of rounds, so one second on is one second in.
    try std.testing.expectEqual(@as(f32, 1.0 / 64.0), w.drift[2]);
    try std.testing.expectEqual(@as(f32, 1), w.field[1]);
    // Of a tuft 0.4 m tall whose top goes over by half of that, and of a tree, which keeps its own.
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), (Response{ .limp = 0.5 }).of(0.4).bend * bend_at_10 * 0.04 * 0.04, 1e-6);
    try std.testing.expectEqual(Response.wood, Response.wood.of(12));
    // Across the round's end too.
    e.seconds += 63.5;
    try std.testing.expectEqual(@as(f32, 63.5), way(w, of(e, @splat(0), 935)));
    try std.testing.expectEqual(@as(f32, 1), way(w, .{ .drift = w.drift }));
    try std.testing.expectEqualSlices(f32, &.{ 0.5, 0.5, 1, 0 }, &meshWind(&.{ .wood, .{ .branch = 1 } }));
}

const baked = @import("baked");

fn root(parents: []u32, start: u32) u32 {
    var i = start;
    while (i != parents[i]) {
        parents[i] = parents[parents[i]];
        i = parents[i];
    }
    return i;
}

const JointGrid = std.AutoHashMapUnmanaged([4]i32, u32);

fn bin(p: [3]f32, part: i32) [4]i32 {
    var cell: [4]i32 = .{ 0, 0, 0, part };
    for (p, cell[0..3]) |x, *i| i.* = @intFromFloat(@floor(std.math.clamp(x * 2, -1e6, 1e6)));
    return cell;
}

/// The vertices of `m`, the parts' last and each part's in its own space, with what they turn about: as the mesh says, or by a
/// guess, once a prototype. A connected piece then turns about its inboard end, and a leaf goes with the wood it touches. A
/// reduced cluster can join unrelated leaves, so only the original triangles link them.
pub fn attachments(a: std.mem.Allocator, m: baked.Mesh, responses: []const Response) ![]shared.FoliageVertex {
    const vertices = try a.alloc(shared.FoliageVertex, m.vertices.len);
    errdefer a.free(vertices);
    for (vertices, m.vertices, 0..) |*out, v, i| out.* = .{ .position = v.position, .normal = v.normal, .u = v.u, .v = v.v, .joints = if (m.joints.len > 0) m.joints[i] else .{} };
    if (m.joints.len > 0) return vertices;
    for (responses) |r| {
        if (r.branch != 0 or r.flutter != 0) break;
    } else return vertices;
    const parents = try a.alloc(u32, vertices.len);
    defer a.free(parents);
    for (parents, 0..) |*p, i| p.* = @intCast(i);
    for (m.clusters) |c| {
        if (c.self_error != 0) continue;
        const indices = m.indices[c.index_offset..][0 .. 3 * c.triangleCount()];
        var t: usize = 0;
        while (t < indices.len) : (t += 3) {
            const first = root(parents, indices[t]);
            for (indices[t + 1 ..][0..2]) |index| parents[root(parents, index)] = first;
        }
    }
    // Positions with the least radial reach tend to lie on the petiole. Of each piece, by its root: that place, its cost, and
    // how far from it the piece reaches.
    const Piece = struct { foot: [3]f32 = @splat(0), cost: f32 = 0, long: f32 = 0 };
    const pieces = try a.alloc(Piece, vertices.len);
    defer a.free(pieces);
    @memset(pieces, .{});
    for (vertices, 0..) |v, i| {
        const piece = &pieces[root(parents, @intCast(i))];
        const p = v.position;
        for (p) |axis| if (!std.math.isFinite(axis)) return error.InvalidBakedMesh;
        const cost = p[0] * p[0] + p[2] * p[2] + 0.1 * p[1] * p[1] + 1;
        if (piece.cost == 0 or cost < piece.cost) piece.* = .{ .foot = p, .cost = cost };
    }
    for (vertices, 0..) |v, i| {
        const piece = &pieces[root(parents, @intCast(i))];
        piece.long = @max(piece.long, math.length(@as(math.Vec3, v.position) - @as(math.Vec3, piece.foot)));
    }
    // Parts lie over each other in here: what is of two never touches.
    const part = try a.alloc(i32, vertices.len);
    defer a.free(part);
    @memset(part, 0);
    var end = vertices.len;
    for (1..m.parts.len + 1) |back| {
        const first = end - m.parts[m.parts.len - back].vertex_count;
        @memset(part[first..end], @intCast(back));
        end = first;
    }
    // Each disconnected spray inherits the rotation of the wood it touches.
    var wood: JointGrid = .empty;
    defer wood.deinit(a);
    for (m.clusters) |c| {
        if (c.self_error != 0 or responses[c.material()].flutter != 0) continue;
        for (m.indices[c.index_offset..][0 .. 3 * c.triangleCount()]) |i| {
            const entry = try wood.getOrPut(a, bin(vertices[i].position, part[i]));
            if (!entry.found_existing) entry.value_ptr.* = i;
        }
    }
    for (vertices, 0..) |*v, i| {
        if (parents[i] != i) continue;
        const point = pieces[i].foot;
        const cell = bin(point, part[i]);
        var best: f32 = 0.65 * 0.65;
        var bearer = pieces[i];
        if (wood.count() != 0) {
            for ([_]i32{ 0, -1, 1 }) |y| for ([_]i32{ 0, -1, 1 }) |x| for ([_]i32{ 0, -1, 1 }) |z| {
                const j = wood.get(.{ cell[0] + x, cell[1] + y, cell[2] + z, cell[3] }) orelse continue;
                const delta = @as(math.Vec3, vertices[j].position) - @as(math.Vec3, point);
                const distance = math.dot(delta, delta);
                if (distance >= best) continue;
                best = distance;
                bearer = pieces[root(parents, j)];
            };
        }
        v.joints = .{ .leaf = baked.Joints.leafAt(point), .twig = baked.Joints.limb(bearer.foot, bearer.long) };
    }
    for (vertices, 0..) |*v, i| v.joints = vertices[root(parents, @intCast(i))].joints;
    return vertices;
}

test "a leaf rotates around one petiole, separate leaves do not share pivots" {
    const verts = [_]baked.Vertex{
        .{ .position = .{ 2, 2, 0 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 1, 2, 0 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 2, 2, 1 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 3, 4, 0 }, .normal = .{ 0, 1, 0 } },
    };
    var c = std.mem.zeroes(baked.Cluster);
    c.triangle_count_material = baked.Cluster.pack(1, 0);
    var m = std.mem.zeroes(baked.Mesh);
    m.vertices = &verts;
    m.clusters = &.{c};
    m.indices = &.{ 0, 1, 2 };
    const v = try attachments(std.testing.allocator, m, &.{.foliage});
    defer std.testing.allocator.free(v);
    try std.testing.expectEqual(v[0].joints, v[2].joints);
    try std.testing.expectEqual(baked.Joints.leafAt(verts[1].position), v[2].joints.leaf);
    try std.testing.expectEqual(baked.Joints.leafAt(verts[3].position), v[3].joints.leaf);
    // What the mesh says itself goes before any guess.
    const said: [4]baked.Joints = @splat(.{ .bough = baked.Joints.none });
    m.joints = &said;
    const w = try attachments(std.testing.allocator, m, &.{.foliage});
    defer std.testing.allocator.free(w);
    try std.testing.expectEqual(said[0], w[0].joints);
}

test "a leaf inherits its supporting twig's inboard joint" {
    var verts = [_]baked.Vertex{
        .{ .position = .{ 1, 2, 0 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 2, 2, 0 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 2, 2, 1 }, .normal = .{ 0, 1, 0 } },
        .{ .position = .{ 2.1, 2, 0 }, .normal = .{ 0, 1, 0 } },
    };
    var c = std.mem.zeroes(baked.Cluster);
    c.triangle_count_material = baked.Cluster.pack(1, 0);
    var mesh = std.mem.zeroes(baked.Mesh);
    mesh.vertices = &verts;
    mesh.clusters = &.{c};
    mesh.indices = &.{ 0, 1, 2 };
    const v = try attachments(std.testing.allocator, mesh, &.{.wood});
    defer std.testing.allocator.free(v);
    try std.testing.expectEqual(baked.Joints.limb(verts[0].position, @sqrt(2.0)), v[3].joints.twig);
    verts[1].position[0] = std.math.nan(f32);
    try std.testing.expectError(error.InvalidBakedMesh, attachments(std.testing.allocator, mesh, &.{.wood}));
}
