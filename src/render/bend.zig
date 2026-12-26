//! Bends baked meshes as the game runs: people, animals, flags. Each vertex of such a mesh goes with up to four moves
//! (`baked.Follow`), and shaders/bend.slang writes where they put it into the geometry stream before the frame is drawn, so
//! that the camera's view, shadows and light all see the same. The moves come from the game, or for people made by
//! tools/person from shaders/rig.slang, which needs only their joints and what their face does. Meshes that are not bent
//! cost nothing.

const std = @import("std");
const gpu = @import("../gpu.zig");
const baked = @import("baked");
const shared = @import("shared.zig");
const rigged = baked.rigged;

/// Where a point goes, as rows: a turn and then a shift.
pub const Move = [12]f32;
pub const still: Move = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0 };

/// What somebody does in one frame. Mirrors `Stance` in shaders/rig.slang.
pub const Stance = extern struct {
    /// Where each joint takes what hangs on it from how he was baked.
    joints: [rigged.joints]Move = @splat(still),
    shapes: [std.mem.alignForward(usize, rigged.shapes, 4)]f32 = @splat(0),
    /// The renderer's own.
    eyes: [2][4]f32 = @splat(@splat(0)),
    count: [4]u32 = @splat(0),
};
/// Mirrors `Bent` in shaders/bend.slang.
pub const Uniform = extern struct { first: u32, count: u32, fresh: u32, pad: u32 = 0 };

/// The most WebGPU allows, of which it dispatches no more than 65535 groups.
const width = 256;
pub const max_vertices = 65535 * width;

const Bent = struct {
    /// The baked mesh.
    mesh: u32,
    count: u32,
    moves: gpu.Buffer,
    move_count: u32,
    uniform: gpu.Buffer,
    person: ?Person = null,
    /// Of the stream, set when that is built.
    rest: ?gpu.Buffer = null,
    follows: ?gpu.Buffer = null,
    group: ?gpu.BindGroup = null,
    first: u32 = 0,
    fresh: bool = true,
    /// Frames left to bend it in: the one that brings a change, and one more, after which nothing is on its way any longer.
    due: u32 = changed,
    /// Whether this frame bent it.
    stirred: bool = false,

    const changed = 2;
    const Person = struct { eyes: [2][4]f32, points: u32, hairs: u32, stance: gpu.Buffer, stands: Stance = .{}, shape: gpu.BindGroup, move: gpu.BindGroup };
};

pub const Bender = struct {
    pipeline: gpu.ComputePipeline,
    rig: ?[2]gpu.ComputePipeline = null,
    bent: std.ArrayList(Bent) = .empty,

    pub fn init(d: *gpu.Device) !Bender {
        return .{ .pipeline = try d.createComputePipeline(.{
            .module = try d.createShaderModule(@embedFile("shaders/bend")),
            .entry = "cs_main",
            .workgroup_size = width,
            .bindings = &.{ .uniform, .storage, .storage, .storage, .storage },
        }) };
    }

    pub fn deinit(b: *Bender, gpa: std.mem.Allocator) void {
        b.bent.deinit(gpa);
    }

    /// Has baked mesh `mesh`, which is `m`, bent by `count` moves from now on. The number returned is the bend's.
    pub fn add(b: *Bender, d: *gpu.Device, gpa: std.mem.Allocator, mesh: u32, m: baked.Mesh, count: u32) !usize {
        if (m.follows.len == 0 or m.vertices.len > max_vertices) return error.MeshNotBendable;
        for (b.bent.items) |x| if (x.mesh == mesh) return error.MeshBentAlready;
        for (m.follows) |f| for (f.at) |at| if (at >= count) return error.MeshNotBendable;
        const moves = try gpa.alloc(Move, count);
        defer gpa.free(moves);
        @memset(moves, still);
        const buffer = try d.createBuffer(.{ .size = count * @sizeOf(Move), .usage = .{ .storage = true, .copy_dst = true } });
        d.writeBuffer(buffer, 0, std.mem.sliceAsBytes(moves));
        try b.bent.append(gpa, .{
            .mesh = mesh,
            .count = @intCast(m.vertices.len),
            .moves = buffer,
            .move_count = count,
            .uniform = try d.createBuffer(.{ .size = @sizeOf(Uniform), .usage = .{ .uniform = true, .copy_dst = true } }),
        });
        return b.bent.items.len - 1;
    }

    /// The same for somebody made by tools/person, whom `stand` moves.
    pub fn addPerson(b: *Bender, d: *gpu.Device, gpa: std.mem.Allocator, mesh: u32, m: baked.Mesh, r: rigged.Rig) !usize {
        if (b.rig == null) {
            const module = try d.createShaderModule(@embedFile("shaders/rig"));
            var pipelines: [2]gpu.ComputePipeline = undefined;
            for (&pipelines, [_][:0]const u8{ "cs_shape", "cs_move" }) |*p, entry| p.* = try d.createComputePipeline(.{
                .module = module,
                .entry = entry,
                .workgroup_size = width,
                .bindings = if (p == &pipelines[0]) &.{ .uniform, .storage, .storage, .storage } else &.{ .uniform, .storage, .storage, .storage, .storage },
            });
            b.rig = pipelines;
        }
        const count = r.header.points;
        const index = try b.add(d, gpa, mesh, m, count + 2 + r.header.hairs);
        const x = &b.bent.items[index];
        const stance = try d.createBuffer(.{ .size = @sizeOf(Stance), .usage = .{ .uniform = true, .copy_dst = true } });
        const parts = [_]gpu.Resource{
            .{ .buffer = stance },
            .{ .buffer = try upload(d, std.mem.sliceAsBytes(r.points)) },
            // Nobody without a face, but a buffer has to have something in it.
            .{ .buffer = try upload(d, if (r.deltas.len > 0) std.mem.sliceAsBytes(r.deltas) else &@as([8]u8, @splat(0))) },
            .{ .buffer = try d.createBuffer(.{ .size = @as(u64, count) * 16, .usage = .{ .storage = true } }) },
            .{ .buffer = x.moves },
        };
        x.person = .{ .eyes = r.header.eyes, .points = count, .hairs = r.header.hairs, .stance = stance, .shape = try d.createBindGroup(b.rig.?[0], parts[0..4]), .move = try d.createBindGroup(b.rig.?[1], &parts) };
        b.stand(d, index, .{});
        return index;
    }

    /// From the next frame on.
    pub fn stand(b: *Bender, d: *gpu.Device, index: usize, stance: Stance) void {
        const x = &b.bent.items[index];
        const p = &x.person.?;
        var full = stance;
        full.eyes = p.eyes;
        full.count[0..2].* = .{ p.points, p.hairs };
        if (std.meta.eql(full, p.stands)) return;
        p.stands = full;
        x.due = Bent.changed;
        d.writeBuffer(p.stance, 0, std.mem.asBytes(&full));
    }

    /// From the next frame on, by the game's own moves.
    pub fn move(b: *Bender, d: *gpu.Device, index: usize, moves: []const Move) void {
        const x = &b.bent.items[index];
        std.debug.assert(moves.len == x.move_count and x.person == null);
        d.writeBuffer(x.moves, 0, std.mem.sliceAsBytes(moves));
        x.due = Bent.changed;
    }

    pub fn of(b: *const Bender, mesh: u32) ?*const Bent {
        for (b.bent.items) |*x| if (x.mesh == mesh) return x;
        return null;
    }

    /// Takes over the vertices of the bent mesh `mesh`, if it is one, which start at `first` in the new stream's `vertices`.
    pub fn lay(b: *Bender, d: *gpu.Device, mesh: usize, m: baked.Mesh, as_baked: []const shared.FoliageVertex, vertices: gpu.Buffer, first: u32) !void {
        const x = for (b.bent.items) |*x| {
            if (x.mesh == mesh) break x;
        } else return;
        if (x.rest == null) {
            x.rest = try upload(d, std.mem.sliceAsBytes(as_baked));
            x.follows = try upload(d, std.mem.sliceAsBytes(m.follows));
        }
        x.first = first;
        x.fresh = true;
        x.due = Bent.changed;
        x.group = try d.createBindGroup(b.pipeline, &.{ .{ .buffer = x.uniform }, .{ .buffer = x.rest.? }, .{ .buffer = x.follows.? }, .{ .buffer = x.moves }, .{ .buffer = vertices } });
    }

    pub fn draw(b: *Bender, d: *gpu.Device, frame: *gpu.Frame) void {
        var any = false;
        for (b.bent.items) |*x| {
            x.stirred = x.due > 0 and x.group != null;
            x.due -|= @intFromBool(x.stirred);
            any = any or x.stirred;
        }
        if (!any) return;
        // A pass waits for the one before it.
        for ([_]enum { shape, move, bend }{ .shape, .move, .bend }) |step| {
            var pass = frame.beginComputePass();
            for (b.bent.items) |*x| {
                if (!x.stirred) continue;
                const pipeline, const group, const count = switch (step) {
                    .shape, .move => |s| from: {
                        const p = x.person orelse continue;
                        break :from .{ b.rig.?[@intFromBool(s == .move)], if (s == .move) p.move else p.shape, if (s == .move) p.points + 2 + p.hairs else p.points };
                    },
                    .bend => .{ b.pipeline, x.group orelse continue, x.count },
                };
                if (step == .bend) {
                    d.writeBuffer(x.uniform, 0, std.mem.asBytes(&Uniform{ .first = x.first, .count = x.count, .fresh = @intFromBool(x.fresh) }));
                    x.fresh = false;
                }
                pass.setPipeline(pipeline);
                pass.setBindGroup(group);
                pass.dispatch(std.math.divCeil(u32, count, width) catch unreachable);
            }
            pass.end();
        }
    }

    fn upload(d: *gpu.Device, bytes: []const u8) !gpu.Buffer {
        const buffer = try d.createBuffer(.{ .size = bytes.len, .usage = .{ .storage = true, .copy_dst = true } });
        d.writeBuffer(buffer, 0, bytes);
        return buffer;
    }
};
