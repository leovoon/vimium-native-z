// Hub for every platform C binding. Zig 0.17 removed `@cImport`, so all
// declarations live in `c_bindings.zig` (verified against the macOS SDK) and
// are re-exported here.
pub const c = @import("c_bindings.zig");
