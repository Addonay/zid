//! Bounded, rendering-independent pane topology and geometry.
const std = @import("std");

pub const max_panes = 32;
const max_nodes = max_panes * 2 - 1;
pub const Direction = enum { left, right, up, down };
/// Horizontal splits place their children side by side; vertical splits stack them.
pub const Axis = enum { horizontal, vertical };
/// One record in a preorder traversal. A split is followed by its two subtrees.
pub const SavedNode = union(enum) {
    pane: usize,
    split: struct { axis: Axis, ratio: f32 },
};
pub const Rect = struct { x: f32, y: f32, w: f32, h: f32 };
pub const Pane = struct { id: usize, rect: Rect };
/// A zero-width or zero-height line. `split_id` remains valid until topology changes.
pub const Separator = struct { split_id: usize, axis: Axis, rect: Rect, bounds: Rect };
pub const Layout = struct {
    panes: [max_panes]Pane = undefined,
    pane_count: usize = 0,
    separators: [max_panes - 1]Separator = undefined,
    separator_count: usize = 0,
};
const Split = struct { axis: Axis, ratio: f32, first: usize, second: usize };
const Node = union(enum) { free, pane: usize, split: Split };

pub const PaneTree = struct {
    nodes: [max_nodes]Node,
    used_ids: [max_panes]bool,
    root: usize = 0,
    count: usize = 1,

    pub fn init() PaneTree {
        var self: PaneTree = .{
            .nodes = @splat(.free),
            .used_ids = @splat(false),
        };
        self.nodes[0] = .{ .pane = 0 };
        self.used_ids[0] = true;
        return self;
    }

    /// The caller owns the returned records and must free them with allocator.
    pub fn snapshot(self: *const PaneTree, allocator: std.mem.Allocator) std.mem.Allocator.Error![]const SavedNode {
        const records = try allocator.alloc(SavedNode, self.count * 2 - 1);
        var next: usize = 0;
        self.snapshotNode(self.root, records, &next);
        std.debug.assert(next == records.len);
        return records;
    }

    pub fn hashLayout(self: *const PaneTree, hash: *std.hash.Wyhash) void {
        var records: [max_nodes]SavedNode = undefined;
        var count: usize = 0;
        self.snapshotNode(self.root, &records, &count);
        for (records[0..count]) |record| switch (record) {
            .pane => |id| {
                hash.update(&.{0});
                hash.update(std.mem.asBytes(&id));
            },
            .split => |branch| {
                const tag: u8 = if (branch.axis == .horizontal) 1 else 2;
                hash.update(&.{tag});
                hash.update(std.mem.asBytes(&branch.ratio));
            },
        };
    }

    fn snapshotNode(self: *const PaneTree, index: usize, records: []SavedNode, next: *usize) void {
        const pos = next.*;
        next.* += 1;
        switch (self.nodes[index]) {
            .free => unreachable,
            .pane => |id| records[pos] = .{ .pane = id },
            .split => |s| {
                records[pos] = .{ .split = .{ .axis = s.axis, .ratio = s.ratio } };
                self.snapshotNode(s.first, records, next);
                self.snapshotNode(s.second, records, next);
            },
        }
    }

    /// Restore only complete, bounded trees with unique valid IDs and usable ratios.
    pub fn restore(records: []const SavedNode) error{InvalidSnapshot}!PaneTree {
        if (records.len == 0 or records.len > max_nodes or records.len % 2 == 0) return error.InvalidSnapshot;
        var self: PaneTree = .{
            .nodes = @splat(.free),
            .used_ids = @splat(false),
            .count = 0,
        };
        var next: usize = 0;
        self.root = try self.restoreNode(records, &next);
        if (next != records.len) return error.InvalidSnapshot;
        return self;
    }

    fn restoreNode(self: *PaneTree, records: []const SavedNode, next: *usize) error{InvalidSnapshot}!usize {
        if (next.* >= records.len) return error.InvalidSnapshot;
        const index = next.*;
        next.* += 1;
        switch (records[index]) {
            .pane => |id| {
                if (id >= max_panes or self.used_ids[id] or self.count >= max_panes) return error.InvalidSnapshot;
                self.used_ids[id] = true;
                self.count += 1;
                self.nodes[index] = .{ .pane = id };
            },
            .split => |s| {
                if (!std.math.isFinite(s.ratio) or s.ratio < 0.1 or s.ratio > 0.9) return error.InvalidSnapshot;
                const first = try self.restoreNode(records, next);
                const second = try self.restoreNode(records, next);
                self.nodes[index] = .{ .split = .{ .axis = s.axis, .ratio = s.ratio, .first = first, .second = second } };
            },
        }
        return index;
    }

    fn paneNode(self: *const PaneTree, id: usize) ?usize {
        for (self.nodes, 0..) |node, index| switch (node) {
            .pane => |pane| if (pane == id) return index,
            else => {},
        };
        return null;
    }

    /// Split a pane and return the new pane's ID. IDs are stable while live.
    pub fn split(self: *PaneTree, id: usize, direction: Direction) error{ InvalidPane, Full }!usize {
        const node_index = self.paneNode(id) orelse return error.InvalidPane;
        if (self.count == max_panes) return error.Full;
        var new_id: usize = 0;
        while (self.used_ids[new_id]) : (new_id += 1) {}
        var free: [2]usize = undefined;
        var found: usize = 0;
        for (self.nodes, 0..) |node, index| {
            if (node == .free) {
                free[found] = index;
                found += 1;
                if (found == 2) break;
            }
        }
        std.debug.assert(found == 2);
        const before = direction == .left or direction == .up;
        self.nodes[free[0]] = .{ .pane = if (before) new_id else id };
        self.nodes[free[1]] = .{ .pane = if (before) id else new_id };
        self.nodes[node_index] = .{ .split = .{
            .axis = if (direction == .left or direction == .right) .horizontal else .vertical,
            .ratio = 0.5,
            .first = free[0],
            .second = free[1],
        } };
        self.used_ids[new_id] = true;
        self.count += 1;
        return new_id;
    }

    /// Remove a live pane and collapse its parent; the final pane cannot be removed.
    pub fn remove(self: *PaneTree, id: usize) bool {
        if (self.count <= 1) return false;
        const target = self.paneNode(id) orelse return false;
        for (&self.nodes) |*node| switch (node.*) {
            .split => |split_node| {
                if (split_node.first != target and split_node.second != target) continue;
                const sibling = if (split_node.first == target) split_node.second else split_node.first;
                node.* = self.nodes[sibling];
                self.nodes[sibling] = .free;
                self.nodes[target] = .free;
                self.used_ids[id] = false;
                self.count -= 1;
                return true;
            },
            else => {},
        };
        unreachable;
    }

    /// Ratios are clamped to keep both children usable; non-finite values are rejected.
    pub fn setRatio(self: *PaneTree, split_id: usize, ratio: f32) bool {
        if (split_id >= max_nodes or !std.math.isFinite(ratio)) return false;
        switch (self.nodes[split_id]) {
            .split => |*s| s.ratio = std.math.clamp(ratio, 0.1, 0.9),
            else => return false,
        }
        return true;
    }

    pub fn layout(self: *const PaneTree, bounds: Rect) Layout {
        var result: Layout = .{};
        self.layoutNode(self.root, bounds, &result);
        return result;
    }

    fn layoutNode(self: *const PaneTree, index: usize, bounds: Rect, result: *Layout) void {
        switch (self.nodes[index]) {
            .free => unreachable,
            .pane => |id| {
                result.panes[result.pane_count] = .{ .id = id, .rect = bounds };
                result.pane_count += 1;
            },
            .split => |s| {
                var first = bounds;
                var second = bounds;
                var line = bounds;
                switch (s.axis) {
                    .horizontal => {
                        first.w = bounds.w * s.ratio;
                        second.x += first.w;
                        second.w -= first.w;
                        line.x = second.x;
                        line.w = 0;
                    },
                    .vertical => {
                        first.h = bounds.h * s.ratio;
                        second.y += first.h;
                        second.h -= first.h;
                        line.y = second.y;
                        line.h = 0;
                    },
                }
                result.separators[result.separator_count] = .{ .split_id = index, .axis = s.axis, .rect = line, .bounds = bounds };
                result.separator_count += 1;
                self.layoutNode(s.first, first, result);
                self.layoutNode(s.second, second, result);
            },
        }
    }

    /// Pick the nearest pane in the requested direction, preferring aligned panes.
    pub fn neighbor(self: *const PaneTree, id: usize, direction: Direction, bounds: Rect) ?usize {
        const geometry = self.layout(bounds);
        var source: ?Rect = null;
        for (geometry.panes[0..geometry.pane_count]) |pane| if (pane.id == id) {
            source = pane.rect;
            break;
        };
        const a = source orelse return null;
        var best: ?usize = null;
        var best_cross: f32 = std.math.inf(f32);
        var best_main: f32 = std.math.inf(f32);
        var best_center: f32 = std.math.inf(f32);
        for (geometry.panes[0..geometry.pane_count]) |pane| {
            if (pane.id == id) continue;
            const b = pane.rect;
            const main: f32 = switch (direction) {
                .left => a.x - (b.x + b.w),
                .right => b.x - (a.x + a.w),
                .up => a.y - (b.y + b.h),
                .down => b.y - (a.y + a.h),
            };
            if (main < -0.001) continue;
            const horizontal = direction == .left or direction == .right;
            const a0 = if (horizontal) a.y else a.x;
            const b0 = if (horizontal) b.y else b.x;
            const a_size = if (horizontal) a.h else a.w;
            const b_size = if (horizontal) b.h else b.w;
            const cross = @max(0, @max(a0 - (b0 + b_size), b0 - (a0 + a_size)));
            const center = @abs((a0 + a_size / 2) - (b0 + b_size / 2));
            if (cross < best_cross or (cross == best_cross and (main < best_main or (main == best_main and center < best_center)))) {
                best = pane.id;
                best_cross = cross;
                best_main = main;
                best_center = center;
            }
        }
        return best;
    }
};

test "nested splits, ratios, and directional focus" {
    var tree = PaneTree.init();
    const right = try tree.split(0, .right);
    const upper = try tree.split(right, .up);
    const bounds: Rect = .{ .x = 10, .y = 20, .w = 800, .h = 600 };
    var geometry = tree.layout(bounds);
    try std.testing.expectEqual(@as(usize, 3), geometry.pane_count);
    try std.testing.expectEqual(@as(usize, 2), geometry.separator_count);
    try std.testing.expectEqualDeep(bounds, geometry.separators[0].bounds);
    try std.testing.expectEqualDeep(Rect{ .x = 410, .y = 20, .w = 400, .h = 600 }, geometry.separators[1].bounds);
    try std.testing.expectEqual(@as(f32, 400), geometry.panes[0].rect.w);
    try std.testing.expectEqual(upper, tree.neighbor(right, .up, bounds).?);
    try std.testing.expectEqual(@as(usize, 0), tree.neighbor(upper, .left, bounds).?);
    try std.testing.expect(tree.neighbor(0, .left, bounds) == null);
    try std.testing.expect(tree.setRatio(geometry.separators[0].split_id, 0.25));
    geometry = tree.layout(bounds);
    try std.testing.expectEqual(@as(f32, 200), geometry.panes[0].rect.w);
    try std.testing.expectEqual(@as(f32, 810), geometry.panes[1].rect.x + geometry.panes[1].rect.w);
}

test "remove collapses parent and preserves surviving ids" {
    var tree = PaneTree.init();
    const left = try tree.split(0, .left);
    const bottom = try tree.split(0, .down);
    try std.testing.expect(tree.remove(left));
    const bounds: Rect = .{ .x = 0, .y = 0, .w = 100, .h = 100 };
    const geometry = tree.layout(bounds);
    try std.testing.expectEqual(@as(usize, 2), geometry.pane_count);
    try std.testing.expectEqual(bottom, tree.neighbor(0, .down, bounds).?);
    try std.testing.expect(tree.remove(0));
    try std.testing.expect(!tree.remove(bottom));
    try std.testing.expect(!tree.remove(99));
    try std.testing.expectEqual(@as(usize, 0), try tree.split(bottom, .left));
}

test "ratio bounds and capacity" {
    var tree = PaneTree.init();
    _ = try tree.split(0, .right);
    try std.testing.expect(!tree.setRatio(0, std.math.nan(f32)));
    try std.testing.expect(tree.setRatio(0, 2));
    const bounds: Rect = .{ .x = 0, .y = 0, .w = 100, .h = 100 };
    try std.testing.expectApproxEqAbs(@as(f32, 90), tree.layout(bounds).panes[0].rect.w, 0.001);
    for (2..max_panes) |_| _ = try tree.split(0, .right);
    try std.testing.expectError(error.Full, tree.split(0, .right));
    try std.testing.expectError(error.InvalidPane, tree.split(max_panes, .right));
}

test "layout fingerprint distinguishes vertical splits and divider changes" {
    var tree = PaneTree.init();
    _ = try tree.split(0, .down);
    var before = std.hash.Wyhash.init(0);
    tree.hashLayout(&before);
    const placed = tree.layout(.{ .x = 0, .y = 0, .w = 800, .h = 800 });
    try std.testing.expect(tree.setRatio(placed.separators[0].split_id, 0.65));
    var after = std.hash.Wyhash.init(0);
    tree.hashLayout(&after);
    try std.testing.expect(before.final() != after.final());
}

pub fn dropDirection(rect: Rect, x: f32, y: f32, extent: f32) ?Direction {
    if (extent <= 0 or rect.w <= 0 or rect.h <= 0) return null;
    const rx = (x - rect.x) / rect.w;
    const ry = (y - rect.y) / rect.h;
    const horizontal = @min(rx, 1 - rx);
    const vertical = @min(ry, 1 - ry);
    if (@min(horizontal, vertical) >= extent) return null;
    if (horizontal < vertical) return if (rx < 0.5) .left else .right;
    return if (ry < 0.5) .up else .down;
}

test "editor edge bands prefer the nearest edge and leave a center target" {
    const r: Rect = .{ .x = 0, .y = 0, .w = 100, .h = 100 };
    try std.testing.expectEqual(@as(?Direction, .left), dropDirection(r, 2, 13, 0.2));
    try std.testing.expectEqual(@as(?Direction, .down), dropDirection(r, 13, 99, 0.2));
    try std.testing.expectEqual(@as(?Direction, null), dropDirection(r, 50, 50, 0.2));
    try std.testing.expectEqual(@as(?Direction, null), dropDirection(r, 0, 0, 0));
}
