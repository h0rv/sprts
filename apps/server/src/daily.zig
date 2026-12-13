//! The daily front page and digest use one day of a league's feed.
//! Keep the original league board and its game aliases untouched.
const std = @import("std");
const core = @import("sprts_core");
const provider = @import("provider.zig");
const tz = @import("tz.zig");

pub const Day = struct {
    date: []const u8,
    epoch_day: i64,
    zone: tz.Zone,
    is_today: bool,

    pub fn init(date: []const u8, today: []const u8, zone: tz.Zone) Day {
        // The request router validates the date before resolving it.
        var midnight: [16]u8 = undefined;
        const timestamp = std.fmt.bufPrint(&midnight, "{s}T00:00", .{date}) catch unreachable;
        const epoch = core.date.parseTimestampUTC(timestamp) orelse unreachable;
        return .{
            .date = date,
            .epoch_day = @divFloor(epoch, std.time.s_per_day),
            .zone = zone,
            .is_today = std.mem.eql(u8, date, today),
        };
    }

    fn includes(self: Day, game: core.domain.Game) bool {
        const live = std.mem.eql(u8, game.state, "in");
        // The feed reports the present state, not a historical snapshot.
        if (live and !self.is_today) return false;
        const epoch = core.date.parseTimestampUTC(game.starts_at) orelse {
            // A date-only start still identifies a day. If the start is
            // unknown, trust the day the upstream board was requested for.
            if (core.date.validate(game.starts_at)) return std.mem.eql(u8, game.starts_at, self.date);
            return true;
        };
        const offset = switch (self.zone) {
            .et => core.date.etOffsetMinutes(epoch),
            .utc => 0,
            .fixed => |minutes| minutes,
        };
        const game_day = @divFloor(epoch + @as(i64, offset) * std.time.s_per_min, std.time.s_per_day);
        // A tournament or an overnight game can still be live today.
        return game_day == self.epoch_day or (live and game_day < self.epoch_day);
    }

    pub fn board(self: Day, arena: std.mem.Allocator, source: core.domain.Scoreboard) !core.domain.Scoreboard {
        var count: usize = 0;
        for (source.games) |game| if (self.includes(game)) {
            count += 1;
        };
        if (count == source.games.len) return source;
        const games = try arena.alloc(core.domain.Game, count);
        var i: usize = 0;
        for (source.games) |game| if (self.includes(game)) {
            games[i] = game;
            i += 1;
        };
        var result = source;
        result.games = games;
        return result;
    }

    pub fn leagues(self: Day, arena: std.mem.Allocator, results: []provider.LeagueResult) !void {
        for (results) |*result| {
            if (result.board) |source| result.board = try self.board(arena, source);
        }
    }
};

fn testGame(starts_at: []const u8, state: []const u8) core.domain.Game {
    return .{ .id = "1", .name = "Game", .starts_at = starts_at, .state = state, .status = "", .participants = &.{} };
}

test "daily games use the selected calendar day, not the rest of the league schedule" {
    const today = "2026-12-13";
    const et = Day.init(today, today, .et);
    const utc = Day.init(today, today, .utc);
    try std.testing.expect(et.includes(testGame("2026-12-14T02:00Z", "pre")));
    try std.testing.expect(!utc.includes(testGame("2026-12-14T02:00Z", "pre")));
    try std.testing.expect(!et.includes(testGame("2026-12-22T18:30Z", "pre")));
    try std.testing.expect(!et.includes(testGame("2026-12-12", "post")));
    try std.testing.expect(et.includes(testGame("", "pre")));
}

test "ongoing games are live only on today's view" {
    const today = "2026-12-13";
    const et = Day.init(today, today, .et);
    const yesterday = Day.init("2026-12-12", today, .et);
    try std.testing.expect(et.includes(testGame("2026-12-12T17:10Z", "in")));
    try std.testing.expect(!yesterday.includes(testGame("2026-12-12T17:10Z", "in")));
    try std.testing.expect(!yesterday.includes(testGame("", "in")));
    try std.testing.expect(yesterday.includes(testGame("2026-12-12T17:10Z", "post")));
    try std.testing.expect(!et.includes(testGame("2026-12-22T18:30Z", "in")));
}
