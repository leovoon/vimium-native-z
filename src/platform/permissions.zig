const std = @import("std");
const c = @import("c_imports.zig").c;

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

    // The prompt path is implemented in objc_shim.c: going through the Zig C
    // ABI crashes inside HIServices on macOS 27.
    if (!c.vn_ax_is_process_trusted(options.prompt)) {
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
