const std = @import("std");
const Workspace = @import("zid").Workspace;

/// A view's document is identified by its index in the window's saved tabs.
pub const SavedView = struct {
    tab: usize,
    pinned: bool = false,
    cursor: usize = 0,
    anchor: usize = 0,
    scroll_line: usize = 0,
    scroll_fraction: f32 = 0,
    scroll_x: f32 = 0,
    large_offset: ?u64 = null,
    large_anchor: ?u64 = null,
};

pub const SavedPane = struct {
    id: usize,
    tabs: []const SavedView = &.{},
    active_tab: ?usize = null,
};

/// Per-pane selections over the shared workspace document store. Only the
/// focused pane's selection lives in Document; other selections are snapshots.
pub const PaneViews = struct {
    pub const max_panes = 32;
    pub const View = struct {
        document_id: u64,
        pinned: bool = false,
        position: Workspace.NavigationPosition,
    };
    pub const Pane = struct {
        id: usize,
        views: std.ArrayList(View) = .empty,
        active_document_id: ?u64 = null,
        navigation: Workspace.NavigationState = .{},

        pub fn pinnedCount(self: *const Pane) usize {
            for (self.views.items, 0..) |view, i| if (!view.pinned) return i;
            return self.views.items.len;
        }
    };

    active: usize = 0,
    panes: std.ArrayList(Pane) = .empty,
    known_documents: std.ArrayList(u64) = .empty,

    /// The caller owns the outer slice and each pane's tabs slice.
    /// Reading the focused selection does not change the editor or undo state.
    pub fn snapshot(self: *const PaneViews, allocator: std.mem.Allocator, workspace: *const Workspace, ordered_document_ids: []const u64) ![]SavedPane {
        var result: std.ArrayList(SavedPane) = .empty;
        errdefer {
            for (result.items) |saved_pane| allocator.free(saved_pane.tabs);
            result.deinit(allocator);
        }
        for (self.panes.items) |p| {
            var tabs: std.ArrayList(SavedView) = .empty;
            errdefer tabs.deinit(allocator);
            var active_tab: ?usize = null;
            for (p.views.items) |view| {
                const tab = std.mem.indexOfScalar(u64, ordered_document_ids, view.document_id) orelse continue;
                var pos = view.position;
                if (p.id == self.active and p.active_document_id != null and p.active_document_id.? == view.document_id) {
                    if (workspace.navigationPosition()) |live| if (live.instance_id == view.document_id) {
                        pos = live;
                    };
                }
                if (p.active_document_id != null and p.active_document_id.? == view.document_id) active_tab = tabs.items.len;
                try tabs.append(allocator, .{
                    .tab = tab,
                    .pinned = view.pinned,
                    .cursor = pos.cursor,
                    .anchor = pos.anchor,
                    .scroll_line = pos.scroll_line,
                    .scroll_fraction = pos.scroll_fraction,
                    .scroll_x = pos.scroll_x,
                    .large_offset = pos.large_offset,
                    .large_anchor = pos.large_anchor,
                });
            }
            const owned = try tabs.toOwnedSlice(allocator);
            errdefer allocator.free(owned);
            try result.append(allocator, .{ .id = p.id, .tabs = owned, .active_tab = active_tab });
        }
        return try result.toOwnedSlice(allocator);
    }

    /// Rebuild in temporary storage so malformed data or allocation failure
    /// leaves the existing pane state untouched. Missing documents are skipped.
    pub fn restore(self: *PaneViews, workspace: *Workspace, saved: []const SavedPane, ids_by_tab: []const ?u64, focused_pane: usize) !void {
        if (saved.len == 0 or saved.len > max_panes or focused_pane >= max_panes) return error.InvalidPane;
        var seen: [max_panes]bool = @splat(false);
        for (saved) |p| {
            if (p.id >= max_panes or seen[p.id]) return error.InvalidPane;
            seen[p.id] = true;
        }
        if (!seen[focused_pane]) return error.InvalidPane;

        var rebuilt: PaneViews = .{ .active = focused_pane };
        errdefer rebuilt.deinit(workspace);
        for (saved) |record| {
            const p = try rebuilt.ensurePane(workspace, record.id);
            for (record.tabs, 0..) |tab, i| {
                if (tab.tab >= ids_by_tab.len) continue;
                const id = ids_by_tab[tab.tab] orelse continue;
                const di = indexOf(workspace, id) orelse continue;
                if (viewIndex(p, id) != null) {
                    if (record.active_tab != null and record.active_tab.? == i) p.active_document_id = id;
                    continue;
                }
                var position = Workspace.positionOf(&workspace.documents.items[di]);
                position.cursor = tab.cursor;
                position.anchor = tab.anchor;
                position.scroll_line = tab.scroll_line;
                position.scroll_fraction = tab.scroll_fraction;
                position.scroll_x = if (std.math.isFinite(tab.scroll_x)) @max(0, tab.scroll_x) else 0;
                position.large_offset = tab.large_offset;
                position.large_anchor = tab.large_anchor;
                // Insert pinned entries at the boundary to normalize old or
                // malformed interleaved records while retaining stable order.
                const insert_at = if (tab.pinned) p.pinnedCount() else p.views.items.len;
                try p.views.insert(workspace.allocator, insert_at, .{ .document_id = id, .pinned = tab.pinned, .position = position });
                if (record.active_tab != null and record.active_tab.? == i) p.active_document_id = id;
            }
            if (p.active_document_id == null and p.views.items.len > 0) p.active_document_id = p.views.items[0].document_id;
        }
        // Documents not represented by any saved pane remain accessible.
        for (workspace.documents.items, 0..) |doc, i| {
            var claimed = false;
            for (rebuilt.panes.items) |*p| if (viewIndex(p, doc.instance_id) != null) {
                claimed = true;
                break;
            };
            if (!claimed) {
                const p = rebuilt.pane(focused_pane).?;
                try addView(workspace, p, i);
                if (p.active_document_id == null) p.active_document_id = doc.instance_id;
            }
            try rebuilt.known_documents.append(workspace.allocator, doc.instance_id);
        }
        self.deinit(workspace);
        self.* = rebuilt;
        applySelected(workspace, self.pane(focused_pane).?);
    }

    pub fn deinit(self: *PaneViews, workspace: *Workspace) void {
        for (self.panes.items) |*p| {
            p.views.deinit(workspace.allocator);
            p.navigation.deinit(workspace);
        }
        self.panes.deinit(workspace.allocator);
        self.known_documents.deinit(workspace.allocator);
        self.* = .{};
    }
    pub fn pane(self: *PaneViews, id: usize) ?*Pane {
        for (self.panes.items) |*p| if (p.id == id) return p;
        return null;
    }
    fn ensurePane(self: *PaneViews, workspace: *Workspace, id: usize) !*Pane {
        if (id >= max_panes) return error.InvalidPane;
        if (self.pane(id)) |p| return p;
        try self.panes.append(workspace.allocator, .{ .id = id });
        return &self.panes.items[self.panes.items.len - 1];
    }
    fn indexOf(workspace: *const Workspace, id: u64) ?usize {
        for (workspace.documents.items, 0..) |doc, i| if (doc.instance_id == id) return i;
        return null;
    }
    fn viewIndex(p: *const Pane, id: u64) ?usize {
        for (p.views.items, 0..) |view, i| if (view.document_id == id) return i;
        return null;
    }
    pub fn has(self: *const PaneViews, pane_id: usize, document_id: u64) bool {
        for (self.panes.items) |*p| if (p.id == pane_id) return viewIndex(p, document_id) != null;
        return false;
    }
    pub fn isPinned(self: *const PaneViews, pane_id: usize, document_id: u64) bool {
        for (self.panes.items) |*p| if (p.id == pane_id) {
            const i = viewIndex(p, document_id) orelse return false;
            return p.views.items[i].pinned;
        };
        return false;
    }

    /// Returns whether the view existed. Selection is identified by document ID
    /// and remains stable when the tab moves between sections.
    pub fn setPinned(self: *PaneViews, pane_id: usize, document_id: u64, pinned: bool) bool {
        const p = self.pane(pane_id) orelse return false;
        const i = viewIndex(p, document_id) orelse return false;
        if (p.views.items[i].pinned == pinned) return true;
        var view = p.views.orderedRemove(i);
        view.pinned = pinned;
        p.views.insertAssumeCapacity(p.pinnedCount(), view);
        return true;
    }

    /// Move an existing view into its legal section, preserving the requested
    /// position when it lies within that section.
    fn reposition(p: *Pane, index: usize, before: ?u64, pinned: bool) void {
        var view = p.views.orderedRemove(index);
        const requested = if (before) |id|
            if (id == view.document_id) @min(index, p.views.items.len) else viewIndex(p, id) orelse p.views.items.len
        else
            p.views.items.len;
        view.pinned = pinned;
        const boundary = p.pinnedCount();
        const insert_at = if (pinned) @min(requested, boundary) else @max(requested, boundary);
        p.views.insertAssumeCapacity(insert_at, view);
    }

    pub fn shared(self: *const PaneViews, document_id: u64) bool {
        var count: usize = 0;
        for (self.panes.items) |*p| if (viewIndex(p, document_id) != null) {
            count += 1;
            if (count > 1) return true;
        };
        return false;
    }
    fn addView(workspace: *Workspace, p: *Pane, index: usize) !void {
        const doc = &workspace.documents.items[index];
        if (viewIndex(p, doc.instance_id) != null) return;
        try p.views.append(workspace.allocator, .{ .document_id = doc.instance_id, .position = Workspace.positionOf(doc) });
    }
    fn saveSelected(workspace: *Workspace, p: *Pane) void {
        const id = p.active_document_id orelse return;
        const vi = viewIndex(p, id) orelse return;
        const di = indexOf(workspace, id) orelse return;
        p.views.items[vi].position = Workspace.positionOf(&workspace.documents.items[di]);
    }
    fn applySelected(workspace: *Workspace, p: *Pane) void {
        const id = p.active_document_id orelse {
            workspace.active = Workspace.no_document;
            return;
        };
        const vi = viewIndex(p, id) orelse {
            p.active_document_id = null;
            workspace.active = Workspace.no_document;
            return;
        };
        const di = indexOf(workspace, id) orelse {
            p.active_document_id = null;
            workspace.active = Workspace.no_document;
            return;
        };
        workspace.active = di;
        Workspace.restorePosition(&workspace.documents.items[di], p.views.items[vi].position);
    }
    /// Call after commands that open, close, activate, or edit. A newly opened
    /// document belongs to the focused pane; selecting a known view restores
    /// that pane's snapshot. Use adoptNavigation after history navigation.
    pub fn sync(self: *PaneViews, workspace: *Workspace) !void {
        return self.syncImpl(workspace, false);
    }
    /// Preserve the position restored by Back, Forward, or Reopen instead of
    /// replacing it with the existing view snapshot on a document switch.
    pub fn adoptNavigation(self: *PaneViews, workspace: *Workspace) !void {
        return self.syncImpl(workspace, true);
    }
    fn syncImpl(self: *PaneViews, workspace: *Workspace, adopt: bool) !void {
        _ = try self.ensurePane(workspace, self.active);
        const p = self.pane(self.active).?;
        const previous_id = p.active_document_id;
        const selected_id: ?u64 = if (workspace.currentOrNull()) |doc| doc.instance_id else null;
        const selected_was_present = if (selected_id) |id| viewIndex(p, id) != null else false;
        saveSelected(workspace, p);
        for (self.panes.items) |*candidate| {
            workspace.refreshNavigationPaths(&candidate.navigation);
            var i: usize = 0;
            while (i < candidate.views.items.len) {
                if (indexOf(workspace, candidate.views.items[i].document_id) == null) {
                    const removed = candidate.views.orderedRemove(i);
                    if (candidate.active_document_id != null and candidate.active_document_id.? == removed.document_id)
                        candidate.active_document_id = if (candidate.views.items.len == 0) null else candidate.views.items[@min(i, candidate.views.items.len - 1)].document_id;
                } else i += 1;
            }
        }
        var known_i: usize = 0;
        while (known_i < self.known_documents.items.len) {
            if (indexOf(workspace, self.known_documents.items[known_i]) == null) {
                _ = self.known_documents.orderedRemove(known_i);
            } else known_i += 1;
        }
        for (workspace.documents.items, 0..) |doc, i| {
            if (std.mem.indexOfScalar(u64, self.known_documents.items, doc.instance_id) == null) {
                try addView(workspace, p, i);
                try self.known_documents.append(workspace.allocator, doc.instance_id);
            }
        }
        if (workspace.currentOrNull()) |doc| {
            try addView(workspace, p, workspace.active);
            p.active_document_id = doc.instance_id;
            if (!adopt and selected_was_present and previous_id != selected_id) {
                applySelected(workspace, p);
            } else {
                p.views.items[viewIndex(p, doc.instance_id).?].position = Workspace.positionOf(doc);
            }
        } else if (p.active_document_id != null) {
            applySelected(workspace, p);
        }
    }
    /// Clone the selected view, including its selection and scroll, into an
    /// empty pane. Histories remain independent.
    pub fn cloneActive(self: *PaneViews, workspace: *Workspace, new_id: usize) !void {
        try self.sync(workspace);
        if (self.pane(new_id) != null) return error.PaneAlreadyExists;
        const source = self.pane(self.active).?;
        const clone: ?View = if (source.active_document_id) |id| source.views.items[viewIndex(source, id).?] else null;
        const target = try self.ensurePane(workspace, new_id);
        if (clone) |view| {
            try target.views.append(workspace.allocator, .{ .document_id = view.document_id, .position = view.position });
            target.active_document_id = view.document_id;
        }
    }
    /// Move or copy a view from the focused pane without closing its document.
    /// A missing insertion target means the end of the destination tab list.
    pub fn transfer(self: *PaneViews, workspace: *Workspace, dest_id: usize, document_id: u64, before: ?u64, copy: bool, focus_destination: bool, drop_pin: ?bool) !void {
        try self.sync(workspace);
        const source_id = self.active;
        const source = self.pane(source_id).?;
        const source_index = viewIndex(source, document_id) orelse return error.DocumentNotFound;
        if (dest_id == source_id) {
            reposition(source, source_index, before, drop_pin orelse source.views.items[source_index].pinned);
            return;
        }

        const created = self.pane(dest_id) == null;
        _ = try self.ensurePane(workspace, dest_id);
        errdefer if (created) self.dropPane(workspace, dest_id);
        // Growing the pane array above can invalidate source pointers. Reserve
        // destination capacity before removing anything from the source.
        const destination = self.pane(dest_id).?;
        const already_present = viewIndex(destination, document_id) != null;
        if (!already_present) try destination.views.ensureUnusedCapacity(workspace.allocator, 1);
        const origin = self.pane(source_id).?;
        var view = origin.views.items[source_index];
        const desired_pin = drop_pin orelse view.pinned;
        if (already_present) {
            reposition(destination, viewIndex(destination, document_id).?, before, desired_pin);
        } else {
            view.pinned = desired_pin;
            const requested = if (before) |id| viewIndex(destination, id) orelse destination.views.items.len else destination.views.items.len;
            const boundary = destination.pinnedCount();
            const insert_at = if (desired_pin) @min(requested, boundary) else @max(requested, boundary);
            destination.views.insertAssumeCapacity(insert_at, view);
        }
        if (focus_destination or destination.active_document_id == null) destination.active_document_id = document_id;

        if (!copy) {
            const was_active = origin.active_document_id != null and origin.active_document_id.? == document_id;
            _ = origin.views.orderedRemove(source_index);
            if (was_active) {
                const left = if (source_index > 0) source_index - 1 else 0;
                const right = @min(source_index, origin.views.items.len -| 1);
                origin.active_document_id = if (origin.views.items.len == 0) null else switch (workspace.activate_on_close) {
                    .left_neighbour => origin.views.items[left].document_id,
                    .neighbour => origin.views.items[right].document_id,
                    .history => blk: {
                        var i = workspace.activation_history.items.len;
                        while (i > 0) {
                            i -= 1;
                            const id = workspace.activation_history.items[i];
                            if (viewIndex(origin, id) != null) break :blk id;
                        }
                        break :blk origin.views.items[left].document_id;
                    },
                };
                applySelected(workspace, origin);
            }
        }
        if (focus_destination) {
            workspace.swapNavigation(&origin.navigation);
            self.active = dest_id;
            workspace.swapNavigation(&destination.navigation);
            applySelected(workspace, destination);
        }
    }
    pub fn focus(self: *PaneViews, workspace: *Workspace, id: usize) !void {
        try self.sync(workspace);
        if (id == self.active) return;
        if (self.pane(id) == null) return error.InvalidPane;
        workspace.swapNavigation(&self.pane(self.active).?.navigation);
        self.active = id;
        workspace.swapNavigation(&self.pane(id).?.navigation);
        applySelected(workspace, self.pane(id).?);
    }
    /// Explicit tab selection restores the pane's own snapshot before editing.
    pub fn select(self: *PaneViews, workspace: *Workspace, id: u64) !void {
        try self.sync(workspace);
        const p = self.pane(self.active).?;
        const di = indexOf(workspace, id) orelse return error.DocumentNotFound;
        try addView(workspace, p, di);
        workspace.activate(di);
        p.active_document_id = id;
        applySelected(workspace, p);
    }
    pub fn removeView(self: *PaneViews, workspace: *Workspace, document_id: u64) void {
        const p = self.pane(self.active) orelse return;
        const vi = viewIndex(p, document_id) orelse return;
        const was_active = p.active_document_id != null and p.active_document_id.? == document_id;
        if (was_active) saveSelected(workspace, p);
        const still_open = indexOf(workspace, document_id);
        // closeAt may already have chosen a valid local successor.
        const core_choice: ?u64 = if (still_open == null) if (workspace.currentOrNull()) |doc|
            if (doc.instance_id != document_id and viewIndex(p, doc.instance_id) != null) doc.instance_id else null
        else
            null else null;
        if (still_open) |di| workspace.recordViewClosed(&workspace.documents.items[di], p.views.items[vi].position);
        _ = p.views.orderedRemove(vi);
        if (was_active) {
            const left = if (vi > 0) vi - 1 else 0;
            const right = @min(vi, p.views.items.len -| 1);
            p.active_document_id = if (p.views.items.len == 0) null else core_choice orelse switch (workspace.activate_on_close) {
                .left_neighbour => p.views.items[left].document_id,
                .neighbour => p.views.items[right].document_id,
                .history => blk: {
                    var i = workspace.activation_history.items.len;
                    while (i > 0) {
                        i -= 1;
                        const id = workspace.activation_history.items[i];
                        if (viewIndex(p, id) != null) break :blk id;
                    }
                    break :blk p.views.items[left].document_id;
                },
            };
            applySelected(workspace, p);
        }
    }
    pub fn dropPane(self: *PaneViews, workspace: *Workspace, id: usize) void {
        if (id == self.active) return;
        for (self.panes.items, 0..) |*p, i| if (p.id == id) {
            p.views.deinit(workspace.allocator);
            p.navigation.deinit(workspace);
            _ = self.panes.orderedRemove(i);
            return;
        };
    }
};

test "split views keep selections and empty pane separate" {
    const alloc = std.testing.allocator;
    var workspace = try Workspace.init(alloc, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    try workspace.newDocument();
    try workspace.current().insert("hello\nworld");
    workspace.current().move(2, false);
    const id = workspace.current().instance_id;
    try panes.sync(&workspace);
    try panes.cloneActive(&workspace, 1);
    try panes.focus(&workspace, 1);
    workspace.current().move(8, false);
    try panes.focus(&workspace, 0);
    try std.testing.expectEqual(@as(usize, 2), workspace.current().cursor);
    try std.testing.expect(panes.shared(id));
    try panes.focus(&workspace, 1);
    try std.testing.expectEqual(@as(usize, 8), workspace.current().cursor);
    panes.removeView(&workspace, id);
    try std.testing.expect(workspace.currentOrNull() == null);
    try std.testing.expectEqual(@as(usize, 1), workspace.documents.items.len);
    try panes.sync(&workspace);
    try std.testing.expect(workspace.currentOrNull() == null);
    try panes.focus(&workspace, 0);
    try std.testing.expectEqual(@as(usize, 2), workspace.current().cursor);
    try std.testing.expect(!panes.shared(id));
}

test "pane navigation history follows focus" {
    const alloc = std.testing.allocator;
    var workspace = try Workspace.init(alloc, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    try workspace.newDocument();
    try panes.sync(&workspace);
    try panes.cloneActive(&workspace, 1);
    try workspace.newDocument();
    try panes.sync(&workspace);
    try std.testing.expect(workspace.canNavigate(true));
    try panes.focus(&workspace, 1);
    try std.testing.expect(!workspace.canNavigate(true));
    try panes.focus(&workspace, 0);
    try std.testing.expect(workspace.canNavigate(true));
}

test "ordinary activation restores pane view while history adopts its position" {
    const alloc = std.testing.allocator;
    var workspace = try Workspace.init(alloc, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    try workspace.newDocument();
    const first_id = workspace.current().instance_id;
    try workspace.current().insert("first document");
    try panes.sync(&workspace);
    try workspace.newDocument();
    try workspace.current().insert("second document");
    workspace.current().move(2, false);
    const second_id = workspace.current().instance_id;
    try panes.sync(&workspace);
    try panes.cloneActive(&workspace, 1);
    try panes.select(&workspace, first_id);
    try panes.focus(&workspace, 1);
    workspace.current().move(8, false);
    try panes.focus(&workspace, 0);
    workspace.current().move(4, false);
    workspace.activate(PaneViews.indexOf(&workspace, second_id).?);
    try panes.sync(&workspace);
    try std.testing.expectEqual(@as(usize, 2), workspace.current().cursor);
    try panes.select(&workspace, first_id);
    try std.testing.expectEqual(@as(usize, 4), workspace.current().cursor);
    workspace.activate(PaneViews.indexOf(&workspace, second_id).?);
    workspace.current().move(6, false);
    try panes.adoptNavigation(&workspace);
    try std.testing.expectEqual(@as(usize, 6), workspace.current().cursor);
    try panes.select(&workspace, first_id);
    try panes.select(&workspace, second_id);
    try std.testing.expectEqual(@as(usize, 6), workspace.current().cursor);
}

test "closing a shared view selects the configured local successor" {
    for ([_]Workspace.ActivateOnClose{ .history, .neighbour, .left_neighbour }) |setting| {
        var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
        defer workspace.deinit();
        var panes: PaneViews = .{};
        defer panes.deinit(&workspace);
        try workspace.newDocument();
        const first = workspace.current().instance_id;
        try panes.sync(&workspace);
        try workspace.newDocument();
        const middle = workspace.current().instance_id;
        try panes.sync(&workspace);
        try workspace.newDocument();
        const last = workspace.current().instance_id;
        try panes.sync(&workspace);
        try panes.select(&workspace, first);
        try panes.select(&workspace, middle);
        try panes.cloneActive(&workspace, 1);
        workspace.activate_on_close = setting;
        panes.removeView(&workspace, middle);
        try std.testing.expectEqual(if (setting == .neighbour) last else first, workspace.current().instance_id);
        try std.testing.expect(panes.has(1, middle));
    }
}

test "global close preserves a valid local core choice and inactive selection" {
    var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    try workspace.newDocument();
    const first = workspace.current().instance_id;
    try panes.sync(&workspace);
    try workspace.newDocument();
    const middle = workspace.current().instance_id;
    try panes.sync(&workspace);
    try workspace.newDocument();
    const last = workspace.current().instance_id;
    try panes.sync(&workspace);
    try panes.select(&workspace, first);
    try panes.select(&workspace, middle);
    workspace.activate_on_close = .neighbour;
    try workspace.closeAt(PaneViews.indexOf(&workspace, middle).?);
    try std.testing.expectEqual(last, workspace.current().instance_id);
    panes.removeView(&workspace, middle);
    try std.testing.expectEqual(last, workspace.current().instance_id);
    try workspace.closeAt(PaneViews.indexOf(&workspace, first).?);
    panes.removeView(&workspace, first);
    try std.testing.expectEqual(last, workspace.current().instance_id);
}

test "transfer reorders tabs within a pane without duplicating documents" {
    var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    try workspace.newDocument();
    const first = workspace.current().instance_id;
    try panes.sync(&workspace);
    try workspace.newDocument();
    const second = workspace.current().instance_id;
    try panes.sync(&workspace);
    try workspace.newDocument();
    const third = workspace.current().instance_id;
    try panes.sync(&workspace);
    try panes.transfer(&workspace, 0, third, first, false, true, null);
    const p = panes.pane(0).?;
    try std.testing.expectEqualSlices(u64, &.{ third, first, second }, &.{ p.views.items[0].document_id, p.views.items[1].document_id, p.views.items[2].document_id });
    try panes.transfer(&workspace, 0, third, null, true, false, null);
    try std.testing.expectEqualSlices(u64, &.{ first, second, third }, &.{ p.views.items[0].document_id, p.views.items[1].document_id, p.views.items[2].document_id });
    try std.testing.expectEqual(@as(usize, 3), workspace.documents.items.len);
    try std.testing.expectEqual(third, workspace.current().instance_id);
}

test "transfer shares dirty documents and preserves independent view positions" {
    var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    try workspace.newDocument();
    try workspace.current().insert("hello world");
    workspace.current().move(2, false);
    const id = workspace.current().instance_id;
    try panes.sync(&workspace);
    try panes.transfer(&workspace, 1, id, null, true, true, null);
    try std.testing.expect(panes.shared(id));
    try std.testing.expectEqual(@as(usize, 2), workspace.current().cursor);
    workspace.current().move(8, false);
    try panes.focus(&workspace, 0);
    try std.testing.expectEqual(@as(usize, 2), workspace.current().cursor);
    // Moving into a pane that already has the document retains that pane's view.
    try panes.transfer(&workspace, 1, id, null, false, true, null);
    try std.testing.expectEqual(@as(usize, 1), panes.pane(1).?.views.items.len);
    try std.testing.expectEqual(@as(usize, 8), workspace.current().cursor);
    try std.testing.expect(!panes.has(0, id));
    try std.testing.expect(workspace.current().dirty());
    try std.testing.expectEqual(@as(usize, 1), workspace.documents.items.len);
    try std.testing.expectEqual(@as(usize, 0), workspace.closed.items.len);
}

test "moving an inactive tab preserves focus and can insert before a destination tab" {
    var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    try workspace.newDocument();
    try workspace.current().insert("first document");
    workspace.current().move(4, false);
    const first = workspace.current().instance_id;
    try panes.sync(&workspace);
    try workspace.newDocument();
    const second = workspace.current().instance_id;
    try panes.sync(&workspace);
    try panes.transfer(&workspace, 1, second, null, true, false, null);
    try panes.select(&workspace, first);
    try panes.select(&workspace, second);
    try panes.transfer(&workspace, 1, first, second, false, false, null);
    try std.testing.expectEqual(@as(usize, 0), panes.active);
    try std.testing.expectEqual(second, workspace.current().instance_id);
    const target = panes.pane(1).?;
    try std.testing.expectEqualSlices(u64, &.{ first, second }, &.{ target.views.items[0].document_id, target.views.items[1].document_id });
    try panes.focus(&workspace, 1);
    try std.testing.expectEqual(second, workspace.current().instance_id);
    try panes.select(&workspace, first);
    try std.testing.expectEqual(first, workspace.current().instance_id);
    try std.testing.expectEqual(@as(usize, 4), workspace.current().cursor);
}

test "failed destination allocation leaves source view intact" {
    var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    try workspace.newDocument();
    const id = workspace.current().instance_id;
    try panes.sync(&workspace);
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    workspace.allocator = failing.allocator();
    try std.testing.expectError(error.OutOfMemory, panes.transfer(&workspace, 1, id, null, false, true, null));
    workspace.allocator = std.testing.allocator;
    try std.testing.expect(panes.has(0, id));
    try std.testing.expect(panes.pane(1) == null);
    try std.testing.expectEqual(id, workspace.current().instance_id);
    try std.testing.expectEqual(@as(usize, 1), workspace.documents.items.len);
}

test "pinning maintains pane-local sections and selection" {
    var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    var ids: [4]u64 = undefined;
    for (&ids) |*id| {
        try workspace.newDocument();
        id.* = workspace.current().instance_id;
        try panes.sync(&workspace);
    }
    try std.testing.expect(panes.setPinned(0, ids[2], true));
    try std.testing.expect(panes.setPinned(0, ids[1], true));
    try std.testing.expect(!panes.setPinned(0, 999999, true));
    try std.testing.expect(!panes.setPinned(99, ids[0], true));
    const p = panes.pane(0).?;
    try std.testing.expectEqual(@as(usize, 2), p.pinnedCount());
    try std.testing.expectEqualSlices(u64, &.{ ids[2], ids[1], ids[0], ids[3] }, &.{ p.views.items[0].document_id, p.views.items[1].document_id, p.views.items[2].document_id, p.views.items[3].document_id });
    try std.testing.expectEqual(ids[3], p.active_document_id.?);
    try std.testing.expectEqual(ids[3], workspace.current().instance_id);
    try std.testing.expect(panes.setPinned(0, ids[2], false));
    try std.testing.expectEqualSlices(u64, &.{ ids[1], ids[2], ids[0], ids[3] }, &.{ p.views.items[0].document_id, p.views.items[1].document_id, p.views.items[2].document_id, p.views.items[3].document_id });
    try std.testing.expect(panes.isPinned(0, ids[1]));
    try std.testing.expect(!panes.isPinned(1, ids[1]));
    try std.testing.expect(!panes.isPinned(0, ids[2]));
}

test "transfer clamps to pin sections and updates duplicate destination view" {
    var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    var ids: [3]u64 = undefined;
    for (&ids) |*id| {
        try workspace.newDocument();
        id.* = workspace.current().instance_id;
        try panes.sync(&workspace);
    }
    try std.testing.expect(panes.setPinned(0, ids[0], true));
    // An unpinned drop before a pinned tab stays after the pinned section.
    try panes.transfer(&workspace, 0, ids[2], ids[0], false, false, null);
    const source = panes.pane(0).?;
    try std.testing.expectEqualSlices(u64, &.{ ids[0], ids[2], ids[1] }, &.{ source.views.items[0].document_id, source.views.items[1].document_id, source.views.items[2].document_id });
    // Explicit pinning on drop at the end clamps to the pinned boundary.
    try panes.transfer(&workspace, 0, ids[1], null, false, false, true);
    try std.testing.expectEqual(@as(usize, 2), source.pinnedCount());
    try std.testing.expectEqual(ids[1], source.views.items[1].document_id);
    try panes.transfer(&workspace, 1, ids[1], null, true, false, null);
    try std.testing.expect(panes.isPinned(1, ids[1]));
    try std.testing.expect(panes.setPinned(1, ids[1], false));
    // Existing target keeps its position snapshot but receives source pin.
    try panes.transfer(&workspace, 1, ids[1], ids[1], true, false, null);
    try std.testing.expect(panes.isPinned(1, ids[1]));
    try std.testing.expectEqual(@as(usize, 1), panes.pane(1).?.views.items.len);
    // Explicit drop state overrides source state even for an existing view.
    try panes.transfer(&workspace, 1, ids[1], null, true, false, false);
    try std.testing.expect(!panes.isPinned(1, ids[1]));
    try std.testing.expect(panes.isPinned(0, ids[1]));
}

test "snapshot and restore preserve pins and normalize interleaved records" {
    var workspace = try Workspace.init(std.testing.allocator, std.testing.io, ".");
    defer workspace.deinit();
    var panes: PaneViews = .{};
    defer panes.deinit(&workspace);
    var ids: [4]u64 = undefined;
    for (&ids) |*id| {
        try workspace.newDocument();
        id.* = workspace.current().instance_id;
        try panes.sync(&workspace);
    }
    const saved = [_]SavedPane{.{ .id = 0, .active_tab = 2, .tabs = &.{
        .{ .tab = 0 }, .{ .tab = 1, .pinned = true }, .{ .tab = 2 }, .{ .tab = 3, .pinned = true },
    } }};
    const lookup = [_]?u64{ ids[0], ids[1], ids[2], ids[3] };
    try panes.restore(&workspace, &saved, &lookup, 0);
    const p = panes.pane(0).?;
    try std.testing.expectEqual(@as(usize, 2), p.pinnedCount());
    try std.testing.expectEqualSlices(u64, &.{ ids[1], ids[3], ids[0], ids[2] }, &.{ p.views.items[0].document_id, p.views.items[1].document_id, p.views.items[2].document_id, p.views.items[3].document_id });
    try std.testing.expectEqual(ids[2], p.active_document_id.?);
    try std.testing.expectEqual(ids[2], workspace.current().instance_id);
    const snap = try panes.snapshot(std.testing.allocator, &workspace, &ids);
    defer {
        for (snap) |item| std.testing.allocator.free(item.tabs);
        std.testing.allocator.free(snap);
    }
    try std.testing.expectEqual(@as(?usize, 3), snap[0].active_tab);
    try std.testing.expect(snap[0].tabs[0].pinned and snap[0].tabs[1].pinned);
    try std.testing.expect(!snap[0].tabs[2].pinned and !snap[0].tabs[3].pinned);
    const parsed = try std.json.parseFromSlice(SavedView, std.testing.allocator, "{\"tab\":0}", .{});
    defer parsed.deinit();
    try std.testing.expect(!parsed.value.pinned);
}
