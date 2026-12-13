pub const date = @import("date.zig");
pub const detail = @import("detail.zig");
pub const domain = @import("domain.zig");
pub const leagues = @import("leagues.zig");
pub const art = @import("art.zig");
pub const ink = @import("ink.zig");
pub const schedule = @import("schedule.zig");
pub const standings = @import("standings.zig");
pub const cache = @import("cache.zig");
pub const errors = @import("errors.zig");
pub const game_panels = @import("game_panels.zig");
pub const text_cells = @import("text_cells.zig");

/// Authoritative-404 predicate (`GameNotFound`/`TeamNotFound`/
/// `UnsupportedLeague`); see `errors.zig`.
pub const isNotFound = errors.isNotFound;

test {
    _ = date;
    _ = detail;
    _ = domain;
    _ = leagues;
    _ = art;
    _ = ink;
    _ = schedule;
    _ = standings;
    _ = cache;
    _ = errors;
    _ = game_panels;
    _ = text_cells;
}
