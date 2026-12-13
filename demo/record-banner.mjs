// Run from the repo with `mise exec -- node demo/record-banner.mjs`.
// Requires npm dependencies, curl, jq, ImageMagick, and Chrome (or CHROME_BIN).
// Record the public commands against a loopback fixture. Claude is never started.
import { execFile } from 'node:child_process';
import { once } from 'node:events';
import { copyFile, mkdir, mkdtemp, readFile, rm } from 'node:fs/promises';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout } from 'node:timers/promises';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright-core';

const run = promisify(execFile);
const root = fileURLToPath(new URL('..', import.meta.url));
const team = 'nba/phi';
const cols = 74;
const ansi = /\x1b\[[0-9;]*m/g;
const plain = text => text.replace(ansi, '');
// Snapshot of the embedded mark from GET /nba/phi/mark?color=1.
const mark = JSON.parse(await readFile(join(root, 'demo/banner-mark.json'), 'utf8')).join('\n') + '\n';
const smallMark = JSON.parse(await readFile(join(root, 'demo/banner-mark-small.json'), 'utf8')).join('\n') + '\n';
const opponents = { BOS: 'Boston Celtics', ORL: 'Orlando Magic', DET: 'Detroit Pistons', NYK: 'New York Knicks', MIL: 'Milwaukee Bucks' };
function game(id, date, opponent, side, result, our = '', opp = '') {
  return {
    id, date: `${date}:00Z`, opponent_abbrev: opponent, opponent_name: opponents[opponent], home_away: side,
    state: our ? 'post' : 'pre', status: our ? 'Final' : 'Scheduled', result,
    our_score: our, opp_score: opp, probable: '', today: false,
  };
}
const view = {
  schema_version: '1', league: 'nba', league_name: 'NBA', date_is_today: true,
  team: { id: '20', abbrev: 'PHI', name: 'Philadelphia 76ers', record_summary: '18-8', standing_summary: '2nd in Atlantic Division' },
  last: [
    game('101', '2026-12-13T00:30', 'BOS', 'home', 'W 114-101', '114', '101'),
    game('102', '2026-12-11T00:00', 'ORL', 'away', 'L 102-108', '102', '108'),
    game('103', '2026-12-09T00:00', 'DET', 'home', 'W 110-97', '110', '97'),
  ],
  next: [
    game('104', '2026-12-16T00:30', 'NYK', 'away', 'at NYK 7:30 PM'),
    game('105', '2026-12-18T00:00', 'MIL', 'home', 'vs MIL 7:00 PM'),
  ],
  live: null, extra_past: [], extra_next: [],
};

const appAssets = 'apps/server/src/assets';
const font = 'fonts/plex-mono-latin1-e8993d94.woff2';
const staticFiles = new Map(await Promise.all([
  ['/', 'text/html', 'demo/banner.html'],
  ['/xterm.min.js', 'text/javascript', `${appAssets}/xterm.min.js`],
  ['/xterm.css', 'text/css', `${appAssets}/xterm.css`],
  [`/${font}`, 'font/woff2', `${appAssets}/${font}`],
].map(async ([url, type, file]) => [url, [type, await readFile(join(root, file))]])));
let markRequests = 0;
const server = createServer((req, res) => {
  const { pathname, searchParams } = new URL(req.url, 'http://localhost');
  const date = searchParams.get('date');
  const path = pathname.toLowerCase();
  let response = staticFiles.get(path);
  if (path === `/api/v1/${team}` && /^\d{4}-\d{2}-\d{2}$/.test(date)) {
    response = ['application/json', JSON.stringify({ ...view, date })];
  } else if (path === `/${team}/mark`) {
    markRequests++;
    const art = searchParams.get('size') === 'xs' ? smallMark : mark;
    response = ['text/plain; charset=utf-8', searchParams.get('color') === '1' ? art : plain(art)];
  }
  if (req.method !== 'GET' || !response) return res.writeHead(404).end();
  res.writeHead(200, { 'Content-Type': response[0] }).end(response[1]);
});

const scratch = await mkdtemp(join(tmpdir(), 'sprts-banner-demo-'));
let browser;
try {
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const host = `http://127.0.0.1:${server.address().port}`;
  const env = {
    PATH: process.env.PATH, HOME: scratch, TMPDIR: scratch, LANG: 'en_US.UTF-8',
    XDG_CONFIG_HOME: join(scratch, 'config'), XDG_CACHE_HOME: join(scratch, 'cache'),
    SPRTS_HOST: host, SPRTS_COLOR: '1', TERM: 'xterm-256color', COLUMNS: String(cols),
  };
  const sprts = async command => {
    const { stdout } = await run(join(root, 'tools/sprts'), [command, team], { cwd: scratch, env, timeout: 6_000 });
    return stdout.trimEnd();
  };

  const card = await sprts('card');
  if (!markRequests || !plain(card).includes(view.team.name) || !/[\u2800-\u28ff]/u.test(card)) {
    throw new Error('Expected the fixture card with the large team mark.');
  }
  await sprts('greet');
  let banner = '';
  for (let i = 0; i < 30 && !banner; i++) {
    banner = await sprts('banner');
    if (!banner) await setTimeout(100);
  }
  if (!/[\u2800-\u28ff]/u.test(banner) || !plain(banner).includes('114-101') || banner.split('\n').length > 4) {
    throw new Error('Expected a cached banner with the fixture logo and score.');
  }

  const executablePath = process.env.CHROME_BIN;
  browser = await chromium.launch(executablePath ? { executablePath } : { channel: 'chrome' });
  const page = await browser.newPage({ viewport: { width: 776, height: 512 } });
  await page.route('**/*', route => route.request().url().startsWith(`${host}/`) ? route.continue() : route.abort());
  await page.goto(host);
  await page.evaluate(cols => window.prepare(cols), cols);
  const write = async (text, pane = 'terminal') => page.evaluate(async ({ text, pane }) => {
    await new Promise(resolve => window[pane].write(text, resolve));
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  }, { text, pane });
  const frames = [];
  const frame = async delay => {
    const path = join(scratch, `${frames.length}.png`);
    await page.locator('body').screenshot({ path });
    frames.push('-delay', String(delay), path);
  };
  const prompt = '\x1b[38;5;150m$\x1b[0m ';
  const type = async command => {
    for (const chunk of command.match(/.{1,4}/g)) {
      await write(chunk);
      await frame(8);
    }
  };
  await write(prompt);
  await frame(40);
  await type(`sprts card ${team}`);
  await write(`\n${card}\n\n${prompt}`);
  await frame(270);
  await type('sprts claude');
  await write('\n');
  const firstRow = await page.evaluate(() => window.terminal.buffer.active.getLine(0).translateToString(true));
  if (firstRow !== `$ sprts card ${team}`) throw new Error('The fixture card scrolled out of the recording.');
  await page.locator('footer').evaluate(footer => footer.classList.add('visible'));
  await write(banner, 'statusLine');
  await frame(320);

  const output = join(root, 'assets/team-banner.gif');
  const gif = join(scratch, 'team-banner.gif');
  await run('magick', [...frames, '-strip', '+dither', '-colors', '128', '-layers', 'Optimize', '-loop', '0', gif]);
  await mkdir(join(root, 'assets'), { recursive: true });
  await copyFile(gif, output);
  console.log(`Recorded ${output}`);
} finally {
  await browser?.close();
  server.close();
  await rm(scratch, { recursive: true, force: true });
}
