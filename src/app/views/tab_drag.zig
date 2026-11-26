//! Window-local tab drag and drop. Document ownership stays in Workspace.
const std = @import("std");
const App = @import("../app.zig").App;
const Rect = @import("../layout.zig").Rect;
const panes = @import("../pane_tree.zig");

pub const Drag = struct {
    source: usize,
    document: u64,
    start_x: f32,
    start_y: f32,
    started: bool = false,

    pub fn move(self: *Drag, x: f32, y: f32) void {
        const dx = x - self.start_x;
        const dy = y - self.start_y;
        self.started = self.started or dx * dx + dy * dy >= 25;
    }
};

pub const Target = struct {
    pane: usize,
    before: ?u64 = null,
    pinned: ?bool = null,
    split: ?panes.Direction = null,
    indicator: Rect,
    tab_insertion: bool = false,
};

fn half(rect: Rect, direction: panes.Direction) Rect {
    var r = rect;
    switch (direction) {
        .left, .right => {
            r.w /= 2;
            if (direction == .right) r.x += r.w;
        },
        .up, .down => {
            r.h /= 2;
            if (direction == .down) r.y += r.h;
        },
    }
    return r;
}

pub fn target(app: *App, x: f32, y: f32) !?Target {
    const root = try app.layout.rect(app.layout.pane);
    if (!root.contains(x, y)) return null;
    const placement = app.pane_tree.layout(.{ .x = root.x, .y = root.y, .w = root.w, .h = root.h });
    for (placement.panes[0..placement.pane_count]) |placed| {
        if (app.zoomed_pane != null and app.zoomed_pane != placed.id) continue;
        const r = placed.rect;
        const bounds: Rect = if (app.zoomed_pane != null) root else .{ .x = r.x, .y = r.y, .w = r.w, .h = r.h };
        if (!bounds.contains(x, y)) continue;
        const separate = app.paneHasSeparateTabRows(placed.id);
        const tab_height = @min(@as(f32, if (separate) 64 else 32), bounds.h);
        if (y < bounds.y + tab_height) {
            const pinned_row = separate and y < bounds.y + 32;
            const row_y = if (separate and !pinned_row) bounds.y + 32 else bounds.y;
            const row_height = @min(32, bounds.y + tab_height - row_y);
            var marker = bounds.x + 6;
            const pane = app.pane_views.pane(placed.id) orelse return null;
            for (app.tab_hits.items) |hit| {
                if (hit.pane != placed.id or hit.index >= app.workspace.documents.items.len or hit.rect.y != row_y) continue;
                const document = app.workspace.documents.items[hit.index].instance_id;
                if (x < hit.rect.x + hit.rect.w / 2) return .{
                    .pane = placed.id,
                    .before = document,
                    .pinned = app.pane_views.isPinned(placed.id, document),
                    .indicator = .{ .x = hit.rect.x, .y = row_y, .w = 2, .h = row_height },
                    .tab_insertion = true,
                };
                marker = hit.rect.x + hit.rect.w;
            }
            return .{
                .pane = placed.id,
                .pinned = if (separate) pinned_row else if (pane.views.items.len == 0) null else false,
                .indicator = .{ .x = @min(marker, bounds.x + bounds.w - 2), .y = row_y, .w = 2, .h = row_height },
                .tab_insertion = true,
            };
        }
        const editor: Rect = .{ .x = bounds.x, .y = bounds.y + tab_height, .w = bounds.w, .h = bounds.h - tab_height };
        const split = panes.dropDirection(.{ .x = editor.x, .y = editor.y, .w = editor.w, .h = editor.h }, x, y, app.settings.drop_target_size);
        return .{ .pane = placed.id, .split = split, .indicator = if (split) |direction| half(editor, direction) else editor };
    }
    return null;
}

pub fn draw(app: *App) !void {
    const drag = app.tab_drag orelse return;
    if (!drag.started) return;
    const theme = app.settings.theme;
    if (try target(app, app.mouse_x, app.mouse_y)) |drop| {
        try app.fill(drop.indicator, if (drop.tab_insertion) theme.accent else theme.drop_target);
    }

    for (app.workspace.documents.items) |*doc| {
        if (doc.instance_id != drag.document) continue;
        const label = if (doc.path) |path| std.fs.path.basename(path) else "untitled";
        const width = @min(224, app.renderer.widthUi(label) + 20);
        if (app.layout.width < width + 8 or app.layout.height < 36) break;
        const rect: Rect = .{
            .x = std.math.clamp(app.mouse_x + 10, 4, app.layout.width - width - 4),
            .y = std.math.clamp(app.mouse_y + 10, 4, app.layout.height - 32),
            .w = width,
            .h = 28,
        };
        try app.renderer.roundBox(rect.x, rect.y, rect.w, rect.h, 4, theme.elevated_surface, theme.border);
        app.clip(.{ .x = rect.x + 8, .y = rect.y, .w = @max(0, rect.w - 16), .h = rect.h });
        defer app.renderer.setClip(null);
        try app.renderer.textUi(label, rect.x + 10, rect.y + 19, theme.text);
        break;
    }
}
