//! Owns the workspace windows of a single Zui application.
const std = @import("std");
const zui = @import("zui");
const zid = @import("zid");
const App = @import("app.zig").App;
const window_host = @import("window_host.zig");
const actions = @import("workspace_actions.zig");
const state = @import("session_state.zig");

pub const Session = struct {
    allocator: std.mem.Allocator,
    env: *const std.process.Environ.Map,
    workspaces: std.ArrayList(WorkspaceWindow) = .empty,
    opening: ?*App = null,
    quit_window: ?zui.WindowId = null,
    settings_target: ?zui.WindowId = null,
    last_active: ?zui.WindowId = null,
    archive: ?Archive = null,
    persistence_enabled: bool = false,
    last_checkpoint: u64 = 0,
    checkpoint_fingerprint: ?u64 = null,

    const Captured = struct { id: zui.WindowId, window: state.Window };
    const Archive = struct {
        arena: std.heap.ArenaAllocator,
        entries: std.ArrayList(Captured) = .empty,
        io: std.Io,
        dir: []const u8,
        active: ?zui.WindowId,
        capture_unsaved: bool,
        recovery_bytes: usize = 0,
        all_dirty_captured: bool = true,

        fn init(app: *App, active: ?zui.WindowId, capture_unsaved: bool) !Archive {
            var arena = std.heap.ArenaAllocator.init(app.gpa);
            errdefer arena.deinit();
            const dir = try arena.allocator().dupe(u8, app.data_dir);
            return .{ .arena = arena, .io = app.io, .dir = dir, .active = active, .capture_unsaved = capture_unsaved };
        }

        fn add(self: *Archive, id: zui.WindowId, app: *App) !void {
            if (self.entries.items.len >= state.max_windows or !state.validPath(app.workspace.root)) {
                if (Session.hasDirty(app)) self.all_dirty_captured = false;
                return;
            }
            const a = self.arena.allocator();
            try app.pane_views.sync(app.workspace);
            var tabs: std.ArrayList(state.Tab) = .empty;
            var document_ids: [state.max_tabs]u64 = undefined;
            var active_tab: ?usize = null;
            for (app.workspace.documents.items, 0..) |*document, index| {
                if (tabs.items.len == state.max_tabs or (document.path != null and !state.validPath(document.path.?))) {
                    if (document.dirty()) self.all_dirty_captured = false;
                    continue;
                }
                const unsaved = if (document.dirty()) try self.capture(app, document) else null;
                if (document.dirty() and unsaved == null and document.path == null) continue;
                const path = if (document.path) |path| try a.dupe(u8, path) else null;
                const was_active = if (app.active_before_quit) |document_id| document.instance_id == document_id else app.workspace.active == index;
                if (was_active) active_tab = tabs.items.len;
                document_ids[tabs.items.len] = document.instance_id;
                try tabs.append(a, .{
                    .unsaved = unsaved,
                    .path = path,
                    .anchor = document.anchor,
                    .cursor = document.cursor,
                    .scroll_line = document.scroll_line,
                    .scroll_fraction = document.scroll_fraction,
                    .scroll_x = document.scroll_x,
                });
            }
            const saved_panes = try app.pane_views.snapshot(a, app.workspace, document_ids[0..tabs.items.len]);
            const focused_pane = app.pane_before_quit orelse app.pane_views.active;
            if (app.pane_before_quit != null and active_tab != null) {
                for (saved_panes) |*pane| {
                    if (pane.id != focused_pane) continue;
                    for (pane.tabs, 0..) |tab, slot| {
                        if (tab.tab == active_tab.?) pane.active_tab = slot;
                    }
                }
            }
            const geometry = app.window.window_bounds();
            const bounds = geometry.get_bounds();
            try self.entries.append(a, .{
                .id = id,
                .window = .{
                    .root = try a.dupe(u8, app.workspace.root),
                    .tabs = tabs.items,
                    .active_tab = active_tab,
                    .panel_open = app.panel_open,
                    .pane_layout = .{
                        .nodes = try app.pane_tree.snapshot(a),
                        .panes = saved_panes,
                        .focused_pane = focused_pane,
                    },
                    .bounds = .{
                        .x = bounds.origin.x,
                        .y = bounds.origin.y,
                        .width = bounds.size.width,
                        .height = bounds.size.height,
                        .mode = switch (geometry) {
                            .windowed => .windowed,
                            .maximized => .maximized,
                            .fullscreen => .fullscreen,
                        },
                    },
                },
            });
        }

        fn capture(self: *Archive, app: *App, document: *const zid.Document) !?state.Recovery {
            const len = document.buffer.len();
            if (!self.capture_unsaved or !app.settings.restore_unsaved_buffers or document.large != null or
                document.preview_only or document.image or len > state.max_recovery_per_tab or
                len > state.max_recovery_bytes - self.recovery_bytes)
            {
                self.all_dirty_captured = false;
                return null;
            }
            const text = try self.arena.allocator().alloc(u8, len);
            document.buffer.copy(0, text);
            self.recovery_bytes += len;
            return .{ .text = text, .disk_identity = document.disk_identity };
        }

        fn write(self: *Archive) !void {
            if (self.entries.items.len == 0) return;
            std.mem.sort(Captured, self.entries.items, {}, struct {
                fn lessThan(_: void, lhs: Captured, rhs: Captured) bool {
                    return lhs.id < rhs.id;
                }
            }.lessThan);
            var windows: [state.max_windows]state.Window = undefined;
            var active_index: ?usize = null;
            for (self.entries.items, 0..) |entry, index| {
                windows[index] = entry.window;
                if (entry.id == self.active) active_index = index;
            }
            try state.save(self.arena.allocator(), self.io, self.dir, .{
                .windows = windows[0..self.entries.items.len],
                .active_window = active_index,
            });
        }
    };

    const Global = struct { session: *Session };
    const WorkspaceWindow = struct {
        id: zui.WindowId,
        app: *App,
        owned: bool,
        closing: bool = false,
    };

    pub fn install(self: *Session, cx: *zui.App) void {
        cx.set_global(Global{ .session = self });
    }

    pub fn from(cx: *zui.App) *Session {
        return cx.global(Global).session;
    }

    pub fn deinit(self: *Session) void {
        self.dropArchive();
        for (self.workspaces.items) |entry| self.release(entry);
        self.workspaces.deinit(self.allocator);
    }

    fn release(self: *Session, entry: WorkspaceWindow) void {
        entry.app.renderer.app = null;
        if (!entry.owned) return;
        const workspace = entry.app.workspace;
        entry.app.deinit();
        workspace.deinit();
        self.allocator.destroy(workspace);
        self.allocator.destroy(entry.app);
    }

    pub fn owner(win: *zui.Window) ?*App {
        for (from(win.app).workspaces.items) |entry| {
            if (entry.closing) continue;
            if (entry.id == win.handle_id or entry.app.settings_window == win) return entry.app;
        }
        return null;
    }

    pub fn settingsOwner(source: *App) ?*App {
        const self = from(source.window.app);
        self.settings_target = source.window.handle_id;
        for (self.workspaces.items) |entry| {
            if (!entry.closing and entry.app.settings_window != null) return entry.app;
        }
        return null;
    }

    pub fn openSettingsFile(owner_app: *App, name: []const u8) !void {
        const self = from(owner_app.window.app);
        const target = if (self.settings_target) |id|
            if (self.find(id)) |index| self.workspaces.items[index].app else owner_app
        else
            owner_app;
        if (target.prompt != null or target.dialog == .save or target.path_prompt.status.load(.acquire) != 0)
            return error.PathPromptInProgress;
        try target.openConfigFile(name);
        if (target != owner_app) owner_app.closeSettings();
        target.window.activate_window();
        target.window.refresh();
    }

    pub fn windowActivated(win: *zui.Window) void {
        const self = from(win.app);
        if (self.archive == null and self.find(win.handle_id) != null) self.last_active = win.handle_id;
    }

    pub fn open(self: *Session, cx: *zui.App, app: *App, width: f32, height: f32, owned: bool, restored: ?state.Window) !void {
        try self.workspaces.ensureUnusedCapacity(self.allocator, 1);
        const bounds = if (restored) |record| restoredBounds(cx, record.bounds) else null;
        if (restored) |record| app.panel_open = record.panel_open;
        const win = try window_host.open(app, cx, width, height, false, bounds);
        self.workspaces.appendAssumeCapacity(.{ .id = win.handle_id, .app = app, .owned = owned });
        app.renderer.app = cx;
        self.last_active = win.handle_id;
    }

    fn restoredBounds(cx: *zui.App, saved: ?state.Bounds) ?zui.WindowBounds {
        const b = saved orelse return null;
        if (!std.math.isFinite(b.x) or !std.math.isFinite(b.y) or
            !std.math.isFinite(b.width) or !std.math.isFinite(b.height) or
            b.width < 480 or b.height < 300 or b.width > 8192 or b.height > 8192) return null;
        const bounds: zui.Bounds(f32) = .{ .origin = zui.point(b.x, b.y), .size = zui.size(b.width, b.height) };
        for (cx.displays()) |display| {
            const area = display.visible_bounds();
            if (!area.contains(bounds.center())) continue;
            const size = bounds.size.min(area.size);
            const clamped: zui.Bounds(f32) = .{
                .origin = zui.point(
                    std.math.clamp(b.x, area.origin.x, area.origin.x + area.size.width - size.width),
                    std.math.clamp(b.y, area.origin.y, area.origin.y + area.size.height - size.height),
                ),
                .size = size,
            };
            return switch (b.mode) {
                .windowed => .{ .windowed = clamped },
                .maximized => .{ .maximized = clamped },
                .fullscreen => .{ .fullscreen = clamped },
            };
        }
        return null;
    }

    pub fn openRestored(self: *Session, cx: *zui.App, io: std.Io, record: state.Window, allow_recovery: bool) !*App {
        const workspace = try self.allocator.create(zid.Workspace);
        errdefer self.allocator.destroy(workspace);
        workspace.* = try zid.Workspace.init(self.allocator, io, record.root);
        errdefer workspace.deinit();
        try workspace.scan();
        var ids: state.TabMap = undefined;
        if (!try state.restoreTabsMapped(workspace, record, allow_recovery, &ids)) self.persistence_enabled = false;
        return self.openOwned(cx, workspace, true, record, &ids);
    }

    fn openOwned(self: *Session, cx: *zui.App, workspace: *zid.Workspace, panel_open: bool, restored: ?state.Window, restored_ids: ?*const state.TabMap) !*App {
        const app = try self.allocator.create(App);
        errdefer self.allocator.destroy(app);
        app.* = try App.initWithOptions(self.allocator, workspace.io, workspace, self.env, false);
        errdefer app.deinit();
        app.panel_open = panel_open and app.panel_open;
        if (restored) |record| app.restorePaneLayout(record, restored_ids.?);
        try self.open(cx, app, 1536, 1095, true, restored);
        app.tick();
        return app;
    }

    pub fn newWindow(source: *App, path: ?[]const u8) !void {
        if (source.headless) return;
        const cx = source.window.app;
        const self = from(cx);
        const workspace = try self.allocator.create(zid.Workspace);
        errdefer self.allocator.destroy(workspace);
        const kind = if (path) |file| (try std.Io.Dir.cwd().statFile(source.io, file, .{})).kind else null;
        const root = if (path) |file| switch (kind.?) {
            .directory => file,
            .file => std.fs.path.dirname(file) orelse source.workspace.root,
            else => return error.NotRegularFile,
        } else source.workspace.root;
        workspace.* = try zid.Workspace.init(self.allocator, source.io, root);
        errdefer workspace.deinit();
        if (path) |file| {
            try workspace.scan();
            if (kind.? == .file) try workspace.open(file);
        }
        const app = try self.openOwned(cx, workspace, path != null, null, null);
        app.window.activate_window();
    }

    fn find(self: *Session, id: zui.WindowId) ?usize {
        for (self.workspaces.items, 0..) |entry, i| {
            if (entry.id == id and !entry.closing) return i;
        }
        return null;
    }

    pub fn activateOther(app: *App, forward: bool) void {
        const self = from(app.window.app);
        const index = self.find(app.window.handle_id) orelse return;
        const len = self.workspaces.items.len;
        for (1..len) |offset| {
            const next = if (forward) (index + offset) % len else (index + len - offset) % len;
            const entry = self.workspaces.items[next];
            if (entry.closing) continue;
            entry.app.window.activate_window();
            return;
        }
    }

    const WindowTask = struct { cx: *zui.App, id: zui.WindowId };

    pub fn scheduleTick(app: *App, milliseconds: u64) void {
        const cx = app.window.app;
        cx.background_executor().after(cx.foreground_executor(), milliseconds * std.time.ns_per_ms, tick, WindowTask{ .cx = cx, .id = app.window.handle_id });
    }

    fn tick(task: WindowTask) void {
        const self = from(task.cx);
        const i = self.find(task.id) orelse return;
        const app = self.workspaces.items[i].app;
        app.tick();
        if (app.running) self.maybeCheckpoint(app);
    }

    fn hashValue(hasher: *std.hash.Wyhash, value: anytype) void {
        hasher.update(std.mem.asBytes(&value));
    }

    fn fingerprint(self: *Session) u64 {
        var hash = std.hash.Wyhash.init(0);
        hashValue(&hash, self.last_active orelse std.math.maxInt(zui.WindowId));
        for (self.workspaces.items) |entry| {
            if (entry.closing) continue;
            const app = entry.app;
            hashValue(&hash, entry.id);
            hash.update(app.workspace.root);
            hashValue(&hash, app.workspace.documents.items.len);
            hashValue(&hash, app.workspace.active);
            hashValue(&hash, app.panel_open);
            hashValue(&hash, app.settings.restore_unsaved_buffers);
            app.pane_tree.hashLayout(&hash);
            hashValue(&hash, app.pane_views.active);
            for (app.pane_views.panes.items) |pane| {
                hashValue(&hash, pane.id);
                hashValue(&hash, pane.active_document_id orelse 0);
                hashValue(&hash, pane.views.items.len);
                for (pane.views.items) |view| {
                    const pos = view.position;
                    hashValue(&hash, view.document_id);
                    hashValue(&hash, view.pinned);
                    hashValue(&hash, pos.cursor);
                    hashValue(&hash, pos.anchor);
                    hashValue(&hash, pos.scroll_line);
                    hashValue(&hash, pos.scroll_fraction);
                    hashValue(&hash, pos.scroll_x);
                    hashValue(&hash, pos.large_offset orelse 0);
                    hashValue(&hash, pos.large_anchor orelse 0);
                }
            }
            const window_bounds = app.window.window_bounds();
            hashValue(&hash, std.meta.activeTag(window_bounds));
            const b = window_bounds.get_bounds();
            hashValue(&hash, b.origin.x);
            hashValue(&hash, b.origin.y);
            hashValue(&hash, b.size.width);
            hashValue(&hash, b.size.height);
            for (app.workspace.documents.items) |*doc| {
                hashValue(&hash, doc.instance_id);
                hashValue(&hash, doc.revision);
                hashValue(&hash, doc.saved_revision);
                hashValue(&hash, doc.anchor);
                hashValue(&hash, doc.cursor);
                hashValue(&hash, doc.scroll_line);
                hashValue(&hash, doc.scroll_fraction);
                hashValue(&hash, doc.scroll_x);
                if (doc.path) |path| hash.update(path);
            }
        }
        return hash.final();
    }

    fn maybeCheckpoint(self: *Session, app: *App) void {
        if (app.headless or !self.persistence_enabled or self.archive != null) return;
        const now = @import("../platform/ui.zig").now(app.io);
        if (now -| self.last_checkpoint < 1000) return;
        self.last_checkpoint = now;
        const fingerprint_now = self.fingerprint();
        if (self.checkpoint_fingerprint == fingerprint_now) return;
        self.checkpoint(app) catch |err| {
            std.log.warn("Checkpointing workspace session: {s}", .{@errorName(err)});
            return;
        };
        self.checkpoint_fingerprint = fingerprint_now;
    }

    fn checkpoint(self: *Session, app: *App) !void {
        var snapshot = try Archive.init(app, self.last_active, true);
        defer snapshot.arena.deinit();
        try self.captureOpenWindows(&snapshot);
        try snapshot.write();
    }

    fn captureOpenWindows(self: *Session, snapshot: *Archive) !void {
        for (self.workspaces.items) |entry| {
            if (!entry.closing) try snapshot.add(entry.id, entry.app);
        }
    }

    fn tryHotExit(self: *Session, app: *App) bool {
        // Keep explicit save prompts when startup would only reopen a subset
        // of the workspaces or when any dirty buffer cannot be checkpointed.
        if (app.headless or !self.persistence_enabled or app.settings.restore_on_startup != .last_session or
            !app.settings.restore_unsaved_buffers or self.archive != null or self.firstDirty() == null) return false;
        self.hotExit(app) catch |err| {
            app.notice("Could not preserve unsaved buffers: {s}", .{@errorName(err)});
            return false;
        };
        return true;
    }

    fn hotExit(self: *Session, app: *App) !void {
        var snapshot = try Archive.init(app, self.last_active, true);
        defer snapshot.arena.deinit();
        try self.captureOpenWindows(&snapshot);
        if (!snapshot.all_dirty_captured) return error.IncompleteRecoverySnapshot;
        try snapshot.write();
        app.window.app.quit();
    }

    pub fn finishClose(app: *App) void {
        const cx = app.window.app;
        const self = from(cx);
        const id = app.window.handle_id;
        const i = self.find(id) orelse return;
        self.workspaces.items[i].closing = true;
        if (self.archive) |*archive| {
            archive.add(id, app) catch |err| std.log.warn("Saving workspace session: {s}", .{@errorName(err)});
        } else {
            const last = for (self.workspaces.items) |entry| {
                if (!entry.closing) break false;
            } else true;
            if (last and self.persistence_enabled and !app.headless) saveLast(app, id);
        }
        // The request can originate inside a native input callback on this window.
        var task = cx.foreground_executor().spawn(closeLater, .{WindowTask{ .cx = cx, .id = id }});
        task.detach();
    }

    fn closeLater(task: WindowTask) void {
        const cx = task.cx;
        const self = from(cx);
        for (self.workspaces.items, 0..) |entry, i| {
            if (entry.id != task.id or !entry.closing) continue;
            const app = entry.app;
            if (app.settings_window) |settings| {
                app.settings_window = null;
                cx.close_window(settings);
            }
            if (cx.window_by_id(task.id)) |win| cx.close_window(win);
            app.renderer.app = null;
            // A native chooser completion still borrows PathPrompt while pending.
            // Retain its workspace until Zui tears down the portal on app shutdown.
            if (app.path_prompt.status.load(.acquire) != 1) {
                _ = self.workspaces.orderedRemove(i);
                self.release(entry);
            }
            break;
        }
        if (self.quit_window == task.id) {
            self.quit_window = null;
            self.advanceQuit(cx, null) catch |err| {
                self.dropArchive();
                std.log.warn("Quit: {s}", .{@errorName(err)});
            };
            return;
        }
        for (self.workspaces.items) |entry| {
            if (entry.closing) continue;
            if (self.persistence_enabled and self.archive == null) {
                self.checkpoint(entry.app) catch |err| {
                    std.log.warn("Checkpointing closed workspace: {s}", .{@errorName(err)});
                    return;
                };
                self.checkpoint_fingerprint = self.fingerprint();
            }
            return;
        }
        cx.quit();
    }

    pub fn closeWindow(app: *App) !void {
        if (app.quitting) return;
        if (app.path_prompt.status.load(.acquire) != 0 or app.dialog == .save) return error.PathPromptInProgress;
        const session = from(app.window.app);
        const last = for (session.workspaces.items) |entry| {
            if (!entry.closing and entry.app != app) break false;
        } else true;
        if (last and session.tryHotExit(app)) return;
        try actions.quit(app);
    }

    pub fn requestQuit(app: *App) !void {
        const cx = app.window.app;
        const self = from(cx);
        if (self.quit_window) |id| {
            if (cx.window_by_id(id)) |window| window.activate_window();
            return;
        }
        if (app.headless) return cx.quit();
        if (self.tryHotExit(app)) return;
        if (self.persistence_enabled) self.archive = try Archive.init(app, self.last_active orelse app.window.handle_id, false);
        errdefer self.dropArchive();
        try self.advanceQuit(cx, app);
    }

    pub fn cancelClose(app: *App) void {
        const self = from(app.window.app);
        if (self.quit_window == app.window.handle_id) {
            self.quit_window = null;
            self.dropArchive();
        }
        app.quitting = false;
        app.active_before_quit = null;
        app.pane_before_quit = null;
    }

    fn advanceQuit(self: *Session, cx: *zui.App, preferred: ?*App) !void {
        const dirty_app = if (preferred) |app| (if (hasDirty(app)) app else self.firstDirty()) else self.firstDirty();
        if (dirty_app) |app| {
            app.window.activate_window();
            try closeWindow(app);
            self.quit_window = app.window.handle_id;
            app.window.refresh();
        } else {
            self.saveArchive() catch |err| std.log.warn("Saving workspace session: {s}", .{@errorName(err)});
            self.dropArchive();
            cx.quit();
        }
    }

    fn dropArchive(self: *Session) void {
        if (self.archive) |*archive| archive.arena.deinit();
        self.archive = null;
    }

    fn saveArchive(self: *Session) !void {
        const archive = if (self.archive) |*snapshot| snapshot else return;
        try self.captureOpenWindows(archive);
        try archive.write();
    }

    fn saveLast(app: *App, id: zui.WindowId) void {
        var archive = Archive.init(app, id, false) catch |err| {
            std.log.warn("Saving workspace session: {s}", .{@errorName(err)});
            return;
        };
        defer archive.arena.deinit();
        archive.add(id, app) catch |err| {
            std.log.warn("Saving workspace session: {s}", .{@errorName(err)});
            return;
        };
        archive.write() catch |err| std.log.warn("Saving workspace session: {s}", .{@errorName(err)});
    }

    fn firstDirty(self: *Session) ?*App {
        for (self.workspaces.items) |entry| {
            if (!entry.closing and hasDirty(entry.app)) return entry.app;
        }
        return null;
    }

    fn hasDirty(app: *const App) bool {
        for (app.workspace.documents.items) |*doc| {
            if (doc.dirty()) return true;
        }
        return false;
    }
};
