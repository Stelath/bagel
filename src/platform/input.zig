//! Keyboard and mouse state, the same on desktop and in the browser. The entry points feed it from
//! SDL events or the page's events; the game reads it in `update`.

const std = @import("std");

/// A key by its USB HID usage ID, which is also SDL's scancode: a position on the keyboard, not a character.
pub const Key = enum(u8) {
    a = 4,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
    i,
    j,
    k,
    l,
    m,
    n,
    o,
    p,
    q,
    r,
    s,
    t,
    u,
    v,
    w,
    x,
    y,
    z,
    @"1",
    @"2",
    @"3",
    @"4",
    @"5",
    @"6",
    @"7",
    @"8",
    @"9",
    @"0",
    enter,
    escape,
    backspace,
    tab,
    space,
    minus,
    right = 79,
    left,
    down,
    up,
    left_ctrl = 224,
    left_shift,
    left_alt,
    left_super,
    right_ctrl,
    right_shift,
    right_alt,
    right_super,
    _,
};

pub const MouseButton = enum { left, middle, right };

pub const Input = struct {
    keys: std.StaticBitSet(256) = .empty,
    /// Those that went down since the last frame.
    fresh: std.StaticBitSet(256) = .empty,
    buttons: std.EnumSet(MouseButton) = .empty,
    /// Pointer movement since the last frame in window coordinates, x right and y down.
    mouse_delta: [2]f32 = .{ 0, 0 },
    /// Wheel steps since the last frame, positive away from the user.
    wheel: f32 = 0,

    pub fn held(self: *const Input, key: Key) bool {
        return self.keys.isSet(@backingInt(key));
    }

    /// Whether it went down in this frame: true for one frame, however long it is held.
    pub fn pressed(self: *const Input, key: Key) bool {
        return self.fresh.isSet(@backingInt(key));
    }

    pub fn buttonHeld(self: *const Input, button: MouseButton) bool {
        return self.buttons.contains(button);
    }

    /// `code` is a USB HID usage ID; keys past the table are ignored.
    pub fn setKey(self: *Input, code: u32, down: bool) void {
        if (code >= 256) return;
        if (down and !self.keys.isSet(code)) self.fresh.set(code);
        self.keys.setValue(code, down);
    }

    pub fn setButton(self: *Input, button: MouseButton, down: bool) void {
        self.buttons.setPresent(button, down);
    }

    pub fn moveMouse(self: *Input, dx: f32, dy: f32) void {
        self.mouse_delta[0] += dx;
        self.mouse_delta[1] += dy;
    }

    pub fn scroll(self: *Input, steps: f32) void {
        self.wheel += steps;
    }

    /// Starts a new frame: presses, movement and wheel count from zero, keys and buttons stay held.
    pub fn nextFrame(self: *Input) void {
        self.fresh = .empty;
        self.mouse_delta = .{ 0, 0 };
        self.wheel = 0;
    }
};

test "held state lasts across frames, presses, movement and wheel count per frame" {
    var input: Input = .{};
    input.setKey(@backingInt(Key.w), true);
    input.setKey(@backingInt(Key.left_shift), true);
    input.setKey(300, true); // past the table: ignored, not a crash
    input.setButton(.right, true);
    input.moveMouse(3, -2);
    input.moveMouse(1, 1);
    input.scroll(1);
    try std.testing.expect(input.held(.w) and input.held(.left_shift) and !input.held(.s));
    try std.testing.expect(input.pressed(.w) and !input.pressed(.s));
    try std.testing.expect(input.buttonHeld(.right) and !input.buttonHeld(.left));
    try std.testing.expectEqual([2]f32{ 4, -1 }, input.mouse_delta);
    try std.testing.expectEqual(1, input.wheel);

    input.nextFrame();
    input.setKey(@backingInt(Key.w), true); // the system repeats a key that is held
    try std.testing.expect(input.held(.w) and !input.pressed(.w) and input.buttonHeld(.right));
    try std.testing.expectEqual([2]f32{ 0, 0 }, input.mouse_delta);
    try std.testing.expectEqual(0, input.wheel);

    input.setKey(@backingInt(Key.w), false);
    input.setButton(.right, false);
    try std.testing.expect(!input.held(.w) and input.held(.left_shift) and !input.buttonHeld(.right));
}

test "key values are USB HID usage IDs" {
    try std.testing.expectEqual(4, @backingInt(Key.a));
    try std.testing.expectEqual(29, @backingInt(Key.z));
    try std.testing.expectEqual(30, @backingInt(Key.@"1"));
    try std.testing.expectEqual(39, @backingInt(Key.@"0"));
    try std.testing.expectEqual(44, @backingInt(Key.space));
    try std.testing.expectEqual(82, @backingInt(Key.up));
    try std.testing.expectEqual(231, @backingInt(Key.right_super));
}
