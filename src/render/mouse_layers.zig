const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const objc = @import("../platform/objc.zig");
const color = @import("../core/color.zig");
const geometry = @import("../core/geometry.zig");

// Vector mouse overlay: two CALayers (focused-window outline and the virtual
// cursor circle) instead of a full-screen RGBA bitmap. Geometry and colors
// mirror mouse_renderer.zig: the cursor circle is centred on the cursor point,
// red normally and blue while dragging, with an optional rounded outline over
// the focused window (or the whole canvas when no window is focused).
//
// `attach` builds the layers and the three CGColors once; `update` only flips
// layer properties and allocates nothing.

pub const MouseLayerParams = struct {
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

pub const MouseLayerScene = struct {
    outline_layer: objc.Id = null,
    cursor_layer: objc.Id = null,
    color_normal: c.CGColorRef = null,
    color_visual: c.CGColorRef = null,
    outline_color: c.CGColorRef = null,
    attached: bool = false,

    pub fn attach(self: *MouseLayerScene, root_layer: objc.Id, params: MouseLayerParams) void {
        const pool = objc.autoreleasePoolPush();
        defer objc.autoreleasePoolPop(pool);

        // Idempotent re-attach: drop the previous colors first. The root's old
        // sublayers retain their own colors until they are cleared below.
        self.detach();
        if (root_layer == null) {
            return;
        }

        self.color_normal = objc.createCGColor(params.color_normal);
        self.color_visual = objc.createCGColor(params.color_visual);
        self.outline_color = objc.createCGColor(params.outline_color);

        objc.beginTransactionDisableActions();
        defer objc.commitAndFlushTransaction();

        clearRoot(root_layer);

        if (params.outline_width_pt > 0) {
            const outline_layer = createLayer();
            if (outline_layer != null) {
                objc.sendVoid1Id(outline_layer, objc.sel("setBackgroundColor:"), null);
                objc.sendVoid1F64(outline_layer, objc.sel("setCornerRadius:"), 10.0);
                objc.sendVoid1F64(outline_layer, objc.sel("setBorderWidth:"), params.outline_width_pt);
                objc.sendVoid1Id(outline_layer, objc.sel("setBorderColor:"), self.outline_color);
                objc.sendVoid1Rect(
                    outline_layer,
                    objc.sel("setFrame:"),
                    outlineRect(
                        params.focused_rect_canvas,
                        params.canvas_width_pt,
                        params.canvas_height_pt,
                    ),
                );
                objc.sendVoid1F64(outline_layer, objc.sel("setZPosition:"), 0.0);
                addSublayer(root_layer, outline_layer);
                self.outline_layer = outline_layer;
            }
        }

        const cursor_layer = createLayer();
        if (cursor_layer != null) {
            const size = params.cursor_size_pt;
            objc.sendVoid1Rect(cursor_layer, objc.sel("setBounds:"), .{
                .origin = .{ .x = 0, .y = 0 },
                .size = .{ .width = size, .height = size },
            });
            objc.sendVoid1F64(cursor_layer, objc.sel("setCornerRadius:"), size / 2);
            objc.sendVoid1Id(
                cursor_layer,
                objc.sel("setBackgroundColor:"),
                if (params.dragging) self.color_visual else self.color_normal,
            );
            objc.sendVoid1Point(cursor_layer, objc.sel("setPosition:"), .{
                .x = params.cursor_position_canvas.x,
                .y = params.cursor_position_canvas.y,
            });
            objc.sendVoid1F64(cursor_layer, objc.sel("setZPosition:"), 1.0);
            addSublayer(root_layer, cursor_layer);
            self.cursor_layer = cursor_layer;
        }

        self.attached = self.outline_layer != null or self.cursor_layer != null;
    }

    pub fn update(
        self: *MouseLayerScene,
        cursor_pos: geometry.CanvasPoint,
        dragging: bool,
        focused_rect: ?geometry.CanvasRect,
        canvas_w: f64,
        canvas_h: f64,
    ) void {
        if (!self.attached) {
            return;
        }
        objc.beginTransactionDisableActions();
        defer objc.commitAndFlushTransaction();

        if (self.cursor_layer != null) {
            objc.sendVoid1Point(self.cursor_layer, objc.sel("setPosition:"), .{
                .x = cursor_pos.x,
                .y = cursor_pos.y,
            });
            objc.sendVoid1Id(
                self.cursor_layer,
                objc.sel("setBackgroundColor:"),
                if (dragging) self.color_visual else self.color_normal,
            );
        }

        if (self.outline_layer != null) {
            const desired = outlineRect(focused_rect, canvas_w, canvas_h);
            const current = objc.sendRect0(self.outline_layer, objc.sel("frame"));
            if (!rectApproxEql(current, desired)) {
                objc.sendVoid1Rect(self.outline_layer, objc.sel("setFrame:"), desired);
            }
        }
    }

    pub fn detach(self: *MouseLayerScene) void {
        releaseColor(&self.color_normal);
        releaseColor(&self.color_visual);
        releaseColor(&self.outline_color);
        self.outline_layer = null;
        self.cursor_layer = null;
        self.attached = false;
    }
};

fn outlineRect(focused_rect: ?geometry.CanvasRect, canvas_w: f64, canvas_h: f64) c.CGRect {
    if (focused_rect) |rect| {
        return .{
            .origin = .{ .x = rect.x, .y = rect.y },
            .size = .{ .width = rect.width, .height = rect.height },
        };
    }
    return .{
        .origin = .{ .x = 0, .y = 0 },
        .size = .{ .width = canvas_w, .height = canvas_h },
    };
}

fn rectApproxEql(a: c.CGRect, b: c.CGRect) bool {
    const epsilon = 1e-6;
    return approxEql(a.origin.x, b.origin.x, epsilon) and
        approxEql(a.origin.y, b.origin.y, epsilon) and
        approxEql(a.size.width, b.size.width, epsilon) and
        approxEql(a.size.height, b.size.height, epsilon);
}

fn approxEql(a: f64, b: f64, epsilon: f64) bool {
    return @abs(a - b) <= epsilon;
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
