//! A small OBJ reader: `v`, `vn` and `f` lines, everything else ignored. Polygons become triangle fans.
//! Corners with the same position and normal index share one vertex. Corners without a normal get a
//! smooth one, averaged from the faces around their position.

const std = @import("std");
const baked = @import("baked");

pub const Mesh = struct {
    vertices: []baked.Vertex,
    indices: []u32,
};

pub const Error = error{ MalformedObj, IndexOutOfRange, NoTriangles, TooManyVertices, OutOfMemory };

const none = std.math.maxInt(u32);

/// Parses OBJ text. On failure `line` holds the 1-based number of the offending line. The caller owns the result.
pub fn parse(gpa: std.mem.Allocator, text: []const u8, line: *usize) Error!Mesh {
    var positions: std.ArrayList([3]f32) = .empty;
    defer positions.deinit(gpa);
    var normals: std.ArrayList([3]f32) = .empty;
    defer normals.deinit(gpa);
    var corners: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
    defer corners.deinit(gpa);
    var face: std.ArrayList(u32) = .empty;
    defer face.deinit(gpa);
    var vertices: std.ArrayList(baked.Vertex) = .empty;
    errdefer vertices.deinit(gpa);
    var indices: std.ArrayList(u32) = .empty;
    errdefer indices.deinit(gpa);
    var smooth: std.ArrayList(bool) = .empty;
    defer smooth.deinit(gpa);

    var lines = std.mem.splitScalar(u8, text, '\n');
    line.* = 0;
    while (lines.next()) |raw| {
        line.* += 1;
        var tokens = std.mem.tokenizeAny(u8, raw[0 .. std.mem.indexOfScalar(u8, raw, '#') orelse raw.len], " \t\r");
        const keyword = tokens.next() orelse continue;
        if (std.mem.eql(u8, keyword, "v")) {
            try positions.append(gpa, try vec3(&tokens));
        } else if (std.mem.eql(u8, keyword, "vn")) {
            try normals.append(gpa, try vec3(&tokens));
        } else if (std.mem.eql(u8, keyword, "f")) {
            face.clearRetainingCapacity();
            while (tokens.next()) |corner| {
                var parts = std.mem.splitScalar(u8, corner, '/');
                const p = try resolve(parts.first(), positions.items.len);
                _ = parts.next(); // texture coordinate
                const n = if (parts.next()) |s| (if (s.len > 0) try resolve(s, normals.items.len) else none) else none;
                if (parts.next() != null) return error.MalformedObj;
                const entry = try corners.getOrPut(gpa, .{ p, n });
                if (!entry.found_existing) {
                    if (vertices.items.len == none) return error.TooManyVertices;
                    entry.value_ptr.* = @intCast(vertices.items.len);
                    try vertices.append(gpa, .{ .position = positions.items[p], .normal = if (n == none) .{ 0, 0, 0 } else unit(normals.items[n]) });
                    try smooth.append(gpa, n == none);
                }
                try face.append(gpa, entry.value_ptr.*);
            }
            if (face.items.len < 3) return error.MalformedObj;
            for (1..face.items.len - 1) |i| try indices.appendSlice(gpa, &.{ face.items[0], face.items[i], face.items[i + 1] });
        }
    }
    if (indices.items.len == 0) return error.NoTriangles;

    // Area-weighted face normals, summed per position so smooth corners agree across faces.
    var sums = try gpa.alloc([3]f32, positions.items.len);
    defer gpa.free(sums);
    @memset(sums, .{ 0, 0, 0 });
    var it = corners.iterator();
    var position_of = try gpa.alloc(u32, vertices.items.len);
    defer gpa.free(position_of);
    while (it.next()) |e| position_of[e.value_ptr.*] = e.key_ptr[0];
    const V = @Vector(3, f32);
    for (0..indices.items.len / 3) |t| {
        const tri = indices.items[t * 3 ..][0..3];
        const a: V = vertices.items[tri[0]].position;
        const n = cross(@as(V, vertices.items[tri[1]].position) - a, @as(V, vertices.items[tri[2]].position) - a);
        for (tri) |v| if (smooth.items[v]) {
            sums[position_of[v]] = @as(V, sums[position_of[v]]) + n;
        };
    }
    for (vertices.items, smooth.items, position_of) |*v, s, p| if (s) {
        v.normal = unit(sums[p]);
    };
    return .{ .vertices = try vertices.toOwnedSlice(gpa), .indices = try indices.toOwnedSlice(gpa) };
}

/// The first three numbers; more (a `w`, or vertex colours) are ignored.
fn vec3(tokens: *std.mem.TokenIterator(u8, .any)) Error![3]f32 {
    var v: [3]f32 = undefined;
    for (&v) |*x| {
        x.* = std.fmt.parseFloat(f32, tokens.next() orelse return error.MalformedObj) catch return error.MalformedObj;
        if (!std.math.isFinite(x.*)) return error.MalformedObj;
    }
    return v;
}

/// A 1-based OBJ index, or a negative one counting back from the last, as a 0-based index below `count`.
fn resolve(token: []const u8, count: usize) Error!u32 {
    const i = std.fmt.parseInt(i64, token, 10) catch return error.MalformedObj;
    const n: i64 = @intCast(count);
    const index = if (i < 0) n + i else i - 1;
    if (i == 0 or index < 0 or index >= n) return error.IndexOutOfRange;
    return @intCast(index);
}

fn cross(a: @Vector(3, f32), b: @Vector(3, f32)) @Vector(3, f32) {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

/// `v` scaled to unit length; straight up if it has none, so a degenerate corner still has a usable normal.
fn unit(v: [3]f32) [3]f32 {
    const x: @Vector(3, f32) = v;
    const len = @sqrt(@reduce(.Add, x * x));
    if (!(len > 0)) return .{ 0, 1, 0 };
    return x / @as(@Vector(3, f32), @splat(len));
}

fn expectParse(text: []const u8) !Mesh {
    var line: usize = 0;
    return parse(std.testing.allocator, text, &line);
}

fn free(m: Mesh) void {
    std.testing.allocator.free(m.vertices);
    std.testing.allocator.free(m.indices);
}

test "corner forms, fans and shared vertices" {
    const m = try expectParse(
        \\# a quad and a triangle
        \\o thing
        \\v 0 0 0
        \\v 1 0 0
        \\v 1 1 0 1.0
        \\v 0 1 0 0.5 0.5 0.5
        \\vt 0 0
        \\vn 0 0 2
        \\vn 0 0 -1
        \\s off
        \\f 1//1 2//1 3//1 4//1
        \\f -4/1/-2 -2/1/1 4/1/1   # same corners as above, written differently
        \\f 1/1/2 3//2 2//2
    );
    defer free(m);
    // Quad as a fan, then the second face reuses vertices 0, 2, 3, then three new corners for the other normal.
    try std.testing.expectEqualSlices(u32, &.{ 0, 1, 2, 0, 2, 3, 0, 2, 3, 4, 5, 6 }, m.indices);
    try std.testing.expectEqual(@as(usize, 7), m.vertices.len);
    try std.testing.expectEqual([3]f32{ 0, 0, 1 }, m.vertices[0].normal);
    try std.testing.expectEqual([3]f32{ 0, 0, -1 }, m.vertices[4].normal);
    try std.testing.expectEqual([3]f32{ 0, 1, 0 }, m.vertices[3].position);
}

test "smooth normals when the file has none" {
    // Two triangles sharing the edge between positions 2 and 3, as `v` and `v/vt` corners.
    const m = try expectParse("v 0 0 0\nv 1 0 0\nv 0 1 0\nv 1 1 1\nf 1 2 3\nf 3/1 2/1 4/1\n");
    defer free(m);
    try std.testing.expectEqual(@as(usize, 4), m.vertices.len);
    try std.testing.expectEqual([3]f32{ 0, 0, 1 }, m.vertices[0].normal);
    // Face normals, area-weighted: (0, 0, 1) and (-1, -1, 1). Shared corners get their normalised sum.
    const s: f32 = 1.0 / @sqrt(6.0);
    for ([_]usize{ 1, 2 }) |v| for (m.vertices[v].normal, [3]f32{ -s, -s, 2 * s }) |got, want| try std.testing.expectApproxEqAbs(want, got, 1e-6);
    const t: f32 = 1.0 / @sqrt(3.0);
    for (m.vertices[3].normal, [3]f32{ -t, -t, t }) |got, want| try std.testing.expectApproxEqAbs(want, got, 1e-6);
}

test "malformed input reports its line" {
    const cases = [_]struct { []const u8, Error, usize }{
        .{ "v 0 0 0\nv 1 0\n", error.MalformedObj, 2 },
        .{ "v 0 0 0\nv 1 0 x\n", error.MalformedObj, 2 },
        .{ "v 0 0 0\nv 1 0 nan\n", error.MalformedObj, 2 },
        .{ "v 0 0 0\nv 1 0 0\n\nf 1 2\n", error.MalformedObj, 4 },
        .{ "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 4\n", error.IndexOutOfRange, 4 },
        .{ "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 0 1 2\n", error.IndexOutOfRange, 4 },
        .{ "v 0 0 0\nv 1 0 0\nv 0 1 0\nf -4 1 2\n", error.IndexOutOfRange, 4 },
        .{ "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1//1 2 3\n", error.IndexOutOfRange, 4 },
        .{ "v 0 0 0\nv 1 0 0\nv 0 1 0\nvn 0 0 1\nf 1/1/1/1 2 3\n", error.MalformedObj, 5 },
        .{ "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3x\n", error.MalformedObj, 4 },
    };
    for (cases) |c| {
        var line: usize = 0;
        try std.testing.expectError(c[1], parse(std.testing.allocator, c[0], &line));
        try std.testing.expectEqual(c[2], line);
    }
    try std.testing.expectError(error.NoTriangles, expectParse("# nothing\nv 0 0 0\n"));
}
