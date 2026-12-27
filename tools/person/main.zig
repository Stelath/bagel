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
    const known: ?person.face.Face = if (look.face) |bytes| try .read(bytes) else null;
    // Nothing is added to a face that is known.
    const character = if (known != null) 0 else look.character;
    const numbers: []const f32 = if (known) |*k| &k.numbers else drawn: {
        // Asked for more strongly than it is meant, since what `vary` adds drowns some of how men and women differ.
        const n = try gpa.create([person.model.head_numbers]f32);
        n.* = try person.model.sample(try .read(gpa, io, from, "gnm-sampler/identity_decoder_model.npz"), draw, .{ .female = 0.5 + 1.35 * (0.5 - look.sex), .middle_eastern = a.middle_eastern, .asian = a.asian, .white = a.white, .black = a.black });
        var apart: std.Random.DefaultPrng = .init(look.seed +% 0xface);
        person.model.vary(n, apart.random(), character);
        break :drawn n;
    };
    // Luck of its own, so that a face stays when bodies change.
    var bodily: std.Random.DefaultPrng = .init(look.seed +% 0xb0d1);
    const frame: person.model.Frame = .draw(bodily.random(), look.sex, look.age, look.character, look.tall, look.heavy);
    const whole: person.model.Npz = try .read(gpa, io, from, "gnm-v4/gnm_body.npz");
    var body = try person.model.shape(gpa, whole, try .read(gpa, io, from, "gnm-v4/gnm_head.npz"), numbers, known, frame, look.eyes.open);

    if (known == null) {
        person.model.correct(&body, 0.001 + look.eyes.apart, std.math.clamp(0.04 - 0.07 * frame.flesh[0], -0.12, 0.12));
        person.model.slender(&body, std.math.lerp(0.28, 0.05, look.sex));
    }

    // They stand on 0.
    var floor: f32 = 9;
    for (body.quads) |q| floor = @min(floor, body.points[q[0]][1]);
    if (look.wears.shoes != null) floor -= person.shoe.sole;
    for (body.points) |*p| p.*[1] -= floor;
    for (&body.eyes) |*e| {
        e.middle[1] -= floor;
        e.iris *= look.eyes.iris;
    }
    const skeleton: person.pose.Skeleton = try .read(whole, body.joints, floor);
    const posed: ?person.pose.Moves = if (look.pose) |p| try person.pose.moves(gpa, whole, skeleton, p, if (look.wears.gloves != null) person.wear.glove_thickness else 0) else null;

    const follows = try gpa.alloc(material.Follow, body.points.len);
    for (follows, 0..) |*f, i| f.* = .whole(i);
    const bare: Surface = .{ .points = body.points, .follows = follows, .regions = body.regions, .moves = if (posed) |p| p.points else &.{}, .quads = body.quads, .uvs = body.uvs };
    const coarse = try bare.finer(gpa);
    var all = try coarse.finer(gpa);
    var along_lids: [2][]u32 = undefined;
    var opened: [2]f32 = undefined;
    for (&along_lids, &opened, body.eyes) |*r, *o, e| {
        r.* = try person.hair.lids(gpa, all, e);
        o.* = person.hair.opening(e, try all.placed(gpa, r.*));
    }
    try all.soften(gpa, 4);
    // The folds are finer than the net: cut twice more it has a point to about every 0.2 mm there.
    for ([_]f32{ 0.0045, 0.0028 }) |far| all = try all.finerWhere(gpa, try person.folds.beside(gpa, all, 2, far, known));
    try all.findNormals(gpa);
    const eyes = (body.eyes[0].middle + body.eyes[1].middle) * vec.splat(0.5);

    // The head has a quarter of the model's image: here it gets one of its own.
    const hands = skeleton.hands();
    const long: person.wear.Limbs = .{ .wrists = .{ hands[0][0], hands[1][0] }, .elbows = skeleton.elbows(), .eyes = eyes };
    // How far their build lets it show.
    const lean = std.math.clamp((0.35 + 0.65 * look.sex) * (0.8 - 0.35 * frame.flesh[0]) + 0.004 * (look.age - 35), 0, 1);
    const detailed: [2]person.hand.Hand = .{ .init(hands[0], long.elbows[0], lean, @truncate(look.seed +% 0x4a)), .init(hands[1], long.elbows[1], lean, @truncate(look.seed +% 0x4b)) };
    if (look.wears.gloves == null) person.hand.shape(all, &detailed);
    var feet: [2]person.foot.Foot = undefined;
    for (&feet, skeleton.feet(), 0x4c..) |*f, joints, k| f.* = .{ .ankle = joints[0], .ball = joints[1], .lean = lean, .seed = @truncate(look.seed +% k) };
    if (look.wears.shoes == null) person.foot.shape(all, &feet);
    const limbs = if (look.wears.jacket == null) long.short(skeleton.shoulders(), 0.10) else if (look.wears.jacket.?.shirt) long.short(skeleton.shoulders(), 0.035) else long;
    var face = try all.only(gpa, {}, onHead);
    const larger = try gpa.alloc([4][2]f32, face.uvs.len);
    for (larger, face.uvs) |*to_uv, uv| for (to_uv, uv) |*t, o| {
        t.* = .{ o[0] * 2, o[1] * 2 };
    };
    face.uvs = larger;
    var rest = try all.only(gpa, limbs, onBody);
    // They share their points with `all`.
    try person.folds.fold(gpa, face, look.age, look.sex, character, look.seed +% 0xf01d, known);
    var rims: [2][]V = undefined;
    for (&rims, along_lids, opened, body.eyes) |*r, i, before, e| {
        r.* = try all.placed(gpa, i);
        const now = person.hair.opening(e, r.*);
        if (@abs(now - before) > 0.0004) std.log.warn("an eye that was {d:.1} mm open is {d:.1} mm after its folds", .{ before * 1000, now * 1000 });
    }
    // Seen past the shirt's edge skin goes on beneath it, deep enough to stay there.
    if (shirted) for (all.points, all.normals) |*p, n| {
        if (@abs(p[0]) < 0.2) p.* -= n * vec.splat(0.005 * vec.smooth(0.010, 0.025, person.wear.neckline(eyes, p.*)));
    };
    try all.findNormals(gpa);
    try person.folds.open(gpa, &all, body.eyes);
    for ([_]*Surface{ &face, &rest }) |s| {
        s.normals = all.normals;
        s.open = all.open;
    }

    var mesh: material.Mesh = .{ .gpa = gpa };
    // Whatever is shown and worn, a game can give a material for each.
    for ([_][]const u8{ "face", "body", "eyes", "hair", "brows", "shirt", "jacket", "trousers", "gloves", "shoes", "soles", "buttons", "cap", "badge", "gaiter", "teeth" }) |name| try mesh.parts.append(gpa, .{ .material = name });
    var teeth = bare;
    teeth.quads = body.mouth.quads;
    teeth.uvs = body.mouth.uvs;
    // They go with the skull, as eyes and hair do.
    teeth.moves = &.{};
    if (look.shows != .body) {
        try add(&mesh, "face", face);
        const from_here = mesh.positions.items.len;
        const grower: person.hair.Grower = try .init(&mesh, look, face, eyes, luck, known);
        for (body.eyes, rims, [_]f32{ 1, -1 }, 0..) |e, rim, side, which| {
            mesh.follow = .whole(person.model.body_vertices + which);
            try person.eye.build(&mesh, "eyes", e, 0, side);
            const from_lids = mesh.positions.items.len;
            try person.eye.tears(gpa, &mesh, "eyes", rim, side);
            // Pale, and as wet as the eye.
            const pocket = person.folds.on(face, .{ 0.5 + side * person.skin.pocket[0], person.skin.pocket[1] }) orelse return error.OffTheFace;
            try person.eye.corner(&mesh, "eyes", pocket.p + V{ 0, 0, 0.0003 }, .{ 0.5 - side * 0.42, 0.5 });
            for (mesh.positions.items[from_lids..], mesh.follows.items[from_lids..]) |p, *f| {
                grower.onLid(p, along_lids[which]);
                f.* = mesh.follow.?;
            }
        }
        try grower.head();
        if (look.hair.groom) |bytes| {
            const groom: person.groom.Groom = try .read(bytes);
            try groom.grow(grower);
        } else if (look.hair.length >= person.tresses.least) {
            var net = bare;
            try net.findNormals(gpa);
            try person.tresses.grow(grower, net);
        }
        face.hairs = try grower.cover();
        for (along_lids, body.eyes) |rim, e| try grower.lashes(e, rim);
        teeth = try (try teeth.finer(gpa)).finer(gpa);
        try teeth.findNormals(gpa);
        try person.folds.open(gpa, &teeth, body.eyes);
        try add(&mesh, "teeth", teeth);
        if (look.wears.cap) |g| {
            // It goes with the top of his head.
            var top: usize = 0;
            for (bare.points, 0..) |p, i| {
                if (p[1] > bare.points[top][1]) top = i;
            }
            mesh.follow = .whole(top);
            const made = try person.cap.make(gpa, all, eyes, g.tile);
            for ([_][]const u8{ "cap", "badge" }, [_]Surface{ made.cloth, made.badge }) |name, s| {
                var out = s;
                try out.findNormals(gpa);
                try add(&mesh, name, out);
            }
        }
        // Eyes and hair go with the skull.
        if (posed) |all_of_it| for (mesh.positions.items[from_here..], mesh.normals.items[from_here..]) |*p, *n| {
            p.* = person.pose.moved(all_of_it.head, p.*);
            n.* = person.pose.turned(all_of_it.head, n.*);
        };
    }
    if (look.shows != .head) {
        try add(&mesh, "body", rest);
        if (look.hair.arms > 0) {
            const grower: person.hair.Grower = try .init(&mesh, look, rest, eyes, luck, known);
            try grower.arms(limbs, hands);
        }
        // From the feet up, each over the one before.
        const shoes: ?person.shoe.Pair = if (look.wears.shoes) |g| try person.shoe.pair(gpa, bare, g) else null;
        if (shoes) |pair| {
            try add(&mesh, "shoes", pair.uppers);
            try add(&mesh, "soles", pair.soles);
        }
        const trousers: ?Surface = if (look.wears.trousers) |g| try person.wear.trousers(gpa, bare, limbs, g, if (shoes) |pair| pair.outside else null) else null;
        if (trousers) |s| try add(&mesh, "trousers", s);
        const gaiter: ?Surface = if (look.wears.gaiter) |g| try person.wear.gaiter(gpa, bare, limbs, g) else null;
        if (gaiter) |s| try add(&mesh, "gaiter", s);
        if (look.wears.jacket) |g| {
            const beneath = if (trousers) |t| if (gaiter) |n| try person.shoe.joined(gpa, &.{ t, n }) else t else gaiter;
            var made = try person.wear.jacket(gpa, bare, limbs, g, beneath);
            try made.cloth.findNormals(gpa);
            try add(&mesh, "jacket", made.cloth);
            if (made.buttons) |*s| {
                try s.findNormals(gpa);
                try add(&mesh, "buttons", s.*);
            }
        } else if (shirted) try add(&mesh, "shirt", try person.wear.shirt(gpa, bare, limbs, trousers));
        if (look.wears.gloves) |g| try add(&mesh, "gloves", try person.wear.gloves(gpa, coarse, limbs, hands, g));
    }
    const roots = try person.rig.rooted(gpa, mesh, &.{ "hair", "brows" });
    try mesh.write(io, to, "person", &.{ "hair", "brows", "shirt", "jacket", "trousers", "gaiter" });
    const rig = try person.rig.make(gpa, whole, try .read(gpa, io, from, "gnm-openxr/gnm_openxr_head.npz"), body, if (posed) |p| p.stands else skeleton.standing(), if (posed) |p| p.points else null, roots);
    try to.writeFile(io, .{ .sub_path = "person.rig", .data = try rig.write(gpa) });

    const Painter = person.skin.Painter;
    try write(gpa, io, to, "face", try person.surface.paint(gpa, face, if (look.shows == .body) 8 else texels, Painter{ .look = look, .limbs = limbs, .head = true, .brows = try person.skin.brows(gpa, known), .lips = try person.folds.lips(face, known), .lids = &.{ rims[0], rims[1] } }), skin);
    try write(gpa, io, to, "body", try person.surface.paint(gpa, rest, if (look.shows == .head) 8 else if (limbs.sleeves != null) texels else texels / 2, Painter{ .look = look, .limbs = limbs, .hands = &detailed, .feet = &feet, .head = false }), skin);
    try write(gpa, io, to, "eyes", try person.eye.paint(gpa, body.eyes[0], rims[0], look, 1024), .{ .coat = 1, .coat_roughness = 0.04 });
    if (look.shows != .body) try write(gpa, io, to, "teeth", try person.surface.paint(gpa, teeth, 1024, person.mouth.Painter.of(teeth, look)), .{ .skin = .{ 0.3, 0.22, 0.15 }, .specular = 1 });
    const hairs = try person.hair.paint(gpa, look, 1024);
    try write(gpa, io, to, "hair", hairs, .{ .hair = 1, .specular = 0.6 });
    // The skin has these painted on it, and the down is not seen from afar. Brows go with the hair.
    try write(gpa, io, to, "brows", hairs, .{ .hair = 0.5, .specular = 0.6 });
}

const shirted = look.wears.jacket == null and look.wears.shirt;
const skin: baked.Finish = .{ .skin = .{ 0.5, 0.175, 0.09 }, .skin_depth = 0.05 };

fn onHead(_: void, s: Surface, i: usize) bool {
    for (s.uvs[i]) |uv| if (uv[0] > 0.4985 or uv[1] > 0.4985) return false;
    return true;
}

/// shortcut: people end at the waist where a shirt is all they wear.
fn onBody(limbs: person.wear.Limbs, s: Surface, i: usize) bool {
    if (onHead({}, s, i)) return false;
    const eyes = limbs.eyes;
    const p = s.points[s.quads[i][0]];
    const wrist = 0.5 * person.wear.size(eyes);
    if (look.wears.gloves != null and @abs(p[0]) > wrist) return false;
    if (look.wears.trousers) |g| {
        if (p[1] < 0.16) return look.wears.shoes == null;
        if (g.short and p[1] < person.wear.thigh(eyes) + 0.10 and @abs(p[0]) < 0.33 * person.wear.size(eyes)) return true;
    }
    if (look.wears.jacket == null and !shirted) return p[1] > person.wear.waist(eyes) - 0.06 or @abs(p[0]) > 0.33 * person.wear.size(eyes);
    // Nor what the shirt hides.
    if (look.wears.jacket == null) return person.wear.neckline(eyes, p) < 0.045 or (@abs(p[0]) > 0.2 and limbs.bare(p) > -0.03);
    return person.wear.neckline(eyes, p) < 0.060 or (@abs(p[0]) > 0.2 and limbs.bare(p) > -0.10);
}

fn add(m: *material.Mesh, name: []const u8, s: Surface) !void {
    const Corner = struct { i: u32, uv: [2]u32 };
    var seen: std.AutoHashMapUnmanaged(Corner, u32) = .empty;
    for (s.quads, s.uvs) |q, uv| {
        var v: [4]u32 = undefined;
        for (&v, q, uv) |*to, i, t| {
            const got = try seen.getOrPut(m.gpa, .{ .i = i, .uv = @bitCast(t) });
            if (s.follows.len > 0) m.follow = s.follows[i];
            if (!got.found_existing) got.value_ptr.* = if (s.moves.len > 0) try m.vertex(person.pose.moved(s.moves[i], s.points[i]), person.pose.turned(s.moves[i], s.normals[i]), t) else try m.vertex(s.points[i], s.normals[i], t);
            to.* = got.value_ptr.*;
        }
        try m.triangle(name, .{ v[0], v[1], v[2] });
        if (v[2] != v[3]) try m.triangle(name, .{ v[0], v[2], v[3] });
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
