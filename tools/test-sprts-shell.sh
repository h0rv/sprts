#!/bin/sh
# Offline checks for team cards, cached status and interrupted refreshes.
set -eu
cd "$(dirname "$0")/.."
script=$PWD/tools/sprts
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export SPRTS_TEST_DIR="$scratch"
SPRTS_TEST_SLEEP=$(command -v sleep)
export SPRTS_TEST_SLEEP
export SPRTS_HOST=https://example.test
export SPRTS_PICKS='nba/PHI nba/BOS nfl'
unset SPRTS_COLOR NO_COLOR COLUMNS
export XDG_CACHE_HOME="$scratch/cache"
mkdir "$scratch/bin"
export PATH="$scratch/bin:$PATH"

cat > "$scratch/bin/curl" <<'EOF'
#!/bin/sh
set -eu
for url do :; done
printf '%s\n' "$url" >> "$SPRTS_TEST_DIR/calls"
case "$url" in
    */nba/phi/mark'?color=1&size=md')
        printf '\033[38;5;153m⢠⣶⣦⠀⠀⠀\033[0m\n\033[2J⢿⣿\n⠘⠿⠋\n'
        exit 0 ;;
    */nba/phi/mark'?color=1&size=xs')
        printf '\033[38;5;153m⣠⣾⣷⣄\033[0m\n⠈⠛⠛⠁\n'
        exit 0 ;;
esac
pick=${url#*/api/v1/}
pick=${pick%%\?*}
league=${pick%%/*}
day=${url##*=}
case "$day" in [0-9][0-9][0-9][0-9]-*) ;; *) day=2026-12-13 ;; esac
case "$SPRTS_TEST_CASE" in
    watch)
        n=$(wc -l < "$SPRTS_TEST_DIR/calls" | tr -d ' ')
        case "$n" in
            1) status='1:00 PM ET'; state=pre; score=0 ;;
            2) exit 22 ;;
            3) status='Q1 9:08'; state=in; score=3 ;;
            4) status='Q1 9:03'; state=in; score=3 ;;
            5) status='Q1 9:03'; state=in; score=2 ;;
            *) status=Final; state=post; score=2 ;;
        esac ;;
    greeting|outage)
        if [ "$SPRTS_TEST_CASE" = outage ] || [ "$league" = nfl ]; then exit 22; fi
        # Wait for the test to release this request. The greeting must not wait.
        for _ in 1 2 3 4 5 6 7 8 9 10; do
            [ ! -e "$SPRTS_TEST_DIR/go" ] || break
            "$SPRTS_TEST_SLEEP" 0.1
        done
        status=Final state=post score=102 ;;
    *) status='Q4 1:22'; state=in; score=102 ;;
esac
if [ "$pick" = nba/phi ]; then
    jq -cn --arg day "$day" '
        def game($id; $date; $other; $result):
            {id:$id, date:$date, state:"post", home_away:"home", opponent_abbrev:$other,
             result:$result, status:"Final", our_score:"100", opp_score:"102"};
        def next($id; $date; $other; $result):
            game($id; $date; $other; $result) | .state = "pre" | .status = "Scheduled";
        {league:"nba", date:$day, team:{name:"Philadelphia 76ers", abbrev:"PHI", record_summary:"18-8", standing_summary:"1st in Atlantic Division"},
         live:(game("live"; "2026-12-13T19:30Z"; "BOS"; "61-60 Q3") | .state = "in"),
         last:[game("fourth"; "2026-12-01T00:30Z"; "MIL"; "W 120-112"),
               game("final"; "2026-12-13T00:30Z"; "ORL"; "L 100-118"),
               (game("ppd"; "2026-12-13T03:00Z"; "LAL"; "Postponed") | .status = "Postponed"),
               game("third"; "2026-12-07T00:30Z"; "NYK"; "W 113-102"),
               game("second"; "2026-12-11T00:00Z"; "DET"; "W 115-110")],
         next:[next("live"; "2026-12-13T19:30Z"; "BOS"; "vs BOS 2:30 PM"),
               next("scheduled"; "2026-12-15T00:00Z"; "ORL"; "at ORL 7:00 PM"),
               next("tbd"; "2026-12-17T00:00Z"; "NYK"; "vs NYK TBD"),
               next("extra"; "2026-12-19T00:00Z"; "LAL"; "vs LAL 7:00 PM")]}
    '
    exit 0
fi
if [ "$league" = nfl ]; then team=CHI other=GB opponent=17; else team=PHI other=NYK opponent=96; fi
jq -cn --arg league "$league" --arg day "$day" --arg state "$state" --arg status "$status" \
    --arg score "$score" --arg team "$team" --arg other "$other" --arg opponent "$opponent" '
    {league: $league, date: $day, games: [
        {id:"test", state:$state, status:$status, name:"Test game", participants:[
            {id:"home", abbreviation:$other, home_away:"home", score:$opponent},
            {id:"away", abbreviation:$team, home_away:"away", score:$score}
        ]},
        {id:"other", state:"post", status:"Final", name:"Unrelated", participants:[]}
    ]}
'
EOF
cat > "$scratch/bin/sleep" <<'EOF'
#!/bin/sh
# Fast-forward the change watcher after each simulated poll.
[ "$(wc -l < "$SPRTS_TEST_DIR/calls")" -lt 6 ]
EOF
chmod +x "$scratch/bin/curl" "$scratch/bin/sleep"

export SPRTS_TEST_CASE=brief
: > "$scratch/calls"
if command -v zsh >/dev/null 2>&1; then
    zsh -fc '. "$1"; sprts banner --help' zsh "$script" > "$scratch/help"
    grep -q 'small team logo' "$scratch/help"
    [ ! -s "$scratch/calls" ]
fi
"$script" brief --date today > "$scratch/brief"
grep -Fx 'NBA  PHI 102 @ NYK 96  Q4 1:22' "$scratch/brief"
grep -Fx 'NFL  CHI 102 @ GB 17  Q4 1:22' "$scratch/brief"
[ "$(wc -l < "$scratch/calls")" -eq 2 ]
if grep -q '^NBA  Unrelated' "$scratch/brief"; then exit 1; fi
"$script" live nba nfl > "$scratch/live"
[ "$(wc -l < "$scratch/live")" -eq 2 ]
"$script" brief --date yesterday nba/PHI >/dev/null
grep -Fx 'https://example.test/api/v1/nba?date=yesterday' "$scratch/calls"
if "$script" brief 'nba/../phi' >/dev/null 2>&1; then exit 1; fi
"$script" brief nba/phi > "$scratch/team"
grep -Fx 'Philadelphia 76ers · 18-8 · 1st in Atlantic Division' "$scratch/team"
grep -Fx '  Live  vs BOS  61-60 Q3' "$scratch/team"
grep -Fx '  Last  L 100-118 vs ORL · W 115-110 vs DET · W 113-102 vs NYK' "$scratch/team"
grep -Fx '  Next  12/14 at ORL 7:00 PM · 12/17 vs NYK TBD (ET)' "$scratch/team"
COLUMNS=80 SPRTS_COLOR=1 "$script" card nba/phi > "$scratch/card"
grep -q '⢠⣶⣦' "$scratch/card"
grep -q 'LAST 3' "$scratch/card"
if grep -q "$(printf '\033')\[2J" "$scratch/card"; then exit 1; fi
COLUMNS=80 NO_COLOR=1 "$script" card nba/phi > "$scratch/mono"
grep -q '⢠⣶⣦' "$scratch/mono"
if grep -q "$(printf '\033')" "$scratch/mono"; then exit 1; fi
COLUMNS=40 "$script" card nba/phi > "$scratch/narrow"
grep -Fx 'Philadelphia 76ers · 18-8 · 1st in Atlantic Division' "$scratch/narrow"
if grep -q '⢠⣶⣦' "$scratch/narrow"; then exit 1; fi

export SPRTS_TEST_CASE=greeting
"$script" greet nba/phi nfl > "$scratch/cold"
[ ! -s "$scratch/cold" ]
touch "$scratch/go"
for _ in 1 2 3 4 5 6 7 8 9 10; do
    set -- "$XDG_CACHE_HOME"/sprts/*.json
    [ ! -f "$1" ] || break
    "$SPRTS_TEST_SLEEP" 0.1
done
[ -f "$1" ]
COLUMNS=80 "$script" greet nba/phi nfl > "$scratch/warm"
grep -q 'Philadelphia 76ers' "$scratch/warm"
grep -q '12/14 at ORL 7:00 PM' "$scratch/warm"
grep -q '⢠⣶⣦' "$scratch/warm"
grep -Fx 'NFL  Scores unavailable' "$scratch/warm"
COLUMNS=80 SPRTS_COLOR=1 "$script" banner nba/phi nfl > "$scratch/banner"
grep -q '⣠⣾⣷⣄' "$scratch/banner"
grep -q 'Live  61-60 Q3 vs BOS' "$scratch/banner"
[ "$(wc -l < "$scratch/banner")" -le 4 ]
"$script" status nba/phi nfl > "$scratch/status"
grep -Fx 'PHI  61-60 Q3 vs BOS' "$scratch/status"
COLUMNS=18 "$script" status nba/phi nfl > "$scratch/short-status"
[ "$(wc -l < "$scratch/short-status")" -eq 1 ]
if grep -q 'vs BOS' "$scratch/short-status"; then exit 1; fi
"$script" greet nba/BOS > "$scratch/other-pick"
[ ! -s "$scratch/other-pick" ]
# Drain the last background job before the directory is removed.
for _ in 1 2 3 4 5 6 7 8 9 10; do
    set -- "$XDG_CACHE_HOME"/sprts/*.refresh
    [ -d "$1" ] || break
    "$SPRTS_TEST_SLEEP" 0.1
done

export SPRTS_TEST_CASE=watch
: > "$scratch/calls"
"$script" follow nba/phi > "$scratch/watch"
grep -Fx 'NBA  PHI @ NYK  1:00 PM ET' "$scratch/watch"
grep -Fx 'NBA  PHI 3 @ NYK 96  Q1 9:08' "$scratch/watch"
grep -Fx 'NBA  PHI 2 @ NYK 96  Q1 9:03' "$scratch/watch"
grep -Fx 'NBA  PHI 2 @ NYK 96  Final' "$scratch/watch"
[ "$(grep -c '^NBA' "$scratch/watch")" -eq 4 ]
printf '%s\n' 'Shell banner checks passed.'
