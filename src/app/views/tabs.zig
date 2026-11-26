//! One responsibility per view/controller; application owns retained state.
const std = @import("std");
const ui = @import("../../platform/ui.zig");
const zid = @import("zid");
const App = @import("../app.zig").App;
const config = @import("../config.zig");
const Rect = @import("../layout.zig").Rect;
const syntax = zid.syntax;
const icons = @import("icons");
const pure_geometry = @import("geometry.zig");

/// Zed's `Tab::container_height` is `DynamicSpacing::Base32` (32px at the Default density)
/// with a 1px bottom border (`crates/ui/src/components/tab.rs`), so content is 31px tall.
/// Children are vertically centred (`items_center`), and the label baseline keeps the
/// optical offset from the previous 35px layout.
const content_offset: f32 = 1;
const padding_x: f32 = 8;
const icon_size: f32 = 16;
const label_gap: f32 = 8;
const label_baseline_offset: f32 = 21;
/// Zed keeps the tab start slot (12px + 2px gap) even when `tabs.file_icons` is off,
/// so labels start 22px in; the end slot adds 4px gap, the close button and padding.
const start_slot: f32 = 14;

/// Shared tab content and end-slot geometry for painting and parent hit testing.
/// Zed's square close control is 24px; this view reserves a 28px trailing slot.
pub const TabGeometry = struct {
    label_clip: Rect,
    icon_x: f32,
    icon_y: f32,
    label_x: f32,
    label_baseline: f32,
    end_slot: Rect,
    close_icon_x: f32,
    close_icon_y: f32,
    dirty_dot_x: f32,
    dirty_dot_y: f32,
};

fn centredY(tab: Rect, size: f32) f32 {
    return tab.y + @round((tab.h - content_offset - size) / 2);
}

pub fn geometry(tab: Rect) TabGeometry {
    return .{
        .label_clip = .{ .x = tab.x + padding_x, .y = tab.y, .w = @max(0, tab.w - 30), .h = tab.h },
        .icon_x = tab.x + padding_x,
        .icon_y = centredY(tab, icon_size),
        .label_x = tab.x + padding_x + icon_size + label_gap,
        .label_baseline = tab.y + label_baseline_offset,
        .end_slot = blk: {
            const slot = pure_geometry.tabEndSlot(tab.x, tab.w, tab.y, tab.h);
            break :blk .{ .x = slot.x, .y = slot.y, .w = slot.w, .h = slot.h };
        },
        .close_icon_x = tab.x + tab.w - 24,
        .close_icon_y = centredY(tab, 14),
        .dirty_dot_x = tab.x + tab.w - 22,
        .dirty_dot_y = centredY(tab, 10),
    };
}

/// Parent mouse handling should use this instead of a fixed `tab.x + tab.w - 24` test.
pub fn closeHit(tab: Rect, mx: f32, my: f32) bool {
    const g = geometry(tab);
    return tab.contains(mx, my) and pure_geometry.contains(.{ .x = g.end_slot.x, .y = g.end_slot.y, .w = g.end_slot.w, .h = g.end_slot.h }, mx, my);
}

/// Zed `TabBar` start and end slots (`ui/src/components/tab_bar.rs`): `Base06`
/// horizontal padding, `Base04` gaps, a 1px border towards the tabs. The start slot
/// holds the nav-history buttons (`pane.rs`, `show_nav_history_buttons`); the end
/// slot holds New, Split and Zoom (`default_render_tab_bar_buttons`), shown only
/// while the pane is focused.
pub const BarButton = enum { back, forward, new, split, zoom };
const slot_pad: f32 = 6;
const slot_gap: f32 = 4;
const slot_button: f32 = 22;
fn slotWidth(count: usize) f32 {
    if (count == 0) return 0;
    const n: f32 = @floatFromInt(count);
    return slot_pad * 2 + n * slot_button + (n - 1) * slot_gap + 1;
}
fn paneFocused(self: *App) bool {
    if (self.drawingPassivePane()) return false;
    return switch (@import("../input/commands.zig").focus(self)) {
        .editor, .workspace, .buffer_search => true,
        else => false,
    };
}
const start_buttons = [_]BarButton{ .back, .forward };
const end_buttons = [_]BarButton{ .new, .split, .zoom };
fn startCount(self: *App) usize {
    return if (self.settings.tab_nav_buttons) start_buttons.len else 0;
}
fn endCount(self: *App) usize {
    return if (self.settings.tab_bar_buttons and paneFocused(self)) end_buttons.len else 0;
}
const ButtonHit = struct { button: BarButton, rect: Rect };
fn buttons(self: *App, bar: Rect, out: *[5]ButtonHit) []ButtonHit {
    var n: usize = 0;
    const y = bar.y + @round((bar.h - 1 - slot_button) / 2);
    var x = bar.x + slot_pad;
    for (start_buttons[0..startCount(self)]) |b| {
        out[n] = .{ .button = b, .rect = .{ .x = x, .y = y, .w = slot_button, .h = slot_button } };
        n += 1;
        x += slot_button + slot_gap;
    }
    x = bar.x + bar.w - slotWidth(endCount(self)) + 1 + slot_pad;
    for (end_buttons[0..endCount(self)]) |b| {
        out[n] = .{ .button = b, .rect = .{ .x = x, .y = y, .w = slot_button, .h = slot_button } };
        n += 1;
        x += slot_button + slot_gap;
    }
    return out[0..n];
}
pub fn buttonAt(self: *App, mx: f32, my: f32) !?BarButton {
    var bar = try self.layout.rect(self.layout.tabs);
    bar.h = @min(bar.h, 32);
    var buf: [5]ButtonHit = undefined;
    for (buttons(self, bar, &buf)) |hit| if (hit.rect.contains(mx, my)) return hit.button;
    return null;
}
pub fn clickButton(self: *App, button: BarButton) !void {
    switch (button) {
        .back => try self.runCommand(.@"pane::GoBack"),
        .forward => try self.runCommand(.@"pane::GoForward"),
        .new => try self.runCommand(.@"workspace::NewFile"),
        .split => {
            const menu = @import("context_menu.zig");
            const tabs = try self.layout.rect(self.layout.tabs);
            var choices: menu.Menu = .{ .x = self.mouse_x, .y = tabs.y + tabs.h, .anchor = .top_right };
            choices.action("Split Up", "pane::SplitUp");
            choices.action("Split Down", "pane::SplitDown");
            choices.action("Split Left", "pane::SplitLeft");
            choices.action("Split Right", "pane::SplitRight");
            menu.open(self, choices);
        },
        .zoom => try self.runCommand(.@"workspace::ToggleZoom"),
    }
}

const Row = enum { combined, pinned, unpinned };

pub fn drawTabs(self: *App) !void {
    const full = try self.layout.rect(self.layout.tabs);
    const separate = self.paneHasSeparateTabRows(self.drawing_pane orelse self.pane_views.active);
    if (separate) {
        const top_height = @min(full.h, 32);
        try drawRow(self, .{ .x = full.x, .y = full.y, .w = full.w, .h = top_height }, .pinned);
        if (full.h > top_height) try drawRow(self, .{ .x = full.x, .y = full.y + top_height, .w = full.w, .h = full.h - top_height }, .unpinned);
    } else try drawRow(self, full, .combined);
}

fn drawRow(self: *App, full: Rect, row: Row) !void {
    const t = self.settings.theme;
    try self.fill(full, t.tab_bar);
    try self.renderer.rect(full.x, full.y + full.h - 1, full.w, 1, t.border);
    if (row != .unpinned) {
        var buf: [5]ButtonHit = undefined;
        const start_w = slotWidth(startCount(self));
        const end_w = slotWidth(endCount(self));
        if (start_w > 0) try self.renderer.rect(full.x + start_w - 1, full.y, 1, full.h, t.border);
        if (end_w > 0) try self.renderer.rect(full.x + full.w - end_w, full.y, 1, full.h, t.border);
        for (buttons(self, full, &buf)) |hit| {
            const tip: struct { []const u8, []const u8 } = switch (hit.button) {
                .back => .{ "Go Back", "pane::GoBack" },
                .forward => .{ "Go Forward", "pane::GoForward" },
                .new => .{ "New...", "" },
                .split => .{ "Split Pane", "" },
                .zoom => .{ if (self.zoomed_pane != null) "Zoom Out" else "Zoom In", "workspace::ToggleZoom" },
            };
            @import("tooltip.zig").register(self, .{ .rect = hit.rect, .title = tip[0], .action = tip[1] });
            const disabled = switch (hit.button) {
                .back => self.drawingPassivePane() or !self.workspace.canNavigate(true),
                .forward => self.drawingPassivePane() or !self.workspace.canNavigate(false),
                else => false,
            };
            if (!disabled and hit.rect.contains(self.mouse_x, self.mouse_y)) try self.renderer.roundRect(hit.rect.x, hit.rect.y, hit.rect.w, hit.rect.h, 4, t.ghost_element_hover);
            const name = switch (hit.button) {
                .back => "ui:arrow_left",
                .forward => "ui:arrow_right",
                .new => "ui:plus",
                .split => "ui:split",
                .zoom => "ui:maximize",
            };
            var color = t.icon;
            if (disabled) color = t.icon_disabled;
            try self.renderer.icon(icons.svg(name), hit.rect.x + 4, hit.rect.y + 4, 14, color);
        }
    }
    const start_w = if (row == .unpinned) 0 else slotWidth(startCount(self));
    const end_w = if (row == .unpinned) 0 else slotWidth(endCount(self));
    const bar: Rect = .{ .x = full.x + start_w, .y = full.y, .w = @max(0, full.w - start_w - end_w), .h = full.h };
    self.clip(bar);
    defer self.renderer.setClip(null);
    const presentation = self.panePresentation();
    const count = self.paneTabCount();
    const active_slot = self.paneActiveSlot();
    const pinned_count = self.panePinnedCount();
    presentation.pinned_first = @min(presentation.pinned_first, pinned_count -| 1);
    presentation.tabs_first = std.math.clamp(presentation.tabs_first, pinned_count, count);
    const onboarding_width: f32 = if (row != .pinned and !self.drawingPassivePane() and self.onboarding != null)
        @min(self.renderer.widthUi(self.onboarding.?.kind.label()) + padding_x + start_slot + 26, bar.w)
    else
        0;
    const available = @max(0, bar.w - onboarding_width);
    // Reveal the active item in its row, including when pinned tabs overflow.
    if (active_slot < pinned_count and row != .unpinned) {
        presentation.pinned_first = @min(presentation.pinned_first, active_slot);
        var needed: f32 = 0;
        for (presentation.pinned_first..active_slot + 1) |slot| {
            if (self.paneTabIndex(slot)) |index| needed += self.tabWidth(&self.workspace.documents.items[index]);
        }
        while (needed > available and presentation.pinned_first < active_slot) {
            if (self.paneTabIndex(presentation.pinned_first)) |index| needed -= self.tabWidth(&self.workspace.documents.items[index]);
            presentation.pinned_first += 1;
        }
    } else if (active_slot >= pinned_count and active_slot < count and row != .pinned) {
        presentation.tabs_first = @min(presentation.tabs_first, active_slot);
        var needed: f32 = 0;
        if (row == .combined) for (presentation.pinned_first..pinned_count) |slot| {
            if (self.paneTabIndex(slot)) |index| needed += self.tabWidth(&self.workspace.documents.items[index]);
        };
        for (presentation.tabs_first..active_slot + 1) |slot| {
            if (self.paneTabIndex(slot)) |index| needed += self.tabWidth(&self.workspace.documents.items[index]);
        }
        while (needed > available and presentation.tabs_first < active_slot) {
            if (self.paneTabIndex(presentation.tabs_first)) |index| needed -= self.tabWidth(&self.workspace.documents.items[index]);
            presentation.tabs_first += 1;
        }
        if (row == .combined) while (needed > available and presentation.pinned_first < pinned_count) {
            if (self.paneTabIndex(presentation.pinned_first)) |index| needed -= self.tabWidth(&self.workspace.documents.items[index]);
            presentation.pinned_first += 1;
        };
    }
    var x = bar.x;
    // The onboarding page is a pane item ahead of the documents (Zed opens it as the
    // first item of a new workspace). Labels never carry a file icon.
    if (!self.drawingPassivePane() and row != .pinned) self.onboarding_tab = .{};
    if (row != .pinned and !self.drawingPassivePane() and self.onboarding != null) {
        const state = self.onboarding.?;
        const label = state.kind.label();
        const w = @min(self.renderer.widthUi(label) + padding_x + start_slot + 26, bar.w);
        const r: Rect = .{ .x = x, .y = bar.y, .w = w, .h = bar.h };
        const g = geometry(r);
        if (state.active) {
            try self.fill(r, t.active_tab);
            try self.renderer.rect(x, bar.y, w, 1, t.accent);
        } else try self.fill(.{ .x = x, .y = bar.y, .w = w, .h = bar.h - 1 }, t.inactive_tab);
        try self.renderer.rect(x + w - 1, bar.y, 1, bar.h, t.border);
        try self.renderer.textUi(label, g.icon_x + start_slot, g.label_baseline, if (state.active) t.text else t.muted);
        if (r.contains(self.mouse_x, self.mouse_y)) try self.renderer.icon(icons.svg("close"), g.close_icon_x, g.close_icon_y, 14, t.muted);
        self.onboarding_tab = r;
        x += w;
    }
    // Reserve room for the active keymap item when document tabs overflow.
    const keymap_active = row != .pinned and !self.drawingPassivePane() and self.keymap_editor_open;
    const keymap_width = if (keymap_active) @min(self.renderer.widthUi("Keymap Editor") + 72, @max(0, bar.x + bar.w - x)) else 0;
    const document_end = bar.x + bar.w - keymap_width;
    const visible_pinned = if (row == .unpinned) 0 else pinned_count - presentation.pinned_first;
    const visible_unpinned = if (row == .pinned) 0 else count - presentation.tabs_first;
    for (0..visible_pinned + visible_unpinned) |visible_slot| {
        const pinned = visible_slot < visible_pinned;
        const slot = if (pinned) presentation.pinned_first + visible_slot else presentation.tabs_first + (visible_slot - visible_pinned);
        if (x >= document_end) break;
        const index = self.paneTabIndex(slot) orelse continue;
        const doc = &self.workspace.documents.items[index];
        const w = @min(self.tabWidth(doc), @max(0, document_end - x));
        const r: Rect = .{ .x = x, .y = bar.y, .w = w, .h = bar.h };
        const g = geometry(r);
        const is_active = index == self.workspace.active and (self.drawingPassivePane() or (!self.keymap_editor_open and !(if (self.onboarding) |o| o.active else false)));
        // Zed's inactive tabs keep their 1px bottom border; active tabs open into the editor.
        if (is_active) {
            try self.fill(r, t.active_tab);
            try self.renderer.rect(x, bar.y, w, 1, t.accent);
        } else try self.fill(.{ .x = x, .y = bar.y, .w = w, .h = bar.h - 1 }, t.inactive_tab);
        try self.renderer.rect(x + w - 1, bar.y, 1, bar.h, t.border);
        const name = if (doc.path) |path| std.fs.path.basename(path) else "untitled";
        self.clip(g.label_clip);
        // Zed `tabs.file_icons` defaults to false; the label then starts at the padding.
        if (self.settings.tab_file_icons) try self.drawIcon(self.fileIcon(doc.path orelse ""), g.icon_x, g.icon_y, 16, t.muted);
        try self.renderer.textUi(name, if (self.settings.tab_file_icons) g.label_x else g.icon_x + start_slot, g.label_baseline, if (is_active) t.text else t.muted);
        self.clip(bar);
        // `show_close_button: "hover"`: the close button is `visible_on_hover` for every
        // tab; a dirty item shows its dot in the same slot otherwise.
        if (pinned) {
            try self.renderer.icon(icons.svg("ui:pin"), g.close_icon_x, g.close_icon_y, 14, t.muted);
            if (doc.dirty() and !self.settings.tab_file_icons) try self.renderer.icon(icons.svg("circle"), g.icon_x, centredY(r, 10), 10, t.muted);
        } else if (r.contains(self.mouse_x, self.mouse_y)) {
            try self.renderer.icon(icons.svg("close"), g.close_icon_x, g.close_icon_y, 14, t.muted);
        } else if (doc.dirty()) {
            try self.renderer.icon(icons.svg("circle"), g.dirty_dot_x, g.dirty_dot_y, 10, t.muted);
        }
        // Zed's tab tooltip is the item's full path.
        if (doc.path) |path| {
            // Paths under $HOME are shown with `~` (Zed `tildify`).
            const home = self.env_home orelse "";
            const shown = if (home.len > 0 and std.mem.startsWith(u8, path, home) and path.len > home.len and path[home.len] == '/')
                std.fmt.allocPrint(self.frame_arena.allocator(), "~{s}", .{path[home.len..]}) catch path
            else
                path;
            @import("tooltip.zig").register(self, .{ .rect = r, .title = shown });
        }
        if (pinned and closeHit(r, self.mouse_x, self.mouse_y)) {
            @import("tooltip.zig").register(self, .{ .rect = g.end_slot, .title = "Unpin Tab", .action = "pane::TogglePinTab" });
        }
        try self.tab_hits.append(self.gpa, .{ .rect = r, .index = index, .pane = self.drawing_pane orelse self.pane_views.active });
        x += w;
    }
    // The keymap editor is a workspace item like in Zed; it has no document behind it.
    if (row != .pinned and !self.drawingPassivePane() and self.keymap_editor_open and x < bar.x + bar.w) {
        const label = "Keymap Editor";
        const w = @min(self.renderer.widthUi(label) + 72, bar.x + bar.w - x);
        const g = geometry(.{ .x = x, .y = bar.y, .w = w, .h = bar.h });
        try self.fill(.{ .x = x, .y = bar.y, .w = w, .h = bar.h }, t.active_tab);
        try self.renderer.rect(x, bar.y, w, 1, t.accent);
        try self.renderer.rect(x + w - 1, bar.y, 1, bar.h, t.border);
        try self.renderer.icon(icons.svg("ui:notepad"), g.icon_x, g.icon_y, 16, t.muted);
        try self.renderer.textUi(label, g.label_x, g.label_baseline, t.text);
        try self.renderer.icon(icons.svg("close"), g.close_icon_x, g.close_icon_y, 14, t.muted);
        self.keymap_tab = .{ .x = x, .y = bar.y, .w = w, .h = bar.h };
    }
}
pub fn tabWidth(self: *App, doc: *const zid.Document) f32 {
    // Zed tabs are content-sized with `min_w_6` (24px); the 250px cap is Zid's.
    const icon: f32 = if (self.settings.tab_file_icons) icon_size + label_gap else start_slot;
    return std.math.clamp(self.renderer.widthUi(if (doc.path) |p| std.fs.path.basename(p) else "untitled") + padding_x + icon + 26, 24, 250);
}
