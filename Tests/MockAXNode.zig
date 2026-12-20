const std = @import("std");
const core = @import("core");
const constants = @import("constants");
const AXRole = core.AXRole.AXRole;
const AXNode = core.AXNode.AXNode;
const AXTraversalAttributes = core.AXNode.AXTraversalAttributes;
const geometry = core.geometry;

// Mock AX node implementing the AXNode vtable, ported from
// `Tests/VimiumNativeTests/MockAxNode.swift`. It is heap-allocated so nodes
// can reference each other freely (including cycles).

pub const MockAXNode = struct {
    role: ?AXRole = null,
    frame: ?geometry.AXRect = null,
    children: []const *MockAXNode = &.{},
    actions: []const []const u8 = &.{},
    attributes: []const AttributePair = &.{},
    allocated: bool = false,
    // Lets a test simulate two distinct IPC handles to one AX element:
    // identity and equality are then derived from this shared value.
    logical_identity: ?u64 = null,
    // Number of times this node's handle was released. The mock release is a
    // no-op except for counting, so tests can assert exact ownership.
    releases: u32 = 0,
    // Test hook fired when traversal attributes are fetched, used to trigger
    // cancellation deterministically in the middle of a traversal.
    traversal_hook: ?*const fn (node: *MockAXNode, context: ?*anyopaque) void = null,
    hook_context: ?*anyopaque = null,

    pub const AttributePair = struct {
        name: []const u8,
        value: []const u8,
    };

    // Shared counter across every mock node, so a test can assert that a whole
    // traversal released exactly as many handles as it created.
    pub var release_count: std.atomic.Value(usize) = std.atomic.Value(usize).init(0);

    pub fn resetReleaseCount() void {
        release_count.store(0, .monotonic);
    }

    pub fn totalReleaseCount() usize {
        return release_count.load(.monotonic);
    }

    pub fn create(allocator: std.mem.Allocator) *MockAXNode {
        const new_node = allocator.create(MockAXNode) catch unreachable;
        new_node.* = .{ .allocated = true };
        return new_node;
    }

    pub fn destroy(self: *MockAXNode, allocator: std.mem.Allocator) void {
        if (self.allocated) {
            allocator.destroy(self);
        }
    }

    pub fn node(self: *MockAXNode) AXNode {
        return .{ .ptr = self, .vtable = &vtable };
    }

    pub const vtable: AXNode.VTable = .{
        .identity = identityImpl,
        .equals = equalsImpl,
        .release = releaseImpl,
        .traversalAttributes = traversalAttributesImpl,
        .attributeString = attributeStringImpl,
        .children = childrenImpl,
        .actionNames = actionNamesImpl,
        .performAction = performActionImpl,
        .debugAttributes = debugAttributesImpl,
    };

    fn cast(ptr: *anyopaque) *MockAXNode {
        return @ptrCast(@alignCast(ptr));
    }

    fn identityImpl(ptr: *anyopaque) u64 {
        const self = cast(ptr);
        return self.logical_identity orelse @intFromPtr(ptr);
    }

    fn releaseImpl(ptr: *anyopaque) void {
        const self = cast(ptr);
        self.releases += 1;
        _ = release_count.fetchAdd(1, .monotonic);
    }

    fn equalsImpl(ptr: *anyopaque, other_ptr: *anyopaque) bool {
        const self = cast(ptr);
        const other = cast(other_ptr);
        if (self.logical_identity) |identity| {
            if (other.logical_identity) |other_identity| {
                return identity == other_identity;
            }
        }
        return ptr == other_ptr;
    }

    fn traversalAttributesImpl(ptr: *anyopaque, arena: std.mem.Allocator) AXTraversalAttributes {
        const self = cast(ptr);
        if (self.traversal_hook) |hook| {
            hook(self, self.hook_context);
        }
        var children_array: [constants.ax_children_count_max]AXNode = undefined;
        var child_count: usize = 0;
        for (self.children) |child| {
            if (child_count >= children_array.len) {
                break;
            }
            children_array[child_count] = child.node();
            child_count += 1;
        }
        const children_slice = arena.dupe(AXNode, children_array[0..child_count]) catch &.{};
        return .{
            .role_text = if (self.role) |role| role.toString() else null,
            .position = if (self.frame) |frame| frame.origin else null,
            .size = if (self.frame) |frame| frame.size else null,
            .children = children_slice,
        };
    }

    fn attributeStringImpl(ptr: *anyopaque, attribute_name: []const u8, arena: std.mem.Allocator) ?[]const u8 {
        const self = cast(ptr);
        for (self.attributes) |pair| {
            if (std.mem.eql(u8, pair.name, attribute_name)) {
                return arena.dupe(u8, pair.value) catch null;
            }
        }
        return null;
    }

    fn childrenImpl(ptr: *anyopaque, arena: std.mem.Allocator) []const AXNode {
        const self = cast(ptr);
        var children_array: [constants.ax_children_count_max]AXNode = undefined;
        var child_count: usize = 0;
        for (self.children) |child| {
            if (child_count >= children_array.len) {
                break;
            }
            children_array[child_count] = child.node();
            child_count += 1;
        }
        return arena.dupe(AXNode, children_array[0..child_count]) catch &.{};
    }

    fn actionNamesImpl(ptr: *anyopaque, arena: std.mem.Allocator) []const []const u8 {
        const self = cast(ptr);
        return arena.dupe([]const u8, self.actions) catch &.{};
    }

    fn performActionImpl(ptr: *anyopaque, action_name: []const u8) bool {
        const self = cast(ptr);
        for (self.actions) |action| {
            if (std.mem.eql(u8, action, action_name)) {
                return true;
            }
        }
        return false;
    }

    fn debugAttributesImpl(
        ptr: *anyopaque,
        attribute_names: []const []const u8,
        arena: std.mem.Allocator,
    ) []const ?[]const u8 {
        var result: [16]?[]const u8 = undefined;
        var count: usize = 0;
        for (attribute_names) |name| {
            if (count >= result.len) {
                break;
            }
            result[count] = attributeStringImpl(ptr, name, arena);
            count += 1;
        }
        return arena.dupe(?[]const u8, result[0..count]) catch &.{};
    }
};
