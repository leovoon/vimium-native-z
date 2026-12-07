const std = @import("std");

// Port of `Sources/VimiumNative/Utils/SmoothScroller.swift` kinematics, split
// from the macOS `CFRunLoopTimer` so every frame-step computation is
// unit-testable. Behavior matches the Swift original:
//   - constant velocity across the remaining duration,
//   - mid-animation deltas merge into the remaining distance and push the
//     deadline forward,
//   - sub-pixel carry prevents rounding loss,
//   - never overshoots the target,
//   - `stop()` clears state immediately.

pub const ScrollStep = struct {
    delta_x_pixels: i32,
    delta_y_pixels: i32,
    is_finished: bool,
};

pub const SmoothScroller = struct {
    last_tick_ns: u64 = 0,
    deadline_ns: u64 = 0,
    remaining_x_pixels: f64 = 0.0,
    remaining_y_pixels: f64 = 0.0,
    carry_x_pixels: f64 = 0.0,
    carry_y_pixels: f64 = 0.0,
    is_active: bool = false,

    pub fn init(target: *SmoothScroller) void {
        target.* = .{};
    }

    pub fn enqueue(self: *SmoothScroller, options: struct {
        delta_x_pixels: i32,
        delta_y_pixels: i32,
        duration_ms: u32,
        now_ns: u64,
    }) void {
        if (options.duration_ms == 0) {
            return;
        }
        self.remaining_x_pixels += @floatFromInt(options.delta_x_pixels);
        self.remaining_y_pixels += @floatFromInt(options.delta_y_pixels);
        const duration_ns: u64 = @as(u64, options.duration_ms) * 1_000_000;
        self.deadline_ns = options.now_ns + duration_ns;
        if (!self.is_active) {
            self.last_tick_ns = options.now_ns;
            self.is_active = true;
        }
    }

    pub fn tick(self: *SmoothScroller, now_ns: u64) ScrollStep {
        if (!self.is_active) {
            return .{ .delta_x_pixels = 0, .delta_y_pixels = 0, .is_finished = true };
        }

        const elapsed_ns = if (now_ns >= self.last_tick_ns)
            now_ns - self.last_tick_ns
        else
            0;
        const time_left_ns = if (self.deadline_ns >= self.last_tick_ns)
            self.deadline_ns - self.last_tick_ns
        else
            0;
        const progress = if (time_left_ns > 0)
            @min(1.0, @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(time_left_ns)))
        else
            1.0;
        self.last_tick_ns = now_ns;

        const x = computeAxisStep(self.remaining_x_pixels, progress, &self.carry_x_pixels);
        const y = computeAxisStep(self.remaining_y_pixels, progress, &self.carry_y_pixels);
        self.remaining_x_pixels -= @floatFromInt(x);
        self.remaining_y_pixels -= @floatFromInt(y);

        var finished = false;
        if (self.remaining_x_pixels == 0.0 and self.remaining_y_pixels == 0.0) {
            self.stop();
            finished = true;
        }
        return .{
            .delta_x_pixels = x,
            .delta_y_pixels = y,
            .is_finished = finished,
        };
    }

    pub fn stop(self: *SmoothScroller) void {
        self.last_tick_ns = 0;
        self.deadline_ns = 0;
        self.remaining_x_pixels = 0.0;
        self.remaining_y_pixels = 0.0;
        self.carry_x_pixels = 0.0;
        self.carry_y_pixels = 0.0;
        self.is_active = false;
    }
};

// Standalone hot-path helper (no `self`, primitive args per TigerStyle).
pub fn computeAxisStep(remaining_pixels: f64, progress_fraction: f64, carry_pixels: *f64) i32 {
    if (remaining_pixels == 0.0) {
        return 0;
    }
    const exact = remaining_pixels * progress_fraction + carry_pixels.*;
    var whole = @trunc(exact);
    carry_pixels.* = exact - whole;
    if (@abs(whole) > @abs(remaining_pixels)) {
        whole = remaining_pixels;
    }
    return @intFromFloat(whole);
}
