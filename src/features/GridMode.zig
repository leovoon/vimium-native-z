const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const constants = @import("constants");
const geometry = @import("../core/geometry.zig");
const KeyMapping = @import("../core/KeyMapping.zig");
const Config = @import("../core/Config.zig").Config;
const BoundedList = @import("../core/BoundedList.zig").BoundedList;
const HintLabels = @import("../core/HintLabels.zig");
const SmoothScroller = @import("../core/SmoothScroller.zig").SmoothScroller;
const OverlayCanvas = @import("../render/OverlayCanvas.zig").OverlayCanvas;
const render = @import("../render/render.zig");
const window_host = @import("../platform/window_host.zig");
const event_dispatch = @import("../platform/event_dispatch.zig");
const input_source = @import("../platform/input_source.zig");
const system_io = @import("../platform/system_io.zig");
const objc = @import("../platform/objc.zig");

// Grid mode: labeled cell grid for mouse placement, then a mouse-control
// mode with hjkl movement, click/drag, and smooth scrolling.

pub const GridSubMode = enum {
    inactive,
    grid_select,
    mouse_control,
};

pub const GridModeDeps = struct {
    config: *Config,
    grid_window: *window_host.OverlayWindow,
    mouse_window: *window_host.OverlayWindow,
    grid_canvas: *OverlayCanvas,
    mouse_canvas: *OverlayCanvas,
    input_source: *input_source.InputSourceController,
    canvas_width_pt: f64,
    canvas_height_pt: f64,
    window_frame_ax: geometry.AXRect,
};

// One mutually exclusive action chosen by highest match score, so e.g.
// Shift+j (scroll down) always beats plain j (mouse down).
const GridAction = enum {
    none,
    close,
    mouse_left,
    mouse_down,
    mouse_up,
    mouse_right,
    scroll_left,
    scroll_down,
    scroll_up,
    scroll_right,
    scroll_page_down,
    scroll_page_up,
    scroll_full_down,
    scroll_full_up,
    enter_visual,
    left_click,
    right_click,
    reopen_grid_view,
};

pub const GridMode = struct {
    deps: GridModeDeps,
    sub_mode: GridSubMode = .inactive,
    search_query: BoundedList(u8, constants.hint_label_bytes_max) = .{},
    count_digits: BoundedList(u8, constants.count_prefix_digits_max) = .{},
    cursor_position: geometry.AXPoint = .{ .x = 0, .y = 0 },
    focused_rect: ?geometry.AXRect = null,
    is_dragging: bool = false,
    click_count: u32 = 0,
    last_click_time_ns: u64 = 0,
    smooth_scroller: SmoothScroller = .{},
    needs_grid_redraw: bool = false,
    needs_mouse_redraw: bool = false,
    // Vector renderers keep the overlay at zero pixel-buffer bytes; the
    // canvases below are fallbacks for extreme custom grids only.
    grid_scene: render.grid_layers.GridLayerScene = .{},
    grid_layers_attached: bool = false,
    mouse_scene: render.mouse_layers.MouseLayerScene = .{},
    mouse_layers_attached: bool = false,
    scroll_timer: c.CFRunLoopTimerRef = null,

    pub fn init(target: *GridMode, deps: GridModeDeps) void {
        // Apply every field default: `target` points at undefined storage, so
        // fields such as scroll_timer must not be read before assignment.
        target.* = .{ .deps = deps };
        SmoothScroller.init(&target.smooth_scroller);
    }

    pub fn deinit(self: *GridMode) void {
        self.stopScrollTimer();
    }

    pub fn matchesTrigger(self: *const GridMode, event: KeyMapping.KeyEvent) bool {
        if (self.deps.config.key_bindings.show_grid.matches(event)) {
            return true;
        }
        return self.deps.config.key_bindings.start_scroll.matches(event);
    }

    pub fn startGrid(self: *GridMode) void {
        const pool = objc.autoreleasePoolPush();
        defer objc.autoreleasePoolPop(pool);
        self.detachMouseLayers();
        self.detachGridLayers();
        self.sub_mode = .grid_select;
        self.search_query.clear();
        self.needs_grid_redraw = true;
        self.deps.input_source.selectAbcLayout(self.deps.config.abcLayoutSlice());
        // Grid and mouse can share one overlay window; hiding it after
        // showing the grid would tear the grid layers down again.
        if (self.deps.mouse_window != self.deps.grid_window) {
            self.deps.mouse_window.hide();
        }
        // Draw before ordering the window front so the first visible frame is
        // already correct (no stale flash).
        if (self.needs_grid_redraw) {
            self.drawGrid();
        }
        self.deps.grid_window.show();
    }

    pub fn startScroll(self: *GridMode, center: geometry.AXPoint) void {
        const pool = objc.autoreleasePoolPush();
        defer objc.autoreleasePoolPop(pool);
        self.detachGridLayers();
        self.sub_mode = .mouse_control;
        self.count_digits.clear();
        self.cursor_position = center;
        self.is_dragging = false;
        self.focused_rect = null;
        self.deps.grid_window.hide();
        self.needs_mouse_redraw = true;
        self.moveMouseTo(self.cursor_position, false);
        if (self.needs_mouse_redraw) {
            self.drawMouse();
        }
        self.deps.mouse_window.show();
    }

    pub fn abort(self: *GridMode) void {
        if (self.is_dragging) {
            event_dispatch.leftMouseUp(self.cursor_position, 0, 1);
            self.is_dragging = false;
        }
        self.stopScrollTimer();
        self.smooth_scroller.stop();
        self.deps.grid_window.hide();
        self.deps.mouse_window.hide();
        self.detachGridLayers();
        self.detachMouseLayers();
        self.sub_mode = .inactive;
        self.needs_grid_redraw = false;
        self.needs_mouse_redraw = false;
        self.deps.input_source.restorePreviousLayout();
    }

    pub fn handleEvent(self: *GridMode, event: KeyMapping.KeyEvent) bool {
        const pool = objc.autoreleasePoolPush();
        defer objc.autoreleasePoolPop(pool);
        const bindings = &self.deps.config.key_bindings;
        if (self.sub_mode == .inactive) {
            return false;
        }
        // Every state change that sets a redraw flag is flushed on exit.
        defer {
            if (self.needs_grid_redraw) {
                self.drawGrid();
            }
            if (self.needs_mouse_redraw) {
                self.drawMouse();
            }
        }
        if (bindings.close.matches(event)) {
            self.abort();
            return true;
        }
        if (self.sub_mode == .grid_select) {
            return self.handleGridSelect(event);
        }

        // Mouse control: exactly one action, chosen by highest match score.
        const action = self.chooseAction(event);
        if (action != .none) {
            self.performAction(action, event);
            return true;
        }
        const typed = event.characterSlice();
        if (typed.len == 1 and typed[0] >= '0' and typed[0] <= '9') {
            // Explicit bounded append: extra digits are ignored.
            if (!self.count_digits.isFull()) {
                self.count_digits.appendAssumeCapacity(typed[0]);
            }
        }
        return true;
    }

    fn chooseAction(self: *GridMode, event: KeyMapping.KeyEvent) GridAction {
        const b = &self.deps.config.key_bindings;
        const Candidate = struct { action: GridAction, binding: KeyMapping.KeyMapping };
        const candidates = [_]Candidate{
            .{ .action = .close, .binding = b.close },
            .{ .action = .mouse_left, .binding = b.mouse_left },
            .{ .action = .mouse_down, .binding = b.mouse_down },
            .{ .action = .mouse_up, .binding = b.mouse_up },
            .{ .action = .mouse_right, .binding = b.mouse_right },
            .{ .action = .scroll_left, .binding = b.scroll_left },
            .{ .action = .scroll_down, .binding = b.scroll_down },
            .{ .action = .scroll_up, .binding = b.scroll_up },
            .{ .action = .scroll_right, .binding = b.scroll_right },
            .{ .action = .scroll_page_down, .binding = b.scroll_page_down },
            .{ .action = .scroll_page_up, .binding = b.scroll_page_up },
            .{ .action = .scroll_full_down, .binding = b.scroll_full_down },
            .{ .action = .scroll_full_up, .binding = b.scroll_full_up },
            .{ .action = .enter_visual, .binding = b.enter_visual },
            .{ .action = .left_click, .binding = b.left_click },
            .{ .action = .right_click, .binding = b.right_click },
            .{ .action = .reopen_grid_view, .binding = b.reopen_grid_view },
        };
        var best: GridAction = .none;
        var best_score: i32 = -1;
        for (candidates) |candidate| {
            if (!candidate.binding.matches(event)) {
                continue;
            }
            const score = candidate.binding.matchScore(event);
            if (score > best_score) {
                best_score = score;
                best = candidate.action;
            }
        }
        return best;
    }

    fn performAction(self: *GridMode, action: GridAction, event: KeyMapping.KeyEvent) void {
        if (system_io.getEnvironmentVariable("VIMIUM_DIAG") != null) {
            system_io.printStdout("diag: grid action={s}\n", .{@tagName(action)});
        }
        const multiplier = self.currentMultiplier();
        const step: i32 = @intCast(self.deps.config.cursor_step_pixels);
        const scroll = self.deps.config.scroll;
        switch (action) {
            .none => return,
            .close => {
                self.abort();
                return;
            },
            .mouse_left => self.moveMouseRelative(-multiplier * step, 0),
            .mouse_down => self.moveMouseRelative(0, multiplier * step),
            .mouse_up => self.moveMouseRelative(0, -multiplier * step),
            .mouse_right => self.moveMouseRelative(multiplier * step, 0),
            .scroll_left => self.scrollRelative(-multiplier * scroll.horizontal_pixels, 0, true),
            .scroll_right => self.scrollRelative(multiplier * scroll.horizontal_pixels, 0, true),
            .scroll_down => self.scrollRelative(0, multiplier * scroll.vertical_pixels, true),
            .scroll_up => self.scrollRelative(0, -multiplier * scroll.vertical_pixels, true),
            .scroll_page_down => self.scrollRelative(
                0,
                multiplier * scroll.vertical_page_pixels,
                true,
            ),
            .scroll_page_up => self.scrollRelative(
                0,
                -multiplier * scroll.vertical_page_pixels,
                true,
            ),
            .scroll_full_down => self.scrollRelative(0, constants.max_scroll_delta_pixels, false),
            .scroll_full_up => self.scrollRelative(0, -constants.max_scroll_delta_pixels, false),
            .enter_visual => self.toggleDragging(),
            .left_click => self.handleClick(event),
            .right_click => event_dispatch.rightClick(
                self.cursor_position,
                event.modifiers.toCGEventFlags(),
            ),
            .reopen_grid_view => self.startGrid(),
        }
        self.count_digits.clear();
    }

    pub fn onSmoothScrollTick(self: *GridMode, now_ns: u64) void {
        const step = self.smooth_scroller.tick(now_ns);
        if (step.delta_x_pixels != 0 or step.delta_y_pixels != 0) {
            event_dispatch.postScroll(.{
                .delta_x = step.delta_x_pixels,
                .delta_y = step.delta_y_pixels,
                .continuous = true,
            });
        }
        if (step.is_finished) {
            self.stopScrollTimer();
        }
    }

    fn handleGridSelect(self: *GridMode, event: KeyMapping.KeyEvent) bool {
        const raw_typed = event.characterSlice();
        if (raw_typed.len == 0) {
            return true;
        }
        // Labels are lowercase; normalize so Shift/CapsLock still matches.
        var lowered: [constants.hint_label_bytes_max]u8 = undefined;
        const typed_len = @min(raw_typed.len, lowered.len);
        for (raw_typed[0..typed_len], 0..) |byte, index| {
            lowered[index] = std.ascii.toLower(byte);
        }
        const typed = lowered[0..typed_len];
        var candidate_buffer: [constants.hint_label_bytes_max]u8 = undefined;
        const candidate_len = @min(self.search_query.count + typed.len, candidate_buffer.len);
        @memcpy(candidate_buffer[0..self.search_query.count], self.search_query.constSlice());
        @memcpy(candidate_buffer[self.search_query.count..candidate_len], typed[0 .. candidate_len - self.search_query.count]);

        const total_cells = self.deps.config.grid.rows * self.deps.config.grid.cols;
        const alphabet = self.deps.config.hintCharsSlice();
        var matched_count: u32 = 0;
        var exact_index: i32 = -1;
        var cell_index: u32 = 0;
        while (cell_index < total_cells) : (cell_index += 1) {
            const label = HintLabels.labelAt(alphabet, total_cells, cell_index);
            if (label.startsWith(candidate_buffer[0..candidate_len])) {
                matched_count += 1;
                if (label.eql(candidate_buffer[0..candidate_len])) {
                    exact_index = @intCast(cell_index);
                }
            }
        }
        if (matched_count == 0) {
            self.abort();
            return true;
        }
        appendQuery(&self.search_query, typed);
        self.needs_grid_redraw = true;
        if (exact_index >= 0) {
            const index: u32 = @intCast(exact_index);
            const col = index % self.deps.config.grid.cols;
            const row = index / self.deps.config.grid.cols;
            const cell_width = self.deps.canvas_width_pt / @as(f64, @floatFromInt(self.deps.config.grid.cols));
            const cell_height = self.deps.canvas_height_pt / @as(f64, @floatFromInt(self.deps.config.grid.rows));
            const origin = self.deps.window_frame_ax.origin;
            const cell_x = @as(f64, @floatFromInt(col)) * cell_width;
            const cell_y = @as(f64, @floatFromInt(row)) * cell_height;
            const x = origin.x + cell_x + cell_width / 2;
            const y = origin.y + cell_y + cell_height / 2;
            // The Swift reference clears focusedRect after a grid pick, so
            // the mouse overlay outlines the full screen (not the chosen cell).
            self.focused_rect = null;
            self.sub_mode = .mouse_control;
            self.count_digits.clear();
            self.needs_grid_redraw = false;
            self.needs_mouse_redraw = true;
            self.cursor_position = .{ .x = x, .y = y };
            self.moveMouseTo(self.cursor_position, false);
            self.deps.grid_window.hide();
            self.detachGridLayers();
            self.drawMouse();
            self.deps.mouse_window.show();
        }
        return true;
    }

    fn currentMultiplier(self: *GridMode) i32 {
        if (self.count_digits.count == 0) {
            return 1;
        }
        var value: i32 = 0;
        for (self.count_digits.constSlice()) |digit| {
            value = value * 10 + @as(i32, digit - '0');
            if (value > constants.count_prefix_value_max) {
                return constants.count_prefix_value_max;
            }
        }
        return value;
    }

    fn moveMouseRelative(self: *GridMode, delta_x: i32, delta_y: i32) void {
        var next = self.cursor_position;
        next.x += @floatFromInt(delta_x);
        next.y += @floatFromInt(delta_y);
        // Clamp to the overlay window's AX bounds.
        const frame = self.deps.window_frame_ax;
        next.x = @max(frame.minX(), @min(next.x, frame.maxX()));
        next.y = @max(frame.minY(), @min(next.y, frame.maxY()));
        self.cursor_position = next;
        self.moveMouseTo(next, self.is_dragging);
        self.needs_mouse_redraw = true;
    }

    fn moveMouseTo(self: *GridMode, point: geometry.AXPoint, dragging: bool) void {
        _ = self;
        if (dragging) {
            event_dispatch.moveMouse(point, c.kCGEventLeftMouseDragged);
        } else {
            event_dispatch.moveMouse(point, c.kCGEventMouseMoved);
        }
    }

    fn toggleDragging(self: *GridMode) void {
        self.is_dragging = !self.is_dragging;
        if (self.is_dragging) {
            event_dispatch.leftMouseDown(self.cursor_position, 0, 1);
            if (self.deps.config.jiggle_when_dragging) {
                self.moveMouseRelative(5, 0);
                self.moveMouseRelative(-5, 0);
            }
        } else {
            event_dispatch.leftMouseUp(self.cursor_position, 0, 1);
        }
        self.needs_mouse_redraw = true;
    }

    fn handleClick(self: *GridMode, event: KeyMapping.KeyEvent) void {
        const now_ns = system_io.nowNs();
        if (self.last_click_time_ns != 0 and
            now_ns - self.last_click_time_ns < constants.double_click_window_ms * 1_000_000)
        {
            self.click_count += 1;
        } else {
            self.click_count = 1;
        }
        self.last_click_time_ns = now_ns;
        const safe_count: i64 = if (self.click_count == 0) 1 else self.click_count;
        event_dispatch.leftClick(self.cursor_position, event.modifiers.toCGEventFlags(), safe_count);
        self.is_dragging = false;
        self.needs_mouse_redraw = true;
    }

    fn scrollRelative(self: *GridMode, delta_x: i32, delta_y: i32, smooth: bool) void {
        const duration_ms = self.deps.config.scroll.smooth_duration_ms;
        if (smooth and duration_ms > 0) {
            self.smooth_scroller.enqueue(.{
                .delta_x_pixels = -delta_x,
                .delta_y_pixels = -delta_y,
                .duration_ms = duration_ms,
                .now_ns = system_io.nowNs(),
            });
            self.startScrollTimer();
        } else {
            self.smooth_scroller.stop();
            self.stopScrollTimer();
            event_dispatch.postScroll(.{ .delta_x = -delta_x, .delta_y = -delta_y, .continuous = false });
        }
    }

    fn startScrollTimer(self: *GridMode) void {
        if (self.scroll_timer != null) {
            return;
        }
        // CFRunLoopTimerCreate copies this context; info stays valid because
        // GridMode outlives the timer.
        var context: c.CFRunLoopTimerContext = .{
            .version = 0,
            .info = self,
            .retain = null,
            .release = null,
            .copyDescription = null,
        };
        const timer = c.CFRunLoopTimerCreate(
            null,
            c.CFAbsoluteTimeGetCurrent(),
            @as(f64, @floatFromInt(constants.smooth_scroll_frame_interval_ns)) / 1_000_000_000,
            0,
            0,
            scrollTimerCallback,
            &context,
        );
        self.scroll_timer = timer;
        c.CFRunLoopAddTimer(c.CFRunLoopGetMain(), timer, c.kCFRunLoopCommonModes);
    }

    fn stopScrollTimer(self: *GridMode) void {
        if (self.scroll_timer != null) {
            c.CFRunLoopTimerInvalidate(self.scroll_timer);
            c.CFRelease(self.scroll_timer);
            self.scroll_timer = null;
        }
    }

    fn scrollTimerCallback(timer: c.CFRunLoopTimerRef, info: ?*anyopaque) callconv(.c) void {
        _ = timer;
        const self: *GridMode = @ptrCast(@alignCast(info.?));
        self.onSmoothScrollTick(system_io.nowNs());
    }

    fn detachGridLayers(self: *GridMode) void {
        self.grid_layers_attached = false;
        self.grid_scene.detach();
    }

    fn detachMouseLayers(self: *GridMode) void {
        self.mouse_layers_attached = false;
        self.mouse_scene.detach();
    }

    pub fn drawGrid(self: *GridMode) void {
        if (!self.needs_grid_redraw) {
            return;
        }
        self.needs_grid_redraw = false;
        const total_cells = self.deps.config.grid.rows * self.deps.config.grid.cols;
        if (total_cells <= 2500) {
            if (!self.grid_layers_attached) {
                self.grid_scene.attach(
                    self.deps.grid_window.rootLayer(),
                    .{
                        .rows = self.deps.config.grid.rows,
                        .cols = self.deps.config.grid.cols,
                        .alphabet = self.deps.config.hintCharsSlice(),
                        .font_size_pt = self.deps.config.grid.font_size_points,
                        .font_family = self.deps.config.fontFamilySlice(),
                        .letter_spacing_pt = self.deps.config.letter_spacing_points,
                        .background = self.deps.config.hint_background_color,
                        .foreground = self.deps.config.hint_foreground_color,
                        .canvas_width_pt = self.deps.canvas_width_pt,
                        .canvas_height_pt = self.deps.canvas_height_pt,
                        .backing_scale = self.deps.grid_window.backing_scale,
                    },
                ) catch {
                    // Fall through to the raster path.
                    self.rasterGrid();
                    return;
                };
                self.grid_layers_attached = true;
            } else {
                self.grid_scene.filter(
                    self.deps.config.hintCharsSlice(),
                    self.search_query.constSlice(),
                );
            }
            return;
        }
        self.rasterGrid();
    }

    fn rasterGrid(self: *GridMode) void {
        const canvas = self.deps.grid_canvas;
        canvas.resizeIfNeeded(
            std.heap.page_allocator,
            self.deps.canvas_width_pt,
            self.deps.canvas_height_pt,
            self.deps.grid_window.backing_scale,
        ) catch return;
        canvas.clear();
        render.grid_renderer.renderGrid(canvas, .{
            .rows = self.deps.config.grid.rows,
            .cols = self.deps.config.grid.cols,
            .font_size_pt = self.deps.config.grid.font_size_points,
            .font_family = self.deps.config.fontFamilySlice(),
            .letter_spacing_pt = self.deps.config.letter_spacing_points,
            .background = self.deps.config.hint_background_color,
            .foreground = self.deps.config.hint_foreground_color,
            .search_query = self.search_query.constSlice(),
            .canvas_width_pt = self.deps.canvas_width_pt,
            .canvas_height_pt = self.deps.canvas_height_pt,
            .alphabet = self.deps.config.hintCharsSlice(),
        });
        const image = canvas.createCGImage();
        self.deps.grid_window.setLayerImage(image);
        c.CGImageRelease(image);
    }

    pub fn drawMouse(self: *GridMode) void {
        if (!self.needs_mouse_redraw) {
            return;
        }
        self.needs_mouse_redraw = false;
        const focused_canvas: ?geometry.CanvasRect = if (self.focused_rect) |rect|
            geometry.axRectToCanvasRect(rect, self.deps.window_frame_ax)
        else
            null;
        const cursor_canvas = geometry.axPointToCanvasPoint(
            self.cursor_position,
            self.deps.window_frame_ax,
        );
        if (!self.mouse_layers_attached) {
            self.mouse_scene.attach(self.deps.mouse_window.rootLayer(), .{
                .cursor_position_canvas = cursor_canvas,
                .dragging = self.is_dragging,
                .color_normal = self.deps.config.mouse.color_normal,
                .color_visual = self.deps.config.mouse.color_visual,
                .outline_color = self.deps.config.mouse.outline_color,
                .outline_width_pt = self.deps.config.mouse.outline_width_points,
                .cursor_size_pt = self.deps.config.mouse.cursor_size_points,
                .focused_rect_canvas = focused_canvas,
                .canvas_width_pt = self.deps.canvas_width_pt,
                .canvas_height_pt = self.deps.canvas_height_pt,
            });
            if (!self.mouse_scene.attached) {
                self.rasterMouse();
                return;
            }
            self.mouse_layers_attached = true;
            return;
        }
        self.mouse_scene.update(
            cursor_canvas,
            self.is_dragging,
            focused_canvas,
            self.deps.canvas_width_pt,
            self.deps.canvas_height_pt,
        );
    }

    fn rasterMouse(self: *GridMode) void {
        const canvas = self.deps.mouse_canvas;
        canvas.resizeIfNeeded(
            std.heap.page_allocator,
            self.deps.canvas_width_pt,
            self.deps.canvas_height_pt,
            self.deps.mouse_window.backing_scale,
        ) catch return;
        canvas.clear();
        const focused_canvas: ?geometry.CanvasRect = if (self.focused_rect) |rect|
            geometry.axRectToCanvasRect(rect, self.deps.window_frame_ax)
        else
            null;
        render.mouse_renderer.renderMouseOverlay(canvas, .{
            .cursor_position_canvas = geometry.axPointToCanvasPoint(
                self.cursor_position,
                self.deps.window_frame_ax,
            ),
            .dragging = self.is_dragging,
            .color_normal = self.deps.config.mouse.color_normal,
            .color_visual = self.deps.config.mouse.color_visual,
            .outline_color = self.deps.config.mouse.outline_color,
            .outline_width_pt = self.deps.config.mouse.outline_width_points,
            .cursor_size_pt = self.deps.config.mouse.cursor_size_points,
            .focused_rect_canvas = focused_canvas,
            .canvas_width_pt = self.deps.canvas_width_pt,
            .canvas_height_pt = self.deps.canvas_height_pt,
        });
        const image = canvas.createCGImage();
        self.deps.mouse_window.setLayerImage(image);
        c.CGImageRelease(image);
    }
};

fn appendQuery(query: *BoundedList(u8, constants.hint_label_bytes_max), typed: []const u8) void {
    for (typed) |byte| {
        query.append(byte) catch break;
    }
}
