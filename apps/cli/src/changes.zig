//! Compare successive boards for the same league and date. A game absent
//! from either snapshot is not a result. Match participant scores by ID,
//! not by feed order, and don't treat a missing score as zero.
const std = @import("std");
const client = @import("sprts_client");
const Board = client.Scoreboard;
const Game = client.gen.ScoreboardGamesItem;
const eq = std.mem.eql;

/// Null on the first snapshot or a different board. Otherwise current
/// changed games in board order. Rows borrow from `next` only.
pub fn since(allocator: std.mem.Allocator, previous: ?Board, next: Board) !?[]const Game {
    const before = previous orelse return null;
    if (!eq(u8, before.date, next.date) or !std.ascii.eqlIgnoreCase(before.league, next.league)) return null;
    var by_id: std.StringHashMapUnmanaged(Game) = .empty;
    defer by_id.deinit(allocator);
    for (before.games) |old| {
        if (old.id.len != 0) try by_id.put(allocator, old.id, old);
    }
    var changed: std.ArrayList(Game) = .empty;
    errdefer changed.deinit(allocator);
    for (next.games) |current| {
        const old = by_id.get(current.id) orelse continue;
        if (differs(old, current)) try changed.append(allocator, current);
    }
    return try changed.toOwnedSlice(allocator);
}

fn differs(old: Game, new: Game) bool {
    if (!eq(u8, old.state, new.state) or !eq(u8, old.status, new.status)) return true;
    if (eq(u8, new.state, "pre")) return false;
    for (new.participants) |p| {
        if (p.id.len == 0 or p.score.len == 0) continue;
        for (old.participants) |prior| {
            if (eq(u8, prior.id, p.id)) {
                if (!eq(u8, prior.score, p.score)) return true;
                break;
            }
        }
    }
    return false;
}

fn game(id: []const u8, status: []const u8, parts: []const client.gen.ScoreboardGamesItemParticipantsItem) Game {
    return .{ .id = id, .name = "", .starts_at = "", .state = "in", .status = status, .participants = parts };
}

fn side(id: []const u8, score: []const u8) client.gen.ScoreboardGamesItemParticipantsItem {
    return .{ .id = id, .name = id, .abbreviation = id, .score = score, .winner = false, .record = null, .home_away = null };
}

test "changes follow game and participant IDs, including score decreases" {
    const alloc = std.testing.allocator;
    const old: Board = .{ .date = "2026-12-13", .league = "nba", .league_name = "NBA", .source = "test", .schema_version = "1", .games = &.{
        game("1", "Q4", &.{ side("a", "28"), side("b", "29") }),
        game("2", "Q3", &.{ side("c", "36"), side("d", "35") }),
        game("3", "Q4", &.{}),
        game("4", "Q4", &.{}),
    } };
    var next = old;
    next.games = &.{
        game("2", "Q3", &.{ side("d", "35"), side("c", "") }),
        game("3", "Final", &.{}),
        game("1", "Q4", &.{ side("b", "29"), side("a", "26") }),
        game("5", "Final", &.{}),
    };
    const changed = (try since(alloc, old, next)).?;
    defer alloc.free(changed);
    try std.testing.expectEqual(@as(usize, 2), changed.len);
    try std.testing.expectEqualStrings("3", changed[0].id);
    try std.testing.expectEqualStrings("1", changed[1].id);
    next.date = "2026-12-14";
    try std.testing.expectEqual(null, try since(alloc, old, next));
    try std.testing.expectEqual(null, try since(alloc, null, old));
}

test "pregame zeroes and winner flags alone do not count as scoring" {
    for ([_][]const u8{ "", "0" }) |score| {
        var before = game("1", "Scheduled", &.{side("a", "")});
        before.state = "pre";
        var after = before;
        var p = side("a", score);
        p.winner = true;
        after.participants = &.{p};
        try std.testing.expect(!differs(before, after));
        after.state = "in";
        try std.testing.expect(differs(before, after));
    }
}
