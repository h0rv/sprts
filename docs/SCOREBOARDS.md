# What to show on a scoreboard

Keep one line per game on the home page. Put the answer to "what just happened?" near the top of the game page. Keep the full record below it. Only draw what the data supports.

## Plain Text Sports comparison

I compared public pages, including archived games. This is not a complete inventory of every live state or every season. A missing item below means I found it on the linked page and could not reproduce it in sprts.

Sprts already has date navigation, football weeks and season types, readable game URLs, standings, period scores, live updates and play feeds. The team directory has text, HTML and JSON. The expanded team schedule groups available games by month and shows a running record. When both play feeds are available, the game page lets readers switch between all plays and scoring plays.

| Area | What remains |
| --- | --- |
| [MLB calendar](https://plaintextsports.com/mlb/2025/schedule) and [NFL season](https://plaintextsports.com/nfl/2025/schedule) | Sprts now has NFL season navigation by week and playoff round. Add season calendars for other leagues when their feeds provide enough data. |
| [Phillies season](https://plaintextsports.com/mlb/2025/teams/philadelphia-phillies) | Sprts now groups available team games by month and shows running records. Full season totals and distinct postseason sections still need season coverage and game types from the feed. |
| [NBA playoffs](https://plaintextsports.com/nba/2024-2025/schedule) and [NCAA tournament](https://plaintextsports.com/ncaa-mb/2025/bracket) | Draw seeded brackets with series scores and winners. Link each series to its games. Don't infer the next opponent from seed alone. |
| [MLB standings](https://plaintextsports.com/mlb/2025/standings) and [NHL standings](https://plaintextsports.com/nhl/2024-2025/standings) | Add previous seasons and alternate groupings. Show percentage, last ten games, home and away records, or goals for and against where appropriate. |
| [Basketball](https://plaintextsports.com/nba/2025-06-22/ind-okc) | Sprts now shows a sampled lead chart and unanswered scoring runs when the play feed supports them. Starter and bench statistics are still missing. |
| [Baseball](https://plaintextsports.com/mlb/2025-07-04/cin-phi) | Add pitching lines, substitutes, batting totals and inning navigation. |
| [Football](https://plaintextsports.com/nfl/2025/week1/dal-phi) | Group plays by drive, including punts and turnovers. Show field position, elapsed time, yards and result. Add position tables. |
| [Hockey](https://plaintextsports.com/nhl/2025-01-11/dal-mtl) | Separate goals, penalties and shootouts. Show skater and goalie statistics by period. |
| [Soccer](https://plaintextsports.com/premier-league/2025-08-15/) | Put goals and cards on a timeline with the teams on opposite sides. Show aggregate scores and matchday navigation. |
| [College sports](https://plaintextsports.com/ncaa-mb/2025-02-01/) | Add ranks and conference groups. Distinguish poll ranking from tournament seed. |
| Other competitions | Check feed coverage for [NWSL](https://plaintextsports.com/nwsl/2025/standings), [Europa League](https://plaintextsports.com/europa-league/2026-2027/matchday6/), [World Cup](https://plaintextsports.com/world-cup/2026/standings) and [Olympics](https://plaintextsports.com/olympics/milano-cortina-2026/schedule) before adding routes. |

## Compact views to build on

Sprts now has a changed-games filter for league boards, live football field position, side-by-side team statistics and a basketball lead chart. These examples are sketches, not live data. They describe where those views can go next.

### 1. What changed since the last refresh?

The league board can already show only games with a new score or status. The next step is a single stream across leagues with old and new scores on the same line. It needs no account or saved preferences.

```text
19:42  NBA  BOS  94 > 97   NYK 95     Q4  0:38
19:43  NHL  TOR   2 > 3    MTL  2     Final OT
19:44  MLB  PHI   4 > 3    ATL  2     Correction
```

Match games by league and event ID, not row number. A league outage is not a final score. Show the first snapshot as a baseline and label a revision only when the feed supports it.

### 2. Where is the ball?

[Apple Sports](https://www.apple.com/newsroom/2024/08/apple-sports-is-ready-for-football-season/) shows live field position. [ESPN](https://www.espn.com/nfl/playbyplay/_/gameId/401671665) groups plays by drive. Combine both in a small text view.

```text
BUF 23   KC 21                       Q4  2:22
BUF ball   4th & 2 at KC 26          2 TO
BUF |---------|---------|---------|-->------| KC
Drive: 8 plays, 54 yards, 3:41
```

The current field strip shows territory and the ball spot, not the stadium's direction of play. It appears only when the spot is known. Drive summaries would be a separate addition.

### 3. What is happening in a scoreless game?

[FotMob](https://www.fotmob.com/topnews/3627-Live-xG-data-is-now-in-FotMob) pairs the score with expected goals, an estimate of chance quality. Show both sides of each statistic on one line rather than repeating a list for each team.

```text
                   ARS     EVE
Score                0       0     63'
Shots               12       3
On target            5       1
Expected goals    1.62    0.24
```

Match statistics by their source identifiers and keep team order consistent with the score. Omit unavailable values. Never substitute zero for missing data or estimate expected goals from shot count.

### 4. How did the lead change?

Use the running score in [basketball play logs](https://www.espn.com/nba/playbyplay/_/gameId/401810835) to show the last scoring run and the time since the other team scored. This fits beside a lead chart without requiring a graph on the home page.

```text
BOS 97   NYK 95                      Q4  0:38
BOS 9-0 in 1:47    Last NYK basket 2:25
```

Only describe an uninterrupted run when the feed covers the whole interval. Distinguish a basket from a free throw.
