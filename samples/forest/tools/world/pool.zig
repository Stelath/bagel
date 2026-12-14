//! Runs a row loop on every core. Each row is computed on its own, so the result never depends on
//! which thread ran it or how many there were.

const std = @import("std");

const max_threads = 32;

/// Threads to use; 0 means one per core. Set once before generating.
pub var threads: usize = 0;

pub fn forRows(rows: usize, context: anytype, comptime body: fn (@TypeOf(context), usize) void) void {
    const C = @TypeOf(context);
    const Worker = struct {
        fn run(ctx: C, next: *std.atomic.Value(usize), total: usize) void {
            while (true) {
                const row = next.fetchAdd(1, .monotonic);
                if (row >= total) return;
                body(ctx, row);
            }
        }
    };
    var next = std.atomic.Value(usize).init(0);
    const count = @max(1, @min(max_threads, if (threads == 0) std.Thread.getCpuCount() catch 1 else threads, rows));
    var spawned: [max_threads]?std.Thread = @splat(null);
    for (1..count) |t| spawned[t] = std.Thread.spawn(.{}, Worker.run, .{ context, &next, rows }) catch null;
    Worker.run(context, &next, rows);
    for (spawned[1..count]) |t| if (t) |thread| thread.join();
}

test forRows {
    var out: [1000]u32 = undefined;
    forRows(out.len, &out, struct {
        fn f(o: *[1000]u32, r: usize) void {
            o[r] = @intCast(r * r);
        }
    }.f);
    for (out, 0..) |v, r| try std.testing.expectEqual(@as(u32, @intCast(r * r)), v);
}
