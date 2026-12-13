//! Plain game detail panels shared by HTML, terminal and TUI views.

const std = @import("std");
const leagues = @import("leagues.zig");
const cells = @import("text_cells.zig");

pub const Section = struct {
    heading: ?[]u8,
    rows: [][]u8,

    pub fn deinit(section: Section, allocator: std.mem.Allocator) void {
        if (section.heading) |heading| allocator.free(heading);
        for (section.rows) |line| allocator.free(line);
        allocator.free(section.rows);
    }
};

/// Optional color for a span of a composed ASCII row. Positions and
/// symbols stay the same without color or when copied as plain text.
pub const Highlight = struct {
    start: usize,
    end: usize,
    tone: Tone,

    pub const Tone = enum {
        away,
        home,
        ball,
        run,

        fn ansi(tone: Tone) []const u8 {
            return switch (tone) {
                .away => "38;5;153",
                .home => "38;5;222",
                .ball => "1;38;5;209",
                .run => "38;5;114",
            };
        }
    };

    pub fn writeAnsi(mark: Highlight, w: *std.Io.Writer, row: []const u8) !void {
        try w.writeAll(row[0..mark.start]);
        try w.print("\x1b[{s}m{s}\x1b[0m", .{ mark.tone.ansi(), row[mark.start..mark.end] });
        try w.writeAll(row[mark.end..]);
    }
};

pub fn leadHighlight(row: []const u8) ?Highlight {
    if (std.mem.indexOf(u8, row, " : ")) |axis| {
        const start = std.mem.indexOfScalar(u8, row, '#') orelse return null;
        const end = start + (std.mem.indexOfNone(u8, row[start..], "#") orelse row.len - start);
        return .{ .start = start, .end = end, .tone = if (start < axis) .away else .home };
    }
    if (std.mem.startsWith(u8, row, "Last run: ") or std.mem.indexOf(u8, row, " closed on a ") != null) {
        return .{ .start = 0, .end = row.len, .tone = .run };
    }
    return null;
}

pub fn ballHighlight(field: []const u8) ?Highlight {
    const left = std.mem.indexOf(u8, field, " [|") orelse return null;
    const right = std.mem.indexOf(u8, field, "|] ") orelse return null;
    if (right <= left + 3) return null;
    const start = left + 3 + (std.mem.indexOfScalar(u8, field[left + 3 .. right], 'o') orelse return null);
    return .{ .start = start, .end = start + 1, .tone = .ball };
}

test "panel accents mark only the bar, run or ball spot" {
    const away = leadHighlight("   ### :     BOS +5").?;
    try std.testing.expectEqual(Highlight.Tone.away, away.tone);
    const home = leadHighlight("       : ##  MIL +3").?;
    try std.testing.expectEqual(Highlight.Tone.home, home.tone);
    try std.testing.expectEqual(@as(usize, 2), home.end - home.start);
    try std.testing.expect(leadHighlight("       :     Tie") == null);
    try std.testing.expectEqual(Highlight.Tone.run, leadHighlight("MIL closed on a 7-0 run").?.tone);
    const field = "KC [|----:----|--o-:----|] NO";
    const ball = ballHighlight(field).?;
    try std.testing.expectEqualStrings("o", field[ball.start..ball.end]);
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try ball.writeAnsi(&out.writer, field);
    try std.testing.expectEqualStrings("KC [|----:----|--\x1b[1;38;5;209mo\x1b[0m-:----|] NO", out.written());
}

const Side = struct {
    abbreviation: []const u8,
    score: []const u8,
    home_away: ?[]const u8,
};
const Sides = [2]Side;

fn awayHome(sides: Sides) ?Sides {
    const first = sides[0].home_away orelse return null;
    const second = sides[1].home_away orelse return null;
    if (std.mem.eql(u8, first, "away") and std.mem.eql(u8, second, "home")) return sides;
    if (std.mem.eql(u8, first, "home") and std.mem.eql(u8, second, "away")) return .{ sides[1], sides[0] };
    return null;
}

fn teamToken(s: []const u8) bool {
    if (s.len == 0 or s.len > 8) return false;
    for (s) |c| if (!std.ascii.isAlphanumeric(c) and c != '-') return false;
    return std.ascii.isAlphanumeric(s[0]);
}

fn namedSides(participants: anytype) ?Sides {
    if (participants.len != 2) return null;
    var sides: Sides = undefined;
    for (participants, &sides) |participant, *side| side.* = .{
        .abbreviation = participant.abbreviation,
        .score = participant.score,
        .home_away = participant.home_away,
    };
    if (!teamToken(sides[0].abbreviation) or !teamToken(sides[1].abbreviation)) return null;
    if (std.ascii.eqlIgnoreCase(sides[0].abbreviation, sides[1].abbreviation)) return null;
    return sides;
}

const TeamStat = struct {
    label: []const u8,
    values: [2][]const u8 = .{ "", "" },

    fn record(stat: *TeamStat, side: usize, value: []const u8) void {
        const slot = &stat.values[side];
        if (slot.len == 0) slot.* = value else if (!std.mem.eql(u8, slot.*, value)) slot.* = "?";
    }
};

// The wire value is a display string, not a structured statistic. Only
// split an exact team token and a single numeric-looking display value.
fn teamStatParts(item: []const u8, teams: [2][]const u8) ?struct { side: usize, label: []const u8, value: []const u8 } {
    const first = std.mem.findScalar(u8, item, ' ') orelse return null;
    const last = std.mem.lastIndexOfScalar(u8, item, ' ') orelse return null;
    if (last <= first + 1) return null;
    const side: usize = if (std.mem.eql(u8, item[0..first], teams[0])) 0 else if (std.mem.eql(u8, item[0..first], teams[1])) 1 else return null;
    const label = std.mem.trim(u8, item[first + 1 .. last], " ");
    const value = item[last + 1 ..];
    if (label.len == 0 or value.len == 0) return null;
    if (!std.mem.eql(u8, value, "-") and !std.mem.eql(u8, value, "--") and !std.mem.eql(u8, value, "N/A")) {
        var digit = false;
        for (value) |c| {
            if (std.ascii.isDigit(c)) digit = true else if (std.mem.findScalar(u8, ".-+%/:", c) == null) return null;
        }
        if (!digit) return null;
    }
    return .{ .side = side, .label = label, .value = value };
}

fn statComparisonLine(allocator: std.mem.Allocator, row: TeamStat, label_w: usize, value_w: [2]usize) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    const w = &out.writer;
    try cells.writeCell(w, row.label, label_w, false);
    for (row.values, value_w) |value, width| {
        try w.writeAll("  ");
        try cells.writeCell(w, if (value.len == 0) "-" else value, width, true);
    }
    return out.toOwnedSlice();
}

fn rawStatLine(allocator: std.mem.Allocator, line: []const u8, total: usize) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    try cells.writeCell(&out.writer, line, total, false);
    return allocator.dupe(u8, std.mem.trimEnd(u8, out.written(), " "));
}

/// Match exact stat labels by team, before applying the display cap.
/// Missing values are `-`; conflicting duplicates are `?`. Lines we
/// cannot pair safely stay as supplied, below the comparison.
/// Accepts either the core or generated client game detail type.
pub fn teamStatsSection(allocator: std.mem.Allocator, game: anytype, total: usize) !Section {
    const heading = try allocator.dupe(u8, "Team stats");
    errdefer allocator.free(heading);
    const sides = if (namedSides(game.participants)) |pair| awayHome(pair) orelse pair else null;
    const teams: [2][]const u8 = if (sides) |pair| .{ pair[0].abbreviation, pair[1].abbreviation } else .{ "", "" };
    const cap = 8;
    var stats: [cap]TeamStat = undefined;
    var count: usize = 0;
    var raw: [cap][]const u8 = undefined;
    var raw_count: usize = 0;
    for (game.team_stats) |item| {
        if (sides != null and total >= 24) {
            if (teamStatParts(item, teams)) |parts| {
                for (stats[0..count]) |*stat| {
                    if (!std.mem.eql(u8, stat.label, parts.label)) continue;
                    stat.record(parts.side, parts.value);
                    break;
                } else if (count < cap) {
                    stats[count] = .{ .label = parts.label };
                    stats[count].record(parts.side, parts.value);
                    count += 1;
                }
                continue;
            }
        }
        if (raw_count == cap or std.mem.trim(u8, item, " ").len == 0) continue;
        for (raw[0..raw_count]) |line| {
            if (std.mem.eql(u8, item, line)) break;
        } else {
            raw[raw_count] = item;
            raw_count += 1;
        }
    }

    raw_count = @min(raw_count, cap - count);
    const rows = try allocator.alloc([]u8, count + raw_count + @intFromBool(count > 0));
    var used: usize = 0;
    errdefer {
        for (rows[0..used]) |line| allocator.free(line);
        allocator.free(rows);
    }
    if (count > 0) {
        var value_w = [2]usize{ teams[0].len, teams[1].len };
        var label_w: usize = 0;
        for (stats[0..count]) |stat| {
            label_w = @max(label_w, cells.textCells(stat.label));
            for (&value_w, stat.values) |*width, value| width.* = @max(width.*, value.len);
        }
        for (&value_w) |*width| width.* = @min(width.*, total / 3);
        label_w = @min(label_w, total - value_w[0] - value_w[1] - 4);
        rows[used] = try statComparisonLine(allocator, .{ .label = "", .values = teams }, label_w, value_w);
        used += 1;
        for (stats[0..count]) |stat| {
            rows[used] = try statComparisonLine(allocator, stat, label_w, value_w);
            used += 1;
        }
    }
    for (raw[0..raw_count]) |line| {
        rows[used] = try rawStatLine(allocator, line, total);
        used += 1;
    }
    return .{ .heading = heading, .rows = rows };
}

fn basketballScore(s: []const u8) ?u16 {
    if (s.len == 0) return null;
    for (s) |c| if (!std.ascii.isDigit(c)) return null;
    return std.fmt.parseInt(u16, s, 10) catch null;
}

fn leadPeriod(period: []const u8) []const u8 {
    var label = period;
    for ([_][]const u8{ " Quarter", " Half" }) |suffix| {
        if (std.mem.endsWith(u8, label, suffix)) label = label[0 .. label.len - suffix.len];
    }
    if (label.len > 8) return "";
    for (label) |c| if (c < ' ' or c > '~') return "";
    return label;
}

const Lead = struct { index: usize, margin: i32 };

const LeadChart = struct {
    sides: Sides,
    play_w: usize,
    period_w: usize,
    bar_w: usize,
    points_per_mark: u32,

    fn header(chart: LeadChart, allocator: std.mem.Allocator) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(allocator);
        defer out.deinit();
        const w = &out.writer;
        try cells.writeCell(w, "Play", chart.play_w, true);
        if (chart.period_w > 0) {
            try w.writeAll("  ");
            try cells.writeCell(w, "Period", chart.period_w, false);
        }
        try w.writeAll("  ");
        try cells.writeCell(w, chart.sides[0].abbreviation, chart.bar_w, true);
        try w.print(" 0 {s}", .{chart.sides[1].abbreviation});
        return out.toOwnedSlice();
    }

    fn row(chart: LeadChart, allocator: std.mem.Allocator, play: anytype, index: usize) ![]u8 {
        const margin = @as(i32, basketballScore(play.away_score).?) - @as(i32, basketballScore(play.home_score).?);
        const marks = (@abs(margin) + chart.points_per_mark - 1) / chart.points_per_mark;
        const left = if (margin > 0) marks else 0;
        const right = if (margin < 0) marks else 0;
        var out: std.Io.Writer.Allocating = .init(allocator);
        defer out.deinit();
        const w = &out.writer;
        var buf: [24]u8 = undefined;
        const play_number = std.fmt.bufPrint(&buf, "{d}", .{index + 1}) catch unreachable;
        try cells.writeCell(w, play_number, chart.play_w, true);
        if (chart.period_w > 0) {
            try w.writeAll("  ");
            try cells.writeCell(w, leadPeriod(play.period), chart.period_w, false);
        }
        try w.splatByteAll(' ', 2 + chart.bar_w - left);
        try w.splatByteAll('#', left);
        try w.writeAll(" : ");
        try w.splatByteAll('#', right);
        try w.splatByteAll(' ', 2 + chart.bar_w - right);
        if (margin == 0) try w.writeAll("Tie") else try w.print("{s} +{d}", .{ chart.sides[@intFromBool(margin < 0)].abbreviation, @abs(margin) });
        return out.toOwnedSlice();
    }
};

/// Sample observed basketball leads in feed order. Require the running scores
/// to account for the score from 0-0 to the displayed total, with one side
/// adding 1 to 3 points per step. This rejects obvious gaps and corrections;
/// it cannot prove feed completeness, so do not claim game-wide records.
/// Accepts either the core or generated client game detail type.
pub fn basketballLeadSection(allocator: std.mem.Allocator, game: anytype, total: usize) !?Section {
    if (total < 35) return null;
    const league = leagues.find(game.league) orelse return null;
    if (!std.mem.eql(u8, league.sport, "Basketball")) return null;
    if (!std.mem.eql(u8, game.state, "in") and !std.mem.eql(u8, game.state, "post")) return null;
    const sides = awayHome(namedSides(game.participants) orelse return null) orelse return null;
    const final_away = basketballScore(sides[0].score) orelse return null;
    const final_home = basketballScore(sides[1].score) orelse return null;
    const plays = game.scoring_plays;
    if (plays.len < 2) return null;

    var prev_away: u16 = 0;
    var prev_home: u16 = 0;
    var run_side: usize = 0;
    var run_points: u16 = 0;
    var biggest_away = Lead{ .index = 0, .margin = 0 };
    var biggest_home = biggest_away;
    var last_tie: ?usize = null;
    var period_ends: [3]usize = undefined;
    var ends: usize = 0;
    var period_w: usize = 0;
    var previous_period: []const u8 = "";
    for (plays, 0..) |play, i| {
        const away = basketballScore(play.away_score) orelse return null;
        const home = basketballScore(play.home_score) orelse return null;
        if (away < prev_away or home < prev_home) return null;
        const delta_away = away - prev_away;
        const delta_home = home - prev_home;
        if ((delta_away == 0) == (delta_home == 0) or delta_away > 3 or delta_home > 3) return null;
        const scoring_side: usize = @intFromBool(delta_home > 0);
        if (scoring_side != run_side) run_points = 0;
        run_side = scoring_side;
        run_points += delta_away + delta_home;
        const margin = @as(i32, away) - @as(i32, home);
        if (margin > biggest_away.margin) biggest_away = .{ .index = i, .margin = margin };
        if (margin < biggest_home.margin) biggest_home = .{ .index = i, .margin = margin };
        if (margin == 0) last_tie = i;
        const period = leadPeriod(play.period);
        if (period.len > 0 and previous_period.len > 0 and !std.mem.eql(u8, previous_period, period)) {
            period_ends[ends % period_ends.len] = i - 1;
            ends += 1;
        }
        period_w = @max(period_w, period.len);
        previous_period = period;
        prev_away = away;
        prev_home = home;
    }
    if (prev_away != final_away or prev_home != final_home) return null;

    var selected = [_]usize{ 0, plays.len - 1, biggest_away.index, biggest_home.index, last_tie orelse 0, 0, 0, 0 };
    const period_count = @min(ends, period_ends.len);
    @memcpy(selected[5..][0..period_count], period_ends[0..period_count]);
    std.mem.sort(usize, &selected, {}, comptime std.sort.asc(usize));

    var number_buf: [24]u8 = undefined;
    const play_w = @max(4, (std.fmt.bufPrint(&number_buf, "{d}", .{plays.len}) catch unreachable).len);
    if (period_w > 0) period_w = @max("Period".len, period_w);
    const team_w = @max(sides[0].abbreviation.len, sides[1].abbreviation.len);
    const bar_w = @min(12, (total -| play_w -| (if (period_w > 0) period_w + 2 else 0) -| team_w -| 14) / 2);
    if (bar_w < team_w) return null;
    const peak = @max(@abs(biggest_away.margin), @abs(biggest_home.margin));
    const chart = LeadChart{
        .sides = sides,
        .play_w = play_w,
        .period_w = period_w,
        .bar_w = bar_w,
        .points_per_mark = (peak + @as(u32, @intCast(bar_w)) - 1) / @as(u32, @intCast(bar_w)),
    };
    const heading = if (chart.points_per_mark == 1)
        try allocator.dupe(u8, "Lead chart (scoring plays)")
    else
        try allocator.print("Lead chart (~{d} pts/#)", .{chart.points_per_mark});
    errdefer allocator.free(heading);
    var rows: std.ArrayList([]u8) = .empty;
    errdefer {
        for (rows.items) |line| allocator.free(line);
        rows.deinit(allocator);
    }
    try rows.ensureTotalCapacity(allocator, selected.len + 2);
    rows.appendAssumeCapacity(try chart.header(allocator));
    var previous: ?usize = null;
    for (selected) |index| {
        if (previous == index) continue;
        rows.appendAssumeCapacity(try chart.row(allocator, plays[index], index));
        previous = index;
    }
    if (run_points >= 5) {
        const team = sides[run_side].abbreviation;
        const line = if (std.mem.eql(u8, game.state, "post"))
            try allocator.print("{s} closed on a {d}-0 run", .{ team, run_points })
        else
            try allocator.print("Last run: {s} {d}-0", .{ team, run_points });
        rows.appendAssumeCapacity(line);
    }
    return .{ .heading = heading, .rows = try rows.toOwnedSlice(allocator) };
}

// Deliberately not the domain game or participant type. The generated
// client can provide the same fields without a conversion or a copy.
const PanelGame = struct {
    league: []const u8 = "nba",
    state: []const u8 = "post",
    participants: []const Side = &.{
        .{ .abbreviation = "HME", .score = "4", .home_away = "home" },
        .{ .abbreviation = "AWY", .score = "5", .home_away = "away" },
    },
    team_stats: []const []const u8 = &.{},
    scoring_plays: []const struct { period: []const u8 = "", away_score: []const u8, home_score: []const u8 } = &.{},
};

const panel_game: PanelGame = .{
    .scoring_plays = &.{
        .{ .period = "1st Quarter", .away_score = "2", .home_score = "0" },
        .{ .period = "1st Quarter", .away_score = "2", .home_score = "2" },
        .{ .period = "2nd Quarter", .away_score = "2", .home_score = "4" },
        .{ .period = "2nd Quarter", .away_score = "5", .home_score = "4" },
    },
};

test "team comparison groups exact labels and keeps known zeros and raw exceptions" {
    const allocator = std.testing.allocator;
    var game = panel_game;
    game.team_stats = &.{
        "HME Field Goal % 48.3%", "HME Blocks 0",    "AWY Field Goal % 40.1%", "AWY Assists 19", "AWY Assists 19",
        "AWY Rebounds 24",        "AWY Rebounds 25", "HME Rebounds 28",        "XXX Unknown 9",  "AWY Time 54 seconds",
    };
    const section = try teamStatsSection(allocator, game, 52);
    defer section.deinit(allocator);
    const want = [_][]const u8{
        "                AWY    HME",
        "Field Goal %  40.1%  48.3%",
        "Blocks            -      0",
        "Assists          19      -",
        "Rebounds          ?     28",
        "XXX Unknown 9",
        "AWY Time 54 seconds",
    };
    try std.testing.expectEqual(want.len, section.rows.len);
    for (want, section.rows) |expected, actual| try std.testing.expectEqualStrings(expected, actual);
}

test "team comparison applies its cap only after scanning late partners" {
    const allocator = std.testing.allocator;
    var game = panel_game;
    game.team_stats = &.{
        "AWY First 8", "AWY B 1", "AWY C 2", "AWY D 3", "AWY E 4", "AWY F 5", "AWY G 6", "AWY H 7", "AWY I 9", "HME First 0",
    };
    const section = try teamStatsSection(allocator, game, 52);
    defer section.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 9), section.rows.len);
    try std.testing.expectEqualStrings("First    8    0", section.rows[1]);
}

test "basketball chart plots observed margins, ties and supplied period labels in order" {
    const allocator = std.testing.allocator;
    const chart = (try basketballLeadSection(allocator, panel_game, 52)).?;
    defer chart.deinit(allocator);
    try std.testing.expectEqualStrings("Lead chart (scoring plays)", chart.heading.?);
    try std.testing.expectEqual(@as(usize, 5), chart.rows.len);
    try std.testing.expect(std.mem.find(u8, chart.rows[0], "AWY 0 HME") != null);
    try std.testing.expect(std.mem.find(u8, chart.rows[1], "## :") != null);
    try std.testing.expect(std.mem.endsWith(u8, chart.rows[1], "AWY +2"));
    try std.testing.expect(std.mem.find(u8, chart.rows[2], "1st") != null);
    try std.testing.expect(std.mem.endsWith(u8, chart.rows[2], "Tie"));
    try std.testing.expect(std.mem.find(u8, chart.rows[3], ": ##") != null);
    try std.testing.expect(std.mem.endsWith(u8, chart.rows[3], "HME +2"));
    try std.testing.expect(std.mem.find(u8, chart.rows[4], "2nd") != null);
    try std.testing.expect(std.mem.endsWith(u8, chart.rows[4], "AWY +1"));
    for (chart.rows) |row| {
        try std.testing.expect(row.len <= 52);
        for (row) |byte| try std.testing.expect(byte >= ' ' and byte <= '~');
    }
}

test "basketball chart reports only the current unanswered run of at least five" {
    const allocator = std.testing.allocator;
    var game = panel_game;
    var teams = game.participants[0..2].*;
    teams[0].score = "6";
    teams[1].score = "5";
    game.participants = &teams;
    game.scoring_plays = &.{
        .{ .away_score = "3", .home_score = "0" },
        .{ .away_score = "5", .home_score = "0" },
        .{ .away_score = "5", .home_score = "2" },
        .{ .away_score = "5", .home_score = "4" },
        .{ .away_score = "5", .home_score = "6" },
    };
    for ([_][]const u8{ "post", "in" }, [_][]const u8{ "HME closed on a 6-0 run", "Last run: HME 6-0" }) |state, expected| {
        game.state = state;
        const chart = (try basketballLeadSection(allocator, game, 52)).?;
        defer chart.deinit(allocator);
        try std.testing.expectEqualStrings(expected, chart.rows[chart.rows.len - 1]);
    }
    game.scoring_plays = game.scoring_plays[0..3];
    teams[0].score = "2";
    const chart = (try basketballLeadSection(allocator, game, 52)).?;
    defer chart.deinit(allocator);
    for (chart.rows) |line| try std.testing.expect(std.mem.find(u8, line, "run") == null);
}

test "basketball chart omits partial, malformed, inconsistent and unassigned feeds" {
    const allocator = std.testing.allocator;
    var game = panel_game;
    try std.testing.expect(try basketballLeadSection(allocator, .{ .league = "mlb", .state = "post", .participants = game.participants, .scoring_plays = game.scoring_plays }, 52) == null);
    game.scoring_plays = panel_game.scoring_plays[2..];
    try std.testing.expect(try basketballLeadSection(allocator, game, 52) == null);
    game.scoring_plays = panel_game.scoring_plays[0..3];
    try std.testing.expect(try basketballLeadSection(allocator, game, 52) == null);
    var plays = panel_game.scoring_plays[0..4].*;
    game.scoring_plays = &plays;
    for ([_][]const u8{ "", "-1", "two", "65536", "4", "1" }) |score| {
        plays[1].away_score = score;
        try std.testing.expect(try basketballLeadSection(allocator, game, 52) == null);
    }
    game = panel_game;
    var sides = game.participants[0..2].*;
    sides[0].home_away = null;
    game.participants = &sides;
    try std.testing.expect(try basketballLeadSection(allocator, game, 52) == null);
}
