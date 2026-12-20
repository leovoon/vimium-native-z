const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const objc = @import("../platform/objc.zig");
const color = @import("../core/color.zig");
const geometry = @import("../core/geometry.zig");
const HintElement = @import("../core/AXElement.zig").HintElement;
const HintLabel = @import("../core/HintLabels.zig").HintLabel;
const GlyphAtlas = @import("GlyphAtlas.zig").GlyphAtlas;
const flipImageVertically = @import("GlyphAtlas.zig").flipImageVertically;

// The shared binding declares `color: ?CGColorRef` where CGColorRef is itself
// `?*anyopaque`, a double optional that Zig rejects for the C calling
// convention once referenced. Re-declare the one symbol with the correct ABI
// type instead of touching src/platform/c_bindings.zig.
extern "c" fn CGContextSetShadowWithColor(
    context: c.CGContextRef,
    offset: c.CGSize,
    blur: f64,
    shadow_color: c.CGColorRef,
) void;

// Vector hint rendering: one CALayer tree per hint (optional border, tooltip
// container with a 9-slice shadow, pointer triangle, pill and one glyph layer
// per character) instead of a full-screen RGBA bitmap.
//
// The layout mirrors hint_renderer.zig / FzFindHintsView.swift: the badge is
// centred on the hint point, clamped horizontally into the canvas, placed
// above the anchor unless that would overflow the top, with the triangle
// pointing at the anchor. All shared textures (glyph atlas, triangles, shadow)
// are built once in `attach`; `updateVisibilityAndZOrder` only flips layer
// properties (zero allocations, zero image rebuilds).

pub const HintLayerHandle = struct {
    tooltip_layer: objc.Id = null,
    border_layer: objc.Id = null,
};

pub const HintLayerParams = struct {
    hints: []const HintElement,
    labels: []const HintLabel,
    window_frame_ax: geometry.AXRect,
    canvas_width_pt: f64,
    canvas_height_pt: f64,
    font_family: ?[]const u8,
    font_size_pt: f64,
    letter_spacing_pt: f64,
    triangle_height_pt: f64,
    background: color.RGBA8Color,
    foreground: color.RGBA8Color,
    border: color.RGBA8Color,
    show_borders: bool,
    backing_scale: f64,
};

pub const HintUpdateParams = struct {
    search_query: []const u8,
    is_search_mode: bool,
    z_index_inverted: bool,
    selected_index: i32,
};

pub const SearchBarParams = struct {
    visible: bool,
    query: []const u8,
    letter_spacing_pt: f64,
    font_size_pt: f64,
    canvas_width_pt: f64,
};

pub const HintLayerScene = struct {
    atlas: GlyphAtlas = .{},
    triangle_up_image: c.CGImageRef = null,
    triangle_down_image: c.CGImageRef = null,
    shadow_9slice_image: c.CGImageRef = null,
    bg_color: c.CGColorRef = null,
    border_color: c.CGColorRef = null,
    selected_bg_color: c.CGColorRef = null,
    selected_fg_color: c.CGColorRef = null,
    handles: []HintLayerHandle = &.{},

    // Non-owning views of the caller's (arena-backed) data, needed by the
    // allocation-free update path. They must outlive the scene.
    hints: []const HintElement = &.{},
    labels: []const HintLabel = &.{},
    // Search bar container, owned by the root layer while attached.
    search_bar_layer: objc.Id = null,

    pub fn attach(
        self: *HintLayerScene,
        root_layer: objc.Id,
        arena: std.mem.Allocator,
        params: HintLayerParams,
    ) !void {
        if (root_layer == null) {
            return error.InvalidRootLayer;
        }
        // Idempotent re-attach: drop the previous textures/colors first. The
        // root's old sublayers are cleared below and release theirs.
        self.detach();
        self.hints = params.hints;
        self.labels = params.labels;

        var alphabet_buffer: [128]u8 = undefined;
        var alphabet_len = collectAlphabet(params, &alphabet_buffer).len;
        // The search pill prefixes its text with '/', which is not a label
        // character, so make sure the atlas has that glyph.
        if (std.mem.indexOfScalar(u8, alphabet_buffer[0..alphabet_len], '/') == null and
            alphabet_len < alphabet_buffer.len)
        {
            alphabet_buffer[alphabet_len] = '/';
            alphabet_len += 1;
        }
        const alphabet = alphabet_buffer[0..alphabet_len];
        const hint_count = @min(params.hints.len, params.labels.len);

        objc.beginTransactionDisableActions();
        defer objc.commitAndFlushTransaction();

        clearRoot(root_layer);

        if (hint_count == 0 or alphabet.len == 0) {
            return;
        }

        self.atlas = try GlyphAtlas.init(
            params.font_family,
            params.font_size_pt,
            params.foreground,
            alphabet,
            params.backing_scale,
        );
        errdefer self.detach();

        self.bg_color = objc.createCGColor(params.background);
        self.border_color = objc.createCGColor(params.border);
        self.selected_bg_color = objc.createCGColor(params.foreground);
        self.selected_fg_color = objc.createCGColor(params.background);

        self.triangle_up_image = createTriangleImage(
            params.font_size_pt,
            params.triangle_height_pt,
            params.backing_scale,
            true,
            params.background,
        );
        self.triangle_down_image = createTriangleImage(
            params.font_size_pt,
            params.triangle_height_pt,
            params.backing_scale,
            false,
            params.background,
        );
        // One shadow child per hint would dominate layer memory on pages
        // with thousands of hints; keep the 9-slice shadow for normal counts.
        self.shadow_9slice_image = if (hint_count <= 1000)
            createShadowImage(params.backing_scale)
        else
            null;

        self.handles = try arena.alloc(HintLayerHandle, hint_count);
        for (self.handles) |*handle| {
            handle.* = .{};
        }

        const badge_height = params.font_size_pt + 8.0;
        const padding_x = 4.0;
        const canvas_rect = c.CGRect{
            .origin = .{ .x = 0, .y = 0 },
            .size = .{ .width = params.canvas_width_pt, .height = params.canvas_height_pt },
        };

        var hint_index: usize = 0;
        while (hint_index < hint_count) : (hint_index += 1) {
            const hint = params.hints[hint_index];
            const label_text = params.labels[hint_index].slice();

            if (params.show_borders and params.border.alpha > 0) {
                const border_layer = createLayer();
                if (border_layer != null) {
                    objc.sendVoid1Rect(
                        border_layer,
                        objc.sel("setFrame:"),
                        axRectToCanvasRect(hint.bound, params.window_frame_ax),
                    );
                    objc.sendVoid1F64(border_layer, objc.sel("setCornerRadius:"), 10.0);
                    objc.sendVoid1F64(border_layer, objc.sel("setBorderWidth:"), 1.0);
                    objc.sendVoid1Id(border_layer, objc.sel("setBorderColor:"), self.border_color);
                    objc.sendVoid1F64(
                        border_layer,
                        objc.sel("setZPosition:"),
                        @as(f64, @floatFromInt(hint_index)) - 0.5,
                    );
                    addSublayer(root_layer, border_layer);
                    self.handles[hint_index].border_layer = border_layer;
                }
            }

            const tooltip_layer = createLayer();
            if (tooltip_layer == null) {
                continue;
            }
            // Full-canvas container so every child frame can stay in canvas
            // coordinates; it has no contents of its own.
            objc.sendVoid1Rect(tooltip_layer, objc.sel("setFrame:"), canvas_rect);
            objc.sendVoid1F64(
                tooltip_layer,
                objc.sel("setZPosition:"),
                @as(f64, @floatFromInt(hint_index)),
            );

            const anchor = geometry.axPointToCanvasPoint(hint.hint_point, params.window_frame_ax);
            const text_width_pt = textRunWidth(label_text, &self.atlas, params.letter_spacing_pt);
            var badge_width = text_width_pt + padding_x * 2;
            if (badge_width < params.font_size_pt) {
                badge_width = params.font_size_pt;
            }

            // Clamp the badge horizontally so it stays inside the canvas.
            var badge_left = anchor.x - badge_width / 2;
            if (badge_left < 0) {
                badge_left = 0;
            }
            if (badge_left + badge_width > params.canvas_width_pt) {
                badge_left = params.canvas_width_pt - badge_width;
            }
            if (badge_left < 0) {
                badge_left = 0;
            }

            // Above the anchor unless it would overflow the top (menu bar).
            const fits_above = anchor.y >= badge_height + params.triangle_height_pt;
            const badge_y = if (fits_above)
                anchor.y - params.triangle_height_pt - badge_height
            else
                anchor.y + params.triangle_height_pt;

            const badge_rect = c.CGRect{
                .origin = .{ .x = badge_left, .y = badge_y },
                .size = .{ .width = badge_width, .height = badge_height },
            };

            // 9-slice drop shadow: expanded by 8pt so the baked rounded rect
            // lines up with the pill while the blur can spill outside it.
            const shadow_layer = createLayer();
            if (shadow_layer != null) {
                objc.sendVoid1Rect(shadow_layer, objc.sel("setFrame:"), .{
                    .origin = .{ .x = badge_left - 8.0, .y = badge_y - 8.0 },
                    .size = .{ .width = badge_width + 16.0, .height = badge_height + 16.0 },
                });
                objc.sendVoid1Id(shadow_layer, objc.sel("setContents:"), self.shadow_9slice_image);
                objc.sendVoid1Rect(shadow_layer, objc.sel("setContentsCenter:"), .{
                    .origin = .{ .x = 0.35, .y = 0.35 },
                    .size = .{ .width = 0.30, .height = 0.30 },
                });
                objc.sendVoid1F64(shadow_layer, objc.sel("setContentsScale:"), params.backing_scale);
                objc.sendVoid1F64(shadow_layer, objc.sel("setZPosition:"), -1.0);
                addSublayer(tooltip_layer, shadow_layer);
            }

            // Pill background.
            const pill_layer = createLayer();
            if (pill_layer != null) {
                objc.sendVoid1Rect(pill_layer, objc.sel("setFrame:"), badge_rect);
                objc.sendVoid1F64(pill_layer, objc.sel("setCornerRadius:"), 4.0);
                objc.sendVoid1Id(pill_layer, objc.sel("setBackgroundColor:"), self.bg_color);
                objc.sendVoid1F64(pill_layer, objc.sel("setZPosition:"), 0.0);
                addSublayer(tooltip_layer, pill_layer);
            }

            // Pointer triangle, apex on the anchor.
            const triangle_layer = createLayer();
            if (triangle_layer != null) {
                const triangle_image = if (fits_above)
                    self.triangle_down_image
                else
                    self.triangle_up_image;
                objc.sendVoid1Rect(triangle_layer, objc.sel("setFrame:"), .{
                    .origin = .{
                        .x = anchor.x - params.font_size_pt / 2,
                        .y = if (fits_above) anchor.y - params.triangle_height_pt else anchor.y,
                    },
                    .size = .{ .width = params.font_size_pt, .height = params.triangle_height_pt },
                });
                objc.sendVoid1Id(triangle_layer, objc.sel("setContents:"), triangle_image);
                objc.sendVoid1F64(triangle_layer, objc.sel("setContentsScale:"), params.backing_scale);
                objc.sendVoid1F64(triangle_layer, objc.sel("setZPosition:"), 1.0);
                addSublayer(tooltip_layer, triangle_layer);
            }

            // Label glyphs, one layer per character, positioned with the same
            // centred origin and advance accumulation as hint_renderer.
            const text_x = badge_left + (badge_width - text_width_pt) / 2;
            const text_y = badge_y + (badge_height - params.font_size_pt) / 2 + 1.0;
            if (self.atlas.image != null) {
                var cursor_pt: f64 = 0;
                for (label_text) |byte| {
                    if (byte >= 128) {
                        continue;
                    }
                    const entry = self.atlas.entries[std.ascii.toUpper(byte)];
                    if (!entry.present) {
                        continue;
                    }
                    const glyph_layer = createLayer();
                    if (glyph_layer != null) {
                        // The cell has 1pt of padding around the ink, so shift
                        // the frame by -1 to land the ink exactly on the
                        // hint_renderer pen position.
                        objc.sendVoid1Rect(glyph_layer, objc.sel("setFrame:"), .{
                            .origin = .{ .x = text_x + cursor_pt - 1.0, .y = text_y - 1.0 },
                            .size = .{ .width = entry.cell_width_pt, .height = self.atlas.cell_height_pt },
                        });
                        objc.sendVoid1Id(glyph_layer, objc.sel("setContents:"), self.atlas.image);
                        objc.sendVoid1Rect(glyph_layer, objc.sel("setContentsRect:"), .{
                            .origin = .{ .x = entry.u_x, .y = 0 },
                            .size = .{ .width = entry.u_width, .height = 1 },
                        });
                        objc.sendVoid1F64(glyph_layer, objc.sel("setContentsScale:"), params.backing_scale);
                        objc.sendVoid1F64(glyph_layer, objc.sel("setZPosition:"), 2.0);
                        addSublayer(tooltip_layer, glyph_layer);
                    }
                    cursor_pt += entry.advance_pt + params.letter_spacing_pt;
                }
            }

            addSublayer(root_layer, tooltip_layer);
            self.handles[hint_index].tooltip_layer = tooltip_layer;
        }
    }

    pub fn updateVisibilityAndZOrder(self: *HintLayerScene, params: HintUpdateParams) void {
        if (self.handles.len == 0) {
            return;
        }
        var query_buffer: [256]u8 = undefined;
        const normalized_query = normalizeSearchQuery(params.search_query, &query_buffer);
        const count = self.handles.len;

        objc.beginTransactionDisableActions();
        defer objc.commitAndFlushTransaction();

        for (self.handles, 0..) |handle, index| {
            const label_text = if (index < self.labels.len) self.labels[index].slice() else "";
            const search_term = if (index < self.hints.len) self.hints[index].search_term else "";

            const matches = if (params.is_search_mode)
                normalized_query.len == 0 or
                    std.mem.indexOf(u8, search_term, normalized_query) != null
            else
                params.search_query.len == 0 or
                    std.mem.startsWith(u8, label_text, params.search_query);

            var opacity: f32 = 1.0;
            if (params.is_search_mode and matches) {
                const is_selected = params.selected_index >= 0 and
                    @as(i64, @intCast(index)) == @as(i64, params.selected_index);
                opacity = if (is_selected) 1.0 else 0.5;
            }

            const base_z: f64 = if (params.z_index_inverted)
                @as(f64, @floatFromInt(count - 1 - index))
            else
                @as(f64, @floatFromInt(index));

            if (handle.tooltip_layer != null) {
                objc.sendVoid1Bool(handle.tooltip_layer, objc.sel("setHidden:"), !matches);
                objc.sendVoid1F32(handle.tooltip_layer, objc.sel("setOpacity:"), opacity);
                objc.sendVoid1F64(handle.tooltip_layer, objc.sel("setZPosition:"), base_z);
            }
            if (handle.border_layer != null) {
                objc.sendVoid1Bool(handle.border_layer, objc.sel("setHidden:"), !matches);
                objc.sendVoid1F32(handle.border_layer, objc.sel("setOpacity:"), opacity);
                objc.sendVoid1F64(handle.border_layer, objc.sel("setZPosition:"), base_z - 0.5);
            }
        }
    }

    // Rebuilds the small search pill ("/ query") above the hints. Keystrokes
    // are rare, so a handful of glyph layers are recreated per update and the
    // previous ones are released by setSublayers: nil.
    pub fn updateSearchBar(self: *HintLayerScene, root_layer: objc.Id, params: SearchBarParams) void {
        if (root_layer == null) {
            return;
        }
        if (self.search_bar_layer == null) {
            const container = createLayer();
            if (container == null) {
                return;
            }
            // Full-canvas container: children keep absolute canvas coords.
            objc.sendVoid1Rect(container, objc.sel("setFrame:"), .{
                .origin = .{ .x = 0, .y = 0 },
                .size = .{ .width = params.canvas_width_pt, .height = params.font_size_pt * 4.0 },
            });
            objc.sendVoid1F64(container, objc.sel("setZPosition:"), 1000.0);
            addSublayer(root_layer, container);
            self.search_bar_layer = container;
        }

        objc.beginTransactionDisableActions();
        defer objc.commitAndFlushTransaction();

        objc.sendVoid1Id(self.search_bar_layer, objc.sel("setSublayers:"), null);
        if (!params.visible) {
            objc.sendVoid1Bool(self.search_bar_layer, objc.sel("setHidden:"), true);
            return;
        }
        objc.sendVoid1Bool(self.search_bar_layer, objc.sel("setHidden:"), false);

        var text_buffer: [300]u8 = undefined;
        const text = std.fmt.bufPrint(&text_buffer, "/ {s}", .{params.query}) catch return;
        const text_width = textRunWidth(text, &self.atlas, params.letter_spacing_pt);
        const padding_x = 8.0;
        const bar_width = text_width + padding_x * 2;
        const bar_height = params.font_size_pt + 8.0;
        var bar_x = (params.canvas_width_pt - bar_width) / 2;
        if (bar_x < 0) {
            bar_x = 0;
        }
        const bar_y = 8.0;

        const background = createLayer();
        if (background != null) {
            objc.sendVoid1Rect(background, objc.sel("setFrame:"), .{
                .origin = .{ .x = bar_x, .y = bar_y },
                .size = .{ .width = bar_width, .height = bar_height },
            });
            objc.sendVoid1F64(background, objc.sel("setCornerRadius:"), 4.0);
            objc.sendVoid1Id(background, objc.sel("setBackgroundColor:"), self.bg_color);
            addSublayer(self.search_bar_layer, background);
        }

        if (self.atlas.image == null) {
            return;
        }
        const text_x = bar_x + padding_x;
        const text_y = bar_y + 4.0;
        var cursor_pt: f64 = 0;
        var glyph_count: usize = 0;
        for (text) |byte| {
            if (byte >= 128) {
                continue;
            }
            const entry = self.atlas.entries[std.ascii.toUpper(byte)];
            if (!entry.present) {
                continue;
            }
            const glyph_layer = createLayer();
            if (glyph_layer != null) {
                objc.sendVoid1Rect(glyph_layer, objc.sel("setFrame:"), .{
                    .origin = .{ .x = text_x + cursor_pt - 1.0, .y = text_y - 1.0 },
                    .size = .{ .width = entry.cell_width_pt, .height = self.atlas.cell_height_pt },
                });
                objc.sendVoid1Id(glyph_layer, objc.sel("setContents:"), self.atlas.image);
                objc.sendVoid1Rect(glyph_layer, objc.sel("setContentsRect:"), .{
                    .origin = .{ .x = entry.u_x, .y = 0 },
                    .size = .{ .width = entry.u_width, .height = 1 },
                });
                addSublayer(self.search_bar_layer, glyph_layer);
            }
            if (glyph_count > 0) {
                cursor_pt += params.letter_spacing_pt;
            }
            cursor_pt += entry.advance_pt;
            glyph_count += 1;
        }
    }

    pub fn detach(self: *HintLayerScene) void {
        self.search_bar_layer = null;
        self.atlas.deinit();
        releaseImage(&self.triangle_up_image);
        releaseImage(&self.triangle_down_image);
        releaseImage(&self.shadow_9slice_image);
        releaseColor(&self.bg_color);
        releaseColor(&self.border_color);
        releaseColor(&self.selected_bg_color);
        releaseColor(&self.selected_fg_color);
        self.handles = &.{};
        self.hints = &.{};
        self.labels = &.{};
    }
};

fn releaseImage(image: *c.CGImageRef) void {
    if (image.* != null) {
        c.CGImageRelease(image.*);
        image.* = null;
    }
}

fn releaseColor(cg_color: *c.CGColorRef) void {
    if (cg_color.* != null) {
        c.CGColorRelease(cg_color.*);
        cg_color.* = null;
    }
}

fn clearRoot(root_layer: objc.Id) void {
    if (root_layer == null) {
        return;
    }
    objc.sendVoid1Id(root_layer, objc.sel("setContents:"), null);
    objc.sendVoid1Id(root_layer, objc.sel("setSublayers:"), null);
}

fn createLayer() objc.Id {
    const layer_class = objc.getClass("CALayer");
    if (layer_class == null) {
        return null;
    }
    const allocated = objc.sendId0(layer_class, objc.sel("alloc"));
    if (allocated == null) {
        return null;
    }
    return objc.sendId0(allocated, objc.sel("init"));
}

// Adds `child` to `parent` and drops the creation reference: the parent keeps
// it alive. If the parent is missing the child is simply released.
fn addSublayer(parent: objc.Id, child: objc.Id) void {
    if (child == null) {
        return;
    }
    if (parent != null) {
        objc.sendVoid1Id(parent, objc.sel("addSublayer:"), child);
    }
    objc.sendVoid0(child, objc.sel("release"));
}

fn axRectToCanvasRect(rect: geometry.AXRect, window_frame_ax: geometry.AXRect) c.CGRect {
    const canvas_rect = geometry.axRectToCanvasRect(rect, window_frame_ax);
    return .{
        .origin = .{ .x = canvas_rect.x, .y = canvas_rect.y },
        .size = .{ .width = canvas_rect.width, .height = canvas_rect.height },
    };
}

fn collectAlphabet(params: HintLayerParams, out: *[128]u8) []const u8 {
    var seen: [128]bool = @splat(false);
    var count: usize = 0;
    const hint_count = @min(params.hints.len, params.labels.len);
    var index: usize = 0;
    while (index < hint_count) : (index += 1) {
        for (params.labels[index].slice()) |byte| {
            if (byte >= 128) {
                continue;
            }
            const upper = std.ascii.toUpper(byte);
            if (seen[upper]) {
                continue;
            }
            seen[upper] = true;
            out[count] = upper;
            count += 1;
        }
    }
    return out[0..count];
}

// Matches OverlayCanvas.measureText: sum of advances plus one letter spacing
// between consecutive glyphs (none after the last).
fn textRunWidth(text: []const u8, atlas: *const GlyphAtlas, letter_spacing_pt: f64) f64 {
    var total: f64 = 0;
    var glyph_count: usize = 0;
    for (text) |byte| {
        if (byte >= 128) {
            continue;
        }
        const entry = atlas.entries[std.ascii.toUpper(byte)];
        if (!entry.present) {
            continue;
        }
        if (glyph_count > 0) {
            total += letter_spacing_pt;
        }
        total += entry.advance_pt;
        glyph_count += 1;
    }
    return total;
}

// Matches HintMode's lowercasedNoSpaces so search filtering is identical.
fn normalizeSearchQuery(input: []const u8, out_buffer: []u8) []const u8 {
    var count: usize = 0;
    for (input) |byte| {
        if (byte == ' ' or byte == '\t') {
            continue;
        }
        if (count >= out_buffer.len) {
            break;
        }
        out_buffer[count] = std.ascii.toLower(byte);
        count += 1;
    }
    return out_buffer[0..count];
}

// --- tiny shared bitmap textures ---

// Page-backed RGBA bitmap in flipped point space (y down), released together
// with its context and color space.
const Bitmap = struct {
    width_px: usize,
    height_px: usize,
    pixels: []u8,
    color_space: c.CGColorSpaceRef,
    context: c.CGContextRef,

    fn create(width_pt: f64, height_pt: f64, scale: f64) !Bitmap {
        if (width_pt <= 0 or height_pt <= 0 or scale <= 0) {
            return error.InvalidSize;
        }
        const width_px: usize = @intFromFloat(@ceil(width_pt * scale));
        const height_px: usize = @intFromFloat(@ceil(height_pt * scale));
        if (width_px == 0 or height_px == 0) {
            return error.InvalidSize;
        }
        const pixels = try std.heap.page_allocator.alloc(u8, width_px * height_px * 4);
        errdefer std.heap.page_allocator.free(pixels);
        @memset(pixels, 0);

        const color_space = c.CGColorSpaceCreateDeviceRGB();
        if (color_space == null) {
            return error.ColorSpaceFailed;
        }
        errdefer c.CGColorSpaceRelease(color_space);

        const bitmap_info: u32 = 0x0001; // premultiplied last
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
        // Scale-only CTM: shapes are drawn in CG's native y-up space. The
        // CGImage displays buffer row 0 as its top row, so a shape drawn at
        // y = 0 appears at the top of the layer.
        c.CGContextScaleCTM(context, scale, scale);
        return .{
            .width_px = width_px,
            .height_px = height_px,
            .pixels = pixels,
            .color_space = color_space,
            .context = context,
        };
    }

    fn finish(self: *Bitmap) c.CGImageRef {
        return c.CGBitmapContextCreateImage(self.context);
    }

    fn deinit(self: *Bitmap) void {
        c.CGContextRelease(self.context);
        c.CGColorSpaceRelease(self.color_space);
        std.heap.page_allocator.free(self.pixels);
        self.* = undefined;
    }
};

fn createTriangleImage(
    width_pt: f64,
    height_pt: f64,
    scale: f64,
    pointing_up: bool,
    fill: color.RGBA8Color,
) c.CGImageRef {
    var bitmap = Bitmap.create(width_pt, height_pt, scale) catch return null;
    defer bitmap.deinit();
    const components = fill.toFloatComponents();
    c.CGContextSetRGBFillColor(bitmap.context, components[0], components[1], components[2], components[3]);
    c.CGContextBeginPath(bitmap.context);
    if (pointing_up) {
        c.CGContextMoveToPoint(bitmap.context, width_pt / 2, 0);
        c.CGContextAddLineToPoint(bitmap.context, 0, height_pt);
        c.CGContextAddLineToPoint(bitmap.context, width_pt, height_pt);
    } else {
        c.CGContextMoveToPoint(bitmap.context, width_pt / 2, height_pt);
        c.CGContextAddLineToPoint(bitmap.context, 0, 0);
        c.CGContextAddLineToPoint(bitmap.context, width_pt, 0);
    }
    c.CGContextClosePath(bitmap.context);
    c.CGContextFillPath(bitmap.context);
    return flipImageVertically(bitmap.finish());
}

fn createShadowImage(scale: f64) c.CGImageRef {
    const size_pt = 48.0;
    var bitmap = Bitmap.create(size_pt, size_pt, scale) catch return null;
    defer bitmap.deinit();

    var shadow_color = objc.createCGColor(.{ .red = 0, .green = 0, .blue = 0, .alpha = 140 });
    defer releaseColor(&shadow_color);

    CGContextSetShadowWithColor(bitmap.context, .{ .width = 0, .height = -2 }, 6.0, shadow_color);
    const components = color.RGBA8Color.black.toFloatComponents();
    c.CGContextSetRGBFillColor(bitmap.context, components[0], components[1], components[2], components[3]);
    appendRoundedRectPath(bitmap.context, .{
        .origin = .{ .x = 8, .y = 8 },
        .size = .{ .width = 32, .height = 32 },
    }, 4.0);
    c.CGContextFillPath(bitmap.context);
    return flipImageVertically(bitmap.finish());
}

// Same rounded-rectangle path as hint_renderer.appendRoundedRectPath, kept
// local so this module does not depend on the bitmap renderer.
fn appendRoundedRectPath(context: c.CGContextRef, rect: c.CGRect, radius: f64) void {
    const min_x = rect.origin.x;
    const min_y = rect.origin.y;
    const max_x = rect.origin.x + rect.size.width;
    const max_y = rect.origin.y + rect.size.height;
    const r = @min(radius, @min(rect.size.width / 2, rect.size.height / 2));

    c.CGContextMoveToPoint(context, min_x + r, min_y);
    c.CGContextAddLineToPoint(context, max_x - r, min_y);
    c.CGContextAddArc(context, max_x - r, min_y + r, r, -@as(f64, std.math.pi) / 2, 0, 0);
    c.CGContextAddLineToPoint(context, max_x, max_y - r);
    c.CGContextAddArc(context, max_x - r, max_y - r, r, 0, @as(f64, std.math.pi) / 2, 0);
    c.CGContextAddLineToPoint(context, min_x + r, max_y);
    c.CGContextAddArc(context, min_x + r, max_y - r, r, @as(f64, std.math.pi) / 2, @as(f64, std.math.pi), 0);
    c.CGContextAddLineToPoint(context, min_x, min_y + r);
    c.CGContextAddArc(context, min_x + r, min_y + r, r, @as(f64, std.math.pi), 3 * @as(f64, std.math.pi) / 2, 0);
}
