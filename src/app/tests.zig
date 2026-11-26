test {
    _ = @import("layout.zig");
    _ = @import("pane_tree.zig");
    _ = @import("pane_views.zig");
    _ = @import("config.zig");
    _ = @import("zed_auth.zig");
    _ = @import("settings_document.zig");
    _ = @import("title_info.zig");
    _ = @import("settings_helpers.zig");
    _ = @import("project.zig");
    _ = @import("text_match.zig");
    _ = @import("keymap.zig");
    _ = @import("fuzzy.zig");
    _ = @import("line_input.zig");
    _ = @import("recent_projects.zig");
    _ = @import("session_state.zig");
    _ = @import("lsp.zig");
    _ = @import("theme_assets");
}

test {
    _ = @import("settings_search.zig");
}

test {
    _ = @import("views/geometry.zig");
}
