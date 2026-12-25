//! `person <folder of the model> <texels> <output folder>`: makes the person it is built with, the module `look`, and writes
//! person.gltf and, for each of its materials but the shirt, a folder as tools/material makes. `bagel.makePerson` runs it.

const std = @import("std");
const baked = @import("baked");
const material = @import("material");
const person = @import("person");
const vec = person.vec;
const V = vec.V;
const Surface = person.surface.Surface;

const look: person.Look = @import("look").look;

pub fn main(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(gpa);
    if (args.len != 4) return error.Usage;
    if (!look.valid()) return error.InvalidLook;
    var from = try std.Io.Dir.cwd().openDir(io, args[1], .{});
    defer from.close(io);
    var to = try std.Io.Dir.cwd().createDirPathOpen(io, args[3], .{});
    defer to.close(io);
    const texels = try std.fmt.parseInt(u32, args[2], 10);

    var random: std.Random.DefaultPrng = .init(look.seed);
    const luck = random.random();
    var draw: [64]f32 = undefined;
    for (&draw) |*x| x.* = look.character * std.math.clamp(luck.floatNorm(f32), -2.5, 2.5);
    const a = look.ancestry;
    const numbers = try person.model.sample(try .read(gpa, io, from, "gnm-sampler/identity_decoder_model.npz"), draw, .{ .female = 1 - look.sex, .middle_eastern = a.middle_eastern, .asian = a.asian, .white = a.white, .black = a.black });
    var body = try person.model.shape(gpa, try .read(gpa, io, from, "gnm-v4/gnm_body.npz"), try .read(gpa, io, from, "gnm-v4/gnm_head.npz"), numbers, look.eyes.open);

    person.model.correct(&body, 0.001 + look.eyes.apart);

    // They stand on 0.
    var floor: f32 = 9;
    for (body.quads) |q| floor = @min(floor, body.points[q[0]][1]);
    for (body.points) |*p| p.*[1] -= floor;
    for (&body.eyes) |*e| e.middle[1] -= floor;

    const coarse = try (Surface{ .points = body.points, .regions = body.regions, .quads = body.quads, .uvs = body.uvs }).finer(gpa);
    var all = try coarse.finer(gpa);
    var rims: [2][]V = undefined;
    for (&rims, body.eyes) |*r, e| r.* = try person.hair.lids(gpa, all, e);
    try all.soften(gpa, 4);
    try all.findNormals(gpa);
    const eyes = (body.eyes[0].middle + body.eyes[1].middle) * vec.splat(0.5);

    // The head has a quarter of the model's image: here it gets one of its own.
    var face = try all.only(gpa, {}, onHead);
    const larger = try gpa.alloc([4][2]f32, face.uvs.len);
    for (larger, face.uvs) |*to_uv, uv| for (to_uv, uv) |*t, o| {
        t.* = .{ o[0] * 2, o[1] * 2 };
    };
    face.uvs = larger;
    var rest = try all.only(gpa, eyes, onBody);
    // They share their points with `all`.
    try person.folds.fold(gpa, face, look.age);
    try all.findNormals(gpa);
    try person.folds.open(gpa, &all, body.eyes);
    for ([_]*Surface{ &face, &rest }) |s| {
        s.normals = all.normals;
        s.open = all.open;
    }

    var mesh: material.Mesh = .{ .gpa = gpa };
    try add(&mesh, "face", face);
    try add(&mesh, "body", rest);
    for (body.eyes, rims, [_]f32{ 1, -1 }) |e, rim, side| {
        try person.eye.build(&mesh, "eyes", e, -0.03 * side, side);
        try person.eye.tears(gpa, &mesh, "eyes", rim, side);
        var inmost = rim[0];
        for (rim) |p| {
            if (@abs(p[0]) < @abs(inmost[0])) inmost = p;
        }
        // The lower lip's red.
        try person.eye.corner(&mesh, "face", inmost + V{ 0.0022 * side, 0.0001, -0.0008 }, .{ 0.5, 0.534 });
    }
    const grower: person.hair.Grower = try .init(&mesh, look, face, eyes, luck);
    try grower.head();
    for (rims, body.eyes) |rim, e| try grower.lashes(e, rim);
    try add(&mesh, "shirt", try shirt(gpa, coarse, eyes));
    try mesh.write(io, to, "person", &.{"hair"});

    const Painter = person.skin.Painter;
    try write(gpa, io, to, "face", try person.surface.paint(gpa, face, texels, Painter{ .look = look, .eyes = eyes, .head = true }), skin);
    try write(gpa, io, to, "body", try person.surface.paint(gpa, rest, texels / 2, Painter{ .look = look, .eyes = eyes, .head = false }), skin);
    try write(gpa, io, to, "eyes", try person.eye.paint(gpa, body.eyes[0], rims[0], look, 1024), .{ .coat = 0.6, .coat_roughness = 0.04 });
    try write(gpa, io, to, "hair", try person.hair.paint(gpa, look, 512), .{ .hair = 1, .specular = 0.4 });
}

const skin: baked.Finish = .{ .skin = .{ 0.5, 0.175, 0.09 }, .skin_depth = 0.05, .specular = 0.8 };

fn onHead(_: void, s: Surface, i: usize) bool {
    for (s.uvs[i]) |uv| if (uv[0] > 0.4985 or uv[1] > 0.4985) return false;
    return true;
}

/// shortcut: people end at the waist, until they have more to wear than a shirt.
fn onBody(eyes: V, s: Surface, i: usize) bool {
    if (onHead({}, s, i)) return false;
    const p = s.points[s.quads[i][0]];
    // Nor what the shirt hides.
    return p[1] > eyes[1] - 0.6 and (below(eyes, p) < 0.02 or @abs(p[0]) > 0.33);
}

/// Metres outside the neckline: a ring about the neck, lower in front.
fn below(eyes: V, p: V) f32 {
    const q = p - eyes;
    return std.math.hypot(q[0], 0.85 * (q[2] + 0.088)) - 0.078 + 0.9 * (-0.198 - q[1]);
}

/// A plain shirt with a round neck, a little off the skin.
fn shirt(gpa: std.mem.Allocator, all: Surface, eyes: V) !Surface {
    var s = try all.only(gpa, eyes, struct {
        fn f(e: V, of: Surface, i: usize) bool {
            const q = of.points[of.quads[i][0]] - e;
            return q[1] > -0.62 and q[1] < -0.12 and @abs(q[0]) < 0.36 and for (of.quads[i]) |k| {
                if (below(e, of.points[k]) > 0) break true;
            } else false;
        }
    }.f);
    s = try s.finer(gpa);
    try s.findNormals(gpa);
    const seed: u32 = @truncate(look.seed);
    for (s.points, s.normals) |*p, n| {
        const d = below(eyes, p.*);
        if (d < 0) {
            // Along the skin to the neckline, whichever way that is nearest.
            const h = 0.001;
            var up: V = undefined;
            inline for (0..3) |c| {
                var q = p.*;
                q[c] += h;
                up[c] = (below(eyes, q) - d) / h;
            }
            up -= n * vec.splat(vec.dot(up, n));
            p.* -= up * vec.splat(d / vec.dot(up, up));
        }
        // A ribbed band, thicker than the rest, turned in at its edge; folds hang from the shoulders.
        const band = vec.smooth(0.021, 0.018, d);
        const fold = vec.noise(.{ p.*[0] * 22, p.*[1] * 7, p.*[2] * 22 }, seed + 500) * vec.smooth(0.03, 0.12, d);
        p.* += n * vec.splat((0.0042 + 0.0014 * band + 0.004 * @max(fold, -0.5)) * (0.12 + 0.88 * vec.smooth(-0.001, 0.003, d)));
    }
    s.normals = &.{};
    try s.findNormals(gpa);
    // The knit repeats by the metre.
    var area: f64 = 0;
    var flat: f64 = 0;
    for (s.quads, s.uvs) |q, uv| {
        area += vec.length(vec.cross(s.points[q[2]] - s.points[q[0]], s.points[q[3]] - s.points[q[1]]));
        flat += @abs((uv[2][0] - uv[0][0]) * (uv[3][1] - uv[1][1]) - (uv[2][1] - uv[0][1]) * (uv[3][0] - uv[1][0]));
    }
    const by: f32 = @floatCast(@sqrt(area / flat) / 0.032);
    const uvs = try gpa.alloc([4][2]f32, s.uvs.len);
    for (uvs, s.uvs) |*o, uv| for (o, uv) |*t, u| {
        t.* = .{ u[0] * by, u[1] * by };
    };
    s.uvs = uvs;
    return s;
}

fn add(m: *material.Mesh, name: []const u8, s: Surface) !void {
    const Corner = struct { i: u32, uv: [2]u32 };
    var seen: std.AutoHashMapUnmanaged(Corner, u32) = .empty;
    for (s.quads, s.uvs) |q, uv| {
        var v: [4]u32 = undefined;
        for (&v, q, uv) |*to, i, t| {
            const got = try seen.getOrPut(m.gpa, .{ .i = i, .uv = @bitCast(t) });
            if (!got.found_existing) got.value_ptr.* = try m.vertex(s.points[i], s.normals[i], t);
            to.* = got.value_ptr.*;
        }
        try m.triangle(name, .{ v[0], v[1], v[2] });
        try m.triangle(name, .{ v[0], v[2], v[3] });
    }
}

fn write(gpa: std.mem.Allocator, io: std.Io, to: std.Io.Dir, name: []const u8, images: person.surface.Images, finish: baked.Finish) !void {
    var dir = try to.createDirPathOpen(io, name, .{});
    defer dir.close(io);
    inline for (.{ "color", "normal", "roughness" }) |image| try dir.writeFile(io, .{ .sub_path = image ++ ".png", .data = try material.png(gpa, @field(images, image)) });
    if (@reduce(.Max, @as(@Vector(3, f32), finish.skin)) > 0) {
        try dir.writeFile(io, .{ .sub_path = "finish.png", .data = try material.png(gpa, images.mask) });
        // Skin is no metal: `bagel.people` reads there how much of the light about it a fold shuts out.
        try dir.writeFile(io, .{ .sub_path = "metal.png", .data = try material.png(gpa, images.shut) });
    }
    const about: baked.Made = .{ .size = .{ 1, 1 }, .finish = finish };
    try dir.writeFile(io, .{ .sub_path = "material.json", .data = try std.json.Stringify.valueAlloc(gpa, about, .{}) });
}
