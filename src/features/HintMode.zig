const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const constants = @import("constants");
const geometry = @import("../core/geometry.zig");
const KeyMapping = @import("../core/KeyMapping.zig");
const Config = @import("../core/Config.zig").Config;
const BoundedList = @import("../core/BoundedList.zig").BoundedList;
const AXNode = @import("../core/AXNode.zig").AXNode;
const HintElement = @import("../core/AXElement.zig").HintElement;
const AXElement = @import("../core/AXElement.zig");
const TraversalOptions = @import("../core/AXElement.zig").TraversalOptions;
const MenuBarScanner = @import("../core/MenuBarScanner.zig");
const MenuBarItem = MenuBarScanner.MenuBarItem;
const HintLabels = @import("../core/HintLabels.zig");
const TraversalRecorder = @import("../core/TraversalRecorder.zig").TraversalRecorder;
const TraversalRecorderEntry = @import("../core/TraversalRecorder.zig").Entry;
const BenchTimeline = @import("../core/BenchTimeline.zig").BenchTimeline;
const OverlayCanvas = @import("../render/OverlayCanvas.zig").OverlayCanvas;
const render = @import("../render/render.zig");
const ax_bridge = @import("../platform/ax_bridge.zig");
const menu_bar_host = @import("../platform/menu_bar_host.zig");
const window_host = @import("../platform/window_host.zig");
const event_dispatch = @import("../platform/event_dispatch.zig");
const clipboard = @import("../platform/clipboard.zig");
const input_source = @import("../platform/input_source.zig");
const system_io = @import("../platform/system_io.zig");
const objc = @import("../platform/objc.zig");

// Hint mode: typed label selection (click/copy), search mode with
// occurrence cycling, z-index inversion, and menu-bar hints.

pub const HintSubMode = enum {
    inactive,
    loading,
    label_select,
    search,
};

const HintAction = enum {
    none,
    close,
    toggle_z_index,
    enter_search_mode,
    next_search,
    prev_search,
    select_occurrence,
    drop_last_search_char,
};

pub const HintModeDeps = struct {
    config: *Config,
    hints_window: *window_host.OverlayWindow,
    canvas: *OverlayCanvas,
    recorder: *TraversalRecorder,
    input_source: *input_source.InputSourceController,
    menubar_rect: geometry.AXRect,
    primary_height_points: f64,
    window_frame_ax: geometry.AXRect,
    recorder_entries: []TraversalRecorderEntry,
};

pub const HintMode = struct {
    deps: HintModeDeps,
    sub_mode: HintSubMode = .inactive,
    copy_mode: bool = false,
    z_index_inverted: bool = false,
    search_query: BoundedList(u8, constants.search_query_bytes_max) = .{},
    search_selected_index: i32 = -1,
    hints: BoundedList(HintElement, constants.hint_count_max) = .{},
    labels: BoundedList(HintLabels.HintLabel, constants.hint_count_max) = .{},
    // Vector renderer: one shared glyph atlas plus per-hint CALayers. The
    // full-screen bitmap canvas is only a fallback when layer setup fails.
    layer_scene: render.hint_layers.HintLayerScene = .{},
    layers_attached: bool = false,
    active_generation_id: u64 = 0,
    cancel_requested: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    needs_redraw: bool = false,
    // Lives for the whole hint session: hint text slices and the menu-bar
    // scan buffers stay valid until the session is aborted.
    traversal_arena: std.heap.ArenaAllocator = undefined,
    traversal_trigger_source: c.CFRunLoopSourceRef = null,

    pub fn init(target: *HintMode, deps: HintModeDeps) void {
        // `target` is undefined storage: apply defaults before touching any
        // field (cancel_requested, trigger source, z-order state, ...).
        target.* = .{ .deps = deps };
        target.traversal_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        var context = c.CFRunLoopSourceContext{
            .version = 0,
            .info = target,
            .retain = null,
            .release = null,
            .copyDescription = null,
            .equal = null,
            .hash = null,
            .schedule = null,
            .cancel = null,
            .perform = traversalTriggerPerform,
        };
        target.traversal_trigger_source = c.CFRunLoopSourceCreate(null, 0, &context);
        if (target.traversal_trigger_source != null) {
            c.CFRunLoopAddSource(
                c.CFRunLoopGetMain(),
                target.traversal_trigger_source,
                c.kCFRunLoopCommonModes,
            );
        }
    }

    pub fn deinit(self: *HintMode) void {
        self.releaseHints();
        if (self.traversal_trigger_source != null) {
            c.CFRunLoopSourceInvalidate(self.traversal_trigger_source);
            c.CFRelease(self.traversal_trigger_source);
            self.traversal_trigger_source = null;
        }
        self.traversal_arena.deinit();
    }

    // Drains AX references and recycles the session arena. Only safe when no
    // hint is on screen anymore.
    fn resetSessionResources(self: *HintMode) void {
        // Return every traversal page to the OS instead of keeping the
        // arena's high-water mark mapped for the life of the process.
        _ = self.traversal_arena.reset(.free_all);
    }

    // Every hint in `self.hints` owns one +1 AXUIElementRef. Release exactly
    // once, wherever a session ends.
    fn releaseHints(self: *HintMode) void {
        for (self.hints.constSlice()) |hint| {
            hint.raw_node.release();
        }
        self.hints.clear();
    }

    pub fn matchesTrigger(self: *const HintMode, event: KeyMapping.KeyEvent) bool {
        if (self.deps.config.key_bindings.show_hints.matches(event)) {
            return true;
        }
        return self.deps.config.key_bindings.show_copy_hints.matches(event);
    }

    pub fn start(self: *HintMode, event: KeyMapping.KeyEvent, frontmost_window: ?AXNode) void {
        _ = frontmost_window;
        self.detachLayers();
        self.releaseHints();
        self.resetSessionResources();
        self.copy_mode = self.deps.config.key_bindings.show_copy_hints.matches(event);
        self.sub_mode = .loading;
        self.z_index_inverted = false;
        self.search_query.clear();
        self.search_selected_index = -1;
        self.labels.clear();
        self.active_generation_id += 1;
        self.needs_redraw = true;
        diagLog("hint_mode start copy_mode={}", .{self.copy_mode});
        self.deps.input_source.selectAbcLayout(self.deps.config.abcLayoutSlice());
        // Hand the slow AX traversal to the main run loop so the event tap
        // returns immediately and cannot be disabled for timing out.
        if (self.traversal_trigger_source != null) {
            c.CFRunLoopSourceSignal(self.traversal_trigger_source);
            c.CFRunLoopWakeUp(c.CFRunLoopGetMain());
        } else {
            self.runTraversal();
        }
    }

    fn traversalTriggerPerform(info: ?*anyopaque) callconv(.c) void {
        const self: *HintMode = @ptrCast(@alignCast(info.?));
        if (self.sub_mode != .loading) {
            return;
        }
        self.runTraversal();
    }

    pub fn runTraversal(self: *HintMode) void {
        const pool = objc.autoreleasePoolPush();
        defer objc.autoreleasePoolPop(pool);
        const arena = self.traversal_arena.allocator();
        self.cancel_requested.store(false, .release);
        const debug = self.deps.config.debug_enabled;

        var timeline: BenchTimeline = undefined;
        if (debug) {
            BenchTimeline.init(&timeline, .{
                .name = "hint",
                .start_ns = system_io.nowNs(),
                .debug_enabled = true,
                .printer = benchPrint,
                .printer_ctx = @ptrCast(&bench_io_context),
                .now = benchNow,
                .now_ctx = @ptrCast(&bench_io_context),
            });
            self.deps.recorder.begin(true, self.deps.recorder_entries);
        }

        var window_found = false;
        const pid = ax_bridge.frontmostAppPid();
        if (pid) |process_id| {
            if (ax_bridge.frontmostFocusedWindow(process_id)) |window_node| {
                window_found = true;
                const options = TraversalOptions{
                    .window_bound = self.deps.menubar_rect,
                    .status_bar_height_points = self.statusBarHeightPoints(),
                    .hint_text_enabled = self.deps.config.hint_text_enabled,
                    .small_node_threshold = self.deps.config.small_node_threshold,
                    .ignore_empty_depth = self.deps.config.ignore_empty_depth,
                    .cancel_requested = &self.cancel_requested,
                    .recorder = if (debug) self.deps.recorder else null,
                    .bench = if (debug) &timeline else null,
                };
                // Hint nodes are collected straight into the session list:
                // each appended hint owns its AX reference, so there is no
                // second full-size list on the main thread stack and no
                // aliased ownership to unwind afterwards.
                AXElement.findVisibleHints(window_node, options, arena, &self.hints);
            }
        }
        diagLog("frontmost pid={?d} window_found={}", .{ pid, window_found });
        if (debug) {
            timeline.mark("window");
        }

        var menu_bar_hints: BoundedList(HintElement, constants.menu_bar_item_count_max) = .{};
        if (self.deps.config.hint_menu_bar_enabled and !geometry.rectIsEmpty(self.deps.menubar_rect)) {
            var items: BoundedList(MenuBarItem, constants.menu_bar_item_count_max) = .{};
            menu_bar_host.scanMenuBar(self.deps.menubar_rect, arena, &items);
            MenuBarScanner.buildMenuBarHints(items.constSlice(), arena, &menu_bar_hints);
        }
        if (debug) {
            timeline.mark("menu_bar");
        }

        const window_count = self.hints.count;
        const menu_count = menu_bar_hints.count;
        for (menu_bar_hints.constSlice()) |hint| {
            self.hints.append(hint) catch hint.raw_node.release();
        }
        self.finalizeHints();
        diagLog("traversal window_hints={d} menu_bar_hints={d} deduped={d} labels={d}", .{
            window_count,
            menu_count,
            self.hints.count,
            self.labels.count,
        });
        self.draw();
        if (debug) {
            timeline.mark("draw");
            self.deps.recorder.flush();
        }
        if (self.hints.count == 0) {
            diagLog("abort reason=no_hints", .{});
            self.abort();
            return;
        }
        self.deps.hints_window.show();
        diagLog("window shown", .{});
    }

    pub fn abort(self: *HintMode) void {
        self.cancel_requested.store(true, .release);
        self.deps.hints_window.hide();
        self.detachLayers();
        self.sub_mode = .inactive;
        self.releaseHints();
        self.labels.clear();
        self.deps.input_source.restorePreviousLayout();
        self.resetSessionResources();
    }

    fn finalizeHints(self: *HintMode) void {
        AXElement.deduplicateHintsByPoint(
            &self.hints,
            if (self.deps.config.debug_enabled) self.deps.recorder else null,
        );

        self.labels.clear();
        const requested = @max(self.hints.count, 1);
        const count = HintLabels.generateLabels(.{
            .alphabet = self.deps.config.hintCharsSlice(),
            .requested_count = requested,
            .output = self.labels.items_buffer[0..self.labels.items_buffer.len],
        }) catch 0;
        self.labels.count = @min(count, self.hints.count);
        self.sub_mode = .label_select;
        self.needs_redraw = true;
    }

    pub fn handleEvent(self: *HintMode, event: KeyMapping.KeyEvent) bool {
        const pool = objc.autoreleasePoolPush();
        defer objc.autoreleasePoolPop(pool);
        if (self.sub_mode == .inactive) {
            return false;
        }
        if (self.sub_mode == .loading) {
            // Traversal is in flight: only close is honored, every other key
            // is swallowed without aborting so the session cannot get stuck.
            if (self.deps.config.key_bindings.close.matches(event)) {
                self.abort();
            }
            return true;
        }

        const action = self.chooseAction(event);
        switch (action) {
            .none => {},
            .close => {
                self.abort();
                return true;
            },
            .toggle_z_index => {
                self.z_index_inverted = !self.z_index_inverted;
                self.needs_redraw = true;
                self.draw();
                return true;
            },
            .enter_search_mode => {
                self.sub_mode = .search;
                self.search_query.clear();
                self.search_selected_index = -1;
                self.populateSearchTerms();
                self.deps.input_source.restorePreviousLayout();
                self.needs_redraw = true;
                self.draw();
                return true;
            },
            .next_search => {
                self.focusOccurrence(1);
                self.needs_redraw = true;
                self.draw();
                return true;
            },
            .prev_search => {
                self.focusOccurrence(-1);
                self.needs_redraw = true;
                self.draw();
                return true;
            },
            .select_occurrence => {
                if (self.search_selected_index >= 0 and
                    self.search_selected_index < @as(i32, @intCast(self.hints.count)))
                {
                    // selectHint aborts the session; do not redraw afterwards.
                    self.selectHint(@intCast(self.search_selected_index), event, true);
                }
                return true;
            },
            .drop_last_search_char => {
                _ = self.search_query.pop();
                self.updateSearchSelection();
                self.needs_redraw = true;
                self.draw();
                return true;
            },
        }

        const typed = event.characterSlice();
        if (typed.len == 0) {
            return true;
        }
        if (self.sub_mode == .search) {
            // '/' and other characters are appended while search is active.
            appendQuery(&self.search_query, typed);
            self.updateSearchSelection();
            self.needs_redraw = true;
            self.draw();
            return true;
        }

        // Label select: labels are lowercase, so normalize Shift/CapsLock.
        var lowered: [constants.hint_label_bytes_max]u8 = undefined;
        const typed_len = @min(typed.len, lowered.len);
        for (typed[0..typed_len], 0..) |byte, index| {
            lowered[index] = std.ascii.toLower(byte);
        }
        const normalized = lowered[0..typed_len];

        var candidate_buffer: [constants.hint_label_bytes_max]u8 = undefined;
        const candidate_len = @min(
            @as(usize, self.search_query.count) + normalized.len,
            candidate_buffer.len,
        );
        @memcpy(candidate_buffer[0..self.search_query.count], self.search_query.constSlice());
        @memcpy(
            candidate_buffer[self.search_query.count..candidate_len],
            normalized[0 .. candidate_len - self.search_query.count],
        );

        var matched_any = false;
        var exact_index: i32 = -1;
        for (self.labels.constSlice(), 0..) |label, index| {
            if (label.startsWith(candidate_buffer[0..candidate_len])) {
                matched_any = true;
                if (label.eql(candidate_buffer[0..candidate_len])) {
                    exact_index = @intCast(index);
                }
            }
        }
        if (!matched_any) {
            self.abort();
            return true;
        }
        appendQuery(&self.search_query, normalized);
        self.needs_redraw = true;
        if (exact_index >= 0 and exact_index < @as(i32, @intCast(self.hints.count))) {
            self.selectHint(@intCast(exact_index), event, false);
            return true;
        }
        self.draw();
        return true;
    }

    fn chooseAction(self: *HintMode, event: KeyMapping.KeyEvent) HintAction {
        const b = &self.deps.config.key_bindings;
        const Candidate = struct { action: HintAction, binding: KeyMapping.KeyMapping };
        var candidates: [8]Candidate = undefined;
        var count: usize = 0;
        const add = struct {
            fn append(
                list: *[8]Candidate,
                list_count: *usize,
                action: HintAction,
                binding: KeyMapping.KeyMapping,
            ) void {
                list[list_count.*] = .{ .action = action, .binding = binding };
                list_count.* += 1;
            }
        }.append;
        add(&candidates, &count, .close, b.close);
        add(&candidates, &count, .toggle_z_index, b.toggle_z_index);
        if (self.sub_mode == .search) {
            add(&candidates, &count, .next_search, b.next_search_occurrence);
            add(&candidates, &count, .prev_search, b.prev_search_occurrence);
            add(&candidates, &count, .select_occurrence, b.select_occurrence);
            add(&candidates, &count, .drop_last_search_char, b.drop_last_search_char);
        } else {
            add(&candidates, &count, .enter_search_mode, b.enter_search_mode);
        }

        var best: HintAction = .none;
        var best_score: i32 = -1;
        for (candidates[0..count]) |candidate| {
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

    fn statusBarHeightPoints(self: *HintMode) f64 {
        if (self.deps.menubar_rect.size.height > 0) {
            return self.deps.menubar_rect.size.height;
        }
        return 24.0;
    }

    fn populateSearchTerms(self: *HintMode) void {
        const arena = self.traversal_arena.allocator();
        for (self.hints.items_buffer[0..self.hints.count]) |*hint| {
            const text = AXElement.ownTextForNode(hint.raw_node, arena) orelse
                AXElement.copyTextForNode(hint.raw_node, arena) orelse "";
            var buffer: [256]u8 = undefined;
            hint.search_term = arena.dupe(u8, lowercasedNoSpaces(text, &buffer)) catch "";
        }
    }

    fn detachLayers(self: *HintMode) void {
        self.layers_attached = false;
        self.layer_scene.detach();
    }

    pub fn draw(self: *HintMode) void {
        if (!self.needs_redraw) {
            return;
        }
        self.needs_redraw = false;
        const search = self.search_query.constSlice();
        const canvas_width_pt = self.deps.window_frame_ax.size.width;
        const canvas_height_pt = self.deps.window_frame_ax.size.height;
        if (self.layers_attached) {
            // Hot path: only flip hidden/opacity/zPosition on existing layers.
            self.layer_scene.updateVisibilityAndZOrder(.{
                .search_query = search,
                .is_search_mode = self.sub_mode == .search,
                .z_index_inverted = self.z_index_inverted,
                .selected_index = self.search_selected_index,
            });
            self.updateSearchBar(search, canvas_width_pt);
            diagLog("draw hints={d} layers=update", .{self.hints.count});
            return;
        }

        if (self.attachLayers(canvas_width_pt, canvas_height_pt)) {
            self.updateSearchBar(search, canvas_width_pt);
            diagLog("draw hints={d} layers=attach", .{self.hints.count});
            return;
        }

        // Fallback: rasterize into the overlay canvas.
        const canvas = self.deps.canvas;
        canvas.resizeIfNeeded(
            std.heap.page_allocator,
            canvas_width_pt,
            canvas_height_pt,
            self.deps.hints_window.backing_scale,
        ) catch return;
        canvas.clear();
        render.hint_renderer.renderHints(canvas, .{
            .hints = self.hints.constSlice(),
            .labels = self.labels.constSlice(),
            .search_query = search,
            .z_index_inverted = self.z_index_inverted,
            .canvas_width_pt = canvas.width_points,
            .canvas_height_pt = canvas.height_points,
            .window_frame_ax = self.deps.window_frame_ax,
            .is_search_mode = self.sub_mode == .search,
            .search_selected_index = self.search_selected_index,
            .font_family = self.deps.config.fontFamilySlice(),
            .font_size_pt = self.deps.config.hint_font_size_points,
            .letter_spacing_pt = self.deps.config.letter_spacing_points,
            .triangle_height_pt = self.deps.config.hint_triangle_height_points,
            .background = self.deps.config.hint_background_color,
            .foreground = self.deps.config.hint_foreground_color,
            .border = self.deps.config.hint_border_color,
            .show_borders = self.deps.config.hint_border_color.alpha > 0,
        });
        const image = canvas.createCGImage();
        const image_nonnull = image != null;
        if (image != null) {
            self.deps.hints_window.setLayerImage(image);
            c.CGImageRelease(image);
        }
        diagLog("draw hints={d} canvas={d}x{d}px image_nonnull={}", .{
            self.hints.count,
            canvas.width_pixels,
            canvas.height_pixels,
            image_nonnull,
        });
    }

    fn updateSearchBar(self: *HintMode, search: []const u8, canvas_width_pt: f64) void {
        self.layer_scene.updateSearchBar(self.deps.hints_window.rootLayer(), .{
            .visible = self.sub_mode == .search,
            .query = search,
            .letter_spacing_pt = self.deps.config.letter_spacing_points,
            .font_size_pt = self.deps.config.hint_font_size_points,
            .canvas_width_pt = canvas_width_pt,
        });
    }

    fn attachLayers(self: *HintMode, canvas_width_pt: f64, canvas_height_pt: f64) bool {
        if (canvas_width_pt <= 0 or canvas_height_pt <= 0) {
            return false;
        }
        self.layer_scene.attach(
            self.deps.hints_window.rootLayer(),
            self.traversal_arena.allocator(),
            .{
                .hints = self.hints.constSlice(),
                .labels = self.labels.constSlice(),
                .window_frame_ax = self.deps.window_frame_ax,
                .canvas_width_pt = canvas_width_pt,
                .canvas_height_pt = canvas_height_pt,
                .font_family = self.deps.config.fontFamilySlice(),
                .font_size_pt = self.deps.config.hint_font_size_points,
                .letter_spacing_pt = self.deps.config.letter_spacing_points,
                .triangle_height_pt = self.deps.config.hint_triangle_height_points,
                .background = self.deps.config.hint_background_color,
                .foreground = self.deps.config.hint_foreground_color,
                .border = self.deps.config.hint_border_color,
                .show_borders = self.deps.config.hint_border_color.alpha > 0,
                .backing_scale = self.deps.hints_window.backing_scale,
            },
        ) catch return false;
        self.layers_attached = true;
        return true;
    }

    fn updateSearchSelection(self: *HintMode) void {
        var buffer: [constants.search_query_bytes_max]u8 = undefined;
        const search = lowercasedNoSpaces(self.search_query.constSlice(), &buffer);
        self.search_selected_index = -1;
        if (search.len == 0) {
            return;
        }
        for (self.hints.constSlice(), 0..) |hint, index| {
            if (searchTermContains(hint, search)) {
                self.search_selected_index = @intCast(index);
                return;
            }
        }
    }

    fn focusOccurrence(self: *HintMode, direction: i32) void {
        if (self.search_selected_index < 0) {
            self.updateSearchSelection();
            if (self.search_selected_index < 0) {
                return;
            }
            return;
        }
        var buffer: [constants.search_query_bytes_max]u8 = undefined;
        const search = lowercasedNoSpaces(self.search_query.constSlice(), &buffer);
        var matched: [constants.hint_count_max]u32 = undefined;
        var matched_count: u32 = 0;
        for (self.hints.constSlice(), 0..) |hint, index| {
            if (searchTermContains(hint, search)) {
                matched[matched_count] = @intCast(index);
                matched_count += 1;
            }
        }
        if (matched_count == 0) {
            return;
        }
        var current: i32 = -1;
        for (matched[0..matched_count], 0..) |match_index, mi| {
            if (@as(i32, @intCast(match_index)) == self.search_selected_index) {
                current = @intCast(mi);
            }
        }
        var next: i32 = 0;
        if (current >= 0) {
            next = @mod(current + direction, @as(i32, @intCast(matched_count)));
        } else if (direction > 0) {
            next = 0;
        } else {
            next = @as(i32, @intCast(matched_count)) - 1;
        }
        self.search_selected_index = @as(i32, @intCast(matched[@as(usize, @intCast(next))]));
    }

    fn selectHint(self: *HintMode, index: usize, event: KeyMapping.KeyEvent, physical_only: bool) void {
        const hint = self.hints.items_buffer[index];
        // Hide before synthesizing input so the overlay cannot swallow it.
        self.deps.hints_window.hide();
        defer self.abort();

        if (self.copy_mode) {
            event_dispatch.moveMouse(hint.hint_point, c.kCGEventMouseMoved);
            if (AXElement.copyTextForNode(hint.raw_node, self.traversal_arena.allocator())) |text| {
                clipboard.copyUtf8ToPasteboard(text) catch |err| {
                    system_io.printStderr("clipboard copy failed: {s}\n", .{@errorName(err)});
                };
            }
            return;
        }

        const config = self.deps.config;
        if (!physical_only and config.ax_link_click_enabled and hint.role == .link and
            event.modifiers.bitCount() == 0)
        {
            event_dispatch.moveMouse(hint.hint_point, c.kCGEventMouseMoved);
            _ = hint.raw_node.performAction("AXPress");
            return;
        }
        const flags = event.modifiers.toCGEventFlags();
        event_dispatch.leftClick(hint.hint_point, flags, 1);
    }
};

fn appendQuery(query: *BoundedList(u8, constants.search_query_bytes_max), typed: []const u8) void {
    for (typed) |byte| {
        query.append(byte) catch break;
    }
}

fn lowercasedNoSpaces(input: []const u8, out_buffer: []u8) []const u8 {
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

var bench_io_context: u8 = 0;

fn benchPrint(ctx: *anyopaque, line: []const u8) void {
    _ = ctx;
    system_io.printStdout("{s}\n", .{line});
}

fn benchNow(ctx: *anyopaque) u64 {
    _ = ctx;
    return system_io.nowNs();
}

fn diagLog(comptime format: []const u8, args: anytype) void {
    if (system_io.getEnvironmentVariable("VIMIUM_DIAG") == null) {
        return;
    }
    system_io.printStdout("diag: " ++ format ++ "\n", args);
}

fn searchTermContains(hint: HintElement, search: []const u8) bool {
    if (search.len == 0) {
        return false;
    }
    if (hint.search_term.len > 0) {
        return std.mem.indexOf(u8, hint.search_term, search) != null;
    }
    return false;
}
