const std = @import("std");

// Port of `Sources/VimiumNative/Core/KeyMapping.swift`. Preserves the exact
// macOS virtual keycodes, the 4 modifier bits, and the `<Mod>{key}` token
// grammar. The Swift `Modifier` enum also contains `fn` (63), which has no
// bit in `ModifierMask`; `<Fn>` is therefore rejected as unknown.

pub const ModifierMask = packed struct(u8) {
    command: bool = false,
    shift: bool = false,
    control: bool = false,
    option: bool = false,
    _padding: u4 = 0,

    pub fn fromCGEventFlags(flags: u64) ModifierMask {
        var mask = ModifierMask{};
        mask.command = (flags & CGEventFlagMaskCommand) != 0;
        mask.shift = (flags & CGEventFlagMaskShift) != 0;
        mask.control = (flags & CGEventFlagMaskControl) != 0;
        mask.option = (flags & CGEventFlagMaskAlternate) != 0;
        return mask;
    }

    pub fn toCGEventFlags(self: ModifierMask) u64 {
        var flags: u64 = 0;
        if (self.command) {
            flags |= CGEventFlagMaskCommand;
        }
        if (self.shift) {
            flags |= CGEventFlagMaskShift;
        }
        if (self.control) {
            flags |= CGEventFlagMaskControl;
        }
        if (self.option) {
            flags |= CGEventFlagMaskAlternate;
        }
        return flags;
    }

    pub fn bitCount(self: ModifierMask) u8 {
        var count: u8 = 0;
        if (self.command) count += 1;
        if (self.shift) count += 1;
        if (self.control) count += 1;
        if (self.option) count += 1;
        return count;
    }

    pub fn eql(self: ModifierMask, other: ModifierMask) bool {
        return self.toCGEventFlags() == other.toCGEventFlags();
    }
};

// macOS <CoreGraphics/CGEventTypes.h> modifier bits. Shift/Control occupy
// bits 17/18; Alternate (Option) is bit 19 and Command is bit 20.
const CGEventFlagMaskShift: u64 = 1 << 17;
const CGEventFlagMaskControl: u64 = 1 << 18;
const CGEventFlagMaskAlternate: u64 = 1 << 19;
const CGEventFlagMaskCommand: u64 = 1 << 20;

comptime {
    std.debug.assert(CGEventFlagMaskShift == 0x00020000);
    std.debug.assert(CGEventFlagMaskControl == 0x00040000);
    std.debug.assert(CGEventFlagMaskAlternate == 0x00080000);
    std.debug.assert(CGEventFlagMaskCommand == 0x00100000);
    const masks = [_]u64{
        CGEventFlagMaskShift,
        CGEventFlagMaskControl,
        CGEventFlagMaskAlternate,
        CGEventFlagMaskCommand,
    };
    for (masks, 0..) |mask, index| {
        for (masks[index + 1 ..]) |other| {
            std.debug.assert(mask != other);
        }
    }
}

pub const KeyEvent = struct {
    keycode: i64,
    modifiers: ModifierMask,
    is_key_down: bool,
    character_utf8: [8]u8 = @splat(0),
    character_bytes_count: u8 = 0,

    pub fn characterSlice(self: *const KeyEvent) []const u8 {
        return self.character_utf8[0..self.character_bytes_count];
    }
};

pub const KeyMapping = struct {
    keycode: i64,
    modifiers: ModifierMask,

    pub const ParseError = error{
        EmptyMapping,
        UnknownModifier,
        UnknownKey,
        TrailingGarbage,
    };

    pub fn parse(text: []const u8) ParseError!KeyMapping {
        var value = text;
        if (value.len >= 3 and value[0] == '\'' and value[value.len - 1] == '\'') {
            value = value[1 .. value.len - 1];
        }
        if (value.len == 0) {
            return error.EmptyMapping;
        }

        // Key token: shortest suffix that maps to a key, matching Swift's
        // right-to-left pop loop.
        var key_suffix_len: usize = 0;
        var found_keycode: ?i64 = null;
        while (key_suffix_len < value.len) : (key_suffix_len += 1) {
            const suffix = value[value.len - 1 - key_suffix_len ..];
            if (keyByText(suffix)) |keycode| {
                found_keycode = keycode;
                break;
            }
        }
        const keycode = found_keycode orelse return error.UnknownKey;
        const prefix = value[0 .. value.len - 1 - key_suffix_len];

        // Modifier tokens: shortest suffixes of the remaining prefix that map
        // to modifiers, consumed right-to-left into the bitmask.
        var mask = ModifierMask{};
        var remaining = prefix;
        while (remaining.len > 0) {
            var modifier_suffix_len: usize = 0;
            var found_modifier: ?ModifierMask = null;
            while (modifier_suffix_len < remaining.len) : (modifier_suffix_len += 1) {
                const suffix = remaining[remaining.len - 1 - modifier_suffix_len ..];
                if (modifierByText(suffix)) |modifier| {
                    found_modifier = modifier;
                    break;
                }
            }
            const modifier = found_modifier orelse {
                if (looksLikeModifierSyntax(remaining)) {
                    return error.UnknownModifier;
                }
                return error.TrailingGarbage;
            };
            mask = maskWithModifier(mask, modifier) orelse return error.UnknownModifier;
            remaining = remaining[0 .. remaining.len - 1 - modifier_suffix_len];
        }

        return KeyMapping{ .keycode = keycode, .modifiers = mask };
    }

    pub fn matches(self: KeyMapping, event: KeyEvent) bool {
        if (event.keycode != self.keycode) {
            return false;
        }
        // All required modifiers must be present; extra bits (CapsLock, Fn,
        // non-coalesced flags) are ignored.
        const required = self.modifiers.toCGEventFlags();
        const present = event.modifiers.toCGEventFlags();
        return required & present == required;
    }

    pub fn matchScore(self: KeyMapping, event: KeyEvent) i32 {
        if (event.keycode != self.keycode) {
            return -1;
        }
        // Start from the number of known modifiers and subtract one per
        // mismatch so an exact match scores higher than a subset match.
        var score: i32 = 4;
        const required = self.modifiers.toCGEventFlags();
        const present = event.modifiers.toCGEventFlags();
        const cases = [_]struct { required_bit: u64, present_bit: u64 }{
            .{ .required_bit = CGEventFlagMaskShift, .present_bit = CGEventFlagMaskShift },
            .{ .required_bit = CGEventFlagMaskControl, .present_bit = CGEventFlagMaskControl },
            .{ .required_bit = CGEventFlagMaskCommand, .present_bit = CGEventFlagMaskCommand },
            .{ .required_bit = CGEventFlagMaskAlternate, .present_bit = CGEventFlagMaskAlternate },
        };
        for (cases) |case_item| {
            const requires_it = (required & case_item.required_bit) != 0;
            const has_it = (present & case_item.present_bit) != 0;
            if (requires_it != has_it) {
                score -= 1;
            }
        }
        return score;
    }

    pub fn isNonPrintable(self: KeyMapping) bool {
        return switch (self.keycode) {
            KeyCode.enter, KeyCode.esc, KeyCode.tab, KeyCode.backspace => true,
            else => false,
        };
    }

    pub fn eql(self: KeyMapping, other: KeyMapping) bool {
        return self.keycode == other.keycode and self.modifiers.eql(other.modifiers);
    }

    fn maskWithModifier(mask: ModifierMask, modifier: ModifierMask) ?ModifierMask {
        var result = mask;
        if (modifier.shift) {
            if (result.shift) return null;
            result.shift = true;
        } else if (modifier.control) {
            if (result.control) return null;
            result.control = true;
        } else if (modifier.command) {
            if (result.command) return null;
            result.command = true;
        } else if (modifier.option) {
            if (result.option) return null;
            result.option = true;
        } else {
            return null;
        }
        return result;
    }

    fn looksLikeModifierSyntax(text: []const u8) bool {
        return text.len > 0 and text[0] == '<';
    }
};

pub const KeyCode = struct {
    pub const a: i64 = 0;
    pub const s: i64 = 1;
    pub const d: i64 = 2;
    pub const f: i64 = 3;
    pub const h: i64 = 4;
    pub const g: i64 = 5;
    pub const z: i64 = 6;
    pub const x: i64 = 7;
    pub const c: i64 = 8;
    pub const v: i64 = 9;
    pub const b: i64 = 11;
    pub const q: i64 = 12;
    pub const w: i64 = 13;
    pub const e: i64 = 14;
    pub const r: i64 = 15;
    pub const y: i64 = 16;
    pub const t: i64 = 17;
    pub const one: i64 = 18;
    pub const two: i64 = 19;
    pub const three: i64 = 20;
    pub const four: i64 = 21;
    pub const six: i64 = 22;
    pub const five: i64 = 23;
    pub const equals: i64 = 24;
    pub const nine: i64 = 25;
    pub const seven: i64 = 26;
    pub const minus: i64 = 27;
    pub const eight: i64 = 28;
    pub const zero: i64 = 29;
    pub const rightBracket: i64 = 30;
    pub const o: i64 = 31;
    pub const u: i64 = 32;
    pub const leftBracket: i64 = 33;
    pub const i: i64 = 34;
    pub const p: i64 = 35;
    pub const enter: i64 = 36;
    pub const l: i64 = 37;
    pub const j: i64 = 38;
    pub const quote: i64 = 39;
    pub const k: i64 = 40;
    pub const semicolon: i64 = 41;
    pub const backslash: i64 = 42;
    pub const comma: i64 = 43;
    pub const slash: i64 = 44;
    pub const n: i64 = 45;
    pub const m: i64 = 46;
    pub const dot: i64 = 47;
    pub const tab: i64 = 48;
    pub const space: i64 = 49;
    pub const backTick: i64 = 50;
    pub const backspace: i64 = 51;
    pub const esc: i64 = 53;
    pub const caps: i64 = 57;
    pub const left: i64 = 123;
    pub const right: i64 = 124;
    pub const down: i64 = 125;
    pub const up: i64 = 126;
};

const KeyEntry = struct {
    text: []const u8,
    keycode: i64,
};

const ModifierEntry = struct {
    text: []const u8,
    modifier: ModifierMask,
};

// Mirrors `mappingToValue` in KeyMapping.swift; every entry verified against
// the Swift source.
const key_entries = [_]KeyEntry{
    .{ .text = "a", .keycode = KeyCode.a },
    .{ .text = "s", .keycode = KeyCode.s },
    .{ .text = "d", .keycode = KeyCode.d },
    .{ .text = "f", .keycode = KeyCode.f },
    .{ .text = "g", .keycode = KeyCode.g },
    .{ .text = "h", .keycode = KeyCode.h },
    .{ .text = "j", .keycode = KeyCode.j },
    .{ .text = "k", .keycode = KeyCode.k },
    .{ .text = "l", .keycode = KeyCode.l },
    .{ .text = ";", .keycode = KeyCode.semicolon },
    .{ .text = "'", .keycode = KeyCode.quote },
    .{ .text = "z", .keycode = KeyCode.z },
    .{ .text = "x", .keycode = KeyCode.x },
    .{ .text = "c", .keycode = KeyCode.c },
    .{ .text = "v", .keycode = KeyCode.v },
    .{ .text = "b", .keycode = KeyCode.b },
    .{ .text = "n", .keycode = KeyCode.n },
    .{ .text = "m", .keycode = KeyCode.m },
    .{ .text = ",", .keycode = KeyCode.comma },
    .{ .text = ".", .keycode = KeyCode.dot },
    .{ .text = "/", .keycode = KeyCode.slash },
    .{ .text = "q", .keycode = KeyCode.q },
    .{ .text = "w", .keycode = KeyCode.w },
    .{ .text = "e", .keycode = KeyCode.e },
    .{ .text = "r", .keycode = KeyCode.r },
    .{ .text = "t", .keycode = KeyCode.t },
    .{ .text = "y", .keycode = KeyCode.y },
    .{ .text = "u", .keycode = KeyCode.u },
    .{ .text = "i", .keycode = KeyCode.i },
    .{ .text = "o", .keycode = KeyCode.o },
    .{ .text = "p", .keycode = KeyCode.p },
    .{ .text = "1", .keycode = KeyCode.one },
    .{ .text = "2", .keycode = KeyCode.two },
    .{ .text = "3", .keycode = KeyCode.three },
    .{ .text = "4", .keycode = KeyCode.four },
    .{ .text = "5", .keycode = KeyCode.five },
    .{ .text = "6", .keycode = KeyCode.six },
    .{ .text = "7", .keycode = KeyCode.seven },
    .{ .text = "8", .keycode = KeyCode.eight },
    .{ .text = "9", .keycode = KeyCode.nine },
    .{ .text = "0", .keycode = KeyCode.zero },
    .{ .text = "-", .keycode = KeyCode.minus },
    .{ .text = "=", .keycode = KeyCode.equals },
    .{ .text = "[", .keycode = KeyCode.leftBracket },
    .{ .text = "]", .keycode = KeyCode.rightBracket },
    .{ .text = "\\", .keycode = KeyCode.backslash },
    .{ .text = "`", .keycode = KeyCode.backTick },
    .{ .text = "<Left>", .keycode = KeyCode.left },
    .{ .text = "<Right>", .keycode = KeyCode.right },
    .{ .text = "<Down>", .keycode = KeyCode.down },
    .{ .text = "<Up>", .keycode = KeyCode.up },
    .{ .text = "<Space>", .keycode = KeyCode.space },
    .{ .text = "<Caps>", .keycode = KeyCode.caps },
    .{ .text = "<Tab>", .keycode = KeyCode.tab },
    .{ .text = "<BS>", .keycode = KeyCode.backspace },
    .{ .text = "<Esc>", .keycode = KeyCode.esc },
    .{ .text = "<CR>", .keycode = KeyCode.enter },
};

const modifier_entries = [_]ModifierEntry{
    .{ .text = "<S>", .modifier = .{ .shift = true } },
    .{ .text = "<C>", .modifier = .{ .control = true } },
    .{ .text = "<M>", .modifier = .{ .option = true } },
    .{ .text = "<A>", .modifier = .{ .option = true } },
    .{ .text = "<D>", .modifier = .{ .command = true } },
};

fn keyByText(text: []const u8) ?i64 {
    for (key_entries) |entry| {
        if (std.mem.eql(u8, entry.text, text)) {
            return entry.keycode;
        }
    }
    return null;
}

fn modifierByText(text: []const u8) ?ModifierMask {
    for (modifier_entries) |entry| {
        if (std.mem.eql(u8, entry.text, text)) {
            return entry.modifier;
        }
    }
    return null;
}
