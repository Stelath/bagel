//! Invented people from a few numbers and a seed. A person is a Zig file of the project's own:
//!
//!     const person = @import("person");
//!     pub const look: person.Look = .{ .seed = 7, .sex = 1, .age = 38, .skin = .{ .melanin = 0.4 } };
//!
//! `bagel.makePerson` makes a mesh of it. Nobody real is behind one: the seed draws from what a model of thousands of heads
//! has learned about how faces differ.

const std = @import("std");
pub const vec = @import("material").space;
pub const model = @import("model.zig");
pub const face = @import("face.zig");
pub const surface = @import("surface.zig");
pub const skin = @import("skin.zig");
pub const eye = @import("eye.zig");
pub const hair = @import("hair.zig");
pub const tresses = @import("tresses.zig");
pub const groom = @import("groom.zig");
pub const mouth = @import("mouth.zig");
pub const folds = @import("folds.zig");
pub const pose = @import("pose.zig");
pub const rig = @import("rig.zig");
pub const hand = @import("hand.zig");
pub const foot = @import("foot.zig");
pub const wear = @import("wear.zig");
pub const shoe = @import("shoe.zig");
pub const cap = @import("cap.zig");
pub const ink = @import("ink.zig");

pub const Look = struct {
    /// Which of all the people with these numbers.
    seed: u64,
    /// 0 a woman's face, 1 a man's.
    sex: f32 = 0.5,
    /// How much of each group of faces the model knows by these names; any mix.
    ancestry: struct { middle_eastern: f32 = 0, asian: f32 = 0, white: f32 = 0, black: f32 = 0 } = .{ .middle_eastern = 1, .asian = 1, .white = 1, .black = 1 },
    /// Years, 18 or more.
    age: f32 = 35,
    /// 0 for the middle face and body of its kind, 1 for as far from it as people are.
    character: f32 = 1,
    /// The file of a face that is known (face.zig), by `@embedFile`, in place of one drawn by the seed, `sex`, `ancestry` and
    /// `character`. It stays as the file has it, with `eyes.open` 0.
    face: ?[]const u8 = null,
    /// Metres, and his weight for that: 0 is usual, 2 very heavy, -2 thin. The seed's, unless given.
    tall: ?f32 = null,
    heavy: ?f32 = null,
    skin: Skin = .{},
    eyes: Eyes = .{},
    hair: Hair = .{},
    /// Stands as the model does without one.
    pose: ?pose.Pose = null,
    wears: Wears = .{},
    /// One seen from their own eyes is made twice: the body, and the head as a mesh of its own for shadows and mirrors.
    shows: enum { all, body, head } = .all,

    /// Each is of a material by its own name, which the game gives the mesh, and shoes of `soles` too, a jacket that is a shirt of
    /// `buttons` and a cap of `badge`; without a jacket they wear a knitted shirt, or with `shirt` false nothing above their trousers.
    pub const Wears = struct { jacket: ?wear.Garment = null, shirt: bool = true, trousers: ?wear.Garment = null, gloves: ?wear.Garment = null, shoes: ?wear.Garment = null, cap: ?wear.Garment = null, gaiter: ?wear.Garment = null };
    pub const Skin = struct {
        /// 0.1 very pale, 0.35 light, 0.9 olive, 1.5 brown, 2.5 dark.
        melanin: f32 = 0.5,
        /// 1 is usual, for these six too. `lips` is how red those are, `yellow` how much of its colour what they eat has left in it.
        blush: f32 = 1,
        yellow: f32 = 1,
        lips: f32 = 1,
        uneven: f32 = 1,
        pores: f32 = 1,
        oil: f32 = 0.7,
        /// Optional fitted changes in melanin, blood and yellow pigment over the head UVs (match/appearance.py).
        zones: ?*const @import("skin.zig").Zones = null,
        /// 0 to 1.
        freckles: f32 = 0,
        /// Tattoos all down his arms, 0 to 1 for how dark they still are.
        ink: f32 = 0,
        /// 1 as from the water: a film of it, and drops where it has run off.
        wet: f32 = 0,
    };
    pub const Eyes = struct {
        /// How far the lids are open: 0 half asleep, 1 surprised.
        open: f32 = 0.6,
        /// Metres further from each other than the seed has them, or nearer below 0.
        apart: f32 = 0,
        /// The middle of the iris and its rim, linear.
        inner: [3]f32 = .{ 0.17, 0.082, 0.026 },
        outer: [3]f32 = .{ 0.075, 0.040, 0.017 },
        /// How large the iris is: people's lie within a tenth of 1.
        iris: f32 = 1,
        /// 1 made up: lashes thicker, and the line they stand in drawn wider to its outer end.
        lined: f32 = 0,
        /// Metres.
        pupil: f32 = 0.0017,
    };
    pub const Hair = struct {
        /// 0 white, 0.3 blond, 1 brown, 3 black.
        melanin: f32 = 1.5,
        /// 0 to 1.
        red: f32 = 0.1,
        /// Fraction of linear RGB reflected after dyeing the hair on the head.
        dye: vec.V = @splat(1),
        /// Metres, on top; the sides are cut to `sides` of it. From 0.15 on it is parted and falls instead.
        length: f32 = 0.035,
        sides: f32 = 0.35,
        /// Pre-grown strands (groom.zig). Colour, regrowth, tuck and wave still apply. Set wave to 0 for the file's own wave.
        groom: ?[]const u8 = null,
        /// Parting in metres to their left, wave strength, and extra pigment at the root, fading by 1/e per `regrown` metres.
        parting: f32 = 0.006,
        wave: f32 = 0.4,
        roots: f32 = 0,
        regrown: f32 = 0.05,
        /// The share of what grows before the ears that is laid behind them.
        tucked: f32 = 0,
        tuck_side: enum { both, left, right } = .both,
        /// How thick the brows are, 1 as usual.
        brows: f32 = 1,
        /// How much of a beard shows on the shaved face, 0 to 1.
        beard: f32 = 0,
        /// How much down there is on the skin, 1 as usual.
        down: f32 = 1,
        /// How much grows on his forearms, 1 as on most men.
        arms: f32 = 0,
        /// The share of hairs gone grey.
        grey: f32 = 0,

        pub fn tucks(h: Hair, side: f32, lock: f32) bool {
            return (h.tucked == 1 or h.tucked > 0.5 + 0.5 * lock) and switch (h.tuck_side) {
                .both => true,
                .left => side > 0,
                .right => side < 0,
            };
        }

        /// Its colour, by what two pigments leave of light on its way through (d'Eon et al. 2011's absorption).
        pub fn tint(h: Hair) vec.V {
            const dark = vec.V{ 0.419, 0.697, 1.37 } * vec.splat(h.melanin * (1 - 0.7 * h.red));
            const red = vec.V{ 0.187, 0.4, 1.05 } * vec.splat(h.melanin * h.red * 2);
            const s = @sqrt(dark + red);
            // Chiang et al. 2016's fit from absorption to colour.
            return @exp(-s * vec.splat(5.9));
        }
    };

    pub fn valid(l: Look) bool {
        const a = l.ancestry;
        inline for (0..3) |i| if (!(l.hair.dye[i] >= 0 and l.hair.dye[i] <= 1)) return false;
        return l.age >= 18 and l.age <= 100 and (l.tall orelse 1.7) >= 1.4 and (l.tall orelse 1.7) <= 2.1 and @abs(l.heavy orelse 0) <= 3 and l.sex >= 0 and l.sex <= 1 and a.middle_eastern + a.asian + a.white + a.black > 0 and l.hair.length >= 0 and l.hair.length <= 0.7 and @abs(l.hair.parting) <= 0.04 and l.hair.wave >= 0 and l.hair.tucked >= 0 and l.hair.tucked <= 1 and l.hair.roots >= 0 and l.hair.regrown > 0 and l.hair.brows >= 0 and l.hair.down >= 0 and l.hair.arms >= 0 and l.skin.wet >= 0 and l.skin.wet <= 1 and (l.wears.shirt or l.wears.jacket != null or l.wears.trousers != null) and @abs(l.eyes.apart) <= 0.006 and @abs(l.eyes.iris - 1) <= 0.2 and
            for ([_]?wear.Garment{ l.wears.jacket, l.wears.trousers, l.wears.gloves, l.wears.shoes, l.wears.cap, l.wears.gaiter }) |g| {
                if (g != null and !(g.?.tile > 0 and g.?.loose >= 0 and g.?.loose <= 2)) break false;
            } else true;
    }
};

test {
    _ = .{ vec, model, face, surface, skin, eye, hair, folds, pose, rig, hand, foot, wear, shoe, cap, ink, tresses, groom, mouth };
}
