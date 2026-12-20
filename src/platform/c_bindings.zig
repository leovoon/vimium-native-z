const std = @import("std");

// Hand-written C bindings for the macOS system APIs used by the platform
// layer. Zig 0.17 removed `@cImport`/`@cInclude`, so these declarations are
// the single source of platform C interop. All constants and signatures were
// verified against the macOS SDK headers (CoreFoundation, CoreGraphics,
// ApplicationServices, CoreText, Carbon/HIToolbox, libproc, libobjc).

pub const CFTypeRef = ?*anyopaque;
pub const CFStringRef = ?*anyopaque;
pub const CFArrayRef = ?*anyopaque;
pub const CFDictionaryRef = ?*anyopaque;
pub const CFBooleanRef = ?*anyopaque;
pub const CFRunLoopRef = ?*anyopaque;
pub const CFRunLoopSourceRef = ?*anyopaque;
pub const CFRunLoopTimerRef = ?*anyopaque;
pub const CFMachPortRef = ?*anyopaque;
pub const CFAllocatorRef = ?*anyopaque;

pub const CGPoint = extern struct {
    x: f64,
    y: f64,
};

pub const CGAffineTransform = extern struct {
    a: f64,
    b: f64,
    c: f64,
    d: f64,
    tx: f64,
    ty: f64,
};

pub const CGSize = extern struct {
    width: f64,
    height: f64,
};

pub const CGRect = extern struct {
    origin: CGPoint,
    size: CGSize,
};

pub const CGColorRef = ?*anyopaque;
pub const CGColorSpaceRef = ?*anyopaque;
pub const CGContextRef = ?*anyopaque;
pub const CGImageRef = ?*anyopaque;
pub const CGFontRef = ?*anyopaque;
pub const CTFontRef = ?*anyopaque;
pub const CTFontCollectionRef = ?*anyopaque;
pub const CGEventRef = ?*anyopaque;
pub const CGEventSourceRef = *anyopaque;
pub const CGEventTapProxy = ?*anyopaque;

pub const AXUIElementRef = CFTypeRef;
pub const AXValueRef = CFTypeRef;
pub const AXObserverRef = CFTypeRef;

pub const AXError = c_int;
pub const kAXErrorSuccess: AXError = 0;
pub const kAXErrorFailure: AXError = -25200;
pub const kAXErrorIllegalArgument: AXError = -25201;
pub const kAXErrorInvalidUIElement: AXError = -25202;
pub const kAXErrorCannotComplete: AXError = -25204;
pub const kAXErrorAttributeUnsupported: AXError = -25205;
pub const kAXErrorActionUnsupported: AXError = -25206;
pub const kAXErrorAPIDisabled: AXError = -25211;
pub const kAXErrorNoValue: AXError = -25212;

pub const TISInputSourceRef = CFTypeRef;

pub extern "c" var kTISPropertyInputSourceCategory: CFStringRef;
pub extern "c" var kTISPropertyInputSourceID: CFStringRef;
pub extern "c" var kTISCategoryKeyboardInputSource: CFStringRef;

pub const CGEventType = c_uint;
pub const kCGEventNull: CGEventType = 0;
pub const kCGEventLeftMouseDown: CGEventType = 1;
pub const kCGEventLeftMouseUp: CGEventType = 2;
pub const kCGEventRightMouseDown: CGEventType = 3;
pub const kCGEventRightMouseUp: CGEventType = 4;
pub const kCGEventMouseMoved: CGEventType = 5;
pub const kCGEventLeftMouseDragged: CGEventType = 6;
pub const kCGEventRightMouseDragged: CGEventType = 7;
pub const kCGEventKeyDown: CGEventType = 10;
pub const kCGEventKeyUp: CGEventType = 11;
pub const kCGEventFlagsChanged: CGEventType = 12;
pub const kCGEventScrollWheel: CGEventType = 22;
pub const kCGEventTapDisabledByTimeout: CGEventType = 0xFFFFFFFE;
pub const kCGEventTapDisabledByUserInput: CGEventType = 0xFFFFFFFF;

pub const CGEventTapLocation = c_int;
pub const kCGHIDEventTap: CGEventTapLocation = 0;
pub const kCGSessionEventTap: CGEventTapLocation = 1;

pub const CGEventTapPlacement = c_int;
pub const kCGHeadInsertEventTap: CGEventTapPlacement = 0;

pub const CGEventTapOptions = c_int;
pub const kCGEventTapOptionDefault: CGEventTapOptions = 0;
pub const kCGEventTapOptionListenOnly: CGEventTapOptions = 1;

pub const CGEventField = c_uint;
pub const kCGKeyboardEventKeycode: CGEventField = 9;
pub const kCGScrollWheelEventDeltaAxis1: CGEventField = 11;
pub const kCGScrollWheelEventDeltaAxis2: CGEventField = 12;
pub const kCGScrollWheelEventIsContinuous: CGEventField = 88;
pub const kCGMouseEventClickState: CGEventField = 1;
pub const kCGEventSourceUnixProcessID: CGEventField = 41;

pub const CGEventFlags = u64;
// Bits match <CoreGraphics/CGEventTypes.h>: Shift 17, Control 18,
// Alternate (Option) 19, Command 20, SecondaryFn 23, NonCoalesced 8.
pub const kCGEventFlagMaskNonCoalesced: CGEventFlags = 1 << 8;
pub const kCGEventFlagMaskShift: CGEventFlags = 1 << 17;
pub const kCGEventFlagMaskControl: CGEventFlags = 1 << 18;
pub const kCGEventFlagMaskAlternate: CGEventFlags = 1 << 19;
pub const kCGEventFlagMaskCommand: CGEventFlags = 1 << 20;
pub const kCGEventFlagMaskSecondaryFn: CGEventFlags = 1 << 23;

pub const CGMouseButton = c_int;
pub const kCGMouseButtonLeft: CGMouseButton = 0;
pub const kCGMouseButtonRight: CGMouseButton = 1;

pub const CGScrollEventUnit = c_int;
pub const kCGScrollEventUnitPixel: CGScrollEventUnit = 0;

pub const CGWindowLevel = c_int;
pub const kCGStatusWindowLevel: CGWindowLevel = 25;
pub const kCGMainMenuWindowLevel: CGWindowLevel = 24;
pub const kCGNormalWindowLevel: CGWindowLevel = 0;
pub const kCGPopUpMenuWindowLevel: CGWindowLevel = 101;
pub const kCGScreenSaverWindowLevel: CGWindowLevel = 1000;

pub const CGDirectDisplayID = c_uint;

pub const CFStringEncoding = u32;
pub const kCFStringEncodingUTF8: CFStringEncoding = 0x08000100;

pub const CFRunLoopActivity = c_uint;

pub const CFRunLoopSourceContext = extern struct {
    version: isize,
    info: ?*anyopaque,
    retain: ?*const fn (info: ?*anyopaque) callconv(.c) ?*anyopaque,
    release: ?*const fn (info: ?*anyopaque) callconv(.c) void,
    copyDescription: ?*const fn (info: ?*anyopaque) callconv(.c) CFStringRef,
    equal: ?*const fn (info1: ?*anyopaque, info2: ?*anyopaque) callconv(.c) bool,
    hash: ?*const fn (info: ?*anyopaque) callconv(.c) usize,
    schedule: ?*const fn (
        info: ?*anyopaque,
        run_loop: CFRunLoopRef,
        mode: CFStringRef,
    ) callconv(.c) void,
    cancel: ?*const fn (
        info: ?*anyopaque,
        run_loop: CFRunLoopRef,
        mode: CFStringRef,
    ) callconv(.c) void,
    perform: ?*const fn (info: ?*anyopaque) callconv(.c) void,
};

pub const CFRunLoopTimerContext = extern struct {
    version: isize,
    info: ?*anyopaque,
    retain: ?*const fn (info: ?*anyopaque) callconv(.c) ?*anyopaque,
    release: ?*const fn (info: ?*anyopaque) callconv(.c) void,
    copyDescription: ?*const fn (info: ?*anyopaque) callconv(.c) CFStringRef,
};

pub const CGEventTapCallBack = ?*const fn (
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEventRef,
    user_info: ?*anyopaque,
) callconv(.c) CGEventRef;

// --- CoreFoundation ---
pub extern "c" fn CFStringCreateWithBytes(
    allocator: CFAllocatorRef,
    bytes: [*]const u8,
    num_bytes: isize,
    encoding: CFStringEncoding,
    is_external_representation: bool,
) CFStringRef;
pub extern "c" fn CFStringGetCString(
    the_string: CFStringRef,
    buffer: [*]u8,
    buffer_size: isize,
    encoding: CFStringEncoding,
) bool;
pub extern "c" fn CFStringGetLength(the_string: CFStringRef) isize;
pub extern "c" fn CFRelease(cf: CFTypeRef) void;
pub extern "c" fn CFRetain(cf: CFTypeRef) CFTypeRef;
pub extern "c" fn CFGetTypeID(cf: CFTypeRef) usize;
pub extern "c" fn CFEqual(cf1: CFTypeRef, cf2: CFTypeRef) bool;
pub extern "c" fn CFHash(cf: CFTypeRef) usize;
pub extern "c" fn CFStringGetTypeID() usize;
pub extern "c" fn CFBooleanGetValue(boolean: CFBooleanRef) bool;
pub extern "c" fn CFBooleanGetTypeID() usize;
pub extern "c" fn CFArrayGetCount(array: CFArrayRef) isize;
pub extern "c" fn CFArrayGetValueAtIndex(array: CFArrayRef, index: isize) ?*const anyopaque;
pub extern "c" fn CFArrayGetTypeID() usize;
pub extern "c" fn CFArrayCreate(
    allocator: CFAllocatorRef,
    values: ?[*]const ?*const anyopaque,
    num_values: isize,
    callbacks: ?*const anyopaque,
) CFArrayRef;
pub extern "c" fn CFDictionaryCreate(
    allocator: CFAllocatorRef,
    keys: ?[*]const ?*const anyopaque,
    values: ?[*]const ?*const anyopaque,
    num_values: isize,
    key_callbacks: ?*const anyopaque,
    value_callbacks: ?*const anyopaque,
) CFDictionaryRef;
pub extern "c" fn CFDictionaryCreateMutable(
    allocator: CFAllocatorRef,
    capacity: isize,
    key_callbacks: ?*const anyopaque,
    value_callbacks: ?*const anyopaque,
) CFDictionaryRef;
pub extern "c" fn CFDictionarySetValue(the_dict: CFDictionaryRef, key: ?*const anyopaque, value: ?*const anyopaque) void;
pub extern "c" var kCFBooleanTrue: CFBooleanRef;
pub extern "c" var kCFTypeArrayCallBacks: anyopaque;
pub extern "c" var kCFTypeDictionaryKeyCallBacks: anyopaque;
pub extern "c" var kCFTypeDictionaryValueCallBacks: anyopaque;
pub extern "c" fn CFRunLoopGetMain() CFRunLoopRef;
pub extern "c" fn CFRunLoopGetCurrent() CFRunLoopRef;
pub extern "c" fn CFRunLoopAddSource(loop: CFRunLoopRef, source: CFRunLoopSourceRef, mode: CFStringRef) void;
pub extern "c" fn CFRunLoopRemoveSource(loop: CFRunLoopRef, source: CFRunLoopSourceRef, mode: CFStringRef) void;
pub extern "c" fn CFRunLoopSourceCreate(
    allocator: CFAllocatorRef,
    order: isize,
    context: *const CFRunLoopSourceContext,
) CFRunLoopSourceRef;
pub extern "c" fn CFRunLoopSourceSignal(source: CFRunLoopSourceRef) void;
pub extern "c" fn CFRunLoopWakeUp(loop: CFRunLoopRef) void;
pub extern "c" fn CFRunLoopSourceInvalidate(source: CFRunLoopSourceRef) void;
pub extern "c" fn CFRunLoopAddTimer(loop: CFRunLoopRef, timer: CFRunLoopTimerRef, mode: CFStringRef) void;
pub extern "c" fn CFRunLoopRemoveTimer(loop: CFRunLoopRef, timer: CFRunLoopTimerRef, mode: CFStringRef) void;
pub extern "c" fn CFRunLoopTimerCreate(
    allocator: CFAllocatorRef,
    fire_date: f64,
    interval: f64,
    flags: c_uint,
    order: isize,
    callout: ?*const fn (timer: CFRunLoopTimerRef, info: ?*anyopaque) callconv(.c) void,
    context: *const CFRunLoopTimerContext,
) CFRunLoopTimerRef;
pub extern "c" fn CFRunLoopTimerInvalidate(timer: CFRunLoopTimerRef) void;
pub extern "c" fn CFRunLoopTimerSetTolerance(timer: CFRunLoopTimerRef, tolerance: f64) void;
pub extern "c" fn CFMachPortCreateRunLoopSource(
    allocator: CFAllocatorRef,
    port: CFMachPortRef,
    order: isize,
) CFRunLoopSourceRef;
pub extern "c" fn CFDateCreate(allocator: CFAllocatorRef, at: f64) CFTypeRef;
pub extern "c" fn CFAbsoluteTimeGetCurrent() f64;
pub extern "c" var kCFRunLoopCommonModes: CFStringRef;

// --- CoreGraphics ---
pub extern "c" fn CGMainDisplayID() CGDirectDisplayID;
pub extern "c" fn CGDisplayBounds(display: CGDirectDisplayID) CGRect;
pub extern "c" fn CGDisplayHideCursor(display: CGDirectDisplayID) void;
pub extern "c" fn CGDisplayShowCursor(display: CGDirectDisplayID) void;
pub extern "c" fn CGEventCreate(source: ?CGEventSourceRef) CGEventRef;
pub extern "c" fn CGEventCreateKeyboardEvent(source: ?CGEventSourceRef, virtual_key: c_uint, key_down: bool) CGEventRef;
pub extern "c" fn CGEventCreateMouseEvent(
    source: ?CGEventSourceRef,
    mouse_type: CGEventType,
    mouse_cursor_position: CGPoint,
    mouse_button: CGMouseButton,
) CGEventRef;
pub extern "c" fn CGEventCreateScrollWheelEvent2(
    source: ?CGEventSourceRef,
    units: CGScrollEventUnit,
    wheel_count: u32,
    wheel1: i32,
    wheel2: i32,
    wheel3: i32,
) CGEventRef;
pub extern "c" fn CGEventPost(tap: CGEventTapLocation, event: CGEventRef) void;
pub extern "c" fn CGEventTapCreate(
    tap: CGEventTapLocation,
    place: CGEventTapPlacement,
    options: CGEventTapOptions,
    events_of_interest: u64,
    callback: CGEventTapCallBack,
    user_info: ?*anyopaque,
) CFMachPortRef;
pub extern "c" fn CGEventTapEnable(port: CFMachPortRef, enable: bool) void;
pub extern "c" fn CGEventTapIsEnabled(port: CFMachPortRef) bool;
pub extern "c" fn CGEventGetIntegerValueField(event: CGEventRef, field: CGEventField) i64;
pub extern "c" fn CGEventSetIntegerValueField(event: CGEventRef, field: CGEventField, value: i64) void;
pub extern "c" fn CGEventGetFlags(event: CGEventRef) CGEventFlags;
pub extern "c" fn CGEventSetFlags(event: CGEventRef, flags: CGEventFlags) void;
pub extern "c" fn CGEventKeyboardGetUnicodeString(
    event: CGEventRef,
    max_string_length: usize,
    actual_string_length: *usize,
    unicode_string: [*]u16,
) void;
pub extern "c" fn CGEventGetLocation(event: CGEventRef) CGPoint;
pub extern "c" fn CGEventGetType(event: CGEventRef) CGEventType;
pub extern "c" fn CGEventGetSource(event: CGEventRef) ?CGEventSourceRef;
pub extern "c" fn CGEventSourceGetUnixProcessID(source: ?CGEventSourceRef) pid_t;
pub extern "c" fn CGPreflightListenEventAccess() bool;
pub extern "c" fn CGRequestListenEventAccess() void;
pub extern "c" fn CGColorSpaceCreateDeviceRGB() CGColorSpaceRef;
pub extern "c" fn CGColorSpaceRelease(space: CGColorSpaceRef) void;
pub extern "c" fn CGBitmapContextCreate(
    data: ?*anyopaque,
    width: usize,
    height: usize,
    bits_per_component: usize,
    bytes_per_row: usize,
    space: CGColorSpaceRef,
    bitmap_info: u32,
) CGContextRef;
pub extern "c" fn CGBitmapContextCreateImage(context: CGContextRef) CGImageRef;
pub extern "c" fn CGBitmapContextGetWidth(context: CGContextRef) usize;
pub extern "c" fn CGBitmapContextGetHeight(context: CGContextRef) usize;
pub extern "c" fn CGContextRelease(context: CGContextRef) void;
pub extern "c" fn CGImageRelease(image: CGImageRef) void;
pub extern "c" fn CGImageGetWidth(image: CGImageRef) usize;
pub extern "c" fn CGImageGetHeight(image: CGImageRef) usize;
pub extern "c" fn CGContextDrawImage(context: CGContextRef, rect: CGRect, image: CGImageRef) void;
pub extern "c" fn CGContextClearRect(context: CGContextRef, rect: CGRect) void;
pub extern "c" fn CGContextFillRect(context: CGContextRef, rect: CGRect) void;
pub extern "c" fn CGContextSetRGBFillColor(context: CGContextRef, r: f64, g: f64, b: f64, a: f64) void;
pub extern "c" fn CGContextSetRGBStrokeColor(context: CGContextRef, r: f64, g: f64, b: f64, a: f64) void;
pub extern "c" fn CGContextSetLineWidth(context: CGContextRef, width: f64) void;
pub extern "c" fn CGContextStrokeRect(context: CGContextRef, rect: CGRect) void;
pub extern "c" fn CGContextBeginPath(context: CGContextRef) void;
pub extern "c" fn CGContextMoveToPoint(context: CGContextRef, x: f64, y: f64) void;
pub extern "c" fn CGContextAddLineToPoint(context: CGContextRef, x: f64, y: f64) void;
pub extern "c" fn CGContextClosePath(context: CGContextRef) void;
pub extern "c" fn CGContextFillPath(context: CGContextRef) void;
pub extern "c" fn CGContextStrokePath(context: CGContextRef) void;
pub extern "c" fn CGContextAddArc(context: CGContextRef, x: f64, y: f64, radius: f64, start_angle: f64, end_angle: f64, clockwise: c_int) void;
pub extern "c" fn CGContextAddEllipseInRect(context: CGContextRef, rect: CGRect) void;
pub extern "c" fn CGContextStrokeEllipseInRect(context: CGContextRef, rect: CGRect) void;
pub extern "c" fn CGContextFillEllipseInRect(context: CGContextRef, rect: CGRect) void;
pub extern "c" fn CGContextSetShadow(context: CGContextRef, offset: CGSize, blur: f64) void;
pub extern "c" fn CGContextSetShadowWithColor(context: CGContextRef, offset: CGSize, blur: f64, color: ?CGColorRef) void;
pub extern "c" fn CGContextSetShouldAntialias(context: CGContextRef, should_antialias: bool) void;
pub extern "c" fn CGContextTranslateCTM(context: CGContextRef, tx: f64, ty: f64) void;
pub extern "c" fn CGContextScaleCTM(context: CGContextRef, sx: f64, sy: f64) void;
pub extern "c" fn CGContextSetAlpha(context: CGContextRef, alpha: f64) void;
pub extern "c" fn CGContextSetTextMatrix(context: CGContextRef, matrix: CGAffineTransform) void;
pub extern "c" fn CGContextSetFont(context: CGContextRef, font: CGFontRef) void;
pub extern "c" fn CGContextSetFontSize(context: CGContextRef, size: f64) void;
pub extern "c" fn CGContextShowGlyphsAtPositions(context: CGContextRef, glyphs: [*]const u16, positions: [*]const CGPoint, count: usize) void;
pub extern "c" fn CGContextSetShouldSmoothFonts(context: CGContextRef, should_smooth: bool) void;
pub extern "c" fn CGContextSetShouldSubpixelQuantizeFonts(context: CGContextRef, should_subpixel: bool) void;

pub extern "c" fn CTFontCopyGraphicsFont(font: CTFontRef, attributes: ?*const anyopaque) CGFontRef;
pub extern "c" fn CTFontGetGlyphsForCharacters(
    font: CTFontRef,
    characters: [*]const u16,
    glyphs: [*]u16,
    count: isize,
) bool;
pub extern "c" fn CTFontGetAdvancesForGlyphs(
    font: CTFontRef,
    orientation: u32,
    glyphs: [*]const u16,
    advances: ?[*]CGSize,
    count: isize,
) f64;
pub extern "c" fn CTFontGetAscent(font: CTFontRef) f64;
pub extern "c" fn CTFontGetDescent(font: CTFontRef) f64;
pub extern "c" fn CTFontDrawGlyphs(
    font: CTFontRef,
    glyphs: [*]const u16,
    positions: [*]const CGPoint,
    count: usize,
    context: CGContextRef,
) void;
pub extern "c" fn CGFontRelease(font: CGFontRef) void;
pub extern "c" fn CGFontGetUnitsPerEm(font: CGFontRef) c_int;
pub extern "c" fn CGContextAddRect(context: CGContextRef, rect: CGRect) void;
pub extern "c" fn CGContextStrokeRectWithWidth(context: CGContextRef, rect: CGRect, width: f64) void;
pub extern "c" fn CGContextSetLineJoin(context: CGContextRef, join: c_int) void;
pub extern "c" fn CGContextSetMiterLimit(context: CGContextRef, limit: f64) void;
pub extern "c" fn CGContextSaveGState(context: CGContextRef) void;
pub extern "c" fn CGContextRestoreGState(context: CGContextRef) void;
pub extern "c" fn CGColorCreate(space: CGColorSpaceRef, components: *const f64) CGColorRef;
pub extern "c" fn CGColorRelease(color: CGColorRef) void;

// --- CoreText ---
pub extern "c" fn CTFontCreateWithName(name: CFStringRef, size: f64, matrix: ?*const anyopaque) CTFontRef;
pub extern "c" fn CTFontCreateUIFontForLanguage(
    ui_type: c_int,
    size: f64,
    language: CFStringRef,
) CTFontRef;
pub extern "c" fn CTFontCreateWithFontDescriptor(descriptor: CFTypeRef, size: f64, matrix: ?*const anyopaque) CTFontRef;
pub extern "c" fn CTFontCopyFullName(font: CTFontRef) CFStringRef;
pub extern "c" fn CTFontManagerCopyAvailableFontFamilyNames() CFArrayRef;
pub extern "c" fn CTFontGetBoundingRectsForGlyphs(
    font: CTFontRef,
    orientation: c_int,
    glyphs: *const u16,
    bounding_rects: ?[*]CGRect,
    count: usize,
) CGRect;

// --- ApplicationServices / Accessibility ---
pub extern "c" fn AXIsProcessTrustedWithOptions(options: CFDictionaryRef) bool;
// Implemented in objc_shim.c; see the comment there for why the prompt path
// cannot go through the Zig C ABI.
pub extern "c" fn vn_ax_is_process_trusted(prompt: bool) bool;
pub extern "c" fn AXUIElementCreateSystemWide() AXUIElementRef;
pub extern "c" fn AXUIElementCreateApplication(pid: pid_t) AXUIElementRef;
pub extern "c" fn AXUIElementCopyAttributeValue(
    element: AXUIElementRef,
    attribute: CFStringRef,
    value: *CFTypeRef,
) AXError;
pub extern "c" fn AXUIElementSetAttributeValue(
    element: AXUIElementRef,
    attribute: CFStringRef,
    value: CFTypeRef,
) AXError;
pub extern "c" fn AXUIElementCopyMultipleAttributeValues(
    element: AXUIElementRef,
    attributes: CFArrayRef,
    options: c_uint,
    values: *CFArrayRef,
) AXError;
pub extern "c" fn AXUIElementCopyActionNames(
    element: AXUIElementRef,
    names: *CFArrayRef,
) AXError;
pub extern "c" fn AXUIElementPerformAction(element: AXUIElementRef, action: CFStringRef) AXError;
pub extern "c" fn AXUIElementSetMessagingTimeout(element: AXUIElementRef, timeout_in_seconds: f32) AXError;
pub extern "c" fn AXUIElementCopyElementAtPosition(
    system_wide: AXUIElementRef,
    x: f32,
    y: f32,
    element: *AXUIElementRef,
) AXError;
pub extern "c" fn AXUIElementGetTypeID() usize;
pub extern "c" fn AXValueGetTypeID() usize;
pub extern "c" fn AXValueGetType(value: AXValueRef) c_int;
pub extern "c" fn AXValueGetValue(value: AXValueRef, type: c_int, out_value: *anyopaque) bool;
pub extern "c" fn AXValueCreate(type: c_int, value_ptr: *const anyopaque) AXValueRef;

// --- Carbon / HIToolbox (Text Input Sources) ---
pub extern "c" fn TISCopyCurrentKeyboardInputSource() TISInputSourceRef;
pub extern "c" fn TISCreateInputSourceList(properties: CFDictionaryRef, include_all_input_sources: bool) CFArrayRef;
pub extern "c" fn TISSelectInputSource(input_source: TISInputSourceRef) void;
pub extern "c" fn TISGetInputSourceProperty(input_source: TISInputSourceRef, key: CFStringRef) CFTypeRef;

// --- libproc ---
pub extern "c" fn proc_pidpath(pid: pid_t, buffer: *anyopaque, buffersize: c_uint) c_int;
pub extern "c" fn proc_listallpids(buffer: *anyopaque, buffersize: c_int) c_int;

// --- POSIX / libc ---
pub extern "c" fn kill(pid: pid_t, signal: c_int) c_int;
pub extern "c" fn getpid() pid_t;
pub extern "c" fn fork() pid_t;
pub extern "c" fn setsid() pid_t;
pub extern "c" fn execv(path: [*:0]const u8, argv: [*]const ?[*:0]const u8) c_int;
pub extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
pub extern "c" fn chdir(path: [*:0]const u8) c_int;
pub extern "c" fn open(path: [*:0]const u8, flags: c_int, mode: c_uint) c_int;
pub extern "c" fn close(fd: c_int) c_int;
pub extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
pub extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;
pub extern "c" fn dup2(old_fd: c_int, new_fd: c_int) c_int;
pub extern "c" fn _exit(status: c_int) noreturn;
pub extern "c" fn access(path: [*:0]const u8, mode: c_int) c_int;
pub extern "c" fn getcwd(buf: [*]u8, size: usize) ?[*:0]u8;

pub const SIGKILL: c_int = 9;
pub const SIGTERM: c_int = 15;

pub const c_int32 = i32;
pub const pid_t = c_int;

// --- Objective-C runtime ---
pub const ObjCId = ?*anyopaque;
pub const ObjCClass = ?*anyopaque;
pub const ObjCSel = ?*anyopaque;
pub const ObjCMethod = ?*anyopaque;
pub const ObjCImp = ?*const fn (self: ObjCId, selector: ObjCSel, ...) callconv(.c) ObjCId;

pub extern "c" fn objc_getClass(name: [*:0]const u8) ObjCClass;
pub extern "c" fn objc_allocateClassPair(superclass: ObjCClass, name: [*:0]const u8, extra_bytes: usize) ObjCClass;
pub extern "c" fn objc_registerClassPair(class: ObjCClass) void;
pub extern "c" fn objc_disposeClassPair(class: ObjCClass) void;
pub extern "c" fn class_addMethod(
    class: ObjCClass,
    selector: ObjCSel,
    implementation: ObjCImp,
    types: [*:0]const u8,
) bool;
pub extern "c" fn class_getInstanceMethod(class: ObjCClass, selector: ObjCSel) ObjCMethod;
pub extern "c" fn sel_registerName(name: [*:0]const u8) ObjCSel;
pub extern "c" fn sel_getName(selector: ObjCSel) [*:0]const u8;
pub extern "c" fn method_getTypeEncoding(method: ObjCMethod) [*:0]const u8;

// arm64: a single objc_msgSend handles every return type (floats in v0/v1
// per the arm64 ABI), so several typed externs are declared by return type.
pub extern "c" fn objc_msgSend(self: ObjCId, selector: ObjCSel, ...) callconv(.c) ObjCId;
pub extern "c" fn objc_autoreleasePoolPush() ?*anyopaque;
pub extern "c" fn objc_autoreleasePoolPop(pool: ?*anyopaque) void;
