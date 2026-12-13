//! Contrast rules for the generated xterm-256 team marks.
const std = @import("std");

pub fn xtermRgb(idx: u8) [3]u16 {
    if (idx >= 232) {
        const v: u16 = 8 + 10 * @as(u16, idx - 232);
        return .{ v, v, v };
    }
    if (idx >= 16) {
        const levels = [_]u16{ 0, 95, 135, 175, 215, 255 };
        const k: usize = idx - 16;
        return .{ levels[k / 36], levels[(k / 6) % 6], levels[k % 6] };
    }
    return .{ 0, 0, 0 };
}

fn luma(idx: u8) u32 {
    const rgb = xtermRgb(idx);
    return 2126 * @as(u32, rgb[0]) + 7152 * @as(u32, rgb[1]) + 722 * @as(u32, rgb[2]);
}

pub fn isLightXterm(idx: u8) bool {
    return luma(idx) > 2000000;
}

pub fn isDarkXterm(idx: u8) bool {
    return luma(idx) < 480000;
}

/// Parse `ESC[38;5;Nm` into N. Null for resets and anything else.
pub fn parseXtermIndex(seq: []const u8) ?u8 {
    const prefix = "\x1b[38;5;";
    if (seq.len <= prefix.len or !std.mem.startsWith(u8, seq, prefix)) return null;
    if (seq[seq.len - 1] != 'm') return null;
    const digits = seq[prefix.len .. seq.len - 1];
    if (digits.len == 0 or digits.len > 3) return null;
    var n: u16 = 0;
    for (digits) |c| {
        if (c < '0' or c > '9') return null;
        n = n * 10 + (c - '0');
    }
    if (n > 255) return null;
    return @intCast(n);
}

/// Keep the terminal foreground for near-black ink on dark backgrounds.
/// Only called on embedded marks, never on a provider's text.
pub fn writeContrastLine(w: *std.Io.Writer, line: []const u8) !void {
    var rest = line;
    while (std.mem.indexOf(u8, rest, "\x1b[")) |start| {
        try w.writeAll(rest[0..start]);
        const end = std.mem.indexOfScalarPos(u8, rest, start + 2, 'm') orelse return;
        const seq = rest[start .. end + 1];
        const idx = parseXtermIndex(seq);
        if (idx == null or !isDarkXterm(idx.?)) try w.writeAll(seq);
        rest = rest[end + 1 ..];
    }
    try w.writeAll(rest);
}
