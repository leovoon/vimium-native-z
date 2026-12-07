const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const OverlayCanvas = @import("OverlayCanvas.zig").OverlayCanvas;
const color = @import("../core/color.zig");
const HintElement = @import("../core/AXElement.zig").HintElement;
const HintLabel = @import("../core/HintLabels.zig").HintLabel;
const geometry = @import("../core/geometry.zig");

// Draws hint tooltips (pointer triangle + rounded badge with label) and
// optional element border rects, matching `FzFindHintsView` behavior: badge
// clamped horizontally inside the window, subtle drop shadow, matched-prefix
// highlighting.

pub const HintRenderOptions = struct {
    hints: []const HintElement,
    labels: []const HintLabel,
    search_query: []const u8,
    z_index_inverted: bool,
    canvas_width_pt: f64,
    canvas_height_pt: f64,
    window_frame_ax: geometry.AXRect,
    is_search_mode: bool = false,
    search_selected_index: i32 = -1,
    font_family: ?[]const u8 = null,
    font_size_pt: f64,
    letter_spacing_pt: f64,
    triangle_height_pt: f64,
    background: color.RGBA8Color,
    foreground: color.RGBA8Color,
    border: color.RGBA8Color,
    show_borders: bool,
};

pub fn renderHints(canvas: *OverlayCanvas, options: HintRenderOptions) void {
    std.debug.assert(options.canvas_width_pt > 0);
    std.debug.assert(options.canvas_height_pt > 0);
    const count = @min(options.hints.len, options.labels.len);
    if (count == 0) {
        return;
    }

    canvas.setFont(options.font_family, options.font_size_pt);
    var query_buffer: [256]u8 = undefined;
    const normalized_query = normalizeSearchQuery(options.search_query, &query_buffer);

    // Strictly bounded: `hint_index` is always in 0..count, whatever the
    // z-order direction.
    var step_index: usize = 0;
    while (step_index < count) : (step_index += 1) {
        const hint_index = if (options.z_index_inverted) (count - 1 - step_index) else step_index;
        const label_text = options.labels[hint_index].slice();
        if (options.is_search_mode) {
            if (normalized_query.len > 0 and
                std.mem.indexOf(
                    u8,
                    options.hints[hint_index].search_term,
                    normalized_query,
                ) == null)
            {
                continue;
            }
        } else if (options.search_query.len > 0 and
            !std.mem.startsWith(u8, label_text, options.search_query))
        {
            continue;
        }
        drawHint(canvas, options, hint_index);
    }

    if (options.is_search_mode) {
        drawSearchBar(canvas, options);
    }
}

// Matches HintMode's lowercasedNoSpaces so filtering is identical in both.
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

fn drawSearchBar(canvas: *OverlayCanvas, options: HintRenderOptions) void {
    var text_buffer: [300]u8 = undefined;
    const text = std.fmt.bufPrint(&text_buffer, "/ {s}", .{options.search_query}) catch return;
    var run: OverlayCanvas.GlyphRun = undefined;
    if (!canvas.measureText(text, options.letter_spacing_pt, &run)) {
        return;
    }
    const padding = 8.0;
    const width = run.total_width_pt + padding * 2;
    const height = options.font_size_pt + 8.0;
    const x = (options.canvas_width_pt - width) / 2;
    const y = 8.0;
    const rect = c.CGRect{
        .origin = .{ .x = x, .y = y },
        .size = .{ .width = width, .height = height },
    };
    c.CGContextBeginPath(canvas.context);
    appendRoundedRectPath(canvas.context, rect, 4.0);
    c.CGContextClosePath(canvas.context);
    canvas.fillPathWithCurrentColor(options.background);
    canvas.strokeRect(rect, 1.0, options.foreground);
    canvas.drawTextAt(text, x + padding, y + 4.0, options.letter_spacing_pt, options.foreground);
}

fn drawHint(canvas: *OverlayCanvas, options: HintRenderOptions, index: usize) void {
    const hint = options.hints[index];
    const label = options.labels[index];
    const label_text = label.slice();

    if (options.show_borders and options.border.alpha > 0) {
        const border_rect = axRectToCanvas(hint.bound, options.window_frame_ax);
        canvas.strokeRect(border_rect, 1.0, options.border);
    }

    const anchor = geometry.axPointToCanvasPoint(hint.hint_point, options.window_frame_ax);
    const triangle_height = options.triangle_height_pt;
    const badge_height = options.font_size_pt + 8.0;
    const padding_x = 4.0;

    var text_run: OverlayCanvas.GlyphRun = undefined;
    if (!canvas.measureText(label_text, options.letter_spacing_pt, &text_run)) {
        return;
    }
    var badge_width = text_run.total_width_pt + padding_x * 2;
    if (badge_width < options.font_size_pt) {
        badge_width = options.font_size_pt;
    }

    // Clamp the badge horizontally so it stays inside the canvas.
    var badge_left = anchor.x - badge_width / 2;
    if (badge_left < 0) {
        badge_left = 0;
    }
    if (badge_left + badge_width > options.canvas_width_pt) {
        badge_left = options.canvas_width_pt - badge_width;
    }
    if (badge_left < 0) {
        badge_left = 0;
    }

    // Place the tooltip above the anchor unless it would overflow the top
    // (e.g. menu-bar hints): then flip it below and point the triangle up.
    const fits_above = anchor.y >= badge_height + triangle_height;
    const badge_y = if (fits_above)
        anchor.y - triangle_height - badge_height
    else
        anchor.y + triangle_height;

    const is_selected = options.is_search_mode and
        @as(i64, @intCast(index)) == options.search_selected_index;
    const badge_background = if (is_selected) options.foreground else options.background;
    const label_color = if (is_selected) options.background else options.foreground;

    // Drop shadow on the badge.
    const shadow_rect = c.CGRect{
        .origin = .{ .x = badge_left, .y = badge_y },
        .size = .{ .width = badge_width, .height = badge_height },
    };
    c.CGContextSetShadow(canvas.context, .{ .width = 0, .height = -2 }, 6.0);

    // Badge background with rounded corners via a path.
    const radius = 4.0;
    c.CGContextBeginPath(canvas.context);
    appendRoundedRectPath(canvas.context, shadow_rect, radius);
    c.CGContextClosePath(canvas.context);
    canvas.fillPathWithCurrentColor(badge_background);
    c.CGContextSetShadow(canvas.context, .{ .width = 0, .height = 0 }, 0.0);
    if (is_selected) {
        canvas.strokeRect(shadow_rect, 2.0, options.border);
    }

    // Triangle pointing at the hint point.
    var triangle: [3]c.CGPoint = undefined;
    if (fits_above) {
        const base_y = badge_y + badge_height;
        triangle = .{
            .{ .x = anchor.x, .y = anchor.y },
            .{ .x = anchor.x - options.font_size_pt / 2, .y = base_y },
            .{ .x = anchor.x + options.font_size_pt / 2, .y = base_y },
        };
    } else {
        triangle = .{
            .{ .x = anchor.x, .y = anchor.y },
            .{ .x = anchor.x - options.font_size_pt / 2, .y = badge_y },
            .{ .x = anchor.x + options.font_size_pt / 2, .y = badge_y },
        };
    }
    canvas.fillTriangle(triangle, badge_background);
    // Label centered in the badge, matched prefix highlighted.
    const text_x = badge_left + (badge_width - text_run.total_width_pt) / 2;
    const text_y = badge_y + (badge_height - options.font_size_pt) / 2 + 1.0;

    const query_len = @min(options.search_query.len, label_text.len);
    const prefix_matches = !options.is_search_mode and options.search_query.len > 0 and
        std.mem.eql(u8, label_text[0..query_len], options.search_query[0..query_len]);

    if (prefix_matches and query_len < label_text.len) {
        canvas.drawTextAt(
            label_text[0..query_len],
            text_x,
            text_y,
            options.letter_spacing_pt,
            label_color,
        );
        var prefix_width: f64 = 0;
        var run: OverlayCanvas.GlyphRun = undefined;
        if (canvas.measureText(label_text[0..query_len], options.letter_spacing_pt, &run)) {
            prefix_width = run.total_width_pt;
        }
        canvas.drawTextAt(
            label_text[query_len..],
            text_x + prefix_width,
            text_y,
            options.letter_spacing_pt,
            label_color.withAlphaScale(0.4),
        );
    } else {
        canvas.drawTextAt(label_text, text_x, text_y, options.letter_spacing_pt, label_color);
    }
}

fn axRectToCanvas(rect: geometry.AXRect, window_frame_ax: geometry.AXRect) c.CGRect {
    const canvas_rect = geometry.axRectToCanvasRect(rect, window_frame_ax);
    return .{
        .origin = .{ .x = canvas_rect.x, .y = canvas_rect.y },
        .size = .{ .width = canvas_rect.width, .height = canvas_rect.height },
    };
}

pub fn appendRoundedRectPath(context: c.CGContextRef, rect: c.CGRect, radius: f64) void {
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
