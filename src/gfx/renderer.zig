//! Paint Zid views into the Zui scene, retaining the editor font metrics.
const fonts = @import("../platform/font.zig");
const Face = fonts.Face;
const assets = @import("assets");
extern fn zid_svg_alpha([*]const u8, usize, c_int, [*]u8) c_int;
extern fn zid_svg_rgba([*]const u8, usize, c_int, [*]u8) c_int;
const FontStyle = enum(u8) { mono, italic, ui, ui_small, ui_small_italic, headline, headline_medium, ui_xsmall, mono_xsmall };
/// Fixed-size faces beyond the editor and primary UI faces (Zed `LabelSize` /
/// `HeadlineSize` steps). Indexed by `@intFromEnum(style) - first_extra`.
const ExtraFace = struct { style: FontStyle, px: u32, italic: bool = false, mono: bool = false };
const extra_faces = [_]ExtraFace{
    .{ .style = .ui_small_italic, .px = 12, .italic = true }, // LabelSize::Small italic
    .{ .style = .headline, .px = 16 }, // HeadlineSize::Small
    .{ .style = .headline_medium, .px = 18 }, // HeadlineSize::Medium (Headline default)
    .{ .style = .ui_xsmall, .px = 10 }, // LabelSize::XSmall
    .{ .style = .mono_xsmall, .px = 10, .mono = true }, // LabelSize::XSmall with buffer_font
};
const first_extra = @backingInt(FontStyle.ui_small_italic);
comptime {
    for (extra_faces, 0..) |entry, i| if (@backingInt(entry.style) != first_extra + i) @compileError("extra_faces order must follow FontStyle");
}
fn extraBytes(entry: ExtraFace) []const u8 {
    if (entry.mono) return assets.mono;
    if (entry.italic) return if (@hasDecl(assets, "ui_italic")) assets.ui_italic else assets.mono;
    return if (@hasDecl(assets, "ui")) assets.ui else assets.mono;
}
fn initExtras(scale_px: anytype, ctx: anytype) ![extra_faces.len]Face {
    var faces: [extra_faces.len]Face = undefined;
    var made: usize = 0;
    errdefer for (faces[0..made]) |f| f.deinit();
    for (extra_faces, 0..) |entry, i| {
        faces[i] = try Face.initBytes(extraBytes(entry), scale_px(ctx, entry.px));
        made += 1;
    }
    return faces;
}
const std = @import("std");
const zui = @import("zui");
const IRect = @import("../platform/ui.zig").IRect;

pub const ui_font_px = 14;
pub const ui_small_font_px = 12;
pub const ImageId = u32;
const Bounds = zui.Bounds(f32);

fn bounds(x: f32, y: f32, w: f32, h: f32) Bounds {
    return .{ .origin = zui.point(x, y), .size = zui.size(w, h) };
}

fn tint(c: [4]u8) zui.Hsla {
    return zui.color.to_hsla(zui.rgba(@as(u32, c[0]) << 24 | @as(u32, c[1]) << 16 | @as(u32, c[2]) << 8 | c[3]));
}

const GlyphMetrics = struct {
    key: ?u64 = null,
    left: i32 = 0,
    top: i32 = 0,
    width: i32 = 0,
    height: i32 = 0,
};

fn toBgra(pixels: []u8) void {
    var i: usize = 0;
    while (i < pixels.len) : (i += 4) std.mem.swap(u8, &pixels[i], &pixels[i + 2]);
}

const shape_capacity = 160;
const CachedShape = struct {
    key: ?u64 = null,
    font_key: u64 = 0,
    text_len: usize = 0,
    glyph_count: usize = 0,
    advance: f32 = 0,
    text: [shape_capacity]u8 = undefined,
    glyphs: [shape_capacity]fonts.Position = undefined,
};

pub const Renderer = struct {
    allocator: std.mem.Allocator,
    window: ?*zui.Window = null,
    app: ?*zui.App = null,
    metrics: [2048]GlyphMetrics = @splat(.{}),
    shapes: []CachedShape,
    face: Face,
    italic_face: Face,
    ui_face: Face,
    ui_small_face: Face,
    extra: [extra_faces.len]Face,
    mono_size: u32,
    scale: f32 = 1,
    clip: ?IRect = null,
    window_radius: f32 = 0,
    viewport: Bounds = bounds(0, 0, 0, 0),
    degraded: bool = false,
    images: std.AutoHashMapUnmanaged(ImageId, *zui.RenderImage) = .empty,
    next_image: ImageId = 1,
    primitives: usize = 0,
    limit: usize = 32768,

    pub fn initSized(a: std.mem.Allocator, size: u32) !Renderer {
        const face = try Face.init(size);
        errdefer face.deinit();
        const italic_face = try Face.initBytes(if (@hasDecl(assets, "mono_italic")) assets.mono_italic else assets.mono, size);
        errdefer italic_face.deinit();
        const ui_face = try Face.initBytes(if (@hasDecl(assets, "ui")) assets.ui else assets.mono, ui_font_px);
        errdefer ui_face.deinit();
        const ui_small_face = try Face.initBytes(if (@hasDecl(assets, "ui")) assets.ui else assets.mono, ui_small_font_px);
        errdefer ui_small_face.deinit();
        const extra = try initExtras(struct {
            fn f(_: void, logical: u32) u32 {
                return logical;
            }
        }.f, {});
        errdefer for (extra) |f| f.deinit();
        const shapes = try a.alloc(CachedShape, 256);
        for (shapes) |*shape| shape.* = .{};
        return .{ .allocator = a, .shapes = shapes, .face = face, .italic_face = italic_face, .ui_face = ui_face, .ui_small_face = ui_small_face, .extra = extra, .mono_size = size };
    }
    fn px(self: *const Renderer, logical: u32) u32 {
        return @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(logical)) * self.scale))));
    }
    /// Replace the buffer (mono/italic) faces at a new logical size.
    pub fn setMonoSize(self: *Renderer, size: u32) !void {
        const face = try Face.init(self.px(size));
        errdefer face.deinit();
        const italic_face = try Face.initBytes(if (@hasDecl(assets, "mono_italic")) assets.mono_italic else assets.mono, self.px(size));
        self.face.deinit();
        self.italic_face.deinit();
        self.face = face;
        self.italic_face = italic_face;
        self.mono_size = size;
    }
    /// Re-rasterize every face for a new device pixel density (window moved or scale changed).
    pub fn setScale(self: *Renderer, scale: f32) !void {
        if (!std.math.isFinite(scale) or scale <= 0 or scale == self.scale) return;
        const old = self.scale;
        self.scale = scale;
        errdefer self.scale = old;
        const ui_bytes = if (@hasDecl(assets, "ui")) assets.ui else assets.mono;
        const ui_face = try Face.initBytes(ui_bytes, self.px(ui_font_px));
        errdefer ui_face.deinit();
        const ui_small_face = try Face.initBytes(ui_bytes, self.px(ui_small_font_px));
        errdefer ui_small_face.deinit();
        const extra = try initExtras(struct {
            fn f(r: *Renderer, logical: u32) u32 {
                return r.px(logical);
            }
        }.f, self);
        errdefer for (extra) |f| f.deinit();
        try self.setMonoSize(self.mono_size);
        self.ui_face.deinit();
        self.ui_small_face.deinit();
        for (self.extra) |f| f.deinit();
        self.ui_face = ui_face;
        self.ui_small_face = ui_small_face;
        self.extra = extra;
    }
    pub fn deinit(self: *Renderer) void {
        self.allocator.free(self.shapes);
        self.face.deinit();
        self.italic_face.deinit();
        self.ui_face.deinit();
        self.ui_small_face.deinit();
        for (self.extra) |face| face.deinit();
        var images = self.images.valueIterator();
        while (images.next()) |image| image.*.deinit();
        self.images.deinit(self.allocator);
    }

    pub fn begin(self: *Renderer, w: u32, h: u32, scale: f32) !void {
        try self.setScale(scale);
        self.clip = null;
        self.window_radius = 0;
        self.viewport = bounds(0, 0, @floatFromInt(w), @floatFromInt(h));
        self.degraded = false;
        self.primitives = 0;
        self.drawOverlay();
    }

    pub fn roundWindow(self: *Renderer, radius: f32) void {
        self.window_radius = radius;
    }

    pub fn setClip(self: *Renderer, clip: ?IRect) void {
        self.clip = clip;
    }

    fn mask(self: *const Renderer) Bounds {
        const r = self.clip orelse return self.viewport;
        return self.viewport.intersect(bounds(@floatFromInt(r.x), @floatFromInt(r.y), @floatFromInt(r.w), @floatFromInt(r.h)));
    }

    fn accept(self: *Renderer, b: Bounds) bool {
        const visible = self.mask().intersect(b);
        if (self.window == null or visible.size.width <= 0 or visible.size.height <= 0) return false;
        if (self.primitives >= self.limit) {
            self.degraded = true;
            return false;
        }
        self.primitives += 1;
        return true;
    }

    pub fn rect(self: *Renderer, x: f32, y: f32, w: f32, h: f32, color: [4]u8) !void {
        try self.roundRect(x, y, w, h, 0, color);
    }

    pub fn roundRect(self: *Renderer, x: f32, y: f32, w: f32, h: f32, radius: f32, color: [4]u8) !void {
        const b = bounds(x, y, w, h);
        if (color[3] == 0 or !self.accept(b)) return;
        const win = self.window.?;
        const left = x == 0;
        const right = x + w == self.viewport.size.width;
        const top = y == 0;
        const bottom = y + h == self.viewport.size.height;
        const radii: zui.Corners(f32) = .{
            .top_left = if (top and left) @max(radius, self.window_radius) else radius,
            .top_right = if (top and right) @max(radius, self.window_radius) else radius,
            .bottom_left = if (bottom and left) @max(radius, self.window_radius) else radius,
            .bottom_right = if (bottom and right) @max(radius, self.window_radius) else radius,
        };
        const quad = zui.fill(b, tint(color)).with_corner_radii(radii);
        win.with_content_mask(.{ .bounds = self.mask() }, zui.Window.paint_quad, .{quad});
    }

    pub fn roundBox(self: *Renderer, x: f32, y: f32, w: f32, h: f32, radius: f32, fill: [4]u8, border: [4]u8) !void {
        try self.roundRect(x, y, w, h, radius, border);
        try self.roundRect(x + 1, y + 1, w - 2, h - 2, @max(0, radius - 1), fill);
    }
    // Recent text runs overlap heavily between scrolling frames. Retain
    // HarfBuzz's positions and advances by font and exact input bytes.
    fn shapeRun(self: *Renderer, face: Face, font_key: u64, input: []const u8) !?*const CachedShape {
        if (input.len == 0 or input.len > shape_capacity) {
            try face.shape(input);
            return null;
        }
        const key = std.hash.Wyhash.hash(font_key, input);
        const entry = &self.shapes[key % self.shapes.len];
        if (entry.key == key and entry.font_key == font_key and
            std.mem.eql(u8, input, entry.text[0..entry.text_len])) return entry;
        try face.shape(input);
        const count = face.count();
        if (count > shape_capacity) return null;

        entry.key = key;
        entry.font_key = font_key;
        entry.text_len = input.len;
        entry.glyph_count = count;
        entry.advance = 0;
        @memcpy(entry.text[0..input.len], input);
        for (0..count) |index| {
            const position = face.position(@intCast(index));
            entry.glyphs[index] = position;
            entry.advance += @as(f32, @floatFromInt(position.x_advance)) / 64;
        }
        return entry;
    }

    fn drawText(self: *Renderer, style: FontStyle, value: []const u8, x: f32, baseline: f32, color: [4]u8, draw: bool) !f32 {
        const face = switch (style) {
            .mono => self.face,
            .italic => self.italic_face,
            .ui => self.ui_face,
            .ui_small => self.ui_small_face,
            else => self.extra[@backingInt(style) - first_extra],
        };
        const raster_px = self.px(switch (style) {
            .mono, .italic => self.mono_size,
            .ui => ui_font_px,
            .ui_small => ui_small_font_px,
            else => extra_faces[@backingInt(style) - first_extra].px,
        });
        const font_key = (@as(u64, raster_px) << 8) | @backingInt(style);
        const paint = draw and self.window != null;
        const ink = if (paint) tint(color) else undefined;
        // Monochrome glyphs in a run have the same ink and clip. Give the run
        // one ordering layer instead of inserting an overlap bound per glyph.
        const scene = if (paint and value.len >= 12) &self.window.?.next_frame.scene else null;
        if (scene) |layer| try layer.push_layer(self.mask().scale(self.window.?.scale_factor()));
        var layer_open = scene != null;
        errdefer if (layer_open) scene.?.pop_layer() catch {};

        var pen: f32 = 0;
        var off: usize = 0;
        while (off < value.len) {
            if (value[off] == '\t') {
                const tab = face.space() * 4;
                pen = (@floor(pen / tab) + 1) * tab;
                off += 1;
                continue;
            }
            const segment_end = off + (std.mem.indexOfScalar(u8, value[off..], '\t') orelse value.len - off);
            const cached = try self.shapeRun(face, font_key, value[off..segment_end]);
            if (!paint) {
                if (cached) |run| {
                    pen += run.advance;
                    off = segment_end;
                    continue;
                }
            }
            const count = if (cached) |run| run.glyph_count else face.count();
            for (0..count) |i| {
                const p = if (cached) |run| run.glyphs[i] else face.position(@intCast(i));
                if (paint) {
                    const key = std.hash.Wyhash.hash(font_key, std.mem.asBytes(&p.index));
                    const metrics = &self.metrics[key % self.metrics.len];
                    if (metrics.key != key) {
                        metrics.* = .{ .key = key };
                        if (face.bitmap(p.index)) |bitmap| {
                            if (bitmap.gray != 0) metrics.* = .{
                                .key = key,
                                .left = bitmap.left,
                                .top = bitmap.top,
                                .width = bitmap.width,
                                .height = bitmap.height,
                            };
                        }
                    }
                    if (metrics.width > 0 and metrics.height > 0) {
                        var glyph: GlyphRaster = .{ .face = face, .index = p.index };
                        const scale = self.scale;
                        const gx = @round(x * scale + pen + @as(f32, @floatFromInt(p.x_offset)) / 64 + @as(f32, @floatFromInt(metrics.left))) / scale;
                        const gy = @round(baseline * scale - @as(f32, @floatFromInt(p.y_offset)) / 64 - @as(f32, @floatFromInt(metrics.top))) / scale;
                        try self.sprite(.{ .glyph = .{ .id = key, .texture_kind = .monochrome } }, bounds(gx, gy, @as(f32, @floatFromInt(metrics.width)) / scale, @as(f32, @floatFromInt(metrics.height)) / scale), ink, .{ .context = &glyph, .build_fn = GlyphRaster.build });
                    }
                }
                pen += @as(f32, @floatFromInt(p.x_advance)) / 64;
            }
            off = segment_end;
        }
        if (scene) |layer| {
            layer_open = false;
            try layer.pop_layer();
        }
        return pen / self.scale;
    }
    pub fn text(self: *Renderer, value: []const u8, x: f32, baseline: f32, color: [4]u8) !void {
        _ = try self.drawText(.mono, value, x, baseline, color, true);
    }
    pub fn width(self: *Renderer, value: []const u8) f32 {
        return self.drawText(.mono, value, 0, 0, undefined, false) catch 0;
    }
    pub fn textUi(self: *Renderer, value: []const u8, x: f32, baseline: f32, color: [4]u8) !void {
        _ = try self.drawText(.ui, value, x, baseline, color, true);
    }
    pub fn textItalic(self: *Renderer, value: []const u8, x: f32, baseline: f32, color: [4]u8) !void {
        _ = try self.drawText(.italic, value, x, baseline, color, true);
    }
    /// Zed `LabelSize::Small` (12px) UI label.
    pub fn textSmall(self: *Renderer, value: []const u8, x: f32, baseline: f32, color: [4]u8) !void {
        _ = try self.drawText(.ui_small, value, x, baseline, color, true);
    }
    pub fn widthSmall(self: *Renderer, value: []const u8) f32 {
        return self.drawText(.ui_small, value, 0, 0, undefined, false) catch 0;
    }
    /// Zed `LabelSize::Small` italic label (12px IBM Plex Sans Italic).
    pub fn textSmallItalic(self: *Renderer, value: []const u8, x: f32, baseline: f32, color: [4]u8) !void {
        _ = try self.drawText(.ui_small_italic, value, x, baseline, color, true);
    }
    /// Zed `Headline` at `HeadlineSize::Small` (16px).
    pub fn textHeadline(self: *Renderer, value: []const u8, x: f32, baseline: f32, color: [4]u8) !void {
        _ = try self.drawText(.headline, value, x, baseline, color, true);
    }
    /// Zed `Headline` default (`HeadlineSize::Medium`, 18px).
    pub fn textHeadlineMedium(self: *Renderer, value: []const u8, x: f32, baseline: f32, color: [4]u8) !void {
        _ = try self.drawText(.headline_medium, value, x, baseline, color, true);
    }
    pub fn widthHeadlineMedium(self: *Renderer, value: []const u8) f32 {
        return self.drawText(.headline_medium, value, 0, 0, undefined, false) catch 0;
    }
    /// Zed `LabelSize::XSmall` (10px) UI label.
    pub fn textXSmall(self: *Renderer, value: []const u8, x: f32, baseline: f32, color: [4]u8) !void {
        _ = try self.drawText(.ui_xsmall, value, x, baseline, color, true);
    }
    pub fn widthXSmall(self: *Renderer, value: []const u8) f32 {
        return self.drawText(.ui_xsmall, value, 0, 0, undefined, false) catch 0;
    }
    /// Zed `LabelSize::XSmall` label drawn with `buffer_font` (10px Lilex).
    pub fn textMonoXSmall(self: *Renderer, value: []const u8, x: f32, baseline: f32, color: [4]u8) !void {
        _ = try self.drawText(.mono_xsmall, value, x, baseline, color, true);
    }
    pub fn widthMonoXSmall(self: *Renderer, value: []const u8) f32 {
        return self.drawText(.mono_xsmall, value, 0, 0, undefined, false) catch 0;
    }
    pub fn widthHeadline(self: *Renderer, value: []const u8) f32 {
        return self.drawText(.headline, value, 0, 0, undefined, false) catch 0;
    }
    pub fn widthUi(self: *Renderer, value: []const u8) f32 {
        return self.drawText(.ui, value, 0, 0, undefined, false) catch 0;
    }
    /// Set once per frame after begin; pass zero for a maximized window.
    const GlyphRaster = struct {
        face: Face,
        index: u32,

        fn build(ctx: *anyopaque) !?zui.atlas.TileData {
            const self: *GlyphRaster = @ptrCast(@alignCast(ctx));
            const bitmap = self.face.bitmap(self.index) orelse return null;
            const source = bitmap.pixels orelse return null;
            const w: usize = @intCast(bitmap.width);
            const h: usize = @intCast(bitmap.height);
            const pixels = try zui.window.frame_arena().alloc(u8, w * h);
            const pitch: usize = @intCast(@abs(bitmap.pitch));
            for (0..h) |row| {
                const offset = (if (bitmap.pitch < 0) h - 1 - row else row) * pitch;
                @memcpy(pixels[row * w ..][0..w], source[offset..][0..w]);
            }
            return .{ .size = .{ .width = bitmap.width, .height = bitmap.height }, .bytes = pixels };
        }
    };

    fn sprite(self: *Renderer, key: zui.atlas.AtlasKey, b: Bounds, color: zui.Hsla, builder: zui.atlas.TileBuilder) !void {
        if (!self.accept(b)) return;
        const win = self.window.?;
        const tile = (win.sprite_atlas.get_or_insert_with(key, builder) catch |err| {
            if (err == error.OutOfMemory) return err;
            self.degraded = true;
            return;
        }) orelse return;
        const scale = win.scale_factor();
        const mask_value: zui.ContentMask(f32) = .{ .bounds = self.mask().scale(scale) };
        if (key.texture_kind() == .monochrome) {
            try win.next_frame.scene.insert_monochrome_sprite(.{
                .bounds = b.scale(scale),
                .content_mask = mask_value,
                .color = color,
                .tile = tile,
                .transformation = zui.scene.TransformationMatrix.unit(),
            });
        } else {
            try win.next_frame.scene.insert_polychrome_sprite(.{
                .bounds = b.scale(scale),
                .content_mask = mask_value,
                .opacity = color.a,
                .grayscale = .from(false),
                .corner_radii = zui.Corners(f32).all(0),
                .tile = tile,
            });
        }
    }

    pub fn icon(self: *Renderer, svg: []const u8, x: f32, y: f32, size: f32, color: [4]u8) !void {
        try self.drawIcon(svg, x, y, size, color, false);
    }

    pub const largeIcon = icon;

    pub fn colorIcon(self: *Renderer, svg: []const u8, x: f32, y: f32, size: f32, alpha: u8) !void {
        try self.drawIcon(svg, x, y, size, .{ 255, 255, 255, alpha }, true);
    }

    const SvgRaster = struct {
        source: []const u8,
        n: i32,
        colored: bool,
        fn build(ctx: *anyopaque) !?zui.atlas.TileData {
            const self: *SvgRaster = @ptrCast(@alignCast(ctx));
            const raster = if (self.colored) &zid_svg_rgba else &zid_svg_alpha;
            const channels: usize = if (self.colored) 4 else 1;
            const pixels = try zui.window.frame_arena().alloc(u8, @as(usize, @intCast(self.n * self.n)) * channels);
            if (raster(self.source.ptr, self.source.len, self.n, pixels.ptr) == 0) return error.SvgParse;
            if (self.colored) toBgra(pixels);
            return .{ .size = .{ .width = self.n, .height = self.n }, .bytes = pixels };
        }
    };

    fn drawIcon(self: *Renderer, svg: []const u8, x: f32, y: f32, size: f32, color: [4]u8, colored: bool) !void {
        if (self.window == null or size <= 0) return;
        const n: i32 = @intFromFloat(@min(512, @max(1, @round(size * self.scale))));
        var hash = std.hash.Wyhash.init(if (colored) 1 else 0);
        hash.update(svg);
        hash.update(std.mem.asBytes(&n));
        const key: zui.atlas.AtlasKey = if (colored) .{ .image = hash.final() } else .{ .svg = hash.final() };
        var raster: SvgRaster = .{ .source = svg, .n = n, .colored = colored };
        try self.sprite(key, bounds(x, y, size, size), tint(color), .{ .context = &raster, .build_fn = SvgRaster.build });
    }

    pub fn createImage(self: *Renderer, rgba: []const u8, w: u32, h: u32) !ImageId {
        if (w == 0 or h == 0 or w > 8192 or h > 8192 or rgba.len != @as(usize, w) * h * 4) return error.InvalidImage;
        const frames = try self.allocator.alloc(zui.assets.Frame, 1);
        errdefer self.allocator.free(frames);
        const pixels = try self.allocator.dupe(u8, rgba);
        errdefer self.allocator.free(pixels);
        toBgra(pixels);
        frames[0] = .{ .width = w, .height = h, .delay_ms = 0, .pixels = pixels };
        const id = self.next_image;
        try self.images.ensureUnusedCapacity(self.allocator, 1);
        const image = try zui.RenderImage.new(self.allocator, frames);
        self.images.putAssumeCapacity(id, image);
        self.next_image += 1;
        return id;
    }

    pub fn destroyImage(self: *Renderer, id: ImageId) void {
        const entry = self.images.fetchRemove(id) orelse return;
        if (self.app) |app| app.drop_image(entry.value);
        entry.value.deinit();
    }

    pub fn drawImage(self: *Renderer, id: ImageId, x: f32, y: f32, w: f32, h: f32, alpha: u8) !void {
        const image = self.images.get(id) orelse return;
        const b = bounds(x, y, w, h);
        if (!self.accept(b)) return;
        const win = self.window.?;
        win.push_content_mask(.{ .bounds = self.mask() });
        defer win.pop_content_mask();
        win.push_element_opacity(@as(f32, @floatFromInt(alpha)) / 255);
        defer win.pop_element_opacity();
        try win.paint_image(b, b, zui.Corners(f32).all(0), image, 0, false);
    }

    pub fn reserveOverlay(self: *Renderer) void {
        self.limit = 32768 - 4096;
    }

    pub fn drawOverlay(self: *Renderer) void {
        self.limit = 32768;
    }
};
