const std = @import("std");

const core = @import("core");
const geometry = core.geometry;
const color = core.color;
const BoundedList = core.BoundedList;

pub fn run() !void {
    try testRectHelpers();
    try testCoordinateConversions();
    try testDivCeil();
    try testColorParse();
    try testBoundedList();
}

fn testRectHelpers() !void {
    const rect = geometry.AXRect{
        .origin = .{ .x = 10.0, .y = 20.0 },
        .size = .{ .width = 30.0, .height = 40.0 },
    };
    try std.testing.expect(geometry.rectHasPositiveArea(rect));
    try std.testing.expect(!geometry.rectIsEmpty(rect));
    try std.testing.expectEqual(@as(f64, 10.0), geometry.rectMinX(rect));
    try std.testing.expectEqual(@as(f64, 40.0), geometry.rectMaxX(rect));
    try std.testing.expectEqual(@as(f64, 20.0), geometry.rectMinY(rect));
    try std.testing.expectEqual(@as(f64, 60.0), geometry.rectMaxY(rect));
    try std.testing.expectEqual(@as(f64, 25.0), geometry.rectCenter(rect).x);
    try std.testing.expectEqual(@as(f64, 40.0), geometry.rectCenter(rect).y);

    const other = geometry.AXRect{
        .origin = .{ .x = 30.0, .y = 40.0 },
        .size = .{ .width = 10.0, .height = 10.0 },
    };
    try std.testing.expect(geometry.rectIntersects(rect, other));
    const intersection = geometry.rectIntersection(rect, other).?;
    try std.testing.expectEqual(@as(f64, 30.0), intersection.minX());
    try std.testing.expectEqual(@as(f64, 40.0), intersection.maxX());
    try std.testing.expectEqual(@as(f64, 40.0), intersection.minY());
    try std.testing.expectEqual(@as(f64, 50.0), intersection.maxY());

    const disjoint = geometry.AXRect{
        .origin = .{ .x = 100.0, .y = 100.0 },
        .size = .{ .width = 10.0, .height = 10.0 },
    };
    try std.testing.expect(!geometry.rectIntersects(rect, disjoint));
    try std.testing.expect(geometry.rectIntersection(rect, disjoint) == null);

    try std.testing.expect(geometry.rectContainsPoint(rect, .{ .x = 25.0, .y = 40.0 }));
    try std.testing.expect(!geometry.rectContainsPoint(rect, .{ .x = 5.0, .y = 40.0 }));

    const empty = geometry.AXRect{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 0.0, .height = 10.0 },
    };
    try std.testing.expect(geometry.rectIsEmpty(empty));
    try std.testing.expect(!geometry.rectHasPositiveArea(empty));
}

fn testCoordinateConversions() !void {
    const primary_height = 900.0;
    const ax_rect = geometry.AXRect{
        .origin = .{ .x = 100.0, .y = 200.0 },
        .size = .{ .width = 50.0, .height = 30.0 },
    };
    const cocoa = geometry.axRectToCocoaRect(ax_rect, primary_height);
    try std.testing.expectEqual(@as(f64, 100.0), cocoa.x);
    // AX bottom edge y=230 maps to cocoa y=900-230=670, height unchanged
    try std.testing.expectEqual(@as(f64, 670.0), cocoa.y);
    try std.testing.expectEqual(@as(f64, 50.0), cocoa.width);
    try std.testing.expectEqual(@as(f64, 30.0), cocoa.height);

    const back = geometry.cocoaRectToAXRect(cocoa, primary_height);
    try std.testing.expectEqual(@as(f64, 100.0), back.minX());
    try std.testing.expectEqual(@as(f64, 200.0), back.minY());
    try std.testing.expectEqual(@as(f64, 50.0), back.size.width);
    try std.testing.expectEqual(@as(f64, 30.0), back.size.height);

    const window_frame = geometry.AXRect{
        .origin = .{ .x = 0.0, .y = 0.0 },
        .size = .{ .width = 800.0, .height = 600.0 },
    };
    const canvas_point = geometry.axPointToCanvasPoint(.{ .x = 120.0, .y = 80.0 }, window_frame);
    try std.testing.expectEqual(@as(f64, 120.0), canvas_point.x);
    try std.testing.expectEqual(@as(f64, 80.0), canvas_point.y);

    const canvas_rect = geometry.axRectToCanvasRect(ax_rect, window_frame);
    try std.testing.expectEqual(@as(f64, 100.0), canvas_rect.x);
    try std.testing.expectEqual(@as(f64, 200.0), canvas_rect.y);
    try std.testing.expectEqual(@as(f64, 50.0), canvas_rect.width);
}

fn testDivCeil() !void {
    try std.testing.expectEqual(@as(u32, 0), geometry.divCeilU32(0, 10));
    try std.testing.expectEqual(@as(u32, 1), geometry.divCeilU32(1, 10));
    try std.testing.expectEqual(@as(u32, 1), geometry.divCeilU32(10, 10));
    try std.testing.expectEqual(@as(u32, 2), geometry.divCeilU32(11, 10));
    try std.testing.expectEqual(@as(u32, 100), geometry.divCeilU32(999, 10));
}

fn testColorParse() !void {
    try std.testing.expectEqual(
        color.RGBA8Color{ .red = 0xff, .green = 0x00, .blue = 0x00, .alpha = 0xff },
        try color.RGBA8Color.parseHex("#ff0000"),
    );
    try std.testing.expectEqual(
        color.RGBA8Color{ .red = 0x00, .green = 0x00, .blue = 0x00, .alpha = 0x00 },
        try color.RGBA8Color.parseHex("#00000000"),
    );
    try std.testing.expectEqual(
        color.RGBA8Color{ .red = 0xe6, .green = 0xd2, .blue = 0x78, .alpha = 0xff },
        try color.RGBA8Color.parseHex("#e6d278"),
    );
    try std.testing.expectError(error.InvalidPrefix, color.RGBA8Color.parseHex("ff0000"));
    try std.testing.expectError(error.InvalidLength, color.RGBA8Color.parseHex("#ff00"));
    try std.testing.expectError(error.InvalidHexDigit, color.RGBA8Color.parseHex("#ff00zz"));

    const scaled = color.RGBA8Color.default_hint_background.withAlphaScale(0.3);
    try std.testing.expectEqual(color.RGBA8Color.default_hint_background.red, scaled.red);
    try std.testing.expectEqual(@as(u8, 77), scaled.alpha);

    const components = color.RGBA8Color.black.toFloatComponents();
    try std.testing.expectEqual(@as(f64, 0.0), components[0]);
    try std.testing.expectEqual(@as(f64, 1.0), components[3]);
}

fn testBoundedList() !void {
    var list: BoundedList(u32, 4) = .{};
    try std.testing.expectEqual(@as(u32, 0), list.count);
    try std.testing.expect(!list.isFull());

    try list.append(10);
    try list.append(20);
    try list.append(30);
    try list.append(40);
    try std.testing.expect(list.isFull());
    try std.testing.expectError(error.CapacityExceeded, list.append(50));

    try std.testing.expectEqual(@as(usize, 4), list.slice().len);
    try std.testing.expectEqual(@as(u32, 10), list.slice()[0]);
    try std.testing.expectEqual(@as(u32, 40), list.slice()[3]);
    try std.testing.expectEqual(@as(u32, 40), list.pop().?);
    try std.testing.expectEqual(@as(u32, 3), list.count);

    list.clear();
    try std.testing.expectEqual(@as(u32, 0), list.count);
    try std.testing.expect(list.pop() == null);
}
