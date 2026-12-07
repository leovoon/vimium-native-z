const std = @import("std");
const c = @import("c_imports.zig").c;
const objc = @import("objc.zig");

// Missing-permission checks. `.defaultTap` event taps need Accessibility,
// receiving key events from other apps needs Input Monitoring.

pub const MissingPermissions = struct {
    accessibility: bool = false,
    input_monitoring: bool = false,

    pub fn isEmpty(self: MissingPermissions) bool {
        return !self.accessibility and !self.input_monitoring;
    }
};

pub fn checkMissingPermissions(options: struct { prompt: bool = false }) MissingPermissions {
    var missing = MissingPermissions{};

    var ax_options: c.CFDictionaryRef = null;
    if (options.prompt) {
        const key = objc.cfStringCreate("AXTrustedCheckOptionPrompt");
        defer objc.release(key);
        ax_options = makeBooleanDictionary(key, c.kCFBooleanTrue);
        defer objc.release(ax_options);
    }
    if (!c.AXIsProcessTrustedWithOptions(ax_options)) {
        missing.accessibility = true;
    }

    if (!c.CGPreflightListenEventAccess()) {
        if (options.prompt) {
            c.CGRequestListenEventAccess();
        }
        missing.input_monitoring = true;
    }

    return missing;
}

fn makeBooleanDictionary(key: c.CFStringRef, value: c.CFBooleanRef) c.CFDictionaryRef {
    const dict = c.CFDictionaryCreateMutable(
        null,
        1,
        &c.kCFTypeDictionaryKeyCallBacks,
        &c.kCFTypeDictionaryValueCallBacks,
    );
    c.CFDictionarySetValue(dict, key, value);
    return dict;
}
