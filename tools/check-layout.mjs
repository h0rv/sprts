// Run after `zig build`. This only uses the local server and canned games.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdir } from 'node:fs/promises';
import { join } from 'node:path';
import { createServer } from 'node:http';
import { chromium } from 'playwright-core';

const date = '2026-09-06T17:10Z';
const today = new Intl.DateTimeFormat('sv-SE', { timeZone: 'America/New_York', dateStyle: 'short' }).format(new Date());
const shiftedDay = days => new Date(Date.parse(`${today}T00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
const yesterday = shiftedDay(-1);
const later = shiftedDay(9);
const status = { type: { state: 'in', shortDetail: 'Bot 7th' } };
const teams = ['ATL', 'PHI', 'NYM', 'BOS', 'HOU', 'LAD'].map((abbreviation, i) => ({
  id: String(i + 1), abbreviation, displayName: abbreviation,
}));
const events = [0, 2, 4].map(i => {
  const id = String(100 + i);
  const competitors = teams.slice(i, i + 2).map((team, side) => ({
    homeAway: side ? 'home' : 'away', team, score: String(side + 1),
  }));
  return { id, name: 'Game', date, status, competitions: [{ id, date, status, competitors }] };
});
const final = { type: { state: 'post', shortDetail: 'Final' } };
const nbaGame = match('200', 'BOS', 'NYK', final, [18, 13]);
const nflGame = match('300', 'BUF', 'KC', { type: { state: 'in', shortDetail: 'Q4 2:22' } }, [23, 21], {
  possession: 'a', shortDownDistanceText: '4th & 2', down: 4, distance: 2, possessionText: 'KC 26',
});
function match(id, away, home, status, scores, situation) {
  const names = { BOS: 'Boston Celtics', NYK: 'New York Knicks', BUF: 'Buffalo Bills', KC: 'Kansas City Chiefs' };
  const competitors = [away, home].map((abbreviation, i) => ({
    homeAway: i ? 'home' : 'away', score: String(scores[i]),
    winner: status.type.state === 'post' && scores[i] > scores[1 - i],
    team: { id: i ? 'h' : 'a', abbreviation, displayName: names[abbreviation] ?? abbreviation },
  }));
  return { id, date, status, name: `${away} at ${home}`, competitions: [{ id, date, status, competitors, situation }] };
}
const nbaPlays = [[1,3,0],[1,3,3],[1,3,6],[2,6,6],[2,8,6],[2,8,9],[3,8,11],[3,10,11],[3,11,11],[4,11,13],[4,14,13],[4,16,13],[4,18,13]].map(
  ([number, awayScore, homeScore]) => ({ period: { number, displayValue: `${number}${['', 'st', 'nd', 'rd', 'th'][number]} Quarter` },
    awayScore, homeScore, scoringPlay: true, text: 'Basket' }),
);
const feeds = {
  scoreboard: { events },
  teams: { sports: [{ leagues: [{ teams: teams.map(team => ({ team })) }] }] },
  schedule: { team: teams[1], events: [{ ...events[0], competitions: [{
    ...events[0].competitions[0], status: { type: { state: 'post', shortDetail: 'Final' } },
  }] }] },
  summary: { header: { competitions: events[0].competitions } },
  standings: { children: [{ name: 'East', standings: { entries: teams.map(team => ({ team, stats: [] })) } }] },
};

async function listen(server) {
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  return server.address().port;
}

// Assertions run in Chromium, after loading the actual same-origin fonts.
function measure() {
  const main = document.querySelector('main');
  const logo = main.querySelector('.logo-home').getBoundingClientRect();
  const content = main.querySelector('pre, header').getBoundingClientRect();
  const footer = main.querySelector('nav:last-of-type').getBoundingClientRect();
  const errors = [];
  if (main.querySelectorAll('h1').length !== 1) errors.push('missing or duplicate heading');
  if (content.left !== logo.left || footer.left !== logo.left) errors.push('uneven left edges');
  if (document.documentElement.scrollWidth > innerWidth) errors.push('horizontal overflow');
  const rows = main.querySelectorAll('pre span[aria-hidden="true"]');
  let spaces = 0;
  for (const row of rows) {
    const rect = row.getBoundingClientRect();
    const next = row.nextElementSibling;
    if (next?.matches('span[aria-hidden="true"]') && next.getBoundingClientRect().top !== rect.bottom)
      errors.push('gap inside team art');
    // Check actual cell positions, including padding and color span boundaries.
    // A wider ASCII space skews the right-hand logo on ragged left-hand rows.
    const walker = document.createTreeWalker(row, NodeFilter.SHOW_TEXT);
    const range = document.createRange();
    let origin, advance, column = 0;
    while (walker.nextNode()) {
      const text = walker.currentNode;
      for (let i = 0; i < text.length; i++) {
        if (text.data[i] === '\n') continue;
        if (text.data[i] === ' ') spaces++;
        range.setStart(text, i);
        range.setEnd(text, i + 1);
        const cell = range.getBoundingClientRect();
        origin ??= cell.left;
        advance ??= cell.width;
        if (Math.abs(cell.top - rect.top) > 1 || Math.abs(cell.left - origin - column * advance) > 0.5)
          errors.push(`misaligned logo cell ${column}`);
        column++;
      }
    }
    if (Math.abs(14 * advance / (4 * rect.height) - 1) > 0.1) errors.push('distorted logo aspect');
  }
  return { errors, rows: rows.length, spaces };
}

async function recordPreview(page, base, output) {
  // This also works offline. Pause the browser's real animations and sample
  // them at fixed times so recording doesn't depend on CPU or network speed.
  await mkdir(output, { recursive: true });
  await page.emulateMedia({ reducedMotion: 'no-preference' });
  const frame = async (index, delay) => page.screenshot({ path: join(output, `${String(index).padStart(2, '0')}-${delay}.png`) });
  const at = async (ms) => page.evaluate(time => {
    for (const motion of document.getAnimations()) {
      motion.pause();
      motion.currentTime = time;
    }
  }, ms);
  await page.goto(`${base}/nba/200`);
  await at(0);
  await page.evaluate(() => document.fonts.ready);
  for (const [i, time] of [0, 60, 120, 180, 250, 330, 420].entries()) {
    await at(time);
    await frame(i, time === 420 ? 235 : 8);
  }
  const nflUrl = `${base}/nfl/300`;
  await page.clock.install();
  await page.goto(nflUrl);
  await page.evaluate(() => document.fonts.ready);
  await frame(7, 140);
  const revised = await page.evaluate(() => {
    const doc = new DOMParser().parseFromString(document.documentElement.outerHTML, 'text/html');
    const spot = doc.querySelector('.panel-ball');
    spot.previousSibling.data = 'BUF [|----:----|----:--';
    spot.nextSibling.data = '-|] KC';
    const chip = [...doc.querySelectorAll('.live')].find(node => node.textContent.includes('4th & 2'));
    chip.textContent = 'BUF ball | 1st & 10 at KC 12';
    return doc.documentElement.outerHTML;
  });
  await page.route(nflUrl, route => route.fulfill({ contentType: 'text/html', body: revised }));
  await page.clock.fastForward(16000);
  await page.locator('.football-field.spot-moved').waitFor();
  for (const [i, time] of [0, 80, 160, 240, 330, 450, 560].entries()) {
    await at(time);
    await frame(i + 8, time === 560 ? 235 : 9);
  }
}

const atDate = (event, start) => ({ ...event, date: start, competitions: event.competitions.map(competition => ({ ...competition, date: start })) });
const liveSoccer = { type: { state: 'in', shortDetail: "24'" } };
const twoLeagues = {
  '/eng.1/': match('401', 'AVL', 'COV', liveSoccer, [2, 0]),
  '/ger.1/': match('402', 'MUN', 'TSG', liveSoccer, [0, 1]),
};
const scheduled = { type: { state: 'pre', shortDetail: '1:30 PM EST' } };
const delaware = atDate(match('403', 'DEL', 'M-OH', scheduled, [0, 0]), `${today}T18:30Z`);
const otherBowl = atDate(match('404', 'BOWL', 'FUTR', scheduled, [0, 0]), `${later}T18:30Z`);
const golfDate = `${yesterday}T17:00Z`;
const golfStatus = { type: { state: 'in', shortDetail: 'Round 4 - In Progress' } };
const tournament = { id: '405', name: 'PGA Tour Q-School presented by Korn Ferry', date: golfDate, status: golfStatus,
  competitions: [{ id: '405', date: golfDate, status: golfStatus, competitors: [1, 2, 3].map(i => ({
    id: `golfer-${i}`, order: i, athlete: { displayName: `Golfer ${i}` },
  })) }] };

const upstream = createServer((req, res) => {
  const endpoint = req.url.split('?')[0].split('/').at(-1);
  res.setHeader('Content-Type', 'application/json');
  if (req.url.includes('/nba/') && endpoint === 'scoreboard') {
    res.end(JSON.stringify({ events: [nbaGame] }));
  } else if (req.url.includes('/nba/') && endpoint === 'summary') {
    res.end(JSON.stringify({ header: { competitions: nbaGame.competitions }, plays: nbaPlays }));
  } else if (req.url.includes('/nfl/') && endpoint === 'summary') {
    res.end(JSON.stringify({ header: { competitions: nflGame.competitions } }));
  } else if (endpoint === 'scoreboard' && req.url.includes('/college-football/')) {
    res.end(JSON.stringify({ events: [delaware, otherBowl] }));
  } else if (endpoint === 'scoreboard' && req.url.includes('/golf/')) {
    res.end(JSON.stringify({ events: [tournament] }));
  } else if (endpoint === 'scoreboard' && Object.keys(twoLeagues).some(league => req.url.includes(league))) {
    const league = Object.keys(twoLeagues).find(league => req.url.includes(league));
    res.end(JSON.stringify({ events: [atDate(twoLeagues[league], `${today}T17:10Z`)] }));
  } else if (endpoint === 'scoreboard' && req.url.includes('/nfl/')) {
    res.end(JSON.stringify({ events: req.url.includes('dates=20260906') ? [nflGame] : events.map(event => ({ ...event, status: final,
      competitions: [{ ...event.competitions[0], status: final }] })) }));
  } else res.end(JSON.stringify(feeds[endpoint] ?? {}));
});
const upstreamPort = await listen(upstream);
const reservation = createServer();
const port = await listen(reservation);
await new Promise(resolve => reservation.close(resolve));
const app = spawn('zig-out/bin/sprts', [], { env: {
  ...process.env, PORT: String(port), SPRTS_HOST: '127.0.0.1',
  SPRTS_ESPN_BASE_URL: `http://127.0.0.1:${upstreamPort}`,
} });
let browser;
try {
  app.stderr.resume();
  browser = await chromium.launch({ channel: 'chrome' });
  const page = await browser.newPage();
  await page.route('**/*stream=sse*', route => route.fulfill({ contentType: 'text/event-stream', body: 'data: MLB\n\n' }));
  const paths = ['/', '/mlb', '/nfl', '/mlb/PHI', '/mlb/100', '/nba/200', '/nfl/300', '/mlb/standings', '/mlb/teams', '/all?date=2026-09-06', '/:help', '/mlb/tour'];
  const targets = {
    '/': '.scoreline', '/mlb': '.game-row', '/nfl': '.game-row',
    '/mlb/PHI': '.link-row', '/mlb/100': '.game-sides .link-row',
    '/mlb/standings': '.link-row', '/mlb/teams': '.link-row', '/all?date=2026-09-06': '.game-row',
  };
  for (const path of paths) {
    const response = await page.goto(`http://127.0.0.1:${port}${path}`);
    assert.equal(response.status(), 200, path);
    await page.evaluate(() => document.fonts.ready);
    for (const width of [320, 375, 480, 481, 1024]) {
      await page.setViewportSize({ width, height: 900 });
      const result = await page.evaluate(measure);
      assert.deepEqual(result.errors, [], `${path} at ${width}px: ${result.errors[0]}`);
      if (path === '/') {
        const liveRows = page.locator('.live-row').filter({ has: page.locator('.slug', { hasText: /^(epl|bundesliga)$/ }) });
        assert.equal(await liveRows.count(), 2);
        assert.equal(await page.getByRole('link', { name: 'bundesliga', exact: true }).getAttribute('href'), `/bundesliga?date=${today}`);
        const columns = await liveRows.evaluateAll(rows => rows.map(row => [...row.querySelectorAll('.matchup > *, .scoreline > a')].map(cell => {
          const rect = cell.getBoundingClientRect();
          return cell.matches('a') && cell.parentElement === row ? rect.right : rect.left;
        })));
        assert.deepEqual(columns[0], columns[1], `live score columns at ${width}px`);
        const del = page.locator('.scoreline').filter({ has: page.getByRole('link', { name: 'M-OH', exact: true }) });
        assert.match(await del.textContent(), /DEL\s+@\s+M-OH/);
        assert.deepEqual(await del.locator('.tally').allTextContents(), ['', '']);
        assert.equal(await page.getByRole('link', { name: 'FUTR', exact: true }).count(), 0);
        assert.equal(await page.locator('.live-row .event').filter({ hasText: 'PGA Tour Q-School' }).count(), 1);
      }
      if (path === '/mlb') assert(result.rows === 12 && result.spaces > 24, 'missing paired logos or ragged padding');
      if (path === '/mlb/PHI') assert.equal(result.rows, 4, 'missing team logo');
      if (targets[path]) {
        const row = page.locator(targets[path]).first();
        await row.scrollIntoViewIfNeeded({ timeout: 2000 });
        const errors = await row.evaluate(el => {
          const errors = [];
          const rect = el.getBoundingClientRect();
          const primary = el.querySelector('a[id^="game-"], .game-target') ?? el.querySelector(':scope > a');
          if (!primary) return ['missing primary link'];
          const hit = (x, y) => document.elementFromPoint(x, y)?.closest('a');
          for (const x of [rect.left + 1, rect.right - 2, rect.left + rect.width * 0.65]) {
            if (hit(x, rect.bottom - 2) !== primary) errors.push(`row background at ${x}`);
          }
          const mark = el.querySelector('[aria-hidden="true"]')?.getBoundingClientRect();
          if (mark && hit(mark.left + 30, mark.top + 5) !== primary) errors.push('logo');
          for (const a of el.querySelectorAll('a')) {
            const r = a.getClientRects()[0];
            if (r?.width && hit(r.left + r.width / 2, r.top + r.height / 2) !== a) errors.push(a.href);
          }
          return errors;
        });
        assert.deepEqual(errors, [], `${path} at ${width}px: ${errors.join(', ')}`);
      }
    }
  }
  await page.goto(`http://127.0.0.1:${port}/?date=${today}`);
  const college = page.getByRole('link', { name: 'NCAA Football', exact: true });
  await college.click();
  assert.match(page.url(), /\/ncaaf\?date=/);
  assert.match(await page.locator('main pre').textContent(), /FUTR/, 'league page should keep future games');
  await page.goto(`http://127.0.0.1:${port}/?date=${yesterday}`);
  assert.equal(await page.getByText('Live now', { exact: true }).count(), 0);
  assert.equal(await page.locator('.live-row').count(), 0);
  assert.equal(await page.getByText('PGA Tour Q-School', { exact: false }).count(), 0);
  const digest = await page.request.get(`http://127.0.0.1:${port}/all?date=${today}`, { headers: { Accept: 'text/plain' } });
  assert.doesNotMatch(await digest.text(), /FUTR/, 'the daily digest should skip future games');

  const live = await browser.newPage();
  await live.clock.install();
  const liveUrl = `http://127.0.0.1:${port}/mlb`;
  await live.goto(liveUrl);
  const markup = await live.content();
  const revised = markup.replace('data-state="in"', 'data-state="post"').replace('data-status="Bot 7th"', 'data-status="Final"');
  assert.notEqual(revised, markup);
  let refreshes = 0;
  await live.route(liveUrl, route => {
    refreshes++;
    if (refreshes === 1) return route.fulfill({ status: 502 });
    return route.fulfill({ contentType: 'text/html', body: revised });
  });
  const toggle = live.getByRole('button', { name: 'Changes only' });
  await toggle.click();
  assert.equal(await live.locator('.game-row:visible').count(), 0);
  const outage = live.waitForResponse(res => res.url() === liveUrl && res.status() === 502);
  await live.clock.fastForward(16000);
  await outage;
  assert.equal(await live.locator('.live-controls [role="status"]').textContent(), 'Waiting for next refresh');
  await live.clock.fastForward(31000);
  await live.waitForFunction(() => document.querySelector('.live-controls [role="status"]').textContent === '1 changed');
  assert.equal(await live.locator('.game-row:visible').count(), 1);
  assert.equal(await live.locator('.game-row:visible a[id^="game-"]').getAttribute('id'), 'game-100');
  const updated = live.locator('.game-row.just-updated');
  assert.equal(await updated.count(), 1);
  assert.equal(await updated.evaluate(el => getComputedStyle(el).animationName), 'score-changed');
  await live.emulateMedia({ reducedMotion: 'reduce' });
  assert.equal(await updated.evaluate(el => getComputedStyle(el).animationName), 'none');
  await toggle.click();
  assert.equal(await live.locator('.game-row:visible').count(), 3);
  await live.close();
  const preview = await browser.newPage({ viewport: { width: 620, height: 470 }, colorScheme: 'dark' });
  const base = `http://127.0.0.1:${port}`;
  await preview.goto(`${base}/nba/200`);
  const bars = preview.locator('.panel-away, .panel-home');
  assert((await bars.count()) > 2, 'lead bars missing');
  assert.equal(await preview.locator('.panel-run').textContent(), 'BOS closed on a 7-0 run');
  assert.equal(await preview.locator('.panel-away').first().evaluate(el => getComputedStyle(el).animationName), 'bar-away');
  await preview.emulateMedia({ reducedMotion: 'reduce' });
  assert.equal(await bars.first().evaluate(el => getComputedStyle(el).animationName), 'none');
  await preview.goto(`${base}/nfl/300`);
  assert.equal(await preview.locator('.panel-ball').textContent(), 'o');
  assert.match(await preview.locator('.football-field').textContent(), /^BUF .* KC$/);
  if (process.argv[2]) await recordPreview(preview, base, process.argv[2]);
  await preview.close();
  console.log('Layout, row links, logo alignment, colors and live motion passed.');
} finally {
  app.kill();
  upstream.close();
  await browser?.close();
}
