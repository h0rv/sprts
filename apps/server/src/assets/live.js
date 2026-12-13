// Text streams don't carry links or art markup, and game details don't
// stream. Refresh the server-rendered HTML without reloading the tab.
(() => {
  const board = document.querySelector('pre[data-live]');
  const stamp = document.querySelector('.fresh');
  if (!board || !stamp || !window.fetch) return;
  const rows = root => [...root.querySelectorAll('.game-row[data-scores]')];
  function snapshot(root) {
    return new Map(rows(root).flatMap(row => {
      const id = row.querySelector('a[id^="game-"]')?.id;
      return id && id !== 'game-' ? [[id, {
        row, state: row.dataset.state, status: row.dataset.status,
        scores: new Map(JSON.parse(row.dataset.scores)),
      }]] : [];
    }));
  }
  let previous = snapshot(board);
  let changed = null;
  let onlyChanges = false;
  let toggle, note;
  if (previous.size) {
    const controls = document.createElement('div');
    controls.className = 'live-controls';
    toggle = document.createElement('button');
    toggle.type = 'button';
    toggle.textContent = 'Changes only';
    toggle.setAttribute('aria-pressed', 'false');
    note = document.createElement('span');
    note.setAttribute('role', 'status');
    controls.append(toggle, note);
    stamp.after(controls);
    toggle.addEventListener('click', () => {
      onlyChanges = !onlyChanges;
      applyChanges();
    });
  }
  function applyChanges() {
    if (!toggle) return;
    for (const [id, item] of previous) item.row.hidden = onlyChanges && !changed?.has(id);
    for (const summary of document.querySelectorAll('[data-summary-for]'))
      summary.hidden = onlyChanges && !changed?.has(summary.dataset.summaryFor);
    toggle.setAttribute('aria-pressed', String(onlyChanges));
    note.textContent = !onlyChanges ? '' : !changed ? 'Waiting for next refresh' :
      !changed.size ? 'No scores or statuses changed' : `${changed.size} changed`;
  }
  function compare(next) {
    changed = new Set();
    for (const [id, item] of next) {
      const old = previous.get(id);
      if (!old) continue;
      const scoring = [...item.scores].some(([side, score]) =>
        score && old.scores.has(side) && score !== old.scores.get(side));
      if (scoring || item.state !== old.state || item.status !== old.status) changed.add(id);
      // A clock tick can count as a status update, but shouldn't flash.
      if (scoring || item.state !== old.state) item.row.classList.add('just-updated');
    }
    previous = next;
    applyChanges();
  }
  function age() {
    const seconds = Math.max(0, Math.floor(Date.now() / 1000) - Number(stamp.dataset.mtime));
    const elapsed = seconds < 10 ? 'just now' : seconds < 60 ? `${seconds}s ago` :
      seconds < 3600 ? `${Math.floor(seconds / 60)}m ago` : `${Math.floor(seconds / 3600)}h ago`;
    stamp.textContent = `updated ${elapsed}`;
  }
  age();
  const clock = setInterval(age, 5000);
  async function refresh() {
    if (document.hidden) return setTimeout(refresh, 15000);
    try {
      const response = await fetch(location.href, {headers: {Accept: 'text/html'}, cache: 'no-cache'});
      if (!response.ok || !response.headers.get('content-type')?.includes('text/html')) throw Error();
      const page = new DOMParser().parseFromString(await response.text(), 'text/html');
      const next = page.querySelector('main > pre');
      if (!next) throw Error();
      // Don't take a link or a text selection out from under the reader.
      if (!board.contains(document.activeElement) && !window.getSelection()?.toString()) {
        if (!board.isEqualNode(next)) {
          const lastField = board.querySelector('.football-field')?.textContent;
          const field = next.querySelector('.football-field');
          if (field && lastField && field.textContent !== lastField) field.classList.add('spot-moved');
          board.replaceChildren(...next.childNodes);
          const summaries = page.querySelector('main > .sr-only');
          const previous = document.querySelector('main > .sr-only');
          previous?.remove();
          if (summaries) board.after(summaries);
        }
        if (toggle) compare(snapshot(board));
        const fresh = page.querySelector('.fresh');
        if (!fresh) {
          clearInterval(clock);
          board.removeAttribute('data-live');
          stamp.remove();
          return;
        }
        stamp.dataset.mtime = fresh.dataset.mtime;
        age();
      }
      setTimeout(refresh, 15000);
    } catch {
      // Keep the last good board and its actual timestamp on failure.
      setTimeout(refresh, 30000);
    }
  }
  setTimeout(refresh, 15000);
})();
