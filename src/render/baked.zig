//! The baked mesh format: one little-endian blob, written by the bake tool (tools/bake) and read by
//! the engine, usually straight from `@embedFile`. A header, then vertices, indices, clusters, materials,
//! texture records, texture data, voxel levels, bricks and voxel records, packed in that order with no gaps; then what only some
//! meshes have, each a `Section` by its name and what it holds: see `Extra`. No GPU code and no imports
//! beyond std: the build makes this file its own module, so import it as `@import("baked")`, never by path.
//!
//! What a valid blob guarantees, because selection at run time relies on it:
//! - every cluster has 1 to `max_triangles` triangles, contiguous in the index array, all of one material;
//! - clusters are sorted by `parent_error`, largest first, so the selection walk can stop early; each part's follow the
//!   mesh's own, sorted by themselves, as its vertices and indices do;
//! - `parent_error` is never below `self_error`, and the parent sphere contains the self sphere (up to rounding);
//! - the header's sphere contains every vertex and every cluster's two spheres, of the parts at their places too;
//! - voxel levels, if any, run from the finest to one voxel, each half the resolution of the one before, and
//!   their bricks' records are packed in order with no gaps.
//! `read` checks the parts a corrupt blob could use to read out of bounds, plus the sort order and the voxel levels.

const std = @import("std");
const builtin = @import("builtin");
/// What moves a mesh of somebody, in a file of its own; it is here for the build's tools to share.
pub const rigged = @import("rigged.zig");

comptime {
    std.debug.assert(builtin.cpu.arch.endian() == .little);
}

pub const magic = "BGLM".*;
pub const version: u32 = 10;
/// Most triangles in one cluster.
pub const max_triangles = 128;
/// Largest texture width or height.
pub const max_texture_size = 16384;
/// A material's texture index when it has no such texture.
pub const no_texture = std.math.maxInt(u32);

/// 60 bytes, at the start of the blob.
pub const Header = extern struct {
    magic: [4]u8 = magic,
    version: u32 = version,
    vertex_count: u32,
    /// Three per triangle.
    index_count: u32,
    cluster_count: u32,
    material_count: u32,
    texture_count: u32,
    voxel_level_count: u32,
    brick_count: u32,
    voxel_count: u32,
    section_count: u32,
    /// Mesh space, xyz centre and w radius; contains every vertex and every cluster sphere.
    bounds: [4]f32,
};

/// 16 bytes, before what a field of `Extra` holds: the field's name, zeros after it, and how many bytes come.
const Section = extern struct { name: [8]u8, size: u64 };

/// What only some meshes have. To give the format one more, add a field here and the same one to `Mesh`; blobs without it stay
/// as they were, and need no new `version`.
const Extra = struct {
    parts: []align(1) const Part = &.{},
    places: []align(1) const Place = &.{},
    joints: []align(1) const Joints = &.{},
    follows: []align(1) const Follow = &.{},

    fn read(blob: []const u8, count: u32) Error!Extra {
        var extra: Extra = .{};
        var rest = blob;
        for (0..count) |_| {
            if (rest.len < @sizeOf(Section)) return error.InvalidBakedMesh;
            const s = std.mem.bytesToValue(Section, rest[0..@sizeOf(Section)]);
            rest = rest[@sizeOf(Section)..];
            if (s.size > rest.len) return error.InvalidBakedMesh;
            try extra.take(std.mem.sliceTo(&s.name, 0), rest[0..@intCast(s.size)]);
            rest = rest[@intCast(s.size)..];
        }
        if (rest.len != 0) return error.InvalidBakedMesh;
        return extra;
    }

    /// One the engine does not know would be drawn wrong without it.
    fn take(extra: *Extra, name: []const u8, data: []const u8) Error!void {
        inline for (comptime std.meta.fieldNames(Extra)) |field| if (std.mem.eql(u8, field, name)) {
            const T = @typeInfo(@FieldType(Extra, field)).pointer.child;
            if (data.len == 0 or data.len % @sizeOf(T) != 0 or @field(extra, field).len > 0) return error.InvalidBakedMesh;
            @field(extra, field) = std.mem.bytesAsSlice(T, data);
            return;
        };
        return error.InvalidBakedMesh;
    }
};

/// 32 bytes, the layout the shaders read from a storage buffer.
pub const Vertex = extern struct {
    position: [3]f32,
    /// Texture coordinates, glTF's convention: (0, 0) is the top left of the image, v grows downwards.
    u: f32 = 0,
    /// Unit length.
    normal: [3]f32,
    v: f32 = 0,
};

/// 16 bytes a vertex, in a mesh that says so: the feet it turns about in the wind, of its leaf, of the twig that is on and of
/// the bough that is on, in its mesh's space or its part's. Read by `footOf` and `leafFoot` in shaders/shared.slang.
pub const Joints = extern struct {
    /// To a millimetre; 0 for a vertex of no leaf.
    leaf: [2]u32 = @splat(0),
    twig: u32 = unknown,
    bough: u32 = unknown,

    /// Nobody says what it is on: the shader moves it with a crown at large.
    pub const unknown = 0;
    /// It is on no such limb.
    pub const none = 1;
    /// Metres of the longest limb of each class.
    pub const lengths = [4]f32{ 0.6, 1.5, 3, 6 };

    pub fn leafAt(foot: [3]f32) [2]u32 {
        const c = coded(foot, .{ 1000, 1000, 1000 }, .{ 1 << 20, 1 << 20, 1 << 20 }, .{ (1 << 21) - 1, (1 << 22) - 1, (1 << 21) - 1 });
        return .{ c[0] | c[1] << 21, c[1] >> 11 | c[2] << 11 };
    }

    /// The foot of a limb `long` metres long.
    /// shortcut: 4 cm steps over 41 m for metre-scale props, use full floats for giants.
    pub fn limb(foot: [3]f32, long: f32) u32 {
        const c = coded(foot, @splat(25), .{ 512, 128, 512 }, @splat(1023));
        const class: u32 = for (lengths[0..3], 0..) |most, k| {
            if (long <= most) break @intCast(k);
        } else 3;
        return @max(c[0] << 22 | c[1] << 12 | c[2] << 2 | class, 2);
    }

    /// Where `limb` was told that it stands.
    pub fn footOf(code: u32) [3]f32 {
        return .{ (@as(f32, @floatFromInt(code >> 22)) - 512) / 25, (@as(f32, @floatFromInt(code >> 12 & 1023)) - 128) / 25, (@as(f32, @floatFromInt(code >> 2 & 1023)) - 512) / 25 };
    }

    fn coded(foot: @Vector(3, f32), steps: @Vector(3, f32), middle: @Vector(3, f32), most: @Vector(3, f32)) [3]u32 {
        return @as(@Vector(3, u32), @intFromFloat(@max(@as(@Vector(3, f32), @splat(1)), @min(@round(foot * steps) + middle, most))));
    }
};

/// What a vertex goes with where its mesh is bent as the game runs: four of the moves it is bent by, and their shares of it, 255
/// together. 12 bytes, the layout the shaders read from a storage buffer.
pub const Follow = extern struct {
    at: [4]u16 = @splat(0),
    share: [4]u8 = .{ 255, 0, 0, 0 },
};

/// 48 bytes, the layout the shaders read from a storage buffer.
pub const Cluster = extern struct {
    /// The group this cluster was simplified from: xyz centre, w radius. For original geometry, the cluster's own bounds.
    self_sphere: [4]f32,
    /// The group this cluster is in, which a coarser group replaces once its error is small enough on screen.
    parent_sphere: [4]f32,
    /// Error of the group this cluster was simplified from, in mesh units; 0 for original geometry.
    self_error: f32,
    /// Error of the group this cluster is in; `std.math.floatMax(f32)` for a group nothing replaces.
    parent_error: f32,
    /// First index of the cluster's triangles in the index array.
    index_offset: u32,
    /// Triangles in the low 8 bits, the material index in the high 24. Use `triangleCount` and `material`.
    triangle_count_material: u32,

    pub fn pack(triangle_count: u32, material_index: u32) u32 {
        std.debug.assert(triangle_count <= 0xff and material_index <= 0xff_ffff);
        return material_index << 8 | triangle_count;
    }

    pub fn triangleCount(c: Cluster) u32 {
        return c.triangle_count_material & 0xff;
    }

    pub fn material(c: Cluster) u32 {
        return c.triangle_count_material >> 8;
    }
};

/// What lies on, in and under a material besides its textures, for the packages `bagel.layered`, which draws most of
/// it, `bagel.varied` (`vary`) and `bagel.people` (`hair`). Without the package a field changes nothing. 92 bytes.
pub const Finish = extern struct {
    /// A clear layer over the rest, filling its bumps: lacquer, varnish, wet stone. 0 to 1.
    coat: f32 = 0,
    coat_roughness: f32 = 0.05,
    /// The share of light that gets through the coat each way, straight down: amber for varnish.
    coat_tint: [3]f32 = .{ 1, 1, 1 },
    /// Fuzz that catches light at the edges, as velvet's, felt's or a peach's: its colour, black for none.
    cloth: [3]f32 = .{ 0, 0, 0 },
    cloth_roughness: f32 = 0.5,
    /// How far light spreads under the surface before it leaves, 0 to 1 by colour: about 0.5, 0.2, 0.12 for skin.
    skin: [3]f32 = .{ 0, 0, 0 },
    /// Metres of itself a thing with `skin` lets the sun into where it turns away: about its radius, a face 0.08.
    skin_depth: f32 = 0.08,
    /// The light a thin sheet lets through to its other side, by colour, for each part its own colour sends back: 1 for
    /// paper, about 1.7, 1.4, 0.6 for a leaf. Not with `skin`, which is for bodies; leaves cut out of a texture have theirs.
    through: [3]f32 = .{ 0, 0, 0 },
    /// Light of its own, candela a square metre: a lamp's shade gives 5000, a screen 300.
    glow: [3]f32 = .{ 0, 0, 0 },
    /// Metres across the patches in which the textures are shifted, so that their repeat does not show; 0 for none. For
    /// bark, soil and rust; bricks and planks would break. Not for materials with holes.
    vary: f32 = 0,

    /// How much it mirrors of what something as rough does: less for what is dry, hairy or porous, a third for leaves.
    specular: f32 = 1,
    /// 1 for hairs, whose normals point along them, for `bagel.people` to light them by. From afar fewer are drawn, and wider. 1/2 for
    /// those that are painted on the skin beneath them too: afar they are left out.
    hair: f32 = 0,
    /// Of leaves cut out of a texture, the lower side beside the upper: how many times as much it sends back, by colour, and how
    /// many times as deep its relief is, each under 4. 1 where they look alike; a hazel's lower side is paler and has the ribs.
    under: [4]f32 = .{ 1, 1, 1, 1 },
    /// How brushed it is, 0 to 1, in fine lines along the texture's v: a lamp's highlight spreads across them, along u, and
    /// is narrow along them, 1 - this of its width across, with the roughness the mean of both. About 0.5 for rolled or
    /// taped metal, 0.8 for a brushed sheet. What rays mirror in it stays round.
    brushed: f32 = 0,

    pub fn glows(f: Finish) bool {
        return @reduce(.Max, @as(@Vector(3, f32), f.glow)) > 0;
    }

    /// Whether every number is one that can be drawn: nothing below 0, `brushed` to 1, and `skin` or `through`, not both.
    pub fn valid(f: Finish) bool {
        for (@as(*const [27]f32, @ptrCast(&f))) |v| if (!(v >= 0 and v <= std.math.floatMax(f32))) return false;
        for (f.under) |v| if (v < 1.0 / 64.0) return false; // it is divided by
        if (f.brushed > 1) return false;
        return @reduce(.Max, @as(@Vector(3, f32), f.skin)) == 0 or @reduce(.Max, @as(@Vector(3, f32), f.through)) == 0;
    }
};

/// What material.json, beside the images of a material made from code, says of it (tools/material/main.zig).
pub const Made = struct {
    /// Metres one tile covers, across and down.
    size: [2]f32,
    finish: Finish = .{},
    /// Of leaves cut out of a texture: they lie on the ground, and so are lit as it is and not as if a crown stood about them.
    lying: bool = false,
    /// Metres from the lowest of its height.png to the highest.
    relief: f32 = 0,
    /// Metres: a mesh shaped by height.png shows what is wider than this, and normal.png has only the rest. 0 for all of it.
    shaped: f32 = 0,
};

/// 176 bytes. Texture indices refer to the blob's textures, or are `no_texture`.
pub const Material = extern struct {
    base_color_factor: [4]f32 = .{ 1, 1, 1, 1 },
    /// sRGB; multiplied by `base_color_factor`.
    base_color_texture: u32 = no_texture,
    /// Linear, tangent space, xyz in rgb as glTF stores it.
    normal_texture: u32 = no_texture,
    /// Linear; roughness in green, metallic in blue, as glTF stores them.
    metallic_roughness_texture: u32 = no_texture,
    normal_scale: f32 = 1,
    metallic_factor: f32 = 1,
    roughness_factor: f32 = 1,
    /// A pixel whose alpha is below this is discarded; 0 for an opaque material. Negative, on a two-sided
    /// material only: the bake dropped an alpha test that discarded next to nothing; it is still lit as foliage.
    alpha_cutoff: f32 = 0,
    /// 1 when both faces are drawn, 2 when moreover it is cloth, which sends half of its light to either side; else 0.
    two_sided: u32 = 0,
    /// Red, green and blue that a leaf lets through, against `usually_through` of what it reflects.
    through: [3]f32 = .{ 1, 1, 1 },
    /// What the errors of its clusters were divided by, for the eye: multiplied by it they are how far the shape is off.
    error_scale: f32 = 1,
    finish: Finish = .{},
    /// 1 when the red of the metallic-roughness texture says how much of `finish` there is, texel by texel, else 0.
    finish_masked: u32 = 0,

    /// What a leaf lets through for each part it reflects; mirrored by `USUALLY_THROUGH` in shaders/shared.slang.
    pub const usually_through = 0.62;

    /// What a leaf sends on either way of each colour, seen from above as often as from below, against one that lets through the
    /// usual and has two sides alike.
    pub fn sends(m: Material) [3]f32 {
        var o: [3]f32 = undefined;
        for (&o, m.through, m.finish.under[0..3]) |*x, t, under| x.* = ((1 + if (m.finish_masked != 0) under else 1) / 2 + usually_through * t) / (1 + usually_through);
        return o;
    }
};

/// How a texture's texels are stored. Which a material may use for each of its textures: base colour
/// `rgba8_srgb` or `bc7_srgb`, normal `rgba8_unorm` or `bc5_unorm`, metallic-roughness `rgba8_unorm` or `bc7_unorm`.
pub const Format = enum(u32) {
    /// 4 bytes per texel, red first.
    rgba8_unorm = 0,
    rgba8_srgb = 1,
    /// Blocks of 4x4 texels in 16 bytes, every one in BC7's mode 6 (`decodeBc7`).
    bc7_unorm = 2,
    bc7_srgb = 3,
    /// Blocks of 4x4 texels in 16 bytes, BC4 of red then BC4 of green (`decodeBc5`). For normal maps: x and y,
    /// with z rebuilt as sqrt(1 - x^2 - y^2).
    bc5_unorm = 4,
    _,

    pub fn compressed(f: Format) bool {
        return f == .bc7_unorm or f == .bc7_srgb or f == .bc5_unorm;
    }
};

/// 24 bytes. Every texture has a full mip chain, each level half the size of the one before, rounded down.
pub const Texture = extern struct {
    /// Multiples of 4 for a compressed format.
    width: u32,
    height: u32,
    /// floor(log2(max(width, height))) + 1.
    mip_count: u32,
    format: Format,
    /// Where level 0 starts in the texture data. Levels follow it, largest first, rows top to bottom, no
    /// padding: 4 bytes per texel, or for a compressed format 16 bytes per block of 4x4 texels, a level smaller
    /// than a block taking one. Textures are packed in order.
    offset: u64,

    pub fn levelSize(t: Texture, level: u32) [2]u32 {
        return .{ @max(1, t.width >> @intCast(level)), @max(1, t.height >> @intCast(level)) };
    }

    pub fn levelBytes(t: Texture, level: u32) u64 {
        const s = t.levelSize(level);
        if (t.format.compressed()) return @as(u64, (s[0] + 3) / 4) * ((s[1] + 3) / 4) * 16;
        return @as(u64, s[0]) * s[1] * 4;
    }

    /// Bytes of level 0 through `level - 1`.
    pub fn levelOffset(t: Texture, level: u32) u64 {
        var sum: u64 = 0;
        for (0..level) |l| sum += t.levelBytes(@intCast(l));
        return sum;
    }
};

pub fn mipCount(width: u32, height: u32) u32 {
    return std.math.log2_int(u32, @max(width, height)) + 1;
}

/// BC7's interpolation weights out of 64 for 4-bit indices.
pub const bc7_weights = [16]u32{ 0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64 };

/// The 16 RGBA texels, row by row, of a BC7 block in mode 6: endpoints of 7 bits per channel and a shared
/// low bit each, 4-bit indices, the first texel's index with its top bit left out (always 0).
pub fn decodeBc7(block: *const [16]u8) [16][4]u8 {
    const bits = std.mem.readInt(u128, block, .little);
    var ends: [2][4]u32 = undefined;
    for (0..2) |k| for (0..4) |c| {
        const high: u32 = @truncate(bits >> @intCast(7 + c * 14 + k * 7) & 0x7f);
        ends[k][c] = high << 1 | @as(u32, @truncate(bits >> @intCast(63 + k) & 1));
    };
    var out: [16][4]u8 = undefined;
    for (&out, 0..) |*texel, i| {
        const index: usize = @truncate(if (i == 0) bits >> 65 & 7 else bits >> @intCast(64 + i * 4) & 15);
        const w = bc7_weights[index];
        for (texel, ends[0], ends[1]) |*t, e0, e1| t.* = @intCast(((64 - w) * e0 + w * e1 + 32) >> 6);
    }
    return out;
}

/// The 8 values a BC4 block's 3-bit indices choose from.
pub fn bc4Palette(r0: u8, r1: u8) [8]u8 {
    const a: u32 = r0;
    const b: u32 = r1;
    var p: [8]u8 = .{ r0, r1, 0, 0, 0, 0, 0, 255 };
    if (r0 > r1) {
        for (2..8) |i| p[i] = @intCast(((8 - i) * a + (i - 1) * b + 3) / 7);
    } else {
        for (2..6) |i| p[i] = @intCast(((6 - i) * a + (i - 1) * b + 2) / 5);
    }
    return p;
}

/// The 16 values, row by row, of a BC4 block: two endpoints, then a 3-bit index per value from the lowest bits.
pub fn decodeBc4(block: *const [8]u8) [16]u8 {
    const p = bc4Palette(block[0], block[1]);
    const bits = std.mem.readInt(u48, block[2..8], .little);
    var out: [16]u8 = undefined;
    for (&out, 0..) |*v, i| v.* = p[@truncate(bits >> @intCast(i * 3) & 7)];
    return out;
}

/// The 16 texels of a BC5 block: red and green from its two BC4 halves, blue 0 and alpha 255.
pub fn decodeBc5(block: *const [16]u8) [16][4]u8 {
    const r = decodeBc4(block[0..8]);
    const g = decodeBc4(block[8..16]);
    var out: [16][4]u8 = undefined;
    for (&out, r, g) |*t, x, y| t.* = .{ x, y, 0, 255 };
    return out;
}

/// `data`, one level `width` x `height` in compressed format `format`, decoded into `out`, 4 bytes a texel.
pub fn decodeLevel(format: Format, data: []const u8, width: u32, height: u32, out: []u8) void {
    const blocks_wide = (width + 3) / 4;
    for (0..(height + 3) / 4) |by| for (0..blocks_wide) |bx| {
        const block = data[(by * blocks_wide + bx) * 16 ..][0..16];
        const texels = if (format == .bc5_unorm) decodeBc5(block) else decodeBc7(block);
        for (texels, 0..) |t, i| {
            const x = bx * 4 + i % 4;
            const y = by * 4 + i / 4;
            if (x < width and y < height) out[(y * width + x) * 4 ..][0..4].* = t;
        }
    };
}

/// 48 bytes. One level of a mesh's voxel form: a grid of `dims` voxels, cut into bricks of 4x4x4 voxels.
pub const VoxelLevel = extern struct {
    /// Mesh space, the corner of voxel (0, 0, 0); the same at every level.
    origin: [3]f32,
    /// Side of one voxel in mesh units; twice the level before's.
    voxel_size: f32,
    /// Voxels along x, y and z; each half the level before's, rounded up, and 1 at the last level.
    dims: [3]u32,
    /// The level's bricks start here in the brick array: ceil(dims / 4) of them along each axis, x fastest,
    /// then y, then z, every brick present, empty or not.
    first_brick: u32,
    /// The base of the level's first brick.
    first_voxel: u32,
    _pad: [3]u32 = .{ 0, 0, 0 },

    pub fn brickDims(l: VoxelLevel) [3]u32 {
        return .{ (l.dims[0] + 3) / 4, (l.dims[1] + 3) / 4, (l.dims[2] + 3) / 4 };
    }
};

/// 16 bytes. Bit x + 4 y + 16 z of the mask is the brick's voxel (x, y, z); its record is `base` plus the
/// number of mask bits below it. Bits for voxels outside the level's dims are never set.
pub const Brick = extern struct {
    /// Bits 0 to 31, then 32 to 63.
    mask: [2]u32,
    /// Into the blob's voxel records.
    base: u32,
    _pad: u32 = 0,

    pub fn bits(b: Brick) u64 {
        return @as(u64, b.mask[1]) << 32 | b.mask[0];
    }
};

/// 16 bytes: what a voxel holds of the surfaces inside it. Unorm bytes are value * 255, snorm bytes value * 127.
/// Means are over the surfaces' area that passes the alpha test.
pub const Voxel = extern struct {
    /// Mean base colour, sRGB.
    albedo: [3]u8,
    /// Unorm: the share of the voxel's face, seen along x, y and z, that its surfaces cover.
    coverage: [3]u8,
    /// Unorm: the normals' weighted second moment, E[w n n^T], diagonal xx, yy, zz. The weight w is 1 for thin
    /// surfaces (two-sided and open, as leaves are: tools/bake/voxel.zig's `thinMaterials`) and 0.5 for others, so
    /// the trace is the thin share plus half the rest.
    moment_diagonal: [3]u8,
    /// Snorm: twice the second moment's xy, xz and yz.
    moment_off_diagonal: [3]i8,
    /// Snorm: E[o n] with o 1 for surfaces other than thin ones and 0 for thin ones: their mean normal times their share.
    mean_normal: [3]i8,
    /// Unorm: mean roughness.
    roughness: u8,
};

/// 28 bytes: a shape that a mesh shows in several places, with vertices and a hierarchy of clusters of its own. Its indices
/// count from its first vertex, its clusters' offsets from its first index.
pub const Part = extern struct {
    /// As `Header.bounds`, in the part's own space.
    bounds: [4]f32,
    vertex_count: u32,
    index_count: u32,
    cluster_count: u32,
};

/// 36 bytes: where a part stands: scaled, turned, then moved.
pub const Place = extern struct {
    position: [3]f32,
    scale: f32,
    /// A unit quaternion, xyzw.
    rotation: [4]f32,
    /// Into `Mesh.parts`.
    part: u32,

    /// Point `p` of the part, in the mesh.
    pub fn point(at: Place, p: [3]f32) [3]f32 {
        const V = @Vector(3, f32);
        return @as(V, at.position) + @as(V, at.way(p)) * @as(V, @splat(at.scale));
    }

    /// Direction `d` of the part, in the mesh.
    pub fn way(at: Place, d: [3]f32) [3]f32 {
        const V = @Vector(3, f32);
        const u: V = at.rotation[0..3].*;
        const t = cross(u, d) * @as(V, @splat(2));
        return @as(V, d) + t * @as(V, @splat(at.rotation[3])) + cross(u, t);
    }

    fn cross(a: @Vector(3, f32), b: @Vector(3, f32)) @Vector(3, f32) {
        return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
    }
};

/// Typed views into a blob. Not aligned, since `@embedFile` data is not.
pub const Mesh = struct {
    bounds: [4]f32,
    vertices: []align(1) const Vertex,
    /// Into `vertices`, three per triangle.
    indices: []align(1) const u32,
    clusters: []align(1) const Cluster,
    materials: []align(1) const Material,
    textures: []align(1) const Texture,
    /// Every texture's levels; see `Texture.offset`.
    texture_data: []const u8,
    /// From the finest to one voxel; none for a mesh without a voxel form.
    voxel_levels: []align(1) const VoxelLevel = &.{},
    /// Every level's, in level order.
    bricks: []align(1) const Brick = &.{},
    /// Every level's, in brick order, and within a brick by bit. The voxels are of the whole, with the parts at their places.
    voxels: []align(1) const Voxel = &.{},
    /// Every part's, in part order: `vertices`, `indices` and `clusters` are the mesh's own alone. See `part`.
    part_vertices: []align(1) const Vertex = &.{},
    part_indices: []align(1) const u32 = &.{},
    part_clusters: []align(1) const Cluster = &.{},
    parts: []align(1) const Part = &.{},
    places: []align(1) const Place = &.{},
    /// Of `vertices` and then of `part_vertices`, or none.
    joints: []align(1) const Joints = &.{},
    /// One for each vertex, or none for a mesh that is never bent.
    follows: []align(1) const Follow = &.{},

    /// Part `index` as a mesh, with the materials and textures of the whole and no voxels.
    pub fn part(m: Mesh, index: usize) Mesh {
        var first: @Vector(3, usize) = @splat(0);
        for (m.parts[0..index]) |p| first += .{ p.vertex_count, p.index_count, p.cluster_count };
        const p = m.parts[index];
        return .{
            .bounds = p.bounds,
            .vertices = m.part_vertices[first[0]..][0..p.vertex_count],
            .indices = m.part_indices[first[1]..][0..p.index_count],
            .clusters = m.part_clusters[first[2]..][0..p.cluster_count],
            .materials = m.materials,
            .textures = m.textures,
            .texture_data = m.texture_data,
        };
    }

    /// The part that is all of the mesh in one piece, for what need not see each: the last, if no place shows it.
    pub fn standIn(m: Mesh) ?u32 {
        if (m.parts.len == 0) return null;
        const last: u32 = @intCast(m.parts.len - 1);
        for (m.places) |p| if (p.part == last) return null;
        return last;
    }

    /// The texels or blocks of one level of one texture.
    pub fn textureLevel(m: Mesh, texture: u32, level: u32) []const u8 {
        const t = m.textures[texture];
        return m.texture_data[@intCast(t.offset + t.levelOffset(level))..][0..@intCast(t.levelBytes(level))];
    }
};

/// What `readDetailed` can fail with: `InvalidBakedMesh` for anything wrong in the geometry or materials, a
/// named error for each way the textures or the voxel data can be wrong.
pub const Error = error{
    InvalidBakedMesh,
    UnsupportedBakedVersion,
    TextureFormatUnknown,
    /// Width or height 0 or above `max_texture_size`, or not a multiple of 4 in a compressed format.
    TextureSizeInvalid,
    /// Not the full chain `mipCount` gives.
    TextureMipCountWrong,
    /// A texture's offset is not the size of the textures before it.
    TextureOffsetWrong,
    /// The texture data reaches past the end of the blob.
    TextureDataPastEnd,
    /// A BC7 block in a mode other than 6.
    TextureBlockNotMode6,
    /// A material reads a texture whose format is not one its use allows (see `Format`).
    TextureFormatWrongForUse,
    /// The voxel level, brick or record counts reach past the end of the blob.
    VoxelCountsPastEnd,
    /// A level's first brick is not the sum of the bricks its dims give the levels before it, or all levels'
    /// bricks are not the header's brick count.
    VoxelBricksMismatchLevels,
    /// A level's dims are not the level before's halved and rounded up, its voxel not twice as large, or its
    /// origin elsewhere; or the level before is already one voxel; or level 0's size or origin is not finite, or
    /// its dims are 0.
    VoxelLevelsNotHalving,
    VoxelLastLevelNotOneVoxel,
    /// A brick's mask has a bit for a voxel outside its level's dims.
    VoxelOutsideLevel,
    /// A brick's base plus the bits in its mask pass the voxel record count.
    VoxelBrickPastRecords,
    /// A brick's base is not the records of the bricks before it, a level's first voxel is not its first
    /// brick's base, or records are left over after the last brick.
    VoxelRecordsOutOfOrder,
};

/// Checks `blob` and returns views into it. Fails on any length, count, offset or index that does not fit,
/// on clusters out of order, on unknown formats and flags, and on voxel levels that are not what this
/// file's guarantees say, so a truncated or corrupt blob is never read out of bounds. A blob of another
/// version needs baking again.
pub fn readDetailed(blob: []const u8) Error!Mesh {
    if (blob.len < @sizeOf(Header)) return error.InvalidBakedMesh;
    const h = std.mem.bytesToValue(Header, blob[0..@sizeOf(Header)]);
    if (!std.mem.eql(u8, &h.magic, &magic)) return error.InvalidBakedMesh;
    if (h.version != version) return error.UnsupportedBakedVersion;
    if (h.index_count % 3 != 0) return error.InvalidBakedMesh;
    const vertex_end = @sizeOf(Header) + @as(u64, h.vertex_count) * @sizeOf(Vertex);
    const index_end = vertex_end + @as(u64, h.index_count) * @sizeOf(u32);
    const cluster_end = index_end + @as(u64, h.cluster_count) * @sizeOf(Cluster);
    const material_end = cluster_end + @as(u64, h.material_count) * @sizeOf(Material);
    const texture_end = material_end + @as(u64, h.texture_count) * @sizeOf(Texture);
    if (texture_end > blob.len) return error.InvalidBakedMesh;
    const textures = std.mem.bytesAsSlice(Texture, blob[@intCast(material_end)..@intCast(texture_end)]);
    var data_size: u64 = 0;
    for (textures) |t| {
        if (std.enums.tagName(Format, t.format) == null) return error.TextureFormatUnknown;
        if (t.width == 0 or t.height == 0 or t.width > max_texture_size or t.height > max_texture_size) return error.TextureSizeInvalid;
        if (t.format.compressed() and (t.width % 4 != 0 or t.height % 4 != 0)) return error.TextureSizeInvalid;
        if (t.mip_count != mipCount(t.width, t.height)) return error.TextureMipCountWrong;
        if (t.offset != data_size) return error.TextureOffsetWrong;
        data_size += t.levelOffset(t.mip_count);
    }
    const data_end = texture_end + data_size;
    if (data_end > blob.len) return error.TextureDataPastEnd;
    const level_end = data_end + @as(u64, h.voxel_level_count) * @sizeOf(VoxelLevel);
    const brick_end = level_end + @as(u64, h.brick_count) * @sizeOf(Brick);
    const voxel_end = brick_end + @as(u64, h.voxel_count) * @sizeOf(Voxel);
    if (voxel_end > blob.len) return error.VoxelCountsPastEnd;
    const extra = try Extra.read(blob[@intCast(voxel_end)..], h.section_count);
    for ([_]usize{ extra.joints.len, extra.follows.len }) |n| if (n != 0 and n != h.vertex_count) return error.InvalidBakedMesh;
    var in_parts: @Vector(3, u64) = @splat(0);
    for (extra.parts) |p| {
        if (p.cluster_count == 0) return error.InvalidBakedMesh;
        in_parts += .{ p.vertex_count, p.index_count, p.cluster_count };
    }
    const all: @Vector(3, u64) = .{ h.vertex_count, h.index_count, h.cluster_count };
    if (@reduce(.Or, in_parts > all)) return error.InvalidBakedMesh;
    const own = all - in_parts;
    for (extra.places) |p| {
        if (p.part >= extra.parts.len or !(p.scale > 0)) return error.InvalidBakedMesh;
        for (p.position ++ p.rotation ++ [1]f32{p.scale}) |x| if (!std.math.isFinite(x)) return error.InvalidBakedMesh;
    }
    const vertices = std.mem.bytesAsSlice(Vertex, blob[@sizeOf(Header)..@intCast(vertex_end)]);
    const indices = std.mem.bytesAsSlice(u32, blob[@intCast(vertex_end)..@intCast(index_end)]);
    const clusters = std.mem.bytesAsSlice(Cluster, blob[@intCast(index_end)..@intCast(cluster_end)]);

    const mesh: Mesh = .{
        .bounds = h.bounds,
        .vertices = vertices[0..@intCast(own[0])],
        .indices = indices[0..@intCast(own[1])],
        .clusters = clusters[0..@intCast(own[2])],
        .part_vertices = vertices[@intCast(own[0])..],
        .part_indices = indices[@intCast(own[1])..],
        .part_clusters = clusters[@intCast(own[2])..],
        .parts = extra.parts,
        .places = extra.places,
        .joints = extra.joints,
        .follows = extra.follows,
        .materials = std.mem.bytesAsSlice(Material, blob[@intCast(cluster_end)..@intCast(material_end)]),
        .textures = textures,
        .texture_data = blob[@intCast(texture_end)..@intCast(data_end)],
        .voxel_levels = std.mem.bytesAsSlice(VoxelLevel, blob[@intCast(data_end)..@intCast(level_end)]),
        .bricks = std.mem.bytesAsSlice(Brick, blob[@intCast(level_end)..@intCast(brick_end)]),
        .voxels = std.mem.bytesAsSlice(Voxel, blob[@intCast(brick_end)..@intCast(voxel_end)]),
    };
    for (mesh.materials) |m| {
        const uses = [_]struct { u32, [2]Format }{
            .{ m.base_color_texture, .{ .rgba8_srgb, .bc7_srgb } },
            .{ m.normal_texture, .{ .rgba8_unorm, .bc5_unorm } },
            .{ m.metallic_roughness_texture, .{ .rgba8_unorm, .bc7_unorm } },
        };
        for (uses) |u| if (u[0] != no_texture) {
            if (u[0] >= h.texture_count) return error.InvalidBakedMesh;
            if (std.mem.indexOfScalar(Format, &u[1], textures[u[0]].format) == null) return error.TextureFormatWrongForUse;
        };
        if (m.two_sided > 2 or m.finish_masked > 1 or !m.finish.valid() or !(m.error_scale > 0 and std.math.isFinite(m.error_scale)) or !(m.alpha_cutoff >= -1 and m.alpha_cutoff <= 1)) return error.InvalidBakedMesh;
        for (m.through) |t| if (!(t >= 0 and std.math.isFinite(t))) return error.InvalidBakedMesh;
    }
    for (textures) |t| if (t.format == .bc7_unorm or t.format == .bc7_srgb) {
        const data = mesh.texture_data[@intCast(t.offset)..][0..@intCast(t.levelOffset(t.mip_count))];
        var at: usize = 0;
        // Mode 6 is the low 7 bits 1000000; `decodeBc7` decodes no other mode.
        while (at < data.len) : (at += 16) if (data[at] & 0x7f != 0x40) return error.TextureBlockNotMode6;
    };
    try checkClusters(mesh);
    for (0..mesh.parts.len) |i| try checkClusters(mesh.part(i));
    try checkVoxels(mesh);
    return mesh;
}

fn checkClusters(mesh: Mesh) Error!void {
    for (mesh.indices) |i| if (i >= mesh.vertices.len) return error.InvalidBakedMesh;
    for (mesh.clusters, 0..) |c, n| {
        const triangles = c.triangleCount();
        if (triangles == 0 or triangles > max_triangles or c.material() >= mesh.materials.len) return error.InvalidBakedMesh;
        if (@as(u64, c.index_offset) + triangles * 3 > mesh.indices.len) return error.InvalidBakedMesh;
        // Also rejects NaN, which would break the early stop.
        if (n > 0 and !(mesh.clusters[n - 1].parent_error >= c.parent_error)) return error.InvalidBakedMesh;
    }
}

fn checkVoxels(mesh: Mesh) Error!void {
    var bricks: u64 = 0;
    var records: u64 = 0;
    for (mesh.voxel_levels, 0..) |l, n| {
        if (l.first_brick != bricks) return error.VoxelBricksMismatchLevels;
        if (n == 0) {
            for (l.origin) |o| if (!std.math.isFinite(o)) return error.VoxelLevelsNotHalving;
            if (!(l.voxel_size > 0 and std.math.isFinite(l.voxel_size))) return error.VoxelLevelsNotHalving;
            for (l.dims) |d| if (d == 0) return error.VoxelLevelsNotHalving;
        } else {
            const p = mesh.voxel_levels[n - 1];
            if (std.mem.eql(u32, &p.dims, &.{ 1, 1, 1 })) return error.VoxelLevelsNotHalving;
            if (!std.mem.eql(f32, &l.origin, &p.origin) or l.voxel_size != 2 * p.voxel_size) return error.VoxelLevelsNotHalving;
            for (l.dims, p.dims) |d, pd| if (d != pd / 2 + pd % 2) return error.VoxelLevelsNotHalving;
        }
        const bd = l.brickDims();
        const count = @as(u64, bd[0]) * bd[1] * bd[2]; // under 2^64: each factor is under 2^31
        if (count > mesh.bricks.len - bricks) return error.VoxelBricksMismatchLevels;
        if (l.first_voxel != records) return error.VoxelRecordsOutOfOrder;
        for (0..bd[2]) |bz| for (0..bd[1]) |by| for (0..bd[0]) |bx| {
            const b = mesh.bricks[@intCast(bricks + (bz * bd[1] + by) * bd[0] + bx)];
            const mask = b.bits();
            if (mask & ~inside(l.dims, .{ @intCast(bx), @intCast(by), @intCast(bz) }) != 0) return error.VoxelOutsideLevel;
            if (@as(u64, b.base) + @popCount(mask) > mesh.voxels.len) return error.VoxelBrickPastRecords;
            if (b.base != records) return error.VoxelRecordsOutOfOrder;
            records += @popCount(mask);
        };
        bricks += count;
    }
    if (bricks != mesh.bricks.len) return error.VoxelBricksMismatchLevels;
    if (records != mesh.voxels.len) return error.VoxelRecordsOutOfOrder;
    if (mesh.voxel_levels.len == 0) return;
    const last = mesh.voxel_levels[mesh.voxel_levels.len - 1];
    if (!std.mem.eql(u32, &last.dims, &.{ 1, 1, 1 })) return error.VoxelLastLevelNotOneVoxel;
}

/// The mask bits of brick `brick` that lie inside a level of `dims` voxels.
fn inside(dims: [3]u32, brick: [3]u32) u64 {
    var mask: u64 = 0;
    for (0..64) |bit| {
        const v = [3]u64{ brick[0] * 4 + bit % 4, brick[1] * 4 + bit / 4 % 4, brick[2] * 4 + bit / 16 };
        if (v[0] < dims[0] and v[1] < dims[1] and v[2] < dims[2]) mask |= @as(u64, 1) << @intCast(bit);
    }
    return mask;
}

/// `readDetailed` with every voxel error reported as `InvalidBakedMesh`: the two errors the engine's loader names.
pub fn read(blob: []const u8) error{ InvalidBakedMesh, UnsupportedBakedVersion }!Mesh {
    return readDetailed(blob) catch |err| switch (err) {
        error.UnsupportedBakedVersion => error.UnsupportedBakedVersion,
        else => error.InvalidBakedMesh,
    };
}

/// Packs `mesh` into a blob that `read` accepts. The caller (the bake tool) guarantees the rules above.
pub fn write(gpa: std.mem.Allocator, mesh: Mesh) ![]u8 {
    const names = comptime std.meta.fieldNames(Extra);
    var heads: [names.len]Section = undefined;
    var extra: [2 * names.len][]const u8 = @splat("");
    var section_count: u32 = 0;
    inline for (names, 0..) |name, i| if (@field(mesh, name).len > 0) {
        const data = std.mem.sliceAsBytes(@field(mesh, name));
        heads[i] = .{ .name = @splat(0), .size = data.len };
        heads[i].name[0..name.len].* = name[0..name.len].*;
        extra[2 * i ..][0..2].* = .{ std.mem.asBytes(&heads[i]), data };
        section_count += 1;
    };
    const header: Header = .{
        .vertex_count = @intCast(mesh.vertices.len + mesh.part_vertices.len),
        .index_count = @intCast(mesh.indices.len + mesh.part_indices.len),
        .cluster_count = @intCast(mesh.clusters.len + mesh.part_clusters.len),
        .material_count = @intCast(mesh.materials.len),
        .texture_count = @intCast(mesh.textures.len),
        .voxel_level_count = @intCast(mesh.voxel_levels.len),
        .brick_count = @intCast(mesh.bricks.len),
        .voxel_count = @intCast(mesh.voxels.len),
        .section_count = section_count,
        .bounds = mesh.bounds,
    };
    const sections = [_][]const u8{
        std.mem.asBytes(&header),
        std.mem.sliceAsBytes(mesh.vertices),
        std.mem.sliceAsBytes(mesh.part_vertices),
        std.mem.sliceAsBytes(mesh.indices),
        std.mem.sliceAsBytes(mesh.part_indices),
        std.mem.sliceAsBytes(mesh.clusters),
        std.mem.sliceAsBytes(mesh.part_clusters),
        std.mem.sliceAsBytes(mesh.materials),
        std.mem.sliceAsBytes(mesh.textures),
        mesh.texture_data,
        std.mem.sliceAsBytes(mesh.voxel_levels),
        std.mem.sliceAsBytes(mesh.bricks),
        std.mem.sliceAsBytes(mesh.voxels),
    } ++ extra;
    return std.mem.concat(gpa, u8, &sections);
}

/// A BC7 mode 6 block for the tests: red, green and blue from 0 to 255, alpha 0 to 255, both shared bits 1,
/// so the endpoints are black and white; every texel's index `index`.
fn bc7Test(index: u4) [16]u8 {
    var bits: u128 = 1 << 6;
    for (0..4) |c| bits |= @as(u128, 0x7f) << @intCast(7 + c * 14 + 7);
    bits |= 1 << 64; // p1; p0 stays 0, so endpoint 0 is 0
    bits |= @as(u128, index & 7) << 65;
    for (1..16) |i| bits |= @as(u128, index) << @intCast(64 + i * 4);
    var block: [16]u8 = undefined;
    std.mem.writeInt(u128, &block, bits, .little);
    return block;
}

/// Two levels of voxels for the tests: 2x1x1 voxels of 0.5, then one of 1, a brick each, three records.
const test_levels = [_]VoxelLevel{
    .{ .origin = .{ -1, -1, -1 }, .voxel_size = 0.5, .dims = .{ 2, 1, 1 }, .first_brick = 0, .first_voxel = 0 },
    .{ .origin = .{ -1, -1, -1 }, .voxel_size = 1, .dims = .{ 1, 1, 1 }, .first_brick = 1, .first_voxel = 2 },
};
const test_bricks = [_]Brick{ .{ .mask = .{ 0b11, 0 }, .base = 0 }, .{ .mask = .{ 1, 0 }, .base = 2 } };
const test_voxels = [_]Voxel{
    .{ .albedo = .{ 1, 2, 3 }, .coverage = .{ 4, 5, 6 }, .moment_diagonal = .{ 7, 8, 9 }, .moment_off_diagonal = .{ -1, -2, -3 }, .mean_normal = .{ 10, -11, 12 }, .roughness = 13 },
    .{ .albedo = .{ 255, 0, 0 }, .coverage = .{ 255, 255, 255 }, .moment_diagonal = .{ 0, 0, 0 }, .moment_off_diagonal = .{ 0, 0, 0 }, .mean_normal = .{ 0, 0, 0 }, .roughness = 0 },
    .{ .albedo = .{ 9, 9, 9 }, .coverage = .{ 1, 1, 1 }, .moment_diagonal = .{ 1, 1, 1 }, .moment_off_diagonal = .{ 127, -127, 0 }, .mean_normal = .{ -127, 0, 127 }, .roughness = 255 },
};

test "round trip, and read rejects truncated and corrupt blobs" {
    const gpa = std.testing.allocator;
    const n: [3]f32 = .{ 0, 0, 1 };
    const vertices = [_]Vertex{ .{ .position = .{ 0, 0, 0 }, .normal = n, .u = 0.25, .v = 1 }, .{ .position = .{ 1, 0, 0 }, .normal = n }, .{ .position = .{ 0, 1, 0 }, .normal = n } };
    const indices = [_]u32{ 0, 1, 2, 0, 1, 2 };
    const sphere: [4]f32 = .{ 0.5, 0.5, 0, 1 };
    const clusters = [_]Cluster{
        .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0.1, .parent_error = std.math.floatMax(f32), .index_offset = 3, .triangle_count_material = Cluster.pack(1, 1) },
        .{ .self_sphere = sphere, .parent_sphere = sphere, .self_error = 0, .parent_error = 0.1, .index_offset = 0, .triangle_count_material = Cluster.pack(1, 0) },
    };
    const materials = [_]Material{ .{}, .{ .base_color_texture = 1, .normal_texture = 0, .metallic_roughness_texture = 2, .alpha_cutoff = 0.5, .two_sided = 1, .finish = .{ .coat = 0.5 }, .finish_masked = 1 } };
    // A 2x1 linear texture (levels 2x1 and 1x1), a 1x1 sRGB one, and a 4x4 BC7 one (levels 4x4, 2x2 and 1x1, a block each).
    const textures = [_]Texture{
        .{ .width = 2, .height = 1, .mip_count = 2, .format = .rgba8_unorm, .offset = 0 },
        .{ .width = 1, .height = 1, .mip_count = 1, .format = .rgba8_srgb, .offset = 12 },
        .{ .width = 4, .height = 4, .mip_count = 3, .format = .bc7_unorm, .offset = 16 },
    };
    // Mode 6 blocks: endpoints black and white, every index 0, 15, then 7.
    const bc7_blocks = [3][16]u8{ bc7Test(0), bc7Test(15), bc7Test(7) };
    const texels = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 3, 4, 5, 6, 9, 9, 9, 9 } ++ bc7_blocks[0] ++ bc7_blocks[1] ++ bc7_blocks[2];
    const original: Mesh = .{
        .bounds = sphere,
        .vertices = &vertices,
        .indices = &indices,
        .clusters = &clusters,
        .materials = &materials,
        .textures = &textures,
        .texture_data = &texels,
        .voxel_levels = &test_levels,
        .bricks = &test_bricks,
        .voxels = &test_voxels,
    };
    const blob = try write(gpa, original);
    defer gpa.free(blob);
    const vertices_end = 60 + 3 * 32;
    const clusters_start = vertices_end + 6 * 4;
    const materials_start = clusters_start + 2 * 48;
    const textures_start = materials_start + 2 * 176;
    const data_start = textures_start + 3 * 24;
    const levels_start = data_start + 16 + 3 * 16;
    const bricks_start = levels_start + 2 * 48;
    try std.testing.expectEqual(@as(usize, bricks_start + 2 * 16 + 3 * 16), blob.len);

    const mesh = try read(blob);
    const again = try write(gpa, mesh);
    defer gpa.free(again);
    try std.testing.expectEqualSlices(u8, blob, again);
    try std.testing.expectEqual(@as(f32, 0.25), mesh.vertices[0].u);
    try std.testing.expectEqual(materials[1], mesh.materials[1]);
    try std.testing.expectEqual(@as(u32, 1), mesh.clusters[0].material());
    try std.testing.expectEqual(@as(u32, 1), mesh.clusters[0].triangleCount());
    try std.testing.expectEqualSlices(u8, &.{ 3, 4, 5, 6 }, mesh.textureLevel(0, 1));
    try std.testing.expectEqualSlices(u8, &.{ 9, 9, 9, 9 }, mesh.textureLevel(1, 0));
    try std.testing.expectEqualSlices(u8, &bc7_blocks[1], mesh.textureLevel(2, 1));
    try std.testing.expectEqual([4]u8{ 255, 255, 255, 255 }, decodeBc7(&bc7_blocks[1])[5]);
    try std.testing.expectEqual([4]u8{ 0, 0, 0, 0 }, decodeBc7(&bc7_blocks[0])[0]);
    try std.testing.expectEqual(test_levels[1], mesh.voxel_levels[1]);
    try std.testing.expectEqual(@as(u64, 1), mesh.bricks[1].bits());
    try std.testing.expectEqual(test_voxels[2], mesh.voxels[2]);
    // Unaligned, as `@embedFile` data can be.
    const shifted = try gpa.alloc(u8, blob.len + 1);
    defer gpa.free(shifted);
    @memcpy(shifted[1..], blob);
    try std.testing.expectEqual(@as(u32, 2), (try read(shifted[1..])).indices[2]);
    // A mesh without voxels is valid.
    var plain = original;
    plain.voxel_levels = &.{};
    plain.bricks = &.{};
    plain.voxels = &.{};
    const plain_blob = try write(gpa, plain);
    defer gpa.free(plain_blob);
    try std.testing.expectEqual(@as(usize, 0), (try read(plain_blob)).voxels.len);
    // Its texture data cut short, with nothing after it.
    plain.texture_data = texels[0 .. texels.len - 1];
    const short = try write(gpa, plain);
    defer gpa.free(short);
    try std.testing.expectError(error.TextureDataPastEnd, readDetailed(short));

    // One with a part that stands in two places.
    var parted = original;
    const places = [_]Place{ .{ .position = .{ 1, 2, 3 }, .scale = 2, .rotation = .{ 0, 0, 0, 1 }, .part = 0 }, .{ .position = .{ 0, 0, 0 }, .scale = 1, .rotation = .{ 0, 1, 0, 0 }, .part = 0 } };
    parted.part_vertices = &vertices;
    parted.part_indices = &indices;
    parted.part_clusters = &clusters;
    parted.parts = &.{.{ .bounds = sphere, .vertex_count = 3, .index_count = 6, .cluster_count = 2 }};
    parted.places = &places;
    const joints = @as([6]Joints, @splat(.{ .twig = 7 }));
    const follows = @as([6]Follow, @splat(.{ .at = .{ 1, 2, 3, 4 }, .share = .{ 100, 100, 50, 5 } }));
    parted.joints = &joints;
    parted.follows = &follows;
    const parted_blob = try write(gpa, parted);
    defer gpa.free(parted_blob);
    const whole = try read(parted_blob);
    try std.testing.expectEqual(@as(usize, 2), whole.clusters.len);
    try std.testing.expectEqual(clusters[1], whole.part(0).clusters[1]);
    try std.testing.expectEqual(places[1], whole.places[1]);
    try std.testing.expectEqual(joints[5], whole.joints[5]);
    try std.testing.expectEqual(follows[5], whole.follows[5]);
    for (0..parted_blob.len) |len| if (read(parted_blob[0..len])) |_| return error.TestUnexpectedResult else |_| {};
    const last_place = parted_blob.len - 2 * 16 - 6 * (16 + 12);
    std.mem.writeInt(u32, parted_blob[last_place - 4 ..][0..4], 1, .little); // a part past the table
    try std.testing.expectError(error.InvalidBakedMesh, read(parted_blob));
    std.mem.writeInt(u32, parted_blob[last_place - 4 ..][0..4], 0, .little);
    _ = try read(parted_blob);
    parted_blob[last_place] = 'k'; // a section by a name nobody knows
    try std.testing.expectError(error.InvalidBakedMesh, read(parted_blob));

    for (0..blob.len) |len| if (read(blob[0..len])) |_| return error.TestUnexpectedResult else |_| {};
    try std.testing.expectError(error.InvalidBakedMesh, read(shifted)); // one byte too many, and shifted

    const bad = try gpa.dupe(u8, blob);
    defer gpa.free(bad);
    const Corruption = struct { offset: usize, value: u32, err: Error = error.InvalidBakedMesh };
    const nan: u32 = @bitCast(std.math.nan(f32));
    const corruptions = [_]Corruption{
        .{ .offset = 0, .value = 0x4d4c4742 + 1 }, // magic
        .{ .offset = 4, .value = 7, .err = error.UnsupportedBakedVersion }, // an older version
        .{ .offset = 8, .value = 4, .err = error.TextureMipCountWrong }, // vertex count, so the texture records read shifted
        .{ .offset = 12, .value = 5 }, // index count not a multiple of three
        .{ .offset = 16, .value = 0xffff_ffff }, // cluster count overflowing 32 bits of length
        .{ .offset = 24, .value = 0xffff_ffff }, // texture count
        .{ .offset = vertices_end + 4, .value = 3 }, // an index past the last vertex
        .{ .offset = clusters_start + 40, .value = 4 }, // first cluster's triangles run past the indices
        .{ .offset = clusters_start + 40, .value = 0xffff_fffe }, // index offset that overflows 32 bits
        .{ .offset = clusters_start + 44, .value = Cluster.pack(0, 0) }, // empty cluster
        .{ .offset = clusters_start + 44, .value = Cluster.pack(max_triangles + 1, 0) },
        .{ .offset = clusters_start + 44, .value = Cluster.pack(1, 2) }, // material past the table
        .{ .offset = clusters_start + 36, .value = @bitCast(@as(f32, 0.05)) }, // clusters no longer sorted
        .{ .offset = clusters_start + 48 + 36, .value = nan },
        .{ .offset = materials_start + 176 + 16, .value = 3 }, // base colour texture past the table
        .{ .offset = materials_start + 176 + 20, .value = 7 }, // normal texture past the table
        .{ .offset = materials_start + 176 + 44, .value = 3 }, // two-sided flag past cloth
        .{ .offset = materials_start + 176 + 40, .value = nan }, // alpha cutoff
        .{ .offset = materials_start + 176 + 52, .value = nan }, // green let through
        .{ .offset = materials_start + 176 + 60, .value = 0 }, // the errors' scale
        .{ .offset = materials_start + 176 + 64, .value = nan }, // coat
        .{ .offset = materials_start + 176 + 152, .value = 0 }, // a leaf's lower side
        .{ .offset = materials_start + 176 + 168, .value = @bitCast(@as(f32, 1.5)) }, // brushed past 1
        .{ .offset = materials_start + 176 + 172, .value = 2 }, // masked flag not 0 or 1
        .{ .offset = textures_start, .value = 4, .err = error.TextureMipCountWrong }, // width, so the chain is one level short
        .{ .offset = textures_start, .value = 0, .err = error.TextureSizeInvalid },
        .{ .offset = textures_start, .value = max_texture_size * 2, .err = error.TextureSizeInvalid },
        .{ .offset = textures_start + 8, .value = 1, .err = error.TextureMipCountWrong }, // mip chain cut short
        .{ .offset = textures_start + 12, .value = 9, .err = error.TextureFormatUnknown },
        .{ .offset = textures_start + 12, .value = @backingInt(Format.bc7_unorm), .err = error.TextureSizeInvalid }, // 2x1 blocks
        .{ .offset = textures_start + 24 + 16, .value = 8, .err = error.TextureOffsetWrong }, // second texture overlapping the first
        .{ .offset = textures_start + 2 * 24 + 16, .value = 32, .err = error.TextureOffsetWrong }, // a gap before the third
        .{ .offset = textures_start + 2 * 24 + 4, .value = 6, .err = error.TextureSizeInvalid }, // not a whole number of blocks
        .{ .offset = textures_start + 24 + 12, .value = @backingInt(Format.rgba8_unorm), .err = error.TextureFormatWrongForUse }, // base colour not sRGB
        .{ .offset = textures_start + 12, .value = @backingInt(Format.rgba8_srgb), .err = error.TextureFormatWrongForUse }, // normal map sRGB
        .{ .offset = textures_start + 2 * 24 + 12, .value = @backingInt(Format.bc5_unorm), .err = error.TextureFormatWrongForUse }, // metallic-roughness in BC5
        .{ .offset = data_start + 16 + 16, .value = 1, .err = error.TextureBlockNotMode6 }, // the second level's block in mode 0
        .{ .offset = 28, .value = 0xffff_ffff, .err = error.VoxelCountsPastEnd }, // levels
        .{ .offset = 32, .value = 3, .err = error.VoxelCountsPastEnd }, // bricks
        .{ .offset = 36, .value = 4, .err = error.VoxelCountsPastEnd }, // records
        .{ .offset = 36, .value = 2 }, // records, leaving bytes over at the end
        .{ .offset = 40, .value = 1 }, // a section where the blob ends
        // Level 0 five voxels wide: two bricks, so level 1's first brick is wrong.
        .{ .offset = levels_start + 16, .value = 5, .err = error.VoxelBricksMismatchLevels },
        .{ .offset = levels_start + 48 + 28, .value = 0, .err = error.VoxelBricksMismatchLevels }, // level 1's first brick
        .{ .offset = levels_start + 48 + 12, .value = @bitCast(@as(f32, 1.5)), .err = error.VoxelLevelsNotHalving }, // voxel size
        .{ .offset = levels_start + 48 + 20, .value = 2, .err = error.VoxelLevelsNotHalving }, // dims, still one brick
        .{ .offset = levels_start + 48 + 4, .value = 0, .err = error.VoxelLevelsNotHalving }, // origin
        .{ .offset = levels_start, .value = nan, .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start + 12, .value = @bitCast(-std.math.inf(f32)), .err = error.VoxelLevelsNotHalving },
        .{ .offset = levels_start + 20, .value = 0, .err = error.VoxelLevelsNotHalving }, // dims 0
        .{ .offset = levels_start + 48 + 32, .value = 3, .err = error.VoxelRecordsOutOfOrder }, // level 1's first record, one off
        .{ .offset = levels_start + 48 + 32, .value = 1, .err = error.VoxelRecordsOutOfOrder },
        .{ .offset = levels_start + 32, .value = 1, .err = error.VoxelRecordsOutOfOrder },
        .{ .offset = bricks_start, .value = 0b101, .err = error.VoxelOutsideLevel }, // voxel (2, 0, 0) of a level 2 wide
        .{ .offset = bricks_start + 4, .value = 1, .err = error.VoxelOutsideLevel },
        .{ .offset = bricks_start, .value = 0b1, .err = error.VoxelRecordsOutOfOrder }, // one record fewer, so the next base is off
        .{ .offset = bricks_start, .value = 0, .err = error.VoxelRecordsOutOfOrder }, // records left over
        .{ .offset = bricks_start + 16 + 8, .value = 3, .err = error.VoxelBrickPastRecords },
        .{ .offset = bricks_start + 16 + 8, .value = 0xffff_ffff, .err = error.VoxelBrickPastRecords },
        .{ .offset = bricks_start + 16 + 8, .value = 1, .err = error.VoxelRecordsOutOfOrder },
    };
    for (corruptions) |c| {
        @memcpy(bad, blob);
        std.mem.writeInt(u32, bad[c.offset..][0..4], c.value, .little);
        std.testing.expectError(c.err, readDetailed(bad)) catch |err| {
            std.debug.print("corruption at offset {d} to {d}\n", .{ c.offset, c.value });
            return err;
        };
        // `read` names only the version.
        try std.testing.expectError(if (c.err == error.UnsupportedBakedVersion) c.err else error.InvalidBakedMesh, read(bad));
    }

    // Level structures no single word can break: a last level of several voxels, a level after the one of
    // one voxel, a brick no level owns, records no brick owns.
    const extra_level = test_levels ++ [1]VoxelLevel{.{ .origin = .{ -1, -1, -1 }, .voxel_size = 2, .dims = .{ 1, 1, 1 }, .first_brick = 2, .first_voxel = 3 }};
    const Variant = struct { levels: []const VoxelLevel, bricks: []const Brick, voxels: []const Voxel, err: Error };
    const variants = [_]Variant{
        .{ .levels = test_levels[0..1], .bricks = test_bricks[0..1], .voxels = test_voxels[0..2], .err = error.VoxelLastLevelNotOneVoxel },
        .{ .levels = &extra_level, .bricks = &(test_bricks ++ [1]Brick{.{ .mask = .{ 1, 0 }, .base = 3 }}), .voxels = &(test_voxels ++ test_voxels[0..1].*), .err = error.VoxelLevelsNotHalving },
        .{ .levels = &test_levels, .bricks = &(test_bricks ++ [1]Brick{.{ .mask = .{ 0, 0 }, .base = 3 }}), .voxels = &test_voxels, .err = error.VoxelBricksMismatchLevels },
        .{ .levels = &test_levels, .bricks = &test_bricks, .voxels = &(test_voxels ++ test_voxels[0..1].*), .err = error.VoxelRecordsOutOfOrder },
        .{ .levels = &.{}, .bricks = &.{}, .voxels = test_voxels[0..1], .err = error.VoxelRecordsOutOfOrder },
    };
    for (variants) |v| {
        var m = original;
        m.voxel_levels = v.levels;
        m.bricks = v.bricks;
        m.voxels = v.voxels;
        const b = try write(gpa, m);
        defer gpa.free(b);
        try std.testing.expectError(v.err, readDetailed(b));
    }
}
