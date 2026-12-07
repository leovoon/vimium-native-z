const std = @import("std");
const core = @import("core");
const KeyMapping = core.KeyMapping.KeyMapping;
const KeyEvent = core.KeyMapping.KeyEvent;
const ModifierMask = core.KeyMapping.ModifierMask;
const KeyCode = core.KeyMapping.KeyCode;

pub fn run() !void {
    try testParseDefaults();
    try testParseModifiers();
    try testParseErrors();
    try testMatches();
    try testMatchScore();
    try testIsNonPrintable();
    try testEquality();
    try testCGEventFlagBitmasks();
    try testHardwareTriggerCombinations();
    try testMatchScoreBindingPrecedence();
}

const ParseCase = struct {
    text: []const u8,
    keycode: i64,
    command: bool,
    shift: bool,
    control: bool,
    option: bool,
};

const parse_cases = [_]ParseCase{
    .{ .text = ".", .keycode = KeyCode.dot, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<D><S>.", .keycode = KeyCode.dot, .command = true, .shift = true, .control = false, .option = false },
    .{ .text = "'<D><S>.'", .keycode = KeyCode.dot, .command = true, .shift = true, .control = false, .option = false },
    .{ .text = "<D><S>y", .keycode = KeyCode.y, .command = true, .shift = true, .control = false, .option = false },
    .{ .text = "<D><S>,", .keycode = KeyCode.comma, .command = true, .shift = true, .control = false, .option = false },
    .{ .text = "<D><S>j", .keycode = KeyCode.j, .command = true, .shift = true, .control = false, .option = false },
    .{ .text = "<Esc>", .keycode = KeyCode.esc, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "/", .keycode = KeyCode.slash, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<Tab>", .keycode = KeyCode.tab, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<S><Tab>", .keycode = KeyCode.tab, .command = false, .shift = true, .control = false, .option = false },
    .{ .text = "<CR>", .keycode = KeyCode.enter, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<BS>", .keycode = KeyCode.backspace, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = ";", .keycode = KeyCode.semicolon, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "h", .keycode = KeyCode.h, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<S>h", .keycode = KeyCode.h, .command = false, .shift = true, .control = false, .option = false },
    .{ .text = "d", .keycode = KeyCode.d, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "u", .keycode = KeyCode.u, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "g", .keycode = KeyCode.g, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<S>g", .keycode = KeyCode.g, .command = false, .shift = true, .control = false, .option = false },
    .{ .text = "v", .keycode = KeyCode.v, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<C>a", .keycode = KeyCode.a, .command = false, .shift = false, .control = true, .option = false },
    .{ .text = "<M>x", .keycode = KeyCode.x, .command = false, .shift = false, .control = false, .option = true },
    .{ .text = "<A>z", .keycode = KeyCode.z, .command = false, .shift = false, .control = false, .option = true },
    .{ .text = "<D>1", .keycode = KeyCode.one, .command = true, .shift = false, .control = false, .option = false },
    .{ .text = "<Left>", .keycode = KeyCode.left, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<Space>", .keycode = KeyCode.space, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<Up>", .keycode = KeyCode.up, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "<Caps>", .keycode = KeyCode.caps, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "'", .keycode = KeyCode.quote, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "-", .keycode = KeyCode.minus, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "=", .keycode = KeyCode.equals, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "[", .keycode = KeyCode.leftBracket, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "]", .keycode = KeyCode.rightBracket, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "\\", .keycode = KeyCode.backslash, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "`", .keycode = KeyCode.backTick, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "0", .keycode = KeyCode.zero, .command = false, .shift = false, .control = false, .option = false },
    .{ .text = "9", .keycode = KeyCode.nine, .command = false, .shift = false, .control = false, .option = false },
};

fn testParseDefaults() !void {
    for (parse_cases) |case_item| {
        const mapping = try KeyMapping.parse(case_item.text);
        try std.testing.expectEqual(case_item.keycode, mapping.keycode);
        try std.testing.expectEqual(case_item.command, mapping.modifiers.command);
        try std.testing.expectEqual(case_item.shift, mapping.modifiers.shift);
        try std.testing.expectEqual(case_item.control, mapping.modifiers.control);
        try std.testing.expectEqual(case_item.option, mapping.modifiers.option);
    }
}

fn testParseModifiers() !void {
    const mapping = try KeyMapping.parse("<D><S><C><M>.");
    try std.testing.expect(mapping.modifiers.command);
    try std.testing.expect(mapping.modifiers.shift);
    try std.testing.expect(mapping.modifiers.control);
    try std.testing.expect(mapping.modifiers.option);
    try std.testing.expectEqual(@as(u8, 4), mapping.modifiers.bitCount());
}

fn testParseErrors() !void {
    try std.testing.expectError(error.EmptyMapping, KeyMapping.parse(""));
    try std.testing.expectError(error.UnknownKey, KeyMapping.parse("!"));
    try std.testing.expectError(error.UnknownKey, KeyMapping.parse("~"));
    try std.testing.expectError(error.UnknownModifier, KeyMapping.parse("<Fn>j"));
    try std.testing.expectError(error.UnknownModifier, KeyMapping.parse("<L>j"));
    try std.testing.expectError(error.TrailingGarbage, KeyMapping.parse("zz"));
    try std.testing.expectError(error.UnknownModifier, KeyMapping.parse("<S>zz"));
}

fn eventWith(keycode: i64, modifiers: ModifierMask) KeyEvent {
    return .{
        .keycode = keycode,
        .modifiers = modifiers,
        .is_key_down = true,
    };
}

fn testMatches() !void {
    const j_shift = try KeyMapping.parse("<S>j");
    const j_plain = try KeyMapping.parse("j");
    const dot_cmd_shift = try KeyMapping.parse("<D><S>.");

    try std.testing.expect(j_shift.matches(eventWith(KeyCode.j, .{ .shift = true })));
    try std.testing.expect(!j_shift.matches(eventWith(KeyCode.j, .{})));
    try std.testing.expect(!j_shift.matches(eventWith(KeyCode.k, .{ .shift = true })));
    try std.testing.expect(j_plain.matches(eventWith(KeyCode.j, .{})));
    // Extra modifier bits on the event are ignored.
    try std.testing.expect(j_shift.matches(eventWith(KeyCode.j, .{ .shift = true, .control = true })));
    try std.testing.expect(dot_cmd_shift.matches(eventWith(KeyCode.dot, .{ .command = true, .shift = true })));
    try std.testing.expect(!dot_cmd_shift.matches(eventWith(KeyCode.dot, .{ .command = true })));
}

fn testMatchScore() !void {
    const j_shift = try KeyMapping.parse("<S>j");
    const j_plain = try KeyMapping.parse("j");
    const tab_shift = try KeyMapping.parse("<S><Tab>");
    const tab_plain = try KeyMapping.parse("<Tab>");

    try std.testing.expectEqual(@as(i32, -1), j_shift.matchScore(eventWith(KeyCode.k, .{ .shift = true })));
    // Exact match scores higher than subset match.
    const shift_score = j_shift.matchScore(eventWith(KeyCode.j, .{ .shift = true }));
    const subset_score = j_plain.matchScore(eventWith(KeyCode.j, .{ .shift = true }));
    try std.testing.expect(shift_score > subset_score);
    try std.testing.expect(shift_score > 0);
    try std.testing.expectEqual(@as(i32, 4), shift_score);
    try std.testing.expectEqual(@as(i32, 3), subset_score);
    try std.testing.expect(tab_shift.matchScore(eventWith(KeyCode.tab, .{ .shift = true })) >
        tab_plain.matchScore(eventWith(KeyCode.tab, .{ .shift = true })));
}

fn testIsNonPrintable() !void {
    try std.testing.expect((try KeyMapping.parse("<Esc>")).isNonPrintable());
    try std.testing.expect((try KeyMapping.parse("<Tab>")).isNonPrintable());
    try std.testing.expect((try KeyMapping.parse("<CR>")).isNonPrintable());
    try std.testing.expect((try KeyMapping.parse("<BS>")).isNonPrintable());
    try std.testing.expect(!(try KeyMapping.parse("j")).isNonPrintable());
    try std.testing.expect(!(try KeyMapping.parse("<D><S>.")).isNonPrintable());
}

fn testEquality() !void {
    const a = try KeyMapping.parse("<S>j");
    const b = try KeyMapping.parse("<S>j");
    const c = try KeyMapping.parse("j");
    const d = try KeyMapping.parse("<C>j");
    try std.testing.expect(a.eql(b));
    try std.testing.expect(!a.eql(c));
    try std.testing.expect(!a.eql(d));
}

// Exact macOS CGEventFlags bits: Shift 17, Control 18, Alternate 19,
// Command 20.
fn testCGEventFlagBitmasks() !void {
    const shift = ModifierMask.fromCGEventFlags(0x00020000);
    try std.testing.expect(shift.shift);
    try std.testing.expect(!shift.control);
    try std.testing.expect(!shift.option);
    try std.testing.expect(!shift.command);
    try std.testing.expectEqual(@as(u64, 0x00020000), shift.toCGEventFlags());

    const control = ModifierMask.fromCGEventFlags(0x00040000);
    try std.testing.expect(control.control);
    try std.testing.expect(!control.shift);
    try std.testing.expect(!control.option);
    try std.testing.expect(!control.command);
    try std.testing.expectEqual(@as(u64, 0x00040000), control.toCGEventFlags());

    const option = ModifierMask.fromCGEventFlags(0x00080000);
    try std.testing.expect(option.option);
    try std.testing.expect(!option.shift);
    try std.testing.expect(!option.control);
    try std.testing.expect(!option.command);
    try std.testing.expectEqual(@as(u64, 0x00080000), option.toCGEventFlags());

    const command = ModifierMask.fromCGEventFlags(0x00100000);
    try std.testing.expect(command.command);
    try std.testing.expect(!command.shift);
    try std.testing.expect(!command.control);
    try std.testing.expect(!command.option);
    try std.testing.expectEqual(@as(u64, 0x00100000), command.toCGEventFlags());
}

// Real hardware includes the NonCoalesced bit (0x100), which must be ignored.
fn testHardwareTriggerCombinations() !void {
    const cmd_shift_dot = try KeyMapping.parse("<D><S>.");
    const opt_shift_dot = try KeyMapping.parse("<A><S>.");

    const cmd_shift_event = eventWith(
        KeyCode.dot,
        ModifierMask.fromCGEventFlags(0x00120100),
    );
    try std.testing.expect(cmd_shift_event.modifiers.command);
    try std.testing.expect(cmd_shift_event.modifiers.shift);
    try std.testing.expect(!cmd_shift_event.modifiers.option);
    try std.testing.expect(cmd_shift_dot.matches(cmd_shift_event));
    try std.testing.expect(!opt_shift_dot.matches(cmd_shift_event));

    const opt_shift_event = eventWith(
        KeyCode.dot,
        ModifierMask.fromCGEventFlags(0x000a0100),
    );
    try std.testing.expect(opt_shift_event.modifiers.option);
    try std.testing.expect(opt_shift_event.modifiers.shift);
    try std.testing.expect(!opt_shift_event.modifiers.command);
    try std.testing.expect(opt_shift_dot.matches(opt_shift_event));
    try std.testing.expect(!cmd_shift_dot.matches(opt_shift_event));
}

// Best-score resolution must let the more specific binding win.
fn testMatchScoreBindingPrecedence() !void {
    const shift_j = eventWith(KeyCode.j, .{ .shift = true });
    try std.testing.expect(
        (try KeyMapping.parse("<S>j")).matchScore(shift_j) >
            (try KeyMapping.parse("j")).matchScore(shift_j),
    );

    const shift_g = eventWith(KeyCode.g, .{ .shift = true });
    try std.testing.expect(
        (try KeyMapping.parse("<S>g")).matchScore(shift_g) >
            (try KeyMapping.parse("g")).matchScore(shift_g),
    );

    const shift_tab = eventWith(KeyCode.tab, .{ .shift = true });
    try std.testing.expect(
        (try KeyMapping.parse("<S><Tab>")).matchScore(shift_tab) >
            (try KeyMapping.parse("<Tab>")).matchScore(shift_tab),
    );
}
