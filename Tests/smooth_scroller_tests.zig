const std = @import("std");
const core = @import("core");
const SmoothScroller = core.SmoothScroller.SmoothScroller;
const computeAxisStep = core.SmoothScroller.computeAxisStep;

pub fn run() !void {
    try testSingleShotScroll();
    try testProgressIsSmoothAcrossFrames();
    try testMidFlightDeltaMerging();
    try testInstantStop();
    try testZeroDurationNoOp();
    try testComputeAxisStepCarry();
}

fn testSingleShotScroll() !void {
    var scroller = SmoothScroller{};
    SmoothScroller.init(&scroller);
    const start: u64 = 1_000_000_000;
    scroller.enqueue(.{
        .delta_x_pixels = 0,
        .delta_y_pixels = 120,
        .duration_ms = 100,
        .now_ns = start,
    });
    try std.testing.expect(scroller.is_active);

    var total_y: i32 = 0;
    var ticks: u32 = 0;
    var now = start;
    while (true) {
        now += 1_000_000_000 / 120;
        ticks += 1;
        const step = scroller.tick(now);
        total_y += step.delta_y_pixels;
        if (step.is_finished) {
            break;
        }
        try std.testing.expect(ticks < 1000);
    }
    // Exact pixel conservation: no drift, no overshoot.
    try std.testing.expectEqual(@as(i32, 120), total_y);
    try std.testing.expect(!scroller.is_active);
}

fn testProgressIsSmoothAcrossFrames() !void {
    var scroller = SmoothScroller{};
    SmoothScroller.init(&scroller);
    const start: u64 = 0;
    scroller.enqueue(.{
        .delta_x_pixels = 0,
        .delta_y_pixels = 60,
        .duration_ms = 60,
        .now_ns = start,
    });
    // After one frame at 120 Hz (half the duration), about half the distance
    // should have been scrolled.
    const step = scroller.tick(start + 1_000_000_000 / 120);
    try std.testing.expect(step.delta_y_pixels > 0);
    try std.testing.expect(step.delta_y_pixels < 60);
    try std.testing.expect(!step.is_finished);
}

fn testMidFlightDeltaMerging() !void {
    var scroller = SmoothScroller{};
    SmoothScroller.init(&scroller);
    const start: u64 = 0;
    scroller.enqueue(.{
        .delta_x_pixels = 0,
        .delta_y_pixels = 100,
        .duration_ms = 100,
        .now_ns = start,
    });
    // Mid-animation repeat merges into remaining distance and pushes the
    // deadline forward instead of restarting.
    var now: u64 = start + 10_000_000;
    var total_y: i32 = 0;
    const first_step = scroller.tick(now);
    total_y += first_step.delta_y_pixels;
    scroller.enqueue(.{
        .delta_x_pixels = 0,
        .delta_y_pixels = 50,
        .duration_ms = 100,
        .now_ns = now,
    });

    var ticks: u32 = 0;
    while (true) {
        now += 1_000_000_000 / 120;
        ticks += 1;
        const step = scroller.tick(now);
        total_y += step.delta_y_pixels;
        if (step.is_finished) {
            break;
        }
        try std.testing.expect(ticks < 2000);
    }
    try std.testing.expectEqual(@as(i32, 150), total_y);
}

fn testInstantStop() !void {
    var scroller = SmoothScroller{};
    SmoothScroller.init(&scroller);
    const start: u64 = 0;
    scroller.enqueue(.{
        .delta_x_pixels = 10,
        .delta_y_pixels = 20,
        .duration_ms = 100,
        .now_ns = start,
    });
    scroller.stop();
    try std.testing.expect(!scroller.is_active);
    const step = scroller.tick(start + 1_000_000_000 / 120);
    try std.testing.expectEqual(@as(i32, 0), step.delta_y_pixels);
    try std.testing.expect(step.is_finished);
}

fn testZeroDurationNoOp() !void {
    var scroller = SmoothScroller{};
    SmoothScroller.init(&scroller);
    scroller.enqueue(.{
        .delta_x_pixels = 10,
        .delta_y_pixels = 20,
        .duration_ms = 0,
        .now_ns = 0,
    });
    try std.testing.expect(!scroller.is_active);
    const step = scroller.tick(0);
    try std.testing.expectEqual(@as(i32, 0), step.delta_y_pixels);
    try std.testing.expect(step.is_finished);
}

fn testComputeAxisStepCarry() !void {
    var carry: f64 = 0.0;
    // Three separate 1/3 calls floor to 3 each; the leftover 1.0 stays in
    // the carry (never lost, never overshoots). The scroller flushes the
    // carry at the final frame, which the end-to-end tests verify.
    var total: i32 = 0;
    var call_index: u32 = 0;
    while (call_index < 3) : (call_index += 1) {
        const step = computeAxisStep(10.0, 1.0 / 3.0, &carry);
        try std.testing.expect(step > 0);
        total += step;
    }
    try std.testing.expectEqual(@as(i32, 9), total);
    try std.testing.expect(carry > 0.99 and carry <= 1.01);
    // Never overshoot.
    var carry2: f64 = 0.0;
    const over = computeAxisStep(5.0, 2.0, &carry2);
    try std.testing.expectEqual(@as(i32, 5), over);
}
