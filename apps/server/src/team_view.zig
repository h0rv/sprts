//! Per-team text/HTML/JSON views in the pipe-less document style
//! (wttr.in spirit): fitted lines separated by blank lines, no box
//! rules. Line fitting goes through the shared `table.writeLine` and
//! `render.writeHtmlLine`; this module holds no layout logic.

const std = @import("std");
const core = @import("sprts_core");
const z = @import("zchema");
const schedule = core.schedule;
const render = @import("render.zig");
const router = @import("router.zig");
const table = @import("table.zig");
const tz = @import("tz.zig");
const vd = @import("view.zig");

pub fn renderRoute(allocator: std.mem.Allocator, view: schedule.TeamView, route: router.TeamRoute, format: router.Format, color: bool) ![]u8 {
    const expanded = router.teamSchedule(route, format);
    return switch (format) {
        .text => if (route.oneline)
            renderTextOneLine(allocator, view, color, route.quiet)
        else
            renderTextMode(allocator, view, color, route.width, route.height, route.art, expanded),
        .html => teamHtmlMode(allocator, view, view.league, route.width, route.height, route.art, expanded),
        .json => renderJson(allocator, view),
    };
}

/// Text view: logo mark, header (name, record, standing), LIVE row when
/// present, today's upcoming games top-center, last results, then the
/// next games. `height` reaches the overflow tails (`+N more (?height=M)`
/// with query links in the footer); last games always show so recent form
/// reads at a glance. Empty when nothing is scheduled.
/// Team-mark art kill-switch (`?art=off`): when `art` is false the logo
/// block above the header is skipped outright — no dangling blank row —
/// while the header and every section align exactly as with art on.
pub fn renderTextArt(allocator: std.mem.Allocator, view: schedule.TeamView, color: bool, width: ?u16, height: ?u16, art: bool) ![]u8 {
    return renderTextMode(allocator, view, color, width, height, art, false);
}

fn renderTextMode(allocator: std.mem.Allocator, view: schedule.TeamView, color: bool, width: ?u16, height: ?u16, art: bool, expanded: bool) ![]u8 {
    const cols: usize = @min(@max(width orelse 52, 52), 200);
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    // Team logo mark above the header when the generator has one: raw
    // braille lines, no box, no padding (color sidecar when asked).
    const art_mark = if (art) core.art.teamArt(view.league, view.team.abbrev, .xs) else null;
    if (art_mark) |mark| {
        const use_mark = if (color)
            core.art.teamArtColor(view.league, view.team.abbrev, .xs) orelse mark
        else
            mark;
        var lines = std.mem.splitScalar(u8, use_mark, '\n');
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            try table.writeContrastLine(w, line);
            try w.writeByte('\n');
        }
        try w.writeByte('\n');
    }
    {
        // one-line: header gains the zone label via `tz.labelFor` (ET default;
        // `?tz=` plumbing stays in main/worker, which this task must not touch).
        const zone_tag = try zoneTag(allocator, view);
        defer allocator.free(zone_tag);
        const header = if (zone_tag.len == 0)
            try std.fmt.allocPrint(allocator, "{s} ({s})", .{ view.team.name, view.team.abbrev })
        else
            try std.fmt.allocPrint(allocator, "{s} ({s})  {s}", .{ view.team.name, view.team.abbrev, zone_tag });
        defer allocator.free(header);
        try table.writeLine(w, header, cols, null, color);
    }
    if (try vd.recordStandingsLine(allocator, view.team.record_summary, view.team.standing_summary)) |line| {
        defer allocator.free(line);
        try table.writeLine(w, line, cols, "2", color);
    }
    if (expanded) {
        try writeExpandedSchedule(allocator, w, view, view.league, .text, cols, color);
        try w.print("\n/{s}\n", .{view.league});
        try writeScheduleNav(allocator, w, view, view.league, .text, true);
        return out.toOwnedSlice();
    }
    const day_title = try flaggedTitle(allocator, view);
    defer allocator.free(day_title);
    if (view.live) |live| {
        try w.writeByte('\n');
        try table.writeLine(w, "LIVE NOW", cols, "1;31", color);
        const live_line = try vd.gameLine(allocator, live);
        defer allocator.free(live_line);
        try table.writeLine(w, live_line, cols, "1;31", color);
    }
    // Today: flagged upcoming rows top-center, next[] then extra_next[].
    // Flagged rows skip Next below, so nothing shows twice.
    var today_open = false;
    for (view.next) |game| {
        if (!game.today) continue;
        if (!today_open) {
            try w.writeByte('\n');
            try table.writeLine(w, day_title, cols, null, color);
            today_open = true;
        }
        try writeTeamGameFull(allocator, w, view.league, view.team.abbrev, game, cols, color);
    }
    for (view.extra_next) |game| {
        if (!game.today) continue;
        if (!today_open) {
            try w.writeByte('\n');
            try table.writeLine(w, day_title, cols, null, color);
            today_open = true;
        }
        try writeTeamGameFull(allocator, w, view.league, view.team.abbrev, game, cols, color);
    }
    // Overflow reach for the footer query link: a height revealing every
    // hidden row on either side.
    var any_shown = view.live != null or today_open;
    if (view.last.len > 0) {
        try w.writeByte('\n');
        try table.writeLine(w, "Last 5:", cols, null, color);
        for (view.last) |game| try writeTeamGameFull(allocator, w, view.league, view.team.abbrev, game, cols, color);
        any_shown = true;
        const shown_extra = view.extra_past[0..@min(view.extra_past.len, height orelse 0)];
        for (shown_extra) |game| try writeTeamGameFull(allocator, w, view.league, view.team.abbrev, game, cols, color);
        if (shown_extra.len < view.extra_past.len) {
            const more = try std.fmt.allocPrint(allocator, "+{d} more (?height={d})  /{s}/{s}?height={d}", .{ view.extra_past.len - shown_extra.len, view.extra_past.len, view.league, view.team.abbrev, view.extra_past.len });
            defer allocator.free(more);
            try table.writeLine(w, more, cols, "2", color);
        }
    }
    {
        // Upcoming window over the raw array (today rows ride along in
        // the indices but skip display); extras continue it below.
        const upcoming = view.next[0..@min(view.next.len, height orelse view.next.len)];
        var upcoming_total: usize = 0;
        for (view.next) |game| if (!game.today) {
            upcoming_total += 1;
        };
        var extra_total: usize = 0;
        for (view.extra_next) |game| if (!game.today) {
            extra_total += 1;
        };
        const shown_extra = view.extra_next[0..@min(view.extra_next.len, height orelse 0)];
        var shown: usize = 0;
        var shown_extra_unflagged: usize = 0;
        for (shown_extra) |game| if (!game.today) {
            shown_extra_unflagged += 1;
        };
        var next_open = false;
        for (upcoming) |game| {
            if (game.today) continue;
            if (!next_open) {
                try w.writeByte('\n');
                try table.writeLine(w, "Next 5:", cols, null, color);
                next_open = true;
            }
            try writeTeamGameFull(allocator, w, view.league, view.team.abbrev, game, cols, color);
            shown += 1;
        }
        for (shown_extra) |game| {
            if (game.today) continue;
            if (!next_open) {
                try w.writeByte('\n');
                try table.writeLine(w, "Next 5:", cols, null, color);
                next_open = true;
            }
            try writeTeamGameFull(allocator, w, view.league, view.team.abbrev, game, cols, color);
        }
        const hidden = (upcoming_total - shown) + (extra_total - shown_extra_unflagged);
        if (hidden > 0) {
            if (!next_open) {
                try w.writeByte('\n');
                try table.writeLine(w, "Next 5:", cols, null, color);
                next_open = true;
            }
            // A height reaching every row on this side silences the
            // trailer: the upcoming window and the extras window alike.
            const side_height = @max(view.next.len, view.extra_next.len);
            const more = try std.fmt.allocPrint(allocator, "+{d} more (?height={d})  /{s}/{s}?height={d}", .{ hidden, side_height, view.league, view.team.abbrev, side_height });
            defer allocator.free(more);
            try table.writeLine(w, more, cols, "2", color);
        }
        if (next_open) any_shown = true;
    }
    if (!any_shown) {
        try w.writeByte('\n');
        try table.writeLine(w, "No games scheduled.", cols, null, color);
    }
    // Back link plus day-flip prev/next `?date=` links (dated pages only;
    // legacy views keep the bare back-link), plus a query-param expansion
    // link whenever overflow rows stay hidden (replaces the old
    // Earlier/Later sections: previous and next history stay one click
    // away without the wall of rows).
    try w.writeByte('\n');
    try w.print("/{s}\n", .{view.league});
    if (teamNavDates(allocator, view.date)) |nav| {
        defer allocator.free(nav.prev);
        defer allocator.free(nav.next);
        try w.print("/{s}/{s}?date={s}    /{s}/{s}?date={s}\n", .{ view.league, view.team.abbrev, nav.prev, view.league, view.team.abbrev, nav.next });
    }
    {
        const shown_past_extra = @min(view.extra_past.len, height orelse 0);
        const shown_next_extra = @min(view.extra_next.len, height orelse 0);
        const hidden = (view.extra_past.len - shown_past_extra) + (view.extra_next.len - shown_next_extra);
        if (hidden > 0) {
            const reach = @max(view.extra_past.len, view.next.len, view.extra_next.len);
            try w.print("more: /{s}/{s}?height={d}\n", .{ view.league, view.team.abbrev, reach });
        }
    }
    try writeScheduleNav(allocator, w, view, view.league, .text, false);
    return out.toOwnedSlice();
}

/// Wrapper with art on: existing callers keep rendering exactly as before.
pub fn renderText(allocator: std.mem.Allocator, view: schedule.TeamView, color: bool, width: ?u16, height: ?u16) ![]u8 {
    return renderTextArt(allocator, view, color, width, height, true);
}

/// One schedule row plus its probable starter, shared by every section
/// so Today/Last/Next overflow all read the same.
fn writeTeamGameFull(allocator: std.mem.Allocator, w: *std.Io.Writer, league_slug: []const u8, own_abbr: []const u8, game: schedule.GameRef, cols: usize, color: bool) !void {
    const line = try vd.gameLineFull(allocator, league_slug, own_abbr, game);
    defer allocator.free(line);
    try table.writeLine(w, line, cols, null, color);
    if (game.probable.len > 0) {
        const pline = try std.fmt.allocPrint(allocator, "  Probable: {s}", .{game.probable});
        defer allocator.free(pline);
        try table.writeLine(w, pline, cols, "2", color);
    }
}

/// HTML view: same sections as text (logo, header, live, last 5, next 5),
/// never ANSI, with links. Schedule rows link to their game views; the
/// nav mirrors the scoreboard pages. Logo marks render as plain braille
/// (no SGR in HTML). Sections breathe through blank lines, never rules.
pub fn teamHtmlArt(allocator: std.mem.Allocator, view: schedule.TeamView, league_slug: []const u8, width: ?u16, height: ?u16, art: bool) ![]u8 {
    return teamHtmlMode(allocator, view, league_slug, width, height, art, false);
}

fn teamHtmlMode(allocator: std.mem.Allocator, view: schedule.TeamView, league_slug: []const u8, width: ?u16, height: ?u16, art: bool, expanded: bool) ![]u8 {
    const cols: usize = @min(@max(width orelse 52, 52), 200);
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    const title = try std.fmt.allocPrint(allocator, "{s} ({s})", .{ view.team.name, view.team.abbrev });
    defer allocator.free(title);
    try render.pageHead(w, title);
    // Colored logo mark as HTML rows: SGR runs become rgb spans via
    // `table.writeArtLineHtml` (mono marks emit plain glyphs). No box,
    // no padding — art lines are ragged by nature.
    const html_mark = if (art)
        core.art.teamArtColor(view.league, view.team.abbrev, .xs) orelse
            core.art.teamArt(view.league, view.team.abbrev, .xs)
    else
        null;
    if (html_mark) |mark| {
        var lines = std.mem.splitScalar(u8, mark, '\n');
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            try render.writeColorArtRow(w, line);
        }
        try w.writeByte('\n');
    }
    {
        // one-line: header gains the zone label via `tz.labelFor` (ET default; see renderText).
        const zone_tag = try zoneTag(allocator, view);
        defer allocator.free(zone_tag);
        const header = if (zone_tag.len == 0)
            try std.fmt.allocPrint(allocator, "{s} ({s})", .{ view.team.name, view.team.abbrev })
        else
            try std.fmt.allocPrint(allocator, "{s} ({s})  {s}", .{ view.team.name, view.team.abbrev, zone_tag });
        defer allocator.free(header);
        try render.writeHtmlH1(w, allocator, header, cols, null);
    }
    if (try vd.recordStandingsLine(allocator, view.team.record_summary, view.team.standing_summary)) |line| {
        defer allocator.free(line);
        try render.writeHtmlLine(w, allocator, line, cols, "dim", null);
    }
    if (expanded) {
        try writeExpandedSchedule(allocator, w, view, league_slug, .html, cols, false);
        try w.writeAll("</pre><nav>");
        try w.print("<a href=\"/{s}\">scores</a>", .{league_slug});
        try writeScheduleNav(allocator, w, view, league_slug, .html, true);
        try render.closePageWithNav(w);
        return out.toOwnedSlice();
    }
    const day_title = try flaggedTitle(allocator, view);
    defer allocator.free(day_title);
    if (view.live) |live| {
        try w.writeByte('\n');
        try render.writeHtmlLine(w, allocator, "LIVE NOW", cols, "live", null);
        try teamGameHtml(allocator, w, league_slug, view.team.abbrev, live, "live", cols);
    }
    // Today: flagged upcoming rows top-center (mirrors text). Flagged
    // rows skip Next below, so nothing shows twice.
    var today_open = false;
    for (view.next) |game| {
        if (!game.today) continue;
        if (!today_open) {
            try w.writeByte('\n');
            try render.writeHtmlLine(w, allocator, day_title, cols, null, null);
            today_open = true;
        }
        try writeTeamGameFullHtml(allocator, w, league_slug, view.team.abbrev, game, null, cols);
    }
    for (view.extra_next) |game| {
        if (!game.today) continue;
        if (!today_open) {
            try w.writeByte('\n');
            try render.writeHtmlLine(w, allocator, day_title, cols, null, null);
            today_open = true;
        }
        try writeTeamGameFullHtml(allocator, w, league_slug, view.team.abbrev, game, null, cols);
    }
    const reach_height = @max(view.extra_past.len, view.next.len, view.extra_next.len);
    const more_href = try std.fmt.allocPrint(allocator, "/{s}/{s}?height={d}", .{ league_slug, view.team.abbrev, reach_height });
    defer allocator.free(more_href);
    var any_shown = view.live != null or today_open;
    if (view.last.len > 0) {
        try w.writeByte('\n');
        try render.writeHtmlLine(w, allocator, "Last 5:", cols, null, null);
        for (view.last) |game| try teamGameHtml(allocator, w, league_slug, view.team.abbrev, game, null, cols);
        any_shown = true;
        const shown_extra = view.extra_past[0..@min(view.extra_past.len, height orelse 0)];
        for (shown_extra) |game| try teamGameHtml(allocator, w, league_slug, view.team.abbrev, game, null, cols);
        if (shown_extra.len < view.extra_past.len) {
            const more = try std.fmt.allocPrint(allocator, "+{d} more (?height={d})", .{ view.extra_past.len - shown_extra.len, view.extra_past.len });
            defer allocator.free(more);
            const href = try std.fmt.allocPrint(allocator, "/{s}/{s}?height={d}", .{ league_slug, view.team.abbrev, view.extra_past.len });
            defer allocator.free(href);
            try render.writeHtmlLine(w, allocator, more, cols, "dim", href);
        }
    }
    {
        const upcoming = view.next[0..@min(view.next.len, height orelse view.next.len)];
        var upcoming_total: usize = 0;
        for (view.next) |game| if (!game.today) {
            upcoming_total += 1;
        };
        var extra_total: usize = 0;
        for (view.extra_next) |game| if (!game.today) {
            extra_total += 1;
        };
        const shown_extra = view.extra_next[0..@min(view.extra_next.len, height orelse 0)];
        var shown: usize = 0;
        var shown_extra_unflagged: usize = 0;
        for (shown_extra) |game| if (!game.today) {
            shown_extra_unflagged += 1;
        };
        var next_open = false;
        for (upcoming) |game| {
            if (game.today) continue;
            if (!next_open) {
                try w.writeByte('\n');
                try render.writeHtmlLine(w, allocator, "Next 5:", cols, null, null);
                next_open = true;
            }
            try writeTeamGameFullHtml(allocator, w, league_slug, view.team.abbrev, game, null, cols);
            shown += 1;
        }
        for (shown_extra) |game| {
            if (game.today) continue;
            if (!next_open) {
                try w.writeByte('\n');
                try render.writeHtmlLine(w, allocator, "Next 5:", cols, null, null);
                next_open = true;
            }
            try writeTeamGameFullHtml(allocator, w, league_slug, view.team.abbrev, game, null, cols);
        }
        const hidden = (upcoming_total - shown) + (extra_total - shown_extra_unflagged);
        if (hidden > 0) {
            if (!next_open) {
                try w.writeByte('\n');
                try render.writeHtmlLine(w, allocator, "Next 5:", cols, null, null);
                next_open = true;
            }
            const side_height = @max(view.next.len, view.extra_next.len);
            const more = try std.fmt.allocPrint(allocator, "+{d} more (?height={d})", .{ hidden, side_height });
            defer allocator.free(more);
            const href = try std.fmt.allocPrint(allocator, "/{s}/{s}?height={d}", .{ league_slug, view.team.abbrev, side_height });
            defer allocator.free(href);
            try render.writeHtmlLine(w, allocator, more, cols, "dim", href);
        }
        if (next_open) any_shown = true;
    }
    if (!any_shown) {
        try w.writeByte('\n');
        try render.writeHtmlLine(w, allocator, "No games scheduled.", cols, null, null);
    }
    // Overflow sections are gone (Earlier/Later removed): extras surface
    // inside Last/Next above, and the footer query link below reaches
    // anything still hidden.
    try w.writeAll("</pre><nav>");
    // Day-flip prev/next `?date=` links (dated pages only; legacy views
    // keep the bare scores/json nav), mirroring the scoreboard nav.
    if (teamNavDates(allocator, view.date)) |nav| {
        defer allocator.free(nav.prev);
        defer allocator.free(nav.next);
        try w.print("<a href=\"/{s}/{s}?date={s}\">earlier</a>", .{ league_slug, view.team.abbrev, nav.prev });
        try w.print("<a href=\"/{s}/{s}\">today</a>", .{ league_slug, view.team.abbrev });
        try w.print("<a href=\"/{s}/{s}?date={s}\">later</a>", .{ league_slug, view.team.abbrev, nav.next });
    }
    try w.print("<a href=\"/{s}\">scores</a>", .{league_slug});
    try w.print("<a href=\"/api/v1/{s}/{s}\">json</a>", .{ league_slug, view.team.abbrev });
    {
        const shown_past_extra = @min(view.extra_past.len, height orelse 0);
        const shown_next_extra = @min(view.extra_next.len, height orelse 0);
        if (view.extra_past.len > shown_past_extra or view.extra_next.len > shown_next_extra) {
            try w.print("<a href=\"{s}\">more</a>", .{more_href});
        }
    }
    try writeScheduleNav(allocator, w, view, league_slug, .html, false);
    try render.closePageWithNav(w);
    return out.toOwnedSlice();
}

/// One schedule row plus its probable starter as HTML, shared by every
/// section so Today/Last/Next overflow all read the same.
fn writeTeamGameFullHtml(allocator: std.mem.Allocator, w: *std.Io.Writer, league_slug: []const u8, own_abbr: []const u8, game: schedule.GameRef, css: ?[]const u8, cols: usize) !void {
    const linked_note = game.id.len > 0 and game.probable.len > 0;
    if (linked_note) try w.writeAll("<span class=\"schedule-row\">");
    try teamGameHtml(allocator, w, league_slug, own_abbr, game, css, cols);
    if (game.probable.len > 0) {
        const line = try std.fmt.allocPrint(allocator, "  Probable: {s}", .{game.probable});
        defer allocator.free(line);
        try render.writeHtmlLine(w, allocator, line, cols, "dim", null);
    }
    if (linked_note) try w.writeAll("</span>");
}

/// One schedule row as HTML: the fitted line linking to the game view
/// (human slug address, numeric legacy fallback inside). Empty ids
/// (should not happen; the provider always sets one) render as a plain
/// line rather than a dead link.
fn teamGameHtml(allocator: std.mem.Allocator, w: *std.Io.Writer, league: []const u8, own_abbr: []const u8, game: schedule.GameRef, css: ?[]const u8, cols: usize) !void {
    const line = try vd.gameLine(allocator, game);
    defer allocator.free(line);
    const href = try vd.scheduleGameHref(allocator, league, own_abbr, game);
    defer allocator.free(href);
    try render.writeHtmlLine(w, allocator, line, cols, css, if (game.id.len > 0) href else null);
}

/// Wrapper with art on: existing callers keep rendering exactly as before.
pub fn teamHtml(allocator: std.mem.Allocator, view: schedule.TeamView, league_slug: []const u8, width: ?u16, height: ?u16) ![]u8 {
    return teamHtmlArt(allocator, view, league_slug, width, height, true);
}

const ScheduleRow = struct {
    game: schedule.GameRef,
    day: []const u8,

    fn init(allocator: std.mem.Allocator, game: schedule.GameRef) !ScheduleRow {
        const day = try vd.gameDay(allocator, game.date);
        return .{ .game = game, .day = if (core.date.validate(day)) day else "" };
    }

    fn lessThan(_: void, lhs: ScheduleRow, rhs: ScheduleRow) bool {
        // Unknown dates go last. For the same Eastern day, sort by the
        // feed's UTC timestamp (also orders the games in a doubleheader).
        if (lhs.day.len == 0) return false;
        if (rhs.day.len == 0) return true;
        return switch (std.mem.order(u8, lhs.day, rhs.day)) {
            .eq => std.mem.lessThan(u8, lhs.game.date, rhs.game.date),
            .lt => true,
            .gt => false,
        };
    }
};

const RunningRecord = struct {
    wins: usize = 0,
    losses: usize = 0,
    draws: usize = 0,

    fn add(self: *RunningRecord, game: schedule.GameRef) bool {
        // These are the provider's explicit final-result markers, not a
        // guess from the date or from scores on an unfinished game.
        if (!std.mem.eql(u8, game.state, "post") or game.our_score.len == 0 or game.opp_score.len == 0) return false;
        if (std.mem.startsWith(u8, game.result, "W ")) {
            self.wins += 1;
        } else if (std.mem.startsWith(u8, game.result, "L ")) {
            self.losses += 1;
        } else if (std.mem.startsWith(u8, game.result, "D ")) {
            self.draws += 1;
        } else return false;
        return true;
    }
};

fn interruption(status: []const u8) bool {
    for ([_][]const u8{ "Postponed", "PPD", "Canceled", "Cancelled", "Suspended", "Abandoned", "Delayed" }) |label| {
        if (std.ascii.startsWithIgnoreCase(status, label)) return true;
    }
    return false;
}

const ScheduleFormat = enum { text, html };

/// Show the schedule we actually have. TeamView has neither season coverage
/// nor a competition phase, so don't label the feed as a complete season or
/// split playoffs based on dates, opponents, or the league.
fn writeExpandedSchedule(allocator: std.mem.Allocator, w: *std.Io.Writer, view: schedule.TeamView, league: []const u8, format: ScheduleFormat, cols: usize, color: bool) !void {
    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    const temp = scratch.allocator();
    var rows: std.ArrayList(ScheduleRow) = .empty;
    var live = view.live;
    for ([_][]const schedule.GameRef{ view.extra_past, view.last, view.next, view.extra_next }) |games| {
        for (games) |scheduled| {
            var game = scheduled;
            if (view.live) |now| {
                if (now.id.len > 0 and std.mem.eql(u8, now.id, scheduled.id)) {
                    // Use the live join in place of the schedule's preview.
                    game = live orelse continue;
                    live = null;
                }
            }
            try rows.append(temp, try ScheduleRow.init(temp, game));
        }
    }
    if (live) |game| try rows.append(temp, try ScheduleRow.init(temp, game));
    std.mem.sort(ScheduleRow, rows.items, {}, ScheduleRow.lessThan);

    try w.writeByte('\n');
    try writeScheduleLine(allocator, w, format, "Available schedule (ET)", cols, color);
    if (rows.items.len == 0) {
        try writeScheduleLine(allocator, w, format, "No games scheduled.", cols, color);
        return;
    }
    try writeScheduleLine(allocator, w, format, "Running record is for games shown.", cols, color);

    var current_month: ?[]const u8 = null;
    var record: RunningRecord = .{};
    for (rows.items) |row| {
        const month = if (row.day.len == 0) "Date unknown" else row.day[0..7];
        if (current_month == null or !std.mem.eql(u8, current_month.?, month)) {
            try w.writeByte('\n');
            try writeScheduleLine(allocator, w, format, month, cols, color);
            current_month = month;
        }
        var game = row.game;
        if (interruption(game.status)) {
            // The upcoming formatter can carry a stale kickoff even when
            // ESPN says the game is postponed. Display its status instead.
            game.result = if (std.mem.eql(u8, game.state, "pre"))
                try temp.print("{s} {s} {s}", .{ if (std.mem.eql(u8, game.home_away, "away")) "at" else "vs", game.opponent_abbrev, game.status })
            else
                game.status;
        } else if (record.add(game)) {
            game.result = if (record.draws == 0)
                try temp.print("{s}  ({d}-{d})", .{ game.result, record.wins, record.losses })
            else
                try temp.print("{s}  ({d}-{d}-{d})", .{ game.result, record.wins, record.losses, record.draws });
        }
        switch (format) {
            .text => try writeTeamGameFull(allocator, w, league, view.team.abbrev, game, cols, color),
            .html => try writeTeamGameFullHtml(allocator, w, league, view.team.abbrev, game, if (std.mem.eql(u8, game.state, "in")) "live" else null, cols),
        }
    }
}

fn writeScheduleLine(allocator: std.mem.Allocator, w: *std.Io.Writer, format: ScheduleFormat, line: []const u8, cols: usize, color: bool) !void {
    switch (format) {
        .text => try table.writeLine(w, line, cols, null, color),
        .html => try render.writeHtmlLine(w, allocator, line, cols, null, null),
    }
}

fn writeScheduleNav(allocator: std.mem.Allocator, w: *std.Io.Writer, view: schedule.TeamView, league: []const u8, format: ScheduleFormat, expanded: bool) !void {
    const day = if (!view.date_is_today and core.date.validate(view.date)) view.date else null;
    const href = if (day) |date|
        try allocator.print("/{s}/{s}?date={s}{s}", .{ league, view.team.abbrev, date, if (expanded) "" else "&view=schedule" })
    else
        try allocator.print("/{s}/{s}{s}", .{ league, view.team.abbrev, if (expanded) "" else "?view=schedule" });
    defer allocator.free(href);
    const label = if (expanded) "overview" else "schedule";
    switch (format) {
        .text => try w.print("{s}: {s}\n", .{ label, href }),
        .html => {
            try w.writeAll("<a href=\"");
            try render.escapeInto(w, href);
            try w.print("\">{s}</a>", .{label});
        },
    }
}

/// Flagged-day section title: `Today:` on today's page, `On M/D:` on an
/// explicit `?date=` page so a flipped day never mislabels its games.
fn flaggedTitle(allocator: std.mem.Allocator, view: schedule.TeamView) ![]u8 {
    if (view.date_is_today) return allocator.dupe(u8, "Today:");
    const short = if (view.date.len >= 10) vd.shortDate(view.date) else view.date;
    return std.fmt.allocPrint(allocator, "On {s}:", .{short});
}

/// Prev/next page days for the footer day-flip links, via the same
/// `core.date.shift` the scoreboard footers use. Null when the view
/// carries no page day (legacy views) or the day won't shift, so those
/// pages keep their bare back-link with no links invented.
fn teamNavDates(allocator: std.mem.Allocator, day: []const u8) ?struct { prev: []u8, next: []u8 } {
    if (day.len == 0) return null;
    const prev = core.date.shift(allocator, day, -1) catch return null;
    errdefer allocator.free(prev);
    const next = core.date.shift(allocator, day, 1) catch return null;
    return .{ .prev = prev, .next = next };
}

/// JSON view. Validated through the shared `render.validatedJson` gate —
/// see it for why strict `z.serializeAndValidate` is unusable process-wide
/// (zchema's `cachedCompiled` cross-type cache bug, coordinator-owned
/// upstream fix in the external zchema dependency). Same wire format as
/// before, field for field.
pub fn renderJson(allocator: std.mem.Allocator, view: schedule.TeamView) ![]u8 {
    return render.validatedJson(schedule.TeamView, allocator, view);
}

fn testView() schedule.TeamView {
    return .{
        .league = "mlb",
        .league_name = "MLB",
        .team = .{
            .id = "22",
            .abbrev = "PHI",
            .name = "Philadelphia Phillies",
            .record_summary = "80-63",
            .standing_summary = "2nd in NL East",
        },
        .last = &.{.{
            .id = "401814694",
            .date = "2026-09-05T23:10Z",
            .opponent_abbrev = "NYM",
            .opponent_name = "New York Mets",
            .home_away = "home",
            .status = "Final",
            .state = "post",
            .our_score = "5",
            .opp_score = "3",
            .result = "W 5-3",
        }},
        .next = &.{
            .{
                .id = "live1",
                .date = "2026-09-07T17:05Z",
                .opponent_abbrev = "ATL",
                .opponent_name = "Atlanta Braves",
                .home_away = "home",
                .status = "9/7 - 1:05 PM EDT",
                .state = "pre",
                .result = "vs ATL 1:05 PM",
                .probable = "Jesus Luzardo",
            },
            .{
                .id = "401816844",
                .date = "2026-09-08T17:05Z",
                .opponent_abbrev = "ATL",
                .opponent_name = "Atlanta Braves",
                .home_away = "away",
                .status = "9/8 - 1:05 PM EDT",
                .state = "pre",
                .result = "at ATL 1:05 PM",
            },
        },
        .live = .{
            .id = "live1",
            .date = "2026-09-07T17:05Z",
            .opponent_abbrev = "ATL",
            .opponent_name = "Atlanta Braves",
            .home_away = "home",
            .status = "Top 7th",
            .state = "in",
            .our_score = "3",
            .opp_score = "2",
            .result = "3-2 Top 7th",
        },
    };
}

test "expanded team schedule groups the parsed fixture and counts only decided games" {
    const a = std.testing.allocator;
    var view = testView();
    view.date = "2026-09-07";
    view.date_is_today = false;
    var first = view.last[0];
    first.id = "101";
    first.date = "2026-09-01T01:10Z"; // August 31 in Eastern time.
    var draw = first;
    draw.id = "102";
    draw.date = "2026-09-02T17:10Z";
    draw.our_score = "2";
    draw.opp_score = "2";
    draw.result = "D 2-2";
    var lost = first;
    lost.id = "103";
    lost.date = "2026-09-06T17:10Z";
    lost.our_score = "1";
    lost.opp_score = "3";
    lost.result = "L 1-3";
    var postponed = lost;
    postponed.id = "104";
    postponed.date = "2026-09-03T17:10Z";
    postponed.status = "Postponed"; // A stale result must not count.
    var awaiting_reschedule = view.next[1];
    awaiting_reschedule.id = "106";
    awaiting_reschedule.date = "2026-09-04T17:10Z";
    awaiting_reschedule.status = "PPD";
    var upcoming = view.next[1];
    upcoming.id = "105";
    upcoming.date = "2026-10-02T17:10Z";
    upcoming.probable = "Starter & Co.";
    view.extra_past = &.{ draw, first };
    view.last = &.{ lost, postponed };
    view.next = &.{ awaiting_reschedule, view.next[0] };
    view.extra_next = &.{upcoming};

    const route = router.parse("/mlb/PHI?view=schedule&date=2026-09-07&height=1&width=100&art=off").team;
    const text = try renderRoute(a, view, route, .text, false);
    defer a.free(text);
    const html = try renderRoute(a, view, route, .html, false);
    defer a.free(html);
    for ([_][]const u8{ text, html }) |body| {
        var rest: []const u8 = body;
        for ([_][]const u8{
            "Available schedule (ET)",
            "2026-08\n",
            "08-31 vs NYM W 5-3  (1-0)",
            "2026-09\n",
            "09-02 vs NYM D 2-2  (1-0-1)",
            "09-03 vs NYM Postponed",
            "09-04 at ATL PPD",
            "09-06 vs NYM L 1-3  (1-1-1)",
            "09-07 vs ATL 3-2 Top 7th",
            "2026-10\n",
            "10-02 at ATL 1:05 PM",
        }) |line| {
            const found = std.mem.indexOf(u8, rest, line) orelse return error.TestExpectedEqual;
            rest = rest[found + line.len ..];
        }
        try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, body, "09-07 vs ATL"));
        try std.testing.expect(!std.mem.containsAtLeast(u8, body, 1, "Playoffs"));
        try std.testing.expect(!std.mem.containsAtLeast(u8, body, 1, "Last 5:"));
    }
    try std.testing.expect(std.mem.indexOf(u8, html, "href=\"/mlb/2026-08-31/nym-phi\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, html, "<span class=\"schedule-row\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, html, "Probable: Starter &amp; Co.") != null);
    try std.testing.expect(std.mem.indexOf(u8, html, "href=\"/mlb/PHI?date=2026-09-07\">overview") != null);
    try std.testing.expect(std.mem.indexOf(u8, html, "\x1b[") == null);

    const overview_route = router.parse("/mlb/PHI?date=2026-09-07&art=off").team;
    const overview = try renderRoute(a, view, overview_route, .html, false);
    defer a.free(overview);
    try std.testing.expect(std.mem.indexOf(u8, overview, "Last 5:") != null);
    try std.testing.expect(std.mem.indexOf(u8, overview, "href=\"/mlb/PHI?date=2026-09-07&amp;view=schedule\">schedule") != null);
    const json = try renderRoute(a, view, route, .json, false);
    defer a.free(json);
    const overview_json = try renderRoute(a, view, overview_route, .json, false);
    defer a.free(overview_json);
    try std.testing.expectEqualStrings(overview_json, json);
}

test "expanded team schedule can be empty" {
    const a = std.testing.allocator;
    const view: schedule.TeamView = .{ .league = "mlb", .league_name = "MLB", .team = .{ .id = "22", .abbrev = "PHI", .name = "Philadelphia Phillies" } };
    const route = router.parse("/mlb/PHI?view=schedule&art=off").team;
    const text = try renderRoute(a, view, route, .text, false);
    defer a.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "Available schedule (ET)\nNo games scheduled.") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "overview: /mlb/PHI") != null);
}

test "team text shows header, live, last, and next with probables" {
    const output = try renderText(std.testing.allocator, testView(), false, null, null);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "Philadelphia Phillies (PHI)") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "80-63") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "2nd in NL East") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "LIVE NOW") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "3-2 Top 7th") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "Last 5:") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "W 5-3") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "/mlb/2026-09-05/nym-phi") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "Probable: Jesus Luzardo") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "<html") == null);
    _ = try std.unicode.Utf8View.init(output);
}

test "team text honors height and colors live rows" {
    const capped = try renderText(std.testing.allocator, testView(), false, null, 1);
    defer std.testing.allocator.free(capped);
    try std.testing.expect(std.mem.indexOf(u8, capped, "+1 more (?height=2)") != null);
    try std.testing.expect(std.mem.indexOf(u8, capped, "09-08") == null);
    try std.testing.expect(std.mem.indexOf(u8, capped, "09-07") != null);

    const colored = try renderText(std.testing.allocator, testView(), true, null, null);
    defer std.testing.allocator.free(colored);
    try std.testing.expect(std.mem.indexOf(u8, colored, "\x1b[1;31m") != null);
    const plain = try renderText(std.testing.allocator, testView(), false, null, null);
    defer std.testing.allocator.free(plain);
    try std.testing.expect(std.mem.indexOf(u8, plain, "\x1b[") == null);
}

test "team text renders an empty view and honors width" {
    const empty: schedule.TeamView = .{
        // Artless league: no mark precedes the header, so the header
        // opens the pipe-less page.
        .league = "zzz",
        .league_name = "MLB",
        .team = .{ .id = "22", .abbrev = "PHI", .name = "Philadelphia Phillies" },
    };
    const output = try renderText(std.testing.allocator, empty, false, 80, null);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "No games scheduled.") != null);
    try std.testing.expect(std.mem.startsWith(u8, output, "Philadelphia Phillies (PHI)\n"));
    _ = try std.unicode.Utf8View.init(output);
    // Width honored: every fitted line stays within the 80 columns.
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        try std.testing.expect(table.textCells(line) <= 80);
    }
}

test "team HTML links and never carries ANSI" {
    const page = try teamHtml(std.testing.allocator, testView(), "mlb", null, null);
    defer std.testing.allocator.free(page);
    try std.testing.expect(std.mem.indexOf(u8, page, "<pre>") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<h1 id=\"content\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "Skip to content") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/scores\">") == null);
    // Schedule rows link to their game views; both last and next shown.
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/2026-09-05/nym-phi\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/2026-09-07/atl-phi\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "Last 5:") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "Next 5:") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/api/v1/mlb/PHI\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "\x1b[") == null);
    // Pipe-less like text: no rules or borders anywhere.
    for ([_][]const u8{ "┌", "├", "└", "│", "─" }) |rule| {
        try std.testing.expect(std.mem.indexOf(u8, page, rule) == null);
    }
    // Colored logo: SGR runs become rgb spans, never raw escapes.
    try std.testing.expect(std.mem.indexOf(u8, page, "38;5;") == null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<span style=\"color:rgb(") != null);

    const err = try @import("render.zig").errorBody(std.testing.allocator, "unknown team; see /api/v1/leagues", .html);
    defer std.testing.allocator.free(err);
    try std.testing.expect(std.mem.indexOf(u8, err, "unknown team") != null);
}

test "team JSON carries the schema marker and validates" {
    const output = try renderJson(std.testing.allocator, testView());
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "\"schema_version\": \"1\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "\"abbrev\": \"PHI\"") != null);
    // Full parse-back: `renderJson` validates through the shared
    // `render.validatedJson` gate, so the wire output must read back.
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const parsed = try std.json.parseFromSliceLeaky(schedule.TeamView, arena_state.allocator(), output, .{});
    try std.testing.expectEqualStrings("PHI", parsed.team.abbrev);
    try std.testing.expectEqual(@as(usize, 2), parsed.next.len);
    // Empty view validates too.
    const empty: schedule.TeamView = .{
        .league = "mlb",
        .league_name = "MLB",
        .team = .{ .id = "22", .abbrev = "PHI", .name = "Philadelphia Phillies" },
    };
    const empty_json = try renderJson(std.testing.allocator, empty);
    defer std.testing.allocator.free(empty_json);
    try std.testing.expect(std.mem.indexOf(u8, empty_json, "\"schema_version\": \"1\"") != null);
}

test "router team route carries display params" {
    const team = router.parse("/mlb/phi?width=90").team;
    try std.testing.expectEqualStrings("phi", team.abbr);
    try std.testing.expect(team.width.? == 90);
}

// one-line: team `?0` support. Additive section (sibling agent
// `views-depth` owns the box renderers above; only the 2-line header
// hooks touch existing functions).

/// Team one-line fallback (`?0`): everything about a team on one line.
///
/// Exact framed shape (`quiet == false`):
///   `{ABBR}[ {record}][  {standing}] | Last: {last} | Next: {next}[ | Live: {live}]`
/// - `{record}` / `{standing}` mirror the box's record line (`{record}  {standing}`,
///   each omitted when absent).
/// - `{last}` / `{next}` are the schedule `GameRef.result` display strings
///   (`"W 5-3"`, `"vs ATL 1:05 PM"`; falls back to `status` when `result` is
///   empty), comma-joined across all entries, or `none` when empty.
/// - ` | Live: {live}` appears only when `view.live` is present.
/// `quiet` drops the `{ABBR} ... | ` identity prefix, leaving the bare
/// `Last: ... | Next: ...[ | Live: ...]` segments. Color tints only the
/// `Live:` result (`1;31`); zero ANSI when `color` is off. Always ends in `\n`.
pub fn renderTextOneLine(arena: std.mem.Allocator, view: schedule.TeamView, color: bool, quiet: bool) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    errdefer out.deinit();
    const w = &out.writer;
    if (!quiet) {
        try w.writeAll(view.team.abbrev);
        if (view.team.record_summary) |record| {
            if (view.team.standing_summary) |standing| {
                try w.print(" {s}  {s}", .{ record, standing });
            } else {
                try w.print(" {s}", .{record});
            }
        } else if (view.team.standing_summary) |standing| {
            try w.print(" {s}", .{standing});
        }
        try w.writeAll(" | ");
    }
    try w.writeAll("Last: ");
    try writeResults(w, arena, view.last);
    try w.writeAll(" | Next: ");
    try writeResults(w, arena, view.next);
    if (view.live) |live| {
        try w.writeAll(" | Live: ");
        if (live.result.len > 0) {
            if (color) {
                try w.print("\x1b[1;31m{s}\x1b[0m", .{live.result});
            } else {
                try w.writeAll(live.result);
            }
        } else {
            const s = try tz.normalizeEastern(arena, live.status);
            defer arena.free(s);
            if (color) {
                try w.print("\x1b[1;31m{s}\x1b[0m", .{s});
            } else {
                try w.writeAll(s);
            }
        }
    }
    try w.writeByte('\n');
    return out.toOwnedSlice();
}

// one-line: comma-joined `result` (else `status`) list, or `none`.
// Empty results fall back to the ESPN status, folded to the generic ET
// convention like every other displayed row time.
fn writeResults(w: *std.Io.Writer, arena: std.mem.Allocator, games: []const schedule.GameRef) !void {
    if (games.len == 0) {
        try w.writeAll("none");
        return;
    }
    for (games, 0..) |game, i| {
        if (i > 0) try w.writeAll(", ");
        if (game.result.len > 0) {
            try w.writeAll(game.result);
        } else {
            const status = try tz.normalizeEastern(arena, game.status);
            defer arena.free(status);
            try w.writeAll(status);
        }
    }
}

// one-line: header-hook instant (next game first, then live, then first last);
// null when the view carries no games. Full timestamp (not the date
// prefix) so `zoneTag` can shift evening games to the Eastern day.
fn zoneDayFor(view: schedule.TeamView) ?[]const u8 {
    if (view.next.len > 0) return view.next[0].date;
    if (view.live) |live| return live.date;
    if (view.last.len > 0) return view.last[0].date;
    return null;
}

// one-line: `M/D ZONE` header tag via `tz.labelFor` (ET default), or "" when dateless.
// The hook day is the request day when the provider set one (the `?date=`
// page day, today by default); legacy views without a day fall back to the
// first-listed-game instant so their headers read exactly as before.
fn zoneTag(allocator: std.mem.Allocator, view: schedule.TeamView) ![]u8 {
    const day = if (view.date.len > 0) view.date else zoneDayFor(view) orelse return allocator.dupe(u8, "");
    const et = try vd.gameDay(allocator, day);
    defer allocator.free(et);
    return tz.labelFor(allocator, et, .et);
}

// one-line: tests (append-only block; box tests above belong to views-depth).
test "team one-line is a single compact line with no box rules" {
    const output = try renderTextOneLine(std.testing.allocator, testView(), false, false);
    defer std.testing.allocator.free(output);
    try std.testing.expectEqualStrings("PHI 80-63  2nd in NL East | Last: W 5-3 | Next: vs ATL 1:05 PM, at ATL 1:05 PM | Live: 3-2 Top 7th\n", output);
    _ = try std.unicode.Utf8View.init(output);
}

test "team one-line honors quiet framing and strips color when off" {
    const quiet = try renderTextOneLine(std.testing.allocator, testView(), false, true);
    defer std.testing.allocator.free(quiet);
    try std.testing.expectEqualStrings("Last: W 5-3 | Next: vs ATL 1:05 PM, at ATL 1:05 PM | Live: 3-2 Top 7th\n", quiet);
    for ([_][]const u8{ "┌", "├", "└", "│", "─" }) |rule| {
        try std.testing.expect(std.mem.indexOf(u8, quiet, rule) == null);
    }
    try std.testing.expect(std.mem.indexOf(u8, quiet, "\x1b[") == null);

    const colored = try renderTextOneLine(std.testing.allocator, testView(), true, false);
    defer std.testing.allocator.free(colored);
    try std.testing.expect(std.mem.indexOf(u8, colored, "\x1b[1;31m3-2 Top 7th\x1b[0m") != null);

    const empty: schedule.TeamView = .{
        .league = "mlb",
        .league_name = "MLB",
        .team = .{ .id = "22", .abbrev = "PHI", .name = "Philadelphia Phillies" },
    };
    const bare = try renderTextOneLine(std.testing.allocator, empty, false, false);
    defer std.testing.allocator.free(bare);
    try std.testing.expectEqualStrings("PHI | Last: none | Next: none\n", bare);
}

test "team game lines and zone tag use the Eastern calendar day" {
    // 2026-09-14T00:20Z is Sept 13, 8:20 PM ET: the UTC date prefix alone
    // would read 09-14. GameRef.date stays the true instant; display shifts.
    const late = schedule.GameRef{
        .id = "x",
        .date = "2026-09-14T00:20Z",
        .opponent_abbrev = "NYG",
        .opponent_name = "New York Giants",
        .home_away = "away",
        .status = "9/13 - 8:20 PM EDT",
        .state = "pre",
        .result = "vs NYG 8:20 PM",
    };
    const line = try vd.gameLine(std.testing.allocator, late);
    defer std.testing.allocator.free(line);
    try std.testing.expect(std.mem.startsWith(u8, line, "09-13 "));
    // Date-only strings (no time to shift) pass through untouched.
    const dated = schedule.GameRef{
        .id = "y",
        .date = "2026-09-08",
        .opponent_abbrev = "NYG",
        .opponent_name = "New York Giants",
        .home_away = "home",
        .status = "Final",
        .state = "post",
        .result = "W 5-3",
    };
    const line2 = try vd.gameLine(std.testing.allocator, dated);
    defer std.testing.allocator.free(line2);
    try std.testing.expect(std.mem.startsWith(u8, line2, "09-08 "));
    // The header tag shifts too: next game is the 8:20 PM ET kickoff.
    var view = testView();
    view.live = null;
    view.last = &.{};
    view.next = &.{late};
    const tag = try zoneTag(std.testing.allocator, view);
    defer std.testing.allocator.free(tag);
    try std.testing.expectEqualStrings("9/13 ET", tag);
}

test "team box headers carry the zone label" {
    const text = try renderText(std.testing.allocator, testView(), false, null, null);
    defer std.testing.allocator.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "Philadelphia Phillies (PHI)  9/7 ET") != null);
    const page = try teamHtml(std.testing.allocator, testView(), "mlb", null, null);
    defer std.testing.allocator.free(page);
    try std.testing.expect(std.mem.indexOf(u8, page, "9/7 ET") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "\x1b[") == null);
}

test "dated team pages head with the request day and flip days" {
    // The header tags the request day (not the first-listed game), the
    // flagged section reads `On M/D:` (never a stale `Today:`), and the
    // footer carries prev/next `?date=` links in both formats.
    var view = testView();
    view.date = "2026-09-05";
    view.date_is_today = false;
    var next = [_]schedule.GameRef{ view.next[0], view.next[1] };
    next[0].today = true;
    view.next = &next;
    const text = try renderText(std.testing.allocator, view, false, null, null);
    defer std.testing.allocator.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "Philadelphia Phillies (PHI)  9/5 ET") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "9/7 ET") == null);
    try std.testing.expect(std.mem.indexOf(u8, text, "On 09-05:") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "Today:") == null);
    try std.testing.expect(std.mem.indexOf(u8, text, "/mlb/PHI?date=2026-09-04    /mlb/PHI?date=2026-09-06") != null);
    _ = try std.unicode.Utf8View.init(text);
    const page = try teamHtml(std.testing.allocator, view, "mlb", null, null);
    defer std.testing.allocator.free(page);
    try std.testing.expect(std.mem.indexOf(u8, page, "9/5 ET") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "On 09-05:") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/PHI?date=2026-09-04\">earlier</a>") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/PHI\">today</a>") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/PHI?date=2026-09-06\">later</a>") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "\x1b[") == null);
    _ = try std.unicode.Utf8View.init(page);
    // Legacy views (no page day) keep the bare back-link: no day-flip
    // links invented, `Today:` title intact.
    const bare = try renderText(std.testing.allocator, testView(), false, null, null);
    defer std.testing.allocator.free(bare);
    try std.testing.expect(std.mem.indexOf(u8, bare, "?date=") == null);
    const bare_page = try teamHtml(std.testing.allocator, testView(), "mlb", null, null);
    defer std.testing.allocator.free(bare_page);
    try std.testing.expect(std.mem.indexOf(u8, bare_page, "earlier</a>") == null);
    try std.testing.expect(std.mem.indexOf(u8, bare_page, "later</a>") == null);
}
// depth: full-season overflow sections (appended; existing tests above untouched).
fn depthOverflowView() schedule.TeamView {
    var view = testView();
    view.extra_past = &.{
        .{
            .id = "old1",
            .date = "2026-09-04T19:05Z",
            .opponent_abbrev = "NYM",
            .opponent_name = "New York Mets",
            .home_away = "away",
            .status = "Final",
            .state = "post",
            .our_score = "2",
            .opp_score = "4",
            .result = "L 2-4",
        },
    };
    view.extra_next = &.{
        .{
            .id = "fut1",
            .date = "2026-09-09T19:05Z",
            .opponent_abbrev = "NYM",
            .opponent_name = "New York Mets",
            .home_away = "home",
            .status = "9/9 - 3:05 PM EDT",
            .state = "pre",
            .result = "vs NYM 3:05 PM",
            .probable = "Ranger Suarez",
        },
    };
    return view;
}

test "team depth overflow hides extras by default, height reveals with query links" {
    const output = try renderText(std.testing.allocator, depthOverflowView(), false, null, null);
    defer std.testing.allocator.free(output);
    // No Earlier/Later sections: overflow hides behind trailers + footer.
    try std.testing.expect(std.mem.indexOf(u8, output, "Earlier:") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "Later:") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "/mlb/2026-09-04/phi-nym") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "/mlb/2026-09-09/nym-phi") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "+1 more (?height=1)  /mlb/PHI?height=1") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "+1 more (?height=2)  /mlb/PHI?height=2") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "more: /mlb/PHI?height=2") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "\x1b[") == null);
    _ = try std.unicode.Utf8View.init(output);
    // Pipe-less document style: rows carry the fitted line only, with
    // no box borders anywhere in the page.
    for ([_][]const u8{ "│", "┌", "└", "├", "─" }) |rule| {
        try std.testing.expect(std.mem.indexOf(u8, output, rule) == null);
    }
    // Explicit height reveals the overflow rows with pointers intact.
    const tall = try renderText(std.testing.allocator, depthOverflowView(), false, null, 9);
    defer std.testing.allocator.free(tall);
    try std.testing.expect(std.mem.indexOf(u8, tall, "L 2-4") != null);
    try std.testing.expect(std.mem.indexOf(u8, tall, "/mlb/2026-09-04/phi-nym") != null);
    try std.testing.expect(std.mem.indexOf(u8, tall, "Probable: Ranger Suarez") != null);
    var lines = std.mem.splitScalar(u8, tall, '\n');
    var found = false;
    while (lines.next()) |line| {
        if (std.mem.indexOf(u8, line, "/mlb/2026-09-09/nym-phi") == null) continue;
        found = true;
        try std.testing.expectEqualStrings("09-09 vs NYM 3:05 PM  /mlb/2026-09-09/nym-phi", line);
    }
    try std.testing.expect(found);
    // Fully revealed: no trailers, no footer query link.
    try std.testing.expect(std.mem.indexOf(u8, tall, "more:") == null);
    try std.testing.expect(std.mem.indexOf(u8, tall, "+1 more") == null);

    const bare = try renderText(std.testing.allocator, testView(), false, null, null);
    defer std.testing.allocator.free(bare);
    try std.testing.expect(std.mem.indexOf(u8, bare, "Earlier:") == null);
    try std.testing.expect(std.mem.indexOf(u8, bare, "Later:") == null);
    _ = try std.unicode.Utf8View.init(bare);
}

test "team depth overflow honors height with trailers" {
    var refs = [_]schedule.GameRef{
        .{ .id = "f1", .date = "2026-09-09T19:05Z", .opponent_abbrev = "NYM", .opponent_name = "New York Mets", .home_away = "home", .status = "pre", .state = "pre", .result = "vs NYM" },
        .{ .id = "f2", .date = "2026-09-10T19:05Z", .opponent_abbrev = "NYM", .opponent_name = "New York Mets", .home_away = "home", .status = "pre", .state = "pre", .result = "vs NYM" },
        .{ .id = "f3", .date = "2026-09-11T19:05Z", .opponent_abbrev = "NYM", .opponent_name = "New York Mets", .home_away = "home", .status = "pre", .state = "pre", .result = "vs NYM" },
    };
    var view = testView();
    view.extra_next = &refs;
    const capped = try renderText(std.testing.allocator, view, false, null, 2);
    defer std.testing.allocator.free(capped);
    try std.testing.expect(std.mem.indexOf(u8, capped, "/mlb/2026-09-09/nym-phi") != null);
    try std.testing.expect(std.mem.indexOf(u8, capped, "/mlb/2026-09-10/nym-phi") != null);
    try std.testing.expect(std.mem.indexOf(u8, capped, "/mlb/2026-09-11/nym-phi") == null);
    try std.testing.expect(std.mem.indexOf(u8, capped, "+1 more (?height=3)") != null);
    _ = try std.unicode.Utf8View.init(capped);
}

test "team today section leads with flagged rows, skips them below" {
    var view = testView();
    var next = [_]schedule.GameRef{ view.next[0], view.next[1] };
    next[0].today = true;
    view.next = &next;
    const output = try renderText(std.testing.allocator, view, false, null, null);
    defer std.testing.allocator.free(output);
    // Today opens before Last, carries the flagged game once with link.
    const today_at = std.mem.indexOf(u8, output, "Today:").?;
    const last_at = std.mem.indexOf(u8, output, "Last 5:").?;
    const next_at = std.mem.indexOf(u8, output, "Next 5:").?;
    try std.testing.expect(today_at < last_at);
    try std.testing.expect(last_at < next_at);
    try std.testing.expect(std.mem.indexOf(u8, output, "09-07 vs ATL 1:05 PM  /mlb/2026-09-07/atl-phi") != null);
    var count: usize = 0;
    var cursor: usize = 0;
    while (std.mem.indexOfPos(u8, output, cursor, "09-07 vs ATL 1:05 PM")) |at| {
        count += 1;
        cursor = at + 1;
    }
    try std.testing.expectEqual(@as(usize, 1), count);
    // Next 5 shows the unflagged game only.
    try std.testing.expect(std.mem.indexOf(u8, output[next_at..], "09-08 at ATL 1:05 PM") != null);
    try std.testing.expect(std.mem.indexOf(u8, output[next_at..], "09-07 vs ATL") == null);
    _ = try std.unicode.Utf8View.init(output);
    const page = try teamHtml(std.testing.allocator, view, "mlb", null, null);
    defer std.testing.allocator.free(page);
    try std.testing.expect(std.mem.indexOf(u8, page, "Today:") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/2026-09-07/atl-phi\">09-07 vs ATL 1:05 PM</a>") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "\x1b[") == null);
}

test "team depth overflow html links and escapes, never ansi" {
    // Copy the overflow row onto the stack before mutating: the fixture
    // slices point at comptime-known (read-only) memory.
    var refs = [_]schedule.GameRef{depthOverflowView().extra_next[0]};
    refs[0].probable = "A & B <ace>";
    var view = depthOverflowView();
    view.extra_next = &refs;
    const page = try teamHtml(std.testing.allocator, view, "mlb", null, null);
    defer std.testing.allocator.free(page);
    // No Earlier/Later sections: overflow hides behind trailers + footer.
    try std.testing.expect(std.mem.indexOf(u8, page, "Earlier:") == null);
    try std.testing.expect(std.mem.indexOf(u8, page, "Later:") == null);
    try std.testing.expect(std.mem.indexOf(u8, page, "/mlb/2026-09-04/phi-nym") == null);
    try std.testing.expect(std.mem.indexOf(u8, page, "/mlb/2026-09-09/nym-phi") == null);
    try std.testing.expect(std.mem.indexOf(u8, page, ">more</a>") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "\x1b[") == null);
    _ = try std.unicode.Utf8View.init(page);
    // Explicit height reveals the overflow rows with links and escapes.
    const tall = try teamHtml(std.testing.allocator, view, "mlb", null, 9);
    defer std.testing.allocator.free(tall);
    try std.testing.expect(std.mem.indexOf(u8, tall, "<a href=\"/mlb/2026-09-04/phi-nym\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, tall, "<a href=\"/mlb/2026-09-09/nym-phi\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, tall, "A &amp; B &lt;ace&gt;") != null);
    try std.testing.expect(std.mem.indexOf(u8, tall, ">more</a>") == null);

    const bare = try teamHtml(std.testing.allocator, testView(), "mlb", null, null);
    defer std.testing.allocator.free(bare);
    try std.testing.expect(std.mem.indexOf(u8, bare, "Earlier:") == null);
    try std.testing.expect(std.mem.indexOf(u8, bare, "Later:") == null);
}

test "team depth overflow rides the json wire format additively" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const output = try renderJson(arena, depthOverflowView());
    try std.testing.expect(std.mem.indexOf(u8, output, "extra_past") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "extra_next") != null);
    const parsed = try std.json.parseFromSliceLeaky(schedule.TeamView, arena, output, .{});
    try std.testing.expectEqual(@as(usize, 1), parsed.extra_past.len);
    try std.testing.expectEqual(@as(usize, 1), parsed.extra_next.len);
    try std.testing.expectEqualStrings("old1", parsed.extra_past[0].id);
    // Payloads without the fields still parse (additive defaults).
    const legacy = try std.json.parseFromSliceLeaky(schedule.TeamView, arena, try renderJson(arena, testView()), .{});
    try std.testing.expectEqual(@as(usize, 0), legacy.extra_past.len);
    try std.testing.expectEqual(@as(usize, 0), legacy.extra_next.len);
}

test "team trailers hint at ?height= and empty results read ET" {
    // Capped Next tail names the height that lists everything.
    const capped = try renderText(std.testing.allocator, testView(), false, null, 1);
    defer std.testing.allocator.free(capped);
    try std.testing.expect(std.mem.indexOf(u8, capped, "+1 more (?height=2)") != null);
    const page = try teamHtml(std.testing.allocator, testView(), "mlb", null, 1);
    defer std.testing.allocator.free(page);
    try std.testing.expect(std.mem.indexOf(u8, page, "+1 more (?height=2)") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "\x1b[") == null);
    // Empty results fall back to the ESPN status, folded to generic ET.
    var view = testView();
    var next = [_]schedule.GameRef{ view.next[0], view.next[1] };
    next[0].result = "";
    next[0].status = "9/7 - 1:05 PM EDT";
    next[1].result = "";
    next[1].status = "1/15 - 7:00 PM EST";
    view.next = &next;
    view.last = &.{};
    view.live = null;
    const quiet = try renderTextOneLine(std.testing.allocator, view, false, true);
    defer std.testing.allocator.free(quiet);
    try std.testing.expect(std.mem.indexOf(u8, quiet, "9/7 - 1:05 PM ET, 1/15 - 7:00 PM ET") != null);
    try std.testing.expect(std.mem.indexOf(u8, quiet, "EDT") == null);
    try std.testing.expect(std.mem.indexOf(u8, quiet, "EST") == null);
}

fn containsBraille(s: []const u8) bool {
    var i: usize = 0;
    while (i + 1 < s.len) : (i += 1) {
        if (s[i] == 0xE2 and s[i + 1] >= 0xA0 and s[i + 1] <= 0xA3) return true;
    }
    return false;
}

test "art off strips the team logo, header leads with no dangling blank" {
    const arena = std.testing.allocator;
    // Precondition: PHI really ships a mark, so the strip is meaningful.
    try std.testing.expect(core.art.teamArt("mlb", "PHI", .xs) != null);
    const view = testView();
    const on = try renderText(arena, view, false, null, null);
    defer arena.free(on);
    try std.testing.expect(containsBraille(on));
    const off = try renderTextArt(arena, view, false, null, null, false);
    defer arena.free(off);
    try std.testing.expect(!containsBraille(off));
    _ = try std.unicode.Utf8View.init(off);
    // No dangling blank art row: the header opens the page.
    try std.testing.expect(std.mem.startsWith(u8, off, "Philadelphia Phillies (PHI)"));
    // Layout intact: art-off equals art-on minus the leading mark block
    // (braille lines plus the single blank breathing row after them).
    var header_at: usize = 0;
    var on_lines = std.mem.splitScalar(u8, on, '\n');
    while (on_lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "Philadelphia Phillies (PHI)")) break;
        header_at += line.len + 1;
    }
    try std.testing.expect(header_at < on.len);
    try std.testing.expectEqualStrings(on[header_at..], off);
    // Sections survive: record, live, last, next, probables.
    for ([_][]const u8{ "80-63", "LIVE NOW", "Last 5:", "Next 5:", "Probable: Jesus Luzardo" }) |token| {
        try std.testing.expect(std.mem.indexOf(u8, off, token) != null);
    }
    // Colored art-off skips the mark too (not just uncolors it).
    const off_color = try renderTextArt(arena, view, true, null, null, false);
    defer arena.free(off_color);
    try std.testing.expect(!containsBraille(off_color));
    try std.testing.expect(std.mem.indexOf(u8, off_color, "\x1b[1;31m") != null);
    // Art on is the default: the wrapper renders byte-identically.
    const explicit = try renderTextArt(arena, view, false, null, null, true);
    defer arena.free(explicit);
    try std.testing.expectEqualStrings(on, explicit);
}

test "art-off team HTML carries no marks, no logo spans" {
    const arena = std.testing.allocator;
    const view = testView();
    const page = try teamHtmlArt(arena, view, "mlb", null, null, false);
    defer arena.free(page);
    try std.testing.expect(!containsBraille(page));
    try std.testing.expect(std.mem.indexOf(u8, page, "rgb(") == null);
    try std.testing.expect(std.mem.indexOf(u8, page, "\x1b[") == null);
    try std.testing.expect(std.mem.indexOf(u8, page, "Philadelphia Phillies (PHI)") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/2026-09-05/nym-phi\">") != null);
    _ = try std.unicode.Utf8View.init(page);
    // Art on keeps its spans (precondition check, mirrors the text test).
    const on_page = try teamHtml(arena, view, "mlb", null, null);
    defer arena.free(on_page);
    if (core.art.teamArtColor("mlb", "PHI", .xs) != null) {
        try std.testing.expect(std.mem.indexOf(u8, on_page, "<span style=\"color:rgb(") != null);
    }
}

// Phase 3: team visible-text equality over hostile schedule strings.
// Every shared-composer row (`recordStandingsLine`, `gameLine` /
// `gameLineFull`, probable lines) must surface verbatim in the text page
// and as visible text (tags stripped, entities unescaped) in the HTML
// page. The text pointer suffix (`  /{league}/{date}/{slug}`, numeric
// legacy fallback inside) and the HTML link
// wrapping are chrome: strip the pointer before comparing with the
// linked HTML row.
fn hostileTeamView() schedule.TeamView {
    return .{
        .league = "mlb",
        .league_name = "MLB",
        .team = .{
            .id = "22",
            .abbrev = "PHI",
            .name = "Philadelphia\tPhillies\n& <Co> 漢字",
            .record_summary = "80-63",
            .standing_summary = "2nd in NL East",
        },
        .live = .{
            .id = "live1",
            .date = "2026-09-07T17:05Z",
            .opponent_abbrev = "ATL",
            .opponent_name = "Atlanta Braves",
            .home_away = "home",
            .status = "Top 7th",
            .state = "in",
            .our_score = "3",
            .opp_score = "2",
            .result = "3-2\nTop\t7th",
        },
        .last = &.{.{
            .id = "401814694",
            .date = "2026-09-05T23:10Z",
            .opponent_abbrev = "NYM",
            .opponent_name = "New York Mets",
            .home_away = "home",
            .status = "Final",
            .state = "post",
            .our_score = "5",
            .opp_score = "3",
            .result = "W 5-3 & <go> 漢字",
        }},
        .next = &.{
            .{
                .id = "today1",
                .date = "2026-09-07T17:05Z",
                .opponent_abbrev = "ATL",
                .opponent_name = "Atlanta Braves",
                .home_away = "home",
                .status = "9/7 - 1:05 PM EDT",
                .state = "pre",
                .result = "vs ATL\n1:05\tPM",
                .probable = "Jesus & <Luzardo>\nJr.",
                .today = true,
            },
            .{
                .id = "401816844",
                .date = "2026-09-08T17:05Z",
                .opponent_abbrev = "ATL",
                .opponent_name = "Atlanta Braves",
                .home_away = "away",
                .status = "9/8 - 1:05 PM EDT",
                .state = "pre",
                .result = "at ATL 1:05 PM",
            },
        },
        .extra_past = &.{.{
            .id = "old1",
            .date = "2026-09-04T19:05Z",
            .opponent_abbrev = "NYM",
            .opponent_name = "New York Mets",
            .home_away = "away",
            .status = "Final",
            .state = "post",
            .our_score = "2",
            .opp_score = "4",
            .result = "L 2-4",
        }},
        .extra_next = &.{.{
            // Empty id: no pointer in text, no link in HTML — the bare
            // row must still read identically on both surfaces.
            .id = "",
            .date = "2026-09-09T19:05Z",
            .opponent_abbrev = "NYM",
            .opponent_name = "New York Mets",
            .home_away = "home",
            .status = "9/9 - 3:05 PM EDT",
            .state = "pre",
            .result = "vs NYM\t3:05 PM",
            .probable = "Ranger & <Suarez>",
        }},
    };
}

fn teamContainsLine(haystack: []const u8, needle: []const u8) bool {
    var it = std.mem.splitScalar(u8, haystack, '\n');
    while (it.next()) |line| if (std.mem.eql(u8, line, needle)) return true;
    return false;
}

test "hostile team schedule reads identically in text and HTML" {
    const arena = std.testing.allocator;
    const view = hostileTeamView();
    const cols: usize = 52;
    const text = try renderText(arena, view, false, null, 9);
    defer arena.free(text);
    const page = try teamHtml(arena, view, "mlb", null, 9);
    defer arena.free(page);
    _ = try std.unicode.Utf8View.init(text);
    _ = try std.unicode.Utf8View.init(page);
    try std.testing.expect(std.mem.indexOf(u8, text, "\x1b") == null);
    try std.testing.expect(std.mem.indexOf(u8, page, "\x1b") == null);
    // Visible HTML: the `<pre>` block with tags stripped and entities
    // unescaped, line for line.
    const seen = try vd.expectVisibleParity(arena, page);
    defer arena.free(seen);
    // Header and record ride the shared composers: identical folds.
    const tag = try zoneTag(arena, view);
    defer arena.free(tag);
    const header = try std.fmt.allocPrint(arena, "{s} ({s})  {s}", .{ view.team.name, view.team.abbrev, tag });
    defer arena.free(header);
    const fitted_header = try vd.fitLine(arena, header, cols, null, false);
    defer arena.free(fitted_header);
    try std.testing.expect(teamContainsLine(text, fitted_header));
    try std.testing.expect(teamContainsLine(seen, fitted_header));
    try std.testing.expect(std.mem.indexOf(u8, fitted_header, "\t") == null);
    try std.testing.expect(std.mem.indexOf(u8, fitted_header, "\n") == null);
    const rec = try vd.recordStandingsLine(arena, view.team.record_summary, view.team.standing_summary);
    defer if (rec) |line| arena.free(line);
    try std.testing.expect(rec != null);
    try std.testing.expect(teamContainsLine(text, rec.?));
    try std.testing.expect(teamContainsLine(seen, rec.?));
    // Every schedule row: text shows the pointer-suffixed line, HTML
    // links the bare row — both fold to the same visible string.
    const rows = [_]struct { game: schedule.GameRef, live: bool }{
        .{ .game = view.live.?, .live = true },
        .{ .game = view.last[0], .live = false },
        .{ .game = view.next[0], .live = false },
        .{ .game = view.next[1], .live = false },
        .{ .game = view.extra_past[0], .live = false },
        .{ .game = view.extra_next[0], .live = false },
    };
    for (rows) |item| {
        const base = try vd.gameLine(arena, item.game);
        defer arena.free(base);
        const fitted = try vd.fitLine(arena, base, cols, null, false);
        defer arena.free(fitted);
        _ = try std.unicode.Utf8View.init(fitted);
        if (item.live) {
            try std.testing.expect(teamContainsLine(text, fitted));
        } else {
            const full = try vd.gameLineFull(arena, "mlb", view.team.abbrev, item.game);
            defer arena.free(full);
            const fitted_full = try vd.fitLine(arena, full, cols, null, false);
            defer arena.free(fitted_full);
            try std.testing.expect(teamContainsLine(text, fitted_full));
            // Pointer chrome links the surfaces: strip it to reach the
            // bare row the HTML side links. A hostile row wider than the
            // frame truncates the pointer (the HTML link stays whole);
            // only suffix-strip when the full line fits.
            if (item.game.id.len > 0) {
                const want_href = try vd.scheduleGameHref(arena, "mlb", view.team.abbrev, item.game);
                defer arena.free(want_href);
                const pointer = try std.fmt.allocPrint(arena, "  {s}", .{want_href});
                defer arena.free(pointer);
                if (table.textCells(full) <= cols) {
                    try std.testing.expect(std.mem.endsWith(u8, fitted_full, pointer));
                    try std.testing.expectEqualStrings(fitted, fitted_full[0 .. fitted_full.len - pointer.len]);
                }
            } else {
                try std.testing.expectEqualStrings(fitted, fitted_full);
            }
        }
        try std.testing.expect(teamContainsLine(seen, fitted));
        if (item.game.probable.len > 0) {
            const pline = try std.fmt.allocPrint(arena, "  Probable: {s}", .{item.game.probable});
            defer arena.free(pline);
            const fitted_prob = try vd.fitLine(arena, pline, cols, null, false);
            defer arena.free(fitted_prob);
            try std.testing.expect(teamContainsLine(text, fitted_prob));
            try std.testing.expect(teamContainsLine(seen, fitted_prob));
        }
    }
    // Overflow semantics intact: flagged Today leads, height reveals the
    // extras, and nothing hides behind a trailer.
    try std.testing.expect(std.mem.indexOf(u8, text, "Today:") != null);
    try std.testing.expect(std.mem.indexOf(u8, seen, "Today:") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "L 2-4") != null);
    try std.testing.expect(std.mem.indexOf(u8, seen, "L 2-4") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "+1 more") == null);
    try std.testing.expect(std.mem.indexOf(u8, text, "more:") == null);
    try std.testing.expect(std.mem.indexOf(u8, seen, "&amp;") == null);
    try std.testing.expect(std.mem.indexOf(u8, seen, "&lt;") == null);
    try std.testing.expect(std.mem.indexOf(u8, seen, "\x1b[") == null);
}

test "family soccer team view renders draws, standing, and links in text and HTML" {
    // Per-sport team parity beyond baseball: a soccer side carries a
    // draws-leg record, a table standing, and no probable starters;
    // draws (`D 2-2`) read as results, never wins. Inline fixture only.
    const arena = std.testing.allocator;
    const cols: usize = 52;
    const team_view: schedule.TeamView = .{
        .league = "epl",
        .league_name = "Premier League",
        .team = .{
            .id = "110",
            .abbrev = "ARS",
            .name = "Arsenal",
            .record_summary = "18-3-5",
            .standing_summary = "1st in Premier League",
        },
        .last = &.{
            .{
                .id = "784120",
                .date = "2026-09-01T19:00Z",
                .opponent_abbrev = "CHE",
                .opponent_name = "Chelsea",
                .home_away = "away",
                .status = "Full Time",
                .state = "post",
                .our_score = "2",
                .opp_score = "2",
                .result = "D 2-2",
            },
        },
        .next = &.{
            .{
                .id = "784123",
                .date = "2026-09-08T19:00Z",
                .opponent_abbrev = "TOT",
                .opponent_name = "Tottenham Hotspur",
                .home_away = "home",
                .status = "9/8 - 3:00 PM EDT",
                .state = "pre",
                .result = "vs TOT 3:00 PM",
            },
        },
    };
    const text = try renderText(arena, team_view, false, null, null);
    defer arena.free(text);
    for ([_][]const u8{ "Arsenal (ARS)", "18-3-5", "1st in Premier League", "Last 5:", "D 2-2", "/epl/2026-09-01/ars-che", "Next 5:", "vs TOT 3:00 PM", "/epl/2026-09-08/tot-ars" }) |token| {
        try std.testing.expect(std.mem.indexOf(u8, text, token) != null);
    }
    try std.testing.expect(std.mem.indexOf(u8, text, "Probable:") == null);
    try std.testing.expect(std.mem.indexOf(u8, text, "\x1b[") == null);
    _ = try std.unicode.Utf8View.init(text);
    const page = try teamHtml(arena, team_view, "epl", null, null);
    defer arena.free(page);
    for ([_][]const u8{ "Arsenal (ARS)", "18-3-5", "D 2-2", "<a href=\"/epl/2026-09-01/ars-che\">", "<a href=\"/epl/2026-09-08/tot-ars\">" }) |token| {
        try std.testing.expect(std.mem.indexOf(u8, page, token) != null);
    }
    try std.testing.expect(std.mem.indexOf(u8, page, "\x1b[") == null);
    // Visible-text parity on the shared rows: record line plus both
    // schedule rows read identically after the pointer/link fold.
    const seen = try vd.expectVisibleParity(arena, page);
    defer arena.free(seen);
    const rec = try vd.recordStandingsLine(arena, team_view.team.record_summary, team_view.team.standing_summary);
    defer if (rec) |line| arena.free(line);
    try std.testing.expect(teamContainsLine(text, rec.?));
    try std.testing.expect(teamContainsLine(seen, rec.?));
    for ([2]schedule.GameRef{ team_view.last[0], team_view.next[0] }) |game| {
        const base = try vd.gameLine(arena, game);
        defer arena.free(base);
        const fitted = try vd.fitLine(arena, base, cols, null, false);
        defer arena.free(fitted);
        try std.testing.expect(teamContainsLine(seen, fitted));
        const full = try vd.gameLineFull(arena, "epl", team_view.team.abbrev, game);
        defer arena.free(full);
        const fitted_full = try vd.fitLine(arena, full, cols, null, false);
        defer arena.free(fitted_full);
        try std.testing.expect(teamContainsLine(text, fitted_full));
    }
}

// Slug-preferred schedule links: MLB duel rows link the human
// `/{league}/{date}/{duel}` address in text pointers and HTML anchors;
// the numeric fallback fires only when no abbr pair exists to name
// (nameless bouts — never MLB, where ESPN always ships abbreviations).
// Fixture-only, no ESPN.
test "team schedule rows prefer pretty hrefs with numeric fallback" {
    const arena = std.testing.allocator;
    const view = testView();
    const text = try renderText(arena, view, false, null, null);
    defer arena.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "/mlb/2026-09-05/nym-phi") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "/mlb/401814694") == null);
    const page = try teamHtml(arena, view, "mlb", null, null);
    defer arena.free(page);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/2026-09-05/nym-phi\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, page, "<a href=\"/mlb/401814694\">") == null);
    // Abbrev-less row: numeric legacy fallback on both surfaces.
    const nameless: schedule.TeamView = .{
        .league = "mlb",
        .league_name = "MLB",
        .team = .{ .id = "22", .abbrev = "PHI", .name = "Philadelphia Phillies" },
        .last = &.{.{
            .id = "401814694",
            .date = "2026-09-05T23:10Z",
            .opponent_abbrev = "",
            .opponent_name = "",
            .home_away = "",
            .status = "Final",
            .state = "post",
            .result = "W 5-3",
        }},
    };
    const fallback_text = try renderText(arena, nameless, false, null, null);
    defer arena.free(fallback_text);
    try std.testing.expect(std.mem.indexOf(u8, fallback_text, "/mlb/401814694") != null);
    const fallback_page = try teamHtml(arena, nameless, "mlb", null, null);
    defer arena.free(fallback_page);
    try std.testing.expect(std.mem.indexOf(u8, fallback_page, "<a href=\"/mlb/401814694\">") != null);
    try std.testing.expect(std.mem.indexOf(u8, fallback_text, "\x1b[") == null);
    try std.testing.expect(std.mem.indexOf(u8, fallback_page, "\x1b[") == null);
    _ = try std.unicode.Utf8View.init(text);
    _ = try std.unicode.Utf8View.init(page);
}
