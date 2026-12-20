const std = @import("std");
const constants = @import("constants");

pub const HintLabel = struct {
    bytes: [constants.hint_label_bytes_max]u8 = @splat(0),
    count: u8 = 0,

    pub fn slice(self: *const HintLabel) []const u8 {
        return self.bytes[0..self.count];
    }

    pub fn startsWith(self: *const HintLabel, prefix: []const u8) bool {
        if (prefix.len > self.count) {
            return false;
        }
        return std.mem.eql(u8, self.bytes[0..prefix.len], prefix);
    }

    pub fn eql(self: *const HintLabel, text: []const u8) bool {
        if (text.len != self.count) {
            return false;
        }
        return std.mem.eql(u8, self.bytes[0..self.count], text);
    }
};

// Returns the label at `index` in the prefix-free sequence of `total_count`
// labels over `alphabet`, using the same closed-form BFS indexing as
// `generateLabels`. O(1) and allocation-free.
//
// Returns an empty label (`count == 0`) when the label would not fit in
// `constants.hint_label_bytes_max` bytes; `generateLabels` stops there.
pub fn labelAt(alphabet: []const u8, total_count: u32, index: u32) HintLabel {
    std.debug.assert(alphabet.len >= 2);
    std.debug.assert(index < total_count);

    // The frontier after `E` expansions is exactly BFS nodes E, E+1, ...; the
    // parent of node i >= k is floor(i / k) - 1, and node i's character is
    // alphabet[i % k].
    const alphabet_len: u64 = alphabet.len;
    const requested: u64 = total_count;
    const expansion_count: u64 = if (requested <= alphabet_len)
        0
    else
        (requested - alphabet_len + (alphabet_len - 2)) / (alphabet_len - 1);

    var bfs_index = expansion_count + @as(u64, index);
    var reversed: [constants.hint_label_bytes_max]u8 = undefined;
    var len: usize = 0;
    while (true) {
        if (len >= reversed.len) {
            return HintLabel{};
        }
        reversed[len] = alphabet[@intCast(bfs_index % alphabet_len)];
        len += 1;
        if (bfs_index < alphabet_len) {
            break;
        }
        bfs_index = bfs_index / alphabet_len - 1;
    }

    var label = HintLabel{ .count = @intCast(len) };
    var index_out: usize = 0;
    while (index_out < len) : (index_out += 1) {
        label.bytes[index_out] = reversed[len - 1 - index_out];
    }
    return label;
}

// Generates prefix-free hint labels for `requested_count` items following the
// plan's tree-expansion algorithm:
//
//   1. Seed the frontier with the 1-character labels from `alphabet`.
//   2. While the frontier has fewer than `requested_count` labels, expand the
//      earliest leaf into `k` children (net gain `k - 1` labels per
//      expansion).
//   3. Return the first `requested_count` frontier labels.
//
// Expanding a leaf removes it from the frontier, so no expanded label ever
// coexists with its descendants: the emitted set is always prefix-free. The
// frontier order is FIFO (children append behind unexpanded siblings), so
// shorter labels appear before longer ones, alphabetical within a level.
pub fn generateLabels(options: struct {
    alphabet: []const u8,
    requested_count: u32,
    output: []HintLabel,
}) error{ AlphabetTooShort, OutputTooSmall }!u32 {
    if (options.alphabet.len < 2) {
        return error.AlphabetTooShort;
    }
    if (options.output.len < options.requested_count) {
        return error.OutputTooSmall;
    }
    if (options.requested_count == 0) {
        return 0;
    }

    var produced: u32 = 0;
    while (produced < options.requested_count) : (produced += 1) {
        const label = labelAt(options.alphabet, options.requested_count, produced);
        if (label.count == 0) {
            break;
        }
        options.output[produced] = label;
    }
    return produced;
}
