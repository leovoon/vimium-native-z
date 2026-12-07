const std = @import("std");
const core = @import("core");
const geometry = core.geometry;
const generateLabels = core.HintLabels.generateLabels;
const HintLabel = core.HintLabels.HintLabel;

pub fn run() !void {
    try testCellIndicesMapToExpectedPoint();
    try testGridLabelsMatchRowsAndCols();
    try testMultiplyingDigitParsing();
}

fn testCellIndicesMapToExpectedPoint() !void {
    // Mirrors GridListener.onTyping cell math: index -> row/col -> point.
    const rows: u32 = 36;
    const cols: u32 = 36;
    const frame_width = 1440.0;
    const frame_height = 900.0;
    const hint_width = frame_width / @as(f64, @floatFromInt(cols));
    const hint_height = frame_height / @as(f64, @floatFromInt(rows));

    const index: u32 = 0;
    const col = index % cols;
    const row = index / cols;
    const x = hint_width * @as(f64, @floatFromInt(col)) + hint_width / 2;
    const y = hint_height * @as(f64, @floatFromInt(row)) + hint_height / 2;
    try std.testing.expectEqual(@as(f64, 20.0), x);
    try std.testing.expectEqual(@as(f64, 12.5), y);

    const last_index: u32 = rows * cols - 1;
    const last_col = last_index % cols;
    const last_row = last_index / cols;
    const last_x = hint_width * @as(f64, @floatFromInt(last_col)) + hint_width / 2;
    const last_y = hint_height * @as(f64, @floatFromInt(last_row)) + hint_height / 2;
    try std.testing.expectEqual(@as(f64, 1420.0), last_x);
    try std.testing.expectEqual(@as(f64, 887.5), last_y);
}

fn testGridLabelsMatchRowsAndCols() !void {
    const rows: u32 = 4;
    const cols: u32 = 3;
    const requested = rows * cols;
    var output: [12]HintLabel = undefined;
    const count = try generateLabels(.{
        .alphabet = "jklhgasdfweruio",
        .requested_count = requested,
        .output = &output,
    });
    try std.testing.expectEqual(requested, count);
    // The first label is the top-left cell.
    try std.testing.expectEqualStrings("j", output[0].slice());
    // Label order aligns with row-major cell order: row-major index equals
    // label index, so cell (0,1) uses the second label.
    try std.testing.expectEqualStrings("k", output[1].slice());
}

fn testMultiplyingDigitParsing() !void {
    // Count-prefix digits accumulate up to count_prefix_value_max.
    var digits: [6]u8 = undefined;
    var digit_count: usize = 0;
    const appendDigit = struct {
        fn append(buf: []u8, count: *usize, digit: u8) void {
            if (count.* < buf.len) {
                buf[count.*] = digit;
                count.* += 1;
            }
        }
    }.append;
    appendDigit(&digits, &digit_count, '1');
    appendDigit(&digits, &digit_count, '2');
    appendDigit(&digits, &digit_count, '3');
    const parsed = std.fmt.parseInt(i32, digits[0..digit_count], 10) catch unreachable;
    try std.testing.expectEqual(@as(i32, 123), parsed);
    // Multiplier applied to cursor step.
    const cursor_step: i32 = 5;
    try std.testing.expectEqual(@as(i32, 615), parsed * cursor_step);
}
