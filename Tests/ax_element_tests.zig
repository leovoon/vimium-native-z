const std = @import("std");
const core = @import("core");
const constants = @import("constants");
const MockAXNode = @import("MockAXNode.zig").MockAXNode;
const geometry = core.geometry;
const AXRole = core.AXRole.AXRole;
const AXElement = core.AXElement;
const TraversalOptions = core.AXElement.TraversalOptions;
const TraversalRecorder = core.TraversalRecorder.TraversalRecorder;
const AXSkipReason = core.TraversalRecorder.AXSkipReason;

pub fn run() !void {
    try testVisibleButtonIsReturned();
    try testZeroSizedElementIsExcluded();
    try testUnhintableContainerRoleIsSkippedButChildrenAreKept();
    try testOffscreenSubtreeIsPruned();
    try testStaticTextNestedInHintableParentIsExcluded();
    try testStaticTextIsHintableWhenOptionEnabledAndNotNestedInHintableParent();
    try testCyclicTreeDoesNotRecurseInfinitelyAndDropsRevisitedAncestor();
    try testCycleDetectionUsesLogicalIdentityForDistinctHandles();
    try testCancelledTraversalReturnsEmpty();
    try testIgnoreEmptyDepthTraversesEmptyElementsInARow();
    try testRecorderKeepsTreeOrderAndSkipReasons();
    try testCopyTextPrefersOwnText();
    try testCopyTextFallsBackToDescendantText();
    try testCopyTextIsNilWithoutText();
    try testDuplicatePointDeduplication();
    try testSmallNodeThresholdDoesNotChangeOutcome();
    try testOutsideWindowElementIsNotHintableButChildrenTraversed();
    try testPrunedSubtreeReleasesEveryOwnedHandle();
    try testSkippedNodeReleasedWhileHintSurvivesUntilCallerReleases();
    try testDuplicatePointReleasesExactlyOneHandle();
    try testCancellationMidTraversalReleasesEveryHandle();
    try testKnownRoleParsingDoesNotAllocate();
}

const window_frame = geometry.AXRect{
    .origin = .{ .x = 0.0, .y = 0.0 },
    .size = .{ .width = 200.0, .height = 200.0 },
};
const status_bar_height: f64 = 24.0;

const TestEnv = struct {
    allocator: std.mem.Allocator,
    arena_buffer: [64 * 1024]u8 = undefined,
    arena_impl: std.heap.FixedBufferAllocator = undefined,
    cancel: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    recorder: TraversalRecorder = .{},
    recorder_entries: [4096]core.TraversalRecorder.Entry = undefined,

    fn init(allocator: std.mem.Allocator) TestEnv {
        var env = TestEnv{ .allocator = allocator };
        env.arena_impl = std.heap.FixedBufferAllocator.init(&env.arena_buffer);
        env.recorder.init(.{});
        return env;
    }

    fn arena(self: *TestEnv) std.mem.Allocator {
        return self.arena_impl.allocator();
    }
};

fn makeNode(env: *TestEnv, role: AXRole, frame: geometry.AXRect) *MockAXNode {
    const node = MockAXNode.create(env.allocator);
    node.role = role;
    node.frame = frame;
    return node;
}

fn setChildren(node: *MockAXNode, children: []const *MockAXNode) void {
    node.children = children;
}

fn findHints(env: *TestEnv, root: *MockAXNode, options_mod: struct {
    hint_text_enabled: bool = false,
    ignore_empty_depth: u32 = 0,
    small_node_threshold: u32 = 750,
    with_recorder: bool = false,
}) []const core.AXElement.HintElement {
    var output: core.BoundedList(core.AXElement.HintElement, constants.hint_count_max) = .{};
    if (options_mod.with_recorder) {
        env.recorder.begin(true, &env.recorder_entries);
    }
    const options = TraversalOptions{
        .window_bound = window_frame,
        .status_bar_height_points = status_bar_height,
        .hint_text_enabled = options_mod.hint_text_enabled,
        .small_node_threshold = options_mod.small_node_threshold,
        .ignore_empty_depth = options_mod.ignore_empty_depth,
        .cancel_requested = &env.cancel,
        .recorder = if (options_mod.with_recorder) &env.recorder else null,
        .bench = null,
    };
    AXElement.findVisibleHints(root.node(), options, env.arena(), &output);
    // Copy into a stable arena slice for assertions.
    const hints = env.arena().dupe(core.AXElement.HintElement, output.constSlice()) catch &.{};
    return hints;
}

fn testVisibleButtonIsReturned() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(window, &.{button});

    const hints = findHints(&env, window, .{});
    try std.testing.expectEqual(@as(usize, 1), hints.len);
    try std.testing.expectEqual(AXRole.button, hints[0].role.?);
}

fn testZeroSizedElementIsExcluded() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const hidden_button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 0.0, .height = 20.0 },
    });
    const visible_button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(window, &.{ hidden_button, visible_button });

    const hints = findHints(&env, window, .{});
    try std.testing.expectEqual(@as(usize, 1), hints.len);
    try std.testing.expectEqual(@as(f64, 20.0), hints[0].bound.size.width);
}

fn testUnhintableContainerRoleIsSkippedButChildrenAreKept() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const group = makeNode(&env, .group, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 100.0, .height = 100.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(group, &.{button});
    setChildren(window, &.{group});

    const hints = findHints(&env, window, .{});
    try std.testing.expectEqual(@as(usize, 1), hints.len);
    try std.testing.expectEqual(AXRole.button, hints[0].role.?);
}

fn testOffscreenSubtreeIsPruned() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const inner_button = makeNode(&env, .button, .{
        .origin = .{ .x = 10.0, .y = 10.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const offscreen_group = makeNode(&env, .group, .{
        .origin = .{ .x = 0.0, .y = 500.0 },
        .size = .{ .width = 100.0, .height = 100.0 },
    });
    const partial_button = makeNode(&env, .button, .{
        .origin = .{ .x = 190.0, .y = 50.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(offscreen_group, &.{inner_button});
    setChildren(window, &.{ offscreen_group, partial_button });

    const hints = findHints(&env, window, .{});
    try std.testing.expectEqual(@as(usize, 1), hints.len);
    try std.testing.expectEqual(@as(f64, 190.0), hints[0].bound.minX());
}

fn testStaticTextNestedInHintableParentIsExcluded() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const label = makeNode(&env, .static_text, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 10.0, .height = 10.0 },
    });
    label.attributes = &.{.{
        .name = "AXValue",
        .value = "hello",
    }};
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(button, &.{label});
    setChildren(window, &.{button});

    const hints = findHints(&env, window, .{});
    try std.testing.expectEqual(@as(usize, 1), hints.len);
    try std.testing.expectEqual(AXRole.button, hints[0].role.?);
}

fn testStaticTextIsHintableWhenOptionEnabledAndNotNestedInHintableParent() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const label = makeNode(&env, .static_text, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 10.0, .height = 10.0 },
    });
    label.attributes = &.{.{
        .name = "AXValue",
        .value = "hello",
    }};
    const group = makeNode(&env, .group, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 100.0, .height = 100.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(group, &.{label});
    setChildren(window, &.{group});

    const hints = findHints(&env, window, .{ .hint_text_enabled = true });
    try std.testing.expectEqual(@as(usize, 1), hints.len);
    try std.testing.expectEqual(AXRole.static_text, hints[0].role.?);
}

fn testCyclicTreeDoesNotRecurseInfinitelyAndDropsRevisitedAncestor() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const node_a = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 200.0, .height = 800.0 },
    });
    const node_b = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 200.0, .height = 800.0 },
    });
    setChildren(node_a, &.{node_b});
    setChildren(node_b, &.{node_a});

    const hints = findHints(&env, node_a, .{});
    try std.testing.expectEqual(@as(usize, 2), hints.len);
}

fn testCycleDetectionUsesLogicalIdentityForDistinctHandles() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    // Two distinct node pointers, like two AXUIElementRef IPC handles that
    // refer to the same underlying UI element. The cycle closes at node_c,
    // which equals its ancestor node_a despite being a different handle.
    const node_a = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 200.0, .height = 800.0 },
    });
    const node_b = makeNode(&env, .button, .{
        .origin = .{ .x = 10.0, .y = 10.0 },
        .size = .{ .width = 100.0, .height = 100.0 },
    });
    const node_c = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 200.0, .height = 800.0 },
    });
    node_a.logical_identity = 42;
    node_b.logical_identity = 7;
    node_c.logical_identity = 42;
    setChildren(node_a, &.{node_b});
    setChildren(node_b, &.{node_c});
    setChildren(node_c, &.{node_a});

    const handle_a = node_a.node();
    const handle_c = node_c.node();
    try std.testing.expect(handle_a.ptr != handle_c.ptr);
    try std.testing.expectEqual(handle_a.identity(), handle_c.identity());
    try std.testing.expect(handle_a.eql(handle_c));

    const hints = findHints(&env, node_a, .{});
    try std.testing.expectEqual(@as(usize, 2), hints.len);
}

fn testCancelledTraversalReturnsEmpty() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(window, &.{button});

    env.cancel.store(true, .release);
    const hints = findHints(&env, window, .{});
    env.cancel.store(false, .release);
    try std.testing.expectEqual(@as(usize, 0), hints.len);
}

fn testIgnoreEmptyDepthTraversesEmptyElementsInARow() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 10.0, .y = 10.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const inner = makeNode(&env, .group, .{
        .origin = .{ .x = 200.0, .y = 0.0 },
        .size = .{ .width = 0.0, .height = 100.0 },
    });
    const outer = makeNode(&env, .group, .{
        .origin = .{ .x = 200.0, .y = 0.0 },
        .size = .{ .width = 0.0, .height = 100.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(inner, &.{button});
    setChildren(outer, &.{inner});
    setChildren(window, &.{outer});

    var hint_counts: [3]usize = undefined;
    var depth: u32 = 0;
    while (depth <= 2) : (depth += 1) {
        hint_counts[depth] = findHints(&env, window, .{ .ignore_empty_depth = depth }).len;
    }
    try std.testing.expectEqualSlices(usize, &[_]usize{ 0, 0, 1 }, &hint_counts);
}

fn testRecorderKeepsTreeOrderAndSkipReasons() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const tiny = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 1.0, .height = 20.0 },
    });
    const group = makeNode(&env, .group, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 100.0, .height = 100.0 },
    });
    const offscreen = makeNode(&env, .group, .{
        .origin = .{ .x = 0.0, .y = 500.0 },
        .size = .{ .width = 100.0, .height = 100.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(group, &.{ button, tiny });
    setChildren(window, &.{ group, offscreen });

    _ = findHints(&env, window, .{ .with_recorder = true });

    const entries = env.recorder.entries();
    var recorded_buffer: [8][64]u8 = undefined;
    var recorded: [8][]const u8 = undefined;
    try std.testing.expectEqual(@as(u32, 5), @as(u32, @intCast(entries.len)));
    for (entries, 0..) |entry, index| {
        const reason_text = if (entry.skip_reason) |reason| reason.label() else "hinted";
        recorded[index] = std.fmt.bufPrint(
            &recorded_buffer[index],
            "{d} {s}",
            .{ entry.depth, reason_text },
        ) catch "";
    }
    try std.testing.expectEqualStrings("0 unhintable-role", recorded[0]);
    try std.testing.expectEqualStrings("1 unhintable-role", recorded[1]);
    try std.testing.expectEqualStrings("2 hinted", recorded[2]);
    try std.testing.expectEqualStrings("2 too-small", recorded[3]);
    try std.testing.expectEqualStrings("1 offscreen", recorded[4]);
}

fn testCopyTextPrefersOwnText() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const label = makeNode(&env, .static_text, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 10.0, .height = 10.0 },
    });
    label.attributes = &.{.{
        .name = "AXValue",
        .value = "Child",
    }};
    const field = makeNode(&env, .text_field, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    field.attributes = &.{.{
        .name = "AXValue",
        .value = "  Own value \n",
    }};
    setChildren(field, &.{label});

    const text = AXElement.copyTextForNode(field.node(), env.arena()).?;
    try std.testing.expectEqualStrings("Own value", text);
}

fn testCopyTextFallsBackToDescendantText() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const first = makeNode(&env, .static_text, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 10.0, .height = 10.0 },
    });
    first.attributes = &.{.{
        .name = "AXValue",
        .value = "Sign",
    }};
    const second = makeNode(&env, .static_text, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 10.0, .height = 10.0 },
    });
    second.attributes = &.{.{
        .name = "AXTitle",
        .value = "in",
    }};
    const group = makeNode(&env, .group, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 30.0, .height = 30.0 },
    });
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 40.0, .height = 40.0 },
    });
    setChildren(group, &.{second});
    setChildren(button, &.{ first, group });

    const text = AXElement.copyTextForNode(button.node(), env.arena()).?;
    try std.testing.expectEqualStrings("Sign in", text);
}

fn testCopyTextIsNilWithoutText() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const image = makeNode(&env, .image, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 10.0, .height = 10.0 },
    });
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    setChildren(button, &.{image});

    try std.testing.expect(AXElement.copyTextForNode(button.node(), env.arena()) == null);
}

fn testDuplicatePointDeduplication() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    // Two buttons with identical centers.
    const button_a = makeNode(&env, .button, .{
        .origin = .{ .x = 10.0, .y = 10.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const button_b = makeNode(&env, .button, .{
        .origin = .{ .x = 10.0, .y = 10.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(window, &.{ button_a, button_b });

    var output: core.BoundedList(core.AXElement.HintElement, constants.hint_count_max) = .{};
    const options = TraversalOptions{
        .window_bound = window_frame,
        .status_bar_height_points = status_bar_height,
        .hint_text_enabled = false,
        .small_node_threshold = 750,
        .ignore_empty_depth = 0,
        .cancel_requested = &env.cancel,
        .recorder = null,
        .bench = null,
    };
    AXElement.findVisibleHints(window.node(), options, env.arena(), &output);
    AXElement.deduplicateHintsByPoint(&output, null);
    try std.testing.expectEqual(@as(u32, 1), output.count);
}

fn testSmallNodeThresholdDoesNotChangeOutcome() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(window, &.{button});

    // The threshold only affects a legacy dead branch in the Swift source; a
    // hint set must not change when the threshold does.
    const hints_small = findHints(&env, window, .{ .small_node_threshold = 1 });
    const hints_large = findHints(&env, window, .{ .small_node_threshold = 100_000 });
    try std.testing.expectEqual(hints_small.len, hints_large.len);
    try std.testing.expectEqual(@as(usize, 1), hints_small.len);
}

fn testOutsideWindowElementIsNotHintableButChildrenTraversed() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    // A button inside the raw window but below the normalized window bound
    // (window height minus the status bar) is visited but skipped as
    // outside-window; it is not hinted.
    const parent = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 180.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(window, &.{parent});

    const hints = findHints(&env, window, .{});
    // parent (y 180..200) is inside the raw window (0..200) so it is not
    // pruned, but its intersection with the normalized window (0..176) is
    // empty, so it is skipped as outside-window.
    try std.testing.expectEqual(@as(usize, 0), hints.len);
}

const AXNode = core.AXNode.AXNode;
const HintList = core.BoundedList(core.AXElement.HintElement, constants.hint_count_max);

fn runTraversal(env: *TestEnv, root: AXNode, output: *HintList) void {
    const options = TraversalOptions{
        .window_bound = window_frame,
        .status_bar_height_points = status_bar_height,
        .hint_text_enabled = false,
        .small_node_threshold = 750,
        .ignore_empty_depth = 0,
        .cancel_requested = &env.cancel,
        .recorder = null,
        .bench = null,
    };
    AXElement.findVisibleHints(root, options, env.arena(), output);
}

fn testPrunedSubtreeReleasesEveryOwnedHandle() !void {
    MockAXNode.resetReleaseCount();
    var env = TestEnv.init(std.heap.page_allocator);
    const inner = makeNode(&env, .button, .{
        .origin = .{ .x = 10.0, .y = 10.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const offscreen = makeNode(&env, .group, .{
        .origin = .{ .x = 0.0, .y = 500.0 },
        .size = .{ .width = 100.0, .height = 100.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(offscreen, &.{inner});
    setChildren(window, &.{offscreen});

    var output: HintList = .{};
    runTraversal(&env, window.node(), &output);

    try std.testing.expectEqual(@as(u32, 0), output.count);
    // The pruned group and its never-visited child are released immediately.
    try std.testing.expectEqual(@as(u32, 1), offscreen.releases);
    try std.testing.expectEqual(@as(u32, 1), inner.releases);
    // The root is consumed by the traversal too.
    try std.testing.expectEqual(@as(u32, 1), window.releases);
    try std.testing.expectEqual(@as(usize, 3), MockAXNode.totalReleaseCount());
}

fn testSkippedNodeReleasedWhileHintSurvivesUntilCallerReleases() !void {
    MockAXNode.resetReleaseCount();
    var env = TestEnv.init(std.heap.page_allocator);
    const button = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const tiny = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 1.0, .height = 20.0 },
    });
    const group = makeNode(&env, .group, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 100.0, .height = 100.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(group, &.{ button, tiny });
    setChildren(window, &.{group});

    var output: HintList = .{};
    runTraversal(&env, window.node(), &output);

    try std.testing.expectEqual(@as(u32, 1), output.count);
    try std.testing.expectEqual(@as(u32, 1), tiny.releases);
    try std.testing.expectEqual(@as(u32, 1), group.releases);
    try std.testing.expectEqual(@as(u32, 1), window.releases);
    // The surviving hint owns its reference until the caller consumes it.
    try std.testing.expectEqual(@as(u32, 0), button.releases);

    output.items_buffer[0].raw_node.release();
    try std.testing.expectEqual(@as(u32, 1), button.releases);
    try std.testing.expectEqual(@as(usize, 4), MockAXNode.totalReleaseCount());
}

fn testDuplicatePointReleasesExactlyOneHandle() !void {
    MockAXNode.resetReleaseCount();
    var env = TestEnv.init(std.heap.page_allocator);
    const button_a = makeNode(&env, .button, .{
        .origin = .{ .x = 10.0, .y = 10.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const button_b = makeNode(&env, .button, .{
        .origin = .{ .x = 10.0, .y = 10.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(window, &.{ button_a, button_b });

    var output: HintList = .{};
    runTraversal(&env, window.node(), &output);
    try std.testing.expectEqual(@as(u32, 2), output.count);
    try std.testing.expectEqual(@as(u32, 0), button_a.releases);
    try std.testing.expectEqual(@as(u32, 0), button_b.releases);

    AXElement.deduplicateHintsByPoint(&output, null);
    try std.testing.expectEqual(@as(u32, 1), output.count);
    // The duplicate is released at dedupe time, the survivor only by caller.
    try std.testing.expectEqual(@as(u32, 1), button_b.releases);
    try std.testing.expectEqual(@as(u32, 0), button_a.releases);

    output.items_buffer[0].raw_node.release();
    try std.testing.expectEqual(@as(u32, 1), button_a.releases);
    try std.testing.expectEqual(@as(usize, 3), MockAXNode.totalReleaseCount());
}

const CancelHook = struct {
    cancel: *std.atomic.Value(bool),
    trigger: *MockAXNode,

    fn fire(node: *MockAXNode, context: ?*anyopaque) void {
        const self: *CancelHook = @ptrCast(@alignCast(context.?));
        if (node == self.trigger) {
            self.cancel.store(true, .release);
        }
    }
};

fn testCancellationMidTraversalReleasesEveryHandle() !void {
    MockAXNode.resetReleaseCount();
    var env = TestEnv.init(std.heap.page_allocator);
    const button_1 = makeNode(&env, .button, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const button_2 = makeNode(&env, .button, .{
        .origin = .{ .x = 40.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const button_3 = makeNode(&env, .button, .{
        .origin = .{ .x = 80.0, .y = 0.0 },
        .size = .{ .width = 20.0, .height = 20.0 },
    });
    const group = makeNode(&env, .group, .{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 100.0, .height = 100.0 },
    });
    const window = makeNode(&env, .window, window_frame);
    setChildren(group, &.{ button_1, button_2 });
    setChildren(window, &.{ group, button_3 });

    var hook = CancelHook{ .cancel = &env.cancel, .trigger = button_1 };
    button_1.traversal_hook = CancelHook.fire;
    button_1.hook_context = &hook;

    var output: HintList = .{};
    runTraversal(&env, window.node(), &output);

    // button_1 was hinted before cancellation, then released on unwind.
    try std.testing.expectEqual(@as(u32, 0), output.count);
    for ([_]*MockAXNode{ button_1, button_2, button_3, group, window }) |node| {
        try std.testing.expectEqual(@as(u32, 1), node.releases);
    }
    try std.testing.expectEqual(@as(usize, 5), MockAXNode.totalReleaseCount());
}

const CountingAllocator = struct {
    parent: std.mem.Allocator,
    allocs: usize = 0,

    fn allocator(self: *CountingAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable = std.mem.Allocator.VTable{
        .alloc = alloc,
        .resize = resize,
        .remap = remap,
        .free = free,
    };

    fn alloc(context: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(context));
        self.allocs += 1;
        return self.parent.rawAlloc(len, alignment, ret_addr);
    }

    fn resize(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *CountingAllocator = @ptrCast(@alignCast(context));
        return self.parent.rawResize(memory, alignment, new_len, ret_addr);
    }

    fn remap(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(context));
        return self.parent.rawRemap(memory, alignment, new_len, ret_addr);
    }

    fn free(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *CountingAllocator = @ptrCast(@alignCast(context));
        self.parent.rawFree(memory, alignment, ret_addr);
    }
};

fn testKnownRoleParsingDoesNotAllocate() !void {
    var buffer: [1024]u8 = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&buffer);
    var counting = CountingAllocator{ .parent = fixed.allocator() };
    const arena = counting.allocator();

    const known = AXNode.parseRoleText("AXButton", arena);
    try std.testing.expectEqualStrings("AXButton", known.?);
    try std.testing.expectEqual(@as(usize, 0), counting.allocs);

    const unknown = AXNode.parseRoleText("AXCustomWidget", arena);
    try std.testing.expectEqualStrings("AXCustomWidget", unknown.?);
    try std.testing.expectEqual(@as(usize, 1), counting.allocs);
}
