const std = @import("std");
const core = @import("core");
const constants = @import("constants");
const MockAXNode = @import("MockAXNode.zig").MockAXNode;
const geometry = core.geometry;
const AXRole = core.AXRole.AXRole;
const MenuBarScanner = core.MenuBarScanner;
const MenuBarItem = core.MenuBarScanner.MenuBarItem;
const HintElement = core.AXElement.HintElement;

pub fn run() !void {
    try testMenuBarScanSkipsPointsInsideFoundItems();
    try testMenuBarScanStopsChunkOfUnresponsiveApp();
    try testMenuBarHintsSkipUnhintableItems();
}

const bar_frame = geometry.AXRect{
    .origin = .{ .x = 0.0, .y = 0.0 },
    .size = .{ .width = 800.0, .height = 24.0 },
};

const ScanContext = struct {
    allocator: std.mem.Allocator,
    items: []const *MockAXNode,
    bar: *MockAXNode,
    hits: u32 = 0,
    hung_rect: ?geometry.AXRect = null,
};

fn hitTestCallback(context: *anyopaque, point: geometry.AXPoint, arena: std.mem.Allocator) MenuBarScanner.HitTestError!?MenuBarItem {
    const ctx: *ScanContext = @ptrCast(@alignCast(context));
    ctx.hits += 1;
    if (ctx.hung_rect) |hung| {
        if (geometry.rectContainsPoint(hung, point)) {
            return error.Unresponsive;
        }
    }
    for (ctx.items) |item| {
        if (item.frame) |frame| {
            if (geometry.rectContainsPoint(frame, point)) {
                var children_array: [1]core.AXNode.AXNode = undefined;
                children_array[0] = item.node();
                return .{
                    .raw_node = item.node(),
                    .attributes = .{
                        .role_text = item.role.?.toString(),
                        .position = frame.origin,
                        .size = frame.size,
                        .children = arena.dupe(core.AXNode.AXNode, children_array[0..1]) catch &.{},
                    },
                };
            }
        }
    }
    var children_array: [1]core.AXNode.AXNode = undefined;
    children_array[0] = ctx.bar.node();
    return .{
        .raw_node = ctx.bar.node(),
        .attributes = .{
            .role_text = ctx.bar.role.?.toString(),
            .position = ctx.bar.frame.?.origin,
            .size = ctx.bar.frame.?.size,
            .children = arena.dupe(core.AXNode.AXNode, children_array[0..1]) catch &.{},
        },
    };
}

fn scanBar(env: *TestEnv, ctx: *ScanContext) []MenuBarItem {
    var combined: core.BoundedList(MenuBarItem, constants.menu_bar_item_count_max) = .{};
    const chunk_width = bar_frame.size.width / constants.menu_bar_chunk_count;
    var chunk: u32 = 0;
    while (chunk < constants.menu_bar_chunk_count) : (chunk += 1) {
        const start_x = bar_frame.minX() + @as(f64, @floatFromInt(chunk)) * chunk_width;
        const end_x = start_x + chunk_width;
        var chunk_output: core.BoundedList(MenuBarItem, constants.menu_bar_chunk_item_count_max) = .{};
        MenuBarScanner.scanMenuBarChunk(.{
            .menu_bar_rect = bar_frame,
            .chunk_start_x = start_x,
            .chunk_end_x = end_x,
            .step_points = 10.0,
            .hit_test_context = ctx,
            .hit_test_callback = hitTestCallback,
            .arena = env.arena(),
            .output = &chunk_output,
        });
        for (chunk_output.constSlice()) |item| {
            combined.append(item) catch break;
        }
    }
    return env.arena().dupe(MenuBarItem, combined.constSlice()) catch &.{};
}

const TestEnv = struct {
    allocator: std.mem.Allocator,
    arena_buffer: [64 * 1024]u8 = undefined,
    arena_impl: std.heap.FixedBufferAllocator = undefined,

    fn init(allocator: std.mem.Allocator) TestEnv {
        var env = TestEnv{ .allocator = allocator };
        env.arena_impl = std.heap.FixedBufferAllocator.init(&env.arena_buffer);
        return env;
    }

    fn arena(self: *TestEnv) std.mem.Allocator {
        return self.arena_impl.allocator();
    }
};

fn makeBarItem(env: *TestEnv, role: AXRole, frame: geometry.AXRect) *MockAXNode {
    const node = MockAXNode.create(env.allocator);
    node.role = role;
    node.frame = frame;
    return node;
}

fn testMenuBarScanSkipsPointsInsideFoundItems() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const apple = makeBarItem(&env, .menu_bar_item, .{
        .origin = .{ .x = 10.0, .y = 0.0 },
        .size = .{ .width = 34.0, .height = 24.0 },
    });
    const file = makeBarItem(&env, .menu_bar_item, .{
        .origin = .{ .x = 43.0, .y = 0.0 },
        .size = .{ .width = 42.0, .height = 24.0 },
    });
    const status = makeBarItem(&env, .button, .{
        .origin = .{ .x = 700.0, .y = 2.0 },
        .size = .{ .width = 24.0, .height = 22.0 },
    });
    const bar = makeBarItem(&env, .menu_bar, bar_frame);

    var ctx = ScanContext{
        .allocator = env.allocator,
        .items = &.{ apple, file, status },
        .bar = bar,
    };
    const result = scanBar(&env, &ctx);

    try std.testing.expectEqual(@as(usize, 3), result.len);
    try std.testing.expect(result[0].raw_node.eql(apple.node()));
    try std.testing.expect(result[1].raw_node.eql(file.node()));
    try std.testing.expect(result[2].raw_node.eql(status.node()));
    try std.testing.expect(ctx.hits < @as(u32, @intCast(@as(usize, @intFromFloat(bar_frame.size.width / 10)))));
}

fn testMenuBarScanStopsChunkOfUnresponsiveApp() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const hung = makeBarItem(&env, .menu_bar_item, .{
        .origin = .{ .x = 20.0, .y = 0.0 },
        .size = .{ .width = 30.0, .height = 24.0 },
    });
    const after = makeBarItem(&env, .menu_bar_item, .{
        .origin = .{ .x = 60.0, .y = 0.0 },
        .size = .{ .width = 30.0, .height = 24.0 },
    });
    const other = makeBarItem(&env, .menu_bar_item, .{
        .origin = .{ .x = 700.0, .y = 0.0 },
        .size = .{ .width = 30.0, .height = 24.0 },
    });
    const bar = makeBarItem(&env, .menu_bar, bar_frame);

    var ctx = ScanContext{
        .allocator = env.allocator,
        .items = &.{ after, other },
        .bar = bar,
        .hung_rect = hung.frame,
    };
    const result = scanBar(&env, &ctx);

    // The chunk containing the hung app stops immediately; the chunk at 700
    // still finds `other`.
    try std.testing.expectEqual(@as(usize, 1), result.len);
    try std.testing.expect(result[0].raw_node.eql(other.node()));
}

fn testMenuBarHintsSkipUnhintableItems() !void {
    var env = TestEnv.init(std.heap.page_allocator);
    const visible = makeBarItem(&env, .menu_bar_item, .{
        .origin = .{ .x = 10.0, .y = 0.0 },
        .size = .{ .width = 40.0, .height = 24.0 },
    });
    const empty = makeBarItem(&env, .menu_bar_item, .{
        .origin = .{ .x = 60.0, .y = 0.0 },
        .size = .{ .width = 0.0, .height = 24.0 },
    });

    var items: [2]MenuBarItem = undefined;
    for ([_]*MockAXNode{ visible, empty }, 0..) |node, index| {
        items[index] = .{
            .raw_node = node.node(),
            .attributes = .{
                .role_text = node.role.?.toString(),
                .position = node.frame.?.origin,
                .size = node.frame.?.size,
            },
        };
    }
    var output: core.BoundedList(HintElement, constants.menu_bar_item_count_max) = .{};
    MenuBarScanner.buildMenuBarHints(&items, env.arena(), &output);

    try std.testing.expectEqual(@as(u32, 1), output.count);
    try std.testing.expect(output.items_buffer[0].raw_node.eql(visible.node()));
    try std.testing.expect(output.items_buffer[0].is_menu_bar_item);
}
