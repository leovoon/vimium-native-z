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

    // Closed-form BFS indexing, zero allocations. The frontier after `E`
    // expansions is exactly BFS nodes E, E+1, ...; the parent of node i >= k
    // is floor(i / k) - 1, and node i's character is alphabet[i % k].
    const alphabet_len: u64 = options.alphabet.len;
    const requested: u64 = options.requested_count;
    const expansion_count: u64 = if (requested <= alphabet_len)
        0
    else
        (requested - alphabet_len + (alphabet_len - 2)) / (alphabet_len - 1);

    var produced: u32 = 0;
    var out_index: u64 = 0;
    while (out_index < requested) : (out_index += 1) {
        var bfs_index = expansion_count + out_index;
        var reversed: [constants.hint_label_bytes_max]u8 = undefined;
        var len: usize = 0;
        var too_long = false;
        while (true) {
            if (len >= reversed.len) {
                too_long = true;
                break;
            }
            reversed[len] = options.alphabet[@intCast(bfs_index % alphabet_len)];
            len += 1;
            if (bfs_index < alphabet_len) {
                break;
            }
            bfs_index = bfs_index / alphabet_len - 1;
        }
        if (too_long) {
            break;
        }
        var label = HintLabel{ .count = @intCast(len) };
        var index: usize = 0;
        while (index < len) : (index += 1) {
            label.bytes[index] = reversed[len - 1 - index];
        }
        options.output[out_index] = label;
        produced += 1;
    }
    return produced;
}
