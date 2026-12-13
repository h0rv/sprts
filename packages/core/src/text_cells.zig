//! Terminal cell widths, fitting and sanitization for plain text.

const std = @import("std");

/// Terminal cells for one code point: 0 for combining marks, 2 for
/// East-Asian wide (musl/mk_wcwidth table), 1 for everything else.
/// Controls are 1: they render as one blank cell (see `writeSanitized`).
pub fn cellWidth(cp: u21) usize {
    if (isCombining(cp)) return 0;
    if (isWide(cp)) return 2;
    return 1;
}

fn isCombining(cp: u21) bool {
    return (cp >= 0x0300 and cp <= 0x036F) or
        (cp >= 0x0483 and cp <= 0x0489) or
        (cp >= 0x0591 and cp <= 0x05BD) or
        cp == 0x05BF or
        (cp >= 0x05C1 and cp <= 0x05C2) or
        (cp >= 0x05C4 and cp <= 0x05C5) or
        cp == 0x05C7 or
        (cp >= 0x0610 and cp <= 0x061A) or
        (cp >= 0x064B and cp <= 0x065F) or
        cp == 0x0670 or
        (cp >= 0x06D6 and cp <= 0x06DC) or
        (cp >= 0x06DF and cp <= 0x06E4) or
        (cp >= 0x06E7 and cp <= 0x06E8) or
        (cp >= 0x06EA and cp <= 0x06ED) or
        cp == 0x0711 or
        (cp >= 0x0730 and cp <= 0x074A) or
        (cp >= 0x07A6 and cp <= 0x07B0) or
        (cp >= 0x0900 and cp <= 0x0903) or
        (cp >= 0x093A and cp <= 0x094F) or
        (cp >= 0x0951 and cp <= 0x0957) or
        (cp >= 0x0962 and cp <= 0x0963) or
        (cp >= 0x1AB0 and cp <= 0x1AFF) or
        (cp >= 0x1DC0 and cp <= 0x1DFF) or
        (cp >= 0x20D0 and cp <= 0x20FF) or
        (cp >= 0xFE20 and cp <= 0xFE2F);
}

fn isWide(cp: u21) bool {
    return (cp >= 0x1100 and cp <= 0x115F) or
        cp == 0x231A or cp == 0x231B or
        cp == 0x2329 or cp == 0x232A or
        (cp >= 0x23E9 and cp <= 0x23EC) or
        cp == 0x23F0 or cp == 0x23F3 or
        cp == 0x25FD or cp == 0x25FE or
        cp == 0x2614 or cp == 0x2615 or
        (cp >= 0x2648 and cp <= 0x2653) or
        cp == 0x267F or cp == 0x2693 or cp == 0x26A1 or
        cp == 0x26AA or cp == 0x26AB or
        cp == 0x26BD or cp == 0x26BE or
        cp == 0x26C4 or cp == 0x26C5 or
        cp == 0x26CE or cp == 0x26D4 or cp == 0x26EA or
        cp == 0x26F2 or cp == 0x26F3 or
        cp == 0x26F5 or cp == 0x26FA or cp == 0x26FD or
        cp == 0x2705 or cp == 0x270A or cp == 0x270B or
        cp == 0x2728 or cp == 0x274C or cp == 0x274E or
        (cp >= 0x2753 and cp <= 0x2755) or
        cp == 0x2757 or
        (cp >= 0x2795 and cp <= 0x2797) or
        cp == 0x27B0 or cp == 0x27BF or
        cp == 0x2B1B or cp == 0x2B1C or
        cp == 0x2B50 or cp == 0x2B55 or
        (cp >= 0x2E80 and cp <= 0xA4CF and cp != 0x303F) or
        (cp >= 0xAC00 and cp <= 0xD7A3) or
        (cp >= 0xF900 and cp <= 0xFAFF) or
        (cp >= 0xFE10 and cp <= 0xFE19) or
        (cp >= 0xFE30 and cp <= 0xFE4F) or
        (cp >= 0xFF00 and cp <= 0xFF60) or
        (cp >= 0xFFE0 and cp <= 0xFFE6) or
        (cp >= 0x20000 and cp <= 0x2FFFD) or
        (cp >= 0x30000 and cp <= 0x3FFFD);
}

/// Decode one code point: byte length and value. Invalid bytes decode as
/// U+FFFD with length 1 so every consumer stays in lockstep.
pub fn decode(s: []const u8, i: usize) struct { len: usize, cp: u21 } {
    const len = std.unicode.utf8ByteSequenceLength(s[i]) catch return .{ .len = 1, .cp = 0xFFFD };
    if (i + len > s.len) return .{ .len = 1, .cp = 0xFFFD };
    const cp = std.unicode.utf8Decode(s[i..][0..len]) catch return .{ .len = 1, .cp = 0xFFFD };
    return .{ .len = len, .cp = cp };
}

pub fn isControl(cp: u21) bool {
    return cp < 0x20 or cp == 0x7F or (cp >= 0x80 and cp <= 0x9F);
}

/// Terminal cells in a text cell (name, status, record): no SGR skipping —
/// ESC and every other control renders as one blank cell.
pub fn textCells(s: []const u8) usize {
    var cells: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        const d = decode(s, i);
        cells += cellWidth(d.cp);
        i += d.len;
    }
    return cells;
}

/// Fits `s` into `width` columns, truncating at a code point boundary
/// with an ellipsis when too long. Cell-budget truncation: the budget is
/// compared against terminal cells (`textCells`), not bytes, so a
/// multibyte tail (the winner `✓`, CJK, accented Latin) never makes an
/// exactly-fitting row look over budget and eat an ellipsis it has room
/// for. (Byte-budget truncation used to live here verbatim from the old
/// `render.fit`; it falsely truncated every exactly-fitting winner row
/// in HTML, where the composer output is refit — see the 401816884
/// regression test in `detail_view.zig`.)
pub fn fit(s: []const u8, width: usize) struct { usize, bool } {
    if (textCells(s) <= width) return .{ s.len, false };
    if (width < 4) return .{ 0, true };
    // Walk code points, reserving one cell for the ellipsis.
    var end: usize = 0;
    var cells: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        const d = decode(s, i);
        const cw = cellWidth(d.cp);
        if (cells + cw + 1 > width) break;
        cells += cw;
        i += d.len;
        end = i;
    }
    return .{ end, true };
}

/// Copy `s[0..end]` with hardening: controls (`\n`, `\r`, `\t`, ESC, and
/// the rest of C0/C1 plus DEL) become one ASCII space each, invalid bytes
/// become U+FFFD. Emitted cells always equal `textCells(s[0..end])`.
pub fn writeSanitized(w: *std.Io.Writer, s: []const u8) !void {
    var i: usize = 0;
    while (i < s.len) {
        const d = decode(s, i);
        if (d.cp == 0xFFFD and !(s[i] == 0xEF and d.len == 3)) {
            try w.writeAll("�");
        } else if (isControl(d.cp)) {
            try w.writeByte(' ');
        } else {
            try w.writeAll(s[i..][0..d.len]);
        }
        i += d.len;
    }
}

/// Fit and pad one cell without color or control bytes.
pub fn writeCell(w: *std.Io.Writer, s: []const u8, width: usize, right: bool) !void {
    if (width == 0) return;
    const end, const ellipsis = fit(s, width);
    const pad = width - textCells(s[0..end]) - @intFromBool(ellipsis);
    if (right) try w.splatByteAll(' ', pad);
    try writeSanitized(w, s[0..end]);
    if (ellipsis) try w.writeAll("…");
    if (!right) try w.splatByteAll(' ', pad);
}
