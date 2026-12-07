const std = @import("std");
const c = @import("c_imports.zig").c;
const constants = @import("constants");
const BoundedList = @import("../core/BoundedList.zig").BoundedList;

// Wraps the Carbon Text Input Source (TIS) APIs for switching to the user's
// preferred ABC layout while selecting hints and restoring afterwards.

pub const InputSourceController = struct {
    previous_layout: ?c.TISInputSourceRef = null,

    pub fn currentInputSourceId(buffer: []u8) ?[]const u8 {
        const source = c.TISCopyCurrentKeyboardInputSource();
        defer c.CFRelease(source);
        const property = c.TISGetInputSourceProperty(source, c.kTISPropertyInputSourceID);
        if (property == null) {
            return null;
        }
        return copyCfString(property, buffer) orelse null;
    }

    pub fn listAllInputSourceIds(
        output: *BoundedList([]const u8, constants.input_source_count_max),
        arena: std.mem.Allocator,
    ) void {
        const dictionary = categoryKeyboardDictionary();
        defer c.CFRelease(dictionary);
        const sources = c.TISCreateInputSourceList(dictionary, false);
        defer c.CFRelease(sources);
        const count = c.CFArrayGetCount(sources);
        var index: isize = 0;
        while (index < count) : (index += 1) {
            const raw = c.CFArrayGetValueAtIndex(sources, index) orelse continue;
            const source: c.TISInputSourceRef = @ptrCast(@constCast(raw));
            const property = c.TISGetInputSourceProperty(source, c.kTISPropertyInputSourceID);
            if (property == null) {
                continue;
            }
            const id = copyCfStringAlloc(property, arena) orelse continue;
            output.append(id) catch break;
        }
    }

    pub fn selectAbcLayout(self: *InputSourceController, preferred_id: ?[]const u8) void {
        const target_id = preferred_id orelse return;
        if (target_id.len == 0) {
            return;
        }
        const target = findInputSourceById(target_id) orelse return;
        defer c.CFRelease(target);
        const current = c.TISCopyCurrentKeyboardInputSource();
        if (current != null and c.CFEqual(current, target)) {
            c.CFRelease(current);
            return;
        }
        // previous_layout owns this +1 reference; it is released in
        // restorePreviousLayout (or when replaced below).
        if (self.previous_layout) |stale| {
            c.CFRelease(stale);
        }
        self.previous_layout = current;
        c.TISSelectInputSource(target);
    }

    pub fn restorePreviousLayout(self: *InputSourceController) void {
        const previous = self.previous_layout orelse return;
        const current = c.TISCopyCurrentKeyboardInputSource();
        defer c.CFRelease(current);
        if (current == null or !c.CFEqual(current, previous)) {
            c.TISSelectInputSource(previous);
        }
        c.CFRelease(previous);
        self.previous_layout = null;
    }

    fn findInputSourceById(target_id: []const u8) ?c.TISInputSourceRef {
        const dictionary = categoryKeyboardDictionary();
        defer c.CFRelease(dictionary);
        const sources = c.TISCreateInputSourceList(dictionary, false);
        defer c.CFRelease(sources);
        const count = c.CFArrayGetCount(sources);
        var index: isize = 0;
        while (index < count) : (index += 1) {
            const raw = c.CFArrayGetValueAtIndex(sources, index) orelse continue;
            const source: c.TISInputSourceRef = @ptrCast(@constCast(raw));
            const property = c.TISGetInputSourceProperty(source, c.kTISPropertyInputSourceID);
            if (property == null) {
                continue;
            }
            var buffer: [constants.input_source_id_bytes_max]u8 = undefined;
            if (copyCfString(property, &buffer)) |id| {
                if (std.mem.eql(u8, id, target_id)) {
                    // The array owns its values; retain so the caller can use
                    // the source after this function releases the array.
                    return c.CFRetain(source);
                }
            }
        }
        return null;
    }

    fn categoryKeyboardDictionary() c.CFDictionaryRef {
        const dict = c.CFDictionaryCreateMutable(
            null,
            1,
            &c.kCFTypeDictionaryKeyCallBacks,
            &c.kCFTypeDictionaryValueCallBacks,
        );
        c.CFDictionarySetValue(dict, c.kTISPropertyInputSourceCategory, c.kTISCategoryKeyboardInputSource);
        return dict;
    }

    fn copyCfString(text: c.CFStringRef, buffer: []u8) ?[]const u8 {
        if (text == null) {
            return null;
        }
        const wrote = c.CFStringGetCString(text, buffer.ptr, @intCast(buffer.len), c.kCFStringEncodingUTF8);
        if (!wrote) {
            return null;
        }
        return std.mem.sliceTo(buffer, 0);
    }

    fn copyCfStringAlloc(text: c.CFStringRef, arena: std.mem.Allocator) ?[]const u8 {
        if (text == null) {
            return null;
        }
        const length = c.CFStringGetLength(text);
        if (length < 0) {
            return null;
        }
        const capacity: usize = @intCast(length * 4 + 8);
        const buffer = arena.alloc(u8, capacity) catch return null;
        const wrote = c.CFStringGetCString(text, buffer.ptr, @intCast(capacity), c.kCFStringEncodingUTF8);
        if (!wrote) {
            return null;
        }
        return std.mem.sliceTo(buffer, 0);
    }
};
