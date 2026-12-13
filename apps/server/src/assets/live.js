// Text streams don't carry links or art markup, and game details don't
// stream. Refresh the server-rendered HTML without reloading the tab.
(() => {
  const board = document.querySelector('pre[data-live]');
  const stamp = document.querySelector('.fresh');
  if (!board || !stamp || !window.fetch) return;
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
          board.replaceChildren(...next.childNodes);
          const summaries = page.querySelector('main > .sr-only');
          const previous = document.querySelector('main > .sr-only');
          previous?.remove();
          if (summaries) board.after(summaries);
        }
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
