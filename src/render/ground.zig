const gpu = @import("../gpu.zig");
const format = @import("world_format");
const shared = @import("shared.zig");

pub const Ground = struct {
    uniform: gpu.Buffer,
    heights: gpu.Texture,
    map: format.Ground,
    end: f32,
    low: f32,
    high: f32,
    crowns: ?Crowns = null,
    blades: ?gpu.Buffer = null,

    pub const Crowns = struct { horizons: gpu.Texture, look: gpu.Texture };
    pub const max_levels = 8;

    pub const Uniform = extern struct {
        morph: [max_levels][4]f32,
        origin: f32,
        spacing: f32,
        scale: f32,
        offset: f32,
        samples: u32,
        grid: u32,
        map_spacing: f32,
        map_texels: u32,
        low: f32,
        high: f32,
        leaf: u32 = 0,
        _pad: u32 = 0,
    };
};

pub const Marks = struct { squares: [2][4]f32, map: gpu.Texture };

test "layouts match slangc's reflection" {
    try shared.expectLayouts("terrainshadow", .{.{ Ground.Uniform, "terrain" }});
}
