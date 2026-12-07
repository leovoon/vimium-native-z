const std = @import("std");

const geometry_tests = @import("geometry_tests.zig");
const key_mapping_tests = @import("key_mapping_tests.zig");
const config_tests = @import("config_tests.zig");
const hint_labels_tests = @import("hint_labels_tests.zig");
const smooth_scroller_tests = @import("smooth_scroller_tests.zig");
const grid_math_tests = @import("grid_math_tests.zig");
const ax_element_tests = @import("ax_element_tests.zig");
const menu_bar_scanner_tests = @import("menu_bar_scanner_tests.zig");
const traversal_recorder_tests = @import("traversal_recorder_tests.zig");

pub fn main() !void {
    try geometry_tests.run();
    try key_mapping_tests.run();
    try config_tests.run();
    try hint_labels_tests.run();
    try smooth_scroller_tests.run();
    try grid_math_tests.run();
    try ax_element_tests.run();
    try menu_bar_scanner_tests.run();
    try traversal_recorder_tests.run();
    std.debug.print("unit tests passed\n", .{});
}
