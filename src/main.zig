const std = @import("std");
const zid = @import("zid");
const smoke = @import("platform/smoke.zig");
const logging = @import("core/log.zig");
const zui = @import("zui");
const Session = @import("app/workspace_windows.zig").Session;
const session_state = @import("app/session_state.zig");
const config = @import("app/config.zig");
const png = @import("util/png.zig");
pub const std_options: std.Options = .{ .logFn = logging.logFn, .log_level = .debug };
const App = @import("app/app.zig").App;

pub fn main(init: std.process.Init) !void {
    logging.init(init.gpa, init.io, init.environ_map) catch |err| std.log.warn("Log file unavailable: {s}", .{@errorName(err)});
    defer logging.deinit();
    std.log.info("Zid startup (Zig {s})", .{@import("builtin").zig_version_string});
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var screenshot_path: ?[]const u8 = null;
    var win_w: usize = 1536;
    var win_h: usize = 1095;
    var target_frames: u32 = 3;
    var target_path: ?[]const u8 = null;
    var open_settings: ?usize = null;
    var forced_scale: ?f32 = null;
    var keys: ?[]const u8 = null;
    var show_onboarding = false;
    var show_welcome = false;

    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const s = args[i];
        if (std.mem.eql(u8, s, "--check")) {
            try smoke.check(init.gpa);
            std.log.info("OK: headless Zui, FreeType, HarfBuzz and Zafi integration", .{});
            return;
        } else if (std.mem.eql(u8, s, "--help")) {
            std.debug.print("Zid\n  zid [file-or-directory]  Open editor\n  zid --check              Headless dependency smoke check\n  zid --screenshot <path> [--size WxH] [--frames N] [--settings[=page]] [--onboarding|--welcome] [--scale F] [--keys KEYS]\n\nCtrl+O open · Ctrl+S save · Ctrl+N new · Ctrl+W close · Ctrl+B project panel\n", .{});
            return;
        } else if (std.mem.eql(u8, s, "--screenshot") and i + 1 < args.len) {
            i += 1;
            screenshot_path = args[i];
        } else if (std.mem.eql(u8, s, "--size") and i + 1 < args.len) {
            i += 1;
            var it = std.mem.splitScalar(u8, args[i], 'x');
            win_w = try std.fmt.parseInt(usize, it.next() orelse "1200", 10);
            win_h = try std.fmt.parseInt(usize, it.next() orelse "800", 10);
        } else if (std.mem.eql(u8, s, "--frames") and i + 1 < args.len) {
            i += 1;
            target_frames = try std.fmt.parseInt(u32, args[i], 10);
        } else if (std.mem.eql(u8, s, "--keys") and i + 1 < args.len) {
            i += 1;
            keys = args[i];
        } else if (std.mem.eql(u8, s, "--scale") and i + 1 < args.len) {
            i += 1;
            forced_scale = try std.fmt.parseFloat(f32, args[i]);
        } else if (std.mem.eql(u8, s, "--onboarding")) {
            show_onboarding = true;
        } else if (std.mem.eql(u8, s, "--welcome")) {
            show_welcome = true;
        } else if (std.mem.eql(u8, s, "--settings")) {
            open_settings = 0;
        } else if (std.mem.startsWith(u8, s, "--settings=")) {
            open_settings = try std.fmt.parseInt(usize, s["--settings=".len..], 10);
        } else if (std.mem.startsWith(u8, s, "--")) {
            return error.InvalidArguments;
        } else {
            target_path = s;
        }
    }

    const restore = target_path == null and screenshot_path == null and open_settings == null and
        keys == null and !show_welcome and !show_onboarding;
    const startup = if (restore) try startupConfig(init) else config.Settings{ .restore_on_startup = .empty_tab };
    const mode = startup.restore_on_startup;
    const data_dir = if (screenshot_path == null) try @import("app/recent_projects.zig").defaultDir(init.gpa, init.environ_map) else null;
    defer if (data_dir) |dir| init.gpa.free(dir);
    const session_lock = if (data_dir) |dir| session_state.acquire(init.gpa, init.io, dir) catch |err| blk: {
        std.log.warn("Opening workspace session lock: {s}", .{@errorName(err)});
        break :blk null;
    } else null;
    defer if (session_lock) |lock| lock.close(init.io);
    var persistence_enabled = session_lock != null;
    const stored = if (persistence_enabled) session_state.load(init.gpa, init.io, data_dir.?) catch |err| blk: {
        std.log.warn("Reading workspace session: {s}", .{@errorName(err)});
        persistence_enabled = false;
        break :blk null;
    } else null;
    defer if (stored) |saved| saved.deinit();
    const previous = if (stored) |saved| saved.value else session_state.State{ .windows = &.{} };
    const restoring_saved = restore and (mode == .last_session or mode == .last_workspace);
    const primary = if (restoring_saved) selectWorkspace(init.io, previous, mode) else null;
    for (previous.windows, 0..) |record, index| {
        if (!session_state.hasRecovery(record)) continue;
        const claimed = primary != null and (index == primary or
            (mode == .last_session and availableWorkspace(init.io, record)));
        if (!claimed) persistence_enabled = false;
    }
    const primary_record = if (primary) |index| previous.windows[index] else null;

    const cwd = try std.process.currentPathAlloc(init.io, init.gpa);
    defer init.gpa.free(cwd);
    const path = try std.fs.path.resolve(init.gpa, &.{ cwd, target_path orelse if (primary_record) |record| record.root else "." });
    defer init.gpa.free(path);
    const stat = try std.Io.Dir.cwd().statFile(init.io, path, .{});
    var workspace = try zid.Workspace.init(init.gpa, init.io, if (stat.kind == .directory) path else std.fs.path.dirname(path) orelse cwd);
    defer workspace.deinit();
    try workspace.scan();
    var restored_ids: session_state.TabMap = @splat(null);
    if (primary_record) |record| {
        if (!try session_state.restoreTabsMapped(&workspace, record, startup.restore_unsaved_buffers, &restored_ids)) persistence_enabled = false;
    } else if (stat.kind == .file) {
        try workspace.open(path);
    } else if (stat.kind != .directory) {
        return error.NotRegularFile;
    } else if (restore and mode != .launchpad) {
        try workspace.newDocument();
    }
    var app = try App.initWithOptions(init.gpa, init.io, &workspace, init.environ_map, screenshot_path != null);
    defer app.deinit();
    if (primary_record) |record| app.restorePaneLayout(record, &restored_ids);

    if (win_w == 0 or win_h == 0 or win_w > 8192 or win_h > 8192 or target_frames == 0) return error.InvalidArguments;
    if (forced_scale) |scale| if (!std.math.isFinite(scale) or scale <= 0 or scale > 8) return error.InvalidArguments;
    app.forced_scale = forced_scale;
    var launch: Launch = .{
        .app = &app,
        .w = @floatFromInt(win_w),
        .h = @floatFromInt(win_h),
        .screenshot = screenshot_path,
        .frames = target_frames,
        .keys = keys,
        .settings = open_settings,
        .onboarding = show_onboarding,
        .welcome = show_welcome,
        .previous = previous,
        .primary = primary,
        .restore_all = mode == .last_session,
    };
    const ui = if (app.headless) zui.Application.headless() else zui.Application.with_allocator(init.gpa);
    var session: Session = .{ .allocator = init.gpa, .env = init.environ_map, .persistence_enabled = persistence_enabled };
    defer session.deinit();
    session.install(ui.app);
    ui.app.set_global(LaunchContext{ .launch = &launch });
    ui.with_quit_mode(.explicit).run(Launch.start);
    return launch.result;
}

fn startupConfig(init: std.process.Init) !config.Settings {
    const dir = try config.configDir(init.gpa, init.environ_map);
    defer init.gpa.free(dir);
    return config.loadSettings(init.gpa, init.io, dir) catch .{};
}

fn availableWorkspace(io: std.Io, record: session_state.Window) bool {
    if (!session_state.validPath(record.root)) return false;
    const stat = std.Io.Dir.cwd().statFile(io, record.root, .{}) catch return false;
    return stat.kind == .directory;
}

fn selectWorkspace(io: std.Io, previous: session_state.State, mode: config.RestoreOnStartup) ?usize {
    if (mode == .last_workspace) {
        if (previous.active_window) |index| {
            if (index < previous.windows.len and availableWorkspace(io, previous.windows[index])) return index;
        }
        var index = previous.windows.len;
        while (index > 0) {
            index -= 1;
            if (availableWorkspace(io, previous.windows[index])) return index;
        }
        return null;
    }
    for (previous.windows, 0..) |record, index| {
        if (availableWorkspace(io, record)) return index;
    }
    return null;
}

const LaunchContext = struct { launch: *Launch };

const Launch = struct {
    app: *App,
    w: f32,
    h: f32,
    screenshot: ?[]const u8,
    frames: u32,
    keys: ?[]const u8,
    settings: ?usize,
    onboarding: bool,
    welcome: bool,
    previous: session_state.State,
    primary: ?usize,
    restore_all: bool,
    result: anyerror!void = {},

    fn start(cx: *zui.App) void {
        const launch = cx.global(LaunchContext).launch;
        launch.run(cx) catch |err| {
            launch.result = err;
            cx.quit();
        };
    }

    fn run(self: *Launch, cx: *zui.App) !void {
        const app = self.app;
        const session = Session.from(cx);
        try session.open(cx, app, self.w, self.h, false, if (self.primary) |index| self.previous.windows[index] else null);
        config.system_appearance = if (app.headless or app.window.appearance().is_dark()) .dark else .light;
        app.reloadConfig() catch |err| app.notice("Configuration: {s}", .{@errorName(err)});
        if (self.settings) |page| {
            try app.runCommand(.@"zed::OpenSettings");
            app.settings_category = page;
        }
        const onboarding = @import("app/views/onboarding.zig");
        if (self.screenshot == null) app.account.restore(app);
        if (self.welcome) onboarding.showWelcome(app) else if (self.onboarding) onboarding.openOnboarding(app) else if (self.screenshot == null and self.primary == null) onboarding.showOnFirstOpen(app);
        if (self.keys) |spec| {
            app.window.draw(cx);
            try @import("app/input/events.zig").simulate(app, spec);
        }
        if (self.screenshot) |path| {
            for (0..self.frames) |_| {
                app.pollAsync();
                app.window.draw(cx);
            }
            const shot = try smoke.readPixels(app.window, app.gpa);
            defer app.gpa.free(shot.data);
            const bytes = try png.encode(app.gpa, shot.w, shot.h, shot.data);
            defer app.gpa.free(bytes);
            try std.Io.Dir.cwd().writeFile(app.io, .{ .sub_path = path, .data = bytes });
            std.log.info("wrote {s} ({d}x{d})", .{ path, shot.w, shot.h });
            return;
        }
        if (self.restore_all and self.primary != null) {
            var active = app.window;
            for (self.previous.windows, 0..) |record, index| {
                if (index == self.primary or !availableWorkspace(app.io, record)) continue;
                const restored_app = session.openRestored(cx, app.io, record, app.settings.restore_unsaved_buffers) catch |err| {
                    if (session_state.hasRecovery(record)) session.persistence_enabled = false;
                    std.log.warn("Skipping restored workspace {s}: {s}", .{ record.root, @errorName(err) });
                    continue;
                };
                if (self.previous.active_window == index) active = restored_app.window;
            }
            active.activate_window();
            Session.windowActivated(active);
        }
        if (!session.persistence_enabled) app.notice("Session recovery unavailable for this launch", .{});
        app.tick();
    }
};
