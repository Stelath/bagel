pub const Passes = struct {
    names: [128][]const u8 = undefined,
    count: usize = 0,

    pub fn label(p: *Passes, name: []const u8) void {
        if (p.count == p.names.len) return;
        p.names[p.count] = name;
        p.count += 1;
    }
};
