const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const objc = @import("../platform/objc.zig");
const color = @import("../core/color.zig");

// One immutable CGImage holding every distinct label glyph in a single row.
//
// Hint labels only use a handful of ASCII letters, so a full-screen RGBA hint
// bitmap can be replaced by one tiny texture shared by every glyph CALayer.
// Each cell is `ceil(advance + 2)` points wide and `ceil(ascent + descent + 2)`
// points tall; the extra point of padding on each side keeps linear filtering
// from bleeding neighbouring glyphs.
//
// The CGImage is the only thing that survives `init`: the CTFont, color space,
// bitmap context and pixel buffer are all released before returning.

pub const GlyphEntry = struct {
    advance_pt: f64 = 0,
    cell_width_pt: f64 = 0,
    u_x: f64 = 0,
    u_width: f64 = 0,
    present: bool = false,
};

pub const GlyphAtlas = struct {
    image: c.CGImageRef = null,
    cell_height_pt: f64 = 0,
    ascent_pt: f64 = 0,
    descent_pt: f64 = 0,
    entries: [128]GlyphEntry = @splat(.{}),

    pub fn init(
        font_family: ?[]const u8,
        font_size_pt: f64,
        foreground: color.RGBA8Color,
        alphabet: []const u8,
        backing_scale: f64,
    ) !GlyphAtlas {
        if (font_size_pt <= 0 or backing_scale <= 0) {
            return error.InvalidMetrics;
        }
        var atlas = GlyphAtlas{};

        const font = try createFont(font_family, font_size_pt);
        defer c.CFRelease(font);

        atlas.ascent_pt = c.CTFontGetAscent(font);
        atlas.descent_pt = c.CTFontGetDescent(font);
        atlas.cell_height_pt = @ceil(atlas.ascent_pt + atlas.descent_pt + 2.0);
        if (atlas.cell_height_pt <= 0) {
            return error.InvalidMetrics;
        }

        // Distinct uppercase ASCII letters in first-occurrence order: the
        // atlas layout must be deterministic for identical label sets.
        var characters: [128]u8 = undefined;
        var character_count: usize = 0;
        var seen: [128]bool = @splat(false);
        for (alphabet) |byte| {
            if (byte >= 128) {
                continue;
            }
            const upper = std.ascii.toUpper(byte);
            if (seen[upper]) {
                continue;
            }
            seen[upper] = true;
            characters[character_count] = upper;
            character_count += 1;
        }

        var total_width_pt: f64 = 0;
        for (characters[0..character_count]) |character| {
            const glyph = glyphForCharacter(font, character) orelse continue;
            var advances = [1]c.CGSize{.{ .width = 0, .height = 0 }};
            _ = c.CTFontGetAdvancesForGlyphs(font, 0, &glyph, &advances, 1);
            const advance_pt = advances[0].width;
            const cell_width_pt = @ceil(advance_pt + 2.0);
            atlas.entries[character] = .{
                .advance_pt = advance_pt,
                .cell_width_pt = cell_width_pt,
                .present = true,
            };
            total_width_pt += cell_width_pt;
        }

        // No drawable glyphs (empty alphabet, or a font without any of the
        // requested characters): a valid but image-less atlas.
        if (total_width_pt <= 0) {
            return atlas;
        }

        const width_px: usize = @intFromFloat(@ceil(total_width_pt * backing_scale));
        const height_px: usize = @intFromFloat(@ceil(atlas.cell_height_pt * backing_scale));
        if (width_px == 0 or height_px == 0) {
            return atlas;
        }

        const pixels = try std.heap.page_allocator.alloc(u8, width_px * height_px * 4);
        defer std.heap.page_allocator.free(pixels);
        @memset(pixels, 0);

        const color_space = c.CGColorSpaceCreateDeviceRGB();
        if (color_space == null) {
            return error.ColorSpaceFailed;
        }
        defer c.CGColorSpaceRelease(color_space);

        // Premultiplied last, 8 bits per component (same layout as the
        // overlay canvas).
        const bitmap_info: u32 = 0x0001;
        const context = c.CGBitmapContextCreate(
            pixels.ptr,
            width_px,
            height_px,
            8,
            width_px * 4,
            color_space,
            bitmap_info,
        );
        if (context == null) {
            return error.ContextFailed;
        }
        defer c.CGContextRelease(context);

        // Plain scale-only CTM: y still points up in the bitmap. Combined
        // with the d = -1 text matrix below, the glyph is flipped twice, so
        // the CGImage (whose row 0 is the top row when displayed) comes out
        // upright.
        c.CGContextScaleCTM(context, backing_scale, backing_scale);

        // Cell height is ascent + descent + 2. In this unflipped space the
        // baseline sits ascent + 1 above the bottom (equivalently descent + 1
        // below the top), leaving one point of padding above the tallest
        // ascent and below the deepest descent. The d = -1 text matrix turns
        // the ascent into -y, so the ink occupies rows [1, ascent + 1].
        const baseline_pt = atlas.ascent_pt + 1.0;
        c.CGContextSetTextMatrix(context, .{
            .a = 1,
            .b = 0,
            .c = 0,
            .d = -1,
            .tx = 0,
            .ty = 2 * baseline_pt,
        });
        const components = foreground.toFloatComponents();
        c.CGContextSetRGBFillColor(context, components[0], components[1], components[2], components[3]);

        const width_pt_f: f64 = @floatFromInt(width_px);
        var cursor_pt: f64 = 0;
        for (characters[0..character_count]) |character| {
            const entry = &atlas.entries[character];
            if (!entry.present) {
                continue;
            }
            const glyph = glyphForCharacter(font, character) orelse continue;
            const position = [1]c.CGPoint{.{ .x = cursor_pt + 1.0, .y = baseline_pt }};
            c.CTFontDrawGlyphs(font, &glyph, &position, 1, context);
            entry.u_x = (cursor_pt * backing_scale) / width_pt_f;
            entry.u_width = (entry.cell_width_pt * backing_scale) / width_pt_f;
            cursor_pt += entry.cell_width_pt;
        }

        const image = c.CGBitmapContextCreateImage(context);
        if (image == null) {
            return error.ImageFailed;
        }
        // The overlay's canvas layer is geometry-flipped (top-left origin), and
        // that flips every descendant's contents vertically. Pre-flip the
        // atlas so glyphs display upright. Ownership of `image` moves into
        // flipImageVertically (released there or on success).
        atlas.image = flipImageVertically(image);
        return atlas;
    }

    pub fn deinit(self: *GlyphAtlas) void {
        if (self.image != null) {
            c.CGImageRelease(self.image);
        }
        self.* = .{};
    }
};

// Returns a vertically mirrored copy of `image` (rows reversed) and releases
// the input on success. Used to compensate for the flipped canvas layer, whose
// coordinate system also flips the contents of descendant layers. On any
// failure the input is returned unchanged.
pub fn flipImageVertically(image: c.CGImageRef) c.CGImageRef {
    if (image == null) {
        return null;
    }
    const width = c.CGImageGetWidth(image);
    const height = c.CGImageGetHeight(image);
    if (width == 0 or height == 0) {
        return image;
    }
    const color_space = c.CGColorSpaceCreateDeviceRGB();
    if (color_space == null) {
        return image;
    }
    defer c.CGColorSpaceRelease(color_space);
    const bytes_per_row = width * 4;
    const pixels = std.heap.page_allocator.alloc(u8, bytes_per_row * height) catch return image;
    defer std.heap.page_allocator.free(pixels);
    @memset(pixels, 0);
    const context = c.CGBitmapContextCreate(
        pixels.ptr,
        width,
        height,
        8,
        bytes_per_row,
        color_space,
        0x0001,
    );
    if (context == null) {
        return image;
    }
    defer c.CGContextRelease(context);
    // Flip the drawing space so the source's rows land reversed: that is the
    // vertical mirror we need (verified against a two-row probe image).
    c.CGContextTranslateCTM(context, 0, @floatFromInt(height));
    c.CGContextScaleCTM(context, 1, -1);
    c.CGContextDrawImage(context, .{
        .origin = .{ .x = 0, .y = 0 },
        .size = .{ .width = @floatFromInt(width), .height = @floatFromInt(height) },
    }, image);
    const flipped = c.CGBitmapContextCreateImage(context);
    if (flipped == null) {
        return image;
    }
    c.CGImageRelease(image);
    return flipped;
}

fn createFont(font_family: ?[]const u8, font_size_pt: f64) !c.CTFontRef {
    var font: c.CTFontRef = null;
    if (font_family) |family| {
        const cf_family = objc.cfStringCreate(family);
        defer objc.release(cf_family);
        font = c.CTFontCreateWithName(cf_family, font_size_pt, null);
    } else {
        font = c.CTFontCreateUIFontForLanguage(0, font_size_pt, null);
        if (font == null) {
            const fallback_name = objc.cfStringCreate("Helvetica");
            defer objc.release(fallback_name);
            font = c.CTFontCreateWithName(fallback_name, font_size_pt, null);
        }
    }
    if (font == null) {
        return error.FontCreationFailed;
    }
    return font;
}

fn glyphForCharacter(font: c.CTFontRef, character: u8) ?[1]u16 {
    const characters = [1]u16{@as(u16, character)};
    var glyphs = [1]u16{0};
    if (!c.CTFontGetGlyphsForCharacters(font, &characters, &glyphs, 1)) {
        return null;
    }
    if (glyphs[0] == 0) {
        return null;
    }
    return glyphs;
}
