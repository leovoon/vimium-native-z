const std = @import("std");
const c = @import("c_imports.zig").c;
const constants = @import("constants");
const AXNode = @import("../core/AXNode.zig").AXNode;
const AXTraversalAttributes = @import("../core/AXNode.zig").AXTraversalAttributes;
const geometry = @import("../core/geometry.zig");
const objc = @import("objc.zig");

// Real `AXUIElementRef` implementation of the core `AXNode` vtable. Uses
// batched `AXUIElementCopyMultipleAttributeValues` (one IPC round trip per
// node). Every AXNode handed out owns exactly one CF reference and is freed
// through the vtable's `release`, so ownership is scoped to the traversal that
// created it instead of being retained in a process-wide list.

var attribute_mutex: std.atomic.Mutex = .unlocked;

const AttributeCache = struct {
    role: c.CFStringRef,
    position: c.CFStringRef,
    size: c.CFStringRef,
    children: c.CFStringRef,
    array: c.CFArrayRef,
};

var cached_attributes: ?AttributeCache = null;

// Built once under the mutex so traversal allocates zero CFStrings per node.
fn attributeCache() *AttributeCache {
    lockAttributeCache();
    defer unlockAttributeCache();
    if (cached_attributes == null) {
        const role = cfString("AXRole");
        const position = cfString("AXPosition");
        const size = cfString("AXSize");
        const children = cfString("AXChildren");
        const values = [_]?*const anyopaque{ role, position, size, children };
        const array = c.CFArrayCreate(null, &values, 4, &c.kCFTypeArrayCallBacks);
        cached_attributes = .{
            .role = role,
            .position = position,
            .size = size,
            .children = children,
            .array = array,
        };
    }
    return &cached_attributes.?;
}

fn lockAttributeCache() void {
    while (!attribute_mutex.tryLock()) {
        std.atomic.spinLoopHint();
    }
}

fn unlockAttributeCache() void {
    attribute_mutex.unlock();
}

// Compatibility shim: AX references are now owned and released per AXNode, so
// there is nothing left to drain. `HintMode.zig` still calls this symbol.
pub fn drainPendingReleases() void {}

pub const AxBridgeNode = struct {
    pub const Self = @This();

    pub fn wrap(element: ?*anyopaque) AXNode {
        return .{ .ptr = element.?, .vtable = &vtable };
    }

    fn cast(ptr: *anyopaque) c.AXUIElementRef {
        return @ptrCast(ptr);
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

    fn identityImpl(ptr: *anyopaque) u64 {
        // CFHash groups equal AX elements even when they arrive as distinct
        // IPC handles.
        return @intCast(c.CFHash(@ptrCast(ptr)));
    }

    fn equalsImpl(ptr: *anyopaque, other_ptr: *anyopaque) bool {
        return c.CFEqual(@ptrCast(ptr), @ptrCast(other_ptr));
    }

    fn releaseImpl(ptr: *anyopaque) void {
        c.CFRelease(@ptrCast(ptr));
    }

    fn traversalAttributesImpl(ptr: *anyopaque, arena: std.mem.Allocator) AXTraversalAttributes {
        const element = cast(ptr);
        var result = AXTraversalAttributes{};

        const attributes = attributeCache();
        var values: c.CFArrayRef = null;
        const ax_error = c.AXUIElementCopyMultipleAttributeValues(
            element,
            attributes.array,
            0,
            &values,
        );
        if (ax_error == c.kAXErrorSuccess and values != null) {
            defer c.CFRelease(values.?);
            const count = c.CFArrayGetCount(values.?);
            if (count >= 4) {
                const role_value = c.CFArrayGetValueAtIndex(values.?, 0);
                const position_value = c.CFArrayGetValueAtIndex(values.?, 1);
                const size_value = c.CFArrayGetValueAtIndex(values.?, 2);
                const children_value = c.CFArrayGetValueAtIndex(values.?, 3);

                if (role_value) |role| {
                    // The batch call can return an AXValue error sentinel in
                    // place of the role; only a real CFString is readable.
                    const role_ref: c.CFTypeRef = @ptrCast(@constCast(role));
                    if (c.CFGetTypeID(role_ref) == c.CFStringGetTypeID()) {
                        result.role_text = roleTextFromCF(role_ref, arena);
                    }
                }
                if (position_value != null and c.CFGetTypeID(@ptrCast(@constCast(position_value.?))) == c.AXValueGetTypeID()) {
                    var point: c.CGPoint = undefined;
                    if (c.AXValueGetValue(@ptrCast(@constCast(position_value.?)), 1, &point)) {
                        result.position = .{ .x = point.x, .y = point.y };
                    }
                }
                if (size_value != null and c.CFGetTypeID(@ptrCast(@constCast(size_value.?))) == c.AXValueGetTypeID()) {
                    var size: c.CGSize = undefined;
                    if (c.AXValueGetValue(@ptrCast(@constCast(size_value.?)), 2, &size)) {
                        result.size = .{ .width = size.width, .height = size.height };
                    }
                }
                if (children_value != null and c.CFGetTypeID(@ptrCast(@constCast(children_value.?))) == c.CFArrayGetTypeID()) {
                    result.children = wrapChildren(@ptrCast(@constCast(children_value.?)), arena);
                }
                return result;
            }
        }

        // Fallback to individual fetches (mirrors Swift).
        result.role_text = attributeRoleText(element, arena);
        if (attributeValuePoint(element, "AXPosition")) |point| {
            result.position = point;
        }
        if (attributeValueSize(element, "AXSize")) |size| {
            result.size = size;
        }
        result.children = childrenImpl(ptr, arena);
        return result;
    }

    fn attributeStringImpl(ptr: *anyopaque, attribute_name: []const u8, arena: std.mem.Allocator) ?[]const u8 {
        const element = cast(ptr);
        var value: c.CFTypeRef = null;
        const attribute_cf = cfString(attribute_name);
        defer c.CFRelease(attribute_cf);
        const ax_error = c.AXUIElementCopyAttributeValue(element, attribute_cf, &value);
        if (ax_error != c.kAXErrorSuccess or value == null) {
            return null;
        }
        defer c.CFRelease(value.?);
        if (c.CFGetTypeID(@ptrCast(@constCast(value.?))) != c.CFStringGetTypeID()) {
            return null;
        }
        return cfStringSliceAlloc(@ptrCast(@alignCast(value.?)), arena);
    }

    fn childrenImpl(ptr: *anyopaque, arena: std.mem.Allocator) []const AXNode {
        const element = cast(ptr);
        var value: c.CFTypeRef = null;
        const attribute_cf = cfString("AXChildren");
        defer c.CFRelease(attribute_cf);
        const ax_error = c.AXUIElementCopyAttributeValue(element, attribute_cf, &value);
        if (ax_error != c.kAXErrorSuccess or value == null) {
            return &.{};
        }
        defer c.CFRelease(value.?);
        if (c.CFGetTypeID(value.?) != c.CFArrayGetTypeID()) {
            return &.{};
        }
        return wrapChildren(@ptrCast(@alignCast(value.?)), arena);
    }

    fn actionNamesImpl(ptr: *anyopaque, arena: std.mem.Allocator) []const []const u8 {
        const element = cast(ptr);
        var names: c.CFArrayRef = null;
        const ax_error = c.AXUIElementCopyActionNames(element, &names);
        if (ax_error != c.kAXErrorSuccess or names == null) {
            return &.{};
        }
        defer c.CFRelease(names.?);
        const count = c.CFArrayGetCount(names.?);
        var result: [64][]const u8 = undefined;
        var result_count: usize = 0;
        var index: isize = 0;
        while (index < count) : (index += 1) {
            if (result_count >= result.len) {
                break;
            }
            const value = c.CFArrayGetValueAtIndex(names.?, index) orelse continue;
            if (c.CFGetTypeID(@ptrCast(@constCast(value))) != c.CFStringGetTypeID()) {
                continue;
            }
            const text = cfStringSliceAlloc(value, arena) orelse continue;
            result[result_count] = text;
            result_count += 1;
        }
        return arena.dupe([]const u8, result[0..result_count]) catch &.{};
    }

    fn performActionImpl(ptr: *anyopaque, action_name: []const u8) bool {
        const element = cast(ptr);
        const action_cf = cfString(action_name);
        defer c.CFRelease(action_cf);
        return c.AXUIElementPerformAction(element, action_cf) == c.kAXErrorSuccess;
    }

    fn debugAttributesImpl(
        ptr: *anyopaque,
        attribute_names: []const []const u8,
        arena: std.mem.Allocator,
    ) []const ?[]const u8 {
        const element = cast(ptr);
        var result: [32]?[]const u8 = undefined;
        var result_count: usize = 0;
        for (attribute_names) |name| {
            if (result_count >= result.len) {
                break;
            }
            result[result_count] = attributeStringImpl(ptr, name, arena);
            result_count += 1;
        }
        _ = element;
        return arena.dupe(?[]const u8, result[0..result_count]) catch &.{};
    }

    fn wrapChildren(array: ?*const anyopaque, arena: std.mem.Allocator) []const AXNode {
        const count = c.CFArrayGetCount(@ptrCast(@constCast(array)));
        var children: [constants.ax_children_count_max]AXNode = undefined;
        var child_count: usize = 0;
        var index: isize = 0;
        while (index < count) : (index += 1) {
            if (child_count >= children.len) {
                break;
            }
            const value = c.CFArrayGetValueAtIndex(@ptrCast(@constCast(array)), index) orelse continue;
            if (c.CFGetTypeID(@ptrCast(@constCast(value))) != c.AXUIElementGetTypeID()) {
                continue;
            }
            const element: c.AXUIElementRef = @ptrCast(@constCast(value));
            // The array only lends its elements; the returned AXNode owns +1.
            _ = c.CFRetain(element);
            children[child_count] = wrap(element);
            child_count += 1;
        }
        return arena.dupe(AXNode, children[0..child_count]) catch {
            for (children[0..child_count]) |child| {
                child.release();
            }
            return &.{};
        };
    }

    fn attributeValuePoint(element: c.AXUIElementRef, attribute: []const u8) ?geometry.AXPoint {
        var value: c.CFTypeRef = null;
        const attribute_cf = cfString(attribute);
        defer c.CFRelease(attribute_cf);
        if (c.AXUIElementCopyAttributeValue(element, attribute_cf, &value) != c.kAXErrorSuccess or value == null) {
            return null;
        }
        defer c.CFRelease(value.?);
        if (c.CFGetTypeID(@ptrCast(@constCast(value.?))) != c.AXValueGetTypeID()) {
            return null;
        }
        var point: c.CGPoint = undefined;
        if (!c.AXValueGetValue(@ptrCast(@constCast(value.?)), 1, &point)) {
            return null;
        }
        return .{ .x = point.x, .y = point.y };
    }

    fn attributeValueSize(element: c.AXUIElementRef, attribute: []const u8) ?geometry.AXSize {
        var value: c.CFTypeRef = null;
        const attribute_cf = cfString(attribute);
        defer c.CFRelease(attribute_cf);
        if (c.AXUIElementCopyAttributeValue(element, attribute_cf, &value) != c.kAXErrorSuccess or value == null) {
            return null;
        }
        defer c.CFRelease(value.?);
        if (c.CFGetTypeID(@ptrCast(@constCast(value.?))) != c.AXValueGetTypeID()) {
            return null;
        }
        var size: c.CGSize = undefined;
        if (!c.AXValueGetValue(@ptrCast(@constCast(value.?)), 2, &size)) {
            return null;
        }
        return .{ .width = size.width, .height = size.height };
    }

    fn roleTextFromCF(role_ref: c.CFTypeRef, arena: std.mem.Allocator) ?[]const u8 {
        var buffer: [64]u8 = undefined;
        const slice = objc.cfStringToSlice(role_ref, &buffer) orelse return null;
        return AXNode.parseRoleText(slice, arena);
    }

    fn attributeRoleText(element: c.AXUIElementRef, arena: std.mem.Allocator) ?[]const u8 {
        var value: c.CFTypeRef = null;
        const attribute_cf = cfString("AXRole");
        defer c.CFRelease(attribute_cf);
        if (c.AXUIElementCopyAttributeValue(element, attribute_cf, &value) != c.kAXErrorSuccess or value == null) {
            return null;
        }
        defer c.CFRelease(value.?);
        if (c.CFGetTypeID(value.?) != c.CFStringGetTypeID()) {
            return null;
        }
        return roleTextFromCF(value.?, arena);
    }

    fn cfStringSliceAlloc(text: ?*const anyopaque, arena: std.mem.Allocator) ?[]const u8 {
        if (text == null) {
            return null;
        }
        const cf_string: c.CFStringRef = @ptrCast(@constCast(text));
        const length = c.CFStringGetLength(cf_string);
        if (length < 0) {
            return null;
        }
        const capacity: usize = @intCast(length * 4 + 8);
        const buffer = arena.alloc(u8, capacity) catch return null;
        const wrote = c.CFStringGetCString(cf_string, buffer.ptr, @intCast(capacity), c.kCFStringEncodingUTF8);
        if (!wrote) {
            return null;
        }
        return std.mem.sliceTo(buffer, 0);
    }
};

fn cfString(text: []const u8) c.CFStringRef {
    return c.CFStringCreateWithBytes(null, text.ptr, @intCast(text.len), c.kCFStringEncodingUTF8, false);
}

pub fn frontmostFocusedWindow(pid: c.pid_t) ?AXNode {
    const app_element = c.AXUIElementCreateApplication(pid);
    if (app_element == null) {
        return null;
    }
    defer c.CFRelease(app_element);

    var window: c.CFTypeRef = null;
    const main_attribute = cfString("AXMainWindow");
    defer c.CFRelease(main_attribute);
    const main_error = c.AXUIElementCopyAttributeValue(app_element, main_attribute, &window);
    if (main_error == c.kAXErrorSuccess and window != null and
        c.CFGetTypeID(window.?) == c.AXUIElementGetTypeID())
    {
        const element: c.AXUIElementRef = @ptrCast(@alignCast(window.?));
        return AxBridgeNode.wrap(element);
    }
    if (window != null) {
        c.CFRelease(window.?);
        window = null;
    }

    const focused_attribute = cfString("AXFocusedWindow");
    defer c.CFRelease(focused_attribute);
    const focused_error = c.AXUIElementCopyAttributeValue(app_element, focused_attribute, &window);
    if (focused_error == c.kAXErrorSuccess and window != null and
        c.CFGetTypeID(window.?) == c.AXUIElementGetTypeID())
    {
        const element: c.AXUIElementRef = @ptrCast(@alignCast(window.?));
        return AxBridgeNode.wrap(element);
    }
    if (window != null) {
        c.CFRelease(window.?);
    }
    return null;
}

pub fn frontmostAppPid() ?c.pid_t {
    const workspace_class = objc.getClass("NSWorkspace");
    const workspace = objc.sendId0(workspace_class, objc.sel("sharedWorkspace"));
    const app = objc.sendId0(workspace, objc.sel("frontmostApplication"));
    if (app == null) {
        return null;
    }
    const pid = objc.sendLong0(app, objc.sel("processIdentifier"));
    return @intCast(pid);
}

pub fn frontmostAppName(buffer: []u8) ?[]const u8 {
    const workspace_class = objc.getClass("NSWorkspace");
    const workspace = objc.sendId0(workspace_class, objc.sel("sharedWorkspace"));
    const app = objc.sendId0(workspace, objc.sel("frontmostApplication"));
    if (app == null) {
        return null;
    }
    const name = objc.sendId0(app, objc.sel("localizedName"));
    return objc.cfStringToSlice(name, buffer);
}

pub const HitTestError = error{Unresponsive};

pub fn menuBarHitTest(point: geometry.AXPoint, timeout_seconds: f32) HitTestError!?AXNode {
    const system_wide = c.AXUIElementCreateSystemWide();
    defer c.CFRelease(system_wide);
    var element: c.AXUIElementRef = null;
    const hit_error = c.AXUIElementCopyElementAtPosition(
        system_wide,
        @floatCast(point.x),
        @floatCast(point.y),
        &element,
    );
    if (hit_error == c.kAXErrorCannotComplete) {
        // Messaging timeout: surface it so the scanner can stop cleanly.
        return error.Unresponsive;
    }
    if (hit_error != c.kAXErrorSuccess or element == null) {
        return null;
    }
    // A per-app messaging timeout prevents a hung app from stalling the scan.
    _ = c.AXUIElementSetMessagingTimeout(element.?, timeout_seconds);
    // CopyElementAtPosition follows the Create rule: the caller owns +1.
    return AxBridgeNode.wrap(element.?);
}

/// Menu-bar-specific fetch: only the attributes needed to place a hint, and
/// never AXChildren (which would retain the whole subtree of every item).
pub fn menuBarItemAttributes(node: AXNode, arena: std.mem.Allocator) AXTraversalAttributes {
    const element = AxBridgeNode.cast(node.ptr);
    var result = AXTraversalAttributes{};
    result.role_text = AxBridgeNode.attributeRoleText(element, arena);
    if (AxBridgeNode.attributeValuePoint(element, "AXPosition")) |point| {
        result.position = point;
    }
    if (AxBridgeNode.attributeValueSize(element, "AXSize")) |size| {
        result.size = size;
    }
    return result;
}
