//! Versioned local workspace session, including bounded unsaved-buffer recovery.
const std = @import("std");
const zid = @import("zid");

const file_name = "workspace-session.json";
const max_bytes = 8 * 1024 * 1024;
pub const max_recovery_per_tab = 256 * 1024;
pub const max_recovery_bytes = 512 * 1024;
pub const max_windows = 32;
pub const max_tabs = 128;

pub const Recovery = struct {
    text: []const u8,
    disk_identity: ?zid.Document.DiskIdentity = null,
};

pub const Tab = struct {
    unsaved: ?Recovery = null,
    path: ?[]const u8,
    anchor: usize = 0,
    cursor: usize = 0,
    scroll_line: usize = 0,
    scroll_fraction: f32 = 0,
    scroll_x: f32 = 0,
};

pub const Bounds = struct {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
    mode: enum { windowed, maximized, fullscreen },
};

const pane_tree = @import("pane_tree.zig");
const pane_views = @import("pane_views.zig");

pub const PaneLayout = struct {
    nodes: []const pane_tree.SavedNode = &.{},
    panes: []const pane_views.SavedPane = &.{},
    focused_pane: usize = 0,

    // Decode separately so a malformed layout cannot hide otherwise valid tabs
    // or unsaved recovery contents in this window.
    pub fn jsonParse(allocator: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) std.json.ParseError(@TypeOf(source.*))!PaneLayout {
        const value = try std.json.Value.jsonParse(allocator, source, options);
        return std.json.innerParseFromValue(PaneLayout, allocator, value, options) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => .{},
        };
    }

    pub fn restore(self: PaneLayout, workspace: *zid.Workspace, views: *pane_views.PaneViews, ids: []const ?u64) !pane_tree.PaneTree {
        const tree = try pane_tree.PaneTree.restore(self.nodes);
        if (tree.count != self.panes.len) return error.InvalidSnapshot;
        for (self.panes) |pane| {
            if (pane.id >= pane_tree.max_panes or !tree.used_ids[pane.id] or pane.tabs.len > max_tabs)
                return error.InvalidSnapshot;
        }
        try views.restore(workspace, self.panes, ids, self.focused_pane);
        return tree;
    }
};

pub const TabMap = [max_tabs]?u64;

pub const Window = struct {
    root: []const u8,
    tabs: []const Tab = &.{},
    active_tab: ?usize = null,
    panel_open: bool = true,
    bounds: ?Bounds = null,
    pane_layout: ?PaneLayout = null,
};

pub const State = struct {
    version: u32 = 1,
    windows: []const Window,
    active_window: ?usize = null,
};

pub fn acquire(allocator: std.mem.Allocator, io: std.Io, dir: []const u8) !std.Io.File {
    try std.Io.Dir.cwd().createDirPath(io, dir);
    const path = try std.fs.path.join(allocator, &.{ dir, "workspace-session.lock" });
    defer allocator.free(path);
    return std.Io.Dir.cwd().createFile(io, path, .{
        .truncate = false,
        .lock = .exclusive,
        .lock_nonblocking = true,
        .permissions = .fromMode(0o600),
    });
}

pub fn hasRecovery(window: Window) bool {
    for (window.tabs) |tab| {
        if (tab.unsaved != null) return true;
    }
    return false;
}

pub fn load(allocator: std.mem.Allocator, io: std.Io, dir: []const u8) !?std.json.Parsed(State) {
    const path = try std.fs.path.join(allocator, &.{ dir, file_name });
    defer allocator.free(path);
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max_bytes)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer allocator.free(bytes);
    const parsed = try std.json.parseFromSlice(State, allocator, bytes, .{ .allocate = .alloc_always, .ignore_unknown_fields = true });
    errdefer parsed.deinit();
    if (parsed.value.version != 1 or parsed.value.windows.len > max_windows) return error.InvalidWorkspaceSession;
    return parsed;
}

pub fn save(allocator: std.mem.Allocator, io: std.Io, dir: []const u8, state: State) !void {
    const bytes = try std.json.Stringify.valueAlloc(allocator, state, .{});
    defer allocator.free(bytes);
    if (bytes.len > max_bytes) return error.WorkspaceSessionTooLarge;
    try std.Io.Dir.cwd().createDirPath(io, dir);
    const path = try std.fs.path.join(allocator, &.{ dir, file_name });
    defer allocator.free(path);
    var file = try std.Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = true, .permissions = .fromMode(0o600) });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, bytes);
    try file.file.sync(io);
    try file.replace(io);
}

pub fn validPath(path: []const u8) bool {
    return path.len <= std.fs.max_path_bytes and std.unicode.utf8ValidateSlice(path) and std.fs.path.isAbsolute(path) and std.mem.indexOfScalar(u8, path, 0) == null;
}

pub fn restoreTabs(workspace: *zid.Workspace, window: Window, allow_recovery: bool) !bool {
    var ids: TabMap = undefined;
    return restoreTabsMapped(workspace, window, allow_recovery, &ids);
}

pub fn restoreTabsMapped(workspace: *zid.Workspace, window: Window, allow_recovery: bool, ids: *TabMap) !bool {
    ids.* = @splat(null);
    defer workspace.clearNavigation();
    var active: ?usize = null;
    var complete = !allow_recovery or window.tabs.len <= max_tabs or !hasRecovery(.{ .root = window.root, .tabs = window.tabs[max_tabs..] });
    for (window.tabs[0..@min(max_tabs, window.tabs.len)], 0..) |tab, index| {
        if (tab.path) |path| if (!validPath(path)) {
            if (allow_recovery and tab.unsaved != null) complete = false;
            continue;
        };
        if (allow_recovery and tab.unsaved != null) {
            restoreDirtyTab(workspace, tab, tab.unsaved.?) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {
                    complete = false;
                    std.log.warn("Skipping recovered buffer: {s}", .{@errorName(err)});
                    continue;
                },
            };
        } else if (tab.path) |path| {
            workspace.open(path) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {
                    std.log.warn("Skipping restored tab {s}: {s}", .{ path, @errorName(err) });
                    continue;
                },
            };
        } else if (tab.unsaved == null) {
            try workspace.newDocument();
        } else continue;

        const document = workspace.current();
        ids[index] = document.instance_id;
        if (document.large == null) {
            document.setSelection(boundary(document, tab.anchor), boundary(document, tab.cursor));
            document.scroll_line = @min(tab.scroll_line, document.lineCount() -| 1);
            document.scroll_fraction = zid.Document.ScrollPosition.clampedFraction(document.scroll_line, tab.scroll_fraction, document.lineCount());
            document.scroll_x = if (std.math.isFinite(tab.scroll_x)) @max(0, tab.scroll_x) else 0;
        }
        if (window.active_tab == index) active = workspace.active;
    }
    workspace.activate(active orelse 0);
    return complete;
}

fn restoreDirtyTab(workspace: *zid.Workspace, tab: Tab, recovery: Recovery) !void {
    if (recovery.text.len > max_recovery_per_tab) return error.RecoveryBufferTooLarge;
    const current = if (tab.path) |path| diskIdentity(workspace.io, path) else null;
    const conflict = if (tab.path != null)
        current == null or recovery.disk_identity == null or !current.?.eql(recovery.disk_identity.?)
    else
        false;

    var already_saved = false;
    // A save may have reached disk immediately before a crash. If the old
    // checkpoint contains exactly that content, reopen the saved file clean.
    if (conflict and current != null and current.?.size == recovery.text.len) {
        if (std.Io.Dir.cwd().readFileAlloc(workspace.io, tab.path.?, workspace.allocator, .limited(max_recovery_per_tab))) |bytes| {
            defer workspace.allocator.free(bytes);
            const after = diskIdentity(workspace.io, tab.path.?);
            already_saved = after != null and current.?.eql(after.?) and std.mem.eql(u8, bytes, recovery.text);
        } else |err| if (err == error.OutOfMemory) return err;
    }

    var document = try zid.Document.init(workspace.allocator, recovery.text, tab.path);
    errdefer document.deinit();
    // Keep the old identity so a normal Save can never overwrite an external
    // change just because the original document was restored.
    document.disk_identity = if (already_saved) current else recovery.disk_identity;
    if (!already_saved) {
        document.recovered_conflict = conflict;
        document.revision = 1;
        document.next_revision = 2;
    }
    try workspace.documents.append(workspace.allocator, document);
    workspace.activate(workspace.documents.items.len - 1);
}

fn diskIdentity(io: std.Io, path: []const u8) ?zid.Document.DiskIdentity {
    const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch return null;
    if (stat.kind != .file) return null;
    return .fromStat(stat);
}

fn boundary(document: *const zid.Document, offset: usize) usize {
    var pos = @min(offset, document.buffer.len());
    while (pos > 0 and pos < document.buffer.len() and document.buffer.byteAt(pos) & 0xc0 == 0x80) pos -= 1;
    return pos;
}

test "round trip preserves workspace order and active tabs" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir);
    try save(a, io, dir, .{ .windows = &.{
        .{ .root = "/projects/one", .tabs = &.{.{ .path = "/projects/one/a.zig" }}, .active_tab = 0 },
        .{ .root = "/projects/two", .tabs = &.{.{ .path = null }}, .panel_open = false },
    }, .active_window = 1 });
    const parsed = (try load(a, io, dir)).?;
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?usize, 1), parsed.value.active_window);
    try std.testing.expectEqualStrings("/projects/one/a.zig", parsed.value.windows[0].tabs[0].path.?);
    try std.testing.expect(parsed.value.windows[1].tabs[0].path == null);
    try std.testing.expect(!parsed.value.windows[1].panel_open);
}

test "restore skips missing tabs and clamps offsets to UTF-8 boundaries" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const path = try std.fs.path.join(a, &.{ root, "a.txt" });
    defer a.free(path);
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "é\n" });
    var workspace = try zid.Workspace.init(a, io, root);
    defer workspace.deinit();
    _ = try restoreTabs(&workspace, .{ .root = root, .tabs = &.{
        .{ .path = null },
        .{ .path = "relative.txt" },
        .{ .path = path, .anchor = 1, .cursor = 500, .scroll_line = 500 },
    }, .active_tab = 2 }, true);
    try std.testing.expectEqual(@as(usize, 2), workspace.documents.items.len);
    try std.testing.expectEqual(@as(usize, 1), workspace.active);
    try std.testing.expectEqual(@as(usize, 0), workspace.current().anchor);
    try std.testing.expectEqual(@as(usize, 3), workspace.current().cursor);
    try std.testing.expectEqual(@as(usize, 1), workspace.current().scroll_line);
}

test "recovery keeps the original disk identity and protects external changes" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const path = try std.fs.path.join(a, &.{ root, "a.txt" });
    defer a.free(path);
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "original" });
    const prior = diskIdentity(io, path).?;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "changed on disk" });
    const window: Window = .{
        .root = root,
        .tabs = &.{
            .{ .path = path, .unsaved = .{ .text = "local edit", .disk_identity = prior } },
            .{ .path = null, .unsaved = .{ .text = "untitled text" } },
        },
        .active_tab = 0,
    };
    var restored = try zid.Workspace.init(a, io, root);
    defer restored.deinit();
    _ = try restoreTabs(&restored, window, true);
    try std.testing.expect(restored.current().dirty());
    try std.testing.expect(restored.current().recovered_conflict);
    try std.testing.expect(restored.documents.items[1].dirty());
    try std.testing.expectError(error.ExternalFileChanged, restored.save(null));
    const bytes = try tmp.dir.readFileAlloc(io, "a.txt", a, .limited(128));
    defer a.free(bytes);
    try std.testing.expectEqualStrings("changed on disk", bytes);

    var disabled = try zid.Workspace.init(a, io, root);
    defer disabled.deinit();
    _ = try restoreTabs(&disabled, window, false);
    try std.testing.expectEqual(@as(usize, 1), disabled.documents.items.len);
    try std.testing.expect(!disabled.current().dirty());
}

test "a checkpoint from before a successful save reopens matching disk contents clean" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const path = try std.fs.path.join(a, &.{ root, "saved.txt" });
    defer a.free(path);
    try tmp.dir.writeFile(io, .{ .sub_path = "saved.txt", .data = "old" });
    const prior = diskIdentity(io, path).?;
    try tmp.dir.writeFile(io, .{ .sub_path = "saved.txt", .data = "saved contents" });
    var restored = try zid.Workspace.init(a, io, root);
    defer restored.deinit();
    _ = try restoreTabs(&restored, .{ .root = root, .tabs = &.{
        .{ .path = path, .unsaved = .{ .text = "saved contents", .disk_identity = prior } },
    } }, true);
    try std.testing.expect(!restored.current().dirty());
    try std.testing.expect(!restored.current().recovered_conflict);
}

test "a second process handle cannot take ownership of the same recovery record" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const first = try acquire(a, io, root);
    defer first.close(io);
    try std.testing.expectError(error.WouldBlock, acquire(a, io, root));
}

test "session round trip keeps one recovered buffer with separate pane views" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try save(a, io, root, .{ .windows = &.{.{
        .root = root,
        .tabs = &.{.{ .path = null, .unsaved = .{ .text = "unsaved\nsecond" } }},
        .pane_layout = .{
            .focused_pane = 1,
            .nodes = &.{
                .{ .split = .{ .axis = .vertical, .ratio = 0.4 } },
                .{ .pane = 0 },
                .{ .pane = 1 },
            },
            .panes = &.{
                .{ .id = 0, .tabs = &.{.{ .tab = 0, .cursor = 1 }}, .active_tab = 0 },
                .{ .id = 1, .tabs = &.{.{ .tab = 0, .cursor = 9, .scroll_fraction = 0.5 }}, .active_tab = 0 },
            },
        },
    }} });
    const parsed = (try load(a, io, root)).?;
    defer parsed.deinit();
    const window = parsed.value.windows[0];
    var workspace = try zid.Workspace.init(a, io, root);
    defer workspace.deinit();
    var views: pane_views.PaneViews = .{};
    defer views.deinit(&workspace);
    var ids: TabMap = undefined;
    try std.testing.expect(try restoreTabsMapped(&workspace, window, true, &ids));
    const tree = try window.pane_layout.?.restore(&workspace, &views, &ids);
    try std.testing.expectEqual(@as(usize, 2), tree.count);
    try std.testing.expectEqual(@as(usize, 1), workspace.documents.items.len);
    try std.testing.expect(workspace.current().dirty());
    try std.testing.expectEqual(@as(usize, 1), views.active);
    try std.testing.expectEqual(@as(usize, 9), workspace.current().cursor);
    try std.testing.expectEqual(@as(f32, 0.5), workspace.current().scroll_fraction);
    try views.focus(&workspace, 0);
    try std.testing.expectEqual(@as(usize, 1), workspace.current().cursor);
}

test "malformed pane metadata leaves recoverable tabs readable" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try tmp.dir.writeFile(io, .{ .sub_path = file_name, .data =
        \\{"windows":[{"root":"/tmp","tabs":[{"path":null,"unsaved":{"text":"draft"}}],"pane_layout":{"nodes":42}}]}
    });
    const parsed = (try load(a, io, root)).?;
    defer parsed.deinit();
    var workspace = try zid.Workspace.init(a, io, root);
    defer workspace.deinit();
    var ids: TabMap = undefined;
    const window = parsed.value.windows[0];
    try std.testing.expect(try restoreTabsMapped(&workspace, window, true, &ids));
    var views: pane_views.PaneViews = .{};
    defer views.deinit(&workspace);
    try std.testing.expectError(error.InvalidSnapshot, window.pane_layout.?.restore(&workspace, &views, &ids));
    try std.testing.expect(workspace.current().dirty());
}
