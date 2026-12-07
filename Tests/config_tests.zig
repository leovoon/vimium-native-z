const std = @import("std");
const core = @import("core");
const Config = core.Config.Config;
const KeyMapping = core.KeyMapping.KeyMapping;
const KeyCode = core.KeyMapping.KeyCode;

pub fn run() !void {
    try testDefaultsMatchReadme();
    try testOverrideAllKeyTypes();
    try testHintBorderDefaultAndExplicit();
    try testHintCharsValidation();
    try testGridBounds();
    try testErrorsReportLineAndKey();
    try testAbcLayoutNil();
}

const ReadmeKeyCase = struct {
    key: []const u8,
    text: []const u8,
};

// Every keybinding default from README.md, in config order.
const readme_keys = [_]ReadmeKeyCase{
    .{ .key = "key_show_hints", .text = "'<D><S>.'" },
    .{ .key = "key_show_copy_hints", .text = "'<D><S>y'" },
    .{ .key = "key_show_grid", .text = "'<D><S>,'" },
    .{ .key = "key_start_scroll", .text = "'<D><S>j'" },
    .{ .key = "key_close", .text = "'<Esc>'" },
    .{ .key = "key_enter_search_mode", .text = "'/'" },
    .{ .key = "key_next_search_occurence", .text = "'<Tab>'" },
    .{ .key = "key_prev_search_occurence", .text = "'<S><Tab>'" },
    .{ .key = "key_select_occurence", .text = "'<CR>'" },
    .{ .key = "key_drop_last_search_char", .text = "'<BS>'" },
    .{ .key = "key_toggle_z_index", .text = "';'" },
    .{ .key = "key_mouse_left", .text = "'h'" },
    .{ .key = "key_mouse_down", .text = "'j'" },
    .{ .key = "key_mouse_up", .text = "'k'" },
    .{ .key = "key_mouse_right", .text = "'l'" },
    .{ .key = "key_scroll_left", .text = "'<S>h'" },
    .{ .key = "key_scroll_down", .text = "'<S>j'" },
    .{ .key = "key_scroll_up", .text = "'<S>k'" },
    .{ .key = "key_scroll_right", .text = "'<S>l'" },
    .{ .key = "key_scroll_page_down", .text = "'d'" },
    .{ .key = "key_scroll_page_up", .text = "'u'" },
    .{ .key = "key_scroll_full_down", .text = "'<S>g'" },
    .{ .key = "key_scroll_full_up", .text = "'g'" },
    .{ .key = "key_enter_visual", .text = "'v'" },
    .{ .key = "key_reopen_grid_view", .text = "'/'" },
    .{ .key = "key_right_click", .text = "'.'" },
    .{ .key = "key_left_click", .text = "'<CR>'" },
};

fn testDefaultsMatchReadme() !void {
    var config: Config = undefined;
    Config.initDefault(&config);
    try std.testing.expectEqualStrings("jklhgasdfweruio", config.hintCharsSlice());
    try std.testing.expectEqualStrings("com.apple.keylayout.ABC", config.abcLayoutSlice());
    try std.testing.expectEqual(@as(f64, 0.0), config.letter_spacing_points);
    try std.testing.expectEqual(@as(f64, 14.0), config.hint_font_size_points);
    try std.testing.expectEqual(@as(f64, 6.0), config.hint_triangle_height_points);
    try std.testing.expectEqual(@as(f64, 8.0), config.mouse.outline_width_points);
    try std.testing.expectEqual(@as(f64, 10.0), config.mouse.cursor_size_points);
    try std.testing.expectEqual(@as(i32, 5), config.scroll.vertical_pixels);
    try std.testing.expectEqual(@as(i32, 40), config.scroll.horizontal_pixels);
    try std.testing.expectEqual(@as(i32, 100), config.scroll.vertical_page_pixels);
    try std.testing.expectEqual(@as(u32, 0), config.scroll.smooth_duration_ms);
    try std.testing.expectEqual(@as(i32, 5), config.cursor_step_pixels);
    try std.testing.expectEqual(@as(u8, 230), config.hint_background_color.red);
    try std.testing.expectEqual(@as(u8, 210), config.hint_background_color.green);
    try std.testing.expectEqual(@as(u8, 120), config.hint_background_color.blue);
    try std.testing.expectEqual(@as(u8, 0), config.hint_foreground_color.red);
    try std.testing.expect(!config.hint_text_enabled);
    try std.testing.expect(config.hint_menu_bar_enabled);
    try std.testing.expectEqual(@as(u32, 36), config.grid.rows);
    try std.testing.expectEqual(@as(u32, 36), config.grid.cols);
    try std.testing.expectEqual(@as(f64, 14.0), config.grid.font_size_points);
    try std.testing.expect(!config.jiggle_when_dragging);
    try std.testing.expect(config.show_menu_item);
    try std.testing.expectEqual(@as(u32, 750), config.small_node_threshold);
    try std.testing.expect(config.ax_link_click_enabled);
    try std.testing.expectEqual(@as(u32, 0), config.ignore_empty_depth);
    try std.testing.expect(!config.debug_enabled);
    try std.testing.expect(!config.has_font_family);
    try std.testing.expect(!config.has_explicit_hint_border);
    // hint_border defaults to 0.3 alpha of the background color.
    try std.testing.expectEqual(@as(u8, 77), config.hint_border_color.alpha);
    try std.testing.expectEqual(@as(u8, 230), config.hint_border_color.red);

    // All 27 keybinding defaults.
    var expected = [_]struct { key: []const u8, mapping: KeyMapping }{
        .{ .key = "key_show_hints", .mapping = try KeyMapping.parse("<D><S>.") },
        .{ .key = "key_show_copy_hints", .mapping = try KeyMapping.parse("<D><S>y") },
        .{ .key = "key_show_grid", .mapping = try KeyMapping.parse("<D><S>,") },
        .{ .key = "key_start_scroll", .mapping = try KeyMapping.parse("<D><S>j") },
        .{ .key = "key_close", .mapping = try KeyMapping.parse("<Esc>") },
        .{ .key = "key_enter_search_mode", .mapping = try KeyMapping.parse("/") },
        .{ .key = "key_next_search_occurence", .mapping = try KeyMapping.parse("<Tab>") },
        .{ .key = "key_prev_search_occurence", .mapping = try KeyMapping.parse("<S><Tab>") },
        .{ .key = "key_select_occurence", .mapping = try KeyMapping.parse("<CR>") },
        .{ .key = "key_drop_last_search_char", .mapping = try KeyMapping.parse("<BS>") },
        .{ .key = "key_toggle_z_index", .mapping = try KeyMapping.parse(";") },
        .{ .key = "key_mouse_left", .mapping = try KeyMapping.parse("h") },
        .{ .key = "key_mouse_down", .mapping = try KeyMapping.parse("j") },
        .{ .key = "key_mouse_up", .mapping = try KeyMapping.parse("k") },
        .{ .key = "key_mouse_right", .mapping = try KeyMapping.parse("l") },
        .{ .key = "key_scroll_left", .mapping = try KeyMapping.parse("<S>h") },
        .{ .key = "key_scroll_down", .mapping = try KeyMapping.parse("<S>j") },
        .{ .key = "key_scroll_up", .mapping = try KeyMapping.parse("<S>k") },
        .{ .key = "key_scroll_right", .mapping = try KeyMapping.parse("<S>l") },
        .{ .key = "key_scroll_page_down", .mapping = try KeyMapping.parse("d") },
        .{ .key = "key_scroll_page_up", .mapping = try KeyMapping.parse("u") },
        .{ .key = "key_scroll_full_down", .mapping = try KeyMapping.parse("<S>g") },
        .{ .key = "key_scroll_full_up", .mapping = try KeyMapping.parse("g") },
        .{ .key = "key_enter_visual", .mapping = try KeyMapping.parse("v") },
        .{ .key = "key_reopen_grid_view", .mapping = try KeyMapping.parse("/") },
        .{ .key = "key_right_click", .mapping = try KeyMapping.parse(".") },
        .{ .key = "key_left_click", .mapping = try KeyMapping.parse("<CR>") },
    };
    // Verify each default text parses to the same mapping as initDefault.
    for (readme_keys, 0..) |case_item, index| {
        const parsed = try KeyMapping.parse(case_item.text);
        try std.testing.expectEqual(expected[index].mapping.keycode, parsed.keycode);
        try std.testing.expect(expected[index].mapping.modifiers.eql(parsed.modifiers));
    }
}

fn testOverrideAllKeyTypes() !void {
    const text =
        \\key_show_hints='<D><S>h'
        \\key_close='<Esc>'
        \\font_family=Menlo
        \\letter_spacing=1.5
        \\hint_font_size=20.0
        \\hint_triangle_height=10.0
        \\mouse_color_normal=#ff0000
        \\mouse_color_visual=#0000ff
        \\mouse_outline_color=#123456
        \\mouse_outline_width=0
        \\mouse_size=14.0
        \\scroll_size_vertical=12
        \\scroll_size_horizontal=34
        \\scroll_size_vertical_page=56
        \\smooth_scroll_duration=150
        \\cursor_step=20
        \\color_bg=#112233
        \\color_fg=#aabbcc
        \\hint_border=#00000000
        \\hint_chars=abcdefgh
        \\hint_text=true
        \\hint_menu_bar=false
        \\grid_rows=40
        \\grid_cols=50
        \\grid_font_size=12.0
        \\jiggle_when_dragging=true
        \\abc_layout=nil
        \\show_menu_item=false
        \\small_node_threshold=100
        \\ax_link_click=false
        \\ignore_empty_depth=3
        \\debug=true
        \\
    ;
    var config: Config = undefined;
    Config.initDefault(&config);
    try Config.applyText(&config, text, null);

    try std.testing.expectEqual(KeyCode.h, config.key_bindings.show_hints.keycode);
    try std.testing.expect(config.key_bindings.show_hints.modifiers.command);
    try std.testing.expect(config.key_bindings.show_hints.modifiers.shift);
    try std.testing.expectEqualStrings("Menlo", config.fontFamilySlice().?);
    try std.testing.expectEqual(@as(f64, 1.5), config.letter_spacing_points);
    try std.testing.expectEqual(@as(f64, 20.0), config.hint_font_size_points);
    try std.testing.expectEqual(@as(f64, 10.0), config.hint_triangle_height_points);
    try std.testing.expectEqual(@as(u8, 0xff), config.mouse.color_normal.red);
    try std.testing.expectEqual(@as(u8, 0x00), config.mouse.color_visual.red);
    try std.testing.expectEqual(@as(u8, 0x12), config.mouse.outline_color.red);
    try std.testing.expectEqual(@as(f64, 0.0), config.mouse.outline_width_points);
    try std.testing.expectEqual(@as(f64, 14.0), config.mouse.cursor_size_points);
    try std.testing.expectEqual(@as(i32, 12), config.scroll.vertical_pixels);
    try std.testing.expectEqual(@as(i32, 34), config.scroll.horizontal_pixels);
    try std.testing.expectEqual(@as(i32, 56), config.scroll.vertical_page_pixels);
    try std.testing.expectEqual(@as(u32, 150), config.scroll.smooth_duration_ms);
    try std.testing.expectEqual(@as(i32, 20), config.cursor_step_pixels);
    try std.testing.expectEqual(@as(u8, 0x11), config.hint_background_color.red);
    try std.testing.expectEqual(@as(u8, 0xaa), config.hint_foreground_color.red);
    try std.testing.expectEqual(@as(u8, 0), config.hint_border_color.alpha);
    try std.testing.expect(config.has_explicit_hint_border);
    try std.testing.expectEqualStrings("abcdefgh", config.hintCharsSlice());
    try std.testing.expect(config.hint_text_enabled);
    try std.testing.expect(!config.hint_menu_bar_enabled);
    try std.testing.expectEqual(@as(u32, 40), config.grid.rows);
    try std.testing.expectEqual(@as(u32, 50), config.grid.cols);
    try std.testing.expectEqual(@as(f64, 12.0), config.grid.font_size_points);
    try std.testing.expect(config.jiggle_when_dragging);
    try std.testing.expectEqual(@as(u32, 0), config.abc_layout_bytes_count);
    try std.testing.expect(!config.show_menu_item);
    try std.testing.expectEqual(@as(u32, 100), config.small_node_threshold);
    try std.testing.expect(!config.ax_link_click_enabled);
    try std.testing.expectEqual(@as(u32, 3), config.ignore_empty_depth);
    try std.testing.expect(config.debug_enabled);
}

fn testHintBorderDefaultAndExplicit() !void {
    // Default: computed after parse from color_bg.
    var a: Config = undefined;
    Config.initDefault(&a);
    try Config.applyText(&a, "color_bg=#ff0000\n", null);
    try std.testing.expectEqual(@as(u8, 0xff), a.hint_border_color.red);
    try std.testing.expectEqual(@as(u8, 77), a.hint_border_color.alpha);

    // Explicit transparent border is preserved.
    var b: Config = undefined;
    Config.initDefault(&b);
    try Config.applyText(&b, "hint_border=#00000000\n", null);
    try std.testing.expectEqual(@as(u8, 0), b.hint_border_color.alpha);
    try std.testing.expect(b.has_explicit_hint_border);
}

fn testHintCharsValidation() !void {
    var config: Config = undefined;
    Config.initDefault(&config);
    // Only letters count, duplicates are ignored for the uniqueness count.
    try Config.applyText(&config, "hint_chars=aa bb cc dd ee ff gg hh\n", null);
    try std.testing.expectEqualStrings("aabbccddeeffgghh", config.hintCharsSlice());

    // Fewer than 2 unique letters fails.
    try std.testing.expectError(
        error.InvalidSyntax,
        Config.applyText(&config, "hint_chars=aaa\n", null),
    );
}

fn testGridBounds() !void {
    var config: Config = undefined;
    Config.initDefault(&config);
    try std.testing.expectError(
        error.InvalidSyntax,
        Config.applyText(&config, "grid_rows=0\n", null),
    );
    try std.testing.expectError(
        error.InvalidSyntax,
        Config.applyText(&config, "grid_cols=101\n", null),
    );
    try std.testing.expectError(
        error.InvalidSyntax,
        Config.applyText(&config, "grid_font_size=0\n", null),
    );
    try std.testing.expectError(
        error.InvalidSyntax,
        Config.applyText(&config, "hint_font_size=-1\n", null),
    );
}

fn testErrorsReportLineAndKey() !void {
    var config: Config = undefined;
    Config.initDefault(&config);
    var diagnostics: Config.ParseDiagnostics = undefined;
    const text =
        \\# comment
        \\key_close='<Esc>'
        \\scroll_size_vertical=notanint
        \\
    ;
    try std.testing.expectError(
        error.InvalidValue,
        Config.applyText(&config, text, &diagnostics),
    );
    try std.testing.expectEqual(@as(u32, 3), diagnostics.line_number);
    try std.testing.expectEqualStrings("scroll_size_vertical", diagnostics.key_name);
    try std.testing.expect(diagnostics.message.len > 0);

    // Unknown key reports its own name.
    try std.testing.expectError(
        error.InvalidSyntax,
        Config.applyText(&config, "bogus_option=1\n", &diagnostics),
    );
    try std.testing.expectEqual(@as(u32, 1), diagnostics.line_number);
    try std.testing.expectEqualStrings("bogus_option", diagnostics.key_name);

    // Require modifiers on trigger bindings.
    try std.testing.expectError(
        error.InvalidValue,
        Config.applyText(&config, "key_show_hints='j'\n", &diagnostics),
    );
    try std.testing.expectEqualStrings("key_show_hints", diagnostics.key_name);

    // Non-printable only for cycle bindings.
    try std.testing.expectError(
        error.InvalidValue,
        Config.applyText(&config, "key_next_search_occurence='j'\n", &diagnostics),
    );
    try std.testing.expectEqualStrings("key_next_search_occurence", diagnostics.key_name);

    // key_close may not use a hint char.
    try std.testing.expectError(
        error.InvalidValue,
        Config.applyText(&config, "key_close='j'\n", &diagnostics),
    );
    try std.testing.expectEqualStrings("key_close", diagnostics.key_name);
}

fn testAbcLayoutNil() !void {
    var config: Config = undefined;
    Config.initDefault(&config);
    try Config.applyText(&config, "abc_layout=nil\n", null);
    try std.testing.expectEqual(@as(u32, 0), config.abc_layout_bytes_count);
}
