const std = @import("std");
const c = @import("c_imports.zig").c;

// Typed arm64 Objective-C messaging wrappers. `objc_msgSend` is variadic in
// C, but Zig's variadic argument lowering does not match libobjc's ABI
// expectations on arm64, so every call shape used by this app is declared as
// its own fixed-signature extern against the single `objc_msgSend` symbol.

pub const Id = c.ObjCId;
pub const Class = c.ObjCClass;
pub const Sel = c.ObjCSel;
pub const Rect = c.CGRect;
pub const Point = c.CGPoint;

// Typed wrappers implemented by `objc_shim.c`, where the C compiler emits
// correct arm64 `objc_msgSend` calls for each exact prototype.
extern "c" fn msg0(self: Id, selector: Sel) Id;
extern "c" fn msg1_id(self: Id, selector: Sel, a: Id) Id;
extern "c" fn msg1_i64(self: Id, selector: Sel, a: i64) Id;
extern "c" fn msg1_usize(self: Id, selector: Sel, a: usize) Id;
extern "c" fn msg1_u32(self: Id, selector: Sel, a: u32) Id;
extern "c" fn msg1_f64(self: Id, selector: Sel, a: f64) Id;
extern "c" fn msg1_bool(self: Id, selector: Sel, a: bool) Id;
extern "c" fn msg1_zstr(self: Id, selector: Sel, a: [*:0]const u8) Id;
extern "c" fn msg2_id_id(self: Id, selector: Sel, a: Id, b: Id) Id;
extern "c" fn msg2_sel_id(self: Id, selector: Sel, a: Sel, b: Id) Id;
extern "c" fn msg3_rect_u32_u32_bool(
    self: Id,
    selector: Sel,
    r: Rect,
    a: usize,
    b: usize,
    d: bool,
) Id;
extern "c" fn msg3_id_sel_id(self: Id, selector: Sel, a: Id, b: Sel, d: Id) Id;
extern "c" fn msg3_ptr_usize_u64(self: Id, selector: Sel, a: ?*const anyopaque, b: usize, d: u64) Id;

extern "c" fn vmsg0(self: Id, selector: Sel) void;
extern "c" fn vmsg1_id(self: Id, selector: Sel, a: Id) void;
extern "c" fn vmsg1_bool(self: Id, selector: Sel, a: bool) void;
extern "c" fn vmsg1_i64(self: Id, selector: Sel, a: i64) void;
extern "c" fn vmsg1_usize(self: Id, selector: Sel, a: usize) void;
extern "c" fn vmsg1_f64(self: Id, selector: Sel, a: f64) void;
extern "c" fn vmsg1_f32(self: Id, selector: Sel, a: f32) void;
extern "c" fn vmsg1_rect(self: Id, selector: Sel, r: Rect) void;
extern "c" fn vmsg1_point(self: Id, selector: Sel, p: Point) void;
extern "c" fn vmsg2_rect_bool(self: Id, selector: Sel, r: Rect, a: bool) void;
extern "c" fn vmsg2_id_id(self: Id, selector: Sel, a: Id, b: Id) void;

extern "c" fn bmsg0(self: Id, selector: Sel) bool;
extern "c" fn bmsg1_id(self: Id, selector: Sel, a: Id) bool;
extern "c" fn fmsg0(self: Id, selector: Sel) f64;
extern "c" fn rmsg0(self: Id, selector: Sel) Rect;
extern "c" fn lmsg0(self: Id, selector: Sel) i64;
extern "c" fn lmsg1_i64(self: Id, selector: Sel, a: i64) i64;
extern "c" fn umsg0(self: Id, selector: Sel) u64;

pub fn getClass(name: [*:0]const u8) Class {
    return c.objc_getClass(name);
}

pub fn sel(name: [*:0]const u8) Sel {
    return c.sel_registerName(name);
}

pub fn allocClassPair(superclass: Class, name: [*:0]const u8) Class {
    return c.objc_allocateClassPair(superclass, name, 0);
}

pub fn registerClassPair(class: Class) void {
    c.objc_registerClassPair(class);
}

pub fn disposeClassPair(class: Class) void {
    c.objc_disposeClassPair(class);
}

pub fn addMethod(class: Class, selector: Sel, implementation: c.ObjCImp, types: [*:0]const u8) bool {
    return c.class_addMethod(class, selector, implementation, types);
}

pub fn autoreleasePoolPush() ?*anyopaque {
    return c.objc_autoreleasePoolPush();
}

pub fn autoreleasePoolPop(pool: ?*anyopaque) void {
    c.objc_autoreleasePoolPop(pool);
}

// Layer updates applied outside an explicit transaction would animate; these
// helpers disable implicit animations and flush before the next display pass.
pub fn beginTransactionDisableActions() void {
    const transaction_class = getClass("CATransaction");
    sendVoid0(transaction_class, sel("begin"));
    sendVoid1Bool(transaction_class, sel("setDisableActions:"), true);
}

pub fn commitAndFlushTransaction() void {
    const transaction_class = getClass("CATransaction");
    sendVoid0(transaction_class, sel("commit"));
    sendVoid0(transaction_class, sel("flush"));
}

// --- sendId family ---
pub fn sendId0(self: Id, selector: Sel) Id {
    return msg0(self, selector);
}
pub fn sendId1Id(self: Id, selector: Sel, a: Id) Id {
    return msg1_id(self, selector, a);
}
pub fn sendId1I64(self: Id, selector: Sel, a: i64) Id {
    return msg1_i64(self, selector, a);
}
pub fn sendId1Usize(self: Id, selector: Sel, a: usize) Id {
    return msg1_usize(self, selector, a);
}
pub fn sendId1U32(self: Id, selector: Sel, a: u32) Id {
    return msg1_u32(self, selector, a);
}
pub fn sendId1F64(self: Id, selector: Sel, a: f64) Id {
    return msg1_f64(self, selector, a);
}
pub fn sendId1Bool(self: Id, selector: Sel, a: bool) Id {
    return msg1_bool(self, selector, a);
}
pub fn sendId1ZStr(self: Id, selector: Sel, a: [*:0]const u8) Id {
    return msg1_zstr(self, selector, a);
}
pub fn sendId2Id(self: Id, selector: Sel, a: Id, b: Id) Id {
    return msg2_id_id(self, selector, a, b);
}
pub fn sendId2SelId(self: Id, selector: Sel, a: Sel, b: Id) Id {
    return msg2_sel_id(self, selector, a, b);
}
pub fn sendId3Rect(self: Id, selector: Sel, r: Rect, a: usize, b: usize, d: bool) Id {
    return msg3_rect_u32_u32_bool(self, selector, r, a, b, d);
}
pub fn sendId3IdSelId(self: Id, selector: Sel, a: Id, b: Sel, d: Id) Id {
    return msg3_id_sel_id(self, selector, a, b, d);
}
pub fn sendId3PtrUsizeU64(self: Id, selector: Sel, a: ?*const anyopaque, b: usize, d: u64) Id {
    return msg3_ptr_usize_u64(self, selector, a, b, d);
}

// --- sendVoid family ---
pub fn sendVoid0(self: Id, selector: Sel) void {
    vmsg0(self, selector);
}
pub fn sendVoid1Id(self: Id, selector: Sel, a: Id) void {
    vmsg1_id(self, selector, a);
}
pub fn sendVoid1Bool(self: Id, selector: Sel, a: bool) void {
    vmsg1_bool(self, selector, a);
}
pub fn sendVoid1I64(self: Id, selector: Sel, a: i64) void {
    vmsg1_i64(self, selector, a);
}
pub fn sendVoid1Usize(self: Id, selector: Sel, a: usize) void {
    vmsg1_usize(self, selector, a);
}
pub fn sendVoid1F64(self: Id, selector: Sel, a: f64) void {
    vmsg1_f64(self, selector, a);
}
pub fn sendVoid1F32(self: Id, selector: Sel, a: f32) void {
    vmsg1_f32(self, selector, a);
}
pub fn sendVoid1Rect(self: Id, selector: Sel, r: Rect) void {
    vmsg1_rect(self, selector, r);
}
pub fn sendVoid1Point(self: Id, selector: Sel, p: Point) void {
    vmsg1_point(self, selector, p);
}
pub fn sendVoid2RectBool(self: Id, selector: Sel, r: Rect, a: bool) void {
    vmsg2_rect_bool(self, selector, r, a);
}
pub fn sendVoid2Id(self: Id, selector: Sel, a: Id, b: Id) void {
    vmsg2_id_id(self, selector, a, b);
}

// --- getter family ---
pub fn sendBool0(self: Id, selector: Sel) bool {
    return bmsg0(self, selector);
}
pub fn sendBool1Id(self: Id, selector: Sel, a: Id) bool {
    return bmsg1_id(self, selector, a);
}
pub fn sendDouble0(self: Id, selector: Sel) f64 {
    return fmsg0(self, selector);
}
pub fn sendRect0(self: Id, selector: Sel) Rect {
    return rmsg0(self, selector);
}
pub fn sendLong0(self: Id, selector: Sel) i64 {
    return lmsg0(self, selector);
}
pub fn sendLong1I64(self: Id, selector: Sel, a: i64) i64 {
    return lmsg1_i64(self, selector, a);
}
pub fn sendU640(self: Id, selector: Sel) u64 {
    return umsg0(self, selector);
}

// UTF-8 byte slice to an autoreleased NSString (via `stringWithUTF8String:`).
pub fn nsStringCreate(text: []const u8) Id {
    var buffer: [1024]u8 = undefined;
    if (text.len >= buffer.len) {
        return null;
    }
    @memcpy(buffer[0..text.len], text);
    buffer[text.len] = 0;
    const ns_string_class = getClass("NSString");
    return sendId1ZStr(ns_string_class, sel("stringWithUTF8String:"), buffer[0..text.len :0].ptr);
}

// Non-owning read of a CFString/NSString's UTF-8 content into `buffer`.
pub fn cfStringToSlice(text: ?*const anyopaque, buffer: []u8) ?[]const u8 {
    if (text == null) {
        return null;
    }
    const cf_string: c.CFStringRef = @ptrCast(@constCast(text));
    const needed = c.CFStringGetLength(cf_string);
    if (needed < 0 or @as(usize, @intCast(needed)) >= buffer.len) {
        return null;
    }
    const written = c.CFStringGetCString(
        cf_string,
        buffer.ptr,
        @intCast(buffer.len),
        c.kCFStringEncodingUTF8,
    );
    if (!written) {
        return null;
    }
    return std.mem.sliceTo(buffer, 0);
}

pub fn cfStringCreate(bytes: []const u8) c.CFStringRef {
    return c.CFStringCreateWithBytes(
        null,
        bytes.ptr,
        @intCast(bytes.len),
        c.kCFStringEncodingUTF8,
        false,
    );
}

pub fn release(cf: c.CFTypeRef) void {
    if (cf != null) {
        c.CFRelease(cf);
    }
}

// Device RGB is process-wide and immutable, so create it once and keep it for
// the lifetime of the process instead of per color.
var device_rgb_color_space: c.CGColorSpaceRef = null;

fn cgColorSpace() c.CGColorSpaceRef {
    if (device_rgb_color_space == null) {
        device_rgb_color_space = c.CGColorSpaceCreateDeviceRGB();
    }
    return device_rgb_color_space;
}

pub fn createCGColor(rgba: @import("../core/color.zig").RGBA8Color) c.CGColorRef {
    const space = cgColorSpace() orelse return null;
    const components = rgba.toFloatComponents();
    return c.CGColorCreate(space, &components[0]);
}
