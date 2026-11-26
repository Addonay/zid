//! One responsibility per view/controller; application owns retained state.
const std = @import("std");
const ui = @import("../../platform/ui.zig");
const zid = @import("zid");
const path_picker = @import("../views/path_picker.zig");
const App = @import("../app.zig").App;
const config = @import("../config.zig");
const Rect = @import("../layout.zig").Rect;
const syntax = zid.syntax;
const max_line_bytes = 64 * 1024;
pub fn pathDialog(self: *App, kind: @FieldType(App, "dialog")) !void {
    self.path_input.clearRetainingCapacity();
    if (kind == .save) {
        if (self.workspace.currentOrNull()) |doc| try self.path_input.appendSlice(self.gpa, doc.path orelse "");
    }
    self.dialog = kind;
    try path_picker.refresh(self);
}
pub fn dialogKey(self: *App, key: ui.Key) !void {
    if (self.dialog == .settings) {
        try @import("../views/settings_dialog.zig").handleKey(self, key);
        return;
    }
    if (key == .escape) {
        self.dialog = .none;
        self.close_after_save = false;
        if (self.quit_after_save) @import("../workspace_windows.zig").Session.cancelClose(self);
        self.quit_after_save = false;
        return;
    }
    if (self.dialog == .open or self.dialog == .save) {
        if (key == .up or key == .down) {
            path_picker.move(self, key == .down);
            return;
        }
        if (key == .tab) {
            _ = try path_picker.complete(self, self.path_picker.selected orelse 0, true);
            return;
        }
        if (key == .return_key) return confirmPath(self, self.dialog == .open and App.ctrlHeld());
        if (key == .backspace and self.path_input.items.len > 0) {
            var n = self.path_input.items.len - 1;
            while (n > 0 and self.path_input.items[n] & 0xc0 == 0x80) n -= 1;
            self.path_input.shrinkRetainingCapacity(n);
            try path_picker.refresh(self);
        } else if (key == .v and App.ctrlHeld()) {
            const text = try self.readClipboard();
            defer self.gpa.free(text);
            try path_picker.insert(self, text);
        } else if (key == .a and App.ctrlHeld()) {
            self.path_input.clearRetainingCapacity();
            try path_picker.refresh(self);
        }
        return;
    }
    if (key == .d) {
        self.suppress_choice_text = true;
        if (self.dialog == .quit) self.running = false else {
            self.workspace.current().saved_revision = self.workspace.current().revision;
            try self.workspace.closeActive();
        }
        self.panePresentation().syntax_document = null;
        self.dialog = .none;
    } else if (key == .s) {
        self.suppress_choice_text = true;
        if (self.dialog == .quit) {
            for (self.workspace.documents.items) |*d| if (d.dirty() and d.path == null) {
                self.notice("Untitled documents need Save As before quitting", .{});
                self.dialog = .none;
                return;
            };
            const active = self.workspace.active;
            defer self.workspace.active = active;
            for (self.workspace.documents.items, 0..) |*d, i| if (d.dirty()) {
                self.workspace.active = i;
                try self.workspace.save(null);
            };
            self.running = false;
        } else if (self.workspace.current().path == null) {
            self.close_after_save = true;
            try self.pathDialog(.save);
            return;
        } else {
            try self.workspace.save(null);
            try self.workspace.closeActive();
        }
        self.dialog = .none;
    }
}

pub fn confirmPath(self: *App, new_window: bool) !void {
    if (self.path_picker.selected) |index| {
        if (try path_picker.complete(self, index, self.dialog == .save) and self.dialog == .save) return;
    }
    if (self.path_input.items.len == 0) return;
    const requested = try path_picker.resolve(self, self.path_input.items);
    defer self.gpa.free(requested);

    if (self.dialog == .open) {
        if (new_window and !self.headless) {
            try @import("../workspace_windows.zig").Session.newWindow(self, requested);
        } else {
            const stat = try std.Io.Dir.cwd().statFile(self.io, requested, .{});
            if (stat.kind == .directory) try self.openProject(requested) else try self.workspace.open(requested);
        }
    } else {
        const document = self.workspace.currentOrNull() orelse return error.NoDocument;
        const approved_stat = std.Io.Dir.cwd().statFile(self.io, requested, .{}) catch |err| blk: {
            if (err != error.FileNotFound) return err;
            break :blk null;
        };
        const expectation: zid.Workspace.SaveExpectation = if (approved_stat) |stat| .{ .existing = zid.Document.DiskIdentity.fromStat(stat) } else .absent;
        if (approved_stat != null and (document.path == null or !std.mem.eql(u8, requested, document.path.?))) {
            try @import("../views/prompt.zig").replaceFile(self, requested, document.instance_id, expectation);
            self.dialog = .none;
            return;
        }
        try self.workspace.saveWithExpectation(requested, expectation);
        self.refreshProject() catch |err| self.notice("Saved; project refresh: {s}", .{@errorName(err)});
    }
    self.dialog = .none;
    try @import("../workspace_actions.zig").finishInWindowSave(self);
    self.panel_focus = false;
    self.message_len = 0;
}
