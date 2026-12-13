// Run after `zig build`. This only uses the local server and canned games.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { chromium } from 'playwright-core';

const date = '2026-09-06T17:10Z';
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
const feeds = {
  scoreboard: { events },
  teams: { sports: [{ leagues: [{ teams: teams.map(team => ({ team })) }] }] },
  schedule: { team: teams[1], events: [] },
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

const upstream = createServer((req, res) => {
  const endpoint = req.url.split('?')[0].split('/').at(-1);
  res.setHeader('Content-Type', 'application/json');
  res.end(JSON.stringify(feeds[endpoint] ?? {}));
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
  const paths = ['/', '/mlb', '/mlb/PHI', '/mlb/100', '/mlb/standings', '/all?date=2026-09-06', '/:help', '/mlb/tour'];
  for (const path of paths) {
    const response = await page.goto(`http://127.0.0.1:${port}${path}`);
    assert.equal(response.status(), 200, path);
    await page.evaluate(() => document.fonts.ready);
    for (const width of [320, 375, 480, 481, 1024]) {
      await page.setViewportSize({ width, height: 900 });
      const result = await page.evaluate(measure);
      assert.deepEqual(result.errors, [], `${path} at ${width}px: ${result.errors[0]}`);
      if (path === '/mlb') assert(result.rows === 12 && result.spaces > 24, 'missing paired logos or ragged padding');
      if (path === '/mlb/PHI') assert.equal(result.rows, 4, 'missing team logo');
    }
  }
  console.log('Layout and logo alignment passed at five widths.');
} finally {
  app.kill();
  upstream.close();
  await browser?.close();
}
