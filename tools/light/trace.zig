//! A path tracer on the processor over baked meshes, for the light a game bakes: what comes to a place from one way, after
//! any number of bounces. The same scene gives the same light on every machine. Surfaces are matt, in the colour of their
//! textures; leaves and cloth pass light on as the renderer's do.

const std = @import("std");
const baked = @import("baked");
const light = @import("light");
const V = light.V;
const F4 = @Vector(4, f32);

pub const Box = struct {
    lo: V = @splat(std.math.inf(f32)),
    hi: V = @splat(-std.math.inf(f32)),

    pub fn add(b: *Box, p: V) void {
        b.lo = @min(b.lo, p);
        b.hi = @max(b.hi, p);
    }
    pub fn join(b: *Box, o: Box) void {
        b.lo = @min(b.lo, o.lo);
        b.hi = @max(b.hi, o.hi);
    }
    fn area(b: Box) f32 {
        const d = @max(b.hi - b.lo, splat(0));
        return d[0] * d[1] + d[1] * d[2] + d[2] * d[0];
    }
};

/// Boxes in boxes, four at a time.
const Tree = struct {
    nodes: []const Node,
    /// The things in each leaf: from and how many, in `order`.
    leaves: []const [2]u32,
    order: []const u32,

    const Node = struct { lo: [3]F4, hi: [3]F4, child: [4]u32 };
    const none = std.math.maxInt(u32);
    const leaf_bit: u32 = 1 << 31;

    const Builder = struct {
        gpa: std.mem.Allocator,
        boxes: []const Box,
        order: []u32,
        nodes: std.ArrayList(Node) = .empty,
        leaves: std.ArrayList([2]u32) = .empty,
        most: u32,

        const Part = struct { from: u32, to: u32, box: Box };

        fn part(b: *const Builder, from: u32, to: u32) Part {
            var box: Box = .{};
            for (b.order[from..to]) |i| box.join(b.boxes[i]);
            return .{ .from = from, .to = to, .box = box };
        }

        fn node(b: *Builder, whole: Part) !u32 {
            var parts: [4]Part = undefined;
            parts[0] = whole;
            var n: usize = 1;
            while (n < 4) {
                var pick: ?usize = null;
                for (parts[0..n], 0..) |p, i| if (p.to - p.from > b.most and (pick == null or p.box.area() > parts[pick.?].box.area())) {
                    pick = i;
                };
                const p = parts[pick orelse break];
                const middle = b.split(p);
                parts[pick.?] = b.part(p.from, middle);
                parts[n] = b.part(middle, p.to);
                n += 1;
            }
            const at: u32 = @intCast(b.nodes.items.len);
            var made: Node = .{ .lo = @splat(@splat(std.math.inf(f32))), .hi = @splat(@splat(-std.math.inf(f32))), .child = @splat(none) };
            try b.nodes.append(b.gpa, made);
            for (parts[0..n], 0..) |p, i| {
                inline for (0..3) |k| {
                    const lo: [3]f32 = p.box.lo;
                    const hi: [3]f32 = p.box.hi;
                    @as(*[4]f32, @ptrCast(&made.lo[k]))[i] = lo[k];
                    @as(*[4]f32, @ptrCast(&made.hi[k]))[i] = hi[k];
                }
                if (p.to - p.from <= b.most) {
                    made.child[i] = leaf_bit | @as(u32, @intCast(b.leaves.items.len));
                    try b.leaves.append(b.gpa, .{ p.from, p.to - p.from });
                } else made.child[i] = try b.node(p);
            }
            b.nodes.items[at] = made;
            return at;
        }

        /// Where the things of `p`, sorted, are best cut in two: least surface times things (Wald 2007).
        fn split(b: *Builder, p: Part) u32 {
            const bins = 16;
            var middles: Box = .{};
            for (b.order[p.from..p.to]) |i| middles.add(b.boxes[i].lo + b.boxes[i].hi);
            var best: struct { cost: f32, axis: usize, bin: usize } = .{ .cost = std.math.inf(f32), .axis = 0, .bin = 0 };
            const lo: [3]f32 = middles.lo;
            const hi: [3]f32 = middles.hi;
            for (0..3) |axis| {
                if (!(hi[axis] > lo[axis])) continue;
                var boxes: [bins]Box = @splat(.{});
                var counts: [bins]f32 = @splat(0);
                for (b.order[p.from..p.to]) |i| {
                    const bin = binOf(b.boxes[i], axis, lo[axis], hi[axis], bins);
                    boxes[bin].join(b.boxes[i]);
                    counts[bin] += 1;
                }
                var right: [bins]f32 = undefined;
                var box: Box = .{};
                var count: f32 = 0;
                var i: usize = bins - 1;
                while (i > 0) : (i -= 1) {
                    box.join(boxes[i]);
                    count += counts[i];
                    right[i] = if (count > 0) box.area() * count else std.math.inf(f32);
                }
                box = .{};
                count = 0;
                for (0..bins - 1) |k| {
                    box.join(boxes[k]);
                    count += counts[k];
                    const cost = if (count > 0) box.area() * count + right[k + 1] else std.math.inf(f32);
                    if (cost < best.cost) best = .{ .cost = cost, .axis = axis, .bin = k };
                }
            }
            if (best.cost == std.math.inf(f32)) return p.from + (p.to - p.from) / 2; // all in one place
            var from = p.from;
            var to = p.to;
            while (from < to) {
                if (binOf(b.boxes[b.order[from]], best.axis, lo[best.axis], hi[best.axis], bins) <= best.bin) {
                    from += 1;
                } else {
                    to -= 1;
                    std.mem.swap(u32, &b.order[from], &b.order[to]);
                }
            }
            return from;
        }

        fn binOf(box: Box, axis: usize, lo: f32, hi: f32, bins: usize) usize {
            const m: [3]f32 = box.lo + box.hi;
            return @min(bins - 1, @as(usize, @intFromFloat((m[axis] - lo) / (hi - lo) * @as(f32, @floatFromInt(bins)))));
        }
    };

    fn build(gpa: std.mem.Allocator, boxes: []const Box, most: u32) !Tree {
        const order = try gpa.alloc(u32, boxes.len);
        for (order, 0..) |*o, i| o.* = @intCast(i);
        var b: Builder = .{ .gpa = gpa, .boxes = boxes, .order = order, .most = most };
        _ = try b.node(b.part(0, @intCast(boxes.len)));
        return .{ .nodes = b.nodes.items, .leaves = b.leaves.items, .order = order };
    }

    /// Asks `ctx.leaf(index, &far)` of every leaf the ray meets before `far`, near ones first, until it says to stop.
    fn walk(t: Tree, o: V, d: V, far: *f32, ctx: anytype) void {
        const inverse = splat(1) / @select(f32, @abs(d) < splat(1e-18), splat(1e-18), d);
        var stack: [128]struct { u32, f32 } = undefined;
        stack[0] = .{ 0, 0 };
        var n: usize = 1;
        while (n > 0) {
            n -= 1;
            const at, const near = stack[n];
            if (near >= far.*) continue;
            if (at & leaf_bit != 0) {
                if (ctx.leaf(at & ~leaf_bit, far)) return;
                continue;
            }
            const node = &t.nodes[at];
            var from: F4 = @splat(0);
            var to: F4 = @splat(far.*);
            inline for (0..3) |k| {
                const a = (node.lo[k] - @as(F4, @splat(o[k]))) * @as(F4, @splat(inverse[k]));
                const b = (node.hi[k] - @as(F4, @splat(o[k]))) * @as(F4, @splat(inverse[k]));
                from = @max(from, @min(a, b));
                to = @min(to, @max(a, b));
            }
            const starts: [4]f32 = from;
            const met: [4]bool = from <= to * @as(F4, @splat(1.0000004));
            const base = n;
            for (0..4) |i| if (met[i] and node.child[i] != none) {
                // The nearest last, so that it is next.
                var k = n;
                while (k > base and stack[k - 1][1] < starts[i]) : (k -= 1) stack[k] = stack[k - 1];
                stack[k] = .{ node.child[i], starts[i] };
                n += 1;
            };
        }
    }
};

/// Four triangles: a corner and the two edges from it.
const Pack = struct { a: [3]F4, u: [3]F4, v: [3]F4, face: [4]u32 };
const Face = struct { skin: u32, uv: [3][2]f32 };

const Image = struct {
    size: [2]u32,
    texels: [][4]u8,

    fn at(m: Image, uv: [2]f32) [4]u8 {
        const x: u32 = @intFromFloat((uv[0] - @floor(uv[0])) * @as(f32, @floatFromInt(m.size[0])));
        const y: u32 = @intFromFloat((uv[1] - @floor(uv[1])) * @as(f32, @floatFromInt(m.size[1])));
        return m.texels[@min(y, m.size[1] - 1) * m.size[0] + @min(x, m.size[0] - 1)];
    }
};

const Skin = struct {
    image: ?Image,
    colour: V,
    alpha: f32,
    cutoff: f32,
    /// Both faces are there.
    open: bool,
    /// Of what it sends back, what it sends back and what it passes on.
    back: f32,
    through: V,
    glow: V,

    fn holds(s: Skin, uv: [2]f32) bool {
        if (s.cutoff <= 0) return true;
        const a: f32 = if (s.image) |m| @floatFromInt(m.at(uv)[3]) else 255;
        return a / 255 * s.alpha >= s.cutoff;
    }
    fn albedo(s: Skin, uv: [2]f32) V {
        const m = s.image orelse return s.colour;
        const t = m.at(uv);
        return s.colour * V{ linear[t[0]], linear[t[1]], linear[t[2]] };
    }
};

const linear: [256]f32 = blk: {
    @setEvalBranchQuota(100_000);
    var t: [256]f32 = undefined;
    for (&t, 0..) |*x, i| {
        const c: f32 = @as(f32, @floatFromInt(i)) / 255.0;
        x.* = if (c <= 0.04045) c / 12.92 else std.math.pow(f32, (c + 0.055) / 1.055, 2.4);
    }
    break :blk t;
};

/// One mesh, as fine as one error allows.
const Shape = struct { tree: Tree, packs: []const Pack, faces: []const Face, box: Box };

const Placed = struct {
    shape: *const Shape,
    /// The mesh's own skins.
    skins: []const Skin,
    position: V,
    /// Rows that bring the world to the mesh.
    rows: [3]V,

    fn into(p: Placed, v: V) V {
        return .{ dot(p.rows[0], v), dot(p.rows[1], v), dot(p.rows[2], v) };
    }
    /// Unit normal `n` of the mesh in the world.
    fn turned(p: Placed, n: V) V {
        return unit(p.rows[0] * splat(n[0]) + p.rows[1] * splat(n[1]) + p.rows[2] * splat(n[2]));
    }
};

pub const Hit = struct { far: f32, placed: u32 = 0, pack: u32 = 0, lane: u32 = 0, uv: [2]f32 = .{ 0, 0 }, found: bool = false };

pub const World = struct {
    scene: light.Scene,
    top: Tree,
    placed: []const Placed,
    box: Box,
    triangles: u64,

    /// `meshes` by `scene.meshes`; each instance about as fine as `error_at` metres allow where it stands: `near` within
    /// `about` and more the further off.
    pub fn init(gpa: std.mem.Allocator, io: std.Io, scene: light.Scene, meshes: []const baked.Mesh, about: Box, near: f32) !World {
        const skins = try gpa.alloc([]const Skin, meshes.len);
        for (skins, meshes) |*s, m| s.* = try skinsOf(gpa, m, scene.leaf);
        var placed: std.ArrayList(Placed) = .empty;
        var shapes: std.AutoArrayHashMapUnmanaged([2]i32, *Shape) = .empty;
        const picks = try gpa.alloc(u32, scene.instances.len);
        for (scene.instances, scene.meshes, picks) |it, mesh, *pick| {
            const b = meshes[mesh].bounds;
            const middle = @as(V, it.position) + rotate(it.rotation, .{ b[0], b[1], b[2] }) * splat(it.scale);
            const d = @max(splat(0), @max(about.lo - middle, middle - about.hi));
            const off = @max(0, @sqrt(dot(d, d)) - b[3] * it.scale);
            // A step finer or coarser is another shape: by powers of two, to share them.
            const step: i32 = @intFromFloat(@floor(@log2((near + 0.004 * off) / it.scale)));
            const got = try shapes.getOrPut(gpa, .{ @intCast(mesh), step });
            if (!got.found_existing) got.value_ptr.* = try gpa.create(Shape);
            pick.* = @intCast(got.index);
        }
        var next: std.atomic.Value(usize) = .init(0);
        var failed: std.atomic.Value(bool) = .init(false);
        try each(gpa, io, struct {
            fn run(a: std.mem.Allocator, all: []const baked.Mesh, keys: []const [2]i32, to: []const *Shape, n: *std.atomic.Value(usize), bad: *std.atomic.Value(bool)) void {
                while (true) {
                    const i = n.fetchAdd(1, .monotonic);
                    if (i >= keys.len) return;
                    to[i].* = shapeOf(a, all[@intCast(keys[i][0])], @exp2(@as(f32, @floatFromInt(keys[i][1])))) catch {
                        bad.store(true, .monotonic);
                        return;
                    };
                }
            }
        }.run, .{ gpa, meshes, shapes.keys(), shapes.values(), &next, &failed });
        if (failed.load(.monotonic)) return error.OutOfMemory;

        var boxes: std.ArrayList(Box) = .empty;
        var all: Box = .{};
        var triangles: u64 = 0;
        for (scene.instances, scene.meshes, picks) |it, mesh, pick| {
            const shape = shapes.values()[pick];
            if (shape.packs.len == 0) continue;
            const q = it.rotation;
            const back = splat(1 / it.scale);
            const p: Placed = .{ .shape = shape, .skins = skins[mesh], .position = it.position, .rows = .{ rotate(q, .{ 1, 0, 0 }) * back, rotate(q, .{ 0, 1, 0 }) * back, rotate(q, .{ 0, 0, 1 }) * back } };
            var box: Box = .{};
            for (0..8) |k| {
                const corner: V = @select(f32, @Vector(3, bool){ k & 1 != 0, k & 2 != 0, k & 4 != 0 }, shape.box.hi, shape.box.lo);
                box.add(@as(V, it.position) + rotate(q, corner) * splat(it.scale));
            }
            all.join(box);
            triangles += shape.faces.len;
            try placed.append(gpa, p);
            try boxes.append(gpa, box);
        }
        if (placed.items.len == 0) return error.EmptyScene;
        return .{ .scene = scene, .top = try .build(gpa, boxes.items, 1), .placed = placed.items, .box = all, .triangles = triangles };
    }

    /// Asks `ctx.triangle(a, b, c)` of every triangle in the world.
    pub fn triangles3(w: *const World, which: usize, ctx: anytype) void {
        const p = w.placed[which];
        const size2 = 1 / dot(p.rows[0], p.rows[0]);
        for (p.shape.packs) |k| for (0..4) |i| {
            if (k.face[i] == Tree.none) continue;
            var c: [3]V = undefined;
            inline for (.{ k.a, k.u, k.v }, 0..) |from, j| {
                const l = V{ @as([4]f32, from[0])[i], @as([4]f32, from[1])[i], @as([4]f32, from[2])[i] };
                c[j] = (p.rows[0] * splat(l[0]) + p.rows[1] * splat(l[1]) + p.rows[2] * splat(l[2])) * splat(size2);
            }
            const a = p.position + c[0];
            ctx.triangle(a, a + c[1], a + c[2]);
        };
    }

    fn Walker(comptime any: bool) type {
        return struct {
            w: *const World,
            o: V,
            d: V,
            hit: *Hit,

            fn leaf(s: *const @This(), index: u32, far: *f32) bool {
                const range = s.w.top.leaves[index];
                for (s.w.top.order[range[0]..][0..range[1]]) |i| {
                    const p = &s.w.placed[i];
                    const in: Inner = .{ .p = p, .which = i, .o = p.into(s.o - p.position), .d = p.into(s.d), .hit = s.hit };
                    p.shape.tree.walk(in.o, in.d, far, &in);
                    if (any and s.hit.found) return true;
                }
                return false;
            }

            const Inner = struct {
                p: *const Placed,
                which: u32,
                o: V,
                d: V,
                hit: *Hit,

                /// Möller and Trumbore 1997, four at once.
                fn leaf(s: *const @This(), index: u32, far: *f32) bool {
                    const k = &s.p.shape.packs[index];
                    const d = wide(s.d);
                    const pv = cross4(d, k.v);
                    const det = dot4(k.u, pv);
                    const tv = [3]F4{ wide(s.o)[0] - k.a[0], wide(s.o)[1] - k.a[1], wide(s.o)[2] - k.a[2] };
                    const inverse = @as(F4, @splat(1)) / det;
                    const u = dot4(tv, pv) * inverse;
                    const qv = cross4(tv, k.u);
                    const v = dot4(d, qv) * inverse;
                    const t = dot4(k.v, qv) * inverse;
                    const zero: F4 = @splat(0);
                    const ok = @intFromBool(u >= zero) & @intFromBool(v >= zero) & @intFromBool(u + v <= @as(F4, @splat(1))) & @intFromBool(t > zero) & @intFromBool(t < @as(F4, @splat(far.*))) & @intFromBool(det != zero);
                    if (@reduce(.Or, ok) == 0) return false;
                    const oks: [4]u1 = ok;
                    const ts: [4]f32 = t;
                    for (0..4) |i| if (oks[i] == 1 and ts[i] < far.* and k.face[i] != Tree.none) {
                        const at = [2]f32{ @as([4]f32, u)[i], @as([4]f32, v)[i] };
                        const face = &s.p.shape.faces[k.face[i]];
                        const skin = &s.p.skins[face.skin];
                        if (skin.cutoff > 0 and !skin.holds(between(face.uv, at))) continue;
                        far.* = ts[i];
                        s.hit.* = .{ .far = ts[i], .placed = s.which, .pack = index, .lane = @intCast(i), .uv = at, .found = true };
                        if (any) return true;
                    };
                    return false;
                }
            };
        };
    }

    pub fn nearest(w: *const World, o: V, d: V) Hit {
        var far = std.math.inf(f32);
        var hit: Hit = .{ .far = far };
        w.top.walk(o, d, &far, &Walker(false){ .w = w, .o = o, .d = d, .hit = &hit });
        return hit;
    }

    pub fn blocked(w: *const World, o: V, d: V, to: f32) bool {
        var far = to;
        var hit: Hit = .{ .far = far };
        w.top.walk(o, d, &far, &Walker(true){ .w = w, .o = o, .d = d, .hit = &hit });
        return hit.found;
    }

    pub const Seen = struct { light: V, inside: bool = false };

    /// The radiance that comes to `from` along `way`, but for the sun's own; `inside` if the back of something solid is what
    /// it sees.
    /// With `known`, all but the last leg of a path is taken from that.
    pub fn seen(w: *const World, from: V, way: V, random: *Random, known: ?*const light.Light) Seen {
        var o = from;
        var d = way;
        var kept: V = splat(1);
        var sum: V = @splat(0);
        for (0..most_bounces) |bounce| {
            const hit = w.nearest(o, d);
            if (!hit.found) return .{ .light = sum + kept * w.sky(d) };
            const p = &w.placed[hit.placed];
            const k = &p.shape.packs[hit.pack];
            const face = &p.shape.faces[k.face[hit.lane]];
            const skin = &p.skins[face.skin];
            var n = p.turned(cross(lane(k.u, hit.lane), lane(k.v, hit.lane)));
            const at = o + d * splat(hit.far);
            if (dot(n, d) > 0) {
                if (!skin.open) return .{ .light = sum, .inside = bounce == 0 };
                n = -n;
            }
            sum += kept * skin.glow;
            const colour = skin.albedo(between(face.uv, hit.uv));
            const back = colour * splat(skin.back);
            const through = colour * skin.through;
            // Off the surface, by more the farther from the middle of the world the numbers are.
            const off = splat(1e-4 + 2e-6 * @reduce(.Max, @abs(at)));
            sum += kept * (w.direct(at, n, off) * back + if (@reduce(.Max, through) > 0) w.direct(at, -n, off) * through else splat(0));
            if (known) |l| if (l.on(at, n)) |front| {
                const behind = if (@reduce(.Max, through) > 0) l.on(at, -n) orelse front else splat(0);
                return .{ .light = sum + kept * (front * back + behind * through) / splat(std.math.pi) };
            };
            const share = greatest(back) / @max(greatest(back) + greatest(through), 1e-9);
            const on = random.next() >= share;
            kept *= if (on) through / splat(1 - share) else back / splat(@max(share, 1e-9));
            if (on) n = -n;
            // What carries little light goes on seldom, and then for the rest of its kind.
            const most = @min(4 * greatest(kept), 1);
            if (random.next() >= most) return .{ .light = sum };
            kept /= splat(most);
            d = matt(n, random.next(), random.next());
            o = at + n * off;
        }
        return .{ .light = sum };
    }

    /// The sun's and the lamps' irradiance over pi, on a face at `at` turned to `n`.
    fn direct(w: *const World, at: V, n: V, off: V) V {
        const s = &w.scene;
        const o = at + n * off;
        var sum: V = @splat(0);
        const cos = dot(n, s.lit.sun);
        if (cos > 0 and !w.blocked(o, s.lit.sun, std.math.inf(f32))) sum += @as(V, s.sun) * splat(cos);
        for (s.lamps) |l| {
            // As shaders/lamps.slang has it.
            const way = @as(V, l.position) - o;
            const d2 = dot(way, way);
            const share = d2 / (l.reach * l.reach);
            if (share >= 1) continue;
            const far = @sqrt(@max(d2, 1e-10));
            const to = way / splat(far);
            const facing = dot(n, to);
            if (facing <= 0) continue;
            const ahead = -dot(to, l.facing);
            const shines = if (l.spread < -1) 1 else @max(ahead, 0) * smoothstep(l.spread, l.spread + 0.2 * (1 - l.spread), ahead);
            if (shines <= 0 or w.blocked(o, to, far)) continue;
            const end = 1 - share * share;
            sum += @as(V, l.light) * splat(facing * shines * end * end / (d2 + l.radius * l.radius));
        }
        return sum / splat(std.math.pi);
    }

    fn sky(w: *const World, d: V) V {
        const size = light.sky_size;
        const x = std.math.atan2(d[2], d[0]) / std.math.tau;
        const y = std.math.acos(std.math.clamp(d[1], -1, 1)) / std.math.pi;
        const i: u32 = @intFromFloat((x - @floor(x)) * size[0]);
        const j: u32 = @intFromFloat(y * size[1]);
        return w.scene.sky[@min(j, size[1] - 1) * size[0] + @min(i, size[0] - 1)];
    }
};

/// Light through a dozen of the palest surfaces is all but gone.
const most_bounces = 12;

pub const Random = struct {
    state: u64,

    pub fn next(r: *Random) f32 {
        // SplitMix64 (Steele et al. 2014).
        r.state +%= 0x9e3779b97f4a7c15;
        var z = r.state;
        z = (z ^ z >> 30) *% 0xbf58476d1ce4e5b9;
        z = (z ^ z >> 27) *% 0x94d049bb133111eb;
        return @as(f32, @floatFromInt((z ^ z >> 31) >> 40)) / (1 << 24);
    }
};

/// Runs `f` with `args` on all cores but two, which are left for the rest of the machine.
pub fn each(gpa: std.mem.Allocator, _: std.Io, comptime f: anytype, args: anytype) !void {
    const threads = try gpa.alloc(std.Thread, (std.Thread.getCpuCount() catch 1) -| 3);
    defer gpa.free(threads);
    for (threads) |*t| t.* = try std.Thread.spawn(.{ .stack_size = 16 << 20 }, f, args);
    @call(.auto, f, args);
    for (threads) |t| t.join();
}

fn skinsOf(gpa: std.mem.Allocator, m: baked.Mesh, leaf: [3]f32) ![]const Skin {
    const skins = try gpa.alloc(Skin, m.materials.len);
    for (skins, m.materials) |*s, x| {
        const is_leaf = x.two_sided == 1 and x.alpha_cutoff != 0;
        const f = x.base_color_factor;
        s.* = .{
            .image = if (x.base_color_texture == baked.no_texture) null else try imageOf(gpa, m, x.base_color_texture),
            .colour = V{ f[0], f[1], f[2] } * if (is_leaf) @as(V, leaf) else splat(1),
            .alpha = f[3],
            .cutoff = x.alpha_cutoff,
            .open = x.two_sided != 0,
            .back = if (x.two_sided == 2) 0.5 else 1,
            .through = if (is_leaf) @as(V, x.through) * splat(baked.Material.usually_through) else if (x.two_sided == 2) splat(0.5) else x.finish.through,
            .glow = @as(V, x.finish.glow) / splat(light.unit),
        };
    }
    return skins;
}

/// Texture `t` at 256 texels a side or fewer: what bounces does not show more.
fn imageOf(gpa: std.mem.Allocator, m: baked.Mesh, t: u32) !Image {
    const x = m.textures[t];
    var level: u32 = 0;
    while (@max(x.levelSize(level)[0], x.levelSize(level)[1]) > 256) level += 1;
    const size = x.levelSize(level);
    const texels = try gpa.alloc([4]u8, @as(usize, size[0]) * size[1]);
    const data = m.textureLevel(t, level);
    if (x.format.compressed()) baked.decodeLevel(x.format, data, size[0], size[1], std.mem.sliceAsBytes(texels)) else @memcpy(std.mem.sliceAsBytes(texels), data);
    return .{ .size = size, .texels = texels };
}

/// The clusters of `m` that stand for all of it with an error of `most` in mesh units.
fn shapeOf(gpa: std.mem.Allocator, m: baked.Mesh, most: f32) !Shape {
    var faces: std.ArrayList(Face) = .empty;
    var corners: std.ArrayList([3]V) = .empty;
    defer corners.deinit(gpa);
    var all: Box = .{};
    for (m.clusters) |c| {
        if (c.parent_error <= most or c.self_error > most) continue;
        for (0..c.triangleCount()) |t| {
            var at: [3]V = undefined;
            var face: Face = .{ .skin = c.material(), .uv = undefined };
            for (&at, &face.uv, 0..) |*p, *uv, k| {
                const v = m.vertices[m.indices[c.index_offset + t * 3 + k]];
                p.* = v.position;
                uv.* = .{ v.u, v.v };
                all.add(p.*);
            }
            try faces.append(gpa, face);
            try corners.append(gpa, at);
        }
    }
    if (faces.items.len == 0) return .{ .tree = undefined, .packs = &.{}, .faces = &.{}, .box = .{} };
    const boxes = try gpa.alloc(Box, corners.items.len);
    defer gpa.free(boxes);
    for (boxes, corners.items) |*b, c| {
        b.* = .{};
        for (c) |p| b.add(p);
    }
    const tree: Tree = try .build(gpa, boxes, 4);
    const packs = try gpa.alloc(Pack, tree.leaves.len);
    for (packs, tree.leaves) |*k, range| {
        k.* = .{ .a = @splat(@splat(0)), .u = @splat(@splat(0)), .v = @splat(@splat(0)), .face = @splat(Tree.none) };
        for (tree.order[range[0]..][0..range[1]], 0..) |i, l| {
            const c = corners.items[i];
            k.face[l] = i;
            inline for (.{ &k.a, &k.u, &k.v }, .{ c[0], c[1] - c[0], c[2] - c[0] }) |to, x| {
                const from: [3]f32 = x;
                for (to, from) |*row, y| @as(*[4]f32, @ptrCast(row))[l] = y;
            }
        }
    }
    return .{ .tree = tree, .packs = packs, .faces = faces.items, .box = all };
}

fn between(uv: [3][2]f32, at: [2]f32) [2]f32 {
    const w = 1 - at[0] - at[1];
    return .{ uv[0][0] * w + uv[1][0] * at[0] + uv[2][0] * at[1], uv[0][1] * w + uv[1][1] * at[0] + uv[2][1] * at[1] };
}

fn lane(x: [3]F4, i: usize) V {
    return .{ @as([4]f32, x[0])[i], @as([4]f32, x[1])[i], @as([4]f32, x[2])[i] };
}

fn wide(v: V) [3]F4 {
    return .{ @splat(v[0]), @splat(v[1]), @splat(v[2]) };
}

fn cross4(a: [3]F4, b: [3]F4) [3]F4 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

fn dot4(a: [3]F4, b: [3]F4) F4 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

/// A way about `n`, likelier the nearer to it, as a matt surface sends light.
fn matt(n: V, a: f32, b: f32) V {
    const z = 1 - 2 * a;
    const r = @sqrt(@max(0, 1 - z * z));
    const v = n + V{ r * @cos(std.math.tau * b), r * @sin(std.math.tau * b), z } * splat(0.9999);
    return unit(v);
}

fn greatest(v: V) f32 {
    return @reduce(.Max, v);
}

fn smoothstep(a: f32, b: f32, x: f32) f32 {
    const t = std.math.clamp((x - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

pub fn splat(x: f32) V {
    return @splat(x);
}

pub fn dot(a: V, b: V) f32 {
    return @reduce(.Add, a * b);
}

pub fn cross(a: V, b: V) V {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

pub fn unit(v: V) V {
    return v / splat(@max(@sqrt(dot(v, v)), 1e-20));
}

fn rotate(q: [4]f32, v: V) V {
    const u = V{ q[0], q[1], q[2] };
    const t = cross(u, v) * splat(2);
    return v + t * splat(q[3]) + cross(u, t);
}
