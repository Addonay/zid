const std = @import("std");
const log = std.log.scoped(.files);
const Document = @import("document.zig").Document;

pub const Workspace = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    root: []u8,
    documents: std.ArrayList(Document) = .empty,
    files: std.ArrayList([]u8) = .empty,
    directories: std.ArrayList([]u8) = .empty,
    active: usize = 0,
    activate_on_close: ActivateOnClose = .history,
    /// IDs in activation order, newest last; indices are unstable on close.
    activation_history: std.ArrayList(u64) = .empty,
    restore_on_file_reopen: bool = true,
    backward: std.ArrayList(HistoryEntry) = .empty,
    forward: std.ArrayList(HistoryEntry) = .empty,
    closed: std.ArrayList(HistoryEntry) = .empty,
    replaying: bool = false,
    pub const ActivateOnClose = enum { history, neighbour, left_neighbour };
    /// An empty focused pane can coexist with documents owned by other panes.
    pub const no_document = std.math.maxInt(usize);
    pub const NavigationState = struct {
        activation_history: std.ArrayList(u64) = .empty,
        backward: std.ArrayList(HistoryEntry) = .empty,
        forward: std.ArrayList(HistoryEntry) = .empty,
        closed: std.ArrayList(HistoryEntry) = .empty,
        replaying: bool = false,

        pub fn deinit(state: *NavigationState, workspace: *Workspace) void {
            workspace.clearStack(&state.backward);
            workspace.clearStack(&state.forward);
            workspace.clearStack(&state.closed);
            state.backward.deinit(workspace.allocator);
            state.forward.deinit(workspace.allocator);
            state.closed.deinit(workspace.allocator);
            state.activation_history.deinit(workspace.allocator);
            state.* = .{};
        }
    };
    /// Move ownership of the active navigation stacks into/out of a pane.
    pub fn swapNavigation(self: *Workspace, state: *NavigationState) void {
        std.mem.swap(@TypeOf(self.activation_history), &self.activation_history, &state.activation_history);
        std.mem.swap(@TypeOf(self.backward), &self.backward, &state.backward);
        std.mem.swap(@TypeOf(self.forward), &self.forward, &state.forward);
        std.mem.swap(@TypeOf(self.closed), &self.closed, &state.closed);
        std.mem.swap(bool, &self.replaying, &state.replaying);
    }
    /// Keep inactive panes' navigation paths current after Save As or rename.
    pub fn refreshNavigationPaths(self: *Workspace, state: *NavigationState) void {
        for ([_]*std.ArrayList(HistoryEntry){ &state.backward, &state.forward }) |stack| {
            for (stack.items) |*entry| {
                for (self.documents.items) |*doc| {
                    if (doc.instance_id != entry.position.instance_id) continue;
                    const path = doc.path orelse break;
                    if (entry.path) |existing| if (std.mem.eql(u8, existing, path)) break;
                    const replacement = self.allocator.dupe(u8, path) catch break;
                    if (entry.path) |existing| self.allocator.free(existing);
                    entry.path = replacement;
                    break;
                }
            }
        }
    }
    /// Closing a view records its position without closing the shared document.
    pub fn recordViewClosed(self: *Workspace, document: *const Document, position: NavigationPosition) void {
        if (document.path) |path| self.push(&self.closed, position, path) catch {};
        if (!self.replaying and self.currentOrNull() == document) self.recordJump(position);
        self.removeActivation(document.instance_id);
    }
    const history_limit = 1024;

    /// A value snapshot, safe to keep across tab-array reallocations and open().
    pub const NavigationPosition = struct {
        instance_id: u64,
        cursor: usize,
        anchor: usize,
        scroll_line: usize,
        scroll_fraction: f32,
        scroll_x: f32,
        large_offset: ?u64,
        large_anchor: ?u64,
        logical_row: ?usize,
    };
    const HistoryEntry = struct {
        position: NavigationPosition,
        path: ?[]u8,
    };
    /// Opening remains synchronous and memory-backed in this slice. Bound memory
    /// until the file-backed large-file reader is integrated.
    pub const max_file_bytes = 32 * 1024 * 1024;
    pub fn init(allocator: std.mem.Allocator, io: std.Io, root: []const u8) !Workspace {
        return .{ .allocator = allocator, .io = io, .root = try allocator.dupe(u8, root) };
    }
    pub fn deinit(self: *Workspace) void {
        self.clearNavigation();
        self.backward.deinit(self.allocator);
        self.forward.deinit(self.allocator);
        self.closed.deinit(self.allocator);
        self.activation_history.deinit(self.allocator);
        for (self.documents.items) |*document| document.deinit();
        self.documents.deinit(self.allocator);
        for (self.files.items) |file| self.allocator.free(file);
        self.files.deinit(self.allocator);
        for (self.directories.items) |path| self.allocator.free(path);
        self.directories.deinit(self.allocator);
        self.allocator.free(self.root);
    }
    /// Switches the project root and rescans it. Open documents stay open (absolute paths).
    pub fn setRoot(self: *Workspace, root: []const u8) !void {
        const owned = try self.allocator.dupe(u8, root);
        const previous = self.root;
        self.root = owned;
        self.scan() catch |err| {
            self.root = previous;
            self.allocator.free(owned);
            return err;
        };
        self.allocator.free(previous);
    }
    pub fn currentOrNull(self: *Workspace) ?*Document {
        if (self.active >= self.documents.items.len) return null;
        return &self.documents.items[self.active];
    }
    pub fn current(self: *Workspace) *Document {
        return &self.documents.items[self.active];
    }
    pub fn navigationPosition(self: *const Workspace) ?NavigationPosition {
        if (self.active >= self.documents.items.len) return null;
        return positionOf(&self.documents.items[self.active]);
    }
    pub fn positionOf(doc: *const Document) NavigationPosition {
        return .{
            .instance_id = doc.instance_id,
            .cursor = doc.cursor,
            .anchor = doc.anchor,
            .scroll_line = doc.scroll_line,
            .scroll_fraction = doc.scroll_fraction,
            .scroll_x = doc.scroll_x,
            .large_offset = if (doc.large) |large| large.offset else null,
            .large_anchor = if (doc.large) |large| large.anchor else null,
            .logical_row = if (doc.large == null and !doc.image) doc.lineOf(doc.cursor) else null,
        };
    }
    fn freeEntry(self: *Workspace, entry: HistoryEntry) void {
        if (entry.path) |path| self.allocator.free(path);
    }
    fn clearStack(self: *Workspace, stack: *std.ArrayList(HistoryEntry)) void {
        for (stack.items) |entry| self.freeEntry(entry);
        stack.clearRetainingCapacity();
    }
    pub fn clearNavigation(self: *Workspace) void {
        self.clearStack(&self.backward);
        self.clearStack(&self.forward);
        self.clearStack(&self.closed);
    }
    fn push(self: *Workspace, stack: *std.ArrayList(HistoryEntry), position: NavigationPosition, path: ?[]const u8) !void {
        const owned = if (path) |value| try self.allocator.dupe(u8, value) else null;
        errdefer if (owned) |value| self.allocator.free(value);
        try stack.append(self.allocator, .{ .position = position, .path = owned });
        if (stack != &self.closed) if (position.logical_row) |row| {
            var i: usize = 0;
            while (i + 1 < stack.items.len) {
                const previous = stack.items[i].position;
                if (previous.instance_id == position.instance_id and previous.logical_row != null and previous.logical_row.? == row) {
                    self.freeEntry(stack.orderedRemove(i));
                } else i += 1;
            }
        };
        if (stack.items.len > history_limit) self.freeEntry(stack.orderedRemove(0));
    }
    /// Record a deliberate jump from the given position, even within one file.
    pub fn recordJump(self: *Workspace, origin: NavigationPosition) void {
        if (self.replaying) return;
        self.clearStack(&self.forward);
        for (self.documents.items) |*doc| {
            if (doc.instance_id == origin.instance_id) {
                self.push(&self.backward, origin, doc.path) catch {};
                return;
            }
        }
    }
    pub fn activate(self: *Workspace, index: usize) void {
        if (index >= self.documents.items.len) return;
        if (index == self.active) {
            self.noteActivation(self.documents.items[index].instance_id);
            return;
        }
        if (!self.replaying) if (self.navigationPosition()) |origin| self.recordJump(origin);
        self.active = index;
        self.noteActivation(self.documents.items[index].instance_id);
    }
    fn removeActivation(self: *Workspace, id: u64) void {
        for (self.activation_history.items, 0..) |candidate, i| {
            if (candidate == id) {
                _ = self.activation_history.orderedRemove(i);
                return;
            }
        }
    }
    fn noteActivation(self: *Workspace, id: u64) void {
        self.removeActivation(id);
        self.activation_history.append(self.allocator, id) catch {};
    }
    pub fn canNavigate(self: *const Workspace, backwards: bool) bool {
        return (if (backwards) self.backward.items.len else self.forward.items.len) != 0;
    }
    pub fn restorePosition(doc: *Document, position: NavigationPosition) void {
        if (doc.large) |*large| {
            large.restoreSelection(position.large_anchor orelse 0, position.large_offset orelse 0);
        } else {
            doc.move(position.anchor, false);
            doc.move(position.cursor, true);
        }
        doc.scroll_line = @min(position.scroll_line, doc.lineCount() -| 1);
        doc.scroll_fraction = Document.ScrollPosition.clampedFraction(doc.scroll_line, position.scroll_fraction, doc.lineCount());
        doc.scroll_x = @max(0, position.scroll_x);
    }
    /// Apply a text view temporarily for painting without breaking the focused
    /// document's typing group. Restore the returned snapshot after painting.
    /// Large-file views require their worker and cannot be switched this way.
    pub fn applyPaintPosition(doc: *Document, position: NavigationPosition) NavigationPosition {
        const previous = positionOf(doc);
        if (doc.large != null) return previous;
        doc.cursor = @min(position.cursor, doc.buffer.len());
        doc.anchor = @min(position.anchor, doc.buffer.len());
        while (doc.cursor > 0 and doc.cursor < doc.buffer.len() and doc.buffer.byteAt(doc.cursor) & 0xc0 == 0x80) doc.cursor -= 1;
        while (doc.anchor > 0 and doc.anchor < doc.buffer.len() and doc.buffer.byteAt(doc.anchor) & 0xc0 == 0x80) doc.anchor -= 1;
        doc.scroll_line = @min(position.scroll_line, doc.lineCount() -| 1);
        doc.scroll_fraction = Document.ScrollPosition.clampedFraction(doc.scroll_line, position.scroll_fraction, doc.lineCount());
        doc.scroll_x = @max(0, position.scroll_x);
        return previous;
    }
    fn samePosition(a: NavigationPosition, b: NavigationPosition) bool {
        return a.cursor == b.cursor and a.anchor == b.anchor and
            a.scroll_line == b.scroll_line and a.scroll_fraction == b.scroll_fraction and a.scroll_x == b.scroll_x and
            a.large_offset == b.large_offset and a.large_anchor == b.large_anchor;
    }
    pub fn navigate(self: *Workspace, backwards: bool) !void {
        const source = if (backwards) &self.backward else &self.forward;
        const destination = if (backwards) &self.forward else &self.backward;
        while (source.pop()) |entry| {
            defer self.freeEntry(entry);
            const origin = self.navigationPosition();
            var index: ?usize = null;
            for (self.documents.items, 0..) |*doc, i| {
                if (doc.instance_id == entry.position.instance_id or
                    (entry.path != null and doc.path != null and std.mem.eql(u8, entry.path.?, doc.path.?)))
                {
                    index = i;
                    break;
                }
            }
            if (index != null and index.? == self.active and origin != null and samePosition(origin.?, entry.position)) continue;
            self.replaying = true;
            defer self.replaying = false;
            if (index) |i| {
                self.activate(i);
            } else if (entry.path) |path| {
                self.open(path) catch |err| switch (err) {
                    error.FileNotFound, error.NotDir, error.InvalidUtf8, error.BinaryFile => continue,
                    else => return err,
                };
                self.consumeClosedFile(path, false);
            } else continue;
            if (origin) |before| {
                // Resolve the source document by stable ID after open may move the array.
                for (self.documents.items) |*doc| if (doc.instance_id == before.instance_id) {
                    self.push(destination, before, doc.path) catch {};
                    break;
                };
            }
            restorePosition(self.current(), entry.position);
            return;
        }
    }
    pub fn canReopenClosed(self: *const Workspace) bool {
        return self.closed.items.len != 0;
    }
    pub fn reopenClosed(self: *Workspace) !void {
        while (self.closed.pop()) |entry| {
            defer self.freeEntry(entry);
            const path = entry.path orelse continue;
            self.open(path) catch |err| switch (err) {
                error.FileNotFound, error.NotDir, error.InvalidUtf8, error.BinaryFile => continue,
                else => return err,
            };
            if (self.restore_on_file_reopen) restorePosition(self.current(), entry.position);
            return;
        }
    }
    fn restoreClosedFile(self: *Workspace, path: []const u8) void {
        if (self.replaying) return;
        self.consumeClosedFile(path, self.restore_on_file_reopen);
    }
    fn consumeClosedFile(self: *Workspace, path: []const u8, restore: bool) void {
        var i = self.closed.items.len;
        while (i > 0) {
            i -= 1;
            const entry = self.closed.items[i];
            if (entry.path != null and std.mem.eql(u8, entry.path.?, path)) {
                _ = self.closed.orderedRemove(i);
                defer self.freeEntry(entry);
                if (restore) restorePosition(self.current(), entry.position);
                return;
            }
        }
    }
    fn updateHistoryPaths(self: *Workspace, instance_id: u64, path: []const u8) void {
        for ([_]*std.ArrayList(HistoryEntry){ &self.backward, &self.forward }) |stack| {
            for (stack.items) |*entry| {
                if (entry.position.instance_id != instance_id) continue;
                const replacement = self.allocator.dupe(u8, path) catch continue;
                if (entry.path) |old| self.allocator.free(old);
                entry.path = replacement;
            }
        }
    }
    pub fn newDocument(self: *Workspace) !void {
        var document = try Document.init(self.allocator, "", null);
        errdefer document.deinit();
        try self.documents.append(self.allocator, document);
        self.activate(self.documents.items.len - 1);
    }
    /// Open a tentative destination without changing navigation history.
    pub fn openWithoutNavigation(self: *Workspace, path: []const u8) !void {
        const was_replaying = self.replaying;
        self.replaying = true;
        defer self.replaying = was_replaying;
        try self.open(path);
        if (!was_replaying) if (self.current().path) |opened_path| {
            self.consumeClosedFile(opened_path, self.restore_on_file_reopen);
        };
    }
    pub fn open(self: *Workspace, path: []const u8) !void {
        const requested = try std.fs.path.resolve(self.allocator, &.{ self.root, path });
        defer self.allocator.free(requested);
        const absolute = try std.Io.Dir.cwd().realPathFileAlloc(self.io, requested, self.allocator);
        defer self.allocator.free(absolute);
        for (self.documents.items, 0..) |*document, index| {
            if (document.path) |existing| if (std.mem.eql(u8, existing, absolute)) {
                self.activate(index);
                return;
            };
        }
        const before = Document.DiskIdentity.fromStat(try std.Io.Dir.cwd().statFile(self.io, absolute, .{}));
        if (try isImageFile(self.io, absolute)) {
            var document = try Document.init(self.allocator, "", absolute);
            errdefer document.deinit();
            document.image = true;
            document.disk_identity = before;
            try self.documents.append(self.allocator, document);
            self.activate(self.documents.items.len - 1);
            self.restoreClosedFile(absolute);
            return;
        }
        if (before.size > max_file_bytes) {
            var document = try Document.initLarge(self.allocator, self.io, absolute);
            errdefer document.deinit();
            try self.documents.append(self.allocator, document);
            self.activate(self.documents.items.len - 1);
            self.restoreClosedFile(absolute);
            return;
        }
        const text = blk: {
            const bytes = try std.Io.Dir.cwd().readFileAlloc(self.io, absolute, self.allocator, .limited(max_file_bytes));
            errdefer self.allocator.free(bytes);
            const after = Document.DiskIdentity.fromStat(try std.Io.Dir.cwd().statFile(self.io, absolute, .{}));
            if (!before.eql(after)) return error.ExternalFileChanged;
            break :blk bytes;
        };
        var document = try Document.initOwned(self.allocator, text, absolute);
        document.disk_identity = before;
        errdefer document.deinit();
        try self.documents.append(self.allocator, document);
        self.activate(self.documents.items.len - 1);
        self.restoreClosedFile(absolute);
        log.info("opened {s}: {d} bytes, {d} lines, preview={}", .{ absolute, text.len, self.current().lineCount(), self.current().preview_only });
    }
    /// Capture this when deciding whether a Save As replacement is approved.
    /// The caller must pass the same expectation to saveWithExpectation after
    /// the dialog; a later identity check cannot establish what was approved.
    pub const SaveExpectation = union(enum) {
        absent,
        existing: Document.DiskIdentity,
    };

    pub fn save(self: *Workspace, path: ?[]const u8) !void {
        return self.saveWithExpectation(path, null);
    }
    pub fn saveWithExpectation(self: *Workspace, path: ?[]const u8, expectation: ?SaveExpectation) !void {
        const document = self.current();
        if (document.large != null) return error.ReadOnlyLargeFile;
        if (document.recovered_conflict and path == null) return error.ExternalFileChanged;
        const target = path orelse document.path orelse return error.PathRequired;
        const requested = try std.fs.path.resolve(self.allocator, &.{ self.root, target });
        defer self.allocator.free(requested);
        // Resolve existing symlinks so atomic replacement updates the target,
        // rather than replacing a user's symlink with a regular file.
        const absolute = std.Io.Dir.cwd().realPathFileAlloc(self.io, requested, self.allocator) catch |err| switch (err) {
            error.FileNotFound => blk: {
                // realPath also fails for a dangling final symlink. Never
                // turn that link into a regular file via the fallback path.
                if (std.Io.Dir.cwd().statFile(self.io, requested, .{ .follow_symlinks = false })) |stat| {
                    if (stat.kind == .sym_link) return error.DanglingSymlink;
                } else |stat_err| switch (stat_err) {
                    error.FileNotFound => {},
                    else => return stat_err,
                }
                const parent = std.fs.path.dirname(requested) orelse return error.FileNotFound;
                const canonical_parent = try std.Io.Dir.cwd().realPathFileAlloc(self.io, parent, self.allocator);
                defer self.allocator.free(canonical_parent);
                const joined = try std.fs.path.join(self.allocator, &.{ canonical_parent, std.fs.path.basename(requested) });
                defer self.allocator.free(joined);
                break :blk try self.allocator.dupeSentinel(u8, joined, 0);
            },
            else => return err,
        };
        errdefer self.allocator.free(absolute);
        for (self.documents.items, 0..) |*other, index| {
            if (index == self.active) continue;
            if (other.path) |owned| if (std.mem.eql(u8, owned, absolute)) return error.DocumentAlreadyOpen;
        }
        const same_target = if (document.path) |old| std.mem.eql(u8, old, absolute) else false;
        if (same_target) try self.checkIdentity(absolute, document.disk_identity);
        // Snapshot the exact object whose permissions and contents would be
        // replaced. This also protects Save As targets during the write.
        const existing = std.Io.Dir.cwd().openFile(self.io, absolute, .{}) catch |err| switch (err) {
            error.FileNotFound => null,
            else => return err,
        };
        const existing_stat: ?std.Io.File.Stat = if (existing) |opened| blk: {
            defer opened.close(self.io);
            break :blk try opened.stat(self.io);
        } else null;
        const existing_identity: ?Document.DiskIdentity = if (existing_stat) |stat| Document.DiskIdentity.fromStat(stat) else null;
        if (expectation) |expected| switch (expected) {
            .absent => if (existing_identity != null) return error.ExternalFileChanged,
            .existing => |identity| if (existing_identity == null or !identity.eql(existing_identity.?)) return error.ExternalFileChanged,
        };
        if (same_target) {
            const identity = document.disk_identity orelse return error.ExternalFileChanged;
            if (existing_identity == null or !identity.eql(existing_identity.?)) return error.ExternalFileChanged;
        }
        var file = try std.Io.Dir.cwd().createFileAtomic(self.io, absolute, .{
            .replace = existing_stat != null,
            .permissions = if (existing_stat) |stat| stat.permissions else .default_file,
        });
        defer file.deinit(self.io);
        try document.buffer.writeTo(self.io, file.file);
        // chmod restores an existing target's mode masked during temp creation.
        // A new file must retain the mode produced by create and the umask.
        if (existing_stat) |stat| try file.file.setPermissions(self.io, stat.permissions);
        try file.file.sync(self.io);
        const new_identity = Document.DiskIdentity.fromStat(try file.file.stat(self.io));
        try self.commitSave(&file, absolute, existing_identity);
        if (document.path) |previous| self.allocator.free(previous);
        document.path = absolute;
        document.disk_identity = new_identity;
        document.recovered_conflict = false;
        document.saved_revision = document.revision;
        self.updateHistoryPaths(document.instance_id, absolute);
        log.info("saved {s}: {d} bytes, revision={d}", .{ document.path.?, document.buffer.len(), document.revision });
    }
    fn commitSave(self: *Workspace, file: *std.Io.File.Atomic, path: []const u8, existing: ?Document.DiskIdentity) !void {
        if (existing) |identity| {
            try self.checkIdentity(path, identity);
            // The identity check and rename are separate operations; another
            // writer can still change the target in between.
            try file.replace(self.io);
        } else {
            file.link(self.io) catch |err| switch (err) {
                error.PathAlreadyExists => return error.ExternalFileChanged,
                else => return err,
            };
        }
    }
    fn checkIdentity(self: *Workspace, path: []const u8, expected: ?Document.DiskIdentity) !void {
        const identity = expected orelse return error.ExternalFileChanged;
        const stat = std.Io.Dir.cwd().statFile(self.io, path, .{}) catch |err| switch (err) {
            error.FileNotFound => return error.ExternalFileChanged,
            else => return err,
        };
        if (!identity.eql(Document.DiskIdentity.fromStat(stat))) return error.ExternalFileChanged;
    }
    /// Content sniffing (PNG/JPEG/GIF/BMP signatures), not the file extension.
    fn isImageFile(io: std.Io, path: []const u8) !bool {
        const file = std.Io.Dir.cwd().openFile(io, path, .{}) catch return false;
        defer file.close(io);
        var head: [16]u8 = undefined;
        const n = file.readPositionalAll(io, &head, 0) catch return false;
        return @import("../image/image.zig").sniff(head[0..n]) != null;
    }
    pub fn closeActive(self: *Workspace) !void {
        if (self.active >= self.documents.items.len) return;
        return self.closeAt(self.active);
    }
    /// Close any tab without changing the selected tab when it is inactive.
    pub fn closeAt(self: *Workspace, index: usize) !void {
        if (index >= self.documents.items.len) return;
        const doc = &self.documents.items[index];
        if (doc.dirty()) return error.UnsavedChanges;
        // Close is authoritative after a discard confirmation; optional history
        // must not make a clean-looking discarded buffer remain open on OOM.
        if (doc.path) |path| self.push(&self.closed, positionOf(doc), path) catch {};
        const was_active = index == self.active;
        if (was_active and !self.replaying) self.recordJump(positionOf(doc));
        self.removeActivation(doc.instance_id);
        var next = self.active;
        if (was_active and self.documents.items.len > 1) {
            const left = if (index > 0) index - 1 else 1;
            next = switch (self.activate_on_close) {
                .left_neighbour => left,
                .neighbour => if (index + 1 < self.documents.items.len) index + 1 else left,
                .history => blk: {
                    var i = self.activation_history.items.len;
                    while (i > 0) {
                        i -= 1;
                        const id = self.activation_history.items[i];
                        for (self.documents.items, 0..) |*candidate, candidate_index| {
                            if (candidate_index != index and candidate.instance_id == id) break :blk candidate_index;
                        }
                    }
                    break :blk left;
                },
            };
        }
        doc.deinit();
        _ = self.documents.orderedRemove(index);
        if (self.documents.items.len == 0) {
            self.active = if (next == no_document) no_document else 0;
        } else if (next == no_document) {
            self.active = no_document;
        } else {
            self.active = next - @intFromBool(index < next);
            if (was_active) self.noteActivation(self.current().instance_id);
        }
    }
    pub fn scan(self: *Workspace) !void {
        var directory = try std.Io.Dir.cwd().openDir(self.io, self.root, .{ .iterate = true });
        defer directory.close(self.io);
        var refreshed: std.ArrayList([]u8) = .empty;
        errdefer {
            for (refreshed.items) |file| self.allocator.free(file);
            refreshed.deinit(self.allocator);
        }
        var directories: std.ArrayList([]u8) = .empty;
        errdefer {
            for (directories.items) |path| self.allocator.free(path);
            directories.deinit(self.allocator);
        }
        var walker = try directory.walkSelectively(self.allocator);
        defer walker.deinit();
        while (try walker.next(self.io)) |entry| {
            if (entry.kind == .directory) {
                if (entry.basename[0] != '.' and !excluded(entry.basename) and entry.depth() < 12 and directories.items.len < 4000) {
                    const path = try std.fmt.allocPrint(self.allocator, "{s}/", .{entry.path});
                    errdefer self.allocator.free(path);
                    try directories.append(self.allocator, path);
                    try walker.enter(self.io, entry);
                }
            } else if (entry.kind == .file and refreshed.items.len < 4000) {
                const path = try self.allocator.dupe(u8, entry.path);
                errdefer self.allocator.free(path);
                try refreshed.append(self.allocator, path);
            }
            if (refreshed.items.len >= 4000) break;
        }
        std.mem.sort([]u8, refreshed.items, {}, struct {
            fn less(_: void, a: []u8, b: []u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.less);
        for (self.files.items) |file| self.allocator.free(file);
        self.files.deinit(self.allocator);
        self.files = refreshed;
        for (self.directories.items) |path| self.allocator.free(path);
        self.directories.deinit(self.allocator);
        self.directories = directories;
        log.debug("scanned {s}: {d} files (limit 4000, depth 12)", .{ self.root, self.files.items.len });
    }
    fn excluded(name: []const u8) bool {
        for ([_][]const u8{ "vendor", "zig-pkg", "zig-out", "node_modules", "target", "dist" }) |item| if (std.mem.eql(u8, name, item)) return true;
        return false;
    }
};

test "workspace opens, edits, atomically saves and closes its final document" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var temporary = std.testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    var path_buffer: [4096]u8 = undefined;
    const root = path_buffer[0..try temporary.dir.realPath(io, &path_buffer)];
    try temporary.dir.writeFile(io, .{ .sub_path = "example.zig", .data = "const value = 1;\r\n" });
    var workspace = try Workspace.init(allocator, io, root);
    defer workspace.deinit();
    try workspace.open("example.zig");
    try workspace.open("./example.zig");
    try std.testing.expectEqual(@as(usize, 1), workspace.documents.items.len);
    workspace.current().move(0, false);
    try workspace.current().insert("// hello\r\n");
    try std.testing.expectError(error.UnsavedChanges, workspace.closeActive());
    try workspace.save(null);
    try std.testing.expect(!workspace.current().dirty());
    try workspace.save(null); // The identity must be refreshed after atomic replacement.
    const saved = try temporary.dir.readFileAlloc(io, "example.zig", allocator, .unlimited);
    defer allocator.free(saved);
    try std.testing.expectEqualStrings("// hello\r\nconst value = 1;\r\n", saved);
    try workspace.current().undo();
    try std.testing.expect(workspace.current().dirty());
    try workspace.current().redo();
    try workspace.closeActive();
    try std.testing.expectEqual(@as(usize, 0), workspace.documents.items.len);
    try std.testing.expect(workspace.currentOrNull() == null);
    try workspace.closeActive();
}

test "workspace scan skips dependency/build trees and hidden directories" {
    const io = std.testing.io;
    var temporary = std.testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    try temporary.dir.createDir(io, "src", .default_dir);
    try temporary.dir.createDir(io, "zig-pkg", .default_dir);
    try temporary.dir.createDir(io, ".git", .default_dir);
    try temporary.dir.writeFile(io, .{ .sub_path = "src/main.zig", .data = "" });
    try temporary.dir.writeFile(io, .{ .sub_path = "zig-pkg/ignored.zig", .data = "" });
    try temporary.dir.writeFile(io, .{ .sub_path = ".git/ignored", .data = "" });
    var path_buffer: [4096]u8 = undefined;
    const root = path_buffer[0..try temporary.dir.realPath(io, &path_buffer)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.scan();
    try workspace.scan();
    try std.testing.expectEqual(@as(usize, 1), workspace.files.items.len);
    try std.testing.expectEqualStrings("src/main.zig", workspace.files.items[0]);
}

test "saving through a symlink retains the link and executable permissions" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    const io = std.testing.io;
    var temporary = std.testing.tmpDir(.{});
    defer temporary.cleanup();
    try temporary.dir.writeFile(io, .{ .sub_path = "target", .data = "old" });
    const original = try temporary.dir.openFile(io, "target", .{});
    try original.setPermissions(io, .executable_file);
    const permissions = (try original.stat(io)).permissions;
    original.close(io);
    try temporary.dir.symLink(io, "target", "link", .{});
    var path_buffer: [4096]u8 = undefined;
    const root = path_buffer[0..try temporary.dir.realPath(io, &path_buffer)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("link");
    workspace.current().anchor = workspace.current().buffer.len();
    try workspace.current().insert("new");
    try workspace.save("link");
    const link_stat = try temporary.dir.statFile(io, "link", .{ .follow_symlinks = false });
    try std.testing.expectEqual(std.Io.File.Kind.sym_link, link_stat.kind);
    try std.testing.expectEqual(permissions, (try temporary.dir.statFile(io, "target", .{})).permissions);
    const saved = try temporary.dir.readFileAlloc(io, "target", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(saved);
    try std.testing.expectEqualStrings("new", saved);
}

test "failed save leaves the original file and dirty state intact" {
    const io = std.testing.io;
    var temporary = std.testing.tmpDir(.{});
    defer temporary.cleanup();
    try temporary.dir.writeFile(io, .{ .sub_path = "original", .data = "original" });
    var path_buffer: [4096]u8 = undefined;
    const root = path_buffer[0..try temporary.dir.realPath(io, &path_buffer)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("original");
    try workspace.current().insert("modified ");
    try std.testing.expectError(error.FileNotFound, workspace.save("missing/file"));
    try std.testing.expect(workspace.current().dirty());
    const saved = try temporary.dir.readFileAlloc(io, "original", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(saved);
    try std.testing.expectEqualStrings("original", saved);
}

test "external changes and deletions prevent overwriting an open document" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "file", .data = "initial" });
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("file");
    try workspace.current().insert("edited");
    try tmp.dir.writeFile(io, .{ .sub_path = "file", .data = "external change" });
    try std.testing.expectError(error.ExternalFileChanged, workspace.save(null));
    try std.testing.expect(workspace.current().dirty());
    const contents = try tmp.dir.readFileAlloc(io, "file", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(contents);
    try std.testing.expectEqualStrings("external change", contents);
    try tmp.dir.deleteFile(io, "file");
    try std.testing.expectError(error.ExternalFileChanged, workspace.save(null));
}

test "save as rejects a target owned by another document through an alias" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "first", .data = "first" });
    try tmp.dir.writeFile(io, .{ .sub_path = "second", .data = "second" });
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("first");
    try workspace.open("second");
    try workspace.current().insert("edited");
    try std.testing.expectError(error.DocumentAlreadyOpen, workspace.save("./first"));
    try std.testing.expect(workspace.current().dirty());
    const contents = try tmp.dir.readFileAlloc(io, "first", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(contents);
    try std.testing.expectEqualStrings("first", contents);
}

test "new save retains atomic creation permissions" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var baseline = try tmp.dir.createFileAtomic(io, "baseline", .{ .replace = false, .permissions = .default_file });
    defer baseline.deinit(io);
    const permissions = (try baseline.file.stat(io)).permissions;
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.newDocument();
    try workspace.current().insert("new");
    try workspace.save("new");
    try std.testing.expectEqual(permissions, (try tmp.dir.statFile(io, "new", .{})).permissions);
}

test "save refuses a dangling symlink without replacing it" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.symLink(io, "missing", "link", .{});
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.newDocument();
    try workspace.current().insert("new");
    try std.testing.expectError(error.DanglingSymlink, workspace.save("link"));
    try std.testing.expectEqual(std.Io.File.Kind.sym_link, (try tmp.dir.statFile(io, "link", .{ .follow_symlinks = false })).kind);
    try std.testing.expect(workspace.current().dirty());
}

test "new destination appearing before commit is preserved" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    var file = try tmp.dir.createFileAtomic(io, "target", .{ .replace = false });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, "ours");
    try tmp.dir.writeFile(io, .{ .sub_path = "target", .data = "theirs" });
    try std.testing.expectError(error.ExternalFileChanged, workspace.commitSave(&file, "target", null));
    const contents = try tmp.dir.readFileAlloc(io, "target", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(contents);
    try std.testing.expectEqualStrings("theirs", contents);
}

test "save as expectation rejects a changed or unexpected target" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "target", .data = "old" });
    const identity = Document.DiskIdentity.fromStat(try tmp.dir.statFile(io, "target", .{}));
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.newDocument();
    try workspace.current().insert("ours");
    try std.testing.expectError(error.ExternalFileChanged, workspace.saveWithExpectation("target", .absent));
    try tmp.dir.writeFile(io, .{ .sub_path = "target", .data = "changed externally" });
    try std.testing.expectError(error.ExternalFileChanged, workspace.saveWithExpectation("target", .{ .existing = identity }));
    const contents = try tmp.dir.readFileAlloc(io, "target", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(contents);
    try std.testing.expectEqualStrings("changed externally", contents);
    try std.testing.expect(workspace.current().dirty());
}

test "replacement target changed before commit is preserved" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "target", .data = "original" });
    const identity = Document.DiskIdentity.fromStat(try tmp.dir.statFile(io, "target", .{}));
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    var file = try tmp.dir.createFileAtomic(io, "target", .{ .replace = true });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, "ours");
    try tmp.dir.writeFile(io, .{ .sub_path = "target", .data = "external change" });
    const absolute = try std.fs.path.join(std.testing.allocator, &.{ root, "target" });
    defer std.testing.allocator.free(absolute);
    try std.testing.expectError(error.ExternalFileChanged, workspace.commitSave(&file, absolute, identity));
    const contents = try tmp.dir.readFileAlloc(io, "target", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(contents);
    try std.testing.expectEqualStrings("external change", contents);
}

test "large files open bounded read only, navigate, index and close" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(io, "huge", .{});
    const end: u64 = 5 * 1024 * 1024 * 1024;
    try file.writePositionalAll(io, "end\n", end);
    file.close(io);
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("huge");
    const doc = workspace.current();
    try std.testing.expect(doc.large != null);
    try std.testing.expectEqual(@as(usize, 0), doc.buffer.len());
    try std.testing.expectError(error.ReadOnlyLargeFile, doc.insert("x"));
    try std.testing.expectError(error.ReadOnlyLargeFile, doc.replaceRange(0, 0, "x"));
    try std.testing.expectError(error.ReadOnlyLargeFile, doc.undo());
    try std.testing.expectError(error.ReadOnlyLargeFile, workspace.save(null));
    try std.testing.expectError(error.ReadOnlyLargeFile, workspace.save("other"));
    doc.largeNavigate(end);
    var window: [4]u8 = undefined;
    _ = doc.large.?.poll(&.{});
    doc.large.?.worker.waitForRequest(doc.large.?.generation);
    const snapshot = doc.large.?.poll(&window);
    try std.testing.expectEqual(@as(usize, 4), snapshot.len);
    try std.testing.expectEqualStrings("end\n", &window);
    const changed = try tmp.dir.openFile(io, "huge", .{ .mode = .write_only });
    try changed.setLength(io, 1);
    changed.close(io);
    doc.largeNavigate(0);
    _ = doc.large.?.poll(&.{});
    doc.large.?.worker.waitForRequest(doc.large.?.generation);
    _ = doc.large.?.poll(&window);
    try std.testing.expectEqual(error.FileChanged, doc.large.?.failure.?);
    try workspace.closeActive();
    try std.testing.expect(workspace.currentOrNull() == null);
}

test "navigation restores positions and branches without recursive history" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "a", .data = "one\ntwo\nthree\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b", .data = "alpha\nbeta\n" });
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("a");
    workspace.current().move(5, false);
    workspace.current().scroll_line = 1;
    workspace.current().scroll_x = 8;
    try workspace.open("b");
    workspace.current().move(3, false);
    try workspace.navigate(true);
    try std.testing.expectEqualStrings("a", std.fs.path.basename(workspace.current().path.?));
    try std.testing.expectEqual(@as(usize, 5), workspace.current().cursor);
    try std.testing.expectEqual(@as(usize, 1), workspace.current().scroll_line);
    try std.testing.expectEqual(@as(f32, 8), workspace.current().scroll_x);
    try std.testing.expect(!workspace.canNavigate(true));
    try workspace.navigate(false);
    try std.testing.expectEqualStrings("b", std.fs.path.basename(workspace.current().path.?));
    try std.testing.expectEqual(@as(usize, 3), workspace.current().cursor);
    const origin = workspace.navigationPosition().?;
    workspace.current().move(7, false);
    workspace.recordJump(origin);
    try workspace.navigate(true);
    try std.testing.expectEqual(@as(usize, 3), workspace.current().cursor);
    try workspace.navigate(false);
    try std.testing.expectEqual(@as(usize, 7), workspace.current().cursor);
    try workspace.navigate(true);
    workspace.activate(0);
    try std.testing.expect(!workspace.canNavigate(false));
}

test "closed files reopen with positions and dirty closes do not enter history" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "a", .data = "zero\none\ntwo\n" });
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("a");
    workspace.current().move(6, false);
    workspace.current().scroll_line = 1;
    try workspace.closeActive();
    try std.testing.expect(workspace.canReopenClosed());
    try workspace.reopenClosed();
    try std.testing.expectEqual(@as(usize, 6), workspace.current().cursor);
    try std.testing.expectEqual(@as(usize, 1), workspace.current().scroll_line);
    try std.testing.expect(!workspace.canReopenClosed());
    try workspace.current().insert("x");
    try std.testing.expectError(error.UnsavedChanges, workspace.closeActive());
    try std.testing.expect(!workspace.canReopenClosed());
    workspace.clearNavigation();
    try std.testing.expect(!workspace.canNavigate(true));
}

test "tentative cross-file open and stale history are safe" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "a", .data = "abcdef" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b", .data = "012345" });
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("a");
    workspace.current().move(4, false);
    const origin = workspace.navigationPosition().?;
    try workspace.openWithoutNavigation("b");
    try std.testing.expect(!workspace.canNavigate(true));
    workspace.recordJump(origin);
    try workspace.navigate(true);
    try std.testing.expectEqual(@as(usize, 4), workspace.current().cursor);
    try workspace.closeActive();
    try tmp.dir.deleteFile(io, "a");
    workspace.clearNavigation();
    // A stale closed path does not prevent opening an earlier valid entry.
    try workspace.open("b");
    try workspace.closeActive();
    try workspace.open("b");
    try workspace.closeActive();
    try tmp.dir.deleteFile(io, "b");
    try workspace.reopenClosed();
    try std.testing.expect(!workspace.canReopenClosed());
}

test "ordinary reopen and history reopening consume closed entry" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "a", .data = "hello\nworld" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b", .data = "other" });
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("a");
    workspace.current().move(4, false);
    try workspace.closeActive();
    try workspace.open("a");
    try std.testing.expectEqual(@as(usize, 4), workspace.current().cursor);
    try std.testing.expect(!workspace.canReopenClosed());
    workspace.restore_on_file_reopen = false;
    try workspace.closeActive();
    try workspace.open("a");
    try std.testing.expectEqual(@as(usize, 0), workspace.current().cursor);
    try workspace.open("b");
    workspace.activate(0);
    try workspace.closeActive();
    try std.testing.expect(workspace.canReopenClosed());
    try workspace.navigate(true);
    try std.testing.expectEqualStrings("a", std.fs.path.basename(workspace.current().path.?));
    try std.testing.expect(!workspace.canReopenClosed());
}

test "navigation skips unchanged entries and tentative open consumes closed state" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "a", .data = "abcdef" });
    try tmp.dir.writeFile(io, .{ .sub_path = "b", .data = "other" });
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("a");
    workspace.recordJump(workspace.navigationPosition().?);
    try workspace.navigate(true);
    try std.testing.expect(!workspace.canNavigate(true));
    try std.testing.expect(!workspace.canNavigate(false));
    workspace.current().move(3, false);
    try workspace.closeActive();
    try workspace.open("b");
    workspace.clearNavigation();
    workspace.activate(0);
    try workspace.closeActive();
    try workspace.openWithoutNavigation("b");
    try std.testing.expectEqual(@as(usize, 0), workspace.current().cursor);
    try std.testing.expect(!workspace.canReopenClosed());
}

test "closing inactive tabs preserves active document and history" {
    const io = std.testing.io;
    var workspace = try Workspace.init(std.testing.allocator, io, "/tmp");
    defer workspace.deinit();
    try workspace.newDocument();
    try workspace.current().insert("dirty");
    const dirty_id = workspace.current().instance_id;
    try workspace.newDocument();
    try workspace.newDocument();
    const active_id = workspace.current().instance_id;
    workspace.clearNavigation();
    try std.testing.expectError(error.UnsavedChanges, workspace.closeAt(0));
    try std.testing.expectEqual(dirty_id, workspace.documents.items[0].instance_id);
    try workspace.closeAt(1);
    try std.testing.expectEqual(active_id, workspace.current().instance_id);
    try std.testing.expectEqual(@as(usize, 1), workspace.active);
    try std.testing.expect(!workspace.canNavigate(true));
}

test "close activation policies select MRU or adjacent tab" {
    for ([_]Workspace.ActivateOnClose{ .history, .neighbour, .left_neighbour }) |policy| {
        var workspace = try Workspace.init(std.testing.allocator, std.testing.io, "/tmp");
        defer workspace.deinit();
        for (0..4) |_| try workspace.newDocument();
        const left = workspace.documents.items[0].instance_id;
        const right = workspace.documents.items[2].instance_id;
        const recent = workspace.documents.items[3].instance_id;
        workspace.activate(3);
        workspace.activate(1);
        workspace.activate_on_close = policy;
        try workspace.closeActive();
        try std.testing.expectEqual(switch (policy) {
            .history => recent,
            .neighbour => right,
            .left_neighbour => left,
        }, workspace.current().instance_id);
    }
}

test "navigation keeps the newest visit per instance and row" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "a", .data = "abcdef\nsecond\n" });
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("a");
    workspace.current().move(1, false);
    workspace.recordJump(workspace.navigationPosition().?);
    workspace.current().move(3, false);
    workspace.recordJump(workspace.navigationPosition().?);
    workspace.current().move(8, false);
    try std.testing.expectEqual(@as(usize, 1), workspace.backward.items.len);
    try workspace.navigate(true);
    try std.testing.expectEqual(@as(usize, 3), workspace.current().cursor);
}

test "history allocation failure cannot prevent a confirmed discard from closing" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "file", .data = "original" });
    var buf: [4096]u8 = undefined;
    const root = buf[0..try tmp.dir.realPath(io, &buf)];
    var workspace = try Workspace.init(std.testing.allocator, io, root);
    defer workspace.deinit();
    try workspace.open("file");
    try workspace.current().insert("modified");
    workspace.current().saved_revision = workspace.current().revision;
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    workspace.allocator = failing.allocator();
    try workspace.closeActive();
    workspace.allocator = std.testing.allocator;
    try std.testing.expect(workspace.currentOrNull() == null);
    try std.testing.expect(!workspace.canReopenClosed());
}

test "empty pane stays empty when another pane closes a document" {
    var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
    defer workspace.deinit();
    try workspace.newDocument();
    try workspace.newDocument();
    workspace.active = Workspace.no_document;
    try std.testing.expect(workspace.currentOrNull() == null);
    try std.testing.expect(workspace.navigationPosition() == null);
    try workspace.closeActive();
    try std.testing.expectEqual(@as(usize, 2), workspace.documents.items.len);
    try workspace.closeAt(0);
    try std.testing.expectEqual(Workspace.no_document, workspace.active);
    try workspace.closeAt(0);
    try std.testing.expectEqual(Workspace.no_document, workspace.active);
    try workspace.newDocument();
    try std.testing.expect(workspace.currentOrNull() != null);
}
