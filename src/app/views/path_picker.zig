//! Open/Save As picker for the in-window path prompt.
const std = @import("std");
const App = @import("../app.zig").App;
const Rect = @import("../layout.zig").Rect;
const icons = @import("icons");

const max_matches = 256;
const row_height: f32 = 26;
const header_height: f32 = 44;
const footer_height: f32 = 38;

const Entry = struct {
    name: []const u8,
    directory: bool,
};

pub const State = struct {
    names: std.heap.ArenaAllocator,
    entries: [max_matches]Entry = undefined,
    len: usize = 0,
    prefix_len: usize = 0,
    selected: ?usize = null,
    scroll: usize = 0,
    unavailable: bool = false,

    pub fn init(allocator: std.mem.Allocator) State {
        return .{ .names = .init(allocator) };
    }

    pub fn deinit(self: *State) void {
        self.names.deinit();
    }
};

fn lessThan(_: void, a: Entry, b: Entry) bool {
    if (a.directory != b.directory) return a.directory;
    return std.ascii.lessThanIgnoreCase(a.name, b.name);
}

pub fn resolve(app: *App, input: []const u8) ![]u8 {
    if (app.env_home) |home| {
        if (std.mem.eql(u8, input, "~")) return app.gpa.dupe(u8, home);
        if (std.mem.startsWith(u8, input, "~/")) return std.fs.path.resolve(app.gpa, &.{ home, input[2..] });
    }
    return std.fs.path.resolve(app.gpa, &.{ app.workspace.root, input });
}

pub fn refresh(app: *App) !void {
    const state = &app.path_picker;
    _ = state.names.reset(.retain_capacity);
    state.len = 0;
    state.scroll = 0;
    state.selected = null;
    state.unavailable = false;
    const query = app.path_input.items;
    state.prefix_len = if (std.mem.lastIndexOfScalar(u8, query, '/')) |slash| slash + 1 else 0;
    const prefix = query[0..state.prefix_len];
    const needle = query[state.prefix_len..];
    const directory = try resolve(app, prefix);
    defer app.gpa.free(directory);

    const dir = std.Io.Dir.openDirAbsolute(app.io, directory, .{ .iterate = true }) catch {
        state.unavailable = true;
        return;
    };
    defer dir.close(app.io);
    var iterator = dir.iterate();
    for (0..4096) |_| {
        const entry = (iterator.next(app.io) catch {
            state.unavailable = true;
            break;
        }) orelse break;
        if (state.len == max_matches) break;
        if (!std.unicode.utf8ValidateSlice(entry.name) or !std.ascii.startsWithIgnoreCase(entry.name, needle)) continue;
        if (entry.kind != .directory and entry.kind != .file and entry.kind != .sym_link) continue;
        const is_directory = if (entry.kind == .sym_link)
            if (dir.statFile(app.io, entry.name, .{})) |stat| stat.kind == .directory else |_| false
        else
            entry.kind == .directory;
        state.entries[state.len] = .{ .name = try state.names.allocator().dupe(u8, entry.name), .directory = is_directory };
        state.len += 1;
    }
    std.mem.sort(Entry, state.entries[0..state.len], {}, lessThan);
}

pub fn insert(app: *App, text: []const u8) !void {
    if (text.len > std.fs.max_path_bytes -| app.path_input.items.len or std.mem.indexOfScalar(u8, text, 0) != null) return error.InvalidPath;
    try app.path_input.appendSlice(app.gpa, text);
    try refresh(app);
}

pub fn complete(app: *App, index: usize, slash: bool) !bool {
    const state = &app.path_picker;
    if (index >= state.len) return false;
    const entry = state.entries[index];
    const separator: usize = if (slash and entry.directory) 1 else 0;
    if (state.prefix_len + entry.name.len + separator > std.fs.max_path_bytes) return error.NameTooLong;
    try app.path_input.ensureTotalCapacity(app.gpa, state.prefix_len + entry.name.len + separator);
    app.path_input.shrinkRetainingCapacity(state.prefix_len);
    app.path_input.appendSliceAssumeCapacity(entry.name);
    if (separator != 0) app.path_input.appendAssumeCapacity('/');
    try refresh(app);
    return entry.directory;
}

const Geometry = struct { frame: Rect, input: Rect, list: Rect, cancel: Rect, secondary: ?Rect, confirm: Rect, visible: usize };

fn geometry(app: *App) Geometry {
    const width = @max(1, @min(552, app.layout.width - 32));
    const y = @min(92, @max(12, app.layout.height * 0.15));
    const room = @max(0, app.layout.height - y - header_height - footer_height - 18);
    const visible: usize = @min(@max(1, app.path_picker.len), @min(9, @max(1, @as(usize, @intFromFloat(room / row_height)))));
    const list_height = @as(f32, @floatFromInt(visible)) * row_height;
    const x = @round((app.layout.width - width) / 2);
    const footer = y + header_height + list_height;
    const alternate = app.dialog == .open and !app.headless;
    return .{
        .frame = .{ .x = x, .y = y, .w = width, .h = footer - y + footer_height },
        .input = .{ .x = x + 8, .y = y + 8, .w = @max(1, width - 16), .h = 28 },
        .list = .{ .x = x + 6, .y = y + header_height, .w = @max(1, width - 12), .h = list_height },
        .cancel = .{ .x = x + width - (if (alternate) @as(f32, 290) else 160), .y = footer + 6, .w = 72, .h = 26 },
        .secondary = if (alternate) .{ .x = x + width - 212, .y = footer + 6, .w = 96, .h = 26 } else null,
        .confirm = .{ .x = x + width - (if (alternate) @as(f32, 110) else 82), .y = footer + 6, .w = if (alternate) 102 else 74, .h = 26 },
        .visible = visible,
    };
}

pub fn move(app: *App, down: bool) void {
    const state = &app.path_picker;
    if (state.len == 0) return;
    const index = if (state.selected) |current|
        (if (down) @min(current + 1, state.len - 1) else current -| 1)
    else if (down) @as(usize, 0) else state.len - 1;
    state.selected = index;
    const visible = geometry(app).visible;
    state.scroll = if (index < state.scroll) index else @max(state.scroll, index + 1 -| visible);
}

pub fn scroll(app: *App, delta: f32) void {
    const state = &app.path_picker;
    const visible = geometry(app).visible;
    const row_delta: i64 = @intFromFloat(std.math.clamp(delta, -256, 256));
    state.scroll = @intCast(std.math.clamp(@as(i64, @intCast(state.scroll)) + row_delta, 0, @as(i64, @intCast(state.len -| visible))));
}

pub fn click(app: *App, x: f32, y: f32, clicks: u8) !void {
    const layout = geometry(app);
    if (layout.cancel.contains(x, y) or !layout.frame.contains(x, y)) return app.dialogKey(.escape);
    if (layout.secondary) |button| if (button.contains(x, y)) return @import("../input/actions.zig").confirmPath(app, true);
    if (layout.confirm.contains(x, y)) return @import("../input/actions.zig").confirmPath(app, false);
    if (!layout.list.contains(x, y)) return;
    const index = app.path_picker.scroll + @as(usize, @intFromFloat((y - layout.list.y) / row_height));
    if (index >= app.path_picker.len) return;
    app.path_picker.selected = index;
    if (clicks >= 2) try app.dialogKey(.return_key);
}

pub fn draw(app: *App) !void {
    const t = app.settings.theme;
    const r = &app.renderer;
    const state = &app.path_picker;
    const g = geometry(app);
    state.scroll = @min(state.scroll, state.len -| g.visible);
    try app.fill(.{ .w = app.layout.width, .h = app.layout.height }, .{ 0, 0, 0, 51 });
    try r.roundBox(g.frame.x, g.frame.y, g.frame.w, g.frame.h, 8, t.elevated_surface, t.border_variant);
    try r.roundBox(g.input.x, g.input.y, g.input.w, g.input.h, 4, t.editor, t.border_focused);
    {
        app.clip(g.input);
        defer r.setClip(null);
        const query = app.path_input.items;
        const start = g.input.x + 8;
        const end = start + r.widthUi(query);
        const offset = @max(0, end - (g.input.x + g.input.w - 8));
        try r.textUi(if (query.len == 0) "[directory/]filename.ext" else query, start - offset, g.input.y + 19, if (query.len == 0) t.muted else t.text);
        if (app.focused) try r.rect(end - offset, g.input.y + 6, 1, 16, t.accent);
    }
    {
        app.clip(g.list);
        defer r.setClip(null);
        if (state.len == 0) try r.textSmall(if (state.unavailable) "Directory unavailable" else "No matching paths", g.list.x + 8, g.list.y + 18, t.muted);
        for (state.scroll..@min(state.len, state.scroll + g.visible)) |index| {
            const entry = state.entries[index];
            const y = g.list.y + @as(f32, @floatFromInt(index - state.scroll)) * row_height;
            const row: Rect = .{ .x = g.list.x, .y = y, .w = g.list.w, .h = row_height };
            if (state.selected == index or row.contains(app.mouse_x, app.mouse_y))
                try r.roundRect(row.x, row.y, row.w, row.h, 4, if (state.selected == index) t.ghost_element_selected else t.ghost_element_hover);
            try r.icon(icons.svg(if (entry.directory) "ui:folder" else "ui:file"), row.x + 8, y + 5, 16, t.muted);
            try r.textUi(entry.name, row.x + 32, y + 18, t.text);
        }
    }
    try r.rect(g.frame.x + 1, g.list.y + g.list.h, g.frame.w - 2, 1, t.border_variant);
    try footerButton(app, g.cancel, "Cancel");
    if (g.secondary) |secondary| try footerButton(app, secondary, "New Window");
    try footerButton(app, g.confirm, if (g.secondary != null) "This Window" else if (app.dialog == .save) "Save" else "Open");
}

fn footerButton(app: *App, button: Rect, label: []const u8) !void {
    const t = app.settings.theme;
    const r = &app.renderer;
    try r.roundBox(button.x, button.y, button.w, button.h, 4, if (button.contains(app.mouse_x, app.mouse_y)) t.ghost_element_hover else t.elevated_surface, t.border);
    try r.textSmall(label, button.x + (button.w - r.widthSmall(label)) / 2, button.y + 17, t.text);
}
