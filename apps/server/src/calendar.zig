//! NFL season navigation from ESPN's scoreboard calendar. A week number
//! belongs to a season and season type, not to a calendar year or a date.
const std = @import("std");
const core = @import("sprts_core");
const render = @import("render.zig");
const router = @import("router.zig");
const view = @import("view.zig");
const tz = @import("tz.zig");

pub const Season = struct {
    year: u16,
    stages: []const Stage,
};

pub const Stage = struct {
    season_type: u16,
    label: []const u8,
    weeks: []const Week,
};

pub const Week = struct {
    number: u16,
    label: []const u8,
    detail: []const u8,
    starts_at: []const u8,
    ends_at: []const u8,
};

pub const WeekBoard = struct {
    year: u16,
    season_type: u16,
    week: Week,
    games: []const core.domain.Game,
};

const RawSeason = struct { year: ?u16 = null, type: ?u16 = null };
const RawWeek = struct {
    value: []const u8,
    label: []const u8,
    detail: []const u8 = "",
    startDate: []const u8,
    endDate: []const u8,
};
const RawStage = struct {
    value: []const u8,
    label: []const u8,
    entries: []const RawWeek = &.{},
};
const RawLeague = struct {
    season: struct { year: u16 },
    calendarType: []const u8 = "",
    calendarIsWhitelist: bool = false,
    calendar: []const RawStage = &.{},
};
const Envelope = struct {
    leagues: []const RawLeague = &.{},
    season: ?RawSeason = null,
    week: ?struct { number: u16 } = null,
    events: ?[]const struct { season: ?RawSeason = null } = null,
};

fn parseEnvelope(arena: std.mem.Allocator, body: []const u8) !Envelope {
    return std.json.parseFromSliceLeaky(Envelope, arena, body, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });
}

pub fn parseSeason(arena: std.mem.Allocator, body: []const u8, requested_year: ?u16) !Season {
    const env = try parseEnvelope(arena, body);
    const league = try nflCalendar(env, requested_year);
    var stages: std.ArrayList(Stage) = .empty;
    for (league.calendar) |stage| {
        const season_type = stageType(stage) orelse continue;
        var weeks: std.ArrayList(Week) = .empty;
        for (stage.entries) |entry| try weeks.append(arena, try calendarWeek(entry));
        if (weeks.items.len == 0) continue;
        try stages.append(arena, .{
            .season_type = season_type,
            .label = stage.label,
            .weeks = try weeks.toOwnedSlice(arena),
        });
    }
    if (stages.items.len == 0) return error.InvalidNflCalendar;
    return .{ .year = league.season.year, .stages = try stages.toOwnedSlice(arena) };
}

/// The weekly envelope, not `leagues[0].season.type`, identifies the
/// requested slate. ESPN describes the league's type as Regular Season even
/// on a Wild Card response. Check each event too, before normalizing games.
pub fn verifyWeek(arena: std.mem.Allocator, body: []const u8, year: u16, season_type: u16, number: u16) !Week {
    const env = try parseEnvelope(arena, body);
    const league = try nflCalendar(env, year);
    const season = env.season orelse return error.NflScheduleNotFound;
    const week = env.week orelse return error.NflScheduleNotFound;
    if (season.year != year or season.type != season_type or week.number != number) return error.NflScheduleNotFound;
    for (env.events orelse return error.InvalidNflCalendar) |event| {
        const event_season = event.season orelse return error.NflScheduleNotFound;
        if (event_season.year != year or event_season.type != season_type) return error.NflScheduleNotFound;
    }
    for (league.calendar) |stage| {
        if (stageType(stage) != season_type) continue;
        for (stage.entries) |entry| {
            const item = try calendarWeek(entry);
            if (item.number == number) return item;
        }
    }
    return error.NflScheduleNotFound;
}

fn nflCalendar(env: Envelope, requested_year: ?u16) !RawLeague {
    if (env.leagues.len == 0) return error.InvalidNflCalendar;
    const league = env.leagues[0];
    if (requested_year) |year| if (league.season.year != year) return error.NflScheduleNotFound;
    if (league.season.year == 0 or league.season.year > 9999 or
        !std.mem.eql(u8, league.calendarType, "list") or !league.calendarIsWhitelist)
        return error.InvalidNflCalendar;
    return league;
}

/// Only the stages with games are browsable. The source's Off Season
/// entry is a time range, not a week of games.
fn stageType(stage: RawStage) ?u16 {
    if (stage.value.len != 1) return null;
    const digit = stage.value[0];
    return if (digit >= '1' and digit <= '3') digit - '0' else null;
}

fn calendarWeek(entry: RawWeek) !Week {
    if (entry.value.len == 0 or entry.value.len > 2 or entry.label.len == 0 or
        entry.startDate.len < 10 or !core.date.validate(entry.startDate[0..10]) or
        entry.endDate.len < 10 or !core.date.validate(entry.endDate[0..10]))
        return error.InvalidNflCalendar;
    var number: u16 = 0;
    for (entry.value) |c| {
        if (!std.ascii.isDigit(c)) return error.InvalidNflCalendar;
        number = number * 10 + (c - '0');
    }
    if (number == 0) return error.InvalidNflCalendar;
    return .{
        .number = number,
        .label = entry.label,
        .detail = entry.detail,
        .starts_at = entry.startDate,
        .ends_at = entry.endDate,
    };
}

pub fn seasonPage(allocator: std.mem.Allocator, season: Season, format: router.Format) ![]u8 {
    if (format == .json) return std.json.Stringify.valueAlloc(allocator, season, .{});
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    const title = try allocator.print("NFL {d:0>4} season schedule", .{season.year});
    defer allocator.free(title);
    try heading(w, allocator, format, title);
    for (season.stages) |stage| {
        try w.writeByte('\n');
        try row(w, format, stage.label, null);
        for (stage.weeks) |week| {
            const href = try allocator.print("/nfl/{d:0>4}/week{d}?seasontype={d}", .{ season.year, week.number, stage.season_type });
            defer allocator.free(href);
            const line = if (week.detail.len != 0)
                try allocator.print("{s}  {s}", .{ week.label, week.detail })
            else
                try allocator.print("{s}  {s} to {s}", .{ week.label, week.starts_at[0..10], week.ends_at[0..10] });
            defer allocator.free(line);
            try row(w, format, line, href);
        }
    }
    if (format == .html) {
        try w.writeAll("</pre><nav><a href=\"/nfl\">scores</a><a href=\"/nfl/schedule\">current season</a>");
        if (season.year > 1) try w.print("<a href=\"/nfl/{d:0>4}/schedule\">previous season</a>", .{season.year - 1});
        try render.closePageWithNav(w);
    }
    return out.toOwnedSlice();
}

pub fn weekPage(allocator: std.mem.Allocator, board: WeekBoard, format: router.Format) ![]u8 {
    if (format == .json) return std.json.Stringify.valueAlloc(allocator, board, .{});
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    const title = try allocator.print("NFL {d:0>4} | {s} | ET", .{ board.year, board.week.label });
    defer allocator.free(title);
    try heading(w, allocator, format, title);
    if (board.games.len == 0) try row(w, format, "No games scheduled.", null);
    for (board.games) |game| {
        const date = try view.gameDay(allocator, game.starts_at);
        defer allocator.free(date);
        const line = try gameLine(allocator, game, view.shortDate(date));
        defer allocator.free(line);
        // A week does not have a day slug. Use each game's exact ESPN id.
        const href = if (isGameId(game.id)) try allocator.print("/nfl/{s}", .{game.id}) else null;
        defer if (href) |link| allocator.free(link);
        try row(w, format, line, href);
    }
    if (format == .html) {
        try w.print("</pre><nav><a href=\"/nfl/{d:0>4}/schedule\">season schedule</a><a href=\"/nfl\">today's scores</a>", .{board.year});
        try render.closePageWithNav(w);
    } else {
        try w.print("\nSeason schedule: /nfl/{d:0>4}/schedule\n", .{board.year});
    }
    return out.toOwnedSlice();
}

fn gameLine(allocator: std.mem.Allocator, game: core.domain.Game, date: []const u8) ![]u8 {
    const status = try tz.normalizeEastern(allocator, game.status);
    defer allocator.free(status);
    if (game.participants.len != 2) return allocator.print("{s}  {s}  {s}", .{ date, game.name, status });
    const sides = view.orderedSides(game);
    const away, const home = .{ sides[0], sides[1] };
    if ((std.mem.eql(u8, game.state, "in") or std.mem.eql(u8, game.state, "post")) and away.score.len > 0 and home.score.len > 0) {
        return allocator.print("{s}  {s} {s} at {s} {s}  {s}", .{ date, away.abbreviation, away.score, home.abbreviation, home.score, status });
    }
    return allocator.print("{s}  {s} at {s}  {s}", .{ date, away.abbreviation, home.abbreviation, status });
}

fn isGameId(id: []const u8) bool {
    if (id.len == 0) return false;
    for (id) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

fn heading(w: *std.Io.Writer, allocator: std.mem.Allocator, format: router.Format, title: []const u8) !void {
    if (format == .html) try render.pageHead(w, title);
    try render.writeDirectoryHeading(w, allocator, title, @max(52, title.len), false, format == .html);
}

fn row(w: *std.Io.Writer, format: router.Format, line: []const u8, href: ?[]const u8) !void {
    if (format == .html) return render.writeFittedHtmlLine(w, line, null, href);
    if (href) |link| return w.print("{s}  {s}\n", .{ line, link });
    try w.print("{s}\n", .{line});
}

test "NFL season calendar groups source weeks and makes the whole HTML row a link" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const body = @embedFile("fixtures/nfl_calendar_week.json");
    const season = try parseSeason(arena, body, 2025);
    try std.testing.expectEqual(@as(u16, 2025), season.year);
    try std.testing.expectEqual(@as(usize, 3), season.stages.len);
    try std.testing.expectEqualStrings("2026-01-07T08:00Z", season.stages[2].weeks[0].starts_at);

    const text = try seasonPage(arena, season, .text);
    for ([_][]const u8{
        "Hall of Fame Weekend  Jul 31-Aug 6  /nfl/2025/week1?seasontype=1",
        "Week 1  Sep 4-9  /nfl/2025/week1?seasontype=2",
        "Wild Card  Jan 7-13  /nfl/2025/week1?seasontype=3",
        "Divisional Round  Jan 14-20  /nfl/2025/week2?seasontype=3",
    }) |needle| try std.testing.expect(std.mem.find(u8, text, needle) != null);
    try std.testing.expect(std.mem.find(u8, text, "Off Season") == null);

    const html = try seasonPage(arena, season, .html);
    try std.testing.expect(std.mem.find(u8, html, "<span class=\"link-row\"><a href=\"/nfl/2025/week1?seasontype=3\">Wild Card  Jan 7-13</a></span>") != null);
    try std.testing.expectError(error.NflScheduleNotFound, parseSeason(arena, body, 2026));
}

test "NFL exact week rejects the wrong year, phase, number, or event season" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const body = @embedFile("fixtures/nfl_calendar_week.json");
    const week = try verifyWeek(arena, body, 2025, 3, 1);
    try std.testing.expectEqualStrings("Wild Card", week.label);
    try std.testing.expectError(error.NflScheduleNotFound, verifyWeek(arena, body, 2026, 3, 1));
    try std.testing.expectError(error.NflScheduleNotFound, verifyWeek(arena, body, 2025, 2, 1));
    try std.testing.expectError(error.NflScheduleNotFound, verifyWeek(arena, body, 2025, 3, 2));
    const wrong_event = try std.mem.replaceOwned(u8, arena, body, "\"year\": 2025, \"type\": 3", "\"year\": 2026, \"type\": 3");
    try std.testing.expectError(error.NflScheduleNotFound, verifyWeek(arena, wrong_event, 2025, 3, 1));
    const no_week = try std.mem.replaceOwned(u8, arena, body, "\"week\": {\"number\": 1}", "\"week\": null");
    try std.testing.expectError(error.NflScheduleNotFound, verifyWeek(arena, no_week, 2025, 3, 1));
}
