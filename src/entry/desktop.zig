//! Desktop entry point. The engine owns `main`; the game supplies `init` and `update`.

const std = @import("std");
const bagel = @import("bagel");
const game = @import("game");

const Window = bagel.platform.Window;

const bench_frames = 300;
/// Drawn before those of a view with light indoors, untimed.
const warm_frames = 90;
/// A driver that has not met the game yet compiles all its shaders before the first frame, as the self-test's checks do before theirs.
const watchdog_seconds = 120;

/// Frames the self-test or the benchmark has finished, for `watchdog`.
var finished = std.atomic.Value(u32).init(0);

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var mode: []const u8 = "";
    // With `--size WIDTHxHEIGHT` the drawable is exactly that many pixels, whatever the window and screen.
    var fixed_size: ?[2]u32 = null;
    var windowed = false;
    // With `--sound` a `--sequence` also writes what it sounds like, as a WAV file beside it.
    var sound = false;
    var shot: Shot = .{};
    // Diagnostics: `--passes` times the benchmark pass by pass, `--split` says where its triangles go, `--without
    // PART` switches a part of culling, the sun's shadows or their cache, the indirect light, the scene's exposure
    // meter, the anti-aliasing, the world's canopy, its water, the water's ripples, the water that moves by itself, its grass, the lens or the grade off, `--tint-cascades` tints the sun's light by its shadow
    // cascade, `--error PX` draws clusters at that many pixels of error instead of one, `--switch PX` draws meshes from
    // their voxel form below that many pixels (0: never), `--scale S` draws the scene at S of the surface.
    var passes = false;
    var split = false;
    var culling: bagel.Culling = .{};
    var shadows: bagel.Shadows = .{};
    var show: bagel.Show = .picture;
    var effects: bagel.Effects = .{};
    var rays: ?u32 = null;
    var canopy = true;
    var lens = true;
    var grade = true;
    var scale: ?f32 = null;
    var error_px: ?f32 = null;
    var relax: ?f32 = null;
    var preset: bagel.Quality = .auto;
    var upscale: ?[]const u8 = null;
    var between: ?[]const u8 = null;
    var wind: ?f32 = null;
    var handover: ?f32 = null;
    var switch_px: ?f32 = null;
    var weather: ?bagel.Weather = null;
    var light_scene: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--window")) {
            windowed = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--smoke") or std.mem.eql(u8, args[i], "--bench")) {
            mode = args[i];
            continue;
        }
        if (std.mem.eql(u8, args[i], "--steady")) {
            shot.steady = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--passes")) {
            passes = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--split")) {
            split = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--tint-cascades")) {
            show = .cascades;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--sound")) {
            sound = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--times")) {
            shot.times = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--reference")) {
            shot.reference = true;
            continue;
        }
        if (std.mem.eql(u8, args[i], "--light-scene")) {
            // For the build: writes what the light is baked from, with the meshes where the rest of the arguments say.
            if (i + 1 >= args.len) return usage();
            light_scene = args[i + 1];
            bagel.findMeshes(args[i + 2 ..]);
            break;
        }
        const value: ?[]const u8 = if (i + 1 < args.len) args[i + 1] else null;
        if (std.mem.eql(u8, args[i], "--frame")) {
            shot.path = value orelse return usage();
        } else if (std.mem.eql(u8, args[i], "--view")) {
            var views: std.ArrayList(u32) = .empty;
            var parts = std.mem.splitScalar(u8, value orelse return usage(), ',');
            while (parts.next()) |v| try views.append(init.arena.allocator(), std.fmt.parseInt(u32, v, 10) catch return usage());
            shot.views = views.items;
        } else if (std.mem.eql(u8, args[i], "--without")) {
            switch (std.meta.stringToEnum(enum { occlusion, instances, clusters, frustum, cones, shadows, @"shadow-cache", @"contact-shadows", folds, @"soft-shadows", gi, @"baked-light", @"screen-bounce", probes, rooms, meter, taa, canopy, water, ripples, @"live-water", grass, lens, grade }, value orelse return usage()) orelse return usage()) {
                .occlusion => {
                    culling.instances = false;
                    culling.clusters = false;
                },
                .instances => culling.instances = false,
                .clusters => culling.clusters = false,
                .frustum => culling.frustum = false,
                .cones => culling.cones = false,
                .shadows => effects.shadows = false,
                .@"shadow-cache" => shadows.cache = false,
                .@"contact-shadows" => effects.contact_shadows = false,
                .folds => effects.folds = false,
                .@"soft-shadows" => effects.soft_shadows = false,
                .gi => effects.indirect_light = false,
                .@"baked-light" => effects.baked_light = false,
                .@"screen-bounce" => effects.screen_bounce = false,
                .probes => effects.irradiance_volume = false,
                .rooms => effects.rooms = false,
                .meter => effects.metering = false,
                .taa => effects.temporal_aa = false,
                .canopy => canopy = false,
                .water => effects.water = false,
                .ripples => effects.ripples = false,
                .@"live-water" => effects.live_water = false,
                .grass => effects.grass = false,
                .lens => lens = false,
                .grade => grade = false,
            }
        } else if (std.mem.eql(u8, args[i], "--show")) {
            var shows: std.ArrayList(bagel.Show) = .empty;
            var parts = std.mem.splitScalar(u8, value orelse return usage(), ',');
            while (parts.next()) |name| try shows.append(init.arena.allocator(), std.meta.stringToEnum(bagel.Show, name) orelse return usage());
            show = shows.items[0];
            shot.also = shows.items[1..];
        } else if (std.mem.eql(u8, args[i], "--error")) {
            error_px = std.fmt.parseFloat(f32, value orelse return usage()) catch return usage();
        } else if (std.mem.eql(u8, args[i], "--relax")) {
            relax = std.fmt.parseFloat(f32, value orelse return usage()) catch return usage();
        } else if (std.mem.eql(u8, args[i], "--scale")) {
            scale = std.fmt.parseFloat(f32, value orelse return usage()) catch return usage();
            if (!(scale.? > 0 and scale.? <= 1)) return usage();
        } else if (std.mem.eql(u8, args[i], "--sequence")) {
            shot.sequence = std.fmt.parseInt(u32, value orelse return usage(), 10) catch return usage();
        } else if (std.mem.eql(u8, args[i], "--warm")) {
            shot.warm = std.fmt.parseInt(u32, value orelse return usage(), 10) catch return usage();
        } else if (std.mem.eql(u8, args[i], "--rate")) {
            const rate = std.fmt.parseFloat(f64, value orelse return usage()) catch return usage();
            if (!(rate > 0)) return usage();
            shot.step = 1 / rate;
        } else if (std.mem.eql(u8, args[i], "--hold")) {
            shot.key = std.meta.stringToEnum(bagel.Key, value orelse return usage()) orelse return usage();
        } else if (std.mem.eql(u8, args[i], "--stop")) {
            shot.stop = std.fmt.parseInt(u32, value orelse return usage(), 10) catch return usage();
        } else if (std.mem.eql(u8, args[i], "--move")) {
            var parts = std.mem.splitScalar(u8, value orelse return usage(), ',');
            for (&shot.move) |*v| v.* = std.fmt.parseFloat(f32, parts.next() orelse return usage()) catch return usage();
        } else if (std.mem.eql(u8, args[i], "--handover")) {
            handover = std.fmt.parseFloat(f32, value orelse return usage()) catch return usage();
            if (!(handover.? > 0)) return usage();
        } else if (std.mem.eql(u8, args[i], "--upscaler")) {
            upscale = value orelse return usage();
        } else if (std.mem.eql(u8, args[i], "--between")) {
            between = value orelse return usage();
        } else if (std.mem.eql(u8, args[i], "--quality")) {
            preset = std.meta.stringToEnum(bagel.Quality, value orelse return usage()) orelse return usage();
        } else if (std.mem.eql(u8, args[i], "--wind")) {
            wind = std.fmt.parseFloat(f32, value orelse return usage()) catch return usage();
            if (!(wind.? >= 0 and wind.? <= 20)) return usage();
            shot.wind = wind;
        } else if (std.mem.eql(u8, args[i], "--weather")) {
            weather = switch (std.meta.stringToEnum(enum { clear, partly, overcast, foggy_morning, after_rain }, value orelse return usage()) orelse return usage()) {
                inline else => |name| @field(bagel.Weather, @tagName(name)),
            };
        } else if (std.mem.eql(u8, args[i], "--rays")) {
            rays = std.fmt.parseInt(u32, value orelse return usage(), 10) catch return usage();
        } else if (std.mem.eql(u8, args[i], "--switch")) {
            switch_px = std.fmt.parseFloat(f32, value orelse return usage()) catch return usage();
        } else if (std.mem.eql(u8, args[i], "--time")) {
            shot.time = std.fmt.parseFloat(f32, value orelse return usage()) catch return usage();
        } else if (std.mem.eql(u8, args[i], "--look")) {
            var parts = std.mem.splitScalar(u8, value orelse return usage(), ',');
            var look: [6]f32 = undefined;
            for (&look) |*v| v.* = std.fmt.parseFloat(f32, parts.next() orelse return usage()) catch return usage();
            shot.look = look;
        } else if (@hasDecl(game, "option") and try game.option(args[i], value orelse return usage())) {
            // The game's own.
        } else if (!std.mem.eql(u8, args[i], "--size")) {
            // A mistyped option must not turn a self-test into an ordinary windowed run.
            return usage();
        } else {
            i += 1;
            fixed_size = if (i < args.len) parseSize(args[i]) else null;
            if (fixed_size == null) {
                std.debug.print("--size wants WIDTHxHEIGHT in pixels, such as 1920x1080\n", .{});
                return 2;
            }
            continue;
        }
        i += 1;
        continue;
    }

    if (shot.key != null and (shot.path == null or shot.sequence == 0 or shot.look != null or !std.meta.eql(shot.move, [4]f32{ 0, 0, 0, 0 }))) return usage();
    if (sound and (shot.path == null or shot.sequence == 0 or shot.views.len > 1)) {
        std.debug.print("--sound writes FILE.wav beside --frame FILE.ppm --sequence N of one view\n", .{});
        return 2;
    }
    if (shot.times and (shot.path == null or shot.sequence == 0 or shot.views.len > 1)) {
        std.debug.print("--times writes how long each frame of --sequence N of one view took to --frame FILE.csv, and no pictures\n", .{});
        return 2;
    }
    const smoke = std.mem.eql(u8, mode, "--smoke");
    const bench = std.mem.eql(u8, mode, "--bench");
    // The self-test and the benchmark draw offscreen unless `--window` is given, so nothing on screen can slow
    // or stop them and no window pops up.
    const offscreen = (smoke or bench or shot.path != null or light_scene != null) and !windowed;
    // 1280 wide with the drawable's shape, so a `--size` frame shows unstretched.
    var window = try Window.open(bagel.name, if (offscreen) null else if (fixed_size) |s| .{ 1280, @max(1, 1280 * s[1] / s[0]) } else .{ 1280, 720 });
    defer window.close();
    // After the window: the watchdog's clock is SDL's, and SDL set up from two threads at once leaks a copy of the
    // environment.
    if (smoke or bench) (try std.Thread.spawn(.{}, watchdog, .{mode})).detach();
    var device = try bagel.gpu.Device.init(window.handle);
    defer device.deinit();
    if (fixed_size) |s| device.resize(s[0], s[1]);
    // The self-test and the benchmark take no input.
    var ignored: bagel.Input = .{};

    if (smoke) {
        const selftest = try init.gpa.create(bagel.SelfTest);
        defer init.gpa.destroy(selftest);
        try selftest.init(init.gpa, init.io, &device);
        defer selftest.deinit();
        const limit = @max(bagel.SelfTest.frame_limit, 4000);
        for (0..limit) |_| {
            _ = window.pump(&ignored);
            if (try selftest.frame()) |passed| return if (passed) 0 else 1;
            _ = finished.fetchAdd(1, .monotonic);
        }
        std.debug.print("self-test did not finish within {d} frames\n", .{limit});
        return 1;
    }

    var app = try bagel.App.init(init.gpa, init.io, &device);
    defer app.deinit();
    app.canopy = canopy;
    if (@hasDecl(game, "listen") and !bench and (sound or shot.path == null)) {
        app.audio = try init.gpa.create(bagel.audio.Mixer);
        app.audio.?.init();
        if (sound) app.audio.?.lead = sound_frames;
    }
    defer if (app.audio) |m| init.gpa.destroy(m);
    // Before the game's `init`, which may fit it to its world.
    if (weather) |w| app.environment.weather = w;
    if (wind) |speed| app.environment.weather.wind_speed = speed;
    try game.init(&app);
    if (light_scene) |path| {
        try game.update(&app, 0);
        for (0..4) |_| try app.render();
        try app.writeLightScene(path);
        return 0;
    }
    if (bagel.baked_light and effects.baked_light != false) app.loadLight() catch |err| std.log.warn("the baked light is not there, so the live light does it all: {t}", .{err});
    // An explicit clear-sky capture overrides a sample's default weather.
    if (weather) |w| if (!w.on()) {
        app.environment.weather = w;
        app.environment.exposure = app.environment.meteredExposure();
    };
    if (wind) |speed| app.environment.weather.wind_speed = speed;
    if (preset != .auto) app.setQuality(preset);
    if (upscale) |u| app.setUpscaler(u) catch {
        std.debug.print("this build has no package '{s}' for --upscaler; the engine's own is 'taa'\n", .{u});
        return 2;
    };
    if (between) |p| app.setBetween(p) catch {
        std.debug.print("this build has no package '{s}' for --between; 'none' is for drawn pictures alone\n", .{p});
        return 2;
    };
    if (handover) |metres| {
        if (metres > app.renderer.canopy_start) return usage();
        app.renderer.far.handover = metres;
    }
    app.renderer.culling = culling;
    app.setEffects(effects);
    if (!shadows.cache) app.renderer.shadows.cache = false;
    app.renderer.show = show;
    if (rays) |n| app.renderer.gi.rays = n;
    if (!lens) app.renderer.lens_on = false;
    if (!grade) app.renderer.grade_on = false;
    if (scale) |s| app.renderer.taa.scale = s;
    if (error_px) |px| app.error_px = px;
    if (relax) |r| {
        app.steady = null;
        app.relax = r;
    }
    if (switch_px) |px| app.renderer.far.switch_px = px;
    if (passes) device.timePasses(true);

    if (shot.path) |path| return writeFrames(&app, &device, init.io, path, shot);
    // The benchmark measures views 0 to 2 of `App.bench_view`, one after the other, or `--view`'s, once its world is
    // loaded.
    const views: []const u32 = if (shot.views.len > 0) shot.views else &.{ 0, 1, 2 };
    var measured: usize = 0;
    if (bench) try startBenchView(&app, views[0], shot);
    var start = bagel.platform.now();
    var last = start;
    var frames: u32 = 0;
    var gpu_seconds: f64 = 0;
    var gpu_frames: u32 = 0;
    var samples: [bench_frames]u64 = undefined;
    // Only play opens a device, once the game is ready.
    const speaker = if (app.audio) |m| bagel.Speaker.open(m) else null;
    defer if (speaker) |s| s.close();
    var breakdown: Breakdown = .{};
    while (window.pump(if (bench) &ignored else &app.input) and !app.quit) : (frames += 1) {
        if (bench and frames == bench_frames) {
            try printBench(&app, &device, offscreen, start, frames, gpu_seconds, gpu_frames);
            std.mem.sort(u64, &samples, {}, std.sort.asc(u64));
            const internal = app.renderer.taa.sceneSize(device.size());
            std.debug.print("scene {d}x{d}, what is far relaxed by {d:.3}, frame intervals ms: p50 {d:.2}, p95 {d:.2}, p99 {d:.2}, worst {d:.2}\n", .{ internal[0], internal[1], app.relax, milliseconds(samples[149]), milliseconds(samples[284]), milliseconds(samples[296]), milliseconds(samples[299]) });
            if (passes) breakdown.print();
            if (split) try bagel.split.print(&app, &device);
            measured += 1;
            if (measured == views.len) break;
            try startBenchView(&app, views[measured], shot);
            start = bagel.platform.now();
            last = start;
            frames = 0;
            gpu_seconds = 0;
            gpu_frames = 0;
            breakdown = .{};
            _ = device.gpuTime(); // a time from the readback frames of view 0
        }
        if (fixed_size == null and window.handle != null) {
            const s = window.pixelSize();
            if (s[0] > 0 and s[1] > 0 and !std.meta.eql(s, device.size())) device.resize(s[0], s[1]);
        }
        const now = bagel.platform.now();
        // A fixed step in the benchmark so every run sees the same camera path.
        const dt: f32 = if (bench) @floatCast(shot.step) else @floatCast(@as(f64, @floatFromInt(now - last)) / std.time.ns_per_s);
        last = now;
        app.frame_seconds = dt;
        try game.update(&app, dt);
        if (bench) {
            if (shot.look) |l| lookFrom(&app, l);
            moveCamera(&app.camera, app.camera, shot, frames);
        }
        listen(&app, dt);
        try app.render();
        if (bench) samples[frames] = bagel.platform.now() - now;
        if (device.gpuTime()) |t| {
            if (!bench or shot.steady) app.keepUp(t);
            gpu_seconds += t;
            gpu_frames += 1;
        }
        if (passes) breakdown.add(device.passTimes(), app.renderer.passLabels(), app.renderer.before_sky);
        _ = finished.fetchAdd(1, .monotonic);
    }
    return 0;
}

/// `--passes`: GPU time per kind of pass, summed over the benchmark's frames. A frame's times arrive with a later
/// frame, so labels wait as long: even with a still camera the frames differ, by the shadows that are drawn again. The sky's
/// passes are unlabelled and come after the first `before` labels.
const Breakdown = struct {
    // Every label `Renderer.pass_labels` can hold, and the sky.
    names: [129][]const u8 = undefined,
    seconds: [129]f64 = @splat(0),
    count: usize = 0,
    frames: u32 = 0,
    /// The labels of this frame and those before it, how many each has and how many of them come before the sky.
    waiting: [lag + 1][128][]const u8 = undefined,
    waits: [lag + 1]?usize = @splat(null),
    firsts: [lag + 1]usize = @splat(0),
    begun: usize = 0,

    const lag = bagel.gpu.Device.pass_lag;

    fn add(b: *Breakdown, times: ?[]const f64, new: []const []const u8, first: usize) void {
        @memcpy(b.waiting[b.begun % (lag + 1)][0..new.len], new);
        b.waits[b.begun % (lag + 1)] = new.len;
        b.firsts[b.begun % (lag + 1)] = first;
        b.begun += 1;
        const own = b.begun % (lag + 1);
        const t = times orelse return;
        const labels = b.waiting[own][0 .. b.waits[own] orelse return];
        if (t.len < labels.len) return;
        const sky = t.len - labels.len;
        const before = b.firsts[own];
        for (t, 0..) |seconds, i| b.at(if (i < before) labels[i] else if (i < before + sky) "sky" else labels[i - sky]).* += seconds;
        b.frames += 1;
    }

    fn at(b: *Breakdown, name: []const u8) *f64 {
        for (b.names[0..b.count], 0..) |n, i| if (std.mem.eql(u8, n, name)) return &b.seconds[i];
        b.names[b.count] = name;
        b.count += 1;
        return &b.seconds[b.count - 1];
    }

    fn print(b: *const Breakdown) void {
        std.debug.print("passes over {d} frames, ms per frame:", .{b.frames});
        for (b.names[0..b.count], b.seconds[0..b.count]) |n, s| std.debug.print(" {s} {d:.2};", .{ n, s * std.time.ms_per_s / @as(f64, @floatFromInt(@max(b.frames, 1))) });
        std.debug.print("\n", .{});
    }
};

/// What `--frame FILE` draws: the game's first view, or bench view `--view N`, or `--look` from x,y,z towards
/// x,y,z; several views, as `--view 9,12`, each into FILE with its number before the extension; at the game's time of
/// day or `--time HOURS` with the exposure metered for it. With `--sequence N`, N frames
/// one after the other, `--rate` a second (60), the camera moving by `--move DX,DY,DZ,TURN` (metres and radians to the right) each frame,
/// written as FILE with its frame's number before the extension, and with `--between` as FILE_between_NNN what is shown before it.
/// `--warm N` draws N more frames before those, neither written nor timed: smoke is in the air and snow thrown up by the first.
/// `--show A,B,...` writes the last frame once more in each further view type, as FILE_B.
/// `--reference` draws a 4x4 supersampled reference instead: 16 frames, each alone and at one point of a 4x4 grid in
/// the pixel, averaged as displayed. `--steady` lets `Quality.auto` work in the benchmark and `--times`, as in play.
const Shot = struct { key: ?bagel.Key = null, path: ?[]const u8 = null, views: []const u32 = &.{}, also: []const bagel.Show = &.{}, time: ?f32 = null, wind: ?f32 = null, look: ?[6]f32 = null, sequence: u32 = 0, warm: u32 = 0, stop: u32 = std.math.maxInt(u32), move: [4]f32 = @splat(0), reference: bool = false, times: bool = false, steady: bool = false, step: f64 = 1.0 / 60.0 };

fn usage() u8 {
    std.debug.print("the options are --smoke, --bench, --window, --size WIDTHxHEIGHT, --scale FRACTION, and --frame FILE.ppm with --view N[,N...], --look X,Y,Z,X,Y,Z, --time HOURS, --sequence N, --warm N, --rate FRAMES_A_SECOND, --hold KEY, --stop FRAME, --move DX,DY,DZ,TURN, --sound, --times and --reference, --quality auto|ultra|native|high|balanced|fast, --upscaler taa|PACKAGE, --between none|PACKAGE, --wind 0..20, --handover METRES, --weather clear|partly|overcast|foggy_morning|after_rain for the frame and the benchmark; for diagnostics --steady, --passes, --split, --without occlusion|instances|clusters|frustum|cones|shadows|shadow-cache|contact-shadows|folds|soft-shadows|gi|baked-light|screen-bounce|probes|rooms|meter|taa|canopy|water|ripples|live-water|grass|lens|grade, --tint-cascades, --show picture|cascades|plain|colour|normals|roughness|depth|clay|direct|indirect[,...], --error PIXELS, --relax SHARE, --switch PIXELS and --rays N, 0 for none; --time HOURS and --look also set the benchmark's time of day and camera, and --view N[,N...] the views it measures\n", .{});
    return 2;
}

// Derive each pose from the same starting point so capture and benchmark paths agree.
fn moveCamera(camera: *bagel.Camera, start: bagel.Camera, shot: Shot, frame: usize) void {
    if (frame == 0 or std.meta.eql(shot.move, [4]f32{ 0, 0, 0, 0 })) return;
    const n: f32 = @floatFromInt(@min(frame, shot.stop));
    const dir = start.target - start.position;
    const turn = shot.move[3] * n;
    camera.position = start.position + math.Vec3{ shot.move[0] * n, shot.move[1] * n, shot.move[2] * n };
    camera.target = camera.position + math.Vec3{ dir[0] * @cos(turn) - dir[2] * @sin(turn), dir[1], dir[0] * @sin(turn) + dir[2] * @cos(turn) };
}

/// Draws the views of `--frame`, all with one load of the game; each starts from the state the first did, so its
/// frame is the one a run of its own draws.
fn writeFrames(app: *bagel.App, device: *bagel.gpu.Device, io: std.Io, path: []const u8, shot: Shot) !u8 {
    if (shot.views.len < 2) return writeFrame(app, device, io, path, shot, if (shot.views.len == 1) shot.views[0] else null);
    const environment = app.environment;
    for (shot.views, 0..) |view, i| {
        // Its file again; and a game told to go where it is keeps the hour instead of setting the place's own.
        if (i > 0 and view == shot.views[i - 1]) continue;
        app.environment = environment;
        app.input = .{};
        try app.restart();
        const file = try numbered(app.allocator, path, "{d}", view);
        defer app.allocator.free(file);
        _ = try writeFrame(app, device, io, file, shot, view);
    }
    return 0;
}

/// `path` with `n` before its extension.
fn numbered(allocator: std.mem.Allocator, path: []const u8, comptime format: []const u8, n: usize) ![]u8 {
    const extension = std.fs.path.extension(path);
    return std.fmt.allocPrint(allocator, "{s}" ++ format ++ "{s}", .{ path[0 .. path.len - extension.len], n, extension });
}

/// Draws one view with its world loaded and writes the finished frame, read back from the GPU, as a PPM file.
fn writeFrame(app: *bagel.App, device: *bagel.gpu.Device, io: std.Io, path: []const u8, shot: Shot, view: ?u32) !u8 {
    app.bench_view = view;
    try game.update(app, 0);
    if (shot.look) |l| lookFrom(app, l);
    if (shot.wind) |speed| app.environment.weather.wind_speed = speed;
    if (shot.time) |t| {
        app.environment.time_of_day = t;
        app.environment.exposure = app.environment.meteredExposure();
    }
    if (shot.key != null) {
        app.bench_view = null;
        try game.update(app, 0);
    }
    try app.loadWorld();
    // A few frames first: the sky's tables and the world's uploads settle. Then the anti-aliasing's history starts
    // again and gathers 16 frames, the last read back.
    for (0..4) |_| try app.render();
    if (app.renderer.clipmap.rooms) |*rooms| if (!shot.reference) {
        rooms.near.hurry = true;
        for (0..bagel.settled_frames) |_| try app.render();
        rooms.near.hurry = false;
    };
    app.renderer.taa.cut();
    if (app.renderer.taa.on and !shot.reference) for (0..15) |_| try app.render();
    if (shot.times) return writeTimes(app, device, io, path, shot);
    const size = device.size();
    const average = try app.allocator.alloc(u8, @as(usize, size[0]) * size[1] * 4);
    defer app.allocator.free(average);
    const heard = try app.allocator.alloc(f32, if (app.audio != null) shot.sequence * 2 * sound_frames else 0);
    defer app.allocator.free(heard);
    const start = app.camera;
    const settled = app.frame_seconds;
    for (0..shot.warm + @max(shot.sequence, 1)) |drawn| {
        // Frame n is of the same moment at every rate: water moves before it is drawn, the wind after.
        if (drawn > 0) app.frame_seconds = shot.step;
        if (drawn == 1) app.environment.seconds += shot.step - settled;
        if (shot.key) |key| {
            app.input.nextFrame();
            app.input.setKey(@backingInt(key), drawn < shot.stop);
            try game.update(app, if (drawn == 0) 0 else @floatCast(shot.step));
        } else moveCamera(&app.camera, start, shot, drawn);
        if (drawn < shot.warm) {
            try app.render();
            continue;
        }
        const n = drawn - shot.warm;
        const name = if (shot.sequence == 0) path else try numbered(app.allocator, path, "_{d:0>3}", n);
        defer if (shot.sequence > 0) app.allocator.free(name);
        _ = try writePpm(device, io, name, if (shot.reference) try supersample(app, device, average) else try capture(app, device));
        if (app.renderer.between.made()) |made| if (shot.sequence > 0) {
            // What is shown before it, half a frame earlier.
            const earlier = try numbered(app.allocator, path, "_between_{d:0>3}", n);
            defer app.allocator.free(earlier);
            var frame = try device.beginFrame() orelse return error.NoReadback;
            frame.readTexture(made);
            frame.present();
            _ = try writePpm(device, io, earlier, try pixels(device));
        };
        if (app.audio) |m| {
            listen(app, 1.0 / 60.0);
            m.mix(heard[n * 2 * sound_frames ..][0 .. 2 * sound_frames]);
        }
    }
    if (heard.len > 0) try writeWav(app.allocator, io, path, heard);
    const first = app.renderer.show;
    const step = app.frame_seconds;
    defer app.renderer.show = first;
    defer app.frame_seconds = step;
    for (shot.also) |show| {
        app.renderer.show = show;
        app.frame_seconds = 0;
        app.renderer.taa.cut();
        if (app.renderer.taa.on) for (0..15) |_| try app.render();
        const extension = std.fs.path.extension(path);
        const name = try std.fmt.allocPrint(app.allocator, "{s}_{s}{s}", .{ path[0 .. path.len - extension.len], @tagName(show), extension });
        defer app.allocator.free(name);
        _ = try writePpm(device, io, name, try capture(app, device));
    }
    return 0;
}

/// `--times`: draws the sequence as play does, with nothing read back, and writes a line for each frame: milliseconds since the
/// last one, on the graphics card (of the last frame it finished) and in the game's own code.
fn writeTimes(app: *bagel.App, device: *bagel.gpu.Device, io: std.Io, path: []const u8, shot: Shot) !u8 {
    const file = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [1 << 12]u8 = undefined;
    var writer = file.writer(io, &buffer);
    const start = app.camera;
    var last = bagel.platform.now();
    var card: f64 = 0;
    for (0..shot.warm + shot.sequence) |n| {
        if (n == shot.warm) std.debug.print("times: begins\n", .{});
        const began = bagel.platform.now();
        if (shot.key) |key| {
            app.input.nextFrame();
            app.input.setKey(@backingInt(key), n < shot.stop);
            try game.update(app, if (n == 0) 0 else 1.0 / 60.0);
        } else moveCamera(&app.camera, start, shot, n);
        const updated = bagel.platform.now();
        try app.render();
        if (device.gpuTime()) |t| {
            if (shot.steady) app.keepUp(t);
            card = t * std.time.ms_per_s;
        }
        const now = bagel.platform.now();
        if (n >= shot.warm) try writer.interface.print("{d:.3},{d:.3},{d:.3}\n", .{ milliseconds(now - last), card, milliseconds(updated - began) });
        last = now;
    }
    std.debug.print("times: ends\n", .{});
    try writer.interface.flush();
    return 0;
}

const math = bagel.math;

/// Sound for a frame of a sequence, 60 a second.
const sound_frames = bagel.audio.rate / 60;

/// Lets the game place its sounds around the camera, if it makes any.
fn listen(app: *bagel.App, dt: f32) void {
    if (@hasDecl(game, "listen")) if (app.audio != null) game.listen(app, dt);
}

/// `samples`, left and right in turn, as 16-bit PCM in `path` with .wav for its extension.
fn writeWav(allocator: std.mem.Allocator, io: std.Io, path: []const u8, samples: []const f32) !void {
    const name = try std.fmt.allocPrint(allocator, "{s}.wav", .{path[0 .. path.len - std.fs.path.extension(path).len]});
    defer allocator.free(name);
    const file = try std.Io.Dir.cwd().createFile(io, name, .{});
    defer file.close(io);
    var buffer: [1 << 16]u8 = undefined;
    var writer = file.writer(io, &buffer);
    const w = &writer.interface;
    const bytes: u32 = @intCast(2 * samples.len);
    try w.writeAll("RIFF");
    try w.writeInt(u32, 36 + bytes, .little);
    try w.writeAll("WAVEfmt ");
    try w.writeInt(u32, 16, .little);
    for ([_]u16{ 1, 2 }) |v| try w.writeInt(u16, v, .little); // PCM, stereo
    for ([_]u32{ bagel.audio.rate, 4 * bagel.audio.rate }) |v| try w.writeInt(u32, v, .little);
    for ([_]u16{ 4, 16 }) |v| try w.writeInt(u16, v, .little);
    try w.writeAll("data");
    try w.writeInt(u32, bytes, .little);
    for (samples) |x| try w.writeInt(i16, @intFromFloat(@round(std.math.clamp(x, -1, 1) * 32767)), .little);
    try w.flush();
}

/// The frame as 16 frames, each alone and at one point of a 4x4 grid in the pixel, averaged as displayed, into `average`.
fn supersample(app: *bagel.App, device: *bagel.gpu.Device, average: []u8) ![]const u8 {
    // Subpixel samples share a single instant, including wind and exposure.
    const step = app.frame_seconds;
    defer app.frame_seconds = step;
    const t = &app.renderer.taa;
    const on = t.on;
    const scale = t.scale;
    defer {
        t.on = on;
        t.scale = scale;
        t.fixed = null;
    }
    t.on = true;
    t.scale = 1;
    const sum = try app.allocator.alloc(u16, average.len);
    defer app.allocator.free(sum);
    @memset(sum, 0);
    for (0..16) |k| {
        const g: [2]f32 = .{ @floatFromInt(k % 4), @floatFromInt(k / 4) };
        t.fixed = .{ (g[0] + 0.5) / 4 - 0.5, (g[1] + 0.5) / 4 - 0.5 };
        app.frame_seconds = if (k == 15) step else 0;
        for (sum, try capture(app, device)) |*s, b| s.* += b;
    }
    for (average, sum) |*a, s| a.* = @intCast((s + 8) / 16);
    return average;
}

/// Draws one frame and waits for it to be read back, so a sequence draws no frame between its captures.
fn capture(app: *bagel.App, device: *bagel.gpu.Device) ![]const u8 {
    app.capture = true;
    try app.render();
    return pixels(device);
}

fn pixels(device: *bagel.gpu.Device) ![]const u8 {
    for (0..10_000) |_| {
        if (device.readback()) |b| return b;
        bagel.platform.sdl.SDL_Delay(1);
    }
    return error.NoReadback;
}

fn writePpm(device: *bagel.gpu.Device, io: std.Io, path: []const u8, bytes: []const u8) !u8 {
    const size = device.size();
    const file = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [1 << 16]u8 = undefined;
    var writer = file.writer(io, &buffer);
    try writer.interface.print("P6\n{d} {d}\n255\n", .{ size[0], size[1] });
    const blue_first = device.colorFormat() == .bgra8_unorm;
    for (0..size[0] * size[1]) |p| {
        const c = bytes[p * 4 ..][0..3].*;
        try writer.interface.writeAll(&(if (blue_first) [3]u8{ c[2], c[1], c[0] } else c));
    }
    try writer.interface.flush();
    return 0;
}

/// Places the camera for bench view `v`, or at `--look` for every view, at the game's time of day or `--time`, and
/// loads the world around it, so every run times the same scene.
fn startBenchView(app: *bagel.App, v: u32, shot: Shot) !void {
    app.bench_view = v;
    app.renderer.taa.cut();
    try game.update(app, 0);
    if (shot.look) |l| lookFrom(app, l);
    if (shot.wind) |speed| app.environment.weather.wind_speed = speed;
    if (shot.time) |t| {
        app.environment.time_of_day = t;
        app.environment.exposure = app.environment.meteredExposure();
    }
    try app.loadWorld();
    // Light indoors begins with every cell at once and live water with seconds of waves, which is not what a player's frames cost.
    for (0..warm_frames) |_| try app.render();
    app.renderer.cascades.redraws = 0;
    app.renderer.cascades.sweeps = 0;
}

/// The camera from x, y, z towards x, y, z, as `--look` gives them.
fn lookFrom(app: *bagel.App, l: [6]f32) void {
    app.camera.position = l[0..3].*;
    app.camera.target = l[3..6].*;
}

/// Ends the program once no frame has finished for `watchdog_seconds`, so an automated run fails instead of hanging.
fn watchdog(mode: []const u8) void {
    var seen = finished.load(.monotonic);
    var since = bagel.platform.now();
    while (true) {
        bagel.platform.sdl.SDL_Delay(1000);
        const n = finished.load(.monotonic);
        if (n != seen) {
            seen = n;
            since = bagel.platform.now();
            continue;
        }
        if (bagel.platform.now() - since > watchdog_seconds * std.time.ns_per_s) {
            std.debug.print("{s}: no frame finished in {d} s, after {d} frames; most likely the frame is waiting in Device.beginFrame for the GPU to finish the last one (or, with --window, for the window system to hand out a drawable or swapchain image). Giving up.\n", .{ mode, watchdog_seconds, n });
            std.process.exit(1);
        }
    }
}

/// One line for the view just measured.
fn milliseconds(ns: u64) f64 {
    return @as(f64, @floatFromInt(ns)) / std.time.ns_per_ms;
}

fn printBench(app: *bagel.App, device: *bagel.gpu.Device, offscreen: bool, start: u64, frames: u32, gpu_seconds: f64, gpu_frames: u32) !void {
    const ms = @as(f64, @floatFromInt(bagel.platform.now() - start)) / std.time.ns_per_ms / @as(f64, @floatFromInt(@max(frames, 1)));
    const pacing = if (offscreen) "offscreen: not paced by the display, so this is how fast frames are produced" else "in a window, paced by the display";
    std.debug.print("bench view {d} at {d}x{d} {s}: {d} frames, {d:.2} ms per frame on average, ", .{ app.bench_view.?, device.size()[0], device.size()[1], pacing, frames, ms });
    if (gpu_frames == 0)
        std.debug.print("GPU time unavailable, ", .{})
    else
        std.debug.print("{d:.2} ms of GPU time per frame on average over {d} timed frames, ", .{ gpu_seconds * std.time.ms_per_s / @as(f64, @floatFromInt(gpu_frames)), gpu_frames });
    // Two numbers, never one: only the drawn ones answer the player.
    if (app.renderer.between.made() != null) std.debug.print("{d:.1} frames drawn a second and {d:.1} made to be shown, ", .{ std.time.ms_per_s / ms, 2 * std.time.ms_per_s / ms });
    // Read back over a few more frames from the last camera.
    app.requestDrawStats();
    const stats = for (0..100) |_| {
        try app.render();
        _ = finished.fetchAdd(1, .monotonic);
        if (app.drawStats()) |s| break s;
    } else return error.NoReadback;
    std.debug.print("in the last frame {d} instances of plain meshes visible, {d} cluster pairs drawn ({d} by occlusion's pass two) with {d} triangles, draw list {s}, {d} terrain patches with {d} triangles, {d} world instances loaded, {d} drawn as voxels with {d} splats\n", .{
        stats.instances,         stats.pairs,           stats.second_pairs,  stats.triangles, if (stats.overflow) "OVERFLOWED" else "did not overflow", stats.terrain_patches,
        stats.terrain_triangles, stats.world_instances, stats.far_instances, stats.splats,
    });
    if (app.renderer.streamed) |*s| std.debug.print("stream: {d} reserved, {d} dispatched including gaps, {d} loaded\n", .{ s.capacity(), s.activeEnd(), s.loaded() });
    for (stats.cascades, 0..) |c, k| std.debug.print("shadow cascade {d}, {d:.1} m: {d} instances, {d} cluster pairs with {d} triangles, {d} drawn as voxels with {d} splats, draw list {s}\n", .{
        k, if (app.renderer.cascades.drawn[k]) |d| d.square.radius else 0, c.instances, c.pairs, c.triangles, c.far_instances, c.splats, if (c.overflow) "OVERFLOWED" else "did not overflow",
    });
    if (app.renderer.grass) |*g| if (g.drawn()) {
        g.read = true;
        const counts = for (0..100) |_| {
            try app.render();
            _ = finished.fetchAdd(1, .monotonic);
            if (device.readback()) |bytes| break bagel.grass.Grass.counts(bytes);
        } else return error.NoReadback;
        const cap = g.lists();
        std.debug.print("grass: {d} tiles, blades {d} near, {d} mid, {d} far (each list holds {d}, {d}, {d}), {d} dropped\n", .{
            g.picked, counts[0], counts[1], counts[2], cap[0], cap[1], cap[2], (counts[0] -| cap[0]) + (counts[1] -| cap[1]) + (counts[2] -| cap[2]),
        });
    };
    if (app.renderer.gi.enabled) {
        const Clipmap = @TypeOf(app.renderer.clipmap);
        app.read = .{ .buffer = .{ app.renderer.clipmap.list, @sizeOf(Clipmap.Counts) } };
        const counts = for (0..100) |_| {
            try app.render();
            _ = finished.fetchAdd(1, .monotonic);
            if (device.readback()) |bytes| break std.mem.bytesToValue(Clipmap.Counts, bytes);
        } else return error.NoReadback;
        var excess: u64 = 0;
        for (counts) |n| excess += n -| Clipmap.max_contributors;
        std.debug.print("indirect light: last build per level {any}, {d} dropped\n", .{ counts, excess });
    }
    std.debug.print("since the view began, shadow cascades redrawn {d} times, the terrain's shadow swept {d}\n", .{ app.renderer.cascades.redraws, app.renderer.cascades.sweeps });
}

fn parseSize(text: []const u8) ?[2]u32 {
    var parts = std.mem.splitScalar(u8, text, 'x');
    const w = std.fmt.parseInt(u32, parts.next().?, 10) catch return null;
    const h = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
    return if (w > 0 and h > 0 and parts.next() == null) .{ w, h } else null;
}
