const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const objc = @import("../platform/objc.zig");
const color = @import("../core/color.zig");
const HintLabels = @import("../core/HintLabels.zig");
const GlyphAtlas = @import("GlyphAtlas.zig").GlyphAtlas;

// Vector grid overlay: one CALayer per grid cell (translucent background plus
// a 1pt border) with one glyph CALayer per label character, sharing a single
// GlyphAtlas texture. Geometry, colors and glyph centring mirror
// grid_renderer.zig exactly.
//
// Intended for grids with rows * cols <= 2500; larger grids stay on the
// bitmap renderer. `attach` builds the atlas, colors and layers once;
// `filter` only toggles `hidden` and allocates nothing.

pub const GridLayerParams = struct {
    rows: u32,
    cols: u32,
    alphabet: []const u8,
    font_size_pt: f64,
    font_family: ?[]const u8 = null,
    letter_spacing_pt: f64,
    background: color.RGBA8Color,
    foreground: color.RGBA8Color,
    canvas_width_pt: f64,
    canvas_height_pt: f64,
    backing_scale: f64,
};

pub const GridLayerScene = struct {
    atlas: GlyphAtlas = .{},
    bg_color: c.CGColorRef = null,
    border_color: c.CGColorRef = null,
    cell_layers: []objc.Id = &.{},
    rows: u32 = 0,
    cols: u32 = 0,

    pub fn attach(self: *GridLayerScene, root_layer: objc.Id, params: GridLayerParams) !void {
        if (root_layer == null) {
            return error.InvalidRootLayer;
        }
        // Idempotent re-attach: drop the previous atlas/colors/layers first.
        // The old sublayers retain their contents and colors until cleared.
        self.detach();
        errdefer self.detach();

        if (params.rows == 0 or params.cols == 0 or params.alphabet.len < 2) {
            objc.beginTransactionDisableActions();
            defer objc.commitAndFlushTransaction();
            clearRoot(root_layer);
            return;
        }

        const total_u32 = std.math.mul(u32, params.rows, params.cols) catch
            return error.GridTooLarge;
        const total: usize = total_u32;

        self.atlas = try GlyphAtlas.init(
            params.font_family,
            params.font_size_pt,
            params.foreground,
            params.alphabet,
            params.backing_scale,
        );
        // Translucent so the page underneath stays visible; labels are child
        // layers drawn above this fill, so contrast does not depend on it.
        self.bg_color = objc.createCGColor(params.background.withAlphaScale(0.55));
        self.border_color = objc.createCGColor(params.foreground);

        self.cell_layers = try std.heap.page_allocator.alloc(objc.Id, total);
        @memset(self.cell_layers, @as(objc.Id, null));
        self.rows = params.rows;
        self.cols = params.cols;

        objc.beginTransactionDisableActions();
        defer objc.commitAndFlushTransaction();

        clearRoot(root_layer);

        const cols_f: f64 = @floatFromInt(params.cols);
        const rows_f: f64 = @floatFromInt(params.rows);
        const cell_width = params.canvas_width_pt / cols_f;
        const cell_height = params.canvas_height_pt / rows_f;

        var index: u32 = 0;
        while (index < total_u32) : (index += 1) {
            const label = HintLabels.labelAt(params.alphabet, total_u32, index);
            // The alphabet can run out of distinct labels for very large
            // grids; grid_renderer stops drawing at the same point.
            if (label.count == 0) {
                break;
            }
            const col = index % params.cols;
            const row = index / params.cols;
            const x = @as(f64, @floatFromInt(col)) * cell_width;
            const y = @as(f64, @floatFromInt(row)) * cell_height;

            const cell_layer = createLayer();
            if (cell_layer == null) {
                continue;
            }
            objc.sendVoid1Rect(cell_layer, objc.sel("setFrame:"), .{
                .origin = .{ .x = x, .y = y },
                .size = .{ .width = cell_width, .height = cell_height },
            });
            // The fill is a child layer, not the cell's own background:
            // CALayer composites an opaque backgroundColor above its
            // sublayers, which hid every glyph. A child added first stays
            // behind the glyph layers.
            const fill_layer = createLayer();
            if (fill_layer != null) {
                objc.sendVoid1Rect(fill_layer, objc.sel("setFrame:"), .{
                    .origin = .{ .x = 0, .y = 0 },
                    .size = .{ .width = cell_width, .height = cell_height },
                });
                objc.sendVoid1Id(fill_layer, objc.sel("setBackgroundColor:"), self.bg_color);
                addSublayer(cell_layer, fill_layer);
            }
            objc.sendVoid1F64(cell_layer, objc.sel("setBorderWidth:"), 1.0);
            objc.sendVoid1Id(cell_layer, objc.sel("setBorderColor:"), self.border_color);

            // Same centred text origin as grid_renderer: the run width is the
            // sum of advances plus one letter spacing between glyphs.
            const label_text = label.slice();
            const text_width = textRunWidth(label_text, &self.atlas, params.letter_spacing_pt);
            // Relative to the cell layer, not the canvas: these glyph
            // layers are children of `cell_layer`, which is already at (x, y).
            const text_x = (cell_width - text_width) / 2;
            const text_y = (cell_height - params.font_size_pt) / 2 + 1.0;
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
                        // The atlas cell has 1pt of padding around the ink, so
                        // shift by -1 to land the ink on the pen position.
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
                        addSublayer(cell_layer, glyph_layer);
                    }
                    cursor_pt += entry.advance_pt + params.letter_spacing_pt;
                }
            }

            addSublayer(root_layer, cell_layer);
            self.cell_layers[index] = cell_layer;
        }
    }

    pub fn filter(self: *GridLayerScene, alphabet: []const u8, search_query: []const u8) void {
        if (self.cell_layers.len == 0 or alphabet.len < 2) {
            return;
        }
        const total_u32 = std.math.mul(u32, self.rows, self.cols) catch return;

        objc.beginTransactionDisableActions();
        defer objc.commitAndFlushTransaction();

        for (self.cell_layers, 0..) |cell_layer, index| {
            if (cell_layer == null) {
                continue;
            }
            const label = HintLabels.labelAt(alphabet, total_u32, @intCast(index));
            objc.sendVoid1Bool(cell_layer, objc.sel("setHidden:"), !label.startsWith(search_query));
        }
    }

    pub fn detach(self: *GridLayerScene) void {
        if (self.cell_layers.len > 0) {
            std.heap.page_allocator.free(self.cell_layers);
        }
        self.cell_layers = &.{};
        self.atlas.deinit();
        releaseColor(&self.bg_color);
        releaseColor(&self.border_color);
        self.rows = 0;
        self.cols = 0;
    }
};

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
