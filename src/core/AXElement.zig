const std = @import("std");
const constants = @import("constants");
const geometry = @import("geometry.zig");
const AXRole = @import("AXRole.zig").AXRole;
const AXNode = @import("AXNode.zig").AXNode;
const AXTraversalAttributes = @import("AXNode.zig").AXTraversalAttributes;
const BoundedList = @import("BoundedList.zig").BoundedList;
const TraversalRecorder = @import("TraversalRecorder.zig").TraversalRecorder;
const AXSkipReason = @import("TraversalRecorder.zig").AXSkipReason;
const BenchTimeline = @import("BenchTimeline.zig").BenchTimeline;

// Iterative, bounded port of `AxElement.findVisible()` from
// `Sources/VimiumNative/Core/AxElement.swift`. The recursive Swift traversal
// is converted to an explicit work stack with a fixed depth bound so deep
// trees cannot overflow the stack. Element order, skip reasons, and hint
// output match the Swift original: pre-order recording, post-order emission
// of hintable nodes, duplicate points dropped later.

pub const TraversalOptions = struct {
    window_bound: geometry.AXRect,
    status_bar_height_points: f64,
    hint_text_enabled: bool,
    small_node_threshold: u32,
    ignore_empty_depth: u32,
    cancel_requested: *const std.atomic.Value(bool),
    recorder: ?*TraversalRecorder,
    bench: ?*BenchTimeline,
};

pub const HintElement = struct {
    raw_node: AXNode,
    role: ?AXRole,
    bound: geometry.AXRect,
    raw_point: geometry.AXPoint,
    hint_point: geometry.AXPoint,
    search_term: []const u8,
    is_menu_bar_item: bool,
};

const Frame = struct {
    node: AXNode,
    attrs: AXTraversalAttributes,
    bound: ?geometry.AXRect,
    role: ?AXRole,
    visible_reason: ?AXSkipReason,
    empty_depth: u32,
    skip_reason: ?AXSkipReason,
    children: []const AXNode,
    child_index: u32,
    recorded: bool,
    pruned: bool,
};

const StackFrames = [constants.ax_tree_depth_max]Frame;

pub fn findVisibleHints(
    root_node: AXNode,
    options: TraversalOptions,
    arena: std.mem.Allocator,
    output: *BoundedList(HintElement, constants.hint_count_max),
) void {
    output.clear();
    var stack: StackFrames = undefined;
    var stack_count: u32 = 0;
    var visits: u32 = 0;

    if (!pushFrame(&stack, &stack_count, root_node, arena)) {
        root_node.release();
        return;
    }

    while (stack_count > 0) {
        if (options.cancel_requested.load(.acquire)) {
            unwindAndRelease(&stack, stack_count, output);
            return;
        }
        if (visits >= constants.ax_node_visit_count_max) {
            unwindAndRelease(&stack, stack_count, output);
            return;
        }
        visits += 1;

        const top_index = stack_count - 1;
        const frame = &stack[top_index];

        if (!frame.recorded) {
            frame.recorded = true;
            decideSkipReason(frame, &stack, stack_count, options, arena);
            recordFrame(frame, options, &stack, stack_count);
            if (frame.pruned) {
                releaseFrameChildren(frame, 0);
                frame.node.release();
                stack_count -= 1;
                continue;
            }
        }

        if (frame.child_index < frame.children.len) {
            const child = frame.children[frame.child_index];
            frame.child_index += 1;
            if (stack_count >= constants.ax_tree_depth_max) {
                child.release();
                continue;
            }
            if (!pushFrame(&stack, &stack_count, child, arena)) {
                child.release();
                continue;
            }
            continue;
        }

        // Children processed: emit in post-order when hinted.
        if (frame.skip_reason == null) {
            if (frame.bound) |bound| {
                output.append(.{
                    .raw_node = frame.node,
                    .role = frame.role,
                    .bound = bound,
                    .raw_point = bound.origin,
                    .hint_point = geometry.rectCenter(bound),
                    .search_term = "",
                    .is_menu_bar_item = false,
                }) catch {
                    // Ownership only transfers on a successful append.
                    frame.node.release();
                };
            } else {
                frame.node.release();
            }
        } else {
            frame.node.release();
        }
        stack_count -= 1;
    }
}

fn releaseFrameChildren(frame: *Frame, first_index: u32) void {
    var index = first_index;
    while (index < frame.children.len) : (index += 1) {
        frame.children[index].release();
    }
}

fn unwindAndRelease(
    stack: *StackFrames,
    stack_count: u32,
    output: *BoundedList(HintElement, constants.hint_count_max),
) void {
    var index = stack_count;
    while (index > 0) {
        index -= 1;
        const frame = &stack[index];
        releaseFrameChildren(frame, frame.child_index);
        frame.node.release();
    }
    for (output.constSlice()) |hint| {
        hint.raw_node.release();
    }
    output.clear();
}

fn pushFrame(
    stack: *StackFrames,
    stack_count: *u32,
    node: AXNode,
    arena: std.mem.Allocator,
) bool {
    if (stack_count.* >= stack.len) {
        return false;
    }
    const parent = if (stack_count.* > 0) &stack[stack_count.* - 1] else null;
    const frame = &stack[stack_count.*];
    frame.node = node;
    frame.attrs = node.traversalAttributes(arena);
    frame.role = if (frame.attrs.role_text) |role_text| AXRole.fromString(role_text) else null;
    frame.bound = boundFromAttributes(frame.attrs);
    frame.visible_reason = visibleReason(frame.bound);
    frame.empty_depth = if (frame.visible_reason == .empty_bound and parent != null)
        parent.?.empty_depth + 1
    else
        0;
    frame.children = frame.attrs.children;
    frame.child_index = 0;
    frame.recorded = false;
    frame.pruned = false;
    frame.skip_reason = null;
    stack_count.* += 1;
    return true;
}

fn boundFromAttributes(attrs: AXTraversalAttributes) ?geometry.AXRect {
    const position = attrs.position orelse return null;
    const size = attrs.size orelse return null;
    return .{ .origin = position, .size = size };
}

fn visibleReason(bound: ?geometry.AXRect) ?AXSkipReason {
    const rect = bound orelse return .no_bound;
    if (!geometry.rectHasPositiveArea(rect)) {
        return .empty_bound;
    }
    return null;
}

fn decideSkipReason(
    frame: *Frame,
    stack: *StackFrames,
    stack_count: u32,
    options: TraversalOptions,
    arena: std.mem.Allocator,
) void {
    if (hasCycleAncestor(frame, stack, stack_count)) {
        frame.skip_reason = .cycle;
        frame.pruned = true;
        return;
    }

    if (frame.visible_reason != null) {
        if (frame.visible_reason == .empty_bound and frame.empty_depth <= options.ignore_empty_depth) {
            frame.skip_reason = .empty_bound_traversed;
            frame.pruned = false;
            return;
        }
        frame.skip_reason = frame.visible_reason;
        frame.pruned = true;
        return;
    }

    // Visible: prune the whole subtree when the bound does not intersect the
    // window (the root frame's bound). `parents.first` in Swift is the root.
    if (frame.bound) |bound| {
        if (rootBound(stack)) |window_bound| {
            if (!geometry.rectIntersects(bound, window_bound)) {
                frame.skip_reason = .offscreen;
                frame.pruned = true;
                return;
            }
        }
    }

    frame.skip_reason = unhintableReason(frame, stack, stack_count, options, arena);
    frame.pruned = false;
}

fn hasCycleAncestor(frame: *Frame, stack: *StackFrames, stack_count: u32) bool {
    const identity = frame.node.identity();
    var index = stack_count;
    while (index > 0) {
        index -= 1;
        if (&stack[index] == frame) {
            continue;
        }
        if (stack[index].node.identity() == identity and stack[index].node.eql(frame.node)) {
            return true;
        }
    }
    return false;
}

fn rootBound(stack: *StackFrames) ?geometry.AXRect {
    return stack[0].bound;
}

fn unhintableReason(
    frame: *Frame,
    stack: *StackFrames,
    stack_count: u32,
    options: TraversalOptions,
    arena: std.mem.Allocator,
) ?AXSkipReason {
    const bound = frame.bound orelse return .no_bound;
    const role = frame.role orelse return .unknown_role;

    if (bound.size.width <= 1 or bound.size.height <= 1) {
        return .too_small;
    }
    if (role.isUnhintable()) {
        return .unhintable_role;
    }
    if (role == .static_text) {
        if (hasHintableAncestor(frame, stack, stack_count)) {
            return .nested_in_hintable_parent;
        }
        if (!options.hint_text_enabled) {
            return .static_text_disabled;
        }
        if (!nodeHasContent(frame.node, arena)) {
            return .text_without_content;
        }
    }

    // The element must intersect the normalized window bound (window minus the
    // status bar), mirroring Swift's index-0-parent normalization (the root).
    if (rootBound(stack)) |window_bound| {
        const normalized = normalizeWindowBound(window_bound, options.status_bar_height_points);
        const intersection = geometry.rectIntersection(bound, normalized);
        if (intersection == null or !geometry.rectHasPositiveArea(intersection.?)) {
            return .outside_window;
        }
    }
    return null;
}

fn hasHintableAncestor(frame: *Frame, stack: *StackFrames, stack_count: u32) bool {
    var index = stack_count;
    while (index > 0) {
        index -= 1;
        if (&stack[index] == frame) {
            continue;
        }
        if (stack[index].skip_reason == null) {
            return true;
        }
    }
    return false;
}

fn recordFrame(
    frame: *Frame,
    options: TraversalOptions,
    stack: *StackFrames,
    stack_count: u32,
) void {
    _ = stack;
    if (options.recorder) |recorder| {
        recorder.record(
            frame.node.identity(),
            frame.skip_reason,
            stack_count - 1,
            frame.bound,
            frame.role,
            @intCast(@min(frame.children.len, std.math.maxInt(u32))),
        );
    }
}

pub fn deduplicateHintsByPoint(
    hints: *BoundedList(HintElement, constants.hint_count_max),
    recorder: ?*TraversalRecorder,
) void {
    var write_index: u32 = 0;
    var read_index: u32 = 0;
    while (read_index < hints.count) : (read_index += 1) {
        const candidate = hints.items_buffer[read_index];
        var duplicate = false;
        var scan_index: u32 = 0;
        while (scan_index < write_index) : (scan_index += 1) {
            if (hints.items_buffer[scan_index].hint_point.eql(candidate.hint_point)) {
                duplicate = true;
                break;
            }
        }
        if (!duplicate) {
            hints.items_buffer[write_index] = candidate;
            write_index += 1;
        } else {
            candidate.raw_node.release();
        }
    }
    hints.count = write_index;

    if (recorder) |recorder_ptr| {
        var identities: [constants.hint_count_max]u64 = undefined;
        var identity_count: u32 = 0;
        var index: u32 = 0;
        while (index < hints.count) : (index += 1) {
            identities[identity_count] = hints.items_buffer[index].raw_node.identity();
            identity_count += 1;
            if (identity_count >= identities.len) {
                break;
            }
        }
        recorder_ptr.markDuplicates(identities[0..identity_count]);
    }
}

pub fn copyTextForNode(
    node: AXNode,
    arena: std.mem.Allocator,
) ?[]const u8 {
    if (ownTextForNode(node, arena)) |text| {
        return text;
    }

    // Iterative BFS over descendants, bounded by depth and count. The local
    // queues intentionally stay small: text collection only needs a handful
    // of pending descendants, not the whole children cap.
    const text_bfs_capacity: u32 = 256;
    var queue: BoundedList(AXNode, text_bfs_capacity) = .{};
    var depths: BoundedList(u8, text_bfs_capacity) = .{};
    var texts: BoundedList([]const u8, text_bfs_capacity) = .{};
    var head: u32 = 0;
    enqueueTextChildren(node.children(arena), 0, &queue, &depths, &texts, arena);
    while (head < queue.count) {
        const current = queue.items_buffer[head];
        const current_depth = depths.items_buffer[head];
        head += 1;
        if (current_depth >= constants.ax_descendant_text_depth_max) {
            current.release();
            continue;
        }
        enqueueTextChildren(current.children(arena), current_depth + 1, &queue, &depths, &texts, arena);
        current.release();
    }

    if (texts.count == 0) {
        return null;
    }
    var total: usize = 0;
    for (texts.constSlice()) |text| {
        total += text.len + 1;
    }
    const joined = arena.alloc(u8, total) catch return null;
    var offset: usize = 0;
    for (texts.constSlice(), 0..) |text, index| {
        @memcpy(joined[offset .. offset + text.len], text);
        offset += text.len;
        if (index + 1 < texts.count) {
            joined[offset] = ' ';
            offset += 1;
        }
    }
    return joined[0..offset];
}

fn enqueueTextChildren(
    nodes: []const AXNode,
    depth: u8,
    queue: *BoundedList(AXNode, 256),
    depths: *BoundedList(u8, 256),
    texts: *BoundedList([]const u8, 256),
    arena: std.mem.Allocator,
) void {
    for (nodes) |child| {
        const attrs = child.traversalAttributes(arena);
        // This BFS only needs the role; the child handles fetched here are
        // owned, so release them (they are re-fetched when the node is popped).
        for (attrs.children) |grandchild| {
            grandchild.release();
        }
        const child_role = if (attrs.role_text) |role_text| AXRole.fromString(role_text) else null;
        if (child_role == .static_text) {
            if (ownTextForNode(child, arena)) |text| {
                texts.append(text) catch {};
            }
            child.release();
        } else {
            queue.append(child) catch {
                child.release();
                continue;
            };
            depths.append(depth) catch {
                _ = queue.pop();
                child.release();
            };
        }
    }
}

pub fn ownTextForNode(
    node: AXNode,
    arena: std.mem.Allocator,
) ?[]const u8 {
    const attributes = [_][]const u8{ "AXValue", "AXTitle", "AXDescription" };
    for (attributes) |attribute| {
        const raw = node.attributeString(attribute, arena) orelse continue;
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        if (trimmed.len > 0) {
            return trimmed;
        }
    }
    return null;
}

pub fn normalizeWindowBound(window_bound: geometry.AXRect, status_bar_height_points: f64) geometry.AXRect {
    var height = window_bound.size.height - status_bar_height_points;
    if (height < 0.0) {
        height = 0.0;
    }
    return .{
        .origin = window_bound.origin,
        .size = .{ .width = window_bound.size.width, .height = height },
    };
}

fn nodeHasContent(node: AXNode, arena: std.mem.Allocator) bool {
    const attributes = [_][]const u8{ "AXTitle", "AXValue", "AXDescription", "AXLabelValue" };
    for (attributes) |attribute| {
        const raw = node.attributeString(attribute, arena) orelse continue;
        for (raw) |char| {
            if (std.ascii.isAlphabetic(char) or std.ascii.isHex(char)) {
                return true;
            }
        }
    }
    return false;
}
