//! Google's GNM v4 (Apache 2.0): a body, a head and eyes as meshes, shaped by numbers. It is read from its own .npz
//! files, which are not in this repository.

const std = @import("std");
const vec = @import("material").space;
const Face = @import("face.zig").Face;
const V = vec.V;
const smooth = vec.smooth;

/// A .npz: a ZIP of numpy arrays.
pub const Npz = struct {
    gpa: std.mem.Allocator,
    bytes: []const u8,

    pub fn read(gpa: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, name: []const u8) !Npz {
        return .{ .gpa = gpa, .bytes = try dir.readFileAlloc(io, name, gpa, .limited(1 << 30)) };
    }

    fn int(z: Npz, comptime T: type, at: usize) !T {
        if (at + @sizeOf(T) > z.bytes.len) return error.BadZip;
        return std.mem.readInt(T, z.bytes[at..][0..@sizeOf(T)], .little);
    }

    /// The array `name` as it lies in the file, less numpy's header.
    pub fn array(z: Npz, comptime T: type, name: []const u8) ![]align(16) T {
        if (z.bytes.len < 22) return error.BadZip;
        const end = std.mem.lastIndexOf(u8, z.bytes, "PK\x05\x06") orelse return error.BadZip;
        var at: usize = try z.int(u32, end + 16);
        for (0..try z.int(u16, end + 10)) |_| {
            if (try z.int(u32, at) != 0x02014b50) return error.BadZip;
            const method = try z.int(u16, at + 10);
            const packed_size: usize = try z.int(u32, at + 20);
            const size: usize = try z.int(u32, at + 24);
            const long = try z.int(u16, at + 28);
            const local: usize = try z.int(u32, at + 42);
            const file = z.bytes[@min(at + 46, z.bytes.len)..@min(at + 46 + long, z.bytes.len)];
            at += 46 + @as(usize, long) + try z.int(u16, at + 30) + try z.int(u16, at + 32);
            if (!std.mem.endsWith(u8, file, ".npy") or !std.mem.eql(u8, file[0 .. file.len - 4], name)) continue;
            const from = local + 30 + try z.int(u16, local + 26) + try z.int(u16, local + 28);
            if (from + packed_size > z.bytes.len) return error.BadZip;
            var in: std.Io.Reader = .fixed(z.bytes[from..][0..packed_size]);
            const window = try z.gpa.alloc(u8, std.compress.flate.max_window_len);
            defer z.gpa.free(window);
            var unpack: std.compress.flate.Decompress = undefined;
            const r = switch (method) {
                0 => &in,
                8 => blk: {
                    unpack = .init(&in, .raw, window);
                    break :blk &unpack.reader;
                },
                else => return error.BadZip,
            };
            var head: [10]u8 = undefined;
            try r.readSliceAll(&head);
            if (!std.mem.startsWith(u8, &head, "\x93NUMPY\x01")) return error.BadNumpy;
            const skip = std.mem.readInt(u16, head[8..10], .little);
            const about = try z.gpa.alloc(u8, skip);
            defer z.gpa.free(about);
            try r.readSliceAll(about);
            const kind = if (@typeInfo(T) == .float) "<f" else if (T == i32) "<i" else "<U";
            if (std.mem.indexOf(u8, about, kind) == null or std.mem.indexOf(u8, about, "'fortran_order': False") == null) return error.BadNumpy;
            if (size < 10 + skip or (size - 10 - skip) % @sizeOf(T) != 0) return error.BadNumpy;
            const out = try z.gpa.alignedAlloc(T, .@"16", (size - 10 - skip) / @sizeOf(T));
            try r.readSliceAll(std.mem.sliceAsBytes(out));
            return out;
        }
        return error.NoSuchArray;
    }

    /// Which row of `count` names in the array `name` is `wanted`.
    pub fn row(z: Npz, name: []const u8, count: usize, wanted: []const u8) !usize {
        const all = try z.array(u32, name);
        const wide = all.len / count;
        for (0..count) |i| {
            const s = all[i * wide ..][0..wide];
            const same = for (s, 0..) |c, k| {
                if (c != if (k < wanted.len) wanted[k] else 0) break false;
            } else wanted.len <= wide;
            if (same) return i;
        }
        return error.NoSuchName;
    }
};

pub const body_vertices = 37105;
pub const head_vertices = 17821;
pub const head_numbers = 253;
/// With how it holds its face, in all the ways the model has it move.
pub const face_numbers = head_numbers + 383;

/// What a head is drawn from: how much of each sex and of each ancestry the model's sampler knows, and its own luck.
pub const Blend = struct { female: f32, middle_eastern: f32 = 0, asian: f32 = 0, white: f32 = 0, black: f32 = 0 };

/// The numbers of a head, by the network that came with the model.
pub fn sample(z: Npz, luck: [64]f32, blend: Blend) ![head_numbers]f32 {
    const all = blend.middle_eastern + blend.asian + blend.white + blend.black;
    if (!(all > 0)) return error.NoAncestry;
    var x: [512]f32 = undefined;
    x[0..64].* = luck;
    x[64..70].* = .{ blend.female, 1 - blend.female, blend.middle_eastern / all, blend.asian / all, blend.white / all, blend.black / all };
    var wide: usize = 70;
    for (0..5) |l| {
        var name: [16]u8 = undefined;
        const k = try z.array(f32, try std.fmt.bufPrint(&name, "kernel_{d}", .{l}));
        const b = try z.array(f32, try std.fmt.bufPrint(&name, "bias_{d}", .{l}));
        if (b.len > x.len or k.len != wide * b.len) return error.BadSampler;
        var y: [512]f32 = undefined;
        for (y[0..b.len], b, 0..) |*o, off, j| {
            o.* = off;
            for (x[0..wide], 0..) |v, i| o.* += v * k[i * b.len + j];
            if (l < 4) o.* = @max(o.*, 0);
        }
        wide = b.len;
        x = y;
    }
    return x[0..head_numbers].*;
}

/// How many of the numbers are the head's own; the rest are the teeth's.
const head_only = 170;

/// Adds what the network leaves out of how people differ. All people have a spread of 1 in each number; of those by which a face is
/// told, the first, the network gives little over half, so that all its people look like brothers.
pub fn vary(numbers: *[head_numbers]f32, luck: std.Random, character: f32) void {
    for (numbers[0..80], 0..) |*n, k| {
        const has: f32 = if (k < 30) 0.55 else 0.82;
        n.* += character * @sqrt(1 - has * has) * std.math.clamp(luck.floatNorm(f32), -2.5, 2.5);
    }
}

/// Makes left and right differ `by` times as much, or as much less as keeps them within `most` of even, on average; `mirror` says
/// which point is each one's other.
fn uneven(gpa: std.mem.Allocator, points: []V, mirror: []const i32, by: f32, most: f32) !void {
    const off = try gpa.alloc(V, points.len);
    defer gpa.free(off);
    var sum: f32 = 0;
    for (off, points, mirror) |*o, p, m| {
        o.* = (p - points[@intCast(m)] * V{ -1, 1, 1 }) * vec.splat(0.5);
        sum += vec.dot(o.*, o.*);
    }
    const now = @sqrt(sum / @as(f32, @floatFromInt(points.len)));
    const more = @min(by, @max(1, most / @max(now, 1e-9))) - 1;
    for (points, off) |*p, o| p.* += o * vec.splat(more);
}

test "an even face stays even, and an uneven one grows more so about the same middle" {
    var points = [_]V{ .{ 1, 2, 0 }, .{ -1, 2, 0 }, .{ 3, 1, 1 }, .{ -3, 2, 1 } };
    try uneven(std.testing.allocator, &points, &.{ 1, 0, 3, 2 }, 2, 9);
    try std.testing.expectEqual([_]V{ .{ 1, 2, 0 }, .{ -1, 2, 0 }, .{ 3, 0.5, 1 }, .{ -3, 2.5, 1 } }, points);
    // One that is uneven enough stays.
    try uneven(std.testing.allocator, &points, &.{ 1, 0, 3, 2 }, 2, 0.1);
    try std.testing.expectEqual(V{ 3, 0.5, 1 }, points[2]);
}

/// Parts of the face the model names, each with a weight at every vertex.
pub const regions = [_][]const u8{
    "upper_lip",             "lower_lip",              "nose_region",              "forehead_region",
    "left_orbital_region",   "right_orbital_region",   "left_infraorbital_region", "right_infraorbital_region",
    "left_zygomatic_region", "right_zygomatic_region", "left_cheek_region",        "right_cheek_region",
    "chin_region",           "ears",                   "left_brow_region",         "right_brow_region",
    "mouth_sock",            "eye_sockets",            "upper_lip_region",         "lower_lip_region",
    "teeth",                 "gums",                   "tongue",
};
pub const Region = [regions.len]f32;

/// A person's skin and what lies in it, as the model has it, standing with arms a little out.
pub const Body = struct {
    points: []V,
    /// Those of the skin, `uvs` from the image's top left, where the head has a half of its width and height.
    quads: [][4]u32,
    uvs: [][4][2]f32,
    regions: []Region,
    eyes: [2]Eye,
    joints: []V = &.{},
    /// Which of the head's own vertices each point is, and how much it goes with that instead of the body's neck.
    from_head: []From = &.{},
    /// How far the lids of each eye were opened, for the head's own vertices.
    opened: [2][]V = @splat(&.{}),
    /// Teeth, gums and tongue, whose image is their own.
    mouth: struct { quads: []const [4]u32 = &.{}, uvs: []const [4][2]f32 = &.{} } = .{},

    pub const From = struct { vertex: u32 = 0, share: f32 = 0 };
};

/// How a body is built. Of `flesh` the first is his weight and the second his frame, a man's below 0 and a woman's above; people
/// lie within 2 of 0 in each.
pub const Frame = struct {
    tall: f32,
    flesh: [100]f32,
    /// How much wider his shoulders are for his height than most people's.
    shoulders: f32 = 0,

    /// By a seed, with what is wanted instead of its luck. Heights are those of the United States' army (ANSUR II, 2012).
    pub fn draw(luck: std.Random, sex: f32, age: f32, character: f32, tall: ?f32, heavy: ?f32) Frame {
        var f: Frame = .{ .tall = undefined, .flesh = undefined, .shoulders = 0.06 * (sex - 0.5) };
        for (&f.flesh) |*x| x.* = 0.7 * character * std.math.clamp(luck.floatNorm(f32), -2, 2);
        const height = 1.629 + 0.127 * sex + 0.05 * character * std.math.clamp(luck.floatNorm(f32), -2, 2);
        f.tall = tall orelse height;
        f.flesh[0] = heavy orelse f.flesh[0] + 0.015 * std.math.clamp(age - 35, -15, 30);
        f.flesh[1] = 0.4 * f.flesh[1] + 1.1 * (1 - 2 * sex);
        return f;
    }
};
/// The model's numbers for bones, each the share by which one is longer than most people's; those of the upper arms' starts.
const bones = 61;
const broad = [2]usize{ 6, 30 };

/// By what share his bones must grow, each point then moving by that times its `longer`, for him to be as `tall` as this.
fn growth(points: []const V, longer: []const V, tall: f32) f32 {
    var low: usize = 0;
    var high: usize = 0;
    for (points, 0..) |p, i| {
        if (p[1] < points[low][1]) low = i;
        if (p[1] > points[high][1]) high = i;
    }
    return (tall - (points[high][1] - points[low][1])) / (longer[high][1] - longer[low][1]);
}

test "bones grow until he is as tall as wanted" {
    const points = [_]V{ .{ 0, -0.1, 0 }, .{ 0, 0.8, 0 }, .{ 0, 1.6, 0 } };
    const longer = [_]V{ .{ 0, -0.8, 0 }, .{ 0, 0.1, 0 }, .{ 0, 0.7, 0 } };
    const by = growth(&points, &longer, 1.85);
    try std.testing.expectApproxEqAbs(@as(f32, 1.85), points[2][1] - points[0][1] + by * (longer[2][1] - longer[0][1]), 1e-6);
}

/// Sets right what the model has wrong against 2,544 men measured with callipers (Zhuang and Bradtmiller 2005): the noses of all
/// its people came out two standard deviations flat and nearly as much too broad, and the eyes a little near each other, here moved
/// `apart` metres further; the forehead beside the brows three broad, and the mouth one narrow. Ears it lets stand off come nearer.
/// Below the cheekbones the face narrows by the share `lean`: it is where weight shows, and those measured had more of it than most.
/// Points far from all of these stay.
pub fn correct(b: *Body, apart: f32, lean: f32) void {
    const eyes = (b.eyes[0].middle + b.eyes[1].middle) * vec.splat(0.5);
    const out = @abs(b.eyes[0].middle[0] - eyes[0]);
    for (b.points) |*p| {
        const q = p.* - eyes;
        const wide = @abs(q[0]);
        const by_eye = smooth(0.042, 0.019, vec.length(V{ wide - out, q[1], q[2] })) * smooth(0, 0.014, wide);
        const wing = smooth(0.034, 0.020, wide) * smooth(-0.012, -0.028, q[1]) * smooth(-0.064, -0.052, q[1]) * smooth(0.004, 0.014, q[2]);
        const bridge = @exp(-(wide / 0.011) * (wide / 0.011)) * smooth(0.012, -0.004, q[1]) * smooth(-0.052, -0.042, q[1]) * smooth(0.012, 0.024, q[2]);
        const temple = smooth(0.004, 0.022, q[1]) * smooth(0.090, 0.060, q[1]) * smooth(-0.085, -0.045, q[2]) * smooth(0.030, 0.050, wide);
        const mouth = smooth(0.040, 0.027, wide) * smooth(-0.048, -0.058, q[1]) * smooth(-0.090, -0.078, q[1]) * smooth(-0.015, 0, q[2]);
        const stands_off = @max(wide - 0.074, 0) * smooth(0.012, -0.004, q[1]) * smooth(-0.058, -0.070, q[2]) * smooth(-0.105, -0.080, q[1]);
        const jaw = smooth(-0.025, -0.065, q[1]) * smooth(-0.185, -0.135, q[1]) * smooth(0.022, 0.045, wide) * smooth(-0.13, -0.10, q[2]);
        p.*[0] += std.math.sign(q[0]) * (0.5 * apart * by_eye - 0.3 * stands_off) - q[0] * (0.10 * wing + 0.08 * temple - 0.05 * mouth + lean * jaw);
        p.*[2] += 0.003 * bridge;
    }
    for (&b.eyes) |*e| e.middle[0] += std.math.copysign(0.5 * apart, e.middle[0] - eyes[0]);
}

/// Makes the neck narrower by the share `by`, and what of the shoulders slopes up to it; the jaw and all above it stay. The model's
/// women have necks nearly as wide as their faces, whose real ones are two thirds of that.
pub fn slender(b: *Body, by: f32) void {
    const eyes = (b.eyes[0].middle + b.eyes[1].middle) * vec.splat(0.5);
    for (b.points) |*p| {
        const q = p.* - eyes;
        const jaw = -0.070 - 0.5 * (q[2] + 0.12);
        const share = by * smooth(jaw, jaw - 0.035, q[1]) * smooth(-0.27, -0.185, q[1]);
        p.*[0] -= share * q[0];
        p.*[2] -= 0.5 * share * (q[2] + 0.09) * smooth(0.12, 0.08, @abs(q[0]));
    }
}

test "a slender neck is narrower, and the jaw and the arms stay" {
    var points = [_]V{ .{ 0.06, -0.16, -0.09 }, .{ -0.06, -0.16, -0.09 }, .{ 0.05, -0.09, -0.05 }, .{ 0, -0.115, -0.005 }, .{ 0.2, -0.30, -0.1 } };
    const was = points;
    var b: Body = .{ .points = &points, .quads = &.{}, .uvs = &.{}, .regions = &.{}, .eyes = undefined };
    for (&b.eyes, [_]f32{ 0.03, -0.03 }) |*e, x| e.* = .{ .middle = .{ x, 0, 0 }, .outside = @splat(0.012), .iris = 0.006 };
    slender(&b, 0.2);
    try std.testing.expectApproxEqAbs(0.048, points[0][0], 1e-6);
    try std.testing.expect(points[1][0] == -points[0][0]);
    for (was[2..], points[2..]) |before, after| try std.testing.expectEqual(before, after);
}

test "a corrected face stays alike on both sides, its eyes move whole, and what is far off stays" {
    var points = [_]V{ .{ 0.03, 0.01, 0.01 }, .{ -0.03, 0.01, 0.01 }, .{ 0, -0.03, 0.045 }, .{ 0.018, -0.045, 0.02 }, .{ -0.018, -0.045, 0.02 }, .{ 0.07, -0.02, -0.1 }, .{ 0.094, -0.02, -0.1 }, .{ 0.05, -0.08, -0.06 } };
    const was = points;
    var b: Body = .{ .points = &points, .quads = &.{}, .uvs = &.{}, .regions = &.{}, .eyes = undefined };
    for (&b.eyes, [_]f32{ 0.03, -0.03 }) |*e, x| e.* = .{ .middle = .{ x, 0, 0 }, .outside = @splat(0.012), .iris = 0.006 };
    correct(&b, 0.002, 0.1);
    try std.testing.expectApproxEqAbs(0.031, points[0][0], 1e-6);
    try std.testing.expectApproxEqAbs(0.031, b.eyes[0].middle[0], 1e-6);
    try std.testing.expect(points[1][0] == -points[0][0] and points[4][0] == -points[3][0]);
    try std.testing.expect(points[2][2] > was[2][2] + 0.0029 and points[2][0] == 0 and points[3][0] < was[3][0]);
    try std.testing.expectEqual(was[5], points[5]);
    // An ear comes nearer, and keeps where it grows on.
    try std.testing.expectApproxEqAbs(0.088, points[6][0], 1e-6);
    try std.testing.expectApproxEqAbs(0.045, points[7][0], 1e-6);
}

/// About its middle, looking along z: how far its outside is from there at angles of 0 to 90 degrees from that way.
pub const Eye = struct { middle: V, outside: [91]f32, iris: f32 };

/// `numbers` are `head_numbers`, or those of `face` for a head that is known, which stays as its file has it. `open` is how far the
/// lids are, 0 as half asleep, or as they are known, and 1 as in surprise.
pub fn shape(gpa: std.mem.Allocator, body: Npz, head: Npz, numbers: []const f32, face: ?Face, frame: Frame, open: f32) !Body {
    const known = face != null;
    const points = try grown(gpa, body, "template_vertex_positions", "vertex_identity_basis", frame.flesh);
    const joints_of_body = try grown(gpa, body, "template_joint_positions", "joint_identity_basis", frame.flesh);
    {
        const by = growth(points[0], points[1], frame.tall);
        for ([_][3][]V{ points, joints_of_body }) |all| for (all[0], all[1], all[2]) |*p, longer, broader| {
            p.* += longer * vec.splat(by) + broader * vec.splat(frame.shoulders);
        };
    }
    const faces = try gpa.alloc(V, head_vertices);
    var opened: [2][]V = undefined;
    {
        const rest = try head.array(f32, "template_vertex_positions");
        const basis = try head.array(f32, "vertex_identity_basis");
        for (faces, 0..) |*p, i| p.* = rest[i * 3 ..][0..3].*;
        for (numbers[0..head_numbers], 0..) |n, k| {
            // Real faces' sides differ by 0.7 mm, and the model's by 0.3.
            if (k == head_only and !known) try uneven(gpa, faces, try head.array(i32, "mirror_indices"), 2.2, 0.0011);
            for (faces, 0..) |*p, i| p.* += splatted(n, basis[(k * head_vertices + i) * 3 ..][0..3].*);
        }
        const moves = try head.array(f32, "expression_basis");
        for (numbers[head_numbers..], 0..) |n, k| for (faces, 0..) |*p, i| {
            p.* += splatted(n, moves[(k * head_vertices + i) * 3 ..][0..3].*);
        };
        if (face) |f| for (faces, 0..) |*p, i| {
            p.* += f.shift(i);
        };
        // Of the ways the model has a face move, those that open and close each eye.
        for ([_][]const u8{ "left_eye_region_001", "right_eye_region_001" }, &opened) |name, *by| {
            by.* = try gpa.alloc(V, head_vertices);
            const k = try head.row("expression_names", moves.len / (head_vertices * 3), name);
            for (faces, by.*, 0..) |*p, *d, i| {
                d.* = splatted(open, moves[(k * head_vertices + i) * 3 ..][0..3].*);
                p.* += d.*;
            }
        }
    }
    const quads = std.mem.bytesAsSlice([4]u32, std.mem.sliceAsBytes(try body.array(i32, "quads")));
    const uvs = std.mem.bytesAsSlice([4][2]f32, std.mem.sliceAsBytes(try body.array(f32, "quad_uvs")));
    const head_quads = std.mem.bytesAsSlice([4]u32, std.mem.sliceAsBytes(try head.array(i32, "quads")));
    const head_uvs = std.mem.bytesAsSlice([4][2]f32, std.mem.sliceAsBytes(try head.array(f32, "quad_uvs")));
    const groups = try body.array(f32, "vertex_groups");
    const count = groups.len / body_vertices;
    const group = struct {
        fn of(z: Npz, all: []const f32, n: usize, name: []const u8) ![]const f32 {
            const r = try z.row("vertex_group_names", n, name);
            return all[r * body_vertices ..][0..body_vertices];
        }
    }.of;
    const skin = try group(body, groups, count, "skin");
    const of_head = try group(body, groups, count, "head");
    const head_groups = try head.array(f32, "vertex_groups");
    const head_skin = head_groups[try head.row("vertex_group_names", head_groups.len / head_vertices, "skin") * head_vertices ..][0..head_vertices];

    // The head's vertices are the body's in another order: each is where its place in the image says.
    var by_uv: std.AutoHashMapUnmanaged([2]i32, u32) = .empty;
    for (head_quads, head_uvs) |q, uv| for (q, uv) |i, t| if (head_skin[i] > 0.5) {
        try by_uv.put(gpa, .{ @intFromFloat(@round(t[0] * 20000)), @intFromFloat(@round(t[1] * 20000)) }, i);
    };
    const twin = try gpa.alloc(u32, body_vertices);
    @memset(twin, std.math.maxInt(u32));
    for (quads, uvs) |q, uv| if (@min(of_head[q[0]], of_head[q[1]], of_head[q[2]], of_head[q[3]]) > 0.5) for (q, uv) |i, t| if (skin[i] > 0.5 and twin[i] == std.math.maxInt(u32)) {
        const x: i32 = @intFromFloat(@round(t[0] * 40000));
        const y: i32 = @intFromFloat(@round((t[1] - 0.5) * 40000));
        search: for ([_]i32{ 0, -1, 1 }) |dy| for ([_]i32{ 0, -1, 1 }) |dx| if (by_uv.get(.{ x + dx, y + dy })) |j| {
            twin[i] = j;
            break :search;
        };
        if (twin[i] == std.math.maxInt(u32)) return error.HeadAndBodyDiffer;
    };
    // The head on the body: moved to where its skull is, and into the body's own neck lower down.
    const lift = move: {
        var sum: V = @splat(0);
        var n: f32 = 0;
        for (twin, points[0]) |j, p| if (j != std.math.maxInt(u32) and faces[j][1] > 0.22) {
            sum += p - faces[j];
            n += 1;
        };
        break :move sum / vec.splat(n);
    };
    // A known neck goes as far down as the head does.
    const neck: [2]f32 = if (known) .{ 0.067, 0.100 } else .{ 0.085, 0.165 };
    const from_head = try gpa.alloc(Body.From, body_vertices);
    @memset(from_head, .{});
    for (twin, points[0], from_head) |j, *p, *from| if (j != std.math.maxInt(u32)) {
        from.* = .{ .vertex = j, .share = vec.smooth(neck[0], neck[1], faces[j][1]) };
        p.* = vec.mix(p.*, faces[j] + lift, from.share);
    };

    var out: Body = .{ .joints = joints_of_body[0], .from_head = from_head, .opened = opened, .points = points[0], .quads = undefined, .uvs = undefined, .regions = try gpa.alloc(Region, body_vertices), .eyes = undefined };
    for (regions, 0..) |name, r| for (try group(body, groups, count, name), out.regions) |w, *to| {
        to[r] = w;
    };
    var skin_quads: std.ArrayList([4]u32) = .empty;
    var skin_uvs: std.ArrayList([4][2]f32) = .empty;
    for (quads, uvs) |q, uv| if (skin[q[0]] > 0.5) {
        try skin_quads.append(gpa, q);
        var from_top = uv;
        for (&from_top) |*t| t[1] = 1 - t[1];
        try skin_uvs.append(gpa, from_top);
    };
    out.quads = skin_quads.items;
    out.uvs = skin_uvs.items;

    // Teeth, gums and tongue follow each other in the head as in the body. Each has all of the image: here a quarter.
    var mouth_quads: std.ArrayList([4]u32) = .empty;
    var mouth_uvs: std.ArrayList([4][2]f32) = .empty;
    for ([_][]const u8{ "upper_teeth_and_gums", "lower_teeth_and_gums", "tongue" }, [_][2]f32{ .{ 0, 0 }, .{ 0.5, 0 }, .{ 0, 0.5 } }) |name, corner| {
        const here = try group(body, groups, count, name);
        const there = head_groups[try head.row("vertex_group_names", head_groups.len / head_vertices, name) * head_vertices ..][0..head_vertices];
        const first = std.mem.indexOfScalar(f32, here, 1) orelse return error.HeadAndBodyDiffer;
        const first_there = std.mem.indexOfScalar(f32, there, 1) orelse return error.HeadAndBodyDiffer;
        for (here[first..], first..) |w, i| if (w > 0.5) {
            const j = first_there + i - first;
            if (j >= head_vertices or there[j] < 0.5) return error.HeadAndBodyDiffer;
            out.points[i] = faces[j] + lift;
            from_head[i] = .{ .vertex = @intCast(j), .share = 1 };
        };
        for (quads, uvs) |q, uv| if (here[q[0]] > 0.5) {
            try mouth_quads.append(gpa, q);
            var to = uv;
            for (&to) |*t| t.* = .{ corner[0] + 0.5 * t[0], corner[1] + 0.5 * (1 - t[1]) };
            try mouth_uvs.append(gpa, to);
        };
    }
    for (regions, 0..) |name, r| if (std.mem.eql(u8, name, "teeth")) try closed(gpa, out.points, mouth_quads.items, out.regions, r);
    out.mouth = .{ .quads = mouth_quads.items, .uvs = mouth_uvs.items };

    const n = head_groups.len / head_vertices;
    const joints = try head.array(f32, "template_joint_positions");
    const joint_basis = try head.array(f32, "joint_identity_basis");
    const outer = head_groups[try head.row("vertex_group_names", n, "eye_exteriors") * head_vertices ..][0..head_vertices];
    const irises = head_groups[try head.row("vertex_group_names", n, "irises") * head_vertices ..][0..head_vertices];
    for (&out.eyes, [_][]const u8{ "left_eye", "right_eye" }) |*e, name| {
        const joint = try head.row("joint_names", 4, name);
        const of = head_groups[try head.row("vertex_group_names", n, name) * head_vertices ..][0..head_vertices];
        var middle: V = joints[joint * 3 ..][0..3].*;
        for (numbers[0..head_numbers], 0..) |x, k| middle += splatted(x, joint_basis[(k * 4 + joint) * 3 ..][0..3].*);
        e.middle = middle + lift;
        var sum: [91]f32 = @splat(0);
        var weight: [91]f32 = @splat(0);
        e.iris = 0;
        for (faces, of, outer, irises) |p, a, b, c| if (a > 0.5) {
            const d = p - middle;
            if (c > 0.5) e.iris = @max(e.iris, @sqrt(d[0] * d[0] + d[1] * d[1]));
            if (b < 0.5) continue;
            const angle = std.math.radiansToDegrees(std.math.acos(std.math.clamp(d[2] / vec.length(d), -1, 1)));
            for (&sum, &weight, 0..) |*s, *w, k| {
                const away = (angle - @as(f32, @floatFromInt(k))) / 2.5;
                const near = @exp(-away * away);
                s.* += near * vec.length(d);
                w.* += near;
            }
        };
        for (&e.outside, sum, weight) |*o, s, w| o.* = s / w;
    }
    return out;
}

/// The model's teeth stand apart: widens each along the arch until it all but touches the next. `r` is the teeth among `parts`.
fn closed(gpa: std.mem.Allocator, points: []V, quads: []const [4]u32, parts: []const Region, r: usize) !void {
    const whose = try gpa.alloc(u32, points.len);
    for (whose, 0..) |*w, i| w.* = @intCast(i);
    var going = true;
    while (going) {
        going = false;
        for (quads) |q| {
            if (@min(parts[q[0]][r], parts[q[1]][r], parts[q[2]][r], parts[q[3]][r]) < 0.5) continue;
            const least = @min(whose[q[0]], whose[q[1]], whose[q[2]], whose[q[3]]);
            for (q) |i| {
                going = going or whose[i] != least;
                whose[i] = least;
            }
        }
    }
    const sums = try gpa.alloc(@Vector(4, f32), points.len);
    @memset(sums, @splat(0));
    var all: @Vector(4, f32) = @splat(0);
    for (points, whose, parts) |p, w, part| if (part[r] >= 0.5) {
        const one = @Vector(4, f32){ p[0], p[1], p[2], 1 };
        sums[w] += one;
        all += one;
    };
    const middle = V{ all[0], all[1], all[2] } / vec.splat(@max(all[3], 1));
    for (points, whose, parts) |*p, w, part| if (part[r] >= 0.5) {
        const its = V{ sums[w][0], sums[w][1], sums[w][2] } / vec.splat(sums[w][3]);
        const out = its - middle;
        const way = vec.unit(V{ out[2], 0, -out[0] });
        p.* += way * vec.splat(0.11 * vec.dot(p.* - its, way));
    };
    // One that ends short of its fellow across the mouth looks broken: it gets that one's length, from the gum on.
    const spans = try gpa.alloc([2]f32, points.len);
    @memset(spans, .{ 9, -9 });
    for (points, whose, parts) |p, w, part| if (part[r] >= 0.5) {
        spans[w] = .{ @min(spans[w][0], p[1]), @max(spans[w][1], p[1]) };
    };
    for (points, whose, parts) |*p, w, part| if (part[r] >= 0.5) {
        const its = V{ sums[w][0], sums[w][1], sums[w][2] } / vec.splat(sums[w][3]);
        const across = V{ 2 * middle[0] - its[0], its[1], its[2] };
        var fellow = w;
        var best: f32 = 0.005;
        for (sums, 0..) |sum, o| if (sum[3] > 0) {
            const far = vec.length(V{ sum[0], sum[1], sum[2] } / vec.splat(sum[3]) - across);
            if (far < best) {
                best = far;
                fellow = @intCast(o);
            }
        };
        const upper = its[1] > middle[1];
        const gum = spans[w][if (upper) 1 else 0];
        const edge = spans[w][if (upper) 0 else 1];
        const to = if (upper) @min(edge, spans[fellow][0]) else @max(edge, spans[fellow][1]);
        p.*[1] = gum + (p.*[1] - gum) * @min((to - gum) / (edge - gum), 1.5);
    };
}

test "a tooth shorter than its fellow across the mouth gets its length, from the gum on" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var points: [12]V = undefined;
    // Two above, of which the left one ends 2 mm short, and one below.
    for ([_][3]f32{ .{ -0.01, 0.020, 0.012 }, .{ 0.01, 0.020, 0.010 }, .{ 0, -0.020, -0.010 } }, 0..) |tooth, i| {
        for (points[4 * i ..][0..4], [_]f32{ -0.003, 0.003, 0.003, -0.003 }, [_]f32{ tooth[1], tooth[1], tooth[2], tooth[2] }) |*p, x, y| p.* = .{ tooth[0] + x, y, 0 };
    }
    const parts: [12]Region = @splat(@splat(1));
    try closed(arena.allocator(), &points, &.{ .{ 0, 1, 2, 3 }, .{ 4, 5, 6, 7 }, .{ 8, 9, 10, 11 } }, &parts, 0);
    for ([_]usize{ 0, 2, 4, 6, 8, 10 }, [_]f32{ 0.020, 0.010, 0.020, 0.010, -0.020, -0.010 }) |i, y| try std.testing.expectApproxEqAbs(y, points[i][1], 1e-6);
}

/// Points of the body with its flesh on, and how each moves as all bones grow and as the shoulders do.
fn grown(gpa: std.mem.Allocator, body: Npz, middle: []const u8, basis: []const u8, flesh: [100]f32) ![3][]V {
    const rest = try body.array(f32, middle);
    const change = try body.array(f32, basis);
    defer gpa.free(change);
    const count = rest.len / 3;
    if (change.len < (bones + flesh.len) * rest.len) return error.BadModel;
    var out: [3][]V = undefined;
    for (&out) |*o| {
        o.* = try gpa.alloc(V, count);
        @memset(o.*, @splat(0));
    }
    for (out[0], 0..) |*p, i| p.* = rest[i * 3 ..][0..3].*;
    for (0..bones + flesh.len) |k| {
        const to = if (k < bones) out[1] else out[0];
        for (to, 0..) |*p, i| p.* += splatted(if (k < bones) 1 else flesh[k - bones], change[(k * count + i) * 3 ..][0..3].*);
    }
    for (broad) |k| for (out[2], 0..) |*p, i| {
        p.* += splatted(1, change[(k * count + i) * 3 ..][0..3].*);
    };
    return out;
}

fn splatted(by: f32, v: [3]f32) V {
    return @as(V, v) * vec.splat(by);
}

test "arrays and names are read from a .npz, and a broken one is refused" {
    const gpa = std.testing.allocator;
    const Made = struct {
        fn npz(to: std.mem.Allocator) ![]u8 {
            const about = "{'descr': '<U2', 'fortran_order': False, 'shape': (2,), }\n";
            var data: std.ArrayList(u8) = .empty;
            defer data.deinit(to);
            try data.appendSlice(to, "\x93NUMPY\x01\x00");
            try data.appendSlice(to, &.{ about.len, 0 });
            try data.appendSlice(to, about);
            for ([_]u32{ 'a', 0, 'b', 'c' }) |c| try data.appendSlice(to, std.mem.asBytes(&std.mem.nativeToLittle(u32, c)));
            const name = "names.npy";
            var out: std.ArrayList(u8) = .empty;
            var local: [30]u8 = @splat(0);
            std.mem.writeInt(u16, local[26..28], name.len, .little);
            try out.appendSlice(to, &local);
            try out.appendSlice(to, name);
            try out.appendSlice(to, data.items);
            var entry: [46]u8 = @splat(0);
            std.mem.writeInt(u32, entry[0..4], 0x02014b50, .little);
            for ([_]usize{ 20, 24 }) |at| std.mem.writeInt(u32, entry[at..][0..4], @intCast(data.items.len), .little);
            std.mem.writeInt(u16, entry[28..30], name.len, .little);
            var end: [22]u8 = @splat(0);
            end[0..4].* = "PK\x05\x06".*;
            std.mem.writeInt(u16, end[10..12], 1, .little);
            std.mem.writeInt(u32, end[16..20], @intCast(out.items.len), .little);
            try out.appendSlice(to, &entry);
            try out.appendSlice(to, name);
            try out.appendSlice(to, &end);
            return out.toOwnedSlice(to);
        }
    };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const bytes = try Made.npz(a);
    const z: Npz = .{ .gpa = a, .bytes = bytes };
    try std.testing.expectEqualSlices(u32, &.{ 'a', 0, 'b', 'c' }, try z.array(u32, "names"));
    try std.testing.expectEqual(1, try z.row("names", 2, "bc"));
    try std.testing.expectEqual(0, try z.row("names", 2, "a"));
    try std.testing.expectError(error.NoSuchName, z.row("names", 2, "b"));
    try std.testing.expectError(error.NoSuchArray, z.array(u32, "name"));
    try std.testing.expectError(error.BadNumpy, z.array(f32, "names"));
    try std.testing.expectError(error.BadZip, (Npz{ .gpa = a, .bytes = bytes[40..] }).array(u32, "names"));
}
