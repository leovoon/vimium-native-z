const std = @import("std");
const constants = @import("constants");
const AXRole = @import("AXRole.zig").AXRole;
const geometry = @import("geometry.zig");

// DEVELOPMENT ONLY: records every node visited by the hint traversal with the
// reason it didn't end up as a hint. Only active when
// `Config.debug_enabled == true`. Writes a full tree log to
// `/tmp/vimium-traversal-<timestamp>.log` and prints a summary to stdout.
// I/O is injected so the core layer stays platform-pure and unit-testable.

pub const AXSkipReason = enum {
    // Subtree is skipped as well:
    no_bound,
    empty_bound,
    offscreen,
    cycle,
    // Only the element itself is skipped:
    unhintable_role,
    static_text_disabled,
    nested_in_hintable_parent,
    empty_bound_traversed,
    unknown_role,
    too_small,
    text_without_content,
    outside_window,
    // Hinted, but dropped because another hint has the same point:
    duplicate_point,

    pub fn prunesSubtree(self: AXSkipReason) bool {
        return switch (self) {
            .no_bound, .empty_bound, .offscreen => true,
            else => false,
        };
    }

    pub fn label(self: AXSkipReason) []const u8 {
        return switch (self) {
            .no_bound => "no-bound",
            .empty_bound => "empty-bound",
            .offscreen => "offscreen",
            .cycle => "cycle",
            .unhintable_role => "unhintable-role",
            .static_text_disabled => "static-text-disabled",
            .nested_in_hintable_parent => "text-inside-hintable",
            .empty_bound_traversed => "empty-traversed",
            .unknown_role => "unknown-role",
            .too_small => "too-small",
            .text_without_content => "text-without-content",
            .outside_window => "outside-window",
            .duplicate_point => "duplicate-point",
        };
    }
};

pub const Entry = struct {
    node_identity: u64,
    skip_reason: ?AXSkipReason,
    depth: u32,
    bound: ?geometry.AXRect,
    role: ?AXRole,
    children_count: u32,
};

pub const RecorderIo = struct {
    print_line: ?*const fn (ctx: *anyopaque, line: []const u8) void = null,
    print_ctx: *anyopaque = undefined,
    write_file: ?*const fn (ctx: *anyopaque, path: []const u8, contents: []const u8) bool = null,
    write_ctx: *anyopaque = undefined,
    unix_timestamp_seconds: ?*const fn (ctx: *anyopaque) i64 = null,
    timestamp_ctx: *anyopaque = undefined,
};

pub const TraversalRecorder = struct {
    entry_buffer: []Entry = &.{},
    entry_count: u32 = 0,
    enabled: bool = false,
    io: RecorderIo = .{},

    pub fn init(target: *TraversalRecorder, io: RecorderIo) void {
        target.io = io;
        target.entry_count = 0;
        target.enabled = false;
        target.entry_buffer = &.{};
    }

    pub fn begin(target: *TraversalRecorder, enabled: bool, entry_buffer: []Entry) void {
        target.enabled = enabled;
        target.entry_buffer = entry_buffer;
        target.entry_count = 0;
    }

    pub fn record(
        target: *TraversalRecorder,
        node_identity: u64,
        reason: ?AXSkipReason,
        depth: u32,
        bound: ?geometry.AXRect,
        role: ?AXRole,
        children_count: u32,
    ) void {
        if (!target.enabled) {
            return;
        }
        if (target.entry_count >= target.entry_buffer.len) {
            return;
        }
        target.entry_buffer[target.entry_count] = .{
            .node_identity = node_identity,
            .skip_reason = reason,
            .depth = depth,
            .bound = bound,
            .role = role,
            .children_count = children_count,
        };
        target.entry_count += 1;
    }

    // Marks hinted entries whose node is missing from `shown_identities` as
    // duplicate points, mirroring `TraversalRecorder.flush` in Swift.
    pub fn markDuplicates(target: *TraversalRecorder, shown_identities: []const u64) void {
        if (!target.enabled) {
            return;
        }
        var index: u32 = 0;
        while (index < target.entry_count) : (index += 1) {
            if (target.entries()[index].skip_reason != null) {
                continue;
            }
            var shown = false;
            for (shown_identities) |identity| {
                if (target.entries()[index].node_identity == identity) {
                    shown = true;
                    break;
                }
            }
            if (!shown) {
                target.entries()[index].skip_reason = .duplicate_point;
            }
        }
    }

    pub fn entries(self: *TraversalRecorder) []Entry {
        return self.entry_buffer[0..self.entry_count];
    }

    pub fn flush(target: *TraversalRecorder) void {
        if (!target.enabled or target.entry_count == 0) {
            target.entry_count = 0;
            return;
        }

        var hinted_count: u32 = 0;
        var reason_counts: [@typeInfo(AXSkipReason).@"enum".field_values.len]u32 = @splat(0);
        var index: u32 = 0;
        while (index < target.entry_count) : (index += 1) {
            const reason = target.entries()[index].skip_reason;
            if (reason) |skip_reason| {
                reason_counts[@backingInt(skip_reason)] += 1;
            } else {
                hinted_count += 1;
            }
        }
        const visited = target.entry_count;

        // Summary line, e.g.:
        // [traversal] visited: 12, hinted: 2, unhintable-role: 5, ...
        var summary_buffer: [512]u8 = undefined;
        var summary_len: usize = 0;
        {
            const prefix = std.fmt.bufPrint(
                &summary_buffer,
                "visited: {d}, hinted: {d}",
                .{ visited, hinted_count },
            ) catch "";
            summary_len += prefix.len;
            inline for (@typeInfo(AXSkipReason).@"enum".field_values) |field_value| {
                const reason: AXSkipReason = @fromBackingInt(@intCast(field_value));
                const count = reason_counts[@backingInt(reason)];
                if (count != 0) {
                    var part_buffer: [64]u8 = undefined;
                    const part = std.fmt.bufPrint(
                        &part_buffer,
                        ", {s}: {d}",
                        .{ reason.label(), count },
                    ) catch return;
                    const copy_len = @min(part.len, summary_buffer.len - summary_len);
                    @memcpy(summary_buffer[summary_len..][0..copy_len], part[0..copy_len]);
                    summary_len += copy_len;
                }
            }
        }
        const summary = summary_buffer[0..summary_len];
        if (target.io.print_line) |printer| {
            var line_buffer: [1024]u8 = undefined;
            const line = std.fmt.bufPrint(
                &line_buffer,
                "[traversal] {s}",
                .{summary},
            ) catch "";
            printer(target.io.print_ctx, line);
        }

        // Body: one line per entry, indented by depth.
        var body_buffer: std.ArrayList(u8) = .empty;
        defer body_buffer.deinit(std.heap.page_allocator);
        {
            const header = "[result] role (x,y wxh) children=N -- why\n";
            body_buffer.appendSlice(std.heap.page_allocator, header) catch return;
        }
        var body_index: u32 = 0;
        while (body_index < target.entry_count) : (body_index += 1) {
            const entry = target.entries()[body_index];
            var indent_buffer: [128]u8 = undefined;
            var bound_buffer: [128]u8 = undefined;
            var line_buffer: [1024]u8 = undefined;
            const role_text = if (entry.role) |role| role.toString() else "nil";
            const bound_text = formatBound(entry.bound, &bound_buffer);
            const result_text = if (entry.skip_reason) |reason| reason.label() else "hinted";
            const line = std.fmt.bufPrint(
                &line_buffer,
                "{s}[{s}] {s} {s} children={d}\n",
                .{
                    indent(entry.depth, &indent_buffer),
                    result_text,
                    role_text,
                    bound_text,
                    entry.children_count,
                },
            ) catch continue;
            body_buffer.appendSlice(std.heap.page_allocator, line) catch return;
        }

        // Write /tmp/vimium-traversal-<unix_timestamp>.log
        if (target.io.write_file) |write_file| {
            var path_buffer: [128]u8 = undefined;
            var timestamp: i64 = 0;
            if (target.io.unix_timestamp_seconds) |timestamp_fn| {
                timestamp = timestamp_fn(target.io.timestamp_ctx);
            }
            const path = std.fmt.bufPrint(
                &path_buffer,
                "/tmp/vimium-traversal-{d}.log",
                .{timestamp},
            ) catch "";
            if (write_file(target.io.write_ctx, path, body_buffer.items)) {
                if (target.io.print_line) |printer| {
                    var out_buffer: [256]u8 = undefined;
                    const out = std.fmt.bufPrint(
                        &out_buffer,
                        "[traversal] written to {s}",
                        .{path},
                    ) catch "";
                    printer(target.io.print_ctx, out);
                }
            }
        }

        target.entry_count = 0;
    }

    fn formatBound(bound: ?geometry.AXRect, buffer: *[128]u8) []const u8 {
        const rect = bound orelse return "(no bound)";
        return std.fmt.bufPrint(
            buffer,
            "({d},{d} {d}x{d})",
            .{ @floor(rect.minX()), @floor(rect.minY()), @floor(rect.size.width), @floor(rect.size.height) },
        ) catch "(no bound)";
    }

    fn indent(depth: u32, buffer: []u8) []const u8 {
        const max_depth = @min(depth, 64);
        var index: u32 = 0;
        while (index < max_depth * 2) : (index += 1) {
            buffer[index] = ' ';
        }
        return buffer[0 .. max_depth * 2];
    }
};
