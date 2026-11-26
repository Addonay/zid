//! Input and geometry shared by Zid's window host and views.
const std = @import("std");
pub const zui = @import("zui");
pub const Modifiers = zui.Modifiers;
pub threadlocal var modifiers: Modifiers = .{};

pub const IRect = struct { x: i32, y: i32, w: i32, h: i32 };
pub const Hit = enum {
    normal,
    draggable,
    resize_top_left,
    resize_top,
    resize_top_right,
    resize_right,
    resize_bottom_right,
    resize_bottom,
    resize_bottom_left,
    resize_left,
};

pub const Key = enum(u32) {
    return_key = 13,
    escape = 27,
    backspace = 8,
    tab = 9,
    space = 32,
    delete = 127,
    a = 'a',
    c = 'c',
    comma = ',',
    d = 'd',
    e = 'e',
    f = 'f',
    h = 'h',
    l = 'l',
    m = 'm',
    s = 's',
    v = 'v',
    w = 'w',
    x = 'x',
    up = 256,
    down,
    left,
    right,
    home,
    end,
    page_up,
    page_down,
    insert,
    application,
    kp_enter,
    func1,
    func2,
    func3,
    func4,
    func5,
    func6,
    func7,
    func8,
    func9,
    func10,
    func11,
    func12,
    back,
    forward,
    _,

    pub fn fromName(name: []const u8) ?Key {
        if (name.len == 1 and name[0] >= 32 and name[0] < 127) return @fromBackingInt(@intCast(std.ascii.toLower(name[0])));
        const aliases = std.StaticStringMap(Key).initComptime(.{
            .{ "enter", .return_key }, .{ "pageup", .page_up }, .{ "pagedown", .page_down },
            .{ "menu", .application }, .{ "f1", .func1 },       .{ "f2", .func2 },
            .{ "f3", .func3 },         .{ "f4", .func4 },       .{ "f5", .func5 },
            .{ "f6", .func6 },         .{ "f7", .func7 },       .{ "f8", .func8 },
            .{ "f9", .func9 },         .{ "f10", .func10 },     .{ "f11", .func11 },
            .{ "f12", .func12 },       .{ "XF86Back", .back },  .{ "XF86Forward", .forward },
        });
        return aliases.get(name) orelse std.meta.stringToEnum(Key, name);
    }
};

pub const Event = union(enum) {
    window_close_requested,
    window_focus_gained,
    window_focus_lost,
    system_theme_changed,
    key_down: struct { key: ?Key, mod: Modifiers },
    key_up: void,
    text_input: struct { text: []const u8 },
    mouse_button_down: struct { button: zui.MouseButton, x: f32, y: f32, clicks: u8 },
    mouse_button_up: struct { button: zui.MouseButton, x: f32, y: f32 },
    mouse_motion: struct { x: f32, y: f32 },
    mouse_wheel: struct { x: f32, y: f32, scroll_x: f32, scroll_y: f32, precise: bool = false },
    drop_file: struct { file_name: []const u8 },
};

pub fn now(io: std.Io) u64 {
    return @intCast(@max(0, std.Io.Clock.awake.now(io).toMilliseconds()));
}
