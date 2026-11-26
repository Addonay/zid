//! Hosts the retained Zid views in a Zui canvas and translates native input.
const ui = @import("../platform/ui.zig");
const zui = ui.zui;
const App = @import("app.zig").App;

const Session = @import("workspace_windows.zig").Session;

const Root = struct {
    app: *App,
    settings: bool,

    pub fn render(self: *Root, _: *zui.Window, _: *zui.Context(Root)) *zui.Div {
        return zui.div().size_full().child(zui.canvas_fn(self.*, paint).size_full());
    }

    fn paint(root: Root, _: zui.Bounds(f32), win: *zui.Window, _: *zui.App) void {
        const app = root.app;
        app.renderer.window = win;
        defer app.renderer.window = null;
        const result = if (root.settings) app.drawSettingsWindow(win) else app.draw();
        result catch |err| app.notice("Frame: {s}", .{@errorName(err)});
    }
};

fn buildMain(_: *zui.Window, cx: *zui.App) zui.Entity(Root) {
    return cx.new(Root{ .app = Session.from(cx).opening.?, .settings = false });
}

fn buildSettings(_: *zui.Window, cx: *zui.App) zui.Entity(Root) {
    return cx.new(Root{ .app = Session.from(cx).opening.?, .settings = true });
}

fn placement(cx: *zui.App, display_id: ?zui.DisplayId, requested: zui.Size(f32)) zui.Bounds(f32) {
    const displays = cx.displays();
    const target = for (displays) |display| {
        if (display.id == display_id) break display;
    } else if (displays.len > 0) displays[0] else return zui.Bounds(f32).centered(null, requested, cx);
    const area = target.visible_bounds();
    return zui.Bounds(f32).centered_at(area.center(), requested.min(area.size));
}

pub fn open(app: *App, cx: *zui.App, w: f32, h: f32, settings: bool, restored: ?zui.WindowBounds) !*zui.Window {
    const active = if (settings) app.window else cx.active_window();
    const display_id = if (active) |win| win.platform_window.display_id() else null;
    const session = Session.from(cx);
    session.opening = app;
    defer session.opening = null;
    const default_bounds: ?zui.WindowBounds = if (!settings and !app.headless and active != null) null else .{ .windowed = placement(cx, display_id, zui.size(w, h)) };
    const options: zui.WindowOptions = .{
        .window_bounds = if (restored != null) restored else default_bounds,
        .titlebar = null,
        .window_decorations = if (app.headless) null else if (app.settings.window_decorations == .server) .server else .client,
        .app_id = "zid",
        .window_min_size = if (settings) zui.size(626, 240) else zui.size(480, 300),
        .display_id = display_id,
        .window_background = .transparent,
        .app_owns_titlebar_drag = true,
    };
    const handle = if (settings) try cx.open_window(options, buildSettings) else try cx.open_window(options, buildMain);
    const win = handle.window(cx) orelse return error.WindowClosed;
    if (!settings) app.window = win;
    if (app.headless) {
        if (app.forced_scale) |scale| {
            zui.platform.headless.HeadlessWindow.from(win.platform_window).scale = scale;
            win.platform_window.emit_resize(win.viewport_size(), scale);
        }
    }
    var callbacks = win.platform_window.callbacks.?;
    callbacks.input = input;
    callbacks.should_close = shouldClose;
    callbacks.ime = ime;
    callbacks.active_status_change = activeChanged;
    callbacks.appearance_changed = appearanceChanged;
    win.platform_window.set_callbacks(callbacks);
    win.platform_window.update_ime_enabled(true);
    if (settings) win.set_window_title("Zid — Settings");
    return win;
}

fn activeChanged(ctx: *anyopaque, active: bool) void {
    const win: *zui.Window = @ptrCast(@alignCast(ctx));
    win.active = active;
    if (active) Session.windowActivated(win);
    if (!active) ui.modifiers = .{};
    dispatch(win, if (active) .window_focus_gained else .window_focus_lost);
}

fn appearanceChanged(ctx: *anyopaque) void {
    const win: *zui.Window = @ptrCast(@alignCast(ctx));
    win.appearance_ = win.platform_window.appearance();
    dispatch(win, .system_theme_changed);
}

fn dispatch(win: *zui.Window, event: ui.Event) void {
    const app = Session.owner(win) orelse return;
    const settings = app.settings_window == win;
    app.event(event, settings) catch |err| app.notice("{s}", .{@errorName(err)});
    if (!app.running) {
        Session.finishClose(app);
        return;
    }
    if (event != .mouse_wheel or !app.window.dirty) app.window.refresh();
    if (app.settings_window == win and (event != .mouse_wheel or !win.dirty)) win.refresh();
}

fn shouldClose(ctx: *anyopaque) bool {
    const win: *zui.Window = @ptrCast(@alignCast(ctx));
    dispatch(win, .window_close_requested);
    return false;
}

fn ime(ctx: *anyopaque, event: zui.platform.ImeInput) void {
    const win: *zui.Window = @ptrCast(@alignCast(ctx));
    if (event == .insert_text) dispatch(win, .{ .text_input = .{ .text = event.insert_text } });
}

fn caption(app: *App, win: *zui.Window, event: zui.MouseDownEvent) bool {
    const x = event.position.x;
    const y = event.position.y;
    const hit = app.hitTest(win, x, y);
    if (event.button.eql(.right) and hit == .draggable and win.window_controls().window_menu) {
        win.show_window_menu(event.position);
        return true;
    }
    if (!event.button.eql(.left)) return false;
    switch (hit) {
        .normal => return false,
        .draggable => if (event.click_count == 2) win.zoom_window() else win.start_window_move(),
        .resize_top_left => win.start_window_resize(.top_left),
        .resize_top => win.start_window_resize(.top),
        .resize_top_right => win.start_window_resize(.top_right),
        .resize_right => win.start_window_resize(.right),
        .resize_bottom_right => win.start_window_resize(.bottom_right),
        .resize_bottom => win.start_window_resize(.bottom),
        .resize_bottom_left => win.start_window_resize(.bottom_left),
        .resize_left => win.start_window_resize(.left),
    }
    return true;
}

fn input(ctx: *anyopaque, event: zui.PlatformInput) zui.platform.DispatchEventResult {
    const win: *zui.Window = @ptrCast(@alignCast(ctx));
    const app = Session.owner(win) orelse return .{};
    // Only clicks need current hit geometry. A wheel burst updates state
    // immediately and lets Zui coalesce the redraw at the frame boundary.
    if (win.dirty and event == .mouse_down) win.draw(win.app);
    switch (event) {
        .key_down => |e| {
            const key = e.keystroke;
            ui.modifiers = key.modifiers;
            dispatch(win, .{ .key_down = .{ .key = ui.Key.fromName(key.key), .mod = key.modifiers } });
            if (key.key_char) |chars| {
                if (chars.len > 0 and chars[0] >= 32 and chars[0] != 127 and !key.modifiers.control and !key.modifiers.platform)
                    dispatch(win, .{ .text_input = .{ .text = chars } });
            }
        },
        .modifiers_changed => |e| {
            const ctrl_released = ui.modifiers.control and !e.modifiers.control;
            ui.modifiers = e.modifiers;
            if (ctrl_released) dispatch(win, .{ .key_up = {} });
        },
        .mouse_down => |e| {
            ui.modifiers = e.modifiers;
            if (!caption(app, win, e)) dispatch(win, .{ .mouse_button_down = .{
                .x = e.position.x,
                .y = e.position.y,
                .button = e.button,
                .clicks = @intCast(@min(255, e.click_count)),
            } });
        },
        .mouse_up => |e| {
            ui.modifiers = e.modifiers;
            dispatch(win, .{ .mouse_button_up = .{ .button = e.button, .x = e.position.x, .y = e.position.y } });
        },
        .mouse_move => |e| {
            ui.modifiers = e.modifiers;
            dispatch(win, .{ .mouse_motion = .{ .x = e.position.x, .y = e.position.y } });
        },
        .scroll_wheel => |e| {
            ui.modifiers = e.modifiers;
            const delta = e.delta.pixel_delta(24);
            dispatch(win, .{ .mouse_wheel = .{ .x = e.position.x, .y = e.position.y, .scroll_x = delta.x / 72, .scroll_y = delta.y / 72, .precise = e.delta.precise() } });
        },
        .file_drop => |e| switch (e) {
            .entered => |d| app.drop_paths = d.paths.paths(),
            .submit => {
                defer app.drop_paths = &.{};
                if (win == app.window) for (app.drop_paths) |path| dispatch(win, .{ .drop_file = .{ .file_name = path } });
            },
            .exited, .ended => app.drop_paths = &.{},
            else => {},
        },
        else => return .{},
    }
    return .{ .propagate = false };
}
