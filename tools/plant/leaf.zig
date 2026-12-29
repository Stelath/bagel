//! Leaves: a shape by a few numbers, the image of it by age, and the bent sheet that carries it. The sheet follows the
//! outline roughly and the image cuts the rest, so lobes and teeth are as sharp as the image and cost no triangles.
//! After the squirrel example's oak leaves and the outlines of ProcThreeTree's leaf-design.js
//! (licenses/ProcThreeTree.txt).

const std = @import("std");
const material = @import("material");
const plant = @import("plant.zig");
const V = plant.V;
const Color = material.Color;
const splat = plant.splat;
const smooth = material.smooth;
const mix = material.mix;
const shade = material.shade;
const lerp = std.math.lerp;
const pow = std.math.pow;

/// How old a leaf looks. Linear colours.
pub const Tone = struct {
    young: Color = .{ 0.040, 0.100, 0.036 },
    old: Color = .{ 0.060, 0.135, 0.048 },
    vein: Color = .{ 0.150, 0.200, 0.065 },
    edge: Color = .{ 0.110, 0.080, 0.022 },
    /// How far in from the edge that colour goes, a share of its length, and how much of it is spotted, 0 to 1.
    dry: f32 = 0.008,
    spots: f32 = 0.05,
};

/// Lengths are shares of the leaf's own, stalk and all.
pub const Shape = struct {
    /// Metres the leaf is that the image is of. Its size on a plant is `Plant.leaf`'s.
    long: f32 = 0.1,
    /// Texels a side of the image, which holds several leaves side by side.
    texels: u32 = 2048,
    /// Its width, where that is from 0 at the foot of its blade to 1 at the tip, and how blunt it is there: 0.5 round, 1 a
    /// straight point, 1.5 drawn out.
    wide: f32 = 0.5,
    widest: f32 = 0.45,
    foot: f32 = 0.6,
    tip: f32 = 0.8,
    /// The last of its blade that is a tip drawn out thin, and how far its two sides hang down past where the stalk meets it.
    drawn: f32 = 0,
    heart: f32 = 0,
    /// Within reach of an eye it is a thin rod of its own, from the twig to the blade.
    stalk: f32 = 0.12,
    /// Degrees that its stalk turns the blade's face from level towards the light, on the mean and how much they spread, for a
    /// `long` leaf that hangs where its twig puts it: null. Hornbeam 13 and 10, beech 18 and 15, sessile oak 28 and 19,
    /// pedunculate oak 35 and 19, sycamore 34 and 17, birch 56 and 20, ivy 58 and 19 (the leaf angles of 138 species that
    /// Chianucci et al. measured in 2018).
    tilt: ?[2]f32 = null,
    /// Lobes on each side and how deep between them, and as much for teeth.
    lobes: f32 = 0,
    cut: f32 = 0.6,
    /// Of more teeth than veins each vein ends in a large one, with the others small between them.
    teeth: f32 = 0,
    bite: f32 = 0.06,
    /// For a round blade: so many scallops all round its edge, `bite` deep; odd, for the stalk to come in between two. Its veins fan
    /// out from the stalk, one to every second scallop, and fork half way. Not with `lobes`, `teeth` or `ribbed`.
    scallops: f32 = 0,
    /// The holes insects leave in the worst of them, as a share of eight: no two leaves of the image have as many.
    eaten: f32 = 0.5,
    /// Veins on each side and the radians they leave the rib at.
    veins: f32 = 7,
    slant: f32 = 0.85,
    /// How high the blade swells between two of them, of its length.
    pleat: f32 = 0.004,
    /// A conifer's shoot in place of a blade: how many needles it has on each side, `wide` from tip to tip, and how thick
    /// one is. They stand round the shoot, so cross two sheets for one. The stalk is the shoot, and is as its `vein`.
    /// Under two thirds of the sheet covered, `needles` times `needle`, a tree of them is seen through from afar.
    needles: f32 = 0,
    needle: f32 = 0.008,
    /// For a shoot looked at from near by: so many needles all round it, each of them drawn, those over and under it swept to its sides.
    /// The image gives them their colours alone, and one leaf is the whole shoot.
    round: u32 = 0,
    /// How much of their way down and up those under and over such a shoot keep: a spruce's or a fir's lie flat, as here, a pine's
    /// stand all round, 1 and 1.
    swept: [2]f32 = .{ 0.35, 0.2 },
    /// Side shoots on each side, for a sheet that is a whole flat spray, `wide` from the tip of one to another's.
    shoots: u32 = 0,
    /// Its sides up from the rib; radians it bends down from foot to tip and from side to side; how far it is wrung; how wavy.
    fold: f32 = 0.2,
    curl: f32 = 0.5,
    roll: f32 = -0.3,
    twist: f32 = 0,
    wave: f32 = 0.02,
    /// How far each differs from that, 0 for a drawn leaf.
    stray: f32 = 1,
    rows: u32 = 4,
    across: u32 = 2,
    /// For a leaf looked at from near by: so many rows from one side vein to the next in place of `rows`. They run along the veins
    /// and rise between them by `pleat`, so that it folds where a leaf does, and its teeth go on below the lowest vein to the stalk.
    ribbed: u32 = 0,
    /// Rows by which one out of reach follows its own outline, two cells across and with its stalk, for a tree that one stands under: from
    /// 4, and two for each lobe. 0 for the four triangles of a kite.
    outline: u32 = 0,
    /// It has fallen, and is lit as the ground it lies on (`baked.Made`).
    lying: bool = false,
    /// How much broader one is than the next, a share of its width.
    varied: f32 = 0,
    tones: []const Tone = &.{.{}},
    /// The light it lets through for each part it sends back. By the green leaves measured for ANGERS (2003) and LOPEX93, whose
    /// medians are 1.24, 1.14, 0.01 and 0.84, 0.92, 0.04. `dead` for one that is dry from the start. Null for 1, 1, 0.03, and for a
    /// tenth where they are needles, which are thick.
    through: ?Color = null,
    /// Its lower side beside the upper, `Finish.under`: a broad leaf's of the woods by eye, paler and with the
    /// ribs. 1 for a leaf that is the same on both. More blue than this turns a dead leaf's pink.
    under: [4]f32 = .{ 2, 1.55, 1.5, 1.5 },
    /// What it goes through as it dies (`Plant.wilt`), from the first yellow to the last brown, in the image beside `tones`.
    fading: []const Tone = &.{},
    /// Its wax's: scans of hazel have 0.7, of green oak and of dry leaves 0.75 to 0.8; ivy is about the smoothest.
    roughness: f32 = 0.6,

    /// Half the blade's width at `x` along the leaf, lobes and teeth left out.
    fn half(s: Shape, x: f32) f32 {
        const t = (x - s.stalk) / (1 - s.stalk);
        if (t <= 0 or t >= 1) return 0;
        const b = @min(t / (1 - s.drawn), 1);
        const q = if (b < s.widest) b / s.widest else (1 - b) / (1 - s.widest);
        const body = 0.5 * s.wide * pow(f32, 1 - pow(f32, 1 - q, 2.0), if (b < s.widest) s.foot else s.tip);
        if (s.drawn == 0 or b < s.widest) return body;
        // The tip grows out of the body with no corner between them.
        const tip = 0.03 * @min((1 - t) / s.drawn, 1);
        const blend = @min(@as(f32, if (s.ribbed > 0) 0.03 else 0.08), 1.5 * (1 - t));
        const near = @max(blend - @abs(body - tip), 0);
        return @max(body, tip) + 0.25 * near * near / blend;
    }

    /// Whether it has a stalk to draw, which the image then has a wide strip for. The blade needs a corner on its rib to hang
    /// it on, so an even number of cells across.
    fn rod(s: Shape) bool {
        return s.stalk > 0.03 and s.needles == 0 and s.across % 2 == 0;
    }

    /// Where along the blade the vein that comes past there leaves the rib, 0 at its foot and 1 at its tip. They bow forward on
    /// their way out, steeper on the one leaf and side than on the other.
    fn vein(s: Shape, x: f32, y: f32, odd: f32) f32 {
        const slant = s.slant + 0.1 * @min(s.stray, 1) * @sin(2.3 * odd + @as(f32, if (y < 0) 1.9 else 0));
        return @min((x - s.stalk - (@abs(y) + 0.25 * y * y / s.wide) / @tan(slant)) / (1 - s.stalk), 1);
    }

    /// Which of the branches out of the lowest vein's lower side comes past there: they bend forward to the edge.
    fn branch(s: Shape, x: f32, y: f32, odd: f32) f32 {
        const up = x - s.stalk;
        const below = @abs(y) * @cos(s.slant) - up * @sin(s.slant);
        const apart = (1 - s.stalk) / (if (s.lobes > 0) s.lobes else s.veins) * @sin(s.slant) * 1.05;
        return (up * @cos(s.slant) + @abs(y) * @sin(s.slant) - below * (1.1 + 4 * below)) / apart + 0.2 * odd;
    }

    /// Where on the smooth blade to look for a place on the scalloped one: further out, the more so between two scallops.
    fn scalloped(s: Shape, x: f32, y: f32, odd: f32) [2]f32 {
        const middle = 0.5 * (1 + s.stalk);
        // 0 at the tip, 1 at the stalk.
        const turn = std.math.atan2(@abs(y), x - middle) / std.math.pi;
        const at = 0.5 * s.scallops * turn + 0.5 + 0.06 * @sin(9 * turn + odd);
        // 1 between two, 0 on the middle of one.
        const between = 1 - 2 * @abs(at - @round(at));
        const deep = 0.85 + 0.25 * @sin(5.3 * @round(at) + odd + std.math.sign(y));
        const by = 1 + s.bite * deep * (1 - @sqrt(@max(1 - between * between, 0)));
        return .{ middle + (x - middle) * by, y * by };
    }

    /// How far in from the leaf's edge, across it, less than 0 outside; `odd` for no two alike.
    fn inside(s: Shape, along: f32, over: f32, odd: f32) f32 {
        const x, const y = if (s.scallops > 0) s.scalloped(along, over, odd) else .{ along, over };
        const side: f32 = if (y < 0) -1 else 1;
        const hangs = if (s.ribbed > 0) s.heart * smooth(0.6, 0.2, x) else s.heart;
        const w = s.half(x + hangs * smooth(0, 0.1, @abs(y))) * (1 + 0.05 * side * @min(s.stray, 1) * @sin(1.7 * odd + 0.6));
        const strip: f32 = if (s.rod() and along < s.stalk - s.heart - 0.02) 0.03 else 0.008;
        const stalk = if (along > 0.004 and along < s.stalk + 0.06) strip - @abs(over) else -1;
        if (w <= 0) return stalk;
        var out = w;
        if (s.lobes > 0) {
            // Along the veins, which slant forward.
            const from = std.math.clamp((x - s.stalk - @abs(y) * s.forward()) / (1 - s.stalk), 0, 1);
            const gap = pow(f32, 0.5 + 0.5 * @cos(std.math.tau * s.count(s.lobes, from, side, odd)), 1.7);
            out *= 1 - s.cut * @min(from / 0.2, 1) * (1 - 0.5 * from * from * from) * gap;
        }
        if (s.teeth > 0) {
            const leaves = s.vein(x, y, odd);
            const from = @max(leaves, 0);
            const large = @min(s.teeth, s.veins);
            var at = s.count(large, from, side, odd) - 0.2;
            var low = @min(6 * from + 0.2, 1);
            var each = @max(@round(s.teeth / large), 1);
            if (s.ribbed > 0) {
                // A vein goes to the point of its tooth, and below the lowest of them each of its branches does.
                const under = -at - large * @min(leaves, 0);
                low = 1;
                if (under > 0) {
                    at = s.branch(x, y, odd);
                    low = 0.8 * @min(4 * under, 1) * smooth(0.02, 0.1, @abs(y));
                    // They stand closer than the veins.
                    each = @max(@round(0.6 * each), 1);
                }
                at += 0.7;
            }
            const small = each * at + 0.15 * @sin(5 * at + odd);
            // No two are as deep.
            const deep = 0.8 + 0.35 * @sin(5.3 * @floor(at) + odd + side);
            const bitten = 0.8 * deep * notch(at) + if (large < s.teeth) (0.62 + 0.33 * @sin(7.1 * @floor(small) + 3 * odd)) * notch(small) else 0.4 * deep * notch(at);
            out -= s.bite * w * 1.4 * bitten * @min((1 - from) * 8, 1) * low;
        }
        return @max(out - @abs(y), stalk);
    }

    /// Of a saw that leans forward: 0 at the point of a tooth, 1 between two.
    fn notch(at: f32) f32 {
        const x = at - @floor(at);
        return if (x < 0.7) 1 - x / 0.7 else (x - 0.7) / 0.3;
    }

    /// The holes in the image's leaf `which`: where each is along it and across, and how wide.
    fn holes(s: Shape, which: usize) [8][3]f32 {
        var random: std.Random.DefaultPrng = .init(which +% 311);
        const chance = random.random();
        const share = chance.float(f32);
        const many = 8 * s.eaten * share * share;
        var out: [8][3]f32 = @splat(.{ 0, 0, -1 });
        for (&out, 0..) |*o, i| {
            const x = lerp(s.stalk + 0.08, 0.95, chance.float(f32));
            const size = chance.float(f32);
            const y = s.half(x) * (2 * chance.float(f32) - 1);
            if (@as(f32, @floatFromInt(i)) + 0.5 < many) o.* = .{ x, y, lerp(0.006, 0.035, size * size) };
        }
        return out;
    }

    /// What tells the image's leaf `which` from the others.
    fn oddOf(which: usize) f32 {
        return 2.4 * @as(f32, @floatFromInt(which));
    }

    /// Of the image's leaf `which`.
    fn tone(s: Shape, which: usize) Tone {
        const i = which % (s.tones.len + s.fading.len);
        return if (i < s.tones.len) s.tones[i] else s.fading[i - s.tones.len];
    }

    fn forward(s: Shape) f32 {
        return 0.55 / @tan(s.slant);
    }

    /// How many of its `n` lobes or veins it has passed at `from` on the blade.
    fn count(s: Shape, n: f32, from: f32, side: f32, odd: f32) f32 {
        return n * pow(f32, from, 1.05) + 0.1 * side + (0.05 + 0.1 * @min(s.stray, 1)) * @sin(9 * from + odd + side);
    }
};

/// The image holds a few leaves side by side, tips up, each of its own tone and outline.
const Cells = struct { across: u32, down: u32, wide: f32 };
const tall = 1.02;
/// From one rung between two side veins to the next, of the leaf's length.
const rungs = 0.024;

fn cells(s: Shape) Cells {
    var c: Cells = .{ .down = 2, .across = 0, .wide = s.wide * 1.06 + 0.01 };
    // Texels about square, and as many leaves as there are tones for a plant to pick from, or enough for no two beside each
    // other to be the same.
    while (true) : (c.down += 1) {
        c.across = @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(c.down)) * tall / c.wide))));
        if (c.across * c.down >= @max(s.tones.len + s.fading.len, @as(usize, if (s.eaten > 0 and s.needles == 0) 8 else 1))) return c;
    }
}

/// The material of a leaf of this shape, for a recipe's `materials`.
pub fn Leaf(comptime s: Shape) type {
    return struct {
        pub const shape = s;
        pub const texels = s.texels;
        pub const lying = s.lying;
        const grid = cells(s);
        pub const size = .{ s.long * grid.wide * grid.across, s.long * tall * grid.down };
        pub const finish: material.Finish = .{ .through = through(s), .under = if (s.needles > 0) .{ 1, 1, 1, 1 } else s.under };

        pub fn make(m: material.Maker) !material.Surface {
            const out = try if (s.needles > 0) paintNeedles(m, s, grid) else paint(m, s, grid);
            for (out.color) |*c| c.* = @min(c.*, splat(1) / (splat(1) + @as(Color, finish.through)));
            return out;
        }
    };
}

/// `Shape.through` of a dry brown leaf. A guess: a little less than it sends back, and that browner.
pub const dead: Color = .{ 0.7, 0.5, 0.25 };

/// `s.through`; a needle's 0.1 is a guess.
fn through(comptime s: Shape) [3]f32 {
    var most: Color = splat(0);
    for (s.tones ++ s.fading) |t| most = @max(most, t.young, t.old, t.vein, t.edge);
    // A petal that sends back nearly all it gets has little left to let through.
    return @min(s.through orelse if (s.needles > 0) splat(0.1) else Color{ 1, 1, 0.03 }, splat(0.9) / most - splat(1));
}

fn paint(m: material.Maker, s: Shape, grid: Cells) !material.Surface {
    const slow = try m.noise(.{ .size = .{ 0.35 * s.long, 0.35 * s.long }, .seed = 11, .octaves = 5, .gain = 0.45 });
    const patchy = try m.noise(.{ .size = .{ 0.07 * s.long, 0.07 * s.long }, .seed = 12, .octaves = 4, .gain = 0.5 });
    const grain = try m.noise(.{ .size = .{ 0.012 * s.long, 0.012 * s.long }, .seed = 13, .octaves = 3, .gain = 0.7 });
    const wander: material.Bend = .{ .x = try m.scale(patchy, 0.006 * s.long), .y = try m.scale(grain, 0.004 * s.long) };
    const net = try m.cells(.{ .size = .{ 0.026 * s.long, 0.032 * s.long }, .seed = 5, .bend = wander });
    const mesh = try m.cells(.{ .size = .{ 0.0095 * s.long, 0.011 * s.long }, .seed = 6, .bend = wander });
    var out = try m.surface();
    out.opacity = try m.field();
    out.finish = try m.field();
    const across: f32 = @floatFromInt(grid.across);
    const down: f32 = @floatFromInt(grid.down);
    const texel = m.texel()[0] / s.long;
    const eaten = try m.gpa.alloc([8][3]f32, grid.across * grid.down);
    for (eaten, 0..) |*e, which| e.* = s.holes(which);
    const any = @min(s.stray, 1);
    for (out.color, out.height, out.roughness, out.opacity.?, out.finish.?, 0..) |*c, *h, *r, *o, *on, i| {
        const u, const v = m.place(i);
        const cell = [2]f32{ @floor(u * across), @floor(v * down) };
        const which: usize = @intFromFloat(cell[0] + cell[1] * across);
        const odd = Shape.oddOf(which);
        const tone = s.tone(which);
        const y = (u * across - cell[0] - 0.5) * grid.wide;
        const x = (v * down - cell[1]) * tall;

        const in = s.inside(x, y, odd);
        // Where the outline runs askew, the way in is shorter than it is straight across.
        const e = 0.002;
        const slope = std.math.hypot((s.inside(x + e, y, odd) - s.inside(x - e, y, odd)) / (2 * e), (s.inside(x, y + e, odd) - s.inside(x, y - e, odd)) / (2 * e));
        var from_edge = in / std.math.clamp(slope, 1, 8);
        for (eaten[which]) |hole| if (hole[2] > 0) {
            from_edge = @min(from_edge, std.math.hypot(x - hole[0], y - hole[1]) - hole[2] * (1 + 0.35 * patchy[i]));
        };
        // Not 0 beyond the edge, for `Sheet.high` (`Mesh.solid`).
        o.* = std.math.clamp(0.5 + from_edge / texel, 0.02, 1);

        // The rib, a vein to each lobe or as many as asked, and the net between them.
        const side: f32 = if (y < 0) -1 else 1;
        const t = std.math.clamp((x - s.stalk) / (1 - s.stalk), 0, 1);
        const rib = line(@abs(y), lerp(0.010, 0.002, t), texel);
        const w = @max(s.half(x), 0.02);
        const n = if (s.lobes > 0) s.lobes else s.veins;
        const leaves = s.vein(x + any * (0.005 * slow[i] + 0.001 * patchy[i]), y, odd);
        const f = @max(leaves, 0);
        // Gaps are at whole numbers, lobes half way between.
        var k = s.count(n, f, side, odd) + @as(f32, if (s.lobes > 0) 0.5 else -0.2);
        if (s.ribbed > 0) k += n * @min(leaves, 0);
        var apart = (1 - s.stalk) / n * @sin(s.slant);
        if (s.scallops > 0) {
            k = std.math.atan2(@abs(y), x - s.stalk) * s.scallops / std.math.tau;
            apart = std.math.tau / s.scallops * std.math.hypot(x - s.stalk, y);
        }
        const off = @abs(k - @round(k)) * apart;
        const reach = std.math.clamp(@abs(y) / w, 0, 1);
        const field = 5.1 * @floor(k) + 2.3 * side + odd;
        var forked = off;
        if (s.scallops > 0) {
            const angle = std.math.atan2(@abs(y), x - s.stalk);
            const far = std.math.hypot(x - s.stalk, y) / ((1 - s.stalk) * @max(@cos(angle), 0.2));
            forked = @min(off, @abs(@abs(k - @round(k)) - 0.5 * std.math.clamp((far - 0.45) / 0.55, 0, 1)) * apart);
        } else if (k < 0) {
            // Out of the lowest vein's lower side a few others branch, and bend forward to the edge there.
            apart *= 1.05;
            const branch = s.branch(x, y, odd);
            forked = @min(off, 0.8 * @abs(branch - @round(branch)) * apart);
        } else if (s.lobes == 0) {
            // Near the edge a branch leaves each of the others on its lower side.
            const past = k + any * 0.9 * @max(reach - 0.6 - 0.15 * @sin(field + 5.1), 0);
            forked = @min(off, @abs(past - @round(past)) * apart);
        }
        const vein = if (in > 0) @max(line(off, lerp(0.005, 0.0015, reach), texel), 0.7 * line(forked, 0.0016, texel)) else 0;
        const main = @max(rib, 0.6 * vein);
        // Rungs from one side vein to the next, and the net between those.
        const rung = ((x - s.stalk) * @cos(s.slant) + @abs(y) * @sin(s.slant)) / rungs + 7.3 * @floor(k) * side + 0.06 * patchy[i] + 0.25 * slow[i];
        const between = @abs(rung - @round(rung));
        const rungs_too = s.lobes == 0 and s.scallops == 0;
        const ladder = if (in > 0 and rungs_too) line(between * rungs, 0.002, texel) else 0;
        const fine = @max(0.5 * smooth(0.12, 0.02, net.inside[i]), 0.3 * ladder);
        const beside = @max(smooth(0.035, 0, @abs(y)), 0.7 * smooth(0.03, 0, forked));
        const thin = smooth(0.30, 0.03, mesh.inside[i]);

        var color = mix(tone.young, tone.old, std.math.clamp(0.5 + 0.33 * slow[i] + 0.22 * patchy[i], 0, 1));
        // It stays green the longest beside its veins.
        color = mix(color, tone.young, 0.6 * beside);
        // More chlorophyll darkens it and takes the red first: by the pigments of PROSPECT-D (Feret et al. 2017) blue, which it
        // sends back none of either way, stays and red goes 1.65 times as fast as green.
        const more = any * (0.07 * @sin(4.1 * odd + 1) - 0.03 + 0.035 * slow[i] + 0.025 * patchy[i] - 0.1 * beside - 0.08 * smooth(0.65, 1, reach)) - 0.03 * grain[i] - 0.05 * (mesh.id[i] - 0.5) + 0.06 * thin;
        color *= .{ @exp(-1.65 * more), @exp(-more), 1 };
        const dried = @max(tone.dry * (1 + 0.7 * patchy[i] + 0.5 * slow[i]), 0.002);
        color = mix(color, shade(tone.edge, 1 + 0.16 * grain[i]), 0.9 * pow(f32, std.math.clamp(1 - @abs(from_edge) / dried, 0, 1), 0.8));
        const spot = smooth(0, 0.2, 0.9 * patchy[i] + 0.35 * grain[i] - 2.3 + tone.spots);
        color = mix(color, shade(tone.edge, 0.55), 0.85 * spot);
        // What is sunk between its swells sees less of the sky.
        const sunk = @max(smooth(0.006, 0.001, @min(forked, @abs(y))), if (rungs_too) 0.3 * smooth(0.0035, 0.0005, between * rungs) else 0);
        color = shade(color, 1 - any * @min(45 * s.pleat, 0.3) * sunk);
        color = mix(color, tone.vein, @min(0.95 * main + 0.3 * fine, 0.95));
        // The stalk: like the twig at its foot, like the rib where the blade begins.
        const foot = s.stalk - s.heart;
        if (x < foot and @abs(y) < 0.04) color = shade(mix(tone.edge, tone.vein, smooth(0, 0.7, x / @max(foot, 0.01))), 1 + 0.15 * grain[i]);
        c.* = @max(color, splat(0.002));
        // Up between its veins, one field more than the next, sunk along them, and the whole of it in broad swells.
        const swell = (1 - pow(f32, 1 - @min(2 * forked / apart, 1), 2.0)) * (1 + 0.6 * any * @sin(2.7 * field));
        h.* = s.long * (s.pleat * (swell * smooth(0, 0.05, @abs(y)) - 0.25 * main + 1.3 * any * slow[i]) + (if (rungs_too) 0.065 * s.pleat * (1 - pow(f32, 1 - 2 * between, 2.0)) else 0) - 0.0009 * fine - 0.0003 * thin + 0.00012 * grain[i]);
        r.* = s.roughness + 0.03 * grain[i] + 0.05 * main + 0.2 * spot;
        // What comes through it there, of `finish.through`, over 1.25: less through its veins.
        on.* = 0.8 * (1 - 0.58 * rib) * (1 - 0.4 * vein) * (1 - 0.12 * fine) * (1 + 0.15 * (mesh.id[i] - 0.5)) * (1 - 0.6 * spot);
    }
    return out;
}

/// A shoot of a spray: its foot, the way it goes, its length and the reach of its needles to a side.
const Needled = struct { foot: f32 = 0, side: f32 = 0, cos: f32 = 1, sin: f32 = 0, long: f32, reach: f32, lit: f32 = 1 };

/// The shoots of a sheet's spray `which`: the main one first.
fn spray(comptime s: Shape, which: u32) [1 + 2 * s.shoots]Needled {
    var out: [1 + 2 * s.shoots]Needled = undefined;
    const foot = s.stalk * 0.3;
    const slant = 0.75;
    // Narrow enough that the sky shows between two shoots.
    const reach = if (s.shoots == 0) 0.5 * s.wide else 0.36 * (1 - s.stalk) / @as(f32, @floatFromInt(s.shoots)) * @sin(slant);
    out[0] = .{ .foot = foot, .long = 1 - foot, .reach = reach };
    var random: std.Random.DefaultPrng = .init(which +% 977);
    const chance = random.random();
    for (out[1..], 0..) |*o, i| {
        const t = (@as(f32, @floatFromInt(i / 2)) + 0.5 * @as(f32, @floatFromInt(i % 2)) + 0.4 * chance.float(f32)) / @as(f32, @floatFromInt(@max(s.shoots, 1)));
        const angle = slant * lerp(1.1, 0.75, t) * (1 + 0.2 * chance.floatNorm(f32));
        o.* = .{ .foot = lerp(s.stalk, 1, t * 0.94), .side = if (i % 2 == 0) -1 else 1, .cos = @cos(angle), .sin = @sin(angle), .long = 0, .reach = reach, .lit = lerp(0.7, 1.25, chance.float(f32)) };
        // As long as the outline leaves it room, there where it ends.
        for (0..12) |_| o.long = lerp(o.long, 0.95 * s.half(o.foot + o.long * o.cos) / o.sin, 0.5);
        o.long *= lerp(0.4, 1, @sqrt(chance.float(f32)));
    }
    return out;
}

fn paintNeedles(m: material.Maker, comptime s: Shape, grid: Cells) !material.Surface {
    const patchy = try m.noise(.{ .size = .{ 0.1 * s.long, 0.1 * s.long }, .seed = 12, .octaves = 4, .gain = 0.5 });
    const grain = try m.noise(.{ .size = .{ 0.01 * s.long, 0.02 * s.long }, .seed = 13, .octaves = 3, .gain = 0.7 });
    var out = try m.surface();
    out.opacity = try m.field();
    // Its needles are there one by one, and gloss as they do.
    out.finish = try m.field();
    @memset(out.finish.?, 0.8);
    const across: f32 = @floatFromInt(grid.across);
    const down: f32 = @floatFromInt(grid.down);
    const texel = m.texel()[0] / s.long;
    const sprays = try m.gpa.alloc([1 + 2 * s.shoots]Needled, grid.across * grid.down);
    for (sprays, 0..) |*q, which| q.* = spray(s, @intCast(which));
    const apart = (1 - s.stalk * 0.3) / s.needles;
    for (out.color, out.height, out.roughness, out.opacity.?, 0..) |*c, *h, *r, *o, i| {
        const u, const v = m.place(i);
        const cell = [2]f32{ @floor(u * across), @floor(v * down) };
        const which: u32 = @intFromFloat(cell[0] + cell[1] * across);
        const tone = s.tone(which);
        const cell_y = (u * across - cell[0] - 0.5) * grid.wide;
        const cell_x = (v * down - cell[1]) * tall;
        c.* = tone.young;
        h.* = 0;
        r.* = 0.8;
        o.* = 0.02; // as in `paint`
        for (sprays[which], 0..) |q, shoot| {
            // Along this shoot and across it.
            const from_foot = cell_x - q.foot;
            const x = if (shoot == 0) from_foot else from_foot * q.cos + cell_y * q.side * q.sin;
            const y = if (shoot == 0) cell_y else cell_y * q.side * q.cos - from_foot * q.sin;
            if (@abs(y) > 1.6 * q.reach or x > q.long or x < -q.reach) continue;
            const side: u32 = if (y < 0) 1 else 0;

            const stem = 0.5 * lerp(0.016, 0.007, std.math.clamp(x / q.long, 0, 1)) * @as(f32, if (shoot == 0) 1 else 0.6) - @abs(y);
            if (stem > -texel and x > (if (shoot == 0) -q.foot else 0) and x < q.long - 0.015 and o.* < 1) {
                o.* = @max(o.*, std.math.clamp(0.5 + stem / texel, 0, 1));
                c.* = shade(tone.vein, 0.7 + 25 * @max(stem, 0) + 0.15 * grain[i]);
                h.* = 0.3 * @max(stem, 0);
            }
            // Three rows of them, from those that lie flat to those that point at the eye: shorter, higher, lighter.
            for ([_][3]f32{ .{ 1, 0, 0.8 }, .{ 0.72, 0.33, 1 }, .{ 0.4, 0.66, 1.15 } }, 0..) |row, high| {
                const lean = s.slant * lerp(1, 0.75, row[1]);
                const at = (x - @abs(y) / @tan(lean)) / apart - row[1];
                for (0..3) |near| {
                    const k = @floor(at) + @as(f32, @floatFromInt(near)) - 0.5;
                    if (k < 0 or k * apart > q.long) continue;
                    var random: std.Random.DefaultPrng = .init(@as(u64, @intFromFloat(k * 2)) *% 64 + which * 16 + side * 4 + high + (shoot << 32));
                    const chance = random.random();
                    const place = k + 0.35 * chance.floatNorm(f32) / 2;
                    const angle = lean * (1 + 0.13 * chance.floatNorm(f32));
                    // The last of them close round the bud.
                    const from_tip = 1 - place * apart / q.long;
                    const reach = q.reach / @sin(s.slant) * row[0] * (0.8 + 0.3 * chance.float(f32)) * lerp(0.75, 1, smooth(0, 0.2, from_tip)) * lerp(0.6, 1, smooth(0, 0.12, 1 - from_tip));
                    const turned = angle * lerp(0.45, 1, smooth(0, 0.18, from_tip));
                    const from = x - (place + row[1]) * apart;
                    const along = from * @cos(turned) + @abs(y) * @sin(turned);
                    const off = @abs(from * @sin(turned) - @abs(y) * @cos(turned));
                    if (along < 0 or along > reach) continue;
                    const t = along / reach;
                    const thick = @max(0.5 * s.needle * (1 - 0.7 * t * t * t * t), 0.75 * texel);
                    const cover = std.math.clamp(0.5 + (thick - off) / texel, 0, 1);
                    if (cover < 0.5) continue;
                    // Dark in their sockets, light at their tips.
                    // So are the shoots of a spray where they leave it, which is still seen from afar.
                    const lit = row[2] * lerp(0.6, 1.15, t) * (0.85 + 0.3 * chance.float(f32)) * q.lit * if (shoot == 0) 1 else lerp(0.45, 1.15, smooth(0, 0.7, x / q.long));
                    const ridge = 1 - off / thick;
                    c.* = @max(shade(mix(tone.young, tone.old, 0.5 + 0.4 * patchy[i] + 0.3 * chance.floatNorm(f32)), lit * (0.9 + 0.25 * ridge)), splat(0.002));
                    if (chance.float(f32) < tone.spots) c.* = tone.edge;
                    h.* = 0.004 * (1 + row[1]) + 0.5 * thick * @sqrt(@max(ridge * (2 - ridge), 0));
                    r.* = s.roughness;
                    o.* = 1;
                }
            }
        }
        h.* *= s.long;
    }
    return out;
}

/// How much of a line `thick` wide covers a texel `off` its middle.
fn line(off: f32, thick: f32, texel: f32) f32 {
    return std.math.clamp((0.5 * thick - off) / texel + 0.5, 0, 1) * @min(1, thick / texel + 0.3);
}

/// A flat spray of needles without holes: a triangle a shoot, from the stem between it and the next on its side to its tip. They
/// hang together, for of triangles that do not the coarser levels keep a few and blow those up.
const Comb = struct {
    corners: []const [2]f32,
    triangles: []const [3]u32,
    /// Than its image, to cover what the needles do.
    larger: f32 = 1,
};

fn comb(gpa: std.mem.Allocator, comptime s: Shape, which: u32) !Comb {
    const q = spray(s, which);
    // Needles laid by chance fill this much of a shoot, and shoots overlap a little.
    const filled = 0.875 * (1 - @exp(-1.71 * s.needle * s.needles / ((1 - s.stalk * 0.3) * @sin(s.slant))));
    var needles = 2 * filled * q[0].reach;
    if (s.shoots == 0) return .{ .corners = try gpa.dupe([2]f32, &.{ .{ 0, needles }, .{ 0, -needles }, .{ 1, 0 } }), .triangles = &.{.{ 0, 1, 2 }} };
    // Along the stem from its foot to its tip, then the shoots' tips.
    const n = 2 * s.shoots;
    const corners = try gpa.alloc([2]f32, 2 * n);
    const triangles = try gpa.alloc([3]u32, n);
    for (corners[0..n], 0..) |*c, i| c.* = .{ if (i == 0) 0 else if (i == n - 1) 1 else q[i + 2].foot, 0 };
    var drawn: f32 = 0;
    for (q[1..], corners[n..], triangles, 0..) |o, *c, *t, i| {
        c.* = .{ o.foot + o.long * o.cos, o.side * o.long * o.sin };
        const from: u32 = @intCast(@max(i, 1) - 1);
        const to: u32 = @intCast(@min(i + 2, n) - 1);
        t.* = if (o.side > 0) .{ from, to, @intCast(n + i) } else .{ to, from, @intCast(n + i) };
        drawn += 0.5 * (corners[to][0] - corners[from][0]) * o.long * o.sin;
        needles += 2 * filled * o.reach * o.long;
    }
    return .{ .corners = corners, .triangles = triangles, .larger = @sqrt(needles / drawn) };
}

/// The outline of a sheet whose rows run along the side veins of the image's leaf `odd`, for `Shape.ribbed`, `y` as in the image: its foot, a few rows
/// that open like a fan below the lowest vein, then `ribbed` of them to a vein, and its tip.
const Ribs = struct {
    s: Shape,
    odd: f32,
    /// Where on the blade each row's vein leaves the rib on the left and on the right, the middle of the two along the leaf, and
    /// where the row comes to the edge.
    from: [2][most + 1]f32 = undefined,
    rib: [most + 1]f32 = undefined,
    edge: [2][most + 1][2]f32 = undefined,

    const fan = 3;
    const most = 40;

    fn rows(s: Shape) u32 {
        return fan + 2 + s.ribbed * (@as(u32, @intFromFloat(s.veins)) - 1);
    }

    fn init(s: Shape, odd: f32) Ribs {
        var r: Ribs = .{ .s = s, .odd = odd };
        const n = rows(s);
        const foot = s.stalk - s.heart;
        @memset(&r.rib, 0);
        for (&r.edge, &r.from, [_]f32{ 1, -1 }) |*edge, *from, side| {
            for (fan + 1..n) |j| {
                // `Shape.count` the other way round.
                var lo: f32 = -0.1;
                var hi: f32 = 1;
                for (0..16) |_| {
                    const at = 0.5 * (lo + hi);
                    if (s.count(s.veins, @max(at, 0), side, odd) - 0.2 + s.veins * @min(at, 0) < r.number(j)) lo = at else hi = at;
                }
                from[j] = lo;
                r.rib[j] += 0.5 * (s.stalk + lo * (1 - s.stalk));
                // Out along the vein until it meets the outline.
                lo = 0;
                hi = 0.6 * s.wide;
                for (0..16) |_| {
                    const y = 0.5 * (lo + hi);
                    if (y < s.half(r.along(j, side * y))) lo = y else hi = y;
                }
                edge[j][0] = r.along(j, side * lo);
            }
            edge[0][0] = foot;
            edge[n][0] = 1;
            for (1..fan + 1) |j| {
                const f = @as(f32, @floatFromInt(j)) / (fan + 1);
                edge[j][0] = lerp(foot, edge[fan + 1][0], f * @sqrt(f));
            }
            for (edge[0 .. n + 1], 0..) |*e, j| {
                const lo = if (j > 0) 0.5 * (edge[j - 1][0] + e[0]) else e[0];
                const hi = if (j < n) 0.5 * (edge[j + 1][0] + e[0]) else e[0];
                e[1] = 0.012;
                for (0..9) |k| e[1] = @max(e[1], 1.08 * s.half(lerp(lo, hi, @as(f32, @floatFromInt(k)) / 8) + s.heart * smooth(0.6, 0.2, e[0])));
                e[1] *= side;
            }
        }
        r.rib[0] = foot;
        r.rib[n] = 1;
        for (1..fan + 1) |j| r.rib[j] = lerp(foot, r.rib[fan + 1], @as(f32, @floatFromInt(j)) / (fan + 1));
        return r;
    }

    /// How far past the lowest vein row `j` is, a whole number on each.
    fn number(r: Ribs, j: usize) f32 {
        return @as(f32, @floatFromInt(j - fan - 1)) / @as(f32, @floatFromInt(r.s.ribbed));
    }

    /// Along the leaf, `y` across it on row `j`: `Shape.vein`, which is straight in `x`, the other way round.
    fn along(r: Ribs, j: usize, y: f32) f32 {
        const s = r.s;
        return s.stalk + (r.from[if (y < 0) 1 else 0][j] - s.vein(s.stalk, y, r.odd)) * (1 - s.stalk);
    }

    /// Corner `share` of the way from the rib to the edge, 1 on its left and -1 on its right, which the image has the other way
    /// round, and how far it stands up.
    fn corner(r: Ribs, j: usize, share: f32) [3]f32 {
        const edge = r.edge[if (share < 0) 0 else 1][j];
        const y = @abs(share) * edge[1];
        const veined = j > fan and j < rows(r.s);
        const x = if (share == 0) r.rib[j] else if (veined) @min(r.along(j, y), 1) else lerp(r.rib[j], edge[0], @abs(share));
        const off = if (veined) @abs(r.number(j) - @round(r.number(j))) else 0;
        // Half as high: a swell is round, and of two planes.
        return .{ x, -y, 0.5 * r.s.pleat * (1 - (1 - 2 * off) * (1 - 2 * off)) * smooth(0, 0.05, @abs(y)) };
    }
};

const most_rows = 15;
/// Where along the leaf each row of its sheet is, and half how wide that is there.
const Rows = struct { cells: u32, across: u32, at: [most_rows + 2]f32 = undefined, half: [most_rows + 2]f32 = undefined };

/// The sheet of a leaf within reach of an eye that walks by, whose stalk is a rod and whose image cuts it out, and of one
/// above it. That one has no stalk, is as large as the blade is and all of it is drawn, for to look for holes in the
/// leaves of a crown takes longer than all else about them. A spray of needles is a `Comb` there.
pub const Sheet = struct {
    shape: Shape,
    grid: Cells,
    near: Rows,
    high: Rows,
    /// Those of each spray of the image.
    combs: []const Comb = &.{},
    /// The part of the mesh that has the high ones.
    high_part: []const u8 = "",
};
/// Metres up to which leaves are drawn as if held.
pub const in_reach = 3.2;

pub fn sheet(gpa: std.mem.Allocator, comptime name: []const u8, comptime s: Shape) !Sheet {
    if (s.rows > most_rows or s.outline > most_rows) @compileError("a leaf has 15 rows at the most");
    const stalked: u32 = if (s.rod()) 0 else 1;
    if (comptime s.ribbed > 0 and (!s.rod() or s.lobes > 0 or Ribs.rows(s) > Ribs.most)) @compileError("a leaf's sheet follows its veins if it has a stalk, no lobes and not too many of them");
    var near: Rows = .{ .cells = s.rows + stalked, .across = s.across };
    near.at[0] = 0;
    const foot = s.stalk - s.heart;
    for (stalked..near.cells + 1) |i| {
        const f = @as(f32, @floatFromInt(i - stalked)) / @as(f32, @floatFromInt(s.rows));
        near.at[i] = foot + (1 - foot) * lerp(f, 0.5 - 0.5 * @cos(std.math.pi * f), 0.4);
    }
    var high: Rows = .{ .cells = 2, .across = 1 };
    high.at[0..3].* = .{ 0, s.stalk + (1 - s.stalk) * 0.5, 1 };
    for ([_]*Rows{ &near, &high }) |r| for (r.half[0 .. r.cells + 1], 0..) |*h, i| {
        // Wide enough for all of the blade half way to the rows beside it.
        const lo = if (i > 0) 0.5 * (r.at[i - 1] + r.at[i]) else 0;
        const hi = if (i < r.cells) 0.5 * (r.at[i] + r.at[i + 1]) else r.at[i];
        h.* = 0.012;
        if (r == &high or i >= stalked) for (0..17) |k| {
            h.* = @max(h.*, s.half(lerp(lo, hi, @as(f32, @floatFromInt(k)) / 16) + s.heart) * 1.06);
        };
    };
    const grid = cells(s);
    if (s.needles == 0) {
        const n = 100;
        var blade: f32 = 0;
        for (0..n * n) |i| {
            const x = s.stalk + (1 - s.stalk) * (@as(f32, @floatFromInt(i % n)) + 0.5) / n;
            const y = grid.wide * ((@as(f32, @floatFromInt(i / n)) + 0.5) / n - 0.5);
            if (s.inside(x, y, 0) > 0) blade += (1 - s.stalk) * grid.wide / (n * n);
        }
        const most = @min(blade / 1.5, 0.5 * grid.wide);
        high.at[1] = s.stalk + (1 - s.stalk) * std.math.clamp(s.widest, 0.35, 0.6);
        high.half[0..3].* = .{ blade - most, most, blade - most };
        if (s.outline > 0) {
            high.cells = s.outline;
            high.across = 2;
            var covered: f32 = 0;
            for (0..s.outline + 1) |i| {
                const f = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(s.outline));
                high.at[i] = lerp(s.stalk, 1, if (s.lobes > 0) f else lerp(f, 0.5 - 0.5 * @cos(std.math.pi * f), 0.5));
                high.half[i] = 0;
                if (i > 0 and i < s.outline) while (s.inside(high.at[i], high.half[i], 0) > 0) : (high.half[i] += 0.002) {};
                if (i > 0) covered += (high.half[i] + high.half[i - 1]) * (high.at[i] - high.at[i - 1]);
            }
            // As much of it as the blade has, whose sides bulge between the rows.
            for (high.half[0 .. s.outline + 1]) |*h| h.* *= blade / covered;
        }
    }
    const combs = try gpa.alloc(Comb, if (s.needles == 0 or s.round > 0) 0 else grid.across * grid.down);
    for (combs, 0..) |*c, which| c.* = try comb(gpa, s, @intCast(which));
    return .{ .shape = s, .grid = grid, .near = near, .high = high, .combs = combs, .high_part = name ++ if (s.round > 0) material.Mesh.needles else material.Mesh.solid };
}

/// One of the image's leaves, any of those as far `gone`, 0 for green to 1 for dead.
fn pick(of: Sheet, random: std.Random, gone: f32) u32 {
    const all = of.grid.across * of.grid.down;
    const green: u32 = @intCast(of.shape.tones.len);
    const fading: u32 = @intCast(of.shape.fading.len);
    const faded: u32 = @intFromFloat(gone * @as(f32, @floatFromInt(fading + 1)));
    const tone = if (faded == 0) random.uintLessThan(u32, green) else green - 1 + @min(faded, fading);
    const every = green + fading;
    return tone + every * random.uintLessThan(u32, (all - tone + every - 1) / every);
}

/// `x` along and `y` up from a line bent by `by` radians a unit.
fn arc(x: f32, y: f32, by: f32) [2]f32 {
    const k = if (@abs(by) < 1e-3) 1e-3 else by;
    return .{ @sin(x * k) / k - y * @sin(x * k), (1 - @cos(x * k)) / k + y * @cos(x * k) };
}

const Bent = struct {
    s: Shape,
    phase: f32,

    /// Along the leaf from its foot, across, and up from its face.
    fn at(b: Bent, x: f32, y: f32) V {
        const s = b.s;
        const edge = @abs(y) / (0.5 * s.wide);
        const t = @max(x - s.stalk, 0);
        const lift = s.fold * @abs(y) + s.wave * edge * edge * @sin(11 * x + b.phase + std.math.sign(y)) * @min(8 * t, 1);
        const across = arc(y, lift, 4 * s.roll);
        const turn = s.twist * t;
        const wrung = [2]f32{ across[0] * @cos(turn) - across[1] * @sin(turn), across[0] * @sin(turn) + across[1] * @cos(turn) };
        const along = arc(x, wrung[1], -s.curl);
        return .{ along[0], wrung[0], along[1] };
    }
};

pub fn put(p: *plant.Plant, name: []const u8, of: Sheet, foot: V, way: V, face: V, long: f32) !void {
    var b: Bent = .{ .s = of.shape, .phase = p.between(0, std.math.tau) };
    const s = &b.s;
    s.curl += s.stray * 0.35 * p.random.floatNorm(f32);
    s.fold += s.stray * 0.08 * p.random.floatNorm(f32);
    s.roll += s.stray * 0.15 * p.random.floatNorm(f32);
    s.twist += s.stray * 0.35 * p.random.floatNorm(f32);
    const high = p.high + foot[1] >= in_reach;
    const rows = if (high) of.high else of.near;
    const part = if (high) of.high_part else name;
    const ribbed = s.ribbed > 0 and !high;
    const n = if (ribbed) Ribs.rows(s.*) else rows.cells;
    var cell: [2]u32 = undefined;
    var dry: f32 = 0;
    if (s.fading.len == 0) cell = .{ p.random.uintLessThan(u32, of.grid.across), p.random.uintLessThan(u32, of.grid.down) } else {
        const gone = std.math.clamp(p.wilt + p.wilt * (1 - p.wilt) * p.random.floatNorm(f32), 0, 1);
        const which = pick(of, p.random, gone);
        cell = .{ which % of.grid.across, which / of.grid.across };
        dry = gone * gone;
    }
    s.curl += 1.2 * dry;
    s.roll -= 0.35 * dry;
    const from = plant.unit(way);
    var x = from;
    var over = face;
    if (s.tilt) |t| {
        // It faces up, but for so much, on whatever side.
        const off = @mod(@abs(std.math.degreesToRadians(t[0] + t[1] * p.random.floatNorm(f32))), std.math.pi);
        const by = @min(off, std.math.pi - off);
        const about = p.between(0, std.math.tau);
        const level = V{ from[0], 0, from[2] } + p.stray(0.02) * V{ 1, 0, 1 };
        x = plant.unit(level) * splat(@cos(by * @cos(about))) + plant.up * splat(@sin(by * @cos(about)));
        const beside = plant.unit(plant.cross(plant.up, x));
        over = plant.cross(x, beside) * splat(@cos(by * @sin(about))) + beside * splat(@sin(by * @sin(about)));
    }
    x = plant.unit(x - plant.up * splat(0.7 * dry));
    const y = plant.unit(plant.cross(over, x));
    const z = plant.cross(x, y);
    const m = &p.mesh;
    const first: u32 = @intCast(m.positions.items.len);
    var placed: Placed = .{ .b = b, .foot = foot, .axes = .{ x, y, z }, .long = long, .grid = of.grid, .cell = cell };
    if (s.varied > 0) placed.broad = @exp(s.varied * std.math.clamp(p.random.floatNorm(f32), -2, 2));
    if (s.round > 0) return placed.shoot(p, of.high_part, high);
    if (high and s.needles > 0) {
        const c = of.combs[cell[0] + cell[1] * of.grid.across];
        placed.long *= c.larger;
        for (c.corners) |q| _ = try placed.vertex(m, q);
        for (c.triangles) |t| try m.triangle(part, .{ first + t[0], first + t[1], first + t[2] });
        return;
    }
    if (!high and s.rod()) {
        // Out of the twig as that has it, then on as the blade lies.
        const run = s.stalk * long;
        const bend = foot + from * splat(0.55 * run);
        const end = bend + x * splat(0.45 * run);
        placed.foot = end - placed.out(b.at(s.stalk, 0)) * splat(long);
        for ([_]V{ foot, bend, end }, [_]V{ from, from + x, x }, 0..) |q, w, j| for (0..3) |k| {
            const angle = material.Mesh.around(k, 3);
            const ahead = plant.unit(w);
            const right = plant.unit(plant.cross(ahead, z) + y * splat(1e-3));
            const side = right * splat(@cos(angle)) + plant.cross(ahead, right) * splat(@sin(angle));
            const t = @as(f32, @floatFromInt(j)) / 2;
            _ = try m.vertex(q + side * splat(long * lerp(0.008, 0.0055, t)), side, placed.uv(.{ lerp(0.01, @max(s.stalk - s.heart - 0.03, 0.01), t), 0.012 * @cos(angle) }));
        };
        for (0..2) |j| for (0..3) |k| {
            const a = first + 3 * @as(u32, @intCast(j));
            const c = [_]u32{ a + @as(u32, @intCast(k)), a + @as(u32, @intCast((k + 1) % 3)) };
            try m.triangle(part, .{ c[0], c[0] + 3, c[1] });
            try m.triangle(part, .{ c[1], c[0] + 3, c[1] + 3 });
        };
        // Into the rib, by a corner of the blade's own, so that the coarser levels take the two for one leaf.
        const rib = first + 9 + rows.across + 1 + rows.across / 2;
        for (0..3) |k| try m.triangle(part, .{ first + 6 + @as(u32, @intCast(k)), rib, first + 6 + @as(u32, @intCast((k + 1) % 3)) });
    }
    const blade: u32 = @intCast(m.positions.items.len);
    const ribs: Ribs = if (ribbed) .init(of.shape, Shape.oddOf(cell[0] + cell[1] * of.grid.across)) else undefined;
    for (0..n + 1) |j| for (0..rows.across + 1) |i| {
        const share = 1 - 2 * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(rows.across));
        const q = if (ribbed) ribs.corner(j, share) else [3]f32{ rows.at[j], share * rows.half[j], 0 };
        const v = try placed.vertex(m, q[0..2].*);
        // Its light goes round as on a smooth sheet: the image has these swells too, and finer.
        if (q[2] > 0) m.positions.items[v] = @as(V, m.positions.items[v]) + plant.unit(m.normals.items[v]) * splat(q[2] * long);
    };
    if (!high or s.outline == 0) {
        for (0..n) |j| for (0..rows.across) |i| try m.cell(part, blade, rows.across, @intCast(i), @intCast(j));
        return;
    }
    // A point at its foot and at its tip, and a thin stalk to the twig.
    for (1..n - 1) |j| for (0..2) |i| try m.cell(part, blade, 2, @intCast(i), @intCast(j));
    const last: u32 = blade + 3 * @as(u32, n);
    for ([_]u32{ 0, 1 }) |i| {
        try m.triangle(part, .{ blade + 1, blade + 4 + i, blade + 3 + i });
        try m.triangle(part, .{ last + 1, last - 3 + i, last - 2 + i });
    }
    if (s.rod()) {
        const at = [_]u32{ try placed.vertex(m, .{ 0, 0.014 }), try placed.vertex(m, .{ 0, -0.014 }) };
        try m.triangle(part, .{ at[0], at[1], blade + 1 });
    }
}

const Placed = struct {
    b: Bent,
    foot: V,
    axes: [3]V,
    long: f32,
    grid: Cells,
    cell: [2]u32,
    broad: f32 = 1,

    /// The corner of a leaf that is at `q` along and across it.
    fn vertex(l: Placed, m: *material.Mesh, q: [2]f32) !u32 {
        const e = 0.02;
        const y = q[1] * l.broad;
        const slope = plant.cross(l.b.at(q[0] + e, y) - l.b.at(q[0] - e, y), l.b.at(q[0], y + e) - l.b.at(q[0], y - e));
        return m.vertex(l.foot + l.out(l.b.at(q[0], y)) * splat(l.long), l.out(slope), l.uv(q));
    }

    fn uv(l: Placed, q: [2]f32) [2]f32 {
        const u = (@as(f32, @floatFromInt(l.cell[0])) + 0.5 - q[1] / l.grid.wide) / @as(f32, @floatFromInt(l.grid.across));
        const v = 1 - (@as(f32, @floatFromInt(l.cell[1])) + q[0] / tall) / @as(f32, @floatFromInt(l.grid.down));
        return .{ u, v };
    }

    /// `v` along the leaf, across it and up from its face, as the plant has it.
    fn out(l: Placed, v: V) V {
        return l.axes[0] * splat(v[0]) + l.axes[1] * splat(v[1]) + l.axes[2] * splat(v[2]);
    }

    /// The shoot of `Shape.round`. A needle is straight and blunt, with a ridge, and out of reach one triangle: of either the
    /// coarser levels leave out some and widen the rest. It is as large on a short shoot as on a long one, which has more of them.
    fn shoot(l: Placed, p: *plant.Plant, part: []const u8, high: bool) !void {
        const s = l.b.s;
        const m = &p.mesh;
        // Out of reach a few have the width of all, but no wider than still looks like needles.
        const few: f32 = if (high) @max(2, @as(f32, @floatFromInt(s.round)) / 40) else 1;
        const wider = @min(few, 4.8);
        const sized = s.long / l.long;
        const count: usize = @intFromFloat(@max(1, @as(f32, @floatFromInt(s.round / @as(u32, @intFromFloat(few)))) / sized));
        const stem = [_]f32{ 0, 0.5, 0.98 };
        const first: u32 = @intCast(m.positions.items.len);
        for (stem) |x| for (0..3) |k| {
            const r = 0.5 * sized * lerp(0.024, 0.014, x);
            const angle = material.Mesh.around(k, 3);
            const side = l.axes[1] * splat(@cos(angle)) + l.axes[2] * splat(@sin(angle));
            _ = try m.vertex(l.foot + (l.out(l.b.at(x, 0)) + side * splat(r)) * splat(l.long), side, l.uv(.{ x, 0.5 * r * @cos(angle) }));
        };
        for (0..stem.len - 1) |j| for (0..3) |k| {
            const a = first + 3 * @as(u32, @intCast(j));
            const b = [_]u32{ a + @as(u32, @intCast(k)), a + @as(u32, @intCast((k + 1) % 3)) };
            try m.triangle(part, .{ b[0], b[0] + 3, b[1] });
            try m.triangle(part, .{ b[1], b[0] + 3, b[1] + 3 });
        };
        for (0..count) |i| {
            const x = 0.03 + 0.96 * (@as(f32, @floatFromInt(i)) + p.random.float(f32)) / @as(f32, @floatFromInt(count));
            const way = plant.unit(l.out(l.b.at(x + 0.01, 0) - l.b.at(x - 0.01, 0)));
            // Each a golden turn on from the one before.
            const turn = 2.39996 * @as(f32, @floatFromInt(i)) + 0.3 * p.random.floatNorm(f32);
            const up = @sin(turn);
            const side = plant.unit(l.axes[1] * splat(@cos(turn)) + l.axes[2] * splat(s.swept[@intFromBool(up > 0)] * up));
            // The last of them close round the bud, as in the image.
            const lean = s.slant * (1 + 0.1 * p.random.floatNorm(f32)) * lerp(0.4, 1, smooth(0, 0.1, 1 - x));
            const long = 0.5 * s.wide / @sin(s.slant) * p.between(0.8, 1.1) * lerp(0.65, 1, smooth(0, 0.12, x));
            const along = plant.unit(way * splat(@cos(lean)) + side * splat(@sin(lean)));
            const roll = p.between(0, std.math.pi);
            const flat = plant.unit(plant.cross(along, side));
            const across = flat * splat(@cos(roll)) + plant.cross(along, flat) * splat(@sin(roll));
            const face = plant.cross(across, along);
            const at = l.foot + l.out(l.b.at(x, 0)) * splat(l.long);
            const tip = at + along * splat(long * s.long);
            const hand: f32 = if (i % 2 == 0) 1 else -1;
            const end = [2]f32{ x + long * @cos(lean), hand * long * @sin(lean) };
            if (high) {
                // Its foot is wide for its tip has no width.
                const half = 0.75 * s.needle * wider;
                const a = try m.vertex(at - across * splat(half * s.long), face - across, l.uv(.{ x - half, 0 }));
                const b = try m.vertex(at + across * splat(half * s.long), face + across, l.uv(.{ x + half, 0 }));
                try m.triangle(part, .{ a, b, try m.vertex(tip, face, l.uv(end)) });
                continue;
            }
            const root: u32 = @intCast(m.positions.items.len);
            // Two faces that lean on each other: from edge to edge as wide as a needle, and half as high.
            const half = 0.5 * s.needle * s.long;
            for ([_]V{ -across, face, across }, 0..) |on, k| {
                _ = try m.vertex(at + on * splat(half), on, l.uv(.{ x + 0.5 * s.needle * (@as(f32, @floatFromInt(k)) - 1), 0 }));
                _ = try m.vertex(tip + on * splat(0.6 * half), on, l.uv(end));
            }
            for ([_]u32{ root, root + 2 }) |one| {
                try m.triangle(part, .{ one, one + 2, one + 3 });
                try m.triangle(part, .{ one, one + 3, one + 1 });
            }
        }
    }
};

test "a leaf's outline has no step where its tip is short" {
    const birch: Shape = .{ .stalk = 0.3, .wide = 0.59, .widest = 0.42, .foot = 0.94, .tip = 0.85, .drawn = 0.04 };
    var last = birch.half(0.35);
    for (351..999) |i| {
        const now = birch.half(@as(f32, @floatFromInt(i)) / 1000);
        try std.testing.expect(@abs(now - last) < 0.01);
        last = now;
    }
}

test "a round leaf has its scallops all round, as deep at the tip as at its sides, and none sticks out" {
    const smooth_one: Shape = .{ .stalk = 0.1, .wide = 0.9, .widest = 0.5, .foot = 0.5, .tip = 0.5, .stray = 0, .bite = 0.1 };
    var s = smooth_one;
    s.scallops = 15;
    var share: [1440]f32 = undefined;
    for (&share, 0..) |*q, i| {
        const angle = std.math.tau * (@as(f32, @floatFromInt(i)) + 0.5) / share.len;
        var edges: [2]f32 = undefined;
        for ([_]Shape{ smooth_one, s }, &edges) |l, *edge| {
            var in: f32 = 0;
            var out: f32 = 1;
            for (0..20) |_| {
                const m = 0.5 * (in + out);
                if (l.inside(0.55 + m * @cos(angle), m * @sin(angle), 1) > 0) in = m else out = m;
            }
            edge.* = in;
        }
        q.* = edges[1] / edges[0];
        try std.testing.expect(q.* < 1.001);
    }
    var notches: u32 = 0;
    for (share, 0..) |q, i| {
        const lowest = for (0..41) |k| {
            const other = share[(i + share.len + k - 20) % share.len];
            if (other < q or (other == q and k < 20)) break false;
        } else true;
        if (!lowest or q > 0.97) continue;
        notches += 1;
        try std.testing.expect(q > 0.88 and q < 0.96);
    }
    // The one at the stalk is hidden by it.
    try std.testing.expect(notches == 14 or notches == 15);
}

test "a leaf sends on no more light than falls on it, the brightest petal too" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const green = Leaf(.{});
    try std.testing.expectEqual([3]f32{ 1, 1, 0.03 }, green.finish.through);
    inline for (.{ green, Leaf(.{ .tones = &.{.{ .young = .{ 0.78, 0.56, 0.012 }, .old = .{ 0.85, 0.66, 0.02 } }} }) }) |leaf| {
        try std.testing.expect(leaf.finish.valid());
        const made = try leaf.make(.{ .gpa = arena.allocator(), .side = 64, .size = leaf.size });
        for (made.color) |c| for (@as([3]f32, c), leaf.finish.through) |back, on| try std.testing.expect(back * (1 + on) <= 1.0001);
    }
}

test "the shoots of a spray end within its outline, and the sky shows between them" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const s: Shape = .{ .long = 0.5, .wide = 0.4, .widest = 0.3, .foot = 0.7, .stalk = 0.06, .needles = 110, .needle = 0.0055, .shoots = 8 };
    for (0..4) |which| for (spray(s, @intCast(which))[1..]) |q| {
        try std.testing.expect(q.long > 0);
        try std.testing.expect(q.long * q.sin <= s.half(q.foot + q.long * q.cos) + 1e-3);
    };
    const leaf = Leaf(s);
    const made = try leaf.make(.{ .gpa = arena.allocator(), .side = 512, .size = leaf.size });
    var covered: f32 = 0;
    for (made.opacity.?) |o| covered += o / @as(f32, @floatFromInt(made.opacity.?.len));
    try std.testing.expect(covered > 0.15 and covered < 0.5);
    // Out of reach its triangles cover as much.
    const of = try sheet(arena.allocator(), "needles", s);
    var drawn: f32 = 0;
    for (of.combs) |c| for (c.triangles) |t| {
        const p, const q, const r = .{ c.corners[t[0]], c.corners[t[1]], c.corners[t[2]] };
        const twice = (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0]);
        try std.testing.expect(twice > 0);
        drawn += 0.5 * twice * c.larger * c.larger / @as(f32, @floatFromInt(of.combs.len));
    };
    try std.testing.expectApproxEqRel(covered - 0.02 * (1 - covered), drawn / (of.grid.wide * tall), 0.2);
}

test "a green plant shows no fading leaf, a dead one only the last" {
    var random: std.Random.DefaultPrng = .init(1);
    const s: Shape = .{ .wide = 0.8, .tones = &.{ .{}, .{ .dry = 0.1 } }, .fading = &.{ .{ .dry = 0.2 }, .{ .dry = 0.3 }, .{ .dry = 0.4 } } };
    const of = try sheet(std.testing.allocator, "leaf", s);
    var seen: u32 = 0;
    for (0..400) |_| {
        const green = pick(of, random.random(), 0);
        seen |= @as(u32, 1) << @intCast(green);
        try std.testing.expect(green < of.grid.across * of.grid.down and s.tone(green).dry <= 0.1);
        try std.testing.expectEqual(0.2, s.tone(pick(of, random.random(), 0.3)).dry);
        try std.testing.expectEqual(0.4, s.tone(pick(of, random.random(), 1)).dry);
    }
    // Every green one there is.
    var green: u32 = 0;
    for (0..of.grid.across * of.grid.down) |i| green += @intFromBool(s.tone(i).dry <= 0.1);
    try std.testing.expectEqual(green, @popCount(seen));
}

test "a leaf out of reach is as large as its blade, stays within its share of the image and has no holes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    inline for ([_]Shape{ .{}, .{ .wide = 0.62, .widest = 0.6, .lobes = 5 }, .{ .wide = 0.8, .widest = 0.56, .foot = 0.36, .teeth = 14 } }) |s| {
        const of = try sheet(arena.allocator(), "leaf", s);
        const h = of.high.half;
        const drawn = (h[0] + h[1]) * of.high.at[1] + (h[1] + h[2]) * (1 - of.high.at[1]);
        try std.testing.expect(h[0] > 0 and h[0] < h[1] and h[1] <= 0.5 * of.grid.wide);
        const leaf = Leaf(s);
        const made = try leaf.make(.{ .gpa = arena.allocator(), .side = 512, .size = leaf.size });
        var blade: f32 = 0;
        for (made.opacity.?) |o| {
            try std.testing.expect(o >= 0.02);
            if (o > 0.5) blade += of.grid.wide * tall / @as(f32, @floatFromInt(made.opacity.?.len));
        }
        try std.testing.expectApproxEqRel(blade, drawn, 0.07);
    }
}

test "a shoot of single needles has them all, blunt, 1 mm wide and up to 2 cm long, and fewer and wider ones out of reach" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var random: std.Random.DefaultPrng = .init(1);
    const shoot = Leaf(.{ .long = 0.16, .wide = 0.19, .needles = 58, .needle = 0.00625, .slant = 0.9, .round = 320, .stray = 0 });
    // The second as a piece that will stand out of reach.
    for ([_]f32{ 0, in_reach }, [_]usize{ 4, 1 }, [_]usize{ 320, 40 }, [_]f32{ 0.001 / @sqrt(2.0), 0.0072 }) |high, each, count, wide| {
        var p: plant.Plant = try .init(arena.allocator(), random.random(), .{ .shoot = shoot });
        p.high = high;
        try p.leaf("shoot", .{ 0, 0.1, 0 }, .{ 1, 0, 0 }, plant.up, 0.16);
        const needles = p.mesh.parts.items[0].triangles.items[12..];
        try std.testing.expectEqual(count * each, needles.len);
        for (0..count) |i| {
            const foot = needles[i * each];
            const a: V, const b: V = .{ p.mesh.positions.items[foot[0]], p.mesh.positions.items[foot[1]] };
            const last = needles[i * each + each - 1];
            const tip: V = (@as(V, p.mesh.positions.items[last[if (each > 1) 1 else 2]]) + @as(V, p.mesh.positions.items[last[2]])) * splat(0.5);
            const long = plant.length(tip - (a + b) * splat(0.5));
            try std.testing.expect(long > 0.008 and long < 0.022);
            try std.testing.expectApproxEqRel(wide, plant.length(a - b), 0.01);
        }
    }
}

test "each leaf in reach is one piece with a stalk that its image does not cut away" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var random: std.Random.DefaultPrng = .init(1);
    const Hazel = Leaf(.{ .wide = 0.66, .widest = 0.62, .foot = 0.42, .tip = 0.5, .drawn = 0.08, .heart = 0.03, .stalk = 0.11, .teeth = 28, .across = 4, .fold = 0, .curl = 0, .wave = 0, .stray = 0, .tilt = .{ 20, 23 } });
    const side = 1024;
    const made = try Hazel.make(.{ .gpa = gpa, .side = side, .size = Hazel.size });
    const down = made.opacity.?.len / side;
    var level: f32 = 0;
    const count = 400;
    for (0..count) |_| {
        var p: plant.Plant = try .init(gpa, random.random(), .{ .leaf = Hazel });
        const foot: V = .{ 0.3, 1, -0.2 };
        try p.leaf("leaf", foot, plant.unit(p.stray(1)), plant.up, 0.1);
        const m = p.mesh;
        const triangles = m.parts.items[0].triangles.items;
        const stalk = triangles[0..15];
        // Through the middle of each of its sides, and it begins where it was put and ends on the blade.
        for (stalk) |t| {
            var at: [2]f32 = .{ 0, 0 };
            for (t) |c| for (&at, m.uvs.items[c]) |*x, u| {
                x.* += u / 3;
            };
            const row: usize = @intFromFloat(@mod(at[1], 1) * @as(f32, @floatFromInt(down)));
            const column: usize = @intFromFloat(@mod(at[0], 1) * side);
            try std.testing.expect(made.opacity.?[row * side + column] > 0.5);
        }
        for (m.positions.items[0..3]) |q| try std.testing.expect(plant.length(q - foot) < 0.001);
        const last = stalk[14];
        try std.testing.expect(for (triangles[15..]) |t| {
            if (std.mem.indexOfAny(u32, &t, &last) != null) break true;
        } else false);
        const rib: V = m.positions.items[last[1]];
        try std.testing.expect(plant.length(rib - @as(V, m.positions.items[6])) < 0.03);
        const n: V = m.normals.items[9 + 5 * 2 + 2];
        level += @abs(n[1]) / count;
    }
    // The mean cosine of 20 degrees with a spread of 23.
    try std.testing.expectApproxEqAbs(@as(f32, 0.87), level, 0.02);
}

test "a sheet that follows the veins holds all of each leaf of its image, and that has teeth below its lowest vein" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var random: std.Random.DefaultPrng = .init(1);
    const Hazel = Leaf(.{ .wide = 0.76, .widest = 0.55, .foot = 0.42, .tip = 0.72, .drawn = 0.055, .heart = 0.05, .stalk = 0.11, .teeth = 42, .slant = 0.8, .ribbed = 2, .across = 4, .varied = 0.1 });
    const s = Hazel.shape;
    const of = try sheet(gpa, "leaf", s);
    var seen: u32 = 0;
    while (@popCount(seen) < of.grid.across * of.grid.down) {
        var p: plant.Plant = try .init(gpa, random.random(), .{ .leaf = Hazel });
        try p.leaf("leaf", .{ 0, 1, 0 }, .{ 1, 0, 0 }, plant.up, 0.1);
        const triangles = p.mesh.parts.items[0].triangles.items[15..];
        const across: f32 = @floatFromInt(of.grid.across);
        const down: f32 = @floatFromInt(of.grid.down);
        const middle = p.mesh.uvs.items[triangles[triangles.len / 2][0]];
        const cell = [2]f32{ @floor(middle[0] * across), @floor((1 - middle[1]) * down) };
        const which: u5 = @intFromFloat(cell[0] + cell[1] * across);
        if (seen & @as(u32, 1) << which != 0) continue;
        seen |= @as(u32, 1) << which;
        const odd = Shape.oddOf(which);
        for ([_]f32{ -1, 1 }) |side| {
            var teeth: u32 = 0;
            var last: f32 = 0;
            for (0..1500) |i| {
                const x = lerp(s.stalk, 0.995, @as(f32, @floatFromInt(i)) / 1500);
                var y: f32 = 0;
                while (s.inside(x, side * (y + 0.001), odd) > 0) y += 0.001;
                const at = [2]f32{ (cell[0] + 0.5 + side * y / of.grid.wide) / across, 1 - (cell[1] + x / tall) / down };
                try std.testing.expect(for (triangles) |t| {
                    const a, const b, const c = .{ p.mesh.uvs.items[t[0]], p.mesh.uvs.items[t[1]], p.mesh.uvs.items[t[2]] };
                    var least = std.math.inf(f32);
                    for ([_][2][2]f32{ .{ a, b }, .{ b, c }, .{ c, a } }) |e| least = @min(least, (e[1][1] - e[0][1]) * (at[0] - e[0][0]) - (e[1][0] - e[0][0]) * (at[1] - e[0][1]));
                    if (least >= -1e-7) break true;
                } else false);
                // A tooth ends where the edge falls back.
                if (x > 0.2 and x < s.stalk + 0.35 and y < last - 0.002) teeth += 1;
                last = y;
            }
            try std.testing.expect(teeth >= 6);
        }
    }
}
