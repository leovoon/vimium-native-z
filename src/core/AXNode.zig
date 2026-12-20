const std = @import("std");
const geometry = @import("geometry.zig");
const AXRole = @import("AXRole.zig").AXRole;

// Zero-allocation fat-pointer vtable seam. `AXElement` traversal and
// `MenuBarScanner` run identically against the real macOS `AXUIElement` nodes
// (via `src/platform/ax_bridge.zig`) and against `MockAXNode` in unit tests.

pub const AXTraversalAttributes = struct {
    role_text: ?[]const u8 = null,
    position: ?geometry.AXPoint = null,
    size: ?geometry.AXSize = null,
    children: []const AXNode = &.{},
};

pub const AXNode = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        identity: *const fn (ptr: *anyopaque) u64,
        equals: *const fn (ptr: *anyopaque, other_ptr: *anyopaque) bool,
        release: *const fn (ptr: *anyopaque) void,
        traversalAttributes: *const fn (
            ptr: *anyopaque,
            arena: std.mem.Allocator,
        ) AXTraversalAttributes,
        attributeString: *const fn (
            ptr: *anyopaque,
            attribute_name: []const u8,
            arena: std.mem.Allocator,
        ) ?[]const u8,
        children: *const fn (
            ptr: *anyopaque,
            arena: std.mem.Allocator,
        ) []const AXNode,
        actionNames: *const fn (
            ptr: *anyopaque,
            arena: std.mem.Allocator,
        ) []const []const u8,
        performAction: *const fn (
            ptr: *anyopaque,
            action_name: []const u8,
        ) bool,
        debugAttributes: *const fn (
            ptr: *anyopaque,
            attribute_names: []const []const u8,
            arena: std.mem.Allocator,
        ) []const ?[]const u8,
    };

    pub fn identity(self: AXNode) u64 {
        return self.vtable.identity(self.ptr);
    }

    pub fn eql(self: AXNode, other: AXNode) bool {
        return self.vtable.equals(self.ptr, other.ptr);
    }

    /// Releases this owned node handle. Every AXNode handed out by the
    /// traversal layer owns exactly one reference; callers must release it
    /// unless ownership was transferred elsewhere.
    pub fn release(self: AXNode) void {
        self.vtable.release(self.ptr);
    }

    pub fn traversalAttributes(self: AXNode, arena: std.mem.Allocator) AXTraversalAttributes {
        return self.vtable.traversalAttributes(self.ptr, arena);
    }

    pub fn attributeString(
        self: AXNode,
        attribute_name: []const u8,
        arena: std.mem.Allocator,
    ) ?[]const u8 {
        return self.vtable.attributeString(self.ptr, attribute_name, arena);
    }

    pub fn children(self: AXNode, arena: std.mem.Allocator) []const AXNode {
        return self.vtable.children(self.ptr, arena);
    }

    pub fn actionNames(self: AXNode, arena: std.mem.Allocator) []const []const u8 {
        return self.vtable.actionNames(self.ptr, arena);
    }

    pub fn performAction(self: AXNode, action_name: []const u8) bool {
        return self.vtable.performAction(self.ptr, action_name);
    }

    /// Converts a raw role string into an arena-friendly slice. Known roles
    /// return their static enum literal (zero allocation); unknown roles are
    /// copied into `arena`, or null when that allocation fails.
    pub fn parseRoleText(text: []const u8, arena: std.mem.Allocator) ?[]const u8 {
        if (AXRole.fromString(text)) |known_role| {
            return known_role.toString();
        }
        return arena.dupe(u8, text) catch null;
    }
};
