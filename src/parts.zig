const std = @import("std");

pub const Part = enum {
    surface,
    air,
    lights,
    textures,
    sky,
    rebuild,
    between,
    extra,
    frame,

    pub fn shades(part: Part) bool {
        return switch (part) {
            .surface, .air, .lights, .textures, .sky => true,
            .rebuild, .between, .extra, .frame => false,
        };
    }

    pub fn draws(part: Part) bool {
        return part == .extra or part == .frame;
    }
};

pub const Gpu = enum { metal, vulkan, webgpu };

pub const Kit = struct { target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, gpu: Gpu };

pub const Shader = struct { name: []const u8, suffix: []const u8 = "", defines: []const []const u8 = &.{}, only: ?Gpu = null, raw: bool = false };

pub const Made = struct { name: []const u8, make: *const fn (*std.Build, *std.Build) std.Build.LazyPath };

pub const Package = struct {
    part: Part,
    name: []const u8,
    module: []const u8,
    file: ?std.Build.LazyPath = null,
    make: ?*const fn (*std.Build, Kit) ?*std.Build.Module = null,
    spreads: bool = false,
    planet: bool = false,
    veils: bool = false,
    raw: bool = false,
    shaders: []const Shader = &.{},
    made: []const Made = &.{},
};

pub const Clashes = struct {
    surface: enum { refuse, last } = .refuse,
    air: enum { refuse, last, stack } = .refuse,
    lights: enum { refuse, last } = .refuse,
    textures: enum { refuse, last } = .refuse,
    sky: enum { refuse, last } = .refuse,
    rebuild: enum { refuse, first } = .refuse,
    between: enum { refuse, first } = .refuse,
    frame: enum { refuse, last } = .refuse,
};

pub const realistic: Package = .{ .part = .surface, .name = "Realistic", .module = "realistic" };
pub const haze: Package = .{ .part = .air, .name = "Haze", .module = "haze" };
pub const dust: Package = .{ .part = .air, .name = "Dusty", .module = "dust" };
pub const daylight: Package = .{ .part = .lights, .name = "Daylight", .module = "daylight" };
pub const lamps: Package = .{ .part = .lights, .name = "Lamps", .module = "lamps" };
pub const cel: Package = .{ .part = .surface, .name = "Cel", .module = "cel" };
pub const layered: Package = .{ .part = .surface, .name = "LayeredRealistic", .module = "layered" };
pub const people: Package = .{ .part = .surface, .name = "RealisticPeople", .module = "people", .spreads = true };
pub const plain: Package = .{ .part = .textures, .name = "Plain", .module = "plain" };
pub const varied: Package = .{ .part = .textures, .name = "Varied", .module = "varied" };
pub const dome: Package = .{ .part = .sky, .name = "Dome", .module = "dome" };
pub const planet: Package = .{ .part = .sky, .name = "WholePlanet", .module = "planet", .planet = true };
pub const nature: Package = .{ .part = .extra, .name = "Nature", .module = "nature" };
pub const footsteps: Package = .{ .part = .extra, .name = "Footsteps", .module = "footsteps" };
pub const windows: Package = .{ .part = .extra, .name = "Windows", .module = "windows", .shaders = &.{ .{ .name = "windows" }, .{ .name = "windows", .suffix = "_rooms", .defines = &.{ "WEATHER", "ROOMS" } } } };
pub const glass: Package = .{ .part = .extra, .name = "Glass", .module = "glass", .shaders = &.{ .{ .name = "glass" }, .{ .name = "glass", .suffix = "_weather", .defines = &.{"WEATHER"} } } };
pub const marks: Package = .{ .part = .extra, .name = "Marks", .module = "marks", .shaders = &.{.{ .name = "marks" }} };
pub const ground: Package = .{ .part = .extra, .name = "Ground", .module = "ground", .shaders = &.{
    .{ .name = "terrain", .raw = true },
    .{ .name = "terrain", .suffix = "_weather", .defines = &.{"WEATHER"}, .raw = true },
    .{ .name = "canopy", .raw = true },
    .{ .name = "canopy", .suffix = "_weather", .defines = &.{"WEATHER"}, .raw = true },
    .{ .name = "grassgen" },
    .{ .name = "grassgen", .suffix = "_wind", .defines = &.{"WIND"} },
    .{ .name = "grass", .raw = true },
    .{ .name = "grass", .suffix = "_weather", .defines = &.{"WEATHER"}, .raw = true },
    .{ .name = "grass", .suffix = "_wind", .defines = &.{"WIND"}, .raw = true },
    .{ .name = "grass", .suffix = "_weather_wind", .defines = &.{ "WEATHER", "WIND" }, .raw = true },
    .{ .name = "grasslight" },
    .{ .name = "grasslight", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "grasslight", .suffix = "_wind", .defines = &.{"WIND"} },
    .{ .name = "grasslight", .suffix = "_weather_wind", .defines = &.{ "WEATHER", "WIND" } },
    .{ .name = "contact" },
    .{ .name = "heightprobe" },
} };
pub const loose: Package = .{ .part = .extra, .name = "Loose", .module = "loose", .shaders = &.{
    .{ .name = "grainborn" },
    .{ .name = "grainempty" },
    .{ .name = "grainfly" },
    .{ .name = "grainclear" },
    .{ .name = "graindraw" },
    .{ .name = "graindraw", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "grainlarge" },
    .{ .name = "grainlarge", .suffix = "_front", .defines = &.{"FRONT"} },
    .{ .name = "grainlay" },
    .{ .name = "grainprobe" },
    .{ .name = "grainprobe", .suffix = "_take", .defines = &.{"TAKE"} },
    .{ .name = "veilclear" },
    .{ .name = "flowstep" },
    .{ .name = "airpress" },
    .{ .name = "airpress", .suffix = "_first", .defines = &.{"FIRST"} },
    .{ .name = "airpress", .suffix = "_turn", .defines = &.{"TURN"} },
    .{ .name = "airpress", .suffix = "_last", .defines = &.{"LAST"} },
    .{ .name = "flowlight" },
    .{ .name = "flowlight", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "flowfrost" },
    .{ .name = "flowfrost", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "packtiles" },
    .{ .name = "packtiles", .suffix = "_list", .defines = &.{"LIST"} },
    .{ .name = "packpress" },
    .{ .name = "packpress", .suffix = "_throw", .defines = &.{"THROW"} },
    .{ .name = "packflow" },
    .{ .name = "packflow", .suffix = "_move", .defines = &.{"MOVE"} },
    .{ .name = "packshape" },
    .{ .name = "packshape", .suffix = "_clear", .defines = &.{"CLEAR"} },
    .{ .name = "packdraw", .raw = true },
    .{ .name = "packdraw", .suffix = "_weather", .defines = &.{"WEATHER"}, .raw = true },
    .{ .name = "packtake" },
    .{ .name = "packtake", .suffix = "_landed", .defines = &.{"LANDED"} },
    .{ .name = "packlift" },
    .{ .name = "packprobe" },
} };
pub const plume: Package = .{ .part = .extra, .name = "Plume", .module = "plume", .veils = true, .shaders = &.{
    .{ .name = "plumenoise" },
    .{ .name = "plumestep" },
    .{ .name = "plumecarry" },
    .{ .name = "plumepress" },
    .{ .name = "plumepress", .suffix = "_first", .defines = &.{"FIRST"} },
    .{ .name = "plumepress", .suffix = "_turn", .defines = &.{"TURN"} },
    .{ .name = "plumepress", .suffix = "_last", .defines = &.{"LAST"} },
    .{ .name = "plumelight" },
    .{ .name = "plumelight", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "plumecells" },
    .{ .name = "plumeveil" },
    .{ .name = "plumeview" },
    .{ .name = "plumeview", .suffix = "_weather", .defines = &.{"WEATHER"} },
} };
pub const water: Package = .{ .part = .extra, .name = "Water", .module = "water", .made = &.{.{ .name = "wave", .make = breakingWave }}, .shaders = &.{
    .{ .name = "water" },
    .{ .name = "water", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "sea" },
    .{ .name = "sea", .suffix = "_throws", .defines = &.{"THROWS"} },
    .{ .name = "sea", .suffix = "_weather_throws", .defines = &.{ "WEATHER", "THROWS" } },
    .{ .name = "sea", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "cascadeflow" },
    .{ .name = "cascadeair" },
    .{ .name = "cascadefft" },
    .{ .name = "cascadefft", .suffix = "_column", .defines = &.{"COLUMN"} },
    .{ .name = "cascadeflip" },
    .{ .name = "cascademass" },
    .{ .name = "cascademass", .suffix = "_clear", .defines = &.{"CLEAR"} },
    .{ .name = "cascadeparcel" },
    .{ .name = "cascadeparcel", .suffix = "_start", .defines = &.{"START"} },
    .{ .name = "cascadeweave" },
    .{ .name = "cascadeweave", .suffix = "_clear", .defines = &.{"CLEAR"} },
    .{ .name = "cascadeweave", .suffix = "_veer", .defines = &.{"VEER"} },
    .{ .name = "cascadeweave", .suffix = "_veil", .defines = &.{"VEIL"} },
    .{ .name = "cascadepressure" },
    .{ .name = "cascadepressure", .suffix = "_divergence", .defines = &.{"DIVERGENCE"} },
    .{ .name = "cascadepressure", .suffix = "_black", .defines = &.{"BLACK"} },
    .{ .name = "cascadepressure", .suffix = "_apply", .defines = &.{"APPLY"} },
    .{ .name = "cascadepress" },
    .{ .name = "cascadepress", .suffix = "_first", .defines = &.{"FIRST"} },
    .{ .name = "cascadepress", .suffix = "_turn", .defines = &.{"TURN"} },
    .{ .name = "cascadepress", .suffix = "_last", .defines = &.{"LAST"} },
    .{ .name = "cascadevolume" },
    .{ .name = "cascadevolume", .suffix = "_parcels", .defines = &.{"PARCELS"} },
    .{ .name = "cascadevolume", .suffix = "_shine", .defines = &.{ "PARCELS", "SHINE" } },
    .{ .name = "cascadebounce" },
    .{ .name = "cascadesettle" },
    .{ .name = "cascadesettle", .suffix = "_haze", .defines = &.{"HAZE"} },
    .{ .name = "cascadedrops" },
    .{ .name = "cascadegrid" },
    .{ .name = "cascademist" },
    .{ .name = "cascademist", .suffix = "_dims", .defines = &.{"DIMS"} },
    .{ .name = "cascadeview" },
    .{ .name = "cascadespray" },
    .{ .name = "surfparcel" },
    .{ .name = "surfparcel", .suffix = "_crests", .defines = &.{"LIST"} },
    .{ .name = "surfparcel", .suffix = "_mark", .defines = &.{"MARK"} },
    .{ .name = "surfparcel", .suffix = "_count", .defines = &.{"COUNT"} },
    .{ .name = "surfbricks" },
    .{ .name = "surfbricks", .suffix = "_reset", .defines = &.{"RESET"} },
    .{ .name = "surfbricks", .suffix = "_number", .defines = &.{"NUMBER"} },
    .{ .name = "surfbricks", .suffix = "_args", .defines = &.{"ARGS"} },
    .{ .name = "surfbricks", .suffix = "_heaps", .defines = &.{"HEAPS"} },
    .{ .name = "surfview" },
    .{ .name = "surfview", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "plungefill" },
    .{ .name = "plungeview" },
    .{ .name = "plungeview", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "plungemoves" },
    .{ .name = "seagrid" },
    .{ .name = "seagrid", .suffix = "_throws", .defines = &.{"THROWS"} },
    .{ .name = "seabands" },
    .{ .name = "seabands", .suffix = "_fine", .defines = &.{"FINE"} },
    .{ .name = "livebed" },
    .{ .name = "livestep" },
    .{ .name = "livesides" },
    .{ .name = "livedeep" },
    .{ .name = "livesmooth" },
    .{ .name = "livefoam" },
    .{ .name = "livefoam", .suffix = "_throws", .defines = &.{"THROWS"} },
    .{ .name = "livespray" },
    .{ .name = "livespray", .suffix = "_throws", .defines = &.{"THROWS"} },
    .{ .name = "spray" },
    .{ .name = "spray", .suffix = "_weather", .defines = &.{"WEATHER"} },
    .{ .name = "livelay" },
    .{ .name = "lace" },
    .{ .name = "liveclear" },
    .{ .name = "liveshape" },
    .{ .name = "livestill" },
    .{ .name = "waterprobe" },
    .{ .name = "falls" },
    .{ .name = "falls", .suffix = "_weather", .defines = &.{"WEATHER"} },
} };
pub const extras = [_]Package{ nature, footsteps, glass, windows, marks, ground, loose, plume, water };
pub const shading = [_]Package{ realistic, haze, dust, daylight, lamps, cel, layered, people, plain, varied, dome, planet };

fn breakingWave(b: *std.Build, engine: *std.Build) std.Build.LazyPath {
    const breaker = b.createModule(.{ .root_source_file = engine.path("extras/water/breaker.zig") });
    const tool = b.addExecutable(.{ .name = "wave", .root_module = b.createModule(.{ .root_source_file = engine.path("extras/water/wave.zig"), .target = b.graph.host, .optimize = .ReleaseFast, .imports = &.{.{ .name = "breaker", .module = breaker }} }) });
    return b.addRunArtifact(tool).addOutputFileArg("wave.bin");
}

pub fn clash(use: []const Package, clashes: Clashes) ?[2]Package {
    for (use, 0..) |a, i| for (use[i + 1 ..]) |b| {
        if (a.part != b.part) continue;
        const refused = switch (a.part) {
            .surface => clashes.surface == .refuse,
            .air => clashes.air == .refuse,
            .lights => clashes.lights == .refuse,
            .textures => clashes.textures == .refuse,
            .sky => clashes.sky == .refuse,
            .rebuild => clashes.rebuild == .refuse,
            .between => clashes.between == .refuse,
            .extra => false,
            .frame => clashes.frame == .refuse,
        };
        if (refused) return .{ a, b };
    };
    return null;
}

pub fn source(arena: std.mem.Allocator, use: []const Package, clashes: Clashes) ![]const u8 {
    std.debug.assert(clash(use, clashes) == null);
    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    try w.writeAll("import lighting;\n");
    for (use) |p| try w.print("import {s};\n", .{p.module});
    for ([_]Package{ realistic, haze, daylight, plain, dome }) |own| {
        var does: ?[]const u8 = null;
        for (use) |p| if (p.part == own.part) {
            const stack = p.part == .air and clashes.air == .stack;
            does = if (does != null and stack) try std.fmt.allocPrint(arena, "Stacked<{s}, {s}>", .{ does.?, p.name }) else p.name;
        };
        if (does == null) try w.print("import {s};\n", .{own.module});
        try w.print("typealias {s} = {s};\n", .{ switch (own.part) {
            .surface => "SurfacePart",
            .air => "AirPart",
            .lights => "LightsPart",
            .textures => "TexturesPart",
            .sky => "SkyPart",
            .rebuild, .between, .extra, .frame => unreachable,
        }, does orelse own.name });
    }
    return out.written();
}

pub fn steps(arena: std.mem.Allocator, use: []const Package) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    try w.writeAll("const bagel = @import(\"bagel\");\n");
    var frame: []const u8 = "bagel.Realistic";
    for (use) |p| if (p.part == .frame) {
        frame = try std.fmt.allocPrint(arena, "@import(\"{s}\").{f}", .{ p.module, std.zig.fmtId(p.name) });
    };
    try w.print("pub const Frame = {s};\npub const Extras = struct {{", .{frame});
    for (use) |p| if (p.part == .extra) try w.print(" {f}: bagel.LayerOf(@import(\"{s}\")) = .{{}},", .{ std.zig.fmtId(p.module), p.module });
    try w.writeAll(" };\n");
    for ([_]Part{ .rebuild, .between }) |part| {
        try w.print("pub const {t}: []const bagel.Step = &.{{", .{part});
        for (use) |p| if (p.part == part) try w.print(" @import(\"{s}\").{f},", .{ p.module, std.zig.fmtId(p.name) });
        try w.writeAll(" };\n");
    }
    return out.written();
}

test "steps are listed for the engine" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const one: Package = .{ .part = .rebuild, .name = "sharp", .module = "vendor" };
    const two: Package = .{ .part = .rebuild, .name = "own", .module = "mine" };
    try std.testing.expect(clash(&.{ one, cel, two }, .{}) != null);
    try std.testing.expectEqual(null, clash(&.{ one, cel, two }, .{ .rebuild = .first }));
    const three: Package = .{ .part = .between, .name = "more", .module = "vendor" };
    try std.testing.expectEqual(null, clash(&.{ one, three }, .{}));
    try std.testing.expect(std.mem.endsWith(u8, try steps(arena.allocator(), &.{}), "pub const Extras = struct { };\npub const rebuild: []const bagel.Step = &.{ };\npub const between: []const bagel.Step = &.{ };\n"));
    try std.testing.expect(std.mem.endsWith(u8, try steps(arena.allocator(), &.{ one, cel, two, three }), "pub const rebuild: []const bagel.Step = &.{ @import(\"vendor\").sharp, @import(\"mine\").own, };\npub const between: []const bagel.Step = &.{ @import(\"vendor\").more, };\n"));
    try std.testing.expect(std.mem.indexOf(u8, try steps(arena.allocator(), &.{ nature, one, glass }), "pub const Extras = struct { nature: bagel.LayerOf(@import(\"nature\")) = .{}, glass: bagel.LayerOf(@import(\"glass\")) = .{}, };\n") != null);
}

test "a game's frame is the engine's until a package brings one" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const inked: Package = .{ .part = .frame, .name = "Inked", .module = "inked" };
    const other: Package = .{ .part = .frame, .name = "Other", .module = "other" };
    try std.testing.expect(std.mem.indexOf(u8, try steps(arena.allocator(), &.{cel}), "pub const Frame = bagel.Realistic;\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, try steps(arena.allocator(), &.{ cel, inked }), "pub const Frame = @import(\"inked\").Inked;\n") != null);
    try std.testing.expect(clash(&.{ inked, other }, .{}) != null);
    try std.testing.expect(std.mem.indexOf(u8, try steps(arena.allocator(), &.{ inked, other }), "pub const Frame = @import(\"other\").Other;\n") != null);
}

test "a game's parts are the engine's until a package does one" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const fog: Package = .{ .part = .air, .name = "Fog", .module = "fog" };
    try expectParts(&arena, "Realistic", "Haze", &.{}, .{});
    try expectParts(&arena, "Cel", "Haze", &.{cel}, .{});
    try expectParts(&arena, "Cel", "Fog", &.{ cel, fog }, .{});
    try std.testing.expect(std.mem.indexOf(u8, try source(arena.allocator(), &.{}, .{}), "typealias TexturesPart = Plain;\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, try source(arena.allocator(), &.{varied}, .{}), "typealias TexturesPart = Varied;\n") != null);
    try std.testing.expect(std.mem.endsWith(u8, try source(arena.allocator(), &.{}, .{}), "typealias SkyPart = Dome;\n"));
    try std.testing.expect(std.mem.endsWith(u8, try source(arena.allocator(), &.{planet}, .{}), "typealias SkyPart = WholePlanet;\n"));
    try std.testing.expect(std.mem.indexOf(u8, try source(arena.allocator(), &.{}, .{}), "typealias LightsPart = Daylight;\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, try source(arena.allocator(), &.{lamps}, .{}), "typealias LightsPart = Lamps;\n") != null);
}

test "two packages for one part need the game's word" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const fog: Package = .{ .part = .air, .name = "Fog", .module = "fog" };
    const two = clash(&.{ cel, haze, fog }, .{ .surface = .last }).?;
    try std.testing.expectEqualStrings("Haze", two[0].name);
    try std.testing.expectEqualStrings("Fog", two[1].name);
    try std.testing.expect(clash(&.{ realistic, cel }, .{ .air = .stack }) != null);
    try expectParts(&arena, "Realistic", "Fog", &.{ haze, fog }, .{ .air = .last });
    try expectParts(&arena, "Realistic", "Stacked<Stacked<Haze, Fog>, Haze>", &.{ haze, fog, haze }, .{ .air = .stack });
    try expectParts(&arena, "Cel", "Haze", &.{ realistic, cel }, .{ .surface = .last });
}

fn expectParts(arena: *std.heap.ArenaAllocator, surface: []const u8, air: []const u8, use: []const Package, clashes: Clashes) !void {
    try std.testing.expectEqual(null, clash(use, clashes));
    const text = try source(arena.allocator(), use, clashes);
    try std.testing.expect(std.mem.indexOf(u8, text, try std.fmt.allocPrint(arena.allocator(), "typealias SurfacePart = {s};\n", .{surface})) != null);
    try std.testing.expect(std.mem.indexOf(u8, text, try std.fmt.allocPrint(arena.allocator(), "typealias AirPart = {s};\n", .{air})) != null);
}
