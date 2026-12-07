const std = @import("std");
const c = @import("../platform/c_imports.zig").c;
const KeyMapping = @import("../core/KeyMapping.zig");
const HintMode = @import("../features/HintMode.zig").HintMode;
const GridMode = @import("../features/GridMode.zig").GridMode;
const geometry = @import("../core/geometry.zig");
const window_host = @import("../platform/window_host.zig");
const event_dispatch = @import("../platform/event_dispatch.zig");
const system_io = @import("../platform/system_io.zig");

// Owns the CGEventTap: dispatches key events to the active mode, checks the
// trigger bindings of idle modes with the highest match score, swallows
// consumed events by returning null, and re-enables the tap when macOS
// disables it after a timeout or user input.

pub const EventRouter = struct {
    hint_mode: *HintMode,
    grid_mode: *GridMode,
    tap_port: c.CFMachPortRef = null,
    run_loop_source: c.CFRunLoopSourceRef = null,

    pub fn init(target: *EventRouter, hint_mode: *HintMode, grid_mode: *GridMode) void {
        target.hint_mode = hint_mode;
        target.grid_mode = grid_mode;
        target.tap_port = null;
        target.run_loop_source = null;
    }

    pub fn startListen(self: *EventRouter) bool {
        if (self.tap_port != null) {
            return true;
        }
        global_router = self;
        diag_enabled = system_io.getEnvironmentVariable("VIMIUM_DIAG") != null;
        // Keep the tap scoped to key-down even in diag mode: a wildcard mask
        // floods the bounded diag budget with mouse-move events before a
        // single keypress arrives.
        const mask: u64 = @as(u64, 1) << @intCast(c.kCGEventKeyDown);
        const port = c.CGEventTapCreate(
            c.kCGSessionEventTap,
            c.kCGHeadInsertEventTap,
            c.kCGEventTapOptionDefault,
            mask,
            eventTapCallback,
            self,
        );
        if (port == null) {
            return false;
        }
        self.tap_port = port;
        const source = c.CFMachPortCreateRunLoopSource(null, port, 0);
        self.run_loop_source = source;
        c.CFRunLoopAddSource(c.CFRunLoopGetMain(), source, c.kCFRunLoopCommonModes);
        c.CGEventTapEnable(port, true);
        return c.CGEventTapIsEnabled(port);
    }

    pub fn stopListen(self: *EventRouter) void {
        if (self.tap_port != null) {
            c.CGEventTapEnable(self.tap_port, false);
        }
        if (self.run_loop_source != null) {
            c.CFRunLoopRemoveSource(
                c.CFRunLoopGetMain(),
                self.run_loop_source,
                c.kCFRunLoopCommonModes,
            );
            c.CFRunLoopSourceInvalidate(self.run_loop_source);
            c.CFRelease(self.run_loop_source);
            self.run_loop_source = null;
        }
        if (self.tap_port != null) {
            c.CFRelease(self.tap_port);
            self.tap_port = null;
        }
        global_router = null;
    }

    fn handleKeyEvent(self: *EventRouter, event: KeyMapping.KeyEvent) bool {
        if (self.hint_mode.sub_mode != .inactive) {
            return self.hint_mode.handleEvent(event);
        }
        if (self.grid_mode.sub_mode != .inactive) {
            return self.grid_mode.handleEvent(event);
        }

        // Idle: check trigger bindings, preferring the higher match score so
        // overlapping bindings resolve deterministically.
        const hint_score = triggerScore(self.hint_mode.deps.config.key_bindings.show_hints, event);
        const copy_score = triggerScore(
            self.hint_mode.deps.config.key_bindings.show_copy_hints,
            event,
        );
        const grid_score = triggerScore(self.grid_mode.deps.config.key_bindings.show_grid, event);
        const scroll_score = triggerScore(
            self.grid_mode.deps.config.key_bindings.start_scroll,
            event,
        );
        const best_hint = @max(hint_score, copy_score);
        const best_grid = @max(grid_score, scroll_score);
        if (best_hint < 0 and best_grid < 0) {
            return false;
        }
        // Ties prefer hints, matching the previous dispatch order.
        if (best_hint >= best_grid) {
            self.hint_mode.start(event, null);
            return true;
        }
        const center = self.screenCenter();
        if (grid_score >= scroll_score) {
            self.grid_mode.startGrid();
        } else {
            self.grid_mode.startScroll(center);
        }
        return true;
    }

    fn triggerScore(binding: KeyMapping.KeyMapping, event: KeyMapping.KeyEvent) i32 {
        if (!binding.matches(event)) {
            return -1;
        }
        return binding.matchScore(event);
    }

    fn screenCenter(self: *EventRouter) geometry.AXPoint {
        _ = self;
        const metrics = window_host.mainScreenMetrics();
        const frame_ax = window_host.cocoaFrameToAXRect(metrics.main_frame_cocoa, metrics.primary_height_points);
        return .{ .x = frame_ax.midX(), .y = frame_ax.midY() };
    }
};

var global_router: ?*EventRouter = null;
var diag_tap_count: u32 = 0;
var diag_enabled: bool = false;

fn eventTapCallback(proxy: c.CGEventTapProxy, event_type: c.CGEventType, event: c.CGEventRef, user_info: ?*anyopaque) callconv(.c) c.CGEventRef {
    _ = user_info;
    _ = proxy;
    if (event_type == c.kCGEventTapDisabledByTimeout or event_type == c.kCGEventTapDisabledByUserInput) {
        system_io.printStdout("Global event tap was disabled, recovering.\n", .{});
        if (global_router) |router| {
            if (router.tap_port != null) {
                c.CGEventTapEnable(router.tap_port, true);
            }
        }
        return event;
    }
    if (event_type != c.kCGEventKeyDown) {
        return event;
    }
    const router = global_router orelse return event;
    const key_event = event_dispatch.extractKeyEvent(event);
    if (diag_enabled and diag_tap_count < 40) {
        diag_tap_count += 1;
        const modifiers = key_event.modifiers;
        system_io.printStdout(
            "diag: type={d} keycode={d} flags=0x{x} cmd={} shift={} ctrl={} opt={} ch={s}\n",
            .{
                event_type,
                key_event.keycode,
                c.CGEventGetFlags(event),
                modifiers.command,
                modifiers.shift,
                modifiers.control,
                modifiers.option,
                key_event.characterSlice(),
            },
        );
    }
    const consumed = router.handleKeyEvent(key_event);
    if (diag_enabled and diag_tap_count <= 40) {
        system_io.printStdout("diag: key consumed={}\n", .{consumed});
    }
    if (consumed) {
        return null; // swallow
    }
    return event;
}
