const std = @import("std");
const constants = @import("constants");
const geometry = @import("geometry.zig");
const AXRole = @import("AXRole.zig").AXRole;
const AXNode = @import("AXNode.zig").AXNode;
const AXTraversalAttributes = @import("AXNode.zig").AXTraversalAttributes;
const BoundedList = @import("BoundedList.zig").BoundedList;
const HintElement = @import("AXElement.zig").HintElement;

// Platform-agnostic menu bar scanner backed by an injectable hit-test
// callback, so the parallel/hit-test orchestration can be unit-tested
// without macOS Accessibility. Mirrors `MenuBarItems.scan` from
// `Sources/VimiumNative/Core/MenuBarItems.swift`.

pub const HitTestError = error{Unresponsive};

pub const MenuBarItem = struct {
    raw_node: AXNode,
    attributes: AXTraversalAttributes,
};

pub const HitTestFn = *const fn (
    context: *anyopaque,
    point: geometry.AXPoint,
    arena: std.mem.Allocator,
) HitTestError!?MenuBarItem;

pub fn scanMenuBarChunk(options: struct {
    menu_bar_rect: geometry.AXRect,
    chunk_start_x: f64,
    chunk_end_x: f64,
    step_points: f64,
    hit_test_context: *anyopaque,
    hit_test_callback: HitTestFn,
    arena: std.mem.Allocator,
    output: *BoundedList(MenuBarItem, constants.menu_bar_chunk_item_count_max),
}) void {
    options.output.clear();
    if (options.chunk_end_x <= options.chunk_start_x or options.step_points <= 0.0) {
        return;
    }
    var x = options.chunk_start_x;
    var steps: u32 = 0;
    const mid_y = options.menu_bar_rect.minY() + options.menu_bar_rect.size.height / 2;
    while (x < options.chunk_end_x) : (steps += 1) {
        if (steps >= constants.menu_bar_chunk_step_count_max) {
            return;
        }
        const item: ?MenuBarItem = options.hit_test_callback(
            options.hit_test_context,
            .{ .x = x, .y = mid_y },
            options.arena,
        ) catch {
            // A hung app aborts the rest of the chunk: every further point
            // would drain the per-app messaging timeout.
            return;
        };
        const found = item orelse {
            x += options.step_points;
            continue;
        };
        const role = if (found.attributes.role_text) |role_text|
            AXRole.fromString(role_text)
        else
            null;
        const is_item_role = role == .menu_bar_item or role == .button;
        if (!is_item_role) {
            // Gaps between items hit the menu bar container itself.
            found.raw_node.release();
            x += options.step_points;
            continue;
        }
        options.output.append(found) catch {
            found.raw_node.release();
            return;
        };
        const item_max_x = if (found.attributes.position) |position|
            position.x + if (found.attributes.size) |size| size.width else 0.0
        else
            x;
        const next_x = @max(x + options.step_points, item_max_x + 1);
        x = next_x;
    }
}

pub fn buildMenuBarHints(
    items: []const MenuBarItem,
    arena: std.mem.Allocator,
    output: *BoundedList(HintElement, constants.menu_bar_item_count_max),
) void {
    _ = arena;
    output.clear();
    for (items, 0..) |item, index| {
        const role = if (item.attributes.role_text) |role_text|
            AXRole.fromString(role_text)
        else
            null;
        if (role != .menu_bar_item and role != .button) {
            item.raw_node.release();
            continue;
        }
        const position = item.attributes.position orelse {
            item.raw_node.release();
            continue;
        };
        const size = item.attributes.size orelse {
            item.raw_node.release();
            continue;
        };
        const bound = geometry.AXRect{ .origin = position, .size = size };
        if (!geometry.rectHasPositiveArea(bound)) {
            item.raw_node.release();
            continue;
        }
        if (size.width <= 1 or size.height <= 1) {
            item.raw_node.release();
            continue;
        }
        output.append(.{
            .raw_node = item.raw_node,
            .role = role,
            .bound = bound,
            .raw_point = bound.origin,
            .hint_point = geometry.rectCenter(bound),
            .search_term = "",
            .is_menu_bar_item = true,
        }) catch {
            // The input list is consumed by this function; release the rest
            // so a full output cannot leak handles.
            item.raw_node.release();
            for (items[index + 1 ..]) |remaining| {
                remaining.raw_node.release();
            }
            return;
        };
    }
}
