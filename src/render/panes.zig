//! Panes of glass (shaders/panes.slang), drawn over the shaded scene in a pass that is skipped when none is in sight:
//! seen through, mirroring what stands before them, with dirt that the sun lights. With light indoors (rooms.zig) rays
//! through its cells find what they mirror; without it they mirror the sky. What the last picture shows of it is taken from
//! there, sharp. They bend nothing; for what does, or is not flat, see glass.zig.

const std = @import("std");
const gpu = @import("../gpu.zig");
const math = @import("../math/math.zig");
const lod = @import("lod.zig");
const canopy = @import("canopy.zig");
const Rooms = @import("rooms.zig").Rooms;
const inFrustum = @import("water.zig").inFrustum;

/// A flat pane, seen from both sides.
pub const Pane = struct {
    /// One corner, and from it the pane's two edges.
    corner: math.Vec3,
    across: math.Vec3,
    up: math.Vec3,
    /// One behind the other.
    sheets: f32 = 1,
    /// Where the corner lies on the dirt map, and how far across and up reach on it.
    map: [4]f32 = .{ 0, 0, 1, 1 },
    /// The share dirt covers where the map's alpha is 1.
    dirt: f32 = 0,
    /// The share of light the wires of an insect screen over it stop, seen straight on.
    screen: f32 = 0,
};

/// What `paneLight` in shaders/rooms.slang reads: how many panes, then for each the plane it lies in, how far across and up
/// it a place lies, its sheets and its screen.
/// shortcut: only light by rays and through the cells loses to glass; have shadow.slang ask too once the sun's patches look
/// too bright on cards without rays.
pub const LightWords = [1 + max_panes * 14]u32;

pub fn lightWords(panes: []const Pane) LightWords {
    var words: LightWords = @splat(0);
    words[0] = @intCast(panes.len);
    for (panes, 0..) |p, i| {
        const n = math.normalize(math.cross(p.across, p.up));
        const across = p.across / @as(math.Vec3, @splat(math.dot(p.across, p.across)));
        const up = p.up / @as(math.Vec3, @splat(math.dot(p.up, p.up)));
        const own = at(n, math.dot(n, p.corner)) ++ at(across, math.dot(across, p.corner)) ++ at(up, math.dot(up, p.corner)) ++ [_]f32{ p.sheets, p.screen };
        words[1 + 14 * i ..][0..14].* = @bitCast(own);
    }
    return words;
}

/// shaders/panes.slang's `Pane`.
const Row = extern struct { corner: [4]f32, across: [4]f32, up: [4]f32, map: [4]f32 };

pub const max_panes = 64;
/// Cells of a pane along each edge.
const grid = 8;

pub const Panes = struct {
    panes: []Pane,
    count: u32 = 0,
    rows: gpu.Buffer,
    dirt: gpu.Texture,
    /// Without and with light indoors, the second made when that is first on.
    pipelines: [2]?gpu.RenderPipeline = @splat(null),
    mirror: gpu.RenderPipeline,

    /// `mirrored` is half as wide and high as the scene: what the panes show of the last picture.
    pub const Group = struct { rooms: bool, group: gpu.BindGroup, mirror: gpu.BindGroup, mirrored: gpu.Texture };
    const Sky = @import("sky.zig");

    /// `dirt` is a square of RGBA texels, sRGB: its colour, and its cover in alpha.
    pub fn init(d: *gpu.Device, allocator: std.mem.Allocator, panes: []const Pane, dirt: []const u8) !Panes {
        if (panes.len > max_panes) return error.TooManyPanes;
        const side = std.math.sqrt(dirt.len / 4);
        if (side == 0 or dirt.len != 4 * @as(usize, side) * side) return error.DirtMapSize;
        return .{
            .panes = try allocator.dupe(Pane, panes),
            .rows = try d.createBuffer(.{ .size = max_panes * @sizeOf(Row), .usage = .{ .storage = true, .copy_dst = true } }),
            .dirt = try canopy.mipTexture(d, allocator, dirt, side, .rgba8_unorm_srgb, false),
            .mirror = try d.createRenderPipeline(.{ .module = try d.createShaderModule(@embedFile("shaders/panes_mirror")), .vertex_entry = "vs_mirror", .fragment_entry = "fs_mirror", .color_format = .rgba16_float, .cull_mode = .none, .bindings = &([_]gpu.Binding{ .uniform, .storage, .texture, .texture } ++ Sky.bindings) }),
        };
    }

    pub fn deinit(self: *Panes, d: *gpu.Device, allocator: std.mem.Allocator) void {
        allocator.free(self.panes);
        d.destroyTexture(self.dirt);
    }

    /// For a scene of `size`; `air` is the sky's bindings, last in the pipelines. The group holds a texture of its own.
    pub fn bind(self: *Panes, d: *gpu.Device, view: gpu.Buffer, rooms: ?*const Rooms, scene: gpu.Texture, depth: gpu.Texture, size: [2]u32, air: [Sky.bindings.len]gpu.Resource) !Group {
        const sky = Sky.bindings;
        const own = [_]gpu.Binding{ .uniform, .storage, .texture, .texture };
        const slot = &self.pipelines[@intFromBool(rooms != null)];
        if (slot.* == null) slot.* = try d.createRenderPipeline(.{
            .module = try d.createShaderModule(if (rooms != null) @embedFile("shaders/panes_rooms") else @embedFile("shaders/panes")),
            .vertex_entry = "vs_main",
            .fragment_entry = "fs_main",
            .color_format = .rgba16_float,
            .depth = .{ .compare = .greater_equal, .write = false },
            .cull_mode = .none,
            .blend = .over,
            .bindings = if (rooms != null) &(own ++ Rooms.bindings ++ sky) else &(own ++ sky),
        });
        const mirrored = try d.createTexture(.{ .width = @divFloor(size[0] + 1, 2), .height = @divFloor(size[1] + 1, 2), .format = .rgba16_float, .usage = .{ .render_target = true, .sampled = true } });
        const resources = [_]gpu.Resource{ .{ .buffer = view }, .{ .buffer = self.rows }, .{ .texture = self.dirt }, .{ .texture = mirrored } };
        return .{
            .rooms = rooms != null,
            .mirrored = mirrored,
            .mirror = try d.createBindGroup(self.mirror, &(resources[0..2].* ++ [_]gpu.Resource{ .{ .texture = scene }, .{ .texture = depth } } ++ air)),
            .group = if (rooms) |r| try d.createBindGroup(slot.*.?, &(resources ++ r.resources() ++ air)) else try d.createBindGroup(slot.*.?, &(resources ++ air)),
        };
    }

    /// Sends the panes `v` may see, farthest first; true when there are any.
    pub fn prepare(self: *Panes, d: *gpu.Device, v: lod.View) bool {
        var seen: [max_panes]struct { far: f32, row: Row } = undefined;
        self.count = 0;
        for (self.panes) |p| {
            const ends = [_]math.Vec3{ p.corner, p.corner + p.across, p.corner + p.up, p.corner + p.across + p.up };
            if (!inFrustum(@min(ends[0], ends[1], ends[2], ends[3]), @max(ends[0], ends[1], ends[2], ends[3]), v.planes)) continue;
            seen[self.count] = .{ .far = math.length((ends[0] + ends[3]) / @as(math.Vec3, @splat(2)) - v.eye), .row = .{
                .corner = at(p.corner, p.sheets),
                .across = at(p.across, p.dirt),
                .up = at(p.up, p.screen),
                .map = p.map,
            } };
            self.count += 1;
        }
        const found = seen[0..self.count];
        std.mem.sort(@TypeOf(seen[0]), found, {}, struct {
            fn before(_: void, a: @TypeOf(seen[0]), b: @TypeOf(seen[0])) bool {
                return a.far > b.far;
            }
        }.before);
        for (found, 0..) |s, i| d.writeBuffer(self.rows, i * @sizeOf(Row), std.mem.asBytes(&s.row));
        return self.count > 0;
    }

    /// Finds what the panes mirror, while `scene` still holds the last picture and once `depth` is this one's.
    pub fn look(self: *const Panes, frame: *gpu.Frame, g: Group) void {
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = g.mirrored } });
        pass.setPipeline(self.mirror);
        pass.setBindGroup(g.mirror);
        pass.draw(6 * self.count, 1);
        pass.end();
    }

    pub fn draw(self: *const Panes, frame: *gpu.Frame, scene: gpu.Texture, depth: gpu.Texture, g: Group) void {
        var pass = frame.beginRenderPass(.{ .color = .{ .texture = scene, .load = .load }, .depth = .{ .texture = depth, .load = .load } });
        pass.setPipeline(self.pipelines[@intFromBool(g.rooms)].?);
        pass.setBindGroup(g.group);
        pass.draw(6 * grid * grid * self.count, 1);
        pass.end();
    }
};

fn at(v: math.Vec3, w: f32) [4]f32 {
    return .{ v[0], v[1], v[2], w };
}

test "shaders repeat these constants" {
    try @import("shared.zig").expectMirrored("panes.slang", .{.{ "GRID", grid }});
}
