//! Workspace flows that go through prompts and path pickers, after Zed's
//! `Pane::close_item_by_id` / `save_item`, `Workspace::prepare_to_close` and the
//! project panel's remove flow.
//!
//! Path pickers follow `use_system_path_prompts` (default true): the desktop's own
//! dialog through Zui (the XDG file-chooser portal on Linux), or Zid's in-window path dialog.
const std = @import("std");
const ui = @import("../platform/ui.zig");
const zid = @import("zid");
const App = @import("app.zig").App;
const prompt = @import("views/prompt.zig");

pub const Purpose = enum { open_files, open_folder, save_as };
pub const PathPrompt = struct {
    /// 0 idle, 1 waiting for the dialog, 2 result ready.
    status: std.atomic.Value(u8) = .init(0),
    purpose: Purpose = .open_files,
    unavailable: bool = false,
    /// NUL-separated chosen paths.
    result: [16 * 1024]u8 = undefined,
    result_len: usize = 0,
    /// Document (instance id) to save, and whether to close it afterwards.
    doc_instance: u64 = 0,
    close_after: bool = false,
    quit_after: bool = false,
};

fn finish(s: *PathPrompt, list: []const []const u8) void {
    s.result_len = 0;
    for (list) |path| {
        if (s.result_len + path.len + 1 > s.result.len) break;
        @memcpy(s.result[s.result_len..][0..path.len], path);
        s.result[s.result_len + path.len] = 0;
        s.result_len += path.len + 1;
    }
    s.status.store(2, .release);
}

fn openResult(s: *PathPrompt, paths: anyerror!?[]const []const u8, _: *ui.zui.App) void {
    finish(s, (paths catch blk: {
        s.unavailable = true;
        break :blk null;
    }) orelse &.{});
}

fn saveResult(s: *PathPrompt, path: anyerror!?[]const u8, _: *ui.zui.App) void {
    if ((path catch blk: {
        s.unavailable = true;
        break :blk null;
    })) |p| finish(s, &.{p}) else finish(s, &.{});
}

/// `workspace::OpenFiles`.
pub fn openFiles(app: *App) !void {
    if (!app.settings.system_path_prompts) return app.pathDialog(.open);
    const s = &app.path_prompt;
    if (s.status.load(.acquire) != 0) return;
    s.* = .{ .purpose = .open_files };
    s.status.store(1, .release);
    app.window.app.prompt_for_paths(.{ .multiple = true }, s, openResult);
}
/// `workspace::Open` ("Open Folder..." on Linux).
pub fn openFolder(app: *App) !void {
    if (!app.settings.system_path_prompts) return app.pathDialog(.open);
    const s = &app.path_prompt;
    if (s.status.load(.acquire) != 0) return;
    s.* = .{ .purpose = .open_folder };
    s.status.store(1, .release);
    app.window.app.prompt_for_paths(.{ .files = false, .directories = true }, s, openResult);
}
/// `workspace::SaveAs` for the active document; optionally close it (or quit) after.
pub fn saveAs(app: *App, close_after: bool, quit_after: bool) !void {
    const doc = app.workspace.currentOrNull() orelse return;
    if (!app.settings.system_path_prompts) return inWindowSave(app, close_after, quit_after);
    const s = &app.path_prompt;
    if (s.status.load(.acquire) != 0) return;
    s.* = .{ .purpose = .save_as, .doc_instance = doc.instance_id, .close_after = close_after, .quit_after = quit_after };
    s.status.store(1, .release);
    const name = if (doc.path) |p| std.fs.path.basename(p) else "untitled";
    app.window.app.prompt_for_new_path(app.workspace.root, name, s, saveResult);
}

fn inWindowSave(app: *App, close_after: bool, quit_after: bool) !void {
    try app.pathDialog(.save);
    app.close_after_save = close_after;
    app.quit_after_save = quit_after;
}

pub fn finishInWindowSave(app: *App) !void {
    const close_after = app.close_after_save;
    const quit_after = app.quit_after_save;
    app.close_after_save = false;
    app.quit_after_save = false;
    if (close_after) {
        try app.closePaneItem(app.workspace.active);
        app.panePresentation().syntax_document = null;
    }
    if (quit_after) try continueQuit(app);
}

fn documentIndex(app: *App, instance: u64) ?usize {
    for (app.workspace.documents.items, 0..) |*d, i| if (d.instance_id == instance) return i;
    return null;
}

/// UI-thread half of the path pickers; call once per frame.
pub fn poll(app: *App) !void {
    const s = &app.path_prompt;
    if (s.status.load(.acquire) != 2) return;
    s.status.store(0, .release);
    if (s.unavailable) {
        app.redraw_requested = true;
        if (s.purpose != .save_as) return app.pathDialog(.open);
        app.workspace.active = documentIndex(app, s.doc_instance) orelse return;
        return inWindowSave(app, s.close_after, s.quit_after);
    }
    if (s.result_len == 0) {
        if (s.quit_after) @import("workspace_windows.zig").Session.cancelClose(app);
        return;
    }
    app.redraw_requested = true;
    var paths = std.mem.splitScalar(u8, s.result[0 .. s.result_len - 1], 0);
    switch (s.purpose) {
        .open_files => while (paths.next()) |path| {
            app.workspace.open(path) catch |err| app.notice("Open {s}: {s}", .{ std.fs.path.basename(path), @errorName(err) });
        },
        .open_folder => if (paths.next()) |path| try app.openProject(path),
        .save_as => if (paths.next()) |path| {
            const index = documentIndex(app, s.doc_instance) orelse return;
            app.workspace.active = index;
            const stat = std.Io.Dir.cwd().statFile(app.io, path, .{}) catch |err| blk: {
                if (err != error.FileNotFound) return err;
                break :blk null;
            };
            // The portal dialog already asked about replacing an existing file.
            const expectation: zid.Workspace.SaveExpectation = if (stat) |st| .{ .existing = zid.Document.DiskIdentity.fromStat(st) } else .absent;
            try app.workspace.saveWithExpectation(path, expectation);
            app.refreshProject() catch {};
            app.notice("Saved {s}", .{std.fs.path.basename(path)});
            if (s.close_after) try app.closePaneItem(app.workspace.active);
            if (s.quit_after) try continueQuit(app);
        },
    }
}

/// Pane close of document `index`: prompt when dirty (Zed `close_item_by_id`).
pub fn closeItem(app: *App, index: usize) !void {
    if (index >= app.workspace.documents.items.len) return;
    if (app.workspace.documents.items[index].dirty() and !app.pane_views.shared(app.workspace.documents.items[index].instance_id)) {
        try app.selectPaneTab(index);
        return prompt.closeItem(app, index);
    }
    try app.closePaneItem(index);
    app.panePresentation().syntax_document = null;
}

fn marked(app: *const App, instance: u64) bool {
    return std.mem.indexOfScalar(u64, app.close_ids[0..app.close_count], instance) != null;
}
pub fn scopeIncludesChanges(app: *const App, instance: u64, all: bool) bool {
    return all or (marked(app, instance) and !app.pane_views.shared(instance));
}
fn closeMarkedClean(app: *App) void {
    const pane = app.pane_views.active;
    var i = app.workspace.documents.items.len;
    while (i > 0) {
        i -= 1;
        const d = &app.workspace.documents.items[i];
        if (!marked(app, d.instance_id) or (d.dirty() and !app.pane_views.shared(d.instance_id))) continue;
        app.closePaneItem(i) catch {};
        if (app.pane_views.active != pane) break;
    }
    app.panePresentation().syntax_document = null;
}

pub const CloseMode = enum { all, clean, others, left, right };
/// Close matching views in pane order, protecting pinned tabs by default.
pub fn closeTabs(app: *App, mode: CloseMode, pivot: usize, close_pinned: bool) !void {
    if (app.paneTabCount() == 0) return;
    const pivot_slot = app.paneSlot(pivot) orelse return;
    const first = if (close_pinned) 0 else app.panePinnedCount();
    var dirty: usize = 0;
    var last_dirty: ?u64 = null;
    app.close_count = 0;
    for (first..app.paneTabCount()) |slot| {
        const index = app.paneTabIndex(slot) orelse continue;
        const doc = &app.workspace.documents.items[index];
        const include = switch (mode) {
            .all => true,
            .clean => !doc.dirty(),
            .others => slot != pivot_slot,
            .left => slot < pivot_slot,
            .right => slot > pivot_slot,
        };
        if (!include) continue;
        if (app.close_count == app.close_ids.len) break;
        app.close_ids[app.close_count] = doc.instance_id;
        app.close_count += 1;
        if (doc.dirty() and !app.pane_views.shared(doc.instance_id)) {
            dirty += 1;
            last_dirty = doc.instance_id;
        }
    }
    if (dirty > 1) return prompt.saveDirty(app, false);
    closeMarkedClean(app);
    if (last_dirty) |id| return closeItem(app, documentIndex(app, id) orelse return);
}

/// `zed::Quit`: one dirty item gets the per-item prompt, several the "save all" one.
pub fn quit(app: *App) !void {
    var dirty: usize = 0;
    var index: usize = 0;
    for (app.workspace.documents.items, 0..) |*d, i| if (d.dirty()) {
        dirty += 1;
        index = i;
    };
    if (dirty == 0) {
        app.running = false;
        return;
    }
    if (!app.quitting) {
        app.active_before_quit = if (app.workspace.currentOrNull()) |doc| doc.instance_id else null;
        app.pane_before_quit = app.pane_views.active;
    }
    app.quitting = true;
    if (dirty == 1) {
        try app.selectInOwningPane(index);
        return prompt.closeItem(app, index);
    }
    prompt.saveDirty(app, true);
}
fn continueQuit(app: *App) !void {
    for (app.workspace.documents.items) |*d| if (d.dirty()) return quit(app);
    app.running = false;
}

/// Saves every dirty document with a path; returns the number left (untitled).
fn saveAllWithPaths(app: *App, all: bool) !usize {
    const active = app.workspace.active;
    defer app.workspace.active = active;
    var untitled: usize = 0;
    for (app.workspace.documents.items, 0..) |*d, i| if (d.dirty() and scopeIncludesChanges(app, d.instance_id, all)) {
        if (d.path == null) {
            untitled += 1;
            continue;
        }
        app.workspace.active = i;
        try app.workspace.save(null);
    };
    return untitled;
}
fn firstUntitledDirty(app: *App, all: bool) ?usize {
    for (app.workspace.documents.items, 0..) |*d, i| if (d.dirty() and d.path == null and scopeIncludesChanges(app, d.instance_id, all)) return i;
    return null;
}

pub fn promptAnswered(app: *App, p: prompt.Prompt, index: usize) !void {
    switch (p.kind) {
        .replace_file => |replace| {
            app.workspace.active = documentIndex(app, replace.instance) orelse return;
            try app.workspace.saveWithExpectation(p.pathText(), replace.expectation);
            app.refreshProject() catch |err| app.notice("Saved; project refresh: {s}", .{@errorName(err)});
            try finishInWindowSave(app);
        },
        .close_item => |doc_index| {
            if (doc_index >= app.workspace.documents.items.len) return;
            app.workspace.active = doc_index;
            const doc = &app.workspace.documents.items[doc_index];
            if (index == 0) {
                // Save: untitled buffers ask for a path first (Zed `save_item` -> SaveAs).
                if (doc.path == null) return saveAs(app, !app.quitting, app.quitting);
                try app.workspace.save(null);
            } else doc.saved_revision = doc.revision; // Don't Save
            if (app.quitting) return continueQuit(app);
            try app.closePaneItem(app.workspace.active);
            app.panePresentation().syntax_document = null;
        },
        .close_dirty, .quit => {
            const all = p.kind == .quit;
            if (index == 0) {
                if (try saveAllWithPaths(app, all) > 0) {
                    // Untitled buffers each need a path; ask for the first one.
                    if (firstUntitledDirty(app, all)) |i| {
                        try app.selectInOwningPane(i);
                        return saveAs(app, p.kind == .close_dirty, p.kind == .quit);
                    }
                }
            } else for (app.workspace.documents.items) |*d| {
                if (scopeIncludesChanges(app, d.instance_id, all)) d.saved_revision = d.revision;
            }
            if (p.kind == .quit) {
                app.running = false;
                return;
            }
            closeMarkedClean(app);
        },
        .trash, .delete => try removeEntry(app, p.pathText(), p.kind == .trash),
    }
}

/// Removes a project entry: `trash` moves it to the freedesktop.org trash
/// (`$XDG_DATA_HOME/Trash`), otherwise it is deleted. Open documents under it close.
pub fn removeEntry(app: *App, absolute: []const u8, trash: bool) !void {
    const cwd = std.Io.Dir.cwd();
    if (trash) try moveToTrash(app, absolute) else {
        const stat = try cwd.statFile(app.io, absolute, .{ .follow_symlinks = false });
        if (stat.kind == .directory) try cwd.deleteTree(app.io, absolute) else try cwd.deleteFile(app.io, absolute);
    }
    var i = app.workspace.documents.items.len;
    while (i > 0) {
        i -= 1;
        const d = &app.workspace.documents.items[i];
        const path = d.path orelse continue;
        if (!std.mem.startsWith(u8, path, absolute)) continue;
        d.saved_revision = d.revision;
        app.workspace.active = i;
        try app.workspace.closeActive();
    }
    app.panePresentation().syntax_document = null;
    try app.refreshProject();
}

/// freedesktop.org Trash specification 1.0: move into `files/` and write a matching
/// `info/<name>.trashinfo` with the original path and deletion date.
fn moveToTrash(app: *App, absolute: []const u8) !void {
    const gpa = app.gpa;
    const env_home = app.env_home orelse return error.NoHome;
    const data_home = app.env_data_home orelse try std.fs.path.join(gpa, &.{ env_home, ".local", "share" });
    defer if (app.env_data_home == null) gpa.free(data_home);
    const files = try std.fs.path.join(gpa, &.{ data_home, "Trash", "files" });
    defer gpa.free(files);
    const info = try std.fs.path.join(gpa, &.{ data_home, "Trash", "info" });
    defer gpa.free(info);
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(app.io, files);
    try cwd.createDirPath(app.io, info);
    const base = std.fs.path.basename(absolute);
    var name_buf: [std.fs.max_name_bytes]u8 = undefined;
    var attempt: usize = 0;
    while (attempt < 1000) : (attempt += 1) {
        const name = if (attempt == 0) base else try std.fmt.bufPrint(&name_buf, "{s}.{d}", .{ base, attempt });
        const info_path = try std.fmt.allocPrint(gpa, "{s}/{s}.trashinfo", .{ info, name });
        defer gpa.free(info_path);
        const file = cwd.createFile(app.io, info_path, .{ .exclusive = true }) catch |err| switch (err) {
            error.PathAlreadyExists => continue,
            else => return err,
        };
        const now = std.Io.Clock.real.now(app.io);
        const secs: u64 = @intCast(@divFloor(now.nanoseconds, std.time.ns_per_s));
        const es: std.time.epoch.EpochSeconds = .{ .secs = secs };
        const day = es.getEpochDay().calculateYearDay();
        const md = day.calculateMonthDay();
        const ds = es.getDaySeconds();
        var body: [std.fs.max_path_bytes * 3 + 128]u8 = undefined;
        var w: std.Io.Writer = .fixed(&body);
        try w.writeAll("[Trash Info]\nPath=");
        for (absolute) |c| {
            if (std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "/-_.~", c) != null) try w.writeByte(c) else try w.print("%{X:0>2}", .{c});
        }
        try w.print("\nDeletionDate={d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}\n", .{ day.year, md.month.numeric(), md.day_index + 1, ds.getHoursIntoDay(), ds.getMinutesIntoHour(), ds.getSecondsIntoMinute() });
        file.writeStreamingAll(app.io, w.buffered()) catch |err| {
            file.close(app.io);
            return err;
        };
        file.close(app.io);
        const target = try std.fs.path.join(gpa, &.{ files, name });
        defer gpa.free(target);
        cwd.rename(absolute, cwd, target, app.io) catch |err| {
            cwd.deleteFile(app.io, info_path) catch {};
            return err;
        };
        return;
    }
    return error.TrashNameExhausted;
}
