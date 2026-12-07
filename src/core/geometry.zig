const std = @import("std");

// Coordinate spaces used by the app, see the architecture plan. All geometry
// is tagged by type so a Y-flip mistake between AX (top-left origin, down is
// positive) and Cocoa (bottom-left origin, up is positive) cannot silently
// pass through the code.

pub const AXPoint = struct {
    x: f64,
    y: f64,

    pub fn eql(self: AXPoint, other: AXPoint) bool {
        return self.x == other.x and self.y == other.y;
    }
};

pub const AXSize = struct {
    width: f64,
    height: f64,
};

pub const AXRect = struct {
    origin: AXPoint,
    size: AXSize,

    pub fn minX(self: AXRect) f64 {
        return self.origin.x;
    }

    pub fn maxX(self: AXRect) f64 {
        return self.origin.x + self.size.width;
    }

    pub fn minY(self: AXRect) f64 {
        return self.origin.y;
    }

    pub fn maxY(self: AXRect) f64 {
        return self.origin.y + self.size.height;
    }

    pub fn midX(self: AXRect) f64 {
        return self.origin.x + self.size.width / 2;
    }

    pub fn midY(self: AXRect) f64 {
        return self.origin.y + self.size.height / 2;
    }
};

pub const CocoaRect = struct {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
};

pub const CanvasPoint = struct {
    x: f64,
    y: f64,
};

pub const CanvasRect = struct {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
};

pub fn rectIsEmpty(rectangle: AXRect) bool {
    return rectangle.size.width <= 0 or rectangle.size.height <= 0;
}

pub fn rectHasPositiveArea(rectangle: AXRect) bool {
    return rectangle.size.width > 0 and rectangle.size.height > 0;
}

pub fn rectIntersects(first: AXRect, second: AXRect) bool {
    if (first.maxX() <= second.minX() or second.maxX() <= first.minX()) {
        return false;
    }
    if (first.maxY() <= second.minY() or second.maxY() <= first.minY()) {
        return false;
    }
    return true;
}

pub fn rectIntersection(first: AXRect, second: AXRect) ?AXRect {
    if (!rectIntersects(first, second)) {
        return null;
    }
    const min_x = @max(first.minX(), second.minX());
    const min_y = @max(first.minY(), second.minY());
    const max_x = @min(first.maxX(), second.maxX());
    const max_y = @min(first.maxY(), second.maxY());
    return AXRect{
        .origin = .{ .x = min_x, .y = min_y },
        .size = .{ .width = max_x - min_x, .height = max_y - min_y },
    };
}

pub fn rectContainsPoint(rectangle: AXRect, point: AXPoint) bool {
    if (point.x < rectangle.minX() or point.x > rectangle.maxX()) {
        return false;
    }
    if (point.y < rectangle.minY() or point.y > rectangle.maxY()) {
        return false;
    }
    return true;
}

pub fn rectCenter(rectangle: AXRect) AXPoint {
    return .{ .x = rectangle.midX(), .y = rectangle.midY() };
}

pub fn rectMinX(rectangle: AXRect) f64 {
    return rectangle.minX();
}

pub fn rectMaxX(rectangle: AXRect) f64 {
    return rectangle.maxX();
}

pub fn rectMinY(rectangle: AXRect) f64 {
    return rectangle.minY();
}

pub fn rectMaxY(rectangle: AXRect) f64 {
    return rectangle.maxY();
}

// AX (top-left origin, +y down) to Cocoa (bottom-left origin, +y up).
pub fn axRectToCocoaRect(rectangle: AXRect, primary_screen_height_points: f64) CocoaRect {
    return .{
        .x = rectangle.origin.x,
        .y = primary_screen_height_points - rectangle.maxY(),
        .width = rectangle.size.width,
        .height = rectangle.size.height,
    };
}

// Cocoa (bottom-left origin, +y up) to AX (top-left origin, +y down).
pub fn cocoaRectToAXRect(rectangle: CocoaRect, primary_screen_height_points: f64) AXRect {
    const top_y = primary_screen_height_points - (rectangle.y + rectangle.height);
    return .{
        .origin = .{ .x = rectangle.x, .y = top_y },
        .size = .{ .width = rectangle.width, .height = rectangle.height },
    };
}

// AX point to canvas coordinates inside an overlay window whose frame is the
// given AX rect. Canvas shares AX's top-left origin with +y down.
pub fn axPointToCanvasPoint(point: AXPoint, window_frame_ax: AXRect) CanvasPoint {
    return .{
        .x = point.x - window_frame_ax.minX(),
        .y = point.y - window_frame_ax.minY(),
    };
}

pub fn axRectToCanvasRect(rectangle: AXRect, window_frame_ax: AXRect) CanvasRect {
    return .{
        .x = rectangle.minX() - window_frame_ax.minX(),
        .y = rectangle.minY() - window_frame_ax.minY(),
        .width = rectangle.size.width,
        .height = rectangle.size.height,
    };
}

pub fn divCeilU32(numerator: u32, denominator: u32) u32 {
    std.debug.assert(denominator != 0);
    if (numerator == 0) {
        return 0;
    }
    return (numerator - 1) / denominator + 1;
}
