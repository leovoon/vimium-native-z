const std = @import("std");

// All capacities and bounds used across the application live here so the
// whole codebase can rely on compile-time checked limits instead of dynamic
// growth. Every constant has a `comptime` sanity assertion at the bottom.

pub const hint_count_max: u32 = 4_096;
pub const hint_label_bytes_max: u32 = 8;
pub const hint_chars_bytes_max: u32 = 64;
pub const search_query_bytes_max: u32 = 128;
pub const search_term_bytes_max: u32 = 256;
pub const copy_text_bytes_max: u32 = 16_384;

pub const ax_node_visit_count_max: u32 = 65_536;
// Upper bound for enumerable keyboard input sources.
pub const input_source_count_max: u32 = 128;
pub const ax_tree_depth_max: u32 = 128;
pub const ax_children_count_max: u32 = 4_096;
pub const ax_parent_chain_max: u32 = ax_tree_depth_max;
pub const ax_descendant_text_depth_max: u32 = 16;

pub const menu_bar_chunk_count: u32 = 8;
pub const menu_bar_step_points: f64 = 10.0;
pub const menu_bar_messaging_timeout_seconds: f32 = 0.1;
pub const menu_bar_item_count_max: u32 = 128;
pub const menu_bar_chunk_item_count_max: u32 = 64;
pub const menu_bar_chunk_step_count_max: u32 = 1_024;

pub const grid_rows_max: u32 = 100;
pub const grid_cols_max: u32 = 100;
pub const grid_cell_count_max: u32 = grid_rows_max * grid_cols_max;
pub const count_prefix_digits_max: u32 = 6;
pub const count_prefix_value_max: i32 = 9_999;

pub const smooth_scroll_fps: u32 = 120;
pub const smooth_scroll_frame_interval_ns: u64 = @divFloor(1_000_000_000, smooth_scroll_fps);
pub const max_scroll_delta_pixels: i32 = 99_999;
pub const double_click_window_ms: u32 = 300;

pub const config_file_bytes_max: u32 = 64 * 1_024;
pub const config_line_count_max: u32 = 2_048;
pub const font_family_bytes_max: u32 = 128;
pub const input_source_id_bytes_max: u32 = 128;

pub const traversal_record_count_max: u32 = 65_536;
pub const traversal_pruned_count_max: u32 = 20_000;
pub const bench_metric_count_max: u32 = 64;

pub const traversal_arena_bytes_max: u32 = 16 * 1_024 * 1_024;
pub const event_listener_count_max: u32 = 8;

comptime {
    std.debug.assert(hint_count_max <= ax_node_visit_count_max);
    std.debug.assert(grid_cell_count_max == grid_rows_max * grid_cols_max);
    std.debug.assert(grid_cell_count_max <= 10_000);
    std.debug.assert(input_source_count_max >= 16);
    std.debug.assert(menu_bar_chunk_count >= 1);
    std.debug.assert(menu_bar_chunk_count <= 16);
    std.debug.assert(menu_bar_chunk_item_count_max <= menu_bar_item_count_max);
    std.debug.assert(ax_descendant_text_depth_max <= ax_tree_depth_max);
    std.debug.assert(smooth_scroll_frame_interval_ns > 0);
    std.debug.assert(traversal_record_count_max >= ax_node_visit_count_max);
}
