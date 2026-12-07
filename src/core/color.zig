const std = @import("std");

pub const RGBA8Color = struct {
    red: u8,
    green: u8,
    blue: u8,
    alpha: u8,

    pub const transparent = RGBA8Color{ .red = 0, .green = 0, .blue = 0, .alpha = 0 };
    pub const black = RGBA8Color{ .red = 0, .green = 0, .blue = 0, .alpha = 255 };
    pub const default_hint_background = RGBA8Color{ .red = 230, .green = 210, .blue = 120, .alpha = 255 };
    pub const default_system_red = RGBA8Color{ .red = 255, .green = 59, .blue = 48, .alpha = 255 };
    pub const default_system_blue = RGBA8Color{ .red = 0, .green = 122, .blue = 255, .alpha = 255 };

    pub fn parseHex(hex_text: []const u8) ParseColorError!RGBA8Color {
        if (hex_text.len == 0 or hex_text[0] != '#') {
            return error.InvalidPrefix;
        }
        const digits = hex_text[1..];
        if (digits.len != 6 and digits.len != 8) {
            return error.InvalidLength;
        }
        const has_alpha = digits.len == 8;
        var value: u32 = 0;
        for (digits) |digit| {
            const nibble = hexNibble(digit) catch return error.InvalidHexDigit;
            value = value << 4 | @as(u32, nibble);
        }
        const red_u32: u32 = if (has_alpha) (value >> 24) & 0xff else (value >> 16) & 0xff;
        const green_u32: u32 = if (has_alpha) (value >> 16) & 0xff else (value >> 8) & 0xff;
        const blue_u32: u32 = if (has_alpha) (value >> 8) & 0xff else value & 0xff;
        const alpha_u32: u32 = if (has_alpha) value & 0xff else 255;
        return RGBA8Color{
            .red = @intCast(red_u32),
            .green = @intCast(green_u32),
            .blue = @intCast(blue_u32),
            .alpha = @intCast(alpha_u32),
        };
    }

    pub fn withAlphaScale(self: RGBA8Color, alpha_fraction: f64) RGBA8Color {
        const scaled = @as(f64, @floatFromInt(self.alpha)) * alpha_fraction;
        const clamped_f = @max(0.0, @min(255.0, scaled));
        return RGBA8Color{
            .red = self.red,
            .green = self.green,
            .blue = self.blue,
            .alpha = @intFromFloat(@round(clamped_f)),
        };
    }

    pub fn toFloatComponents(self: RGBA8Color) [4]f64 {
        return .{
            @as(f64, @floatFromInt(self.red)) / 255.0,
            @as(f64, @floatFromInt(self.green)) / 255.0,
            @as(f64, @floatFromInt(self.blue)) / 255.0,
            @as(f64, @floatFromInt(self.alpha)) / 255.0,
        };
    }

    fn hexNibble(digit: u8) error{InvalidHexDigit}!u4 {
        return switch (digit) {
            '0'...'9' => @intCast(digit - '0'),
            'a'...'f' => @intCast(digit - 'a' + 10),
            'A'...'F' => @intCast(digit - 'A' + 10),
            else => error.InvalidHexDigit,
        };
    }
};

pub const ParseColorError = error{
    InvalidPrefix,
    InvalidLength,
    InvalidHexDigit,
};
