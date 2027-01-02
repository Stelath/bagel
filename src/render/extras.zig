const std = @import("std");
const gpu = @import("../gpu.zig");

pub const Extras = @import("packages").Extras;
const names = @typeInfo(Extras).@"struct".field_names;

pub const Place = enum { simulate, depth, shadow, surface, colour, seeThrough, afterSmoothing };

pub fn LayerOf(comptime extra: type) type {
    if (!@hasDecl(extra, "Layer")) return struct {};
    inline for (comptime std.enums.values(Place)) |p| if (@hasDecl(extra.Layer, @tagName(p))) return extra.Layer;
    @compileError(@typeName(extra) ++ ".Layer draws at no place a frame has; Place in src/render/extras.zig lists them");
}

pub fn Facts(comptime place: Place) type {
    return struct {
        made: Made = none,

        const Self = @This();
        const Made = made: {
            var types: [names.len]type = undefined;
            for (&types, 0..) |*T, i| T.* = ?fact(i, place);
            break :made @Tuple(&types);
        };
        const none = none: {
            var all: Made = undefined;
            for (0..names.len) |i| all[i] = null;
            break :none all;
        };

        pub fn of(self: Self, comptime T: type) ?T {
            return if (comptime maker(T, place)) |i| self.made[i] else null;
        }
    };
}

pub fn ask(extras: *Extras, comptime place: Place, given: anytype) !Facts(place) {
    var facts: Facts(place) = .{};
    inline for (names, 0..) |name, i| if (comptime has(i, place)) {
        const answer = @field(@FieldType(Extras, name), @tagName(place));
        var args: std.meta.ArgsTuple(@TypeOf(answer)) = undefined;
        args[0] = &@field(extras, name);
        inline for (1..args.len) |k| args[k] = hand(@TypeOf(args[k]), i, place, given, facts);
        const made = try @call(.auto, answer, args);
        if (@TypeOf(made) != void) facts.made[i] = made;
    };
    return facts;
}

fn hand(comptime P: type, comptime i: usize, comptime place: Place, given: anytype, facts: Facts(place)) P {
    const maybe = @typeInfo(P) == .optional;
    const T = if (maybe) @typeInfo(P).optional.child else P;
    return switch (comptime source(T, maybe, i, place, @TypeOf(given))) {
        .given => |k| given[k],
        .earlier => |k| given[k].of(T) orelse if (maybe) null else unreachable,
        .here => facts.of(T) orelse if (maybe) null else unreachable,
        .nobody => null,
    };
}

const Source = union(enum) { given: usize, earlier: usize, here, nobody };

fn source(comptime T: type, comptime maybe: bool, comptime i: usize, comptime place: Place, comptime Given: type) Source {
    const who = names[i] ++ "." ++ @tagName(place);
    const types = @typeInfo(Given).@"struct".field_types;
    for (types, 0..) |G, k| {
        if (G == T or (maybe and G == ?T)) return .{ .given = k };
        if (@typeInfo(G) == .pointer and T == *const @typeInfo(G).pointer.child) return .{ .given = k };
    }
    for (std.enums.values(Place)) |p| if (maker(T, p)) |at| {
        if (!maybe and !always(at, p)) @compileError(who ++ " needs " ++ short(T) ++ ", which " ++ names[at] ++ " doesn't always make. Take ?" ++ short(T) ++ ".");
        if (p != place) {
            for (types, 0..) |G, k| if (G == Facts(p)) return .{ .earlier = k };
            continue;
        }
        if (at < i) return .here;
        @compileError(who ++ " takes " ++ short(T) ++ ", which " ++ names[at] ++ " makes later. List " ++ names[at] ++ " before " ++ names[i] ++ " in `use`.");
    };
    if (maybe) return .nobody;
    @compileError(who ++ " needs " ++ short(T) ++ ", and neither the frame nor another extra in `use` gives it.");
}

fn maker(comptime T: type, comptime place: Place) ?usize {
    var found: ?usize = null;
    for (names, 0..) |name, i| if (fact(i, place) == T) {
        if (found) |first| @compileError(names[first] ++ " and " ++ name ++ " both make " ++ short(T) ++ ". Take one of them out of `use`.");
        found = i;
    };
    return found;
}

fn fact(comptime i: usize, comptime place: Place) type {
    if (!has(i, place)) return void;
    const T = answerOf(i, place);
    return if (@typeInfo(T) == .optional) @typeInfo(T).optional.child else T;
}

fn always(comptime i: usize, comptime place: Place) bool {
    return @typeInfo(answerOf(i, place)) != .optional;
}

fn answerOf(comptime i: usize, comptime place: Place) type {
    const answer = @TypeOf(@field(@FieldType(Extras, names[i]), @tagName(place)));
    return @typeInfo(@typeInfo(answer).@"fn".return_type.?).error_union.payload;
}

fn has(comptime i: usize, comptime place: Place) bool {
    return @hasDecl(@FieldType(Extras, names[i]), @tagName(place));
}

pub fn expectFrame(comptime Frame: type) void {
    const frame = short(Frame);
    if (!@hasField(Frame, "solids")) @compileError(frame ++ " has no `solids: bagel.steps.Solids`, which holds the game's meshes.");
    if (!@hasDecl(Frame, "places")) @compileError(frame ++ " has no `pub const places`, the places it asks the extras at.");
    for (names, 0..) |name, i| for (std.enums.values(Place)) |p| {
        if (has(i, p) and std.mem.findScalar(Place, Frame.places, p) == null)
            @compileError(name ++ " draws at ." ++ @tagName(p) ++ ", a place " ++ frame ++ " doesn't have. Ask there and add it to `places`, or take " ++ name ++ " out of `use`.");
    };
}

pub fn expectOrder() void {
    @setEvalBranchQuota(100_000);
    for (names, 0..) |clear, i| {
        if (!@hasDecl(@FieldType(Extras, clear), "see_through")) continue;
        for (names[i + 1 ..], i + 1..) |later, k| {
            if (@hasDecl(@FieldType(Extras, later), "see_through")) continue;
            for (std.enums.values(Place)) |p| if (has(i, p) and has(k, p))
                @compileError(later ++ " would be drawn over " ++ clear ++ ", which is there to be seen through. List " ++ later ++ " before " ++ clear ++ " in `use`.");
        }
    }
}

pub fn expectPlaces(comptime Stage: type) void {
    @setEvalBranchQuota(100_000);
    for (names) |name| {
        const Layer = @FieldType(Extras, name);
        for (@typeInfo(Layer).@"struct".decl_names) |decl| {
            const D = @TypeOf(@field(Layer, decl));
            if (@typeInfo(D) != .@"fn" or std.meta.stringToEnum(Place, decl) != null) continue;
            for (@typeInfo(D).@"fn".param_types) |P| if (P == *const Stage)
                @compileError(name ++ "." ++ decl ++ " takes the Stage, and a frame has no place of that name.");
        }
    }
}

fn short(comptime T: type) []const u8 {
    const full = @typeName(T);
    return full[if (std.mem.findScalarLast(u8, full, '.')) |dot| dot + 1 else 0..];
}

pub fn any(comptime what: []const u8) bool {
    for (names) |name| if (@hasDecl(@FieldType(Extras, name), what)) return true;
    return false;
}

pub fn each(of: anytype, comptime what: []const u8, given: anytype) !void {
    const Of = @typeInfo(@TypeOf(of)).pointer.child;
    inline for (@typeInfo(Of).@"struct".field_names) |name| {
        const F = @FieldType(Of, name);
        const T = if (@typeInfo(F) == .optional) @typeInfo(F).optional.child else F;
        if (comptime @typeInfo(T) == .@"struct" and @hasDecl(T, what)) {
            const field = &@field(of, name);
            const there: ?*T = if (F == T) field else if (field.*) |*x| x else null;
            if (there) |x| {
                const made = @call(.auto, @field(T, what), .{x} ++ given);
                if (@TypeOf(made) != void) try made;
            }
        }
    }
}

pub const tests = list: {
    var all: []const type = &.{};
    for (names) |name| {
        const Layer = @FieldType(Extras, name);
        if (@hasDecl(Layer, "tests")) all = all ++ Layer.tests;
    }
    break :list all;
};
