//! One responsibility per view/controller; application owns retained state.
const std = @import("std");
const ui = @import("../../platform/ui.zig");
const zid = @import("zid");
const App = @import("../app.zig").App;
const config = @import("../config.zig");
const Rect = @import("../layout.zig").Rect;
const syntax = zid.syntax;
const max_line_bytes = 64 * 1024;
const settings_dialog = @import("../views/settings_dialog.zig");
const keymap = @import("../keymap.zig");
const commands = @import("commands.zig");
const modals = @import("../views/modals.zig");
const onboarding = @import("../views/onboarding.zig");
fn settingsEvent(self: *App, e: ui.Event) !void {
    self.settings_dirty = true;
    switch (e) {
        .window_close_requested => self.closeSettings(),
        .system_theme_changed => try applyAppearance(self),
        .key_down => |kev| if (kev.key) |key| try settings_dialog.handleKey(self, key),
        .text_input => |input| settings_dialog.typeText(self, input.text),
        .mouse_button_down => |button| if (button.button.eql(.left)) {
            self.settings_mouse_x = button.x;
            self.settings_mouse_y = button.y;
            try settings_dialog.handleClick(self, button.x, button.y);
        },
        .mouse_motion => |motion| {
            self.settings_mouse_x = motion.x;
            self.settings_mouse_y = motion.y;
        },
        .mouse_wheel => |wheel| {
            self.settings_mouse_x = wheel.x;
            self.settings_mouse_y = wheel.y;
            settings_dialog.scroll(self, -wheel.scroll_y * 64);
        },
        else => {},
    }
}
fn applyAppearance(self: *App) !void {
    config.system_appearance = if (self.window.appearance().is_dark()) .dark else .light;
    try self.reloadConfig();
    self.settings_dirty = true;
}

pub fn event(self: *App, e: ui.Event, settings: bool) !void {
    const doc = self.workspace.currentOrNull();
    if (settings) return settingsEvent(self, e);
    switch (e) {
        .window_focus_gained => {
            self.focused = true;
            self.caret_visible = true;
        },
        .window_focus_lost => {
            self.tab_drag = null;
            self.focused = false;
            self.dragging = false;
            self.caret_visible = false;
        },
        .window_close_requested => try self.runCommand(.@"workspace::CloseWindow"),
        .system_theme_changed => try applyAppearance(self),
        .key_down => |key_event| {
            self.suppress_choice_text = false;
            const key = key_event.key orelse return;
            if (key == .escape and self.tab_drag != null) {
                self.tab_drag = null;
                return;
            }

            self.caret_visible = true;
            self.last_blink = ui.now(self.io);
            if (self.dialog != .none and self.prompt == null) {
                try self.dialogKey(key);
                return;
            }
            if (self.database.open and self.prompt == null) {
                @import("../database_view.zig").key(self, key, key_event.mod);
                return;
            }
            const instance = if (doc) |d| d.instance_id else 0;
            const revision = if (doc) |d| d.revision else 0;
            const cursor = if (doc) |d| d.cursor else 0;
            try dispatchKey(self, key, key_event.mod);
            const current = self.workspace.currentOrNull() orelse return;
            if (current.instance_id != instance or current.revision != revision or current.cursor != cursor) _ = self.dismissHover();
        },
        .key_up => |key_event| {
            // Zed's tab switcher confirms when the modifier that opened it is released.
            _ = key_event;
            if (self.modal == .picker and self.modal.picker.kind == .tab_switcher) try self.runCommand(.@"menu::Confirm");
        },
        .text_input => |input| {
            if (self.suppress_choice_text) {
                self.suppress_choice_text = false;
                return;
            }
            const text = input.text;
            if (self.dialog == .settings) return settings_dialog.typeText(self, text);
            if (self.dialog == .open or self.dialog == .save) return @import("../views/path_picker.zig").insert(self, text);
            if (self.prompt != null) return;
            if (self.database.open and self.dialog == .none) {
                self.database.input().insert(text);
                return;
            }
            if (commands.lineInput(self)) |line| {
                line.insert(text);
                try self.lineInputChanged();
            } else if (self.dialog == .none and self.context_menu == null and !self.panel_focus and !onboarding.isActive(self)) {
                _ = self.dismissHover();
                const active = doc orelse return;
                try active.insert(text);
                try self.revealCursor();
            }
            self.caret_visible = true;
            self.last_blink = ui.now(self.io);
        },
        .mouse_button_down => |button| if (button.button.eql(.right)) {
            if (self.dialog != .none or self.prompt != null) return;
            self.mouse_x = button.x;
            self.mouse_y = button.y;
            _ = self.dismissHover();
            try self.focusPaneAt(button.x, button.y);
            try @import("../menus.zig").rightClick(self, button.x, button.y);
        } else if (button.button.eql(.left)) {
            self.pointer_down = true;
            self.mouse_x = button.x;
            self.mouse_y = button.y;
            _ = self.dismissHover();
            try self.click(button.x, button.y, button.clicks);
        } else if (button.button.eql(.middle)) {
            if (self.dialog != .none or self.prompt != null or self.context_menu != null or self.modal != .none or self.database.open) return;
            for (self.tab_hits.items) |hit| {
                if (!hit.rect.contains(button.x, button.y)) continue;
                const document = self.workspace.documents.items[hit.index].instance_id;
                if (self.pane_views.isPinned(hit.pane, document)) return;
                try self.focusPaneAt(button.x, button.y);
                return @import("../workspace_actions.zig").closeItem(self, hit.index);
            }
        } else if (button.button == .navigate) {
            const action: commands.Command = if (button.button.navigate == .back) .@"pane::GoBack" else .@"pane::GoForward";
            if (commands.available(self, action)) try self.runCommand(action);
        },
        .mouse_button_up => |button| {
            if (!button.button.eql(.left)) return;
            self.pointer_down = false;
            self.dragging = false;
            self.dragging_split = null;
            if (self.tab_drag != null) return self.dropDraggedTab(button.x, button.y, ctrlHeld());
            if (self.panel_resizing) {
                self.panel_resizing = false;
                try self.saveAndApplySettings();
            }
        },
        .mouse_motion => |motion| {
            self.mouse_x = motion.x;
            self.mouse_y = motion.y;
            if (self.tab_drag) |*drag| {
                drag.move(motion.x, motion.y);
                return;
            }
            @import("../views/context_menu.zig").hover(self, motion.x, motion.y);
            modals.hoverModal(self, motion.x, motion.y);
            // Hovering another name while an application menu is open switches menus.
            const title_bar = @import("../views/title_bar.zig");
            if (title_bar.appMenuOpen(self)) |open| if (title_bar.menuNameAt(self, motion.x, motion.y)) |index| {
                if (index != open) title_bar.openAppMenu(self, index);
            };
            if (self.dragging_split) |id| return self.resizeSplit(id, motion.x, motion.y);
            if (self.panel_resizing) {
                const width = if (self.settings.panel_right) self.layout.width - motion.x else motion.x;
                self.settings.panel_width = @intFromFloat(std.math.clamp(width, 140, @min(600, self.layout.width * 0.8)));
                return;
            }
            if (self.dragging) {
                _ = self.dismissHover();
                try self.placeCursor(motion.x, motion.y, true);
            }
        },
        .mouse_wheel => |wheel| {
            if (self.prompt != null) return;
            if (self.dialog == .settings) return settings_dialog.scroll(self, -wheel.scroll_y * 64);
            if (self.dialog == .open or self.dialog == .save) return @import("../views/path_picker.zig").scroll(self, -wheel.scroll_y * 3);
            if (self.dialog != .none) return;
            const mx = wheel.x;
            const my = wheel.y;
            const panel = try self.layout.rect(self.layout.panel);
            const delta: i64 = @intFromFloat(-wheel.scroll_y * 3);
            const rows = -wheel.scroll_y * if (wheel.precise) 72 / @as(f32, @floatFromInt(self.settings.line_height)) else @as(f32, 3);
            const horizontal = -wheel.scroll_x * if (wheel.precise) @as(f32, 72) else 30;
            if (self.hover_rect.contains(mx, my)) {
                self.hover_scroll = @intCast(std.math.clamp(@as(i64, @intCast(self.hover_scroll)) + delta, 0, 4096));
                return;
            }
            if (self.database.open) {
                if (self.database.table) |*table| {
                    if (ctrlHeld() or shiftHeld()) {
                        const columns = if (table.rows().len > 0) table.rows()[0].object.count() else 0;
                        self.database.column_scroll = @intCast(std.math.clamp(@as(i64, @intCast(self.database.column_scroll)) + (if (delta != 0) delta else @as(i64, @intFromFloat(-wheel.scroll_x * 3))), 0, @as(i64, @intCast(columns -| 1))));
                    } else self.database.scroll = @intCast(std.math.clamp(@as(i64, @intCast(self.database.scroll)) + delta, 0, @as(i64, @intCast(table.rows().len -| 1))));
                }
            } else if (modals.scrollModal(self, -wheel.scroll_y)) {} else if (panel.contains(mx, my)) {
                self.panel_scroll = @intCast(std.math.clamp(@as(i64, @intCast(self.panel_scroll)) + delta, 0, @as(i64, @intCast(self.maxPanelScroll()))));
            } else if (try self.scrollPassivePane(mx, my, rows, horizontal)) {
                return;
            } else if (self.keymap_editor_open) {
                modals.scrollKeymap(self, -wheel.scroll_y);
            } else if (onboarding.isActive(self)) {
                try onboarding.scroll(self, -wheel.scroll_y * 40);
            } else if (doc != null and doc.?.image) {
                try @import("../views/image_view.zig").scroll(self, doc.?, wheel.scroll_x, wheel.scroll_y, mx, my, ctrlHeld());
            } else {
                const active = doc orelse return;
                if (active.large) |*large| {
                    try large.moveLines(delta);
                    return;
                }
                active.scrollBy(rows, horizontal);
            }
        },
        .drop_file => |drop| {
            try self.workspace.open(drop.file_name);
            self.panel_focus = false;
        },
    }
}
/// Zed key name for a Zid keycode, or null for keys Zed's keymap doesn't name.
pub fn keyName(key: ui.Key, buf: *[8]u8) ?[]const u8 {
    const raw: u32 = @intCast(@backingInt(key));
    switch (raw) {
        0x0d => return "enter",
        0x1b => return "escape",
        0x08 => return "backspace",
        0x09 => return "tab",
        0x20 => return "space",
        0x7f => return "delete",
        0x21...0x7e => {
            buf[0] = std.ascii.toLower(@intCast(raw));
            return buf[0..1];
        },
        else => {},
    }
    return switch (key) {
        .up => "up",
        .down => "down",
        .left => "left",
        .right => "right",
        .home => "home",
        .end => "end",
        .page_up => "pageup",
        .page_down => "pagedown",
        .insert => "insert",
        .application => "menu",
        .kp_enter => "enter",
        .func1 => "f1",
        .func2 => "f2",
        .func3 => "f3",
        .func4 => "f4",
        .func5 => "f5",
        .func6 => "f6",
        .func7 => "f7",
        .func8 => "f8",
        .func9 => "f9",
        .func10 => "f10",
        .func11 => "f11",
        .func12 => "f12",
        .back => "back",
        .forward => "forward",
        else => null,
    };
}

/// US-layout shifted symbol for `c` (Zed binds e.g. `ctrl-+` and `ctrl-?`).
fn shifted(c: u8) ?u8 {
    const from = "1234567890-=[]\\;',./`";
    const to = "!@#$%^&*()_+{}|:\"<>?~";
    const i = std.mem.indexOfScalar(u8, from, c) orelse return null;
    return to[i];
}

fn keystrokeFor(name: []const u8, mods: ui.Modifiers) keymap.Keystroke {
    var ks: keymap.Keystroke = .{
        .ctrl = mods.control,
        .alt = mods.alt,
        .shift = mods.shift,
        .super = mods.platform,
    };
    @memcpy(ks.key_buf[0..name.len], name);
    ks.key_len = @intCast(name.len);
    return ks;
}

/// Resolves a key press through the keymap (chords, contexts, availability) and runs it.
fn dispatchKey(self: *App, key: ui.Key, mods: ui.Modifiers) !void {
    var name_buf: [8]u8 = undefined;
    const name = keyName(key, &name_buf) orelse return;
    const primary = keystrokeFor(name, mods);
    // Alternative spelling for shifted symbols: shift-= is also "+".
    var alternate: ?keymap.Keystroke = null;
    if (primary.shift and name.len == 1) if (shifted(name[0])) |sym| {
        var alt = primary;
        alt.shift = false;
        alt.key_buf[0] = sym;
        alternate = alt;
    };
    const ran = try resolve(self, primary, alternate);
    const printable = name.len == 1 or std.mem.eql(u8, name, "space");
    // A handled printable key must not also insert its character.
    if (ran and printable and !primary.ctrl and !primary.super) self.suppress_choice_text = true;
}

/// Replays comma-separated Zed keystrokes ("ctrl-p,text:main,down") through the real
/// dispatch path; used by `--screenshot --keys` for headless UI checks.
pub fn simulate(self: *App, spec: []const u8) !void {
    var it = std.mem.splitScalar(u8, spec, ',');
    while (it.next()) |token| {
        if (std.mem.eql(u8, token, "database")) {
            try self.runCommand(.@"zid::ToggleDatabase");
            continue;
        }
        if (self.database.open and std.mem.eql(u8, token, "tab")) {
            @import("../database_view.zig").key(self, .tab, .{});
            continue;
        }
        if (self.database.open and std.mem.eql(u8, token, "enter")) {
            @import("../database_view.zig").key(self, .return_key, .{});
            continue;
        }
        if (std.mem.startsWith(u8, token, "scroll-frames:")) {
            var fields = std.mem.splitScalar(u8, token["scroll-frames:".len..], ':');
            const count = try std.fmt.parseInt(u32, fields.next() orelse return error.InvalidScrollReplay, 10);
            const delta = try std.fmt.parseFloat(f32, fields.next() orelse return error.InvalidScrollReplay);
            if (!std.math.isFinite(delta) or @abs(delta) > 65536) return error.InvalidScrollReplay;
            const area = try self.editorRect();
            for (0..count) |_| {
                try self.event(.{ .mouse_wheel = .{ .x = area.x + area.w / 2, .y = area.y + area.h / 2, .scroll_x = 0, .scroll_y = delta } }, false);
                self.window.draw(self.window.app);
            }
            continue;
        }
        // Explicit frame progression for asynchronous offscreen QA scripts.
        if (std.mem.startsWith(u8, token, "frames:")) {
            const count = try std.fmt.parseInt(u32, token["frames:".len..], 10);
            for (0..count) |_| {
                self.pollAsync();
                self.window.draw(self.window.app);
            }
            continue;
        }
        // `click:X:Y` replays a left click at logical coordinates (offscreen QA).
        if (std.mem.startsWith(u8, token, "click:")) {
            var parts = std.mem.splitScalar(u8, token["click:".len..], ':');
            const x = try std.fmt.parseFloat(f32, parts.next() orelse return error.InvalidSimulatedClick);
            const y = try std.fmt.parseFloat(f32, parts.next() orelse return error.InvalidSimulatedClick);
            self.window.draw(self.window.app);
            try self.click(x, y, 1);
            continue;
        }
        // `wait:MS` lets real time pass (tooltip delays, animations).
        if (std.mem.startsWith(u8, token, "wait:")) {
            try self.io.sleep(.fromMilliseconds(try std.fmt.parseInt(u32, token["wait:".len..], 10)), .awake);
            continue;
        }
        // `rclick:X:Y` right-clicks; `move:X:Y` moves the pointer (hover).
        if (std.mem.startsWith(u8, token, "rclick:") or std.mem.startsWith(u8, token, "move:")) {
            const right = std.mem.startsWith(u8, token, "rclick:");
            var parts = std.mem.splitScalar(u8, token[(if (right) "rclick:".len else "move:".len)..], ':');
            const x = try std.fmt.parseFloat(f32, parts.next() orelse return error.InvalidSimulatedClick);
            const y = try std.fmt.parseFloat(f32, parts.next() orelse return error.InvalidSimulatedClick);
            self.window.draw(self.window.app);
            self.mouse_x = x;
            self.mouse_y = y;
            if (right) try @import("../menus.zig").rightClick(self, x, y) else {
                @import("../views/context_menu.zig").hover(self, x, y);
                modals.hoverModal(self, x, y);
                const title_bar = @import("../views/title_bar.zig");
                if (title_bar.appMenuOpen(self)) |open| if (title_bar.menuNameAt(self, x, y)) |index| {
                    if (index != open) title_bar.openAppMenu(self, index);
                };
            }
            continue;
        }
        if (std.mem.startsWith(u8, token, "text:")) {
            const text = token["text:".len..];
            if (self.dialog == .settings) settings_dialog.typeText(self, text) else if (self.dialog == .open or self.dialog == .save) try @import("../views/path_picker.zig").insert(self, text) else if (self.database.open) self.database.input().insert(text) else if (commands.lineInput(self)) |line| {
                line.insert(text);
                try self.lineInputChanged();
            } else if (!self.panel_focus and !onboarding.isActive(self)) {
                if (self.workspace.currentOrNull()) |active| try active.insert(text);
            }
            continue;
        }
        if (self.dialog != .none) {
            const key: ui.Key = ui.Key.fromName(token) orelse return error.UnsupportedSimulatedDialogKey;
            try self.dialogKey(key);
            continue;
        }
        const ks = try keymap.Keystroke.parse(token);
        _ = try resolve(self, ks, null);
    }
}

fn resolve(self: *App, primary: keymap.Keystroke, alternate: ?keymap.Keystroke) !bool {
    if (self.search_open and self.search_focused and self.replace_open and
        std.mem.eql(u8, primary.key(), "tab") and !primary.ctrl and !primary.alt and !primary.super)
    {
        self.replace_focused = !self.replace_focused;
        self.pending = .{};
        return true;
    }
    var path_buf: [6]keymap.Context = undefined;
    var ext_buf: [16]u8 = undefined;
    const path = commands.focusPath(self, &path_buf, &ext_buf);
    for ([_]?keymap.Keystroke{ primary, alternate }) |candidate| {
        const ks = candidate orelse continue;
        var typed = self.pending;
        if (typed.len == keymap.max_chord) typed = .{};
        typed.keys[typed.len] = ks;
        typed.len += 1;
        if (self.keymap.isPrefix(typed.slice(), path)) {
            self.pending = typed;
            return true;
        }
        if (try runMatches(self, typed.slice(), path)) {
            self.pending = .{};
            return true;
        }
    }
    // An unmatched chord continuation: drop the prefix and retry the key on its own.
    if (self.pending.len > 0) {
        self.pending = .{};
        return resolve(self, primary, alternate);
    }
    return false;
}

fn runMatches(self: *App, typed: []const keymap.Keystroke, path: []const keymap.Context) !bool {
    const matches = try self.keymap.exact(self.gpa, typed, path);
    defer self.gpa.free(matches);
    for (matches) |m| {
        // `null` disables the keystroke in this context (and shallower ones).
        const name = m.binding.action orelse return true;
        const c = commands.parse(name) orelse continue;
        if (!commands.available(self, c)) continue;
        try commands.run(self, c, m.binding.arg);
        return true;
    }
    return false;
}

pub fn ctrlHeld() bool {
    const m = ui.modifiers;
    return m.control;
}
pub fn shiftHeld() bool {
    const m = ui.modifiers;
    return m.shift;
}
