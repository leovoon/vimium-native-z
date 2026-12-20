const std = @import("std");
const core = @import("core");
const generateLabels = core.HintLabels.generateLabels;
const labelAt = core.HintLabels.labelAt;
const HintLabel = core.HintLabels.HintLabel;

pub fn run() !void {
    try testSingleCharLabels();
    try testAllSingles();
    try testMixedLengths();
    try testGridSizedCounts();
    try testPrefixFreeForAllCounts();
    try testTenThousandLabels();
    try testLabelAtMatchesGenerateLabels();
    try testLabelAtUnique();
    try testLabelAtAgainstNaiveBfs();
    try testErrors();
}

const alphabet = "jklhgasdfweruio";

const label_at_counts = [_]u32{ 1, 15, 16, 225, 1296, 2500 };
const label_at_alphabets = [_][]const u8{ alphabet, "ab" };

fn testLabelAtMatchesGenerateLabels() !void {
    for (label_at_alphabets) |chars| {
        for (label_at_counts) |requested| {
            var output: [2500]HintLabel = undefined;
            const count = try generateLabels(.{
                .alphabet = chars,
                .requested_count = requested,
                .output = output[0..requested],
            });
            // A 2-character alphabet runs out of 8-byte labels at large
            // counts; generateLabels stops there, so compare what it emitted.
            for (output[0..count], 0..) |expected, i| {
                const actual = labelAt(chars, requested, @intCast(i));
                try std.testing.expectEqual(expected.count, actual.count);
                try std.testing.expectEqualStrings(expected.slice(), actual.slice());
            }
        }
    }
}

// Independent reference: simulate the documented FIFO frontier expansion
// literally instead of using the closed-form index math, so a mistake shared
// by labelAt and generateLabels cannot hide.
fn naiveFrontier(alphabet_chars: []const u8, requested: u32, out: []HintLabel) struct { start: usize, count: usize } {
    var count: usize = 0;
    for (alphabet_chars) |ch| {
        if (count >= out.len) break;
        out[count] = .{ .count = 1 };
        out[count].bytes[0] = ch;
        count += 1;
    }
    var start: usize = 0;
    while (count - start < requested and count + alphabet_chars.len <= out.len) {
        const parent = out[start];
        start += 1;
        if (parent.count >= (HintLabel{}).bytes.len) break;
        for (alphabet_chars) |ch| {
            out[count] = parent;
            out[count].bytes[parent.count] = ch;
            out[count].count = parent.count + 1;
            count += 1;
        }
    }
    return .{ .start = start, .count = count };
}

fn testLabelAtAgainstNaiveBfs() !void {
    for (label_at_alphabets) |chars| {
        for (label_at_counts) |requested| {
            var reference: [16384]HintLabel = undefined;
            const frontier = naiveFrontier(chars, requested, &reference);
            // The closed form is only meaningful while the alphabet can still
            // represent `requested` distinct labels (2 chars top out at 510).
            if (frontier.count - frontier.start < requested) continue;
            var i: usize = 0;
            while (i < requested) : (i += 1) {
                const expected = reference[frontier.start + i];
                const actual = labelAt(chars, requested, @intCast(i));
                try std.testing.expectEqualStrings(expected.slice(), actual.slice());
            }
        }
    }
}

fn testLabelAtUnique() !void {
    for (label_at_alphabets) |chars| {
        for (label_at_counts) |requested| {
            var labels: [2500]HintLabel = undefined;
            var count: usize = 0;
            while (count < requested) : (count += 1) {
                labels[count] = labelAt(chars, requested, @intCast(count));
                // Empty means the label no longer fits the fixed buffer.
                if (labels[count].count == 0) {
                    break;
                }
            }
            try expectUniqueAndPrefixFree(labels[0..count]);
        }
    }
}

fn testSingleCharLabels() !void {
    var output: [1]HintLabel = undefined;
    const count = try generateLabels(.{
        .alphabet = alphabet,
        .requested_count = 1,
        .output = &output,
    });
    try std.testing.expectEqual(@as(u32, 1), count);
    try std.testing.expectEqualStrings("j", output[0].slice());
}

fn testAllSingles() !void {
    var output: [15]HintLabel = undefined;
    const count = try generateLabels(.{
        .alphabet = alphabet,
        .requested_count = 15,
        .output = &output,
    });
    try std.testing.expectEqual(@as(u32, 15), count);
    for (alphabet, 0..) |char, index| {
        try std.testing.expectEqual(@as(u8, 1), output[index].count);
        try std.testing.expectEqual(char, output[index].slice()[0]);
    }
}

fn testMixedLengths() !void {
    var output: [100]HintLabel = undefined;
    const count = try generateLabels(.{
        .alphabet = alphabet,
        .requested_count = 100,
        .output = &output,
    });
    try std.testing.expectEqual(@as(u32, 100), count);
    // Prefix-free and unique.
    try expectUniqueAndPrefixFree(output[0..count]);
}

fn testGridSizedCounts() !void {
    const counts = [_]u32{ 1, 15, 16, 100, 1296, 4096 };
    for (counts) |requested| {
        var output: [4096]HintLabel = undefined;
        const count = try generateLabels(.{
            .alphabet = alphabet,
            .requested_count = requested,
            .output = output[0..requested],
        });
        try std.testing.expectEqual(requested, count);
        try expectUniqueAndPrefixFree(output[0..count]);
        // Labels fit within the fixed hint label buffer.
        for (output[0..count]) |*label| {
            try std.testing.expect(label.count <= 8);
        }
    }
}

fn testPrefixFreeForAllCounts() !void {
    // Exhaustive sweep of requested counts at several alphabet sizes. The
    // "ab" alphabet caps out at 256 labels (2^8) because labels are limited
    // to hint_label_bytes_max bytes.
    const alphabets = [_]struct { alphabet: []const u8, max_requested: u32 }{
        .{ .alphabet = "ab", .max_requested = 256 },
        .{ .alphabet = "abc", .max_requested = 300 },
        .{ .alphabet = "jklhgasdfweruio", .max_requested = 300 },
    };
    for (alphabets) |spec| {
        var requested: u32 = 1;
        while (requested <= spec.max_requested) : (requested += 1) {
            var output: [300]HintLabel = undefined;
            const count = try generateLabels(.{
                .alphabet = spec.alphabet,
                .requested_count = requested,
                .output = output[0..requested],
            });
            try std.testing.expectEqual(requested, count);
            try expectUniqueAndPrefixFree(output[0..count]);
        }
    }
}

fn expectUniqueAndPrefixFree(labels: []const HintLabel) !void {
    for (labels, 0..) |label, i| {
        try std.testing.expect(label.count > 0);
        for (labels[0..i]) |other| {
            try std.testing.expect(!label.eql(other.slice()));
            const first_shorter = label.count <= other.count;
            if (first_shorter) {
                try std.testing.expect(!label.startsWith(other.slice()));
            } else {
                try std.testing.expect(!other.startsWith(label.slice()));
            }
        }
    }
}

fn testErrors() !void {
    var output: [10]HintLabel = undefined;
    try std.testing.expectError(
        error.AlphabetTooShort,
        generateLabels(.{ .alphabet = "a", .requested_count = 2, .output = &output }),
    );
    try std.testing.expectError(
        error.OutputTooSmall,
        generateLabels(.{ .alphabet = alphabet, .requested_count = 20, .output = &output }),
    );
    const zero = try generateLabels(.{ .alphabet = alphabet, .requested_count = 0, .output = &output });
    try std.testing.expectEqual(@as(u32, 0), zero);
}

// 100 x 100 max grid: must complete quickly and stay prefix-free.
fn testTenThousandLabels() !void {
    const big_alphabet = "abcdefghijklmnopqrstuvwxyz";
    var output: [10_000]HintLabel = undefined;
    const count = try generateLabels(.{
        .alphabet = big_alphabet,
        .requested_count = @intCast(output.len),
        .output = &output,
    });
    try std.testing.expectEqual(@as(u32, @intCast(output.len)), count);

    var seen = std.StringHashMap(void).init(std.heap.page_allocator);
    defer seen.deinit();
    for (output[0..count]) |*label| {
        const text = label.slice();
        var prefix_len: usize = 1;
        while (prefix_len < text.len) : (prefix_len += 1) {
            try std.testing.expect(!seen.contains(text[0..prefix_len]));
        }
        try std.testing.expect(!seen.contains(text));
        try seen.put(text, {});
    }
}
