//! Zed action registry: every action Zid implements is named exactly as in Zed
//! (`editor::MoveLeft`, `workspace::Save`, ...), so the bundled Zed keymap and users'
//! Zed-format keymap.json files drive Zid directly.
//!
//! `available` mirrors GPUI's action availability: a keystroke resolves to the
//! highest-precedence binding whose action is available for the current focus, which is
//! how the global `up` -> `menu::SelectPrevious` coexists with the editor's `up`.
//! `focusPath` builds the context path (Workspace > Pane > Editor, Workspace > ProjectPanel, ...).
const std = @import("std");
const zid = @import("zid");
const App = @import("../app.zig").App;
const keymap = @import("../keymap.zig");
const LineInput = @import("../line_input.zig").LineInput;
const ed = zid.commands;
const onboarding = @import("../views/onboarding.zig");
const wa = @import("../workspace_actions.zig");

pub const Command = enum {
    // workspace / app
    @"workspace::Save",
    @"workspace::SaveAs",
    @"workspace::SaveAll",
    @"workspace::NewFile",
    @"workspace::NewWindow",
    @"workspace::ActivateNextWindow",
    @"workspace::ActivatePreviousWindow",
    @"workspace::ActivatePane",
    @"workspace::ActivatePaneLeft",
    @"workspace::ActivatePaneRight",
    @"workspace::ActivatePaneUp",
    @"workspace::ActivatePaneDown",
    @"workspace::ToggleZoom",
    @"pane::SplitLeft",
    @"pane::SplitRight",
    @"pane::SplitUp",
    @"pane::SplitDown",
    @"pane::SplitAndMoveLeft",
    @"pane::SplitAndMoveRight",
    @"pane::SplitAndMoveUp",
    @"pane::SplitAndMoveDown",
    @"workspace::MoveItemToPane",
    @"workspace::MoveItemToPaneInDirection",
    @"workspace::OpenFiles",
    @"workspace::Open",
    @"workspace::ToggleLeftDock",
    @"workspace::CloseWindow",
    @"zed::Quit",
    @"zed::OpenSettings",
    @"zed::OpenSettingsFile",
    @"zed::OpenKeymap",
    @"zed::OpenOnboarding",
    @"zed::ShowWelcome",
    @"onboarding::Finish",
    @"zed::OpenKeymapFile",
    @"zed::IncreaseBufferFontSize",
    @"zed::DecreaseBufferFontSize",
    @"zed::ResetBufferFontSize",
    @"zed::ToggleFullScreen",
    @"zid::ReloadConfiguration",
    @"zid::ToggleDatabase",
    @"file_finder::Toggle",
    @"command_palette::Toggle",
    @"go_to_line::Toggle",
    @"projects::OpenRecent",
    @"tab_switcher::Toggle",
    @"project_panel::ToggleFocus",
    @"project_panel::NewFile",
    @"project_panel::NewDirectory",
    @"buffer_search::Deploy",
    @"buffer_search::DeployReplace",
    @"search::ToggleReplace",
    @"search::ReplaceNext",
    @"search::ToggleCaseSensitive",
    @"buffer_search::Dismiss",
    @"search::SelectNextMatch",
    @"search::SelectPreviousMatch",
    @"search::FocusSearch",
    // panes / tabs
    @"pane::CloseActiveItem",
    @"pane::TogglePinTab",
    @"pane::UnpinAllTabs",
    @"pane::GoBack",
    @"pane::GoForward",
    @"pane::ReopenClosedItem",
    @"pane::CloseAllItems",
    @"pane::CloseCleanItems",
    @"pane::CloseOtherItems",
    @"pane::CloseItemsToTheLeft",
    @"pane::CloseItemsToTheRight",
    @"pane::ActivateNextItem",
    @"pane::ActivatePreviousItem",
    @"pane::ActivateItem",
    @"pane::ActivateLastItem",
    // menus and pickers
    @"menu::SelectNext",
    @"menu::SelectPrevious",
    @"menu::SelectFirst",
    @"menu::SelectLast",
    @"menu::Confirm",
    @"menu::SecondaryConfirm",
    @"menu::Cancel",
    @"menu::SelectChild",
    @"menu::SelectParent",
    // project panel
    @"project_panel::CollapseSelectedEntry",
    @"project_panel::ExpandSelectedEntry",
    @"project_panel::CollapseAllEntries",
    @"project_panel::Open",
    // editor
    @"editor::Hover",
    @"editor::GoToDefinition",
    @"editor::SaveLocation",
    @"editor::Cancel",
    @"editor::Backspace",
    @"editor::Delete",
    @"editor::Tab",
    @"editor::Backtab",
    @"editor::Newline",
    @"editor::NewlineAbove",
    @"editor::NewlineBelow",
    @"editor::Cut",
    @"editor::Copy",
    @"editor::Paste",
    @"editor::Undo",
    @"editor::Redo",
    @"editor::MoveLeft",
    @"editor::MoveRight",
    @"editor::MoveUp",
    @"editor::MoveDown",
    @"editor::MovePageUp",
    @"editor::MovePageDown",
    @"editor::PageUp",
    @"editor::PageDown",
    @"editor::LineUp",
    @"editor::LineDown",
    @"editor::MoveToPreviousWordStart",
    @"editor::MoveToNextWordEnd",
    @"editor::MoveToPreviousSubwordStart",
    @"editor::MoveToNextSubwordEnd",
    @"editor::MoveToBeginningOfLine",
    @"editor::MoveToEndOfLine",
    @"editor::MoveToBeginning",
    @"editor::MoveToEnd",
    @"editor::SelectLeft",
    @"editor::SelectRight",
    @"editor::SelectUp",
    @"editor::SelectDown",
    @"editor::SelectPageUp",
    @"editor::SelectPageDown",
    @"editor::SelectToPreviousWordStart",
    @"editor::SelectToNextWordEnd",
    @"editor::SelectToPreviousSubwordStart",
    @"editor::SelectToNextSubwordEnd",
    @"editor::SelectToBeginningOfLine",
    @"editor::SelectToEndOfLine",
    @"editor::SelectToBeginning",
    @"editor::SelectToEnd",
    @"editor::SelectAll",
    @"editor::SelectLine",
    @"editor::DeleteToPreviousWordStart",
    @"editor::DeleteToNextWordEnd",
    @"editor::DeleteToPreviousSubwordStart",
    @"editor::DeleteToNextSubwordEnd",
    @"editor::DeleteToBeginningOfLine",
    @"editor::DeleteToEndOfLine",
    @"editor::DeleteLine",
    @"editor::MoveLineUp",
    @"editor::MoveLineDown",
    @"editor::DuplicateLineUp",
    @"editor::DuplicateLineDown",
    @"editor::Indent",
    @"editor::Outdent",
    @"editor::ToggleComments",
    @"editor::JoinLines",
    @"editor::CopyPath",
};

pub fn parse(name: []const u8) ?Command {
    return std.meta.stringToEnum(Command, name);
}

/// Where keyboard focus is; decides availability and the context path.
pub const Focus = enum { workspace, project_edit, editor, buffer_search, project_panel, picker, go_to_line, keymap_editor, onboarding, prompt, context_menu, settings, path_dialog };

pub fn focus(app: *const App) Focus {
    // Settings-window keys route straight to the settings view; a windowed
    // settings session must not steal the main window's command context.
    if (app.prompt != null) return .prompt;
    if (app.dialog == .settings and app.settings_window == null) return .settings;
    if (app.dialog != .none and app.dialog != .settings) return .path_dialog;
    if (app.context_menu != null) return .context_menu;
    switch (app.modal) {
        .none => {},
        .picker => return .picker,
        .go_to_line => return .go_to_line,
    }
    if (app.project_edit != null) return .project_edit;
    if (app.keymap_editor_open) return .keymap_editor;
    if (app.panel_focus and app.panel_open) return .project_panel;
    if (onboarding.isActive(app)) return .onboarding;
    if (app.search_open and app.search_focused) return .buffer_search;
    return if (app.workspace.documents.items.len == 0) .workspace else .editor;
}

/// The single-line input that receives editor actions when a modal or view has focus.
pub fn lineInput(app: *App) ?*LineInput {
    return switch (focus(app)) {
        .project_edit => &app.project_edit.?.input,
        .buffer_search => if (app.replace_focused) &app.replace_input else &app.search_input,
        .picker => &app.modal.picker.input,
        .go_to_line => &app.modal.go_to_line.input,
        .keymap_editor => &app.keymap_view.search,
        else => null,
    };
}

/// Builds the GPUI-style focus path into `buf`.
pub fn focusPath(app: *App, buf: *[6]keymap.Context, ext_buf: *[16]u8) []keymap.Context {
    var n: usize = 0;
    buf[n] = .{ .name = "Workspace" };
    n += 1;
    const single_line = &[_][2][]const u8{.{ "mode", "single_line" }};
    switch (focus(app)) {
        .workspace => {
            buf[n] = .{ .name = "Pane" };
            n += 1;
        },
        .editor => {
            buf[n] = .{ .name = "Pane" };
            n += 1;
            const ext = std.fs.path.extension(app.workspace.current().path orelse "");
            const e = if (ext.len > 1) ext[1..@min(ext.len, ext_buf.len + 1)] else "";
            @memcpy(ext_buf[0..e.len], e);
            app.focus_pairs = .{ .{ "mode", "full" }, .{ "extension", ext_buf[0..e.len] } };
            buf[n] = .{ .name = "Editor", .pairs = &app.focus_pairs };
            n += 1;
        },
        .buffer_search => {
            buf[n] = .{ .name = "Pane" };
            n += 1;
            buf[n] = .{ .name = "BufferSearchBar", .flags = if (app.replace_focused) &.{"in_replace"} else &.{} };
            n += 1;
            buf[n] = .{ .name = "Editor", .pairs = single_line };
            n += 1;
        },
        .project_edit => {
            buf[n] = .{ .name = "ProjectPanel", .flags = &.{"editing"} };
            n += 1;
            buf[n] = .{ .name = "Editor", .pairs = single_line };
            n += 1;
        },
        .project_panel => {
            buf[n] = .{ .name = "ProjectPanel", .flags = &.{"not_editing"} };
            n += 1;
        },
        .picker => {
            buf[n] = .{ .name = app.modal.picker.kind.contextName() };
            n += 1;
            buf[n] = .{ .name = "Picker" };
            n += 1;
            buf[n] = .{ .name = "Editor", .pairs = single_line };
            n += 1;
        },
        .go_to_line => {
            buf[n] = .{ .name = "GoToLine" };
            n += 1;
            buf[n] = .{ .name = "Editor", .pairs = single_line };
            n += 1;
        },
        .prompt => {
            buf[n] = .{ .name = "Prompt" };
            n += 1;
        },
        .context_menu => {
            buf[n] = .{ .name = "menu" };
            n += 1;
        },
        .onboarding => {
            buf[n] = .{ .name = "Pane" };
            n += 1;
            // Zed's Onboarding key context also adds the `menu` identifier.
            const kind = onboarding.activeKind(app) orelse .onboarding;
            buf[n] = .{ .name = kind.context(), .flags = if (kind == .onboarding) &.{"menu"} else &.{} };
            n += 1;
        },
        .keymap_editor => {
            buf[n] = .{ .name = "Pane" };
            n += 1;
            buf[n] = .{ .name = "KeymapEditor" };
            n += 1;
            buf[n] = .{ .name = "Editor", .pairs = single_line };
            n += 1;
        },
        .settings => {
            buf[n] = .{ .name = "SettingsWindow" };
            n += 1;
        },
        .path_dialog => {},
    }
    return buf[0..n];
}

fn isEditor(c: Command) bool {
    return std.mem.startsWith(u8, @tagName(c), "editor::");
}
fn isMenu(c: Command) bool {
    return std.mem.startsWith(u8, @tagName(c), "menu::");
}

/// Editor actions a single-line input understands.
fn lineInputCommand(c: Command) bool {
    return switch (c) {
        .@"editor::Backspace", .@"editor::Delete", .@"editor::MoveLeft", .@"editor::MoveRight", .@"editor::SelectLeft", .@"editor::SelectRight", .@"editor::MoveToPreviousWordStart", .@"editor::MoveToNextWordEnd", .@"editor::SelectToPreviousWordStart", .@"editor::SelectToNextWordEnd", .@"editor::MoveToPreviousSubwordStart", .@"editor::MoveToNextSubwordEnd", .@"editor::MoveToBeginningOfLine", .@"editor::MoveToEndOfLine", .@"editor::SelectToBeginningOfLine", .@"editor::SelectToEndOfLine", .@"editor::MoveToBeginning", .@"editor::MoveToEnd", .@"editor::SelectAll", .@"editor::DeleteToPreviousWordStart", .@"editor::DeleteToNextWordEnd", .@"editor::DeleteToPreviousSubwordStart", .@"editor::DeleteToNextSubwordEnd", .@"editor::DeleteToBeginningOfLine", .@"editor::Paste", .@"editor::Copy", .@"editor::Cut" => true,
        else => false,
    };
}

pub fn available(app: *App, c: Command) bool {
    const f = focus(app);
    if (f == .settings or f == .path_dialog) return false;
    if (isEditor(c)) return switch (f) {
        .editor => if (app.workspace.current().large == null) true else switch (c) {
            .@"editor::MoveToBeginning", .@"editor::MoveToEnd", .@"editor::SelectToBeginning", .@"editor::SelectToEnd", .@"editor::SelectAll", .@"editor::Copy", .@"editor::Cancel", .@"editor::MoveUp", .@"editor::LineUp", .@"editor::MoveDown", .@"editor::LineDown", .@"editor::MovePageUp", .@"editor::PageUp", .@"editor::MovePageDown", .@"editor::PageDown", .@"editor::MoveToBeginningOfLine", .@"editor::SelectToBeginningOfLine", .@"editor::MoveToEndOfLine", .@"editor::SelectToEndOfLine", .@"editor::MoveLeft", .@"editor::MoveRight", .@"editor::SelectLeft", .@"editor::SelectRight" => true,
            else => false,
        },
        .project_edit, .picker, .go_to_line, .keymap_editor, .buffer_search => lineInputCommand(c),
        else => false,
    };
    if (isMenu(c)) return switch (f) {
        .picker => c != .@"menu::SelectChild" and c != .@"menu::SelectParent" and
            (c != .@"menu::SecondaryConfirm" or app.modal.picker.kind == .recent_projects),
        .keymap_editor => c != .@"menu::SecondaryConfirm" and c != .@"menu::SelectChild" and c != .@"menu::SelectParent",
        .prompt => c != .@"menu::SelectChild" and c != .@"menu::SelectParent",
        .context_menu => true,
        .project_edit, .go_to_line => c == .@"menu::Confirm" or c == .@"menu::Cancel",
        .project_panel => c == .@"menu::SelectNext" or c == .@"menu::SelectPrevious" or c == .@"menu::Cancel" or c == .@"menu::Confirm" or c == .@"menu::SelectFirst" or c == .@"menu::SelectLast",
        else => false,
    };
    const pane_context = f == .workspace or f == .editor or f == .buffer_search or f == .project_panel or f == .onboarding;
    return switch (c) {
        .@"workspace::ActivatePane", .@"workspace::ActivatePaneLeft", .@"workspace::ActivatePaneRight", .@"workspace::ActivatePaneUp", .@"workspace::ActivatePaneDown", .@"workspace::ToggleZoom", .@"pane::SplitLeft", .@"pane::SplitRight", .@"pane::SplitUp", .@"pane::SplitDown" => pane_context,
        .@"pane::SplitAndMoveLeft", .@"pane::SplitAndMoveRight", .@"pane::SplitAndMoveUp", .@"pane::SplitAndMoveDown", .@"workspace::MoveItemToPane", .@"workspace::MoveItemToPaneInDirection" => pane_context and app.workspace.currentOrNull() != null,
        .@"pane::UnpinAllTabs" => pane_context and app.panePinnedCount() > 0,
        .@"pane::TogglePinTab" => pane_context and app.workspace.currentOrNull() != null,
        .@"pane::GoBack" => pane_context and app.workspace.canNavigate(true),
        .@"pane::GoForward" => pane_context and app.workspace.canNavigate(false),
        .@"pane::ReopenClosedItem" => pane_context and app.workspace.canReopenClosed(),
        .@"buffer_search::Deploy", .@"buffer_search::DeployReplace" => f == .editor or f == .buffer_search,
        .@"search::ToggleReplace", .@"search::ToggleCaseSensitive" => f == .buffer_search,
        .@"search::ReplaceNext" => f == .buffer_search and app.replace_open and !app.docPreview() and app.workspace.currentOrNull() != null and app.workspace.current().large == null,
        .@"buffer_search::Dismiss", .@"search::FocusSearch" => f == .buffer_search,
        .@"search::SelectNextMatch", .@"search::SelectPreviousMatch" => f == .editor or f == .buffer_search,
        .@"project_panel::NewFile", .@"project_panel::NewDirectory" => f == .project_panel,
        .@"project_panel::CollapseSelectedEntry", .@"project_panel::ExpandSelectedEntry", .@"project_panel::CollapseAllEntries", .@"project_panel::Open" => f == .project_panel,
        .@"go_to_line::Toggle" => f == .editor or f == .go_to_line,
        .@"onboarding::Finish" => onboarding.activeKind(app) == .onboarding,
        .@"pane::ActivateItem", .@"pane::ActivateLastItem", .@"pane::ActivateNextItem", .@"pane::ActivatePreviousItem", .@"pane::CloseActiveItem", .@"pane::CloseAllItems", .@"pane::CloseCleanItems", .@"pane::CloseOtherItems", .@"pane::CloseItemsToTheLeft", .@"pane::CloseItemsToTheRight" => f == .editor or f == .project_panel or f == .keymap_editor or f == .onboarding,
        else => true,
    };
}

fn argInt(arg: ?std.json.Value) ?usize {
    const v = arg orelse return null;
    return switch (v) {
        .integer => |i| if (i >= 0) @intCast(i) else null,
        else => null,
    };
}
fn argBool(arg: ?std.json.Value, key: []const u8, default: bool) bool {
    const v = arg orelse return default;
    if (v != .object) return default;
    const b = v.object.get(key) orelse return default;
    return if (b == .bool) b.bool else default;
}

/// Runs a command. `arg` is the Zed action argument from the binding, if any.
pub fn run(app: *App, c: Command, arg: ?std.json.Value) anyerror!void {
    if (lineInput(app)) |input| if (isEditor(c)) return runLineInput(app, input, c);
    const doc = app.workspace.currentOrNull();
    if (doc != null and doc.?.large != null and isEditor(c)) {
        const l = &doc.?.large.?;
        const page: i64 = @intCast(app.pageLines());
        switch (c) {
            .@"editor::MoveToBeginning" => l.move(0, false),
            .@"editor::MoveToEnd" => l.move(l.size, false),
            .@"editor::SelectToBeginning" => l.move(0, true),
            .@"editor::SelectToEnd" => l.move(l.size, true),
            .@"editor::SelectAll" => l.selectAll(),
            .@"editor::Copy" => try l.copy(),
            .@"editor::Cancel" => l.move(l.offset, false),
            .@"editor::SelectUp" => try l.selectLines(-1),
            .@"editor::SelectDown" => try l.selectLines(1),
            .@"editor::MoveUp", .@"editor::LineUp" => try l.moveLines(-1),
            .@"editor::MoveDown", .@"editor::LineDown" => try l.moveLines(1),
            .@"editor::MovePageUp", .@"editor::PageUp" => try l.moveLines(-page),
            .@"editor::MovePageDown", .@"editor::PageDown" => try l.moveLines(page),
            .@"editor::MoveToBeginningOfLine", .@"editor::SelectToBeginningOfLine" => try l.moveBoundary(.start, c == .@"editor::SelectToBeginningOfLine"),
            .@"editor::MoveToEndOfLine", .@"editor::SelectToEndOfLine" => try l.moveBoundary(.end, c == .@"editor::SelectToEndOfLine"),
            .@"editor::MoveLeft" => try l.moveByte(-1, false),
            .@"editor::MoveRight" => try l.moveByte(1, false),
            .@"editor::SelectLeft" => try l.moveByte(-1, true),
            .@"editor::SelectRight" => try l.moveByte(1, true),
            else => return error.UnsupportedLargeFileCommand,
        }
        return;
    }
    if (doc != null and doc.?.large != null and c == .@"workspace::SaveAs") return error.ReadOnlyLargeFile;
    const page: i32 = @intCast(app.pageLines());
    switch (c) {
        .@"buffer_search::Deploy", .@"search::FocusSearch" => {
            app.search_open = true;
            app.search_focused = true;
            app.replace_focused = false;
            app.panel_focus = false;
            app.search_input.selectAll();
            try app.updateSearch(false);
        },
        .@"buffer_search::DeployReplace" => {
            app.search_open = true;
            app.replace_open = true;
            app.replace_focused = false;
            app.search_focused = true;
            app.panel_focus = false;
            app.search_input.selectAll();
            try app.updateSearch(false);
        },
        .@"search::ToggleReplace" => {
            app.replace_open = !app.replace_open;
            app.replace_focused = false;
        },
        .@"search::ToggleCaseSensitive" => {
            app.search_case_sensitive = !app.search_case_sensitive;
            try app.updateSearch(true);
        },
        .@"search::ReplaceNext" => try app.searchReplace(),
        .@"buffer_search::Dismiss" => {
            app.search_open = false;
            app.search_focused = false;
        },
        .@"search::SelectNextMatch" => try app.searchSelect(.next),
        .@"search::SelectPreviousMatch" => try app.searchSelect(.previous),
        .@"workspace::Save" => {
            if (doc == null) return;
            if (doc.?.path == null) return wa.saveAs(app, false, false);
            try app.workspace.save(null);
            app.notice("Saved {s}", .{doc.?.path.?});
        },
        .@"workspace::SaveAs" => if (doc != null) {
            try wa.saveAs(app, false, false);
        },
        .@"workspace::SaveAll" => {
            const active = app.workspace.active;
            defer app.workspace.active = active;
            var skipped: usize = 0;
            for (app.workspace.documents.items, 0..) |*d, i| if (d.dirty()) {
                if (d.path == null) {
                    skipped += 1;
                    continue;
                }
                app.workspace.active = i;
                try app.workspace.save(null);
            };
            if (skipped > 0) app.notice("Saved all; {d} untitled document(s) need Save As", .{skipped}) else app.notice("Saved all", .{});
        },
        .@"workspace::NewFile" => {
            onboarding.deactivate(app);
            try app.workspace.newDocument();
            app.panel_focus = false;
            app.keymap_editor_open = false;
        },
        .@"workspace::OpenFiles" => try wa.openFiles(app),
        // "Open Folder..." on Linux; the in-window fallback dialog accepts both.
        .@"workspace::Open" => try wa.openFolder(app),
        .@"workspace::ToggleLeftDock" => {
            app.panel_open = !app.panel_open;
            app.panel_focus = false;
        },
        .@"workspace::NewWindow" => try @import("../workspace_windows.zig").Session.newWindow(app, null),
        .@"workspace::ActivateNextWindow" => @import("../workspace_windows.zig").Session.activateOther(app, true),
        .@"workspace::ActivatePreviousWindow" => @import("../workspace_windows.zig").Session.activateOther(app, false),
        .@"workspace::CloseWindow" => try @import("../workspace_windows.zig").Session.closeWindow(app),
        .@"zed::Quit" => try @import("../workspace_windows.zig").Session.requestQuit(app),
        .@"zed::OpenSettings" => @import("../views/settings_dialog.zig").open(app),
        .@"zed::OpenSettingsFile" => try app.openConfigFile("settings.json"),
        .@"zed::OpenKeymap" => try app.openKeymapEditor(),
        .@"zed::OpenOnboarding" => onboarding.openOnboarding(app),
        .@"zed::ShowWelcome" => onboarding.showWelcome(app),
        .@"onboarding::Finish" => onboarding.finish(app),
        .@"zed::OpenKeymapFile" => try app.openConfigFile("keymap.json"),
        .@"zed::IncreaseBufferFontSize", .@"zed::DecreaseBufferFontSize", .@"zed::ResetBufferFontSize" => {
            const current = app.settings.font_size;
            const next: u32 = switch (c) {
                .@"zed::IncreaseBufferFontSize" => @min(40, current + 1),
                .@"zed::DecreaseBufferFontSize" => @max(10, current - 1),
                else => app.saved_font_size,
            };
            if (next == current) return;
            try app.renderer.setMonoSize(next);
            // Keep the line-height ratio so text doesn't crowd.
            app.settings.line_height = @max(next, (app.settings.line_height * next + current / 2) / current);
            app.settings.font_size = next;
            if (argBool(arg, "persist", false)) try app.saveAndApplySettings();
        },
        .@"zed::ToggleFullScreen" => app.window.toggle_fullscreen(),
        .@"zid::ToggleDatabase" => {
            if (app.database.open) app.database.cancel(app.io);
            app.database.open = !app.database.open;
        },
        .@"zid::ReloadConfiguration" => {
            try app.reloadConfig();
            app.notice("Configuration reloaded", .{});
        },
        .@"file_finder::Toggle" => try app.togglePicker(.file_finder),
        .@"command_palette::Toggle" => try app.togglePicker(.command_palette),
        .@"projects::OpenRecent" => {
            try app.togglePicker(.recent_projects);
            if (app.modal == .picker) if (arg) |value| {
                if (value == .object) if (value.object.get("create_new_window")) |field| {
                    if (field == .bool) app.modal.picker.open_in_new_window = field.bool;
                };
            };
        },
        .@"tab_switcher::Toggle" => try app.togglePicker(.tab_switcher),
        .@"go_to_line::Toggle" => app.toggleGoToLine(),
        .@"project_panel::ToggleFocus" => {
            if (app.panel_focus) {
                app.panel_focus = false;
            } else {
                app.panel_open = true;
                app.panel_focus = true;
                app.keymap_editor_open = false;
            }
        },
        .@"pane::CloseActiveItem" => {
            if (app.keymap_editor_open) {
                app.keymap_editor_open = false;
                return;
            }
            if (onboarding.isActive(app)) {
                onboarding.close(app);
                return;
            }
            if (doc == null) return;
            if (!argBool(arg, "close_pinned", false) and app.tabPinned(app.workspace.active)) return app.activateUnpinnedTab();
            try wa.closeItem(app, app.workspace.active);
        },
        .@"pane::TogglePinTab" => if (doc != null) app.togglePinTab(app.workspace.active),
        .@"pane::UnpinAllTabs" => if (app.pane_views.pane(app.pane_views.active)) |pane| {
            for (pane.views.items[0..pane.pinnedCount()]) |*view| view.pinned = false;
        },
        .@"pane::CloseAllItems" => try wa.closeTabs(app, .all, app.workspace.active, argBool(arg, "close_pinned", false)),
        .@"pane::CloseCleanItems" => try wa.closeTabs(app, .clean, app.workspace.active, argBool(arg, "close_pinned", false)),
        .@"pane::CloseOtherItems" => try wa.closeTabs(app, .others, app.workspace.active, argBool(arg, "close_pinned", false)),
        .@"pane::CloseItemsToTheLeft" => try wa.closeTabs(app, .left, app.workspace.active, argBool(arg, "close_pinned", false)),
        .@"pane::CloseItemsToTheRight" => try wa.closeTabs(app, .right, app.workspace.active, argBool(arg, "close_pinned", false)),
        .@"pane::ActivateNextItem", .@"pane::ActivatePreviousItem" => {
            const count = app.paneTabCount();
            if (count != 0) {
                const step: usize = if (c == .@"pane::ActivateNextItem") 1 else count - 1;
                if (app.paneTabIndex((app.paneActiveSlot() + step) % count)) |i| try app.selectPaneTab(i);
            }
        },
        .@"pane::ActivateItem" => if (argInt(arg)) |slot| {
            if (app.paneTabIndex(slot)) |index| try app.selectPaneTab(index);
        },
        .@"pane::ActivateLastItem" => if (app.paneTabIndex(app.paneTabCount() -| 1)) |index| try app.selectPaneTab(index),
        .@"pane::SplitAndMoveLeft" => try app.moveActiveToSplit(.left),
        .@"pane::SplitAndMoveRight" => try app.moveActiveToSplit(.right),
        .@"pane::SplitAndMoveUp" => try app.moveActiveToSplit(.up),
        .@"pane::SplitAndMoveDown" => try app.moveActiveToSplit(.down),
        .@"workspace::MoveItemToPane" => {
            const value = if (arg) |args| if (args == .object) args.object.get("destination") else null else null;
            try app.moveActiveToPaneIndex(argInt(value) orelse 1, argBool(arg, "clone", false), argBool(arg, "focus", true));
        },
        .@"workspace::MoveItemToPaneInDirection" => {
            const value = if (arg) |args| if (args == .object) args.object.get("direction") else null else null;
            const direction = if (value) |dir| blk: {
                if (dir != .string) return error.InvalidPaneDirection;
                break :blk std.meta.stringToEnum(@import("../pane_tree.zig").Direction, dir.string) orelse return error.InvalidPaneDirection;
            } else .right;
            try app.moveActiveToPaneDirection(direction, argBool(arg, "clone", false), argBool(arg, "focus", true));
        },
        .@"pane::SplitLeft" => try app.splitPane(.left),
        .@"pane::SplitRight" => try app.splitPane(.right),
        .@"pane::SplitUp" => try app.splitPane(.up),
        .@"pane::SplitDown" => try app.splitPane(.down),
        .@"workspace::ActivatePaneLeft" => try app.activatePaneDirection(.left),
        .@"workspace::ActivatePaneRight" => try app.activatePaneDirection(.right),
        .@"workspace::ActivatePaneUp" => try app.activatePaneDirection(.up),
        .@"workspace::ActivatePaneDown" => try app.activatePaneDirection(.down),
        .@"workspace::ActivatePane" => if (argInt(arg)) |index| try app.activatePaneIndex(index),
        .@"workspace::ToggleZoom" => try app.togglePaneZoom(),
        .@"pane::GoBack", .@"pane::GoForward", .@"pane::ReopenClosedItem" => {
            if (c == .@"pane::ReopenClosedItem") {
                if (!app.workspace.canReopenClosed()) return;
                try app.workspace.reopenClosed();
            } else {
                const backwards = c == .@"pane::GoBack";
                if (!app.workspace.canNavigate(backwards)) return;
                try app.workspace.navigate(backwards);
            }
            try app.pane_views.adoptNavigation(app.workspace);
            _ = app.dismissHover();
            app.panel_focus = false;
            app.keymap_editor_open = false;
            onboarding.deactivate(app);
            app.caret_visible = true;
        },
        .@"menu::SelectNext", .@"menu::SelectPrevious", .@"menu::SelectFirst", .@"menu::SelectLast", .@"menu::Confirm", .@"menu::SecondaryConfirm", .@"menu::Cancel", .@"menu::SelectChild", .@"menu::SelectParent" => try app.menuCommand(c),
        .@"project_panel::CollapseSelectedEntry" => try app.collapseOrParentProject(),
        .@"project_panel::ExpandSelectedEntry" => try app.expandOrEnterProject(),
        .@"project_panel::CollapseAllEntries" => {
            for (app.project.entries.items) |*e| if (e.directory) {
                e.collapsed = true;
            };
            try app.project.visible(app.gpa, &app.visible);
            app.panel_row = 0;
        },
        .@"project_panel::Open" => try app.activateProject(),
        .@"project_panel::NewFile" => try @import("../project_edit.zig").begin(app, false),
        .@"project_panel::NewDirectory" => try @import("../project_edit.zig").begin(app, true),
        else => try runEditor(app, doc orelse return, c, arg, page),
    }
    if (focus(app) == .project_panel) app.keepPanelVisible();
}

fn runEditor(app: *App, doc: *zid.Document, c: Command, arg: ?std.json.Value, page: i32) !void {
    const gpa = app.gpa;
    const before = app.workspace.navigationPosition();
    const revision = doc.revision;
    var reveal = true;
    switch (c) {
        .@"editor::Hover" => {
            app.requestHover();
            reveal = false;
        },
        .@"editor::GoToDefinition" => {
            app.requestDefinition();
            reveal = false;
        },
        .@"editor::SaveLocation" => {
            if (before) |origin| app.workspace.recordJump(origin);
            return;
        },
        .@"editor::Cancel" => {
            if (app.dismissHover()) return;
            doc.anchor = doc.cursor;
            reveal = false;
        },
        .@"editor::Backspace" => try doc.backspace(),
        .@"editor::Delete" => try doc.deleteForward(),
        .@"editor::Tab" => {
            const sel = doc.selection();
            if (doc.lineOf(sel.start) != doc.lineOf(sel.end)) {
                try ed.indentLines(doc, gpa, app.settings.tab_size, false);
            } else {
                const row = doc.lineOf(doc.cursor);
                const column = doc.cursor - doc.lineStart(row);
                const count = app.settings.tab_size - column % app.settings.tab_size;
                try doc.insert("                "[0..@min(16, count)]);
            }
        },
        .@"editor::Backtab", .@"editor::Outdent" => try ed.indentLines(doc, gpa, app.settings.tab_size, true),
        .@"editor::Indent" => try ed.indentLines(doc, gpa, app.settings.tab_size, false),
        .@"editor::Newline" => try ed.newlineIndented(doc, gpa),
        .@"editor::NewlineAbove" => try ed.newlineAbove(doc, gpa),
        .@"editor::NewlineBelow" => try ed.newlineBelow(doc, gpa),
        .@"editor::Copy", .@"editor::Cut" => {
            const range = ed.clipboardRange(doc);
            if (range.start == range.end) return;
            const text = try gpa.allocSentinel(u8, range.end - range.start, 0);
            defer gpa.free(text);
            doc.buffer.copy(range.start, text);
            try app.writeClipboard(text);
            app.clipboard_whole_line = range.whole_line;
            if (c == .@"editor::Cut") {
                try doc.replaceRange(range.start, range.end, "");
                doc.setSelection(range.start, range.start);
            }
        },
        .@"editor::Paste" => {
            const text = try app.readClipboard();
            defer app.gpa.free(text);
            const sel = doc.selection();
            // A whole line copied without a selection pastes above the current line, like Zed.
            if (app.clipboard_whole_line and sel.start == sel.end and std.mem.endsWith(u8, text, "\n")) {
                const at = doc.lineStart(doc.lineOf(doc.cursor));
                const cursor = doc.cursor;
                try doc.replaceRange(at, at, text);
                doc.setSelection(cursor + text.len, cursor + text.len);
            } else try doc.insert(text);
        },
        .@"editor::Undo" => try doc.undo(),
        .@"editor::Redo" => try doc.redo(),
        .@"editor::MoveLeft", .@"editor::SelectLeft" => {
            const extend = c == .@"editor::SelectLeft";
            const sel = doc.selection();
            if (!extend and sel.start != sel.end) doc.move(sel.start, false) else doc.move(doc.buffer.previous(doc.cursor), extend);
        },
        .@"editor::MoveRight", .@"editor::SelectRight" => {
            const extend = c == .@"editor::SelectRight";
            const sel = doc.selection();
            if (!extend and sel.start != sel.end) doc.move(sel.end, false) else doc.move(doc.buffer.next(doc.cursor), extend);
        },
        .@"editor::MoveUp" => doc.moveVertical(-1, false),
        .@"editor::MoveDown" => doc.moveVertical(1, false),
        .@"editor::SelectUp" => doc.moveVertical(-1, true),
        .@"editor::SelectDown" => doc.moveVertical(1, true),
        .@"editor::MovePageUp" => doc.moveVertical(-page, false),
        .@"editor::MovePageDown" => doc.moveVertical(page, false),
        .@"editor::SelectPageUp" => doc.moveVertical(-page, true),
        .@"editor::SelectPageDown" => doc.moveVertical(page, true),
        .@"editor::PageUp", .@"editor::PageDown", .@"editor::LineUp", .@"editor::LineDown" => {
            const delta: i64 = switch (c) {
                .@"editor::PageUp" => -page,
                .@"editor::PageDown" => page,
                .@"editor::LineUp" => -1,
                else => 1,
            };
            doc.scrollBy(@floatFromInt(delta), 0);
            reveal = false;
        },
        .@"editor::MoveToPreviousWordStart", .@"editor::MoveToPreviousSubwordStart" => doc.move(ed.previousWordStart(doc, doc.cursor), false),
        .@"editor::MoveToNextWordEnd", .@"editor::MoveToNextSubwordEnd" => doc.move(ed.nextWordEnd(doc, doc.cursor), false),
        .@"editor::SelectToPreviousWordStart", .@"editor::SelectToPreviousSubwordStart" => doc.move(ed.previousWordStart(doc, doc.cursor), true),
        .@"editor::SelectToNextWordEnd", .@"editor::SelectToNextSubwordEnd" => doc.move(ed.nextWordEnd(doc, doc.cursor), true),
        .@"editor::MoveToBeginningOfLine" => doc.move(ed.smartHome(doc, doc.cursor, argBool(arg, "stop_at_indent", true)), false),
        .@"editor::SelectToBeginningOfLine" => doc.move(ed.smartHome(doc, doc.cursor, argBool(arg, "stop_at_indent", true)), true),
        .@"editor::MoveToEndOfLine" => doc.move(doc.lineEnd(doc.lineOf(doc.cursor)), false),
        .@"editor::SelectToEndOfLine" => doc.move(doc.lineEnd(doc.lineOf(doc.cursor)), true),
        .@"editor::MoveToBeginning" => doc.move(0, false),
        .@"editor::MoveToEnd" => doc.move(doc.buffer.len(), false),
        .@"editor::SelectToBeginning" => doc.move(0, true),
        .@"editor::SelectToEnd" => doc.move(doc.buffer.len(), true),
        .@"editor::SelectAll" => {
            ed.selectAll(doc);
            reveal = false;
        },
        .@"editor::SelectLine" => ed.selectLine(doc),
        .@"editor::DeleteToPreviousWordStart", .@"editor::DeleteToPreviousSubwordStart" => try ed.deleteToPreviousWordStart(doc),
        .@"editor::DeleteToNextWordEnd", .@"editor::DeleteToNextSubwordEnd" => try ed.deleteToNextWordEnd(doc),
        .@"editor::DeleteToBeginningOfLine" => try ed.deleteToLineStart(doc),
        .@"editor::DeleteToEndOfLine" => try ed.deleteToLineEnd(doc),
        .@"editor::DeleteLine" => try ed.deleteLine(doc),
        .@"editor::MoveLineUp" => try ed.moveLines(doc, gpa, false),
        .@"editor::MoveLineDown" => try ed.moveLines(doc, gpa, true),
        .@"editor::DuplicateLineUp" => try ed.duplicateLines(doc, gpa, false),
        .@"editor::DuplicateLineDown" => try ed.duplicateLines(doc, gpa, true),
        .@"editor::ToggleComments" => try ed.toggleComments(doc, gpa, lineComment(doc.path orelse "")),
        .@"editor::JoinLines" => try ed.joinLines(doc, gpa),
        .@"editor::CopyPath" => if (doc.path) |path| {
            try app.writeClipboard(path);
            app.notice("Copied {s}", .{path});
        },
        else => {},
    }
    if (doc.revision == revision) if (before) |origin| app.recordEditorJump(origin);
    if (reveal) try app.revealCursor();
}

fn runLineInput(app: *App, input: *LineInput, c: Command) !void {
    switch (c) {
        .@"editor::Backspace" => input.backspace(),
        .@"editor::Delete" => input.delete(),
        .@"editor::MoveLeft" => input.left(false),
        .@"editor::MoveRight" => input.right(false),
        .@"editor::SelectLeft" => input.left(true),
        .@"editor::SelectRight" => input.right(true),
        .@"editor::MoveToPreviousWordStart", .@"editor::MoveToPreviousSubwordStart" => input.wordLeftMove(false),
        .@"editor::MoveToNextWordEnd", .@"editor::MoveToNextSubwordEnd" => input.wordRightMove(false),
        .@"editor::SelectToPreviousWordStart" => input.wordLeftMove(true),
        .@"editor::SelectToNextWordEnd" => input.wordRightMove(true),
        .@"editor::MoveToBeginningOfLine", .@"editor::MoveToBeginning" => input.home(false),
        .@"editor::MoveToEndOfLine", .@"editor::MoveToEnd" => input.end(false),
        .@"editor::SelectToBeginningOfLine" => input.home(true),
        .@"editor::SelectToEndOfLine" => input.end(true),
        .@"editor::SelectAll" => input.selectAll(),
        .@"editor::DeleteToPreviousWordStart", .@"editor::DeleteToPreviousSubwordStart" => input.deleteWordLeft(),
        .@"editor::DeleteToNextWordEnd", .@"editor::DeleteToNextSubwordEnd" => input.deleteWordRight(),
        .@"editor::DeleteToBeginningOfLine" => input.deleteToStart(),
        .@"editor::Paste" => {
            const text = try app.readClipboard();
            defer app.gpa.free(text);
            input.insert(text);
        },
        .@"editor::Copy", .@"editor::Cut" => {
            const sel = input.selection();
            if (sel.start == sel.end) return;
            var buf: [257]u8 = undefined;
            @memcpy(buf[0 .. sel.end - sel.start], input.text()[sel.start..sel.end]);
            buf[sel.end - sel.start] = 0;
            try app.writeClipboard(buf[0 .. sel.end - sel.start :0]);
            if (c == .@"editor::Cut") input.insert("");
        },
        else => return,
    }
    try app.lineInputChanged();
}

/// Line-comment prefix for ToggleComments.
pub fn lineComment(path: []const u8) []const u8 {
    return switch (zid.syntax.Language.fromPath(path)) {
        .zig, .c, .cpp, .json => "//",
        .python => "#",
        .sql => "--",
        .markdown, .plain => "",
    };
}

/// Every implemented command, for the command palette.
pub fn all() []const Command {
    return std.enums.values(Command);
}

test "every Zid command name parses back to itself" {
    for (std.enums.values(Command)) |c| try std.testing.expectEqual(c, parse(@tagName(c)).?);
}
