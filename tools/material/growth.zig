//! What grows on stone, bark and soil: crusts of lichen and cushions of moss, over any surface and in place. Rock, roofs,
//! logs and trunks all wear them.

const std = @import("std");
const kit = @import("material.zig");
const Maker = kit.Maker;
const Field = kit.Field;
const Surface = kit.Surface;
const Color = kit.Color;
const smooth = kit.smooth;
const mix = kit.mix;
const shade = kit.shade;

/// One kind of lichen. A rock has several: call `crust` once for each, the oldest first.
pub const Crust = struct {
    /// Patches on each square metre, and how many metres the largest is across.
    density: f32,
    size: f32,
    /// As in `PatchShape`.
    smallest: f32 = 0.15,
    fine: f32 = 2,
    where: ?Field = null,
    /// From the darkest patch to the lightest, and at their rims.
    colors: [2]Color,
    rim: Color,
    /// Metres: how wide the rim is, how far the crust stands up, and how large the grains are it splits into.
    edge: f32 = 0.0015,
    rise: f32 = 0.001,
    grain: f32 = 0.002,
    /// 0 for a smooth skin, 1 for grains with deep cracks between them.
    split: f32 = 0.2,
    /// How far its outline strays from round.
    wander: f32 = 1,
    /// The share of it that has fallen off again, in flakes.
    gone: f32 = 0,
    seed: u32,
};

pub fn crust(made: Maker, on: Surface, c: Crust) !void {
    // A recipe grows many, and what one is worked out from is of no use to the next.
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    var m = made;
    m.gpa = scratch.allocator();

    const wave = 0.22 * c.size + 0.004;
    const across = try m.noise(.{ .size = .{ wave, wave }, .seed = c.seed +% 1, .octaves = 3, .gain = 0.45 });
    const down = try m.noise(.{ .size = .{ wave, wave }, .seed = c.seed +% 2, .octaves = 3, .gain = 0.45 });
    const stray = 0.16 * c.wander * wave;
    const patch = try m.patches(.{ .density = c.density, .size = .{ c.size, c.size }, .smallest = c.smallest, .fine = c.fine, .where = c.where, .bend = .{ .x = try m.scale(across, stray), .y = try m.scale(down, stray) }, .seed = c.seed });
    const fine = try m.noise(.{ .size = .{ 1.8 * c.grain, 1.8 * c.grain }, .seed = c.seed +% 3, .octaves = 3, .gain = 0.8 });
    const lump = try m.noise(.{ .size = .{ 3 * c.grain, 3 * c.grain }, .seed = c.seed +% 4, .octaves = 3, .gain = 0.6 });
    const other = try m.noise(.{ .size = .{ 3 * c.grain, 3 * c.grain }, .seed = c.seed +% 5, .octaves = 3, .gain = 0.6 });
    const grains = try m.cells(.{ .size = .{ c.grain, c.grain }, .seed = c.seed +% 6, .bend = .{ .x = try m.scale(lump, 0.5 * c.grain), .y = try m.scale(other, 0.5 * c.grain) } });
    // Flakes fall in patches of their own, with ragged edges.
    const kept = try m.field();
    @memset(kept, 1);
    if (c.gone > 0) {
        const hold = try m.noise(.{ .size = .{ 0.32 * c.size, 0.24 * c.size }, .seed = c.seed +% 7, .octaves = 3, .gain = 0.55 });
        for (hold, fine) |*h, f| h.* += 0.15 * f;
        for (kept, try m.ranked(hold)) |*k, share| k.* = share - c.gone;
    }

    for (patch.inside, patch.id, patch.half, kept, across, fine, lump, grains.inside, grains.id, 0..) |inside, id, half, left, a, f, l, in, own, i| {
        const cover = smooth(-0.0004, 0.0006, inside) * smooth(-0.04, 0.04, left);
        if (cover == 0) continue;
        // Not every one is growing at its rim, nor all round it: here a hair's breadth, there a broad pale seam.
        const grows = @mod(id * 17, 1) + 0.35 * a + 0.12 * l;
        const wide = c.edge * (0.35 + 2.1 * smooth(0.1, 1.3, grows));
        const rim = @max(smooth(wide, 0.2 * wide, inside) * smooth(0.05, 1.1, grows), 0.6 * smooth(0.16, 0.07, left));
        // The old middle is thick and has dried into pieces.
        const old = smooth(0.12, 0.8, inside / half);
        const split = c.split * (0.55 + 1.3 * old);
        const piece = smooth(0, 0.35, in);
        // It grows outwards year by year, which leaves faint rings.
        const ring = 0.10 * @sin(std.math.tau * inside / (0.0045 + 0.004 * id)) * smooth(0.02, 0.004, inside);
        var color = shade(mix(c.colors[0], c.colors[1], 0.15 + 0.7 * id + 0.12 * a + 0.10 * f), 1 + ring);
        color = mix(color, c.rim, 0.85 * rim);
        color = shade(color, (1 + 0.10 * f + split * (0.7 * (own - 0.5) + 0.35 * l)) * (1 - @min(0.85, 1.4 * split * (1 - piece) * (1 - rim))));
        const body = (0.5 + 0.7 * old + 0.25 * rim) * smooth(0, 1, inside / wide);
        const grainy = split * (0.6 * piece * (0.3 + own) + 0.35 * std.math.clamp(l, -1.5, 1.5));
        on.height[i] += cover * c.rise * (body + grainy);
        on.color[i] = mix(on.color[i], color, 0.96 * cover);
        on.roughness[i] = kit.lerp(on.roughness[i], 0.93, cover);
    }
}

/// Lichen that never closes to a skin: round crumbs of it of all sizes, single at its edges, run together and heaped where it
/// thrives.
pub const Crumbs = struct {
    /// The share of each place it covers, 0 to 1.
    where: Field,
    /// Metres across its heaps, the largest crumb and the smallest, and how far the heaps stand up.
    heap: f32 = 0.05,
    large: f32 = 0.012,
    small: f32 = 0.0016,
    rise: f32 = 0.002,
    /// From the darkest to the lightest.
    colors: [2]Color,
    seed: u32,
};

pub fn crumbs(made: Maker, on: Surface, c: Crumbs) !void {
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    var m = made;
    m.gpa = scratch.allocator();

    const thrives = try m.ranked(try m.noise(.{ .size = .{ c.heap, 0.8 * c.heap }, .seed = c.seed +% 1, .octaves = 5, .gain = 0.72 }));
    // How far within a heap a place is, below 0 outside.
    for (thrives, c.where) |*t, w| t.* += w - 1;
    const lump = try m.noise(.{ .size = .{ 0.4 * c.large, 0.4 * c.large }, .seed = c.seed +% 2, .octaves = 4, .gain = 0.7 });
    const tone = try m.noise(.{ .size = .{ 2 * c.heap, 2 * c.heap }, .seed = c.seed +% 3, .octaves = 5, .gain = 0.6 });
    const bed = try m.blur(on.height, 0.25 * c.large);
    const chance = try m.field();
    var size = c.small;
    var seed = c.seed +% 10;
    while (size <= c.large) : (size *= 1.8) {
        // The small ones stand farther out, and here and there alone.
        const part = @log(size / c.small) / @log(c.large / c.small);
        for (chance, thrives, c.where) |*o, t, w| o.* = @max(smooth(-0.06 + 0.12 * part, 0.10 + 0.16 * part, t), 0.05 * (1 - part) * smooth(0, 0.2, w));
        m.scatter(.{ .density = 3.2 / (size * size), .size = .{ size, 0.9 * size }, .smallest = 0.5, .fine = 1.4, .where = chance, .seed = seed }, Crumb{ .on = on, .c = c, .bed = bed, .within = thrives, .lump = lump, .tone = tone });
        seed +%= 1;
    }
}

const Crumb = struct {
    on: Surface,
    c: Crumbs,
    bed: Field,
    within: Field,
    lump: Field,
    tone: Field,

    pub fn draw(k: Crumb, at: kit.Spot) void {
        const i = at.texel;
        const far = at.x * at.x + at.y * at.y + 0.16 * k.lump[i];
        if (far >= 1) return;
        const dome = @sqrt(1 - @max(far, 0));
        const high = k.bed[i] + k.c.rise * smooth(0, 0.5, k.within[at.middle]) + at.half[0] * (0.2 + 0.45 * at.random[0]) * dome;
        if (high <= k.on.height[i]) return;
        k.on.height[i] = high;
        const light = std.math.clamp(0.28 + 0.55 * at.random[1] + 0.22 * k.tone[i] + 0.35 * (dome - 0.6), 0, 1.2);
        k.on.color[i] = shade(mix(k.c.colors[0], k.c.colors[1], light), 0.62 + 0.38 * dome + 0.05 * k.lump[i]);
        k.on.roughness[i] = 0.90;
    }
};

/// Cushions of moss.
pub const Moss = struct {
    /// The chance, 0 to 1, that a cushion settles there.
    where: Field,
    /// Metres the largest cushion is across, and how far it stands up.
    size: f32 = 0.22,
    rise: f32 = 0.018,
    seed: u32,
};

pub fn moss(made: Maker, on: Surface, c: Moss) !void {
    var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch.deinit();
    var m = made;
    m.gpa = scratch.allocator();

    const across = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = c.seed +% 1, .octaves = 4, .gain = 0.6 });
    const down = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = c.seed +% 2, .octaves = 4, .gain = 0.6 });
    const patch = try m.patches(.{ .density = 5.3 / (c.size * c.size), .size = .{ 1.09 * c.size, 0.91 * c.size }, .fine = 1.7, .where = c.where, .bend = .{ .x = try m.scale(across, 0.06 * c.size), .y = try m.scale(down, 0.06 * c.size) }, .seed = c.seed });
    const tufts = try m.cells(.{ .size = .{ 0.0085, 0.0085 }, .seed = c.seed +% 3, .bend = .{ .x = try m.scale(across, 0.0022), .y = try m.scale(down, 0.0022) } });
    const shoots = try m.cells(.{ .size = .{ 0.0026, 0.0026 }, .seed = c.seed +% 4, .bend = .{ .x = try m.scale(down, 0.0007), .y = try m.scale(across, 0.0007) } });
    const clump = try m.noise(.{ .size = .{ 0.022, 0.022 }, .seed = c.seed +% 5, .octaves = 3, .gain = 0.6 });
    const fine = try m.noise(.{ .size = .{ 0.003, 0.003 }, .seed = c.seed +% 6, .octaves = 2, .gain = 0.8 });
    const dry = try m.noise(.{ .size = .{ 0.05, 0.05 }, .seed = c.seed +% 7, .octaves = 4, .gain = 0.6 });
    const bed = try m.blur(on.height, 0.010);

    for (patch.inside, patch.id, tufts.inside, tufts.id, shoots.inside, shoots.id, clump, fine, dry, bed, 0..) |inside, id, ti, tid, si, sid, l, f, d, under, i| {
        if (inside <= 0) continue;
        const tuft = @sqrt(smooth(0, 0.7, ti)) * (0.4 + tid);
        const shoot = smooth(0, 0.55, si);
        const swell = 1 - @exp(-inside / (0.1 * c.size));
        const top = under + c.rise * swell * (0.75 + 0.5 * id) + 0.0030 * tuft * smooth(0, 0.01, inside) + 0.0013 * shoot * (0.4 + sid) + 0.0018 * l - 0.004;
        // Leaves and stones that stand above a cushion stick out of it.
        const cover = smooth(-0.0008, 0.0012, top - on.height[i]);
        const light = 0.15 + 0.40 * tuft + 0.30 * shoot * sid + 0.10 * l + 0.05 * f;
        var color = mix(.{ 0.012, 0.016, 0.005 }, mix(.{ 0.085, 0.098, 0.016 }, .{ 0.165, 0.160, 0.034 }, id), light);
        color = mix(color, color * Color{ 1.5, 0.85, 0.7 }, 0.6 * smooth(0.9, 2, d + 0.5 * (1 - swell)));
        on.height[i] = kit.lerp(on.height[i], @max(top, on.height[i]), cover);
        on.color[i] = mix(on.color[i], color, cover);
        on.roughness[i] = kit.lerp(on.roughness[i], 0.92, cover);
    }
}
