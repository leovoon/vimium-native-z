const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const OverlayCanvas = @import("OverlayCanvas.zig").OverlayCanvas;
const color = @import("../core/color.zig");
const geometry = @import("../core/geometry.zig");

// Draws the mouse-mode overlay: optional focused-window outline and the
// virtual cursor circle (red normally, blue while dragging).

pub const MouseRenderOptions = struct {
    cursor_position_canvas: geometry.CanvasPoint,
    dragging: bool,
    color_normal: color.RGBA8Color,
    color_visual: color.RGBA8Color,
    outline_color: color.RGBA8Color,
    outline_width_pt: f64,
    cursor_size_pt: f64,
    focused_rect_canvas: ?geometry.CanvasRect,
    canvas_width_pt: f64,
    canvas_height_pt: f64,
};

pub fn renderMouseOverlay(canvas: *OverlayCanvas, options: MouseRenderOptions) void {
    if (options.outline_width_pt > 0) {
        if (options.focused_rect_canvas) |rect| {
            const outline = c.CGRect{
                .origin = .{ .x = rect.x, .y = rect.y },
                .size = .{ .width = rect.width, .height = rect.height },
            };
            canvas.strokeRect(outline, options.outline_width_pt, options.outline_color);
        } else {
            const full = c.CGRect{
                .origin = .{ .x = 0, .y = 0 },
                .size = .{ .width = options.canvas_width_pt, .height = options.canvas_height_pt },
            };
            canvas.strokeRect(full, options.outline_width_pt, options.outline_color);
        }
    }

    const cursor_color = if (options.dragging) options.color_visual else options.color_normal;
    const cursor_rect = c.CGRect{
        .origin = .{
            .x = options.cursor_position_canvas.x - options.cursor_size_pt / 2,
            .y = options.cursor_position_canvas.y - options.cursor_size_pt / 2,
        },
        .size = .{ .width = options.cursor_size_pt, .height = options.cursor_size_pt },
    };
    canvas.fillEllipse(cursor_rect, cursor_color);
}
