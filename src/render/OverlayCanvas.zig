const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const objc = @import("../platform/objc.zig");
const color = @import("../core/color.zig");

// Rasterizes overlay content into a pre-allocated RGBA buffer via a
// CGBitmapContext (single Metal-backed layer per overlay window). Zero per
// frame heap allocations: the pixel buffer, color space, and bitmap context
// are reused until the screen dimensions or backing scale change.

pub const OverlayCanvas = struct {
    width_points: f64 = 0,
    height_points: f64 = 0,
    scale_factor: f64 = 2.0,
    width_pixels: u32 = 0,
    height_pixels: u32 = 0,
    pixels: []u8 = &.{},
    color_space: c.CGColorSpaceRef = null,
    context: c.CGContextRef = null,
    font: c.CTFontRef = null,
    font_size_points: f64 = 14.0,
    font_name_buffer: [128]u8 = undefined,
    font_name_len: u8 = 0,

    pub fn init(target: *OverlayCanvas, allocator: std.mem.Allocator) !void {
        _ = allocator;
        target.* = .{};
        // No pixel storage yet: resizeIfNeeded maps it from the page allocator
        // on demand. Only the reusable color space is created here.
        target.pixels = &.{};
        target.color_space = c.CGColorSpaceCreateDeviceRGB();
        if (target.color_space == null) {
            return error.ColorSpaceFailed;
        }
    }

    // Drops the bitmap context and its pixel mapping. Freeing page-backed
    // memory unmaps it, so the pixels go back to the OS. The color space and
    // font stay cached for reuse by the next resize.
    pub fn releaseBuffer(target: *OverlayCanvas) void {
        if (target.context != null) {
            c.CGContextRelease(target.context);
            target.context = null;
        }
        std.heap.page_allocator.free(target.pixels);
        target.pixels = &.{};
        target.width_pixels = 0;
        target.height_pixels = 0;
    }

    pub fn deinit(target: *OverlayCanvas, allocator: std.mem.Allocator) void {
        _ = allocator;
        target.releaseBuffer();
        if (target.color_space != null) {
            c.CGColorSpaceRelease(target.color_space);
            target.color_space = null;
        }
        if (target.font != null) {
            c.CFRelease(target.font);
            target.font = null;
        }
    }

    pub fn resizeIfNeeded(
        target: *OverlayCanvas,
        allocator: std.mem.Allocator,
        width_points: f64,
        height_points: f64,
        scale_factor: f64,
    ) !void {
        if (width_points <= 0 or height_points <= 0 or scale_factor <= 0) {
            return error.InvalidSize;
        }
        const new_width_pixels: u32 = @intFromFloat(@ceil(width_points * scale_factor));
        const new_height_pixels: u32 = @intFromFloat(@ceil(height_points * scale_factor));
        const resized = new_width_pixels != target.width_pixels or new_height_pixels != target.height_pixels or
            scale_factor != target.scale_factor;
        if (!resized and target.context != null) {
            return;
        }
        target.width_points = width_points;
        target.height_points = height_points;
        target.scale_factor = scale_factor;
        target.width_pixels = new_width_pixels;
        target.height_pixels = new_height_pixels;

        _ = allocator;
        const raw_byte_count: usize = @as(usize, new_width_pixels) * new_height_pixels * 4;
        // Keep the slice a whole number of pages so it matches the mapping the
        // page allocator creates (and later unmaps).
        const byte_count = std.mem.alignForward(usize, raw_byte_count, std.heap.pageSize());
        if (target.pixels.len != byte_count) {
            const new_pixels = std.heap.page_allocator.realloc(target.pixels, byte_count) catch return error.OutOfMemory;
            target.pixels = new_pixels;
        }
        if (target.context != null) {
            c.CGContextRelease(target.context);
            target.context = null;
        }
        // Premultiplied last alpha, 32-bit bytes.
        const bitmap_info: u32 = 0x0001;
        target.context = c.CGBitmapContextCreate(
            target.pixels.ptr,
            new_width_pixels,
            new_height_pixels,
            8,
            new_width_pixels * 4,
            target.color_space,
            bitmap_info,
        );
        if (target.context == null) {
            return error.ContextFailed;
        }
        // Flip so canvas y grows downward from the top-left (AX convention)
        // and scale the CTM so drawing uses logical points, not pixels.
        c.CGContextTranslateCTM(target.context, 0, @floatFromInt(new_height_pixels));
        c.CGContextScaleCTM(target.context, scale_factor, -scale_factor);
    }

    pub fn setFont(target: *OverlayCanvas, family: ?[]const u8, size_points: f64) void {
        const cached_family = target.font_name_buffer[0..target.font_name_len];
        const same_family = if (family) |family_name|
            family_name.len == cached_family.len and std.mem.eql(u8, family_name, cached_family)
        else
            target.font_name_len == 0;
        if (target.font != null and target.font_size_points == size_points and same_family) {
            return;
        }
        if (target.font != null) {
            c.CFRelease(target.font);
            target.font = null;
        }
        target.font_size_points = size_points;
        var font: c.CTFontRef = null;
        if (family) |family_name| {
            const cf_family = objc.cfStringCreate(family_name);
            defer objc.release(cf_family);
            font = c.CTFontCreateWithName(cf_family, size_points, null);
            target.font_name_len = @intCast(@min(family_name.len, target.font_name_buffer.len));
            @memcpy(target.font_name_buffer[0..target.font_name_len], family_name[0..target.font_name_len]);
        } else {
            font = c.CTFontCreateUIFontForLanguage(0, size_points, null);
            if (font == null) {
                const fallback_name = objc.cfStringCreate("Helvetica");
                defer objc.release(fallback_name);
                font = c.CTFontCreateWithName(fallback_name, size_points, null);
            }
            target.font_name_len = 0;
        }
        target.font = font;
    }

    pub fn clear(target: *OverlayCanvas) void {
        if (target.context != null) {
            // Points, because the CTM now maps logical coordinates to pixels.
            c.CGContextClearRect(target.context, .{
                .origin = .{ .x = 0, .y = 0 },
                .size = .{ .width = target.width_points, .height = target.height_points },
            });
        }
    }

    pub fn createCGImage(target: *OverlayCanvas) c.CGImageRef {
        return c.CGBitmapContextCreateImage(target.context);
    }

    // --- glyph helpers ---

    pub const GlyphRun = struct {
        glyphs: [64]u16 = undefined,
        glyph_count: u32 = 0,
        advances_pt: [64]f64 = undefined,
        total_width_pt: f64 = 0,
        max_advance_pt: f64 = 0,
    };

    pub fn measureText(target: *OverlayCanvas, text: []const u8, letter_spacing_pt: f64, out: *GlyphRun) bool {
        const font = target.font orelse return false;

        var unichars: [64]u16 = undefined;
        var glyphs: [64]u16 = undefined;
        var unichar_count: usize = 0;
        var index: usize = 0;
        while (index < text.len and unichar_count < unichars.len) {
            const len = std.unicode.utf8ByteSequenceLength(text[index]) catch 1;
            if (index + len > text.len) {
                break;
            }
            const codepoint = std.unicode.utf8Decode(text[index .. index + len]) catch break;
            unichars[unichar_count] = @intCast(codepoint);
            unichar_count += 1;
            index += len;
        }
        if (unichar_count == 0) {
            return false;
        }
        if (!c.CTFontGetGlyphsForCharacters(font, &unichars, &glyphs, @intCast(unichar_count))) {
            return false;
        }
        var advances: [64]c.CGSize = undefined;
        _ = c.CTFontGetAdvancesForGlyphs(font, 0, &glyphs, &advances, @intCast(unichar_count));
        var total: f64 = 0;
        var max_advance: f64 = 0;
        var i: usize = 0;
        while (i < unichar_count) : (i += 1) {
            // CoreText already returns advances in points for this font size.
            const advance_pt = advances[i].width;
            out.glyphs[i] = glyphs[i];
            out.advances_pt[i] = advance_pt;
            total += advance_pt;
            if (i + 1 < unichar_count) {
                total += letter_spacing_pt;
            }
            if (advance_pt > max_advance) {
                max_advance = advance_pt;
            }
        }
        out.glyph_count = @intCast(unichar_count);
        out.total_width_pt = total;
        out.max_advance_pt = max_advance;
        return true;
    }

    pub fn drawTextAt(
        target: *OverlayCanvas,
        text: []const u8,
        x_pt: f64,
        y_pt: f64,
        letter_spacing_pt: f64,
        fill: color.RGBA8Color,
    ) void {
        const font = target.font orelse return;

        var run: GlyphRun = undefined;
        if (!target.measureText(text, letter_spacing_pt, &run)) {
            return;
        }
        const ascent = c.CTFontGetAscent(font);
        const baseline_y = y_pt + ascent;
        var positions: [64]c.CGPoint = undefined;
        var cursor = x_pt;
        var i: u32 = 0;
        while (i < run.glyph_count) : (i += 1) {
            positions[i] = .{ .x = cursor, .y = baseline_y };
            cursor += run.advances_pt[i] + letter_spacing_pt;
        }
        const components = fill.toFloatComponents();
        // CTFontDrawGlyphs paints with the context's fill color.
        c.CGContextSetRGBFillColor(target.context, components[0], components[1], components[2], components[3]);
        // Under the Y-flipped CTM, d = -1 keeps glyphs upright. The text
        // matrix also transforms the glyph positions, so ty = 2 * baseline
        // cancels the negation of the baseline y.
        c.CGContextSetTextMatrix(target.context, .{
            .a = 1,
            .b = 0,
            .c = 0,
            .d = -1,
            .tx = 0,
            .ty = 2 * baseline_y,
        });
        c.CTFontDrawGlyphs(font, &run.glyphs, &positions, run.glyph_count, target.context);
    }

    pub fn fillRect(target: *OverlayCanvas, rect: c.CGRect, fill: color.RGBA8Color) void {
        std.debug.assert(target.context != null);
        const components = fill.toFloatComponents();
        c.CGContextSetRGBFillColor(target.context, components[0], components[1], components[2], components[3]);
        c.CGContextFillRect(target.context, rect);
    }

    pub fn strokeRect(target: *OverlayCanvas, rect: c.CGRect, width_pt: f64, stroke: color.RGBA8Color) void {
        if (width_pt <= 0) {
            return;
        }
        std.debug.assert(target.context != null);
        const components = stroke.toFloatComponents();
        c.CGContextSetRGBStrokeColor(target.context, components[0], components[1], components[2], components[3]);
        c.CGContextSetLineWidth(target.context, width_pt);
        c.CGContextStrokeRect(target.context, rect);
    }

    pub fn fillEllipse(target: *OverlayCanvas, rect: c.CGRect, fill: color.RGBA8Color) void {
        std.debug.assert(target.context != null);
        const components = fill.toFloatComponents();
        c.CGContextSetRGBFillColor(target.context, components[0], components[1], components[2], components[3]);
        c.CGContextFillEllipseInRect(target.context, rect);
    }

    pub fn strokeEllipse(target: *OverlayCanvas, rect: c.CGRect, width_pt: f64, stroke: color.RGBA8Color) void {
        if (width_pt <= 0) {
            return;
        }
        std.debug.assert(target.context != null);
        const components = stroke.toFloatComponents();
        c.CGContextSetRGBStrokeColor(target.context, components[0], components[1], components[2], components[3]);
        c.CGContextSetLineWidth(target.context, width_pt);
        c.CGContextStrokeEllipseInRect(target.context, rect);
    }

    pub fn fillTriangle(target: *OverlayCanvas, points: [3]c.CGPoint, fill: color.RGBA8Color) void {
        std.debug.assert(target.context != null);
        const components = fill.toFloatComponents();
        c.CGContextSetRGBFillColor(target.context, components[0], components[1], components[2], components[3]);
        c.CGContextBeginPath(target.context);
        c.CGContextMoveToPoint(target.context, points[0].x, points[0].y);
        c.CGContextAddLineToPoint(target.context, points[1].x, points[1].y);
        c.CGContextAddLineToPoint(target.context, points[2].x, points[2].y);
        c.CGContextClosePath(target.context);
        c.CGContextFillPath(target.context);
    }

    pub fn fillPathWithCurrentColor(target: *OverlayCanvas, fill: color.RGBA8Color) void {
        std.debug.assert(target.context != null);
        const components = fill.toFloatComponents();
        c.CGContextSetRGBFillColor(target.context, components[0], components[1], components[2], components[3]);
        c.CGContextFillPath(target.context);
    }
};
