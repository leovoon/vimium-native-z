const std = @import("std");
const c = @import("c_imports.zig").c;
const KeyMapping = @import("../core/KeyMapping.zig");
const geometry = @import("../core/geometry.zig");

// Posts synthetic input events via CoreGraphics. `postScroll` optionally
// marks events as continuous (trackpad-like) so apps apply them as-is
// instead of animating each event themselves.

pub fn moveMouse(point: geometry.AXPoint, event_type: c.CGEventType) void {
    const event = c.CGEventCreateMouseEvent(null, event_type, .{ .x = point.x, .y = point.y }, c.kCGMouseButtonLeft);
    defer c.CFRelease(event);
    c.CGEventPost(c.kCGHIDEventTap, event);
}

pub fn leftMouseDown(point: geometry.AXPoint, flags: c.CGEventFlags, count: i64) void {
    postMouse(c.kCGEventLeftMouseDown, c.kCGMouseButtonLeft, point, flags, count);
}

pub fn leftMouseUp(point: geometry.AXPoint, flags: c.CGEventFlags, count: i64) void {
    postMouse(c.kCGEventLeftMouseUp, c.kCGMouseButtonLeft, point, flags, count);
}

pub fn leftClick(point: geometry.AXPoint, flags: c.CGEventFlags, count: i64) void {
    leftMouseDown(point, flags, count);
    leftMouseUp(point, flags, count);
}

pub fn rightClick(point: geometry.AXPoint, flags: c.CGEventFlags) void {
    postMouse(c.kCGEventRightMouseDown, c.kCGMouseButtonRight, point, flags, 1);
    postMouse(c.kCGEventRightMouseUp, c.kCGMouseButtonRight, point, flags, 1);
}

pub fn postScroll(options: struct { delta_x: i32, delta_y: i32, continuous: bool }) void {
    const event = c.CGEventCreateScrollWheelEvent2(
        null,
        c.kCGScrollEventUnitPixel,
        2,
        options.delta_y,
        options.delta_x,
        0,
    );
    if (options.continuous) {
        c.CGEventSetIntegerValueField(event, c.kCGScrollWheelEventIsContinuous, 1);
    }
    c.CGEventPost(c.kCGHIDEventTap, event);
    c.CFRelease(event);
}

fn postMouse(
    event_type: c.CGEventType,
    button: c.CGMouseButton,
    point: geometry.AXPoint,
    flags: c.CGEventFlags,
    click_count: i64,
) void {
    const event = c.CGEventCreateMouseEvent(null, event_type, .{ .x = point.x, .y = point.y }, button);
    c.CGEventSetFlags(event, flags);
    c.CGEventSetIntegerValueField(event, c.kCGMouseEventClickState, click_count);
    c.CGEventPost(c.kCGHIDEventTap, event);
    c.CFRelease(event);
}

pub fn extractKeyEvent(cg_event: c.CGEventRef) KeyMapping.KeyEvent {
    var event = KeyMapping.KeyEvent{
        .keycode = c.CGEventGetIntegerValueField(cg_event, c.kCGKeyboardEventKeycode),
        .modifiers = KeyMapping.ModifierMask.fromCGEventFlags(c.CGEventGetFlags(cg_event)),
        .is_key_down = c.CGEventGetType(cg_event) == c.kCGEventKeyDown,
    };
    // UniCharCount is `unsigned long` (usize on arm64); a narrower integer
    // here lets the callee write eight bytes into a four-byte stack slot.
    var unicode: [8]u16 = undefined;
    var length: usize = 0;
    c.CGEventKeyboardGetUnicodeString(cg_event, unicode.len, &length, &unicode);
    const bounded_length = @min(length, unicode.len);
    if (bounded_length > 0) {
        // Stack-only conversion: character_utf8 is eight bytes, the largest
        // UTF-8 encoding of eight UTF-16 code units that can fit; longer input
        // leaves the character empty instead of truncating mid-sequence.
        const byte_count = std.unicode.utf16LeToUtf8(
            event.character_utf8[0..],
            unicode[0..bounded_length],
        ) catch 0;
        event.character_bytes_count = @intCast(byte_count);
    }
    return event;
}
