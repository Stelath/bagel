const std = @import("std");
const gpu = @import("../gpu.zig");
const shared = @import("shared.zig");
const World = @import("../world/world.zig").World;
const Change = @import("../world/world.zig").Change;

pub const Kind = struct {
    mesh: ?u32,
    scale: f32 = 1,
};

pub const Target = struct {
    instances: gpu.Buffer,
    instance_meshes: gpu.Buffer,
    base: u32,
    empty: u32,
};

pub const Streamed = struct {
    instances: []const shared.Instance,
    offsets: []const u32,
    kinds: []Kind,
    starts: []u32,
    scratch: []shared.Instance,
    scratch_meshes: []u32,
    version: u32 = 0,

    pub fn init(allocator: std.mem.Allocator, world: *const World, kinds: []const Kind) !Streamed {
        std.debug.assert(kinds.len == world.index.kinds.count);
        const k = kinds.len + 1;
        const starts = try allocator.alloc(u32, world.slot_count * k);
        errdefer allocator.free(starts);
        for (0..world.slot_count) |slot| @memset(starts[slot * k ..][0..k], world.offsets[slot]);
        const scratch = try allocator.alloc(shared.Instance, world.slot_capacity);
        errdefer allocator.free(scratch);
        const scratch_meshes = try allocator.alloc(u32, world.slot_capacity);
        errdefer allocator.free(scratch_meshes);
        return .{ .instances = world.instances, .offsets = world.offsets, .kinds = try allocator.dupe(Kind, kinds), .starts = starts, .scratch = scratch, .scratch_meshes = scratch_meshes };
    }

    pub fn deinit(s: *Streamed, allocator: std.mem.Allocator) void {
        allocator.free(s.kinds);
        allocator.free(s.starts);
        allocator.free(s.scratch);
        allocator.free(s.scratch_meshes);
    }

    pub fn capacity(s: *const Streamed) u32 {
        return @intCast(s.instances.len);
    }

    pub fn slotStarts(s: *const Streamed, slot: usize) []const u32 {
        return s.starts[slot * (s.kinds.len + 1) ..][0 .. s.kinds.len + 1];
    }

    pub fn activeEnd(s: *const Streamed) u32 {
        var end = s.offsets.len - 1;
        while (end > 0) {
            end -= 1;
            const st = s.slotStarts(end);
            if (st[st.len - 1] > st[0]) return st[st.len - 1];
        }
        return 0;
    }

    pub fn loaded(s: *const Streamed) u64 {
        var n: u64 = 0;
        for (0..s.offsets.len - 1) |slot| {
            const st = s.slotStarts(slot);
            n += st[st.len - 1] - st[0];
        }
        return n;
    }

    pub fn apply(s: *Streamed, d: *gpu.Device, target: ?Target, changes: []const Change) void {
        s.version += @intCast(changes.len);
        for (changes) |c| {
            const k = s.kinds.len + 1;
            const st = s.starts[c.slot * k ..][0..k];
            if (c.region != null) @memcpy(st, c.starts) else @memset(st, s.offsets[c.slot]);
            if (target) |t| s.upload(d, t, c.slot);
        }
    }

    pub fn uploadAll(s: *Streamed, d: *gpu.Device, target: Target) void {
        for (0..s.offsets.len - 1) |slot| s.upload(d, target, @intCast(slot));
    }

    fn upload(s: *Streamed, d: *gpu.Device, t: Target, slot: u32) void {
        const st = s.slotStarts(slot);
        const first = s.offsets[slot];
        const meshes = s.scratch_meshes[0 .. s.offsets[slot + 1] - first];
        @memset(meshes, t.empty);
        for (s.kinds, 0..) |kind, k| {
            const mesh = kind.mesh orelse continue;
            for (st[k]..st[k + 1]) |i| {
                s.scratch[i - first] = s.instances[i];
                s.scratch[i - first].scale *= kind.scale;
                s.scratch_meshes[i - first] = mesh;
            }
        }
        const used = st[st.len - 1] - first;
        if (used > 0) d.writeBuffer(t.instances, (t.base + first) * @sizeOf(shared.Instance), std.mem.sliceAsBytes(s.scratch[0..used]));
        d.writeBuffer(t.instance_meshes, (t.base + first) * 4, std.mem.sliceAsBytes(meshes));
    }

    pub fn drawn(s: *const Streamed, i: usize) ?struct { shared.Instance, u32 } {
        if (i >= s.instances.len) return null;
        var slot: usize = 0;
        var end = s.offsets.len - 1;
        while (slot + 1 < end) {
            const mid = (slot + end) / 2;
            if (s.offsets[mid] <= i) slot = mid else end = mid;
        }
        const st = s.slotStarts(slot);
        for (s.kinds, 0..) |kind, k| if (i >= st[k] and i < st[k + 1]) {
            var inst = s.instances[i];
            inst.scale *= kind.scale;
            return .{ inst, kind.mesh orelse return null };
        };
        return null;
    }
};
