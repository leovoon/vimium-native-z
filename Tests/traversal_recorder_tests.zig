const std = @import("std");
const core = @import("core");
const TraversalRecorder = core.TraversalRecorder.TraversalRecorder;
const Entry = core.TraversalRecorder.Entry;
const AXSkipReason = core.TraversalRecorder.AXSkipReason;
const RecorderIo = core.TraversalRecorder.RecorderIo;
const AXRole = core.AXRole.AXRole;
const geometry = core.geometry;

// Exercises flush(), which the app only reaches with debug=true, so Zig's
// lazy analysis would otherwise never compile it.

pub fn run() !void {
    try testFlushSummaryAndBody();
    try testFlushWithoutEntriesIsNoOp();
}

const MockIo = struct {
    printed: [4096]u8 = undefined,
    printed_len: usize = 0,
    path: [128]u8 = undefined,
    path_len: usize = 0,
    contents: [8192]u8 = undefined,
    contents_len: usize = 0,
    timestamp: i64 = 1_700_000_000,

    fn io(self: *MockIo) RecorderIo {
        return .{
            .print_line = printLine,
            .print_ctx = @ptrCast(self),
            .write_file = writeFile,
            .write_ctx = @ptrCast(self),
            .unix_timestamp_seconds = timestamp,
            .timestamp_ctx = @ptrCast(self),
        };
    }

    fn printedText(self: *const MockIo) []const u8 {
        return self.printed[0..self.printed_len];
    }

    fn writtenPath(self: *const MockIo) []const u8 {
        return self.path[0..self.path_len];
    }

    fn writtenContents(self: *const MockIo) []const u8 {
        return self.contents[0..self.contents_len];
    }
};

fn append(buffer: []u8, length: *usize, text: []const u8) void {
    const copy_len = @min(text.len, buffer.len - length.*);
    @memcpy(buffer[length.*..][0..copy_len], text[0..copy_len]);
    length.* += copy_len;
}

fn printLine(ctx: *anyopaque, line: []const u8) void {
    const self: *MockIo = @ptrCast(@alignCast(ctx));
    append(&self.printed, &self.printed_len, line);
    append(&self.printed, &self.printed_len, "\n");
}

fn writeFile(ctx: *anyopaque, path: []const u8, contents: []const u8) bool {
    const self: *MockIo = @ptrCast(@alignCast(ctx));
    append(&self.path, &self.path_len, path);
    append(&self.contents, &self.contents_len, contents);
    return true;
}

fn timestamp(ctx: *anyopaque) i64 {
    const self: *MockIo = @ptrCast(@alignCast(ctx));
    return self.timestamp;
}

fn testFlushSummaryAndBody() !void {
    var mock = MockIo{};
    var recorder: TraversalRecorder = undefined;
    recorder.init(mock.io());

    var entries: [16]Entry = undefined;
    recorder.begin(true, &entries);
    recorder.record(1, null, 0, .{
        .origin = .{ .x = 10, .y = 20 },
        .size = .{ .width = 30, .height = 40 },
    }, .button, 0);
    recorder.record(2, .unhintable_role, 1, .{
        .origin = .{ .x = 5, .y = 6 },
        .size = .{ .width = 7, .height = 8 },
    }, .group, 2);
    recorder.record(3, null, 2, null, .static_text, 0);

    // Identity 3 is not in the shown set, so its hinted entry becomes a
    // duplicate point.
    recorder.markDuplicates(&[_]u64{ 1, 2 });
    try std.testing.expectEqual(AXSkipReason.duplicate_point, recorder.entries()[2].skip_reason.?);

    recorder.flush();

    const summary = mock.printedText();
    try std.testing.expect(
        std.mem.indexOf(u8, summary, "[traversal] visited: 3, hinted: 1") != null,
    );
    try std.testing.expect(std.mem.indexOf(u8, summary, "unhintable-role: 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, summary, "duplicate-point: 1") != null);
    try std.testing.expect(
        std.mem.indexOf(
            u8,
            summary,
            "written to /tmp/vimium-traversal-1700000000.log",
        ) != null,
    );

    try std.testing.expectEqualStrings("/tmp/vimium-traversal-1700000000.log", mock.writtenPath());
    const body = mock.writtenContents();
    // Each line keeps its own role, bound and indentation (no buffer aliasing).
    try std.testing.expect(
        std.mem.indexOf(u8, body, "[hinted] AXButton (10,20 30x40) children=0") != null,
    );
    try std.testing.expect(
        std.mem.indexOf(u8, body, "  [unhintable-role] AXGroup (5,6 7x8) children=2") != null,
    );
    try std.testing.expect(
        std.mem.indexOf(
            u8,
            body,
            "    [duplicate-point] AXStaticText (no bound) children=0",
        ) != null,
    );
    // Flush consumed the entries.
    try std.testing.expectEqual(@as(u32, 0), recorder.entry_count);
}

fn testFlushWithoutEntriesIsNoOp() !void {
    var mock = MockIo{};
    var recorder: TraversalRecorder = undefined;
    recorder.init(mock.io());
    var entries: [4]Entry = undefined;
    recorder.begin(true, &entries);
    recorder.flush();
    try std.testing.expectEqual(@as(usize, 0), mock.printed_len);
    try std.testing.expectEqual(@as(usize, 0), mock.path_len);
}
