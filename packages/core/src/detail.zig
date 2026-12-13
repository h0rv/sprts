const std = @import("std");
const domain = @import("domain.zig");

/// Provider-neutral per-game detail view. Baseball-first in spirit but every
/// field name is sport-neutral (`period`, never `inning`).
///
/// Reunified: the line score is exactly `domain.LineScore` (identical
/// shape — one period's score for one side); this alias keeps every
/// `DetailLineScore` construction site compiling untouched.
pub const DetailLineScore = domain.LineScore;

/// Detail-side participant: exactly `domain.Participant` (identity fields
/// plus the per-period breakdown and hits/errors/record/probable — the
/// old mirror struct is reunified into the single scoreboard struct, so
/// this alias keeps every `DetailParticipant` site compiling untouched).
/// Wire change is additive-only: board payloads may now carry
/// hits/errors/probable (null when unset), detail payloads may now carry
/// `form` (null when unset); no field was renamed or removed.
pub const DetailParticipant = domain.Participant;

pub const DetailSituation = struct {
    balls: i64 = 0,
    strikes: i64 = 0,
    outs: i64 = 0,
    runners: []const []const u8 = &.{},
    batter: ?[]const u8 = null,
    pitcher: ?[]const u8 = null,
    last_play: ?[]const u8 = null,

    pub const jsonschema = .{
        .name = "DetailSituation",
        .description = "Live game situation: count, outs, occupied bases, matchup.",
        .fields = .{
            .runners = .{ .description = "Occupied bases as \"1st\", \"2nd\", \"3rd\"; empty when no runners." },
        },
    };
};

pub const DetailDecision = struct {
    outcome: []const u8,
    name: []const u8,

    pub const jsonschema = .{
        .name = "DetailDecision",
        .description = "A crediting decision: W, L, or SV plus the athlete name.",
    };
};

/// One starter in a batting lineup: order, position, name, and the
/// hitting line. Baseball-first in spirit (batOrder/positions come from
/// the provider's batting stat group); other sports leave `lineups` empty.
pub const DetailLineupEntry = struct {
    order: i64 = 0,
    position: []const u8 = "",
    name: []const u8 = "",
    hitting: []const u8 = "",
    runs: []const u8 = "",
    homeruns: []const u8 = "",
    rbis: []const u8 = "",
    walks: []const u8 = "",
    strikeouts: []const u8 = "",
    average: []const u8 = "",

    pub const jsonschema = .{
        .name = "DetailLineupEntry",
        .description = "One starter: batting order, position, name, hitting line.",
    };
};

/// One side's starting lineup plus the side's hitting total (H-AB).
pub const DetailLineup = struct {
    team: []const u8 = "",
    total: []const u8 = "",
    entries: []const DetailLineupEntry = &.{},

    pub const jsonschema = .{
        .name = "DetailLineup",
        .description = "One side's starting lineup in batting order.",
    };
};

pub const DetailScoringPlay = struct {
    period: []const u8,
    clock: ?[]const u8 = null,
    team: ?[]const u8 = null,
    kind: ?[]const u8 = null,
    text: []const u8,
    away_score: []const u8,
    home_score: []const u8,

    pub const jsonschema = .{
        .name = "DetailScoringPlay",
        .description = "One scoring play with the running score afterward. Clock, team abbreviation and scoring type (such as TD or FG) are supplied when known.",
    };
};

/// One play in the full play-by-play feed: same running-score shape as
/// a scoring play plus the clock text (football `0:00`-style, empty when
/// the provider ships none). Non-scoring plays ride here; `scoring_plays`
/// stays scoring-only for wire compat.
pub const DetailPlay = struct {
    period: []const u8,
    clock: []const u8 = "",
    text: []const u8,
    away_score: []const u8,
    home_score: []const u8,

    pub const jsonschema = .{
        .name = "DetailPlay",
        .description = "One play with period/clock text and the running score afterward.",
    };
};

pub const DetailGame = struct {
    schema_version: []const u8 = "1",
    id: []const u8,
    league: []const u8,
    league_name: []const u8,
    date: []const u8,
    state: []const u8,
    status: []const u8,
    /// Day-unique human id, copied from the board row the detail enriches
    /// (`{away}-{home}[-N]` for duels, `event-N` otherwise; see
    /// `domain.Game.slug`). Additive in JSON next to `id`, which stays the
    /// resolution address. Empty only when the board row carried none.
    slug: []const u8 = "",
    venue: ?[]const u8 = null,
    attendance: ?i64 = null,
    series: ?[]const u8 = null,
    /// TV broadcaster, copied from the scoreboard row (same ESPN payload,
    /// no extra fetch); null when the provider supplies none.
    network: ?[]const u8 = null,
    participants: []const DetailParticipant,
    situation: ?DetailSituation = null,
    decisions: []const DetailDecision = &.{},
    scoring_plays: []const DetailScoringPlay = &.{},
    /// Full play-by-play: every feed play (scoring or not) with
    /// period/clock text, chronological. Empty when the provider
    /// supplies no plays; renderers prefer this over `scoring_plays`
    /// when present (`scoring_plays` stays scoring-only for wire compat).
    plays: []const DetailPlay = &.{},
    /// Compact pitch-sequence lines for the live area (e.g. current
    /// at-bat type/velo/count); empty when the provider ships no
    /// pitch-level detail, which renderers skip.
    leaders: []const []const u8 = &.{},
    pitches: []const []const u8 = &.{},
    // depth: starting lineups in batting order, one side per entry.
    // Empty when the provider supplies no batting group; renderers
    // prefer this over leaders for baseball and skip it otherwise.
    lineups: []const DetailLineup = &.{},
    // depth: box-score team totals, one preformatted line per stat
    // (e.g. "ATL At Bats 35"). Empty when the provider supplies none;
    // renderers skip the section rather than erroring.
    team_stats: []const []const u8 = &.{},
    /// Injury report lines (e.g. "SEA Sam Darnold Doubtful (Hip)");
    /// empty when the provider supplies none.
    injuries: []const []const u8 = &.{},
    /// Home-team win probability from the last win-probability sample
    /// (e.g. "SEA 61.3%"); null when the provider supplies none.
    win_probability: ?[]const u8 = null,

    pub const jsonschema = .{
        .name = "DetailGame",
        .description = "Provider-neutral per-game detail: header, linescore data, live situation, decisions, scoring plays, leaders.",
        .fields = .{
            .schema_version = .{ .@"const" = "1" },
            .date = .{ .format = "date" },
            .slug = .{ .description = "Day-unique human id on the game date: {away}-{home}[-N] for duels, event-N otherwise. Additive; id stays the resolution address." },
            .venue = .{ .description = "Venue full name when the provider supplies one." },
            .attendance = .{ .description = "Ticketed attendance when the provider supplies it." },
            .series = .{ .description = "Series summary supplied by the provider; absent when not derivable." },
            .network = .{ .description = "TV broadcaster when the provider supplies one." },
            .leaders = .{ .description = "Short statistical leader strings, e.g. team totals and top performers." },
            .plays = .{ .description = "Full play-by-play with period/clock text when the provider supplies plays; empty otherwise." },
            .pitches = .{ .description = "Compact pitch-sequence lines for the live area when the provider supplies pitch detail; empty otherwise." },
            .injuries = .{ .description = "Injury report lines when the provider supplies them; absent otherwise." },
            .win_probability = .{ .description = "Home-team win probability when the provider supplies it." },
            .lineups = .{ .description = "Starting lineups in batting order when the provider supplies a batting group; absent otherwise." },
            .team_stats = .{ .description = "Box-score team total lines when the provider supplies them; absent otherwise." },
        },
    };
};

test "detail structs carry jsonschema names" {
    try std.testing.expectEqualStrings("LineScore", DetailLineScore.jsonschema.name);
    try std.testing.expectEqualStrings("Participant", DetailParticipant.jsonschema.name);
    try std.testing.expectEqualStrings("DetailSituation", DetailSituation.jsonschema.name);
    try std.testing.expectEqualStrings("DetailDecision", DetailDecision.jsonschema.name);
    try std.testing.expectEqualStrings("DetailScoringPlay", DetailScoringPlay.jsonschema.name);
    try std.testing.expectEqualStrings("DetailPlay", DetailPlay.jsonschema.name);
    try std.testing.expectEqualStrings("DetailLineupEntry", DetailLineupEntry.jsonschema.name);
    try std.testing.expectEqualStrings("DetailLineup", DetailLineup.jsonschema.name);
    try std.testing.expectEqualStrings("DetailGame", DetailGame.jsonschema.name);
}

test "game detail defaults to empty collections" {
    const game_detail: DetailGame = .{
        .id = "1",
        .league = "mlb",
        .league_name = "MLB",
        .date = "2026-09-06",
        .state = "pre",
        .status = "Scheduled",
        .participants = &.{},
    };
    try std.testing.expectEqualStrings("1", game_detail.schema_version);
    try std.testing.expect(game_detail.venue == null);
    try std.testing.expect(game_detail.network == null);
    try std.testing.expect(game_detail.situation == null);
    try std.testing.expectEqual(@as(usize, 0), game_detail.decisions.len);
    try std.testing.expectEqual(@as(usize, 0), game_detail.scoring_plays.len);
    try std.testing.expectEqual(@as(usize, 0), game_detail.plays.len);
    try std.testing.expectEqual(@as(usize, 0), game_detail.pitches.len);
    try std.testing.expectEqual(@as(usize, 0), game_detail.leaders.len);
    try std.testing.expectEqual(@as(usize, 0), game_detail.lineups.len);
    try std.testing.expectEqual(@as(usize, 0), game_detail.injuries.len);
    try std.testing.expect(game_detail.win_probability == null);
}

pub const LineupEntry = DetailLineupEntry;
pub const LineupSide = DetailLineup;
pub const LineScore = DetailLineScore;
pub const Situation = DetailSituation;
pub const Decision = DetailDecision;
pub const ScoringPlay = DetailScoringPlay;
pub const Play = DetailPlay;
pub const GameDetail = DetailGame;

test "detail plays and pitches default empty and round-trip additively" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const game_detail: DetailGame = .{
        .id = "1",
        .league = "mlb",
        .league_name = "MLB",
        .date = "2026-09-06",
        .state = "post",
        .status = "Final",
        .participants = &.{},
        .plays = &.{.{
            .period = "7th Inning",
            .clock = "",
            .text = "Hill homered to left.",
            .away_score = "1",
            .home_score = "3",
        }},
        .pitches = &.{"FF 94mph (0-1)"},
    };
    const raw = try std.json.Stringify.valueAlloc(arena, game_detail, .{});
    try std.testing.expect(std.mem.indexOf(u8, raw, "\"plays\":") != null);
    try std.testing.expect(std.mem.indexOf(u8, raw, "\"pitches\":") != null);
    const parsed = try std.json.parseFromSliceLeaky(DetailGame, arena, raw, .{});
    try std.testing.expectEqual(@as(usize, 1), parsed.plays.len);
    try std.testing.expectEqualStrings("7th Inning", parsed.plays[0].period);
    try std.testing.expectEqual(@as(usize, 1), parsed.pitches.len);
    // Legacy payloads without the new keys still parse (additive defaults).
    const legacy = try std.json.parseFromSliceLeaky(
        DetailGame,
        arena,
        "{\"id\":\"1\",\"league\":\"mlb\",\"league_name\":\"MLB\",\"date\":\"2026-09-06\",\"state\":\"post\",\"status\":\"Final\",\"participants\":[]}",
        .{},
    );
    try std.testing.expectEqual(@as(usize, 0), legacy.plays.len);
    try std.testing.expectEqual(@as(usize, 0), legacy.pitches.len);
    // Lineup entries carry the new homeruns column defaulted empty.
    const entry: DetailLineupEntry = .{ .order = 1, .position = "CF", .name = "Test", .hitting = "2-4" };
    try std.testing.expectEqualStrings("", entry.homeruns);
}
