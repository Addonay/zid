const std = @import("std");
const zui = @import("zui");
const Renderer = @import("../gfx/renderer.zig").Renderer;
const layout = @import("layout_check.zig");

pub const Pixels = struct { w: u32, h: u32, data: []u8 };

/// Rasterize the actual composed Zui scene through its headless CPU renderer.
pub fn readPixels(win: *zui.Window, allocator: std.mem.Allocator) !Pixels {
    const headless = zui.platform.headless.HeadlessWindow.from(win.platform_window);
    const size = win.viewport_size();
    const w: u32 = @intFromFloat(@round(size.width * win.scale_factor()));
    const h: u32 = @intFromFloat(@round(size.height * win.scale_factor()));
    const data = try allocator.alloc(u8, @as(usize, w) * h * 4);
    var cpu = zui.renderer.cpu.CpuRenderer.init(allocator);
    defer cpu.deinit();
    cpu.draw(win.rendered_scene(), &headless.atlas, .{ .pixels = data, .width = w, .height = h, .stride = w * 4, .format = .rgba8 }, zui.color.transparent_black());
    // The scene renderer stores premultiplied pixels. PNG stores straight RGBA.
    var offset: usize = 0;
    while (offset < data.len) : (offset += 4) {
        const alpha = data[offset + 3];
        if (alpha == 0 or alpha == 255) continue;
        for (data[offset..][0..3]) |*channel| {
            channel.* = @intCast(@min(255, (@as(u32, channel.*) * 255 + alpha / 2) / alpha));
        }
    }
    return .{ .w = w, .h = h, .data = data };
}

pub fn check(allocator: std.mem.Allocator) !void {
    try layout.check(allocator);
    var renderer = try Renderer.initSized(allocator, 18);
    defer renderer.deinit();
    const plain = renderer.width("editor");
    if (!std.math.isFinite(plain) or plain <= 0 or renderer.width("editor editor") <= plain) return error.TextMeasurementFailed;
    const instance = zui.Application.headless();
    var passed = false;
    instance.app.set_global(State{ .renderer = &renderer, .passed = &passed });
    instance.run(State.launch);
    if (!passed) return error.HeadlessRenderingFailed;
}

const State = struct {
    renderer: *Renderer,
    passed: *bool,

    fn build(_: *zui.Window, cx: *zui.App) zui.Entity(State) {
        return cx.new(cx.global(State).*);
    }

    fn launch(cx: *zui.App) void {
        const handle = cx.open_window(.{
            .window_bounds = .{ .windowed = .{ .origin = zui.point(0, 0), .size = zui.size(320, 80) } },
        }, build) catch return;
        const win = handle.window(cx) orelse return;
        win.draw(cx);
        const shot = readPixels(win, cx.allocator) catch return;
        defer cx.allocator.free(shot.data);
        const origin = (shot.w * 8 + 8) * 4;
        if (!std.mem.eql(u8, shot.data[origin..][0..4], &.{ 255, 255, 255, 255 })) return;
        if (shot.data[3] != 0) return;
        for (0..shot.h) |y| {
            for (30..shot.w) |x| {
                if (shot.data[(y * shot.w + x) * 4 + 3] != 0) {
                    cx.global(State).passed.* = true;
                    return;
                }
            }
        }
    }

    pub fn render(self: *State, _: *zui.Window, _: *zui.Context(State)) *zui.Div {
        return zui.div().size_full().child(zui.canvas_fn(self.renderer, paint).size_full());
    }

    fn paint(renderer: *Renderer, _: zui.Bounds(f32), win: *zui.Window, _: *zui.App) void {
        renderer.window = win;
        defer renderer.window = null;
        renderer.begin(320, 80, 1) catch return;
        renderer.rect(4, 4, 20, 20, .{ 255, 255, 255, 255 }) catch return;
        renderer.text("UTF-8: café — Ελληνικά", 30, 40, .{ 255, 255, 255, 255 }) catch return;
    }
};
