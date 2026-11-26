//! FreeType/HarfBuzz bridge.
const assets = @import("assets");
const Handle = opaque {};
pub const Position = extern struct { index: u32, x_advance: i32, y_advance: i32, x_offset: i32, y_offset: i32 };
pub const Bitmap = extern struct { pixels: ?[*]const u8, width: c_int, height: c_int, pitch: c_int, left: c_int, top: c_int, gray: c_int };
extern fn zid_font_open([*]const u8, usize, c_uint) ?*Handle;
extern fn zid_font_close(*Handle) void;
extern fn zid_font_space(*Handle) f32;
extern fn zid_font_shape(*Handle, [*]const u8, usize) c_int;
extern fn zid_font_count(*Handle) c_uint;
extern fn zid_font_position(*Handle, c_uint) Position;
extern fn zid_font_bitmap(*Handle, c_uint, *Bitmap) c_int;
pub const Face = struct {
    handle: *Handle,
    pub fn init(pixels: u32) !Face {
        return initBytes(assets.mono, pixels);
    }
    pub fn initBytes(data: []const u8, pixels: u32) !Face {
        return .{ .handle = zid_font_open(data.ptr, data.len, pixels) orelse return error.FontInitializationFailed };
    }
    pub fn deinit(self: Face) void {
        zid_font_close(self.handle);
    }
    pub fn space(self: Face) f32 {
        return zid_font_space(self.handle);
    }
    pub fn shape(self: Face, text: []const u8) !void {
        if (zid_font_shape(self.handle, text.ptr, text.len) == 0) return error.ShapeFailed;
    }
    pub fn count(self: Face) u32 {
        return zid_font_count(self.handle);
    }
    pub fn position(self: Face, i: u32) Position {
        return zid_font_position(self.handle, i);
    }
    pub fn bitmap(self: Face, index: u32) ?Bitmap {
        var result: Bitmap = undefined;
        if (zid_font_bitmap(self.handle, index, &result) == 0) return null;
        return result;
    }
};
