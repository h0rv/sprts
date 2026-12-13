# sprts

Check live sports scores in your terminal. Use `curl` for a quick result or `sprts-tui` to move between games with the keyboard. The same server also serves HTML and JSON.

![Animated preview of the basketball lead chart and football field, with sample scores](assets/panels.gif)

[Watch the terminal demo](assets/demo.gif).

## Try it

No install needed. The live server answers curl and browsers alike.

```sh
curl https://sprts.horv.co/mlb
curl 'https://sprts.horv.co/mlb?date=2026-09-06'
curl https://sprts.horv.co/api/v1/mlb
curl -N 'https://sprts.horv.co/mlb?stream=sse'
```

## Interfaces

* Web: open `https://sprts.horv.co/mlb` in a browser for the same scores with clickable links.
* TUI: `sprts-tui` puts the scores in your terminal. Press `c` to show only games whose score or status changed on the latest refresh. Live league pages in the browser have a Changes only button.
* API: `/api/v1/mlb` returns the same board as JSON, and `/openapi.json` describes every route.
* SSE: `?stream=sse` streams the text board for `curl -N`, and `/mlb/tour` plays that stream in a browser terminal.

## Shell client

The basic `sprts` commands need only curl. Download the shell client from the latest release. Make sure `~/.local/bin` is on your `PATH`.

```sh
mkdir -p ~/.local/bin
curl -fsSLo ~/.local/bin/sprts https://github.com/h0rv/sprts/releases/latest/download/sprts
chmod +x ~/.local/bin/sprts
```

If you cloned the repo, you can install it with `install -m755 tools/sprts ~/.local/bin/sprts` instead.

```sh
sprts mlb
sprts mlb 2026-09-06
sprts watch mlb
```

### A team banner for your terminal

![The Sixers logo in the terminal greeting and Claude Code banner, with sample scores](assets/team-banner.gif)

The `sprts` commands below use curl and jq. The Sixers are the default pick. A team pick shows its record, standing, any live game, its last three results and its next two games. A league pick shows today's slate. You can mix them.

```sh
sprts card nba/phi                    # Large team logo and game info
sprts brief                           # Compact Sixers results and schedule
sprts brief --date yesterday nba/phi  # Only yesterday's Sixers game
sprts live nba nhl                    # Only games in progress
sprts follow nba/phi nfl/phi          # Print score and state changes
alias sixers='sprts card nba/phi'
```

#### Show scores when your terminal opens

Once `sprts` and `jq` are on your `PATH`, copy the block for your shell into the file below. Replace the picks with the teams and leagues you follow. Put the team whose logo you want first.

**Bash or Zsh:** Add this to `~/.bashrc` or `~/.zshrc`. If your terminal opens Bash as a login shell and `~/.bash_profile` does not load `~/.bashrc`, add it to `~/.bash_profile` instead.

```sh
export SPRTS_PICKS='nba/phi nhl/phi nfl'
if [[ $- == *i* && -t 1 ]] && command -v sprts >/dev/null 2>&1; then
  sprts greet
fi
```

**Fish:** Add this to `~/.config/fish/config.fish` (or `$XDG_CONFIG_HOME/fish/config.fish` if set).

```fish
if status is-interactive; and isatty stdout; and command -q sprts
    set -gx SPRTS_PICKS 'nba/phi nhl/phi nfl'
    sprts greet
end
```

Open a new terminal tab to try it. `sprts greet` shows cached scores and refreshes them in the background, so the first tab may be quiet. Run `sprts card nba/phi` to see a card right away. For a smaller greeting, replace `sprts greet` with `sprts greet --compact`. For a single line, use `sprts status`.

### Scores in Claude Code or tmux

```sh
SPRTS_PICKS=nba/phi sprts claude
```

This puts the team logo, latest score and next game in the Claude Code banner for that session. It does not change your settings files or send anything to the model. If you already have a status line, you can call `SPRTS_COLOR=1 sprts banner nba/phi` from it. Use `sprts status` when you want one line without the logo.

```tmux
set -g status-right '#(sprts status nba/phi)'
```

The GIF shows sample scores and a preview of the Claude Code banner. Record it again with `mise exec -- node demo/record-banner.mjs`.

## TUI client

Linux or macOS, installs to `~/.local/bin/sprts-tui`:

```sh
curl -fsSL https://raw.githubusercontent.com/h0rv/sprts/main/apps/cli/scripts/install.sh | sh
```

```sh
sprts-tui                  # full screen when output is a terminal
sprts-tui mlb              # one league
sprts-tui mlb --plain      # print and exit
sprts-tui --date tomorrow  # another day
```

Keys: j and k move, h and l change the day, enter opens a game or team, s shows standings, slash filters, r refreshes, q quits.

## Run the server

```sh
mise install
mise run serve
```

The server listens on port 8080. Set `PORT` or `SPRTS_PORT` to change it, and `SPRTS_HOST` to change the address. With Docker:

```sh
docker build -t sprts .
docker run --rm -p 8080:8080 sprts
```

`/healthz` returns 200 when the server is up.

## Routes

* `/` and `/all`: every league today.
* `/{league}`: one scoreboard, as in `/mlb`.
* `/{league}/{id}`: one game, with period scores, plays and team stats. Live football shows field position when supplied. Basketball shows a lead chart when the scoring feed supports it.
* `/{league}/{abbr}`: one team, as in `/mlb/phi`. Add `?view=schedule` for available games by month and a running record.
* `/nfl/schedule`: the current NFL season by week and playoff round. Use `/nfl/2025/schedule` for a past season.
* `/{league}/{id}?plays=scoring`: show scoring plays instead of every play in text or HTML. Add `&height=20` to see up to 20 plays.
* `/{league}/standings`: the current table.
* `/{league}/teams`: team names and abbreviations. Open a row to see the schedule. For JSON, use `/api/v1/{league}/teams`.
* `/{league}/{abbr}/mark`: a team logo in terminal text. Add `?color=1` for color or `?size=xs` for the small banner mark.
* `/api/v1/...`: the same shapes as JSON.
* `/openapi.json`, `/docs`, `/llms.txt`: spec, reference, and agent guide.
* `/:help`: the full route and flag list, in the terminal too.

Flags: `?date=YYYY-MM-DD`, `?week=N` for football, `?0` for one line output, `?format=text|html`, `?color=0`, `?art=off`, `?stream=sse`. Date words like `today` and `tomorrow` also work.

## Team shortcuts

Shell-alias friendly redirects for one team's games. Each answers a 302
to the game (follow it with `curl -L`); an existing team never 404s —
with nowhere to point, the shortcut falls back to the team page itself.

```sh
# Last Phillies game: live right now when one is on, else the most recent final
curl -L https://sprts.horv.co/mlb/phi/last
alias lastphils='curl -Ls https://sprts.horv.co/mlb/phi/last'

# Next scheduled Phillies game
curl -L https://sprts.horv.co/mlb/phi/next
alias nextphils='curl -Ls https://sprts.horv.co/mlb/phi/next'

# Most relevant game (live, today, else most recent) and today's game
curl -L https://sprts.horv.co/mlb/phi/game
curl -L https://sprts.horv.co/mlb/phi/today
```

The `/api/v1/` twins (`/api/v1/mlb/phi/last`, `/api/v1/mlb/phi/next`)
redirect the same way but keep the numeric game id.

## Putting shortcuts to work

The shell client speaks them directly, including live refresh:

```sh
sprts mlb phi last         # text: live game, else last final
sprts mlb phi next         # text: next scheduled game
sprts watch mlb phi last   # re-curl every 15s until ^C
sprts --json mlb phi last  # the same game as JSON
```

Recipes for prompts, tmux segments, and cron (`-s` silences curl,
`-L` follows the 302):

```sh
# One-line score, e.g. "Final: ATL 4 PHI 9"
curl -Ls https://sprts.horv.co/api/v1/mlb/phi/last |
  jq -r '"\(.status): " + ([.participants[] | "\(.abbreviation) \(.score)"] | join(" "))'

# First pitch, e.g. "9/15 - 6:45 PM EDT at Nationals Park"
curl -Ls https://sprts.horv.co/api/v1/mlb/phi/next |
  jq -r 'select(.state == "pre") | "\(.status) at \(.venue)"'

# Notify when last night's final is in (state flips to "post")
curl -Ls https://sprts.horv.co/api/v1/mlb/phi/last |
  jq -e 'select(.state == "post") | .status' >/dev/null &&
  notify-send "Phillies final in"
```

## Docs

* Live reference: `https://sprts.horv.co/docs`
* Agent guide: `https://sprts.horv.co/llms.txt`
* Streaming: `docs/STREAMING.md`
* Rendering: `docs/RENDERER.md`
* TUI client: `apps/cli/README.md`

## Develop

```sh
mise run check
mise run generate:espn
```

`mise run check` builds and tests every package. Scores come from ESPN through a generated client, so regenerate it after the OpenAPI file changes. See `AGENTS.md` for the full notes.

With Chrome installed, run `mise exec -- npm ci` and `mise exec -- npm run check:layout` to check the browser views and logo spacing at five widths. This uses local fixtures.

### Team art

Each league with team art has one file in `packages/core/src/art/`. Teams share a copy only when all three sizes match in both color and monochrome. Zig embeds the marks at build time, so the server and CLI need no logo downloads. Run `tools/generate-art --check` to check the bundles and their index offline. To test image conversion without fetching logos, run `uv run --with pillow --with pytest pytest -q tools/test_art_convert.py`.

## License

MIT. See `LICENSE`.
