const std = @import("std");
const c = @import("c_imports.zig").c;
const constants = @import("constants");
const geometry = @import("../core/geometry.zig");
const AXNode = @import("../core/AXNode.zig").AXNode;
const AXTraversalAttributes = @import("../core/AXNode.zig").AXTraversalAttributes;
const BoundedList = @import("../core/BoundedList.zig").BoundedList;
const MenuBarScanner = @import("../core/MenuBarScanner.zig");
const MenuBarItem = MenuBarScanner.MenuBarItem;
const ax_bridge = @import("ax_bridge.zig");
const window_host = @import("window_host.zig");

// Orchestrates the menu bar scan: queries the active screen's menu bar rect,
// spawns `menu_bar_chunk_count` worker threads hit-testing disjoint chunks,
// and merges the per-chunk results.

const ChunkContext = struct {
    chunk_index: u32,
    menu_bar_rect: geometry.AXRect,
    chunk_start_x: f64,
    chunk_end_x: f64,
    arena_buffer: []u8,
    output: *BoundedList(MenuBarItem, constants.menu_bar_chunk_item_count_max),
};

fn chunkHitTest(context: *anyopaque, point: geometry.AXPoint, arena: std.mem.Allocator) MenuBarScanner.HitTestError!?MenuBarItem {
    _ = context;
    const node = try ax_bridge.menuBarHitTest(
        point,
        constants.menu_bar_messaging_timeout_seconds,
    ) orelse return null;
    const attrs = ax_bridge.menuBarItemAttributes(node, arena);
    return .{ .raw_node = node, .attributes = attrs };
}

fn runChunkWorker(context: *ChunkContext) void {
    var arena_impl = std.heap.FixedBufferAllocator.init(context.arena_buffer);
    var chunk_output = BoundedList(MenuBarItem, constants.menu_bar_chunk_item_count_max){};
    MenuBarScanner.scanMenuBarChunk(.{
        .menu_bar_rect = context.menu_bar_rect,
        .chunk_start_x = context.chunk_start_x,
        .chunk_end_x = context.chunk_end_x,
        .step_points = constants.menu_bar_step_points,
        .hit_test_context = context,
        .hit_test_callback = chunkHitTest,
        .arena = arena_impl.allocator(),
        .output = &chunk_output,
    });
    context.output.* = chunk_output;
}

pub fn menuBarRectAx() ?geometry.AXRect {
    const metrics = window_host.mainScreenMetrics();
    if (metrics.primary_height_points <= 0) {
        return null;
    }
    const screen_frame_ax = window_host.cocoaFrameToAXRect(metrics.main_frame_cocoa, metrics.primary_height_points);
    var height = metrics.menu_bar_height_points;
    if (height < 24.0) {
        height = 24.0;
    }
    return .{
        .origin = .{ .x = screen_frame_ax.minX(), .y = screen_frame_ax.minY() },
        .size = .{ .width = screen_frame_ax.size.width, .height = height },
    };
}

pub fn scanMenuBar(
    menu_bar_rect: geometry.AXRect,
    arena: std.mem.Allocator,
    combined: *BoundedList(MenuBarItem, constants.menu_bar_item_count_max),
) void {
    combined.clear();
    if (geometry.rectIsEmpty(menu_bar_rect)) {
        return;
    }
    // Each worker owns a disjoint slice, so its FixedBufferAllocator cannot
    // race. Slices live in the caller's arena until traversal completes. A
    // menu-bar hit test only fetches role/position/size, so 4 KiB per worker
    // is plenty.
    const chunk_buffer_bytes: usize = 4 * 1024;
    const chunk_buffers = arena.alloc([]u8, constants.menu_bar_chunk_count) catch return;
    for (chunk_buffers) |*buffer| {
        buffer.* = arena.alloc(u8, chunk_buffer_bytes) catch return;
    }
    const chunk_width = menu_bar_rect.size.width / constants.menu_bar_chunk_count;
    var chunks: [constants.menu_bar_chunk_count]BoundedList(MenuBarItem, constants.menu_bar_chunk_item_count_max) = undefined;
    var contexts: [constants.menu_bar_chunk_count]ChunkContext = undefined;
    var threads: [constants.menu_bar_chunk_count]?std.Thread = undefined;

    for (0..constants.menu_bar_chunk_count) |chunk_index| {
        chunks[chunk_index] = .{};
        const start_x = menu_bar_rect.minX() + @as(f64, @floatFromInt(chunk_index)) * chunk_width;
        contexts[chunk_index] = .{
            .chunk_index = @intCast(chunk_index),
            .menu_bar_rect = menu_bar_rect,
            .chunk_start_x = start_x,
            .chunk_end_x = start_x + chunk_width,
            .arena_buffer = chunk_buffers[chunk_index],
            .output = &chunks[chunk_index],
        };
        threads[chunk_index] = null;
    }

    for (0..constants.menu_bar_chunk_count) |chunk_index| {
        threads[chunk_index] = std.Thread.spawn(
            .{ .stack_size = 256 * 1024 },
            runChunkWorker,
            .{&contexts[chunk_index]},
        ) catch null;
    }
    for (0..constants.menu_bar_chunk_count) |chunk_index| {
        if (threads[chunk_index]) |thread| {
            thread.join();
        }
    }

    var combined_full = false;
    for (0..constants.menu_bar_chunk_count) |chunk_index| {
        for (chunks[chunk_index].constSlice()) |item| {
            if (combined_full) {
                item.raw_node.release();
                continue;
            }
            combined.append(item) catch {
                item.raw_node.release();
                combined_full = true;
            };
        }
    }
    deduplicateMenuBarItems(combined);
}

fn deduplicateMenuBarItems(items: *BoundedList(MenuBarItem, constants.menu_bar_item_count_max)) void {
    var write_index: u32 = 0;
    var read_index: u32 = 0;
    while (read_index < items.count) : (read_index += 1) {
        const candidate = items.items_buffer[read_index];
        var duplicate = false;
        var scan_index: u32 = 0;
        while (scan_index < write_index) : (scan_index += 1) {
            if (items.items_buffer[scan_index].raw_node.eql(candidate.raw_node)) {
                duplicate = true;
                break;
            }
        }
        if (!duplicate) {
            items.items_buffer[write_index] = candidate;
            write_index += 1;
        } else {
            candidate.raw_node.release();
        }
    }
    items.count = write_index;
}
