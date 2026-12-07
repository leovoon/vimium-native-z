// Re-export hub for the pure core layer. Tests import this single module
// (`@import("core")`) so `zig build test` stays free of macOS GUI/accessibility
// dependencies.
pub const BoundedList = @import("BoundedList.zig").BoundedList;
pub const geometry = @import("geometry.zig");
pub const color = @import("color.zig");
pub const KeyMapping = @import("KeyMapping.zig");
pub const Config = @import("Config.zig");
pub const HintLabels = @import("HintLabels.zig");
pub const SmoothScroller = @import("SmoothScroller.zig");
pub const AXRole = @import("AXRole.zig");
pub const AXNode = @import("AXNode.zig");
pub const AXElement = @import("AXElement.zig");
pub const MenuBarScanner = @import("MenuBarScanner.zig");
pub const TraversalRecorder = @import("TraversalRecorder.zig");
pub const BenchTimeline = @import("BenchTimeline.zig");
