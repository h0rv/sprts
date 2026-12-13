//! SGR mouse reports and selectable rows in the current terminal viewport.
const std = @import("std");

pub const enable = "\x1b[?1000h\x1b[?1006h";
pub const disable = "\x1b[?1006l\x1b[?1000l";

pub const Event = union(enum) { click: usize, up, down };

/// Payload after ESC [ <. Releases end in 'm' and must not open a second row.
pub fn parse(bytes: []const u8) ?Event {
    if (!std.mem.endsWith(u8, bytes, "M")) return null;
    var parts = std.mem.splitScalar(u8, bytes[0 .. bytes.len - 1], ';');
    const button = std.fmt.parseInt(u8, parts.next() orelse return null, 10) catch return null;
    const x = std.fmt.parseInt(u16, parts.next() orelse return null, 10) catch return null;
    const y = std.fmt.parseInt(u16, parts.next() orelse return null, 10) catch return null;
    if (parts.next() != null or x == 0 or y == 0) return null;
    return switch (button) {
        0 => .{ .click = y - 1 },
        64 => .up,
        65 => .down,
        else => null,
    };
}

/// Record line ranges from the actual rendered rows. A game with art or an
/// extra participant still has a single target. Headings and rules have none.
pub const Rows = struct {
    items: std.ArrayList(?usize) = .empty,
    bytes: usize = 0,
    top: usize = 0,
    skipped: usize = 0,
    visible: usize = 0,

    pub fn clear(self: *Rows) void {
        self.items.clearRetainingCapacity();
        self.bytes = 0;
        self.visible = 0;
    }

    pub fn record(self: *Rows, allocator: std.mem.Allocator, w: *std.Io.Writer, start: usize, index: usize) !void {
        const body = w.buffered();
        if (start < self.bytes) self.clear();
        try self.items.appendNTimes(allocator, null, std.mem.count(u8, body[self.bytes..start], "\n"));
        try self.items.appendNTimes(allocator, index, std.mem.count(u8, body[start..], "\n"));
        self.bytes = body.len;
    }

    pub fn get(self: Rows, y: usize) ?usize {
        if (y < self.top or y - self.top >= self.visible) return null;
        const i = self.skipped + (y - self.top);
        return if (i < self.items.items.len) self.items.items[i] else null;
    }
};

test "mouse presses, wheel and releases are distinct" {
    try std.testing.expectEqual(4, parse("0;2;5M").?.click);
    try std.testing.expect(parse("0;2;5m") == null);
    try std.testing.expect(parse("0;0;0M") == null);
    try std.testing.expect(parse("64;1;1M").? == .up);
    try std.testing.expect(parse("65;1;1M").? == .down);
}
