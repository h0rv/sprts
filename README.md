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

`tools/sprts` needs only curl. Copy it to your path:

```sh
install -m755 tools/sprts ~/.local/bin/sprts
sprts mlb
sprts mlb 2026-09-06
sprts mlb --watch
```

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
