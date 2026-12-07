const std = @import("std");

// DEVELOPMENT ONLY: sequential timeline for debug latency output. Zero-cost
// when `debug_enabled == false`. The app injects a clock and a printer so the
// core layer stays free of platform I/O dependencies.

pub const BenchTimeline = struct {
    name_buffer: [64]u8 = undefined,
    name_len: u8 = 0,
    start_ns: u64 = 0,
    last_ns: u64 = 0,
    debug_enabled: bool = false,
    printer: ?*const fn (ctx: *anyopaque, line: []const u8) void = null,
    printer_ctx: *anyopaque = undefined,
    now: ?*const fn (ctx: *anyopaque) u64 = null,
    now_ctx: *anyopaque = undefined,

    pub fn init(target: *BenchTimeline, options: struct {
        name: []const u8,
        start_ns: u64,
        debug_enabled: bool,
        printer: ?*const fn (ctx: *anyopaque, line: []const u8) void,
        printer_ctx: *anyopaque,
        now: ?*const fn (ctx: *anyopaque) u64,
        now_ctx: *anyopaque,
    }) void {
        target.start_ns = options.start_ns;
        target.last_ns = options.start_ns;
        target.debug_enabled = options.debug_enabled;
        target.printer = options.printer;
        target.printer_ctx = options.printer_ctx;
        target.now = options.now;
        target.now_ctx = options.now_ctx;
        const len = @min(options.name.len, target.name_buffer.len);
        @memcpy(target.name_buffer[0..len], options.name[0..len]);
        target.name_len = @intCast(len);
    }

    pub fn mark(self: *BenchTimeline, label: []const u8) void {
        if (!self.debug_enabled) {
            return;
        }
        const now_ns = if (self.now) |now_fn| now_fn(self.now_ctx) else 0;
        var line_buffer: [256]u8 = undefined;
        const line = std.fmt.bufPrint(
            &line_buffer,
            "[bench] {s} | {s}: +{d}us (total {d}us)",
            .{
                self.name_buffer[0..self.name_len],
                label,
                (now_ns - self.last_ns) / 1_000,
                (now_ns - self.start_ns) / 1_000,
            },
        ) catch return;
        self.last_ns = now_ns;
        if (self.printer) |printer| {
            printer(self.printer_ctx, line);
        }
    }
};
