//! Shell geometry comes from Zafi; text layout stays in the editor grid.
const std = @import("std");
const zafi = @import("zafi");
pub const Rect = struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,
    pub fn contains(self: Rect, x: f32, y: f32) bool {
        return x >= self.x and y >= self.y and x < self.x + self.w and y < self.y + self.h;
    }
};
/// Match Zed's two-row condition, evaluated independently for each pane.
pub fn separateTabRows(enabled: bool, pinned: usize, tabs: usize, extra_unpinned: bool) bool {
    return enabled and pinned > 0 and (pinned < tabs or extra_unpinned);
}

test "separate tab rows require pinned and unpinned items" {
    try std.testing.expect(!separateTabRows(false, 1, 2, false));
    try std.testing.expect(!separateTabRows(true, 0, 2, false));
    try std.testing.expect(!separateTabRows(true, 2, 2, false));
    try std.testing.expect(separateTabRows(true, 1, 2, false));
    try std.testing.expect(separateTabRows(true, 2, 2, true));
}

pub const Layout = struct {
    tree: zafi.Tree,
    root: zafi.NodeId,
    title: zafi.NodeId,
    body: zafi.NodeId,
    panel: zafi.NodeId,
    pane: zafi.NodeId,
    tabs: zafi.NodeId,
    editor: zafi.NodeId,
    status: zafi.NodeId,
    width: f32 = 0,
    height: f32 = 0,
    panel_width: f32 = -1,
    panel_right: bool = false,
    status_visible: bool = true,
    /// Absolute geometry of the pane currently being rendered or hit-tested.
    pane_override: ?Rect = null,
    pane_tab_height: f32 = 32,
    pub fn configure(self: *Layout, panel_right: bool, status_visible: bool) !void {
        if (self.panel_right == panel_right and self.status_visible == status_visible) return;
        try self.tree.set_style(self.body, .{ .flex_direction = if (panel_right) .row_reverse else .row, .flex_grow = 1, .min_size = .{ .width = .length(0), .height = .length(0) } });
        try self.tree.set_style(self.status, .{ .size = .{ .width = .auto, .height = .length(if (status_visible) 26 else 0) }, .flex_shrink = 0 });
        self.panel_right = panel_right;
        self.status_visible = status_visible;
        self.panel_width = -1;
    }
    pub fn init(gpa: std.mem.Allocator) !Layout {
        var tree = zafi.Tree.init(gpa);
        errdefer tree.deinit();
        const title = try tree.new_leaf(.{ .size = .{ .width = .auto, .height = .length(34) }, .flex_shrink = 0 });
        const panel = try tree.new_leaf(.{ .size = .{ .width = .length(240), .height = .auto }, .flex_shrink = 0 });
        const tabs = try tree.new_leaf(.{ .size = .{ .width = .auto, .height = .length(32) }, .flex_shrink = 0 });
        const editor = try tree.new_leaf(.{ .flex_grow = 1, .min_size = .{ .height = .length(0), .width = .length(0) } });
        const pane = try tree.new_with_children(.{ .flex_direction = .column, .flex_grow = 1, .min_size = .{ .width = .length(0), .height = .length(0) } }, &.{ tabs, editor });
        const body = try tree.new_with_children(.{ .flex_grow = 1, .min_size = .{ .width = .length(0), .height = .length(0) } }, &.{ panel, pane });
        const status = try tree.new_leaf(.{ .size = .{ .width = .auto, .height = .length(26) }, .flex_shrink = 0 });
        const root = try tree.new_with_children(.{ .flex_direction = .column }, &.{ title, body, status });
        return .{ .tree = tree, .root = root, .title = title, .body = body, .panel = panel, .pane = pane, .tabs = tabs, .editor = editor, .status = status };
    }
    pub fn deinit(self: *Layout) void {
        self.tree.deinit();
    }
    pub fn resize(self: *Layout, w: f32, h: f32, panel: f32) !void {
        if (w == self.width and h == self.height and panel == self.panel_width) return;
        try self.tree.set_style(self.root, .{ .flex_direction = .column, .size = .{ .width = .length(w), .height = .length(h) } });
        try self.tree.set_style(self.panel, .{ .size = .{ .width = .length(panel), .height = .auto }, .flex_shrink = 0 });
        try self.tree.compute_layout(self.root, .{ .width = .{ .definite = w }, .height = .{ .definite = h } });
        self.width = w;
        self.height = h;
        self.panel_width = panel;
    }
    pub fn rect(self: *Layout, id: zafi.NodeId) !Rect {
        if (self.pane_override) |pane| {
            const tab_height = @min(@max(pane.h, 0), self.pane_tab_height);
            if (id == self.tabs) return .{ .x = pane.x, .y = pane.y, .w = pane.w, .h = tab_height };
            if (id == self.editor) return .{ .x = pane.x, .y = pane.y + tab_height, .w = pane.w, .h = @max(0, pane.h - tab_height) };
        }
        const l = try self.tree.layout_of(id);
        var result: Rect = .{ .x = l.location.x, .y = l.location.y, .w = l.size.width, .h = l.size.height };
        if (id == self.panel or id == self.pane) {
            const p = try self.tree.layout_of(self.body);
            result.x += p.location.x;
            result.y += p.location.y;
        }
        if (id == self.tabs or id == self.editor) {
            const p = try self.rect(self.pane);
            result.x += p.x;
            result.y += p.y;
        }
        return result;
    }
};
test "right docking and hidden status recompute layout at unchanged window size" {
    var l = try Layout.init(std.testing.allocator);
    defer l.deinit();
    try l.resize(1000, 700, 240);
    try l.configure(true, false);
    try l.resize(1000, 700, 240);
    const panel = try l.rect(l.panel);
    const editor = try l.rect(l.editor);
    try std.testing.expectEqual(@as(f32, 760), panel.x);
    try std.testing.expectEqual(@as(f32, 0), editor.x);
    try std.testing.expectEqual(@as(f32, 634), editor.h);
    try std.testing.expectEqual(@as(f32, 0), (try l.rect(l.status)).h);
}

test "pane override clips tab height and leaves shell geometry unchanged" {
    var l = try Layout.init(std.testing.allocator);
    defer l.deinit();
    try l.resize(1000, 700, 240);
    const root_pane = try l.rect(l.pane);
    const panel = try l.rect(l.panel);
    const status = try l.rect(l.status);
    l.pane_override = .{ .x = 500, .y = 300, .w = 200, .h = 20 };
    try std.testing.expectEqualDeep(Rect{ .x = 500, .y = 300, .w = 200, .h = 20 }, try l.rect(l.tabs));
    try std.testing.expectEqualDeep(Rect{ .x = 500, .y = 320, .w = 200, .h = 0 }, try l.rect(l.editor));
    try std.testing.expectEqualDeep(root_pane, try l.rect(l.pane));
    try std.testing.expectEqualDeep(panel, try l.rect(l.panel));
    try std.testing.expectEqualDeep(status, try l.rect(l.status));
    l.pane_override = .{ .x = 500, .y = 300, .w = 200, .h = 100 };
    try std.testing.expectEqualDeep(Rect{ .x = 500, .y = 300, .w = 200, .h = 32 }, try l.rect(l.tabs));
    try std.testing.expectEqualDeep(Rect{ .x = 500, .y = 332, .w = 200, .h = 68 }, try l.rect(l.editor));
    l.pane_override = null;
    try std.testing.expectEqual(@as(f32, 240), (try l.rect(l.editor)).x);
}

test "shell resizes and hides project panel without overlapping status" {
    var l = try Layout.init(std.testing.allocator);
    defer l.deinit();
    try l.resize(1000, 700, 240);
    const editor = try l.rect(l.editor);
    try std.testing.expectEqual(@as(f32, 240), editor.x);
    try std.testing.expectEqual(@as(f32, 66), editor.y);
    try std.testing.expectEqual(@as(f32, 608), editor.h);
    try l.resize(640, 480, 0);
    const small = try l.rect(l.editor);
    try std.testing.expectEqual(@as(f32, 0), small.x);
    try std.testing.expectEqual(@as(f32, 640), small.w);
}

test "pane override supports a two-row tab bar" {
    var l = try Layout.init(std.testing.allocator);
    defer l.deinit();
    try l.resize(800, 600, 0);
    l.pane_override = .{ .x = 10, .y = 20, .w = 400, .h = 200 };
    l.pane_tab_height = 64;
    try std.testing.expectEqualDeep(Rect{ .x = 10, .y = 20, .w = 400, .h = 64 }, try l.rect(l.tabs));
    try std.testing.expectEqualDeep(Rect{ .x = 10, .y = 84, .w = 400, .h = 136 }, try l.rect(l.editor));
}
