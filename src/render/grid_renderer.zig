const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const OverlayCanvas = @import("OverlayCanvas.zig").OverlayCanvas;
const color = @import("../core/color.zig");
const HintLabels = @import("../core/HintLabels.zig");
const geometry = @import("../core/geometry.zig");

// Draws the rows x cols grid overlay. Cells whose label does not start with
// the typed query are hidden.

pub const GridRenderOptions = struct {
    rows: u32,
    cols: u32,
    font_size_pt: f64,
    font_family: ?[]const u8 = null,
    letter_spacing_pt: f64,
    background: color.RGBA8Color,
    foreground: color.RGBA8Color,
    search_query: []const u8,
    canvas_width_pt: f64,
    canvas_height_pt: f64,
    alphabet: []const u8,
};

pub fn renderGrid(canvas: *OverlayCanvas, options: GridRenderOptions) void {
    if (options.rows == 0) {
        return;
    }
    if (options.cols == 0) {
        return;
    }
    canvas.setFont(options.font_family, options.font_size_pt);

    const cell_width = options.canvas_width_pt / @as(f64, @floatFromInt(options.cols));
    const cell_height = options.canvas_height_pt / @as(f64, @floatFromInt(options.rows));

    const requested_cells = std.math.mul(
        u32,
        options.rows,
        options.cols,
    ) catch std.math.maxInt(u32);
    var cell_index: u32 = 0;
    while (cell_index < requested_cells) : (cell_index += 1) {
        const label = HintLabels.labelAt(options.alphabet, requested_cells, cell_index);
        // The alphabet can run out of distinct labels for very large grids.
        if (label.count == 0) {
            break;
        }
        if (options.search_query.len > 0 and !label.startsWith(options.search_query)) {
            continue;
        }
        const col = cell_index % options.cols;
        const row = cell_index / options.cols;
        const x = @as(f64, @floatFromInt(col)) * cell_width;
        const y = @as(f64, @floatFromInt(row)) * cell_height;

        const cell_rect = c.CGRect{
            .origin = .{ .x = x, .y = y },
            .size = .{ .width = cell_width, .height = cell_height },
        };
        canvas.fillRect(cell_rect, options.background.withAlphaScale(0.55));
        canvas.strokeRect(cell_rect, 1.0, options.foreground);

        var run: OverlayCanvas.GlyphRun = undefined;
        if (!canvas.measureText(label.slice(), options.letter_spacing_pt, &run)) {
            continue;
        }
        const text_x = x + (cell_width - run.total_width_pt) / 2;
        const text_y = y + (cell_height - options.font_size_pt) / 2 + 1.0;
        canvas.drawTextAt(label.slice(), text_x, text_y, options.letter_spacing_pt, options.foreground);
    }
}
