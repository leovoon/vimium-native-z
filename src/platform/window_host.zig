const std = @import("std");
const c = @import("c_imports.zig").c;
const objc = @import("objc.zig");
const geometry = @import("../core/geometry.zig");

// Owns the NSApplication instance and the borderless, transparent,
// click-through overlay windows. Each overlay window has a single CALayer
// whose `contents` receives a rasterized CGImage (one Metal-backed layer per
// overlay, no per-hint CoreAnimation layers).

pub const MainScreenMetrics = struct {
    primary_frame_cocoa: c.CGRect,
    primary_height_points: f64,
    main_frame_cocoa: c.CGRect,
    main_visible_frame_cocoa: c.CGRect,
    menu_bar_height_points: f64,
    backing_scale: f64,
};

pub const OverlayWindow = struct {
    window: objc.Id = null,
    layer: objc.Id = null,
    // Child of `layer` with a flipped (top-left origin) coordinate system.
    // AppKit ignores geometryFlipped on the view's root layer, so every
    // canvas-space sublayer hangs off this one instead.
    canvas_layer: objc.Id = null,
    backing_scale: f64 = 2.0,

    pub fn createFrame(frame_cocoa: c.CGRect, backing_scale: f64) OverlayWindow {
        const pool = objc.autoreleasePoolPush();
        defer objc.autoreleasePoolPop(pool);
        const window_class = objc.getClass("NSWindow");
        const window = objc.sendId0(window_class, objc.sel("alloc"));
        std.debug.assert(window != null);
        // Borderless (styleMask 0), buffered backing (2), deferred backing
        // allocation: the backing store is only created when first shown.
        const created = objc.sendId3Rect(
            window,
            objc.sel("initWithContentRect:styleMask:backing:defer:"),
            frame_cocoa,
            0,
            2,
            true,
        );
        std.debug.assert(created != null);
        // Release the window's content when it is ordered out so WindowServer
        // does not retain the backing store of a hidden overlay.
        objc.sendVoid1Bool(created, objc.sel("setOneShot:"), true);
        objc.sendVoid1Bool(created, objc.sel("setOpaque:"), false);
        objc.sendVoid1Bool(created, objc.sel("setHasShadow:"), false);
        objc.sendVoid1Bool(created, objc.sel("setReleasedWhenClosed:"), false);
        const color_class = objc.getClass("NSColor");
        const clear_color = objc.sendId0(color_class, objc.sel("clearColor"));
        objc.sendVoid1Id(created, objc.sel("setBackgroundColor:"), clear_color);
        objc.sendVoid1I64(created, objc.sel("setLevel:"), 1000); // screen saver level
        objc.sendVoid1Bool(created, objc.sel("setIgnoresMouseEvents:"), true);
        // canJoinAllSpaces | stationary | fullScreenAuxiliary.
        objc.sendVoid1Usize(created, objc.sel("setCollectionBehavior:"), 1 | 16 | 256);
        objc.sendVoid2RectBool(created, objc.sel("setFrame:display:"), frame_cocoa, false);

        // Layer-hosting content view: create and assign our own CALayer before
        // setWantsLayer. A merely layer-backed view lets AppKit own (and clear)
        // layer.contents during display.
        const content_view = objc.sendId0(created, objc.sel("contentView"));
        std.debug.assert(content_view != null);
        const layer_class = objc.getClass("CALayer");
        const layer = objc.sendId0(objc.sendId0(layer_class, objc.sel("alloc")), objc.sel("init"));
        std.debug.assert(layer != null);
        objc.sendVoid1F64(layer, objc.sel("setContentsScale:"), backing_scale);
        objc.sendVoid1Bool(layer, objc.sel("setMasksToBounds:"), true);

        // Dedicated canvas layer: flipped so sublayer frames/positions use
        // the top-left origin of CanvasRect/CanvasPoint.
        const canvas_class = objc.getClass("CALayer");
        const canvas_layer = objc.sendId0(objc.sendId0(canvas_class, objc.sel("alloc")), objc.sel("init"));
        std.debug.assert(canvas_layer != null);
        objc.sendVoid1Rect(canvas_layer, objc.sel("setFrame:"), .{
            .origin = .{ .x = 0, .y = 0 },
            .size = .{ .width = frame_cocoa.size.width, .height = frame_cocoa.size.height },
        });
        objc.sendVoid1Bool(canvas_layer, objc.sel("setGeometryFlipped:"), true);
        objc.sendVoid1Bool(canvas_layer, objc.sel("setMasksToBounds:"), true);
        objc.sendVoid1F64(canvas_layer, objc.sel("setContentsScale:"), backing_scale);
        objc.sendVoid1Id(layer, objc.sel("addSublayer:"), canvas_layer);
        // The root layer now owns the canvas layer; keep only a borrowed pointer.
        objc.sendVoid0(canvas_layer, objc.sel("release"));

        objc.sendVoid1Id(content_view, objc.sel("setLayer:"), layer);
        objc.sendVoid1Bool(content_view, objc.sel("setWantsLayer:"), true);
        return .{
            .window = created,
            .layer = layer,
            .canvas_layer = canvas_layer,
            .backing_scale = backing_scale,
        };
    }

    pub fn show(self: *OverlayWindow) void {
        if (self.window == null) {
            return;
        }
        // An accessory app's borderless window is not ordered in front by
        // makeKeyAndOrderFront; orderFrontRegardless works across apps and
        // full-screen spaces.
        objc.sendVoid0(self.window, objc.sel("orderFrontRegardless"));
    }

    // Repositions/rescales the overlay if display metrics change.
    pub fn updateFrame(self: *OverlayWindow, frame_cocoa: c.CGRect, backing_scale: f64) void {
        if (self.window == null) {
            return;
        }
        self.backing_scale = backing_scale;
        const current = objc.sendRect0(self.window, objc.sel("frame"));
        if (!rectEqual(current, frame_cocoa)) {
            objc.sendVoid2RectBool(self.window, objc.sel("setFrame:display:"), frame_cocoa, false);
        }
        if (self.layer != null) {
            objc.sendVoid1F64(self.layer, objc.sel("setContentsScale:"), backing_scale);
        }
        if (self.canvas_layer != null) {
            objc.sendVoid1F64(self.canvas_layer, objc.sel("setContentsScale:"), backing_scale);
            objc.sendVoid1Rect(self.canvas_layer, objc.sel("setFrame:"), .{
                .origin = .{ .x = 0, .y = 0 },
                .size = .{ .width = frame_cocoa.size.width, .height = frame_cocoa.size.height },
            });
        }
    }

    // Re-queries the main screen and keeps the window/layer in sync with it.
    pub fn syncToMainScreen(self: *OverlayWindow) MainScreenMetrics {
        const metrics = mainScreenMetrics();
        self.backing_scale = metrics.backing_scale;
        if (self.window != null) {
            const current = objc.sendRect0(self.window, objc.sel("frame"));
            if (!rectEqual(current, metrics.main_frame_cocoa)) {
                objc.sendVoid2RectBool(self.window, objc.sel("setFrame:display:"), metrics.main_frame_cocoa, false);
            }
        }
        if (self.layer != null) {
            objc.sendVoid1F64(self.layer, objc.sel("setContentsScale:"), metrics.backing_scale);
        }
        if (self.canvas_layer != null) {
            objc.sendVoid1F64(self.canvas_layer, objc.sel("setContentsScale:"), metrics.backing_scale);
            objc.sendVoid1Rect(self.canvas_layer, objc.sel("setFrame:"), .{
                .origin = .{ .x = 0, .y = 0 },
                .size = .{
                    .width = metrics.main_frame_cocoa.size.width,
                    .height = metrics.main_frame_cocoa.size.height,
                },
            });
        }
        return metrics;
    }

    // The flipped canvas layer: top-left origin, y down.
    pub fn rootLayer(self: *const OverlayWindow) objc.Id {
        return if (self.canvas_layer != null) self.canvas_layer else self.layer;
    }

    // Drop the rasterized backing image and any sublayers so a hidden window
    // does not keep its backing store alive in WindowServer.
    pub fn clearLayer(self: *OverlayWindow) void {
        const target = self.rootLayer();
        if (target == null) {
            return;
        }
        const pool = objc.autoreleasePoolPush();
        defer objc.autoreleasePoolPop(pool);
        objc.beginTransactionDisableActions();
        defer objc.commitAndFlushTransaction();
        objc.sendVoid1Id(target, objc.sel("setContents:"), null);
        objc.sendVoid1Id(target, objc.sel("setSublayers:"), null);
    }

    pub fn hide(self: *OverlayWindow) void {
        self.clearLayer();
        if (self.window == null) {
            return;
        }
        objc.sendVoid1Id(self.window, objc.sel("orderOut:"), null);
    }

    pub fn setLayerImage(self: *OverlayWindow, image: c.CGImageRef) void {
        const target = self.rootLayer();
        if (target == null) {
            return;
        }
        objc.beginTransactionDisableActions();
        defer objc.commitAndFlushTransaction();
        objc.sendVoid1Id(target, objc.sel("setContents:"), image);
    }
};

fn rectEqual(a: c.CGRect, b: c.CGRect) bool {
    return a.origin.x == b.origin.x and a.origin.y == b.origin.y and
        a.size.width == b.size.width and a.size.height == b.size.height;
}

pub fn initializeApplication() void {
    const app_class = objc.getClass("NSApplication");
    const app = objc.sendId0(app_class, objc.sel("sharedApplication"));
    if (app == null) {
        return;
    }
    objc.sendVoid1I64(app, objc.sel("setActivationPolicy:"), 1); // accessory
}

pub fn mainScreenMetrics() MainScreenMetrics {
    const screen_class = objc.getClass("NSScreen");
    const screens = objc.sendId0(screen_class, objc.sel("screens"));
    const screen_count = if (screens != null) objc.sendLong0(screens, objc.sel("count")) else 0;
    var primary = c.CGRect{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0, .height = 0 } };
    var first_screen: objc.Id = null;
    if (screen_count > 0) {
        first_screen = objc.sendId1I64(screens, objc.sel("objectAtIndex:"), 0);
        if (first_screen != null) {
            primary = objc.sendRect0(first_screen, objc.sel("frame"));
        }
        // A connected display always has positive area.
        std.debug.assert(primary.size.width > 0);
        std.debug.assert(primary.size.height > 0);
    }
    // mainScreen is nil before NSApplication is initialized; fall back to the
    // first screen instead of messaging nil for geometry.
    var main_screen = objc.sendId0(screen_class, objc.sel("mainScreen"));
    if (main_screen == null) {
        main_screen = first_screen;
    }
    var main_frame = primary;
    var main_visible = primary;
    var scale: f64 = 0;
    if (main_screen != null) {
        main_frame = objc.sendRect0(main_screen, objc.sel("frame"));
        main_visible = objc.sendRect0(main_screen, objc.sel("visibleFrame"));
        scale = objc.sendDouble0(main_screen, objc.sel("backingScaleFactor"));
    }

    // Menu bar thickness from the visible frame inset (auto-hide aware).
    var menu_bar_height = main_frame.origin.y + main_frame.size.height - (main_visible.origin.y + main_visible.size.height);
    if (menu_bar_height < 24.0) {
        menu_bar_height = 24.0; // NSStatusBar.system.thickness
    }

    return .{
        .primary_frame_cocoa = primary,
        .primary_height_points = primary.size.height,
        .main_frame_cocoa = main_frame,
        .main_visible_frame_cocoa = main_visible,
        .menu_bar_height_points = menu_bar_height,
        .backing_scale = if (scale > 0) scale else 2.0,
    };
}

// Screen frame (Cocoa coordinates) as an AX rect on the primary display.
pub fn cocoaFrameToAXRect(frame: c.CGRect, primary_height_points: f64) geometry.AXRect {
    const cocoa = geometry.CocoaRect{ .x = frame.origin.x, .y = frame.origin.y, .width = frame.size.width, .height = frame.size.height };
    return geometry.cocoaRectToAXRect(cocoa, primary_height_points);
}
