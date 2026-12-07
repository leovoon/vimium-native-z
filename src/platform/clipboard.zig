const std = @import("std");
const objc = @import("objc.zig");

// NSPasteboard copy of UTF-8 text.
pub fn copyUtf8ToPasteboard(text: []const u8) !void {
    const pool = objc.autoreleasePoolPush();
    defer objc.autoreleasePoolPop(pool);

    const pasteboard_class = objc.getClass("NSPasteboard");
    const pasteboard = objc.sendId0(pasteboard_class, objc.sel("generalPasteboard"));
    if (pasteboard == null) {
        return error.PasteboardUnavailable;
    }
    objc.sendVoid0(pasteboard, objc.sel("clearContents"));

    const string = objc.nsStringCreate(text);
    const type_string = objc.nsStringCreate("public.utf8-plain-text");
    objc.sendVoid2Id(pasteboard, objc.sel("setString:forType:"), string, type_string);
}
