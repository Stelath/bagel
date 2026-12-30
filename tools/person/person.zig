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
    seed: u64,
    sex: f32 = 0.5,
    ancestry: struct { middle_eastern: f32 = 0, asian: f32 = 0, white: f32 = 0, black: f32 = 0 } = .{ .middle_eastern = 1, .asian = 1, .white = 1, .black = 1 },
    age: f32 = 35,
    character: f32 = 1,
    face: ?[]const u8 = null,
    tall: ?f32 = null,
    heavy: ?f32 = null,
    skin: Skin = .{},
    eyes: Eyes = .{},
    hair: Hair = .{},
    pose: ?pose.Pose = null,
    wears: Wears = .{},
    shows: enum { all, body, head } = .all,

    pub const Wears = struct { jacket: ?wear.Garment = null, shirt: bool = true, trousers: ?wear.Garment = null, gloves: ?wear.Garment = null, shoes: ?wear.Garment = null, cap: ?wear.Garment = null, gaiter: ?wear.Garment = null };
    pub const Skin = struct {
        melanin: f32 = 0.5,
        blush: f32 = 1,
        yellow: f32 = 1,
        lips: f32 = 1,
        uneven: f32 = 1,
        pores: f32 = 1,
        oil: f32 = 0.7,
        freckles: f32 = 0,
        ink: f32 = 0,
        wet: f32 = 0,
    };
    pub const Eyes = struct {
        open: f32 = 0.6,
        apart: f32 = 0,
        inner: [3]f32 = .{ 0.17, 0.082, 0.026 },
        outer: [3]f32 = .{ 0.075, 0.040, 0.017 },
        iris: f32 = 1,
        lined: f32 = 0,
        pupil: f32 = 0.0017,
    };
    pub const Hair = struct {
        melanin: f32 = 1.5,
        red: f32 = 0.1,
        length: f32 = 0.035,
        sides: f32 = 0.35,
        groom: ?[]const u8 = null,
        parting: f32 = 0.006,
        wave: f32 = 0.4,
        roots: f32 = 0,
        regrown: f32 = 0.05,
        tucked: f32 = 0,
        brows: f32 = 1,
        beard: f32 = 0,
        down: f32 = 1,
        arms: f32 = 0,
        grey: f32 = 0,

        /// d'Eon et al. 2011's absorption.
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
        return l.age >= 18 and l.age <= 100 and (l.tall orelse 1.7) >= 1.4 and (l.tall orelse 1.7) <= 2.1 and @abs(l.heavy orelse 0) <= 3 and l.sex >= 0 and l.sex <= 1 and a.middle_eastern + a.asian + a.white + a.black > 0 and l.hair.length >= 0 and l.hair.length <= 0.7 and @abs(l.hair.parting) <= 0.04 and l.hair.wave >= 0 and l.hair.tucked >= 0 and l.hair.tucked <= 1 and l.hair.roots >= 0 and l.hair.regrown > 0 and l.hair.brows >= 0 and l.hair.down >= 0 and l.hair.arms >= 0 and l.skin.wet >= 0 and l.skin.wet <= 1 and (l.wears.shirt or l.wears.jacket != null or l.wears.trousers != null) and @abs(l.eyes.apart) <= 0.006 and @abs(l.eyes.iris - 1) <= 0.2 and
            for ([_]?wear.Garment{ l.wears.jacket, l.wears.trousers, l.wears.gloves, l.wears.shoes, l.wears.cap, l.wears.gaiter }) |g| {
                if (g != null and !(g.?.tile > 0 and g.?.loose >= 0 and g.?.loose <= 2)) break false;
            } else true;
    }
};

test {
    _ = .{ vec, model, face, surface, skin, eye, hair, folds, pose, rig, hand, foot, wear, shoe, cap, ink, tresses, groom, mouth };
}
