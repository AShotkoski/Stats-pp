// Page logic: open the file, route between the overview and map pages, render.
(() => {
  const D = TMSData, C = TMSCharts;
  const $ = id => document.getElementById(id);
  const state = { SQL: null, db: null, schema: null, name: '', handle: null, loadedAt: null, revealed: false, noRespawn: false, xMode: 'date' };

  // ---- tiny DOM helper: strings become text nodes (never innerHTML) ----
  function h(tag, attrs, ...kids) {
    const e = document.createElement(tag);
    if (attrs) for (const [k, v] of Object.entries(attrs)) {
      if (v == null || v === false) continue;
      if (k === 'class') e.className = v;
      else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
      else if (k === 'style') e.style.cssText = v;
      else e.setAttribute(k, v === true ? '' : v);
    }
    for (const k of kids.flat()) if (k != null && k !== false) e.append(k instanceof Node ? k : String(k));
    return e;
  }
  const count = n => (n == null ? '–' : Number(n).toLocaleString());
  const race = D.fmtRace, dur = D.fmtDuration, date = D.fmtDate;
  const dist = m => (m >= 1000 ? `${(m / 1000).toFixed(2)} km` : `${Math.round(m)} m`);
  const clean = s => D.stripFormat(s).trim() || '(unnamed)';
  // Name with its Trackmania colours / bold / italic; every segment is its own span, so nothing leaks.
  function styled(raw, tag = 'span', attrs = null) {
    const e = h(tag, attrs);
    e.classList.add('tmname');
    const segs = D.parseFormat(raw);
    if (!segs.length || !segs.some(sg => sg.text.trim())) { e.textContent = clean(raw); return e; }
    for (const sg of segs) {
      const s = document.createElement('span');
      s.textContent = sg.text;
      if (sg.color) {
        // keep very dark colours readable on the dark page
        const v = sg.color.slice(1).split('').map(x => parseInt(x, 16));
        s.style.color = Math.max(...v) <= 4 ? '#8a919d' : sg.color;
      }
      if (sg.bold) s.style.fontWeight = '700';
      if (sg.italic) s.style.fontStyle = 'italic';
      e.appendChild(s);
    }
    e.setAttribute('aria-label', clean(raw));
    return e;
  }

  // ---- sql.js with the wasm embedded in this page ----
  function sqlReady() {
    if (!state.SQL) {
      const bin = atob(window.TMS_WASM_B64);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      state.SQL = initSqlJs({ wasmBinary: bytes });
    }
    return state.SQL;
  }

  // ---- remembered file handle (IndexedDB) ----
  const IDB = {
    open() {
      return new Promise((res, rej) => {
        const r = indexedDB.open('tms-viewer', 1);
        r.onupgradeneeded = () => r.result.createObjectStore('handles');
        r.onsuccess = () => res(r.result);
        r.onerror = () => rej(r.error);
      });
    },
    async get(key) {
      const db = await IDB.open();
      return new Promise(res => {
        const q = db.transaction('handles').objectStore('handles').get(key);
        q.onsuccess = () => res(q.result || null);
        q.onerror = () => res(null);
      });
    },
    async set(key, value) {
      const db = await IDB.open();
      return new Promise(res => {
        const tx = db.transaction('handles', 'readwrite');
        tx.objectStore('handles').put(value, key);
        tx.oncomplete = () => res();
        tx.onerror = () => res();
      });
    },
  };

  async function loadBytes(buf, name) {
    const SQL = await sqlReady();
    let db;
    try {
      db = new SQL.Database(D.patchWalHeader(buf));
      const s = D.schema(db);
      if (!s.valid) throw new Error('This file is not a Stats++ database (tables are missing).');
      if (state.db) state.db.close();
      Object.assign(state, { db, schema: s, name, loadedAt: new Date(), revealed: false });
    } catch (e) {
      if (db) db.close();
      showError(e.message && e.message.includes('not a database') ? 'This file is not an SQLite database.' : e.message);
      return;
    }
    $('load-error').hidden = true;
    updateChrome();
    render();
  }

  async function readHandle(handle) {
    const file = await handle.getFile();
    await loadBytes(await file.arrayBuffer(), file.name);
  }

  async function openPicker() {
    if (!window.showOpenFilePicker) { $('file-input').click(); return; }
    try {
      const [handle] = await window.showOpenFilePicker({
        id: 'tms-stats-db',
        types: [{ description: 'SQLite database', accept: { 'application/octet-stream': ['.db'] } }],
      });
      state.handle = handle;
      await IDB.set('statsdb', handle);
      await readHandle(handle);
    } catch (e) {
      if (e.name !== 'AbortError') showError(e.message);
    }
  }

  async function reopen() {
    const handle = state.handle || (await IDB.get('statsdb'));
    if (!handle) return openPicker();
    try {
      let perm = await handle.queryPermission({ mode: 'read' });
      if (perm !== 'granted') perm = await handle.requestPermission({ mode: 'read' });
      if (perm !== 'granted') return;
      state.handle = handle;
      await readHandle(handle);
    } catch (e) {
      showError(`Could not read the remembered file (${e.message}). Open it again.`);
      $('btn-reopen').hidden = true;
    }
  }

  function showError(msg) {
    const e = $('load-error');
    e.textContent = msg;
    e.hidden = false;
    $('empty').hidden = false;
    $('view').hidden = true;
  }

  function updateChrome() {
    const st = $('file-status');
    if (state.db) {
      const t = state.loadedAt;
      st.textContent = `${state.name}, schema v${state.schema.version}, read at ${String(t.getHours()).padStart(2, '0')}:${String(t.getMinutes()).padStart(2, '0')}`;
    }
    $('btn-refresh').hidden = !(state.db && state.handle);
    $('btn-reopen').hidden = !!state.db || !$('btn-reopen').dataset.available;
    $('btn-open').textContent = state.db ? 'Open another file' : 'Open stats.db';
  }

  // ---- routing ----
  function route() {
    const m = location.hash.match(/^#map\/(.+)$/);
    return m ? { page: 'map', uid: decodeURIComponent(m[1]) } : { page: 'overview' };
  }
  function render() {
    C.hideTip();
    if (!state.db) { $('empty').hidden = false; $('view').hidden = true; return; }
    $('empty').hidden = true;
    const view = $('view');
    view.hidden = false;
    view.replaceChildren();
    const r = route();
    if (r.page === 'map') renderMap(view, r.uid);
    else renderOverview(view);
  }

  // ---- reusable pieces ----
  function tableEl(cols, data, opts = {}) {
    const thead = h('thead', null, h('tr', null, cols.map(c => h('th', { class: c.r ? 'r' : null, scope: 'col' }, c.label))));
    const tbody = h('tbody', null, data.map(row => h('tr', null, cols.map(c => h('td', { class: c.r ? 'r' : null }, c.get(row))))));
    return h('div', { class: 'table-wrap' + (opts.cls ? ' ' + opts.cls : '') }, h('table', null, thead, tbody));
  }
  function dataDetails(cols, data) {
    return h('details', { class: 'data' }, h('summary', null, 'Show data'), tableEl(cols, data));
  }
  function legend(items) {
    return h('ul', { class: 'legend' }, items.map(i => h('li', null, h('span', { class: `key-${i.kind || 'line'}`, style: `--c:${i.color}` }), i.label)));
  }
  function panel(title, wide) {
    return h('section', { class: 'panel' + (wide ? ' wide' : '') }, h('h2', null, title));
  }
  // draw after the panel is in the DOM (needs its width); redraw on resize
  const drawers = [];
  function chartBox(p, draw) {
    const box = h('div', { class: 'chart' });
    p.append(box);
    drawers.push(() => draw(box));
    return box;
  }
  function flushCharts() { for (const d of drawers) d(); }
  const X_MODES = [['date', 'Date'], ['run', 'Run #'], ['finish', 'Finish #']];
  const xCharts = [];   // drawers of the charts that follow state.xMode
  let resizeT;
  window.addEventListener('resize', () => { clearTimeout(resizeT); resizeT = setTimeout(flushCharts, 150); });

  const MEDALS = [['author', 'Author', 'author_time'], ['gold', 'Gold', 'gold_time'], ['silver', 'Silver', 'silver_time'], ['bronze', 'Bronze', 'bronze_time']];
  function medalFor(m, t) {
    if (!(t > 0)) return null;
    for (const [cls, name, key] of MEDALS) if (m[key] > 0 && t <= m[key]) return { cls, name };
    return null;
  }
  function tagChips(tags) {
    return tags.length ? h('span', { class: 'tags' }, tags.map(t => h('span', { class: 'tag-chip' }, t))) : h('span', { class: 'dim' }, '–');
  }

  // medal marker of the best known time, then the gap to the next medal
  function medalMarker(m) {
    const got = m.known ? medalFor(m, m.known) : null;
    return got ? h('span', { class: `medal ${got.cls}`, title: got.name, 'aria-label': got.name }) : h('span', { class: 'dim' }, '–');
  }

  // ---- overview ----
  let sortKey = 'last_played', sortDir = -1, filterText = '';
  const selTags = new Set();      // lower-case; a map must have all of them
  function totalsEl(t) {
    const tot = [
      ['Maps', count(t.maps)], ['Time on map', dur(t.wall)], ['Driving time', dur(t.active)],
      ['Race time', dur(t.race)], ['Runs', count(t.runs)], ['Finishes', count(t.finishes)],
      ['Resets', count(t.resets)], ['Respawns', count(t.respawns)],
    ];
    return h('dl', { class: 'totals' }, tot.map(([k, v]) => h('div', null, h('dt', null, k), h('dd', null, v))));
  }

  const MAP_COLS = [
    { key: 'name', label: 'Map', sort: m => clean(m.name).toLowerCase(), get: m => styled(m.name, 'a', { class: 'maplink', href: `#map/${encodeURIComponent(m.uid)}` }) },
    { key: 'author', label: 'Author', sort: m => clean(m.author).toLowerCase(), get: m => styled(m.author) },
    { key: 'medal', label: 'Medal', sort: m => { const g = m.known ? medalFor(m, m.known) : null; return g ? ['bronze', 'silver', 'gold', 'author'].indexOf(g.cls) : -1; }, get: m => medalMarker(m) },
    { key: 'wall', label: 'Time on map', r: true, sort: m => m.wall, get: m => dur(m.wall) },
    { key: 'active', label: 'Driving', r: true, sort: m => m.active, get: m => dur(m.active) },
    { key: 'runs', label: 'Runs', r: true, sort: m => m.runs, get: m => count(m.runs) },
    { key: 'finishes', label: 'Finishes', r: true, sort: m => m.finishes, get: m => count(m.finishes) },
    { key: 'best', label: 'Best', r: true, sort: m => m.best ?? Infinity, get: m => (m.best ? race(m.best) : h('span', { class: 'dim' }, '–')) },
    { key: 'last_played', label: 'Last played', r: true, sort: m => m.last_played || 0, get: m => date(m.last_played, true) },
    { key: 'tags', label: 'Tags', sort: m => m.tags.join(',').toLowerCase(), get: m => tagChips(m.tags) },
  ];

  // sortable map table; `filter(m)` decides which rows are listed
  function mapTable(list, filter) {
    const col = MAP_COLS.find(c => c.key === sortKey) || MAP_COLS[0];
    const data = list.filter(filter)
      .sort((a, b) => { const x = col.sort(a), y = col.sort(b); return (x < y ? -1 : x > y ? 1 : 0) * sortDir; });
    const thead = h('thead', null, h('tr', null, MAP_COLS.map(c => h('th', {
      class: c.r ? 'r' : null, scope: 'col', 'aria-sort': c.key === sortKey ? (sortDir > 0 ? 'ascending' : 'descending') : null,
    }, h('button', { type: 'button', onclick: () => {
      if (sortKey === c.key) sortDir = -sortDir; else { sortKey = c.key; sortDir = c.r ? -1 : 1; }
      render();
    } }, c.label)))));
    const tbody = h('tbody', null, data.map(m => h('tr', {
      class: 'clickable', onclick: ev => { if (!ev.target.closest('a')) location.hash = `#map/${encodeURIComponent(m.uid)}`; },
    }, MAP_COLS.map(c => h('td', { class: c.r ? 'r' : null }, c.get(m))))));
    const empty = data.length ? null : h('p', { class: 'muted', style: 'padding:0.75rem' }, 'No maps');
    return h('div', { class: 'table-wrap' }, h('table', null, thead, tbody), empty);
  }

  function renderOverview(view) {
    drawers.length = 0;
    const o = D.overview(state.db, state.schema);
    view.append(h('h1', null, 'All maps'));
    view.append(totalsEl(o.totals));

    const tags = D.tagList(o.maps);
    for (const t of [...selTags]) if (!tags.some(x => x.toLowerCase() === t)) selTags.delete(t);
    const holder = h('div');
    const textMatch = m => {
      const f = filterText.trim().toLowerCase();
      return !f || clean(m.name).toLowerCase().includes(f) || clean(m.author).toLowerCase().includes(f)
        || m.tags.some(t => t.toLowerCase().includes(f));
    };
    const tagMatch = m => [...selTags].every(t => m.tags.some(x => x.toLowerCase() === t));
    const draw = () => holder.replaceChildren(mapTable(o.maps, m => textMatch(m) && tagMatch(m)));

    const tools = h('div', { class: 'table-tools' }, h('h2', null, 'Maps'),
      h('input', { class: 'search', type: 'search', value: filterText, 'aria-label': 'Filter maps',
        oninput: ev => { filterText = ev.target.value; draw(); } }));
    if (tags.length) {
      tools.append(h('div', { class: 'chips', role: 'group', 'aria-label': 'Tags' }, tags.map(t => {
        const key = t.toLowerCase();
        const b = h('button', { type: 'button', class: 'chip', 'aria-pressed': selTags.has(key) ? 'true' : 'false' }, t);
        b.addEventListener('click', () => {
          if (selTags.has(key)) selTags.delete(key); else selTags.add(key);
          b.setAttribute('aria-pressed', selTags.has(key) ? 'true' : 'false');
          draw();
        });
        return b;
      })));
    }
    view.append(tools, holder);
    draw();

    // hidden maps: only after an explicit confirmation; forgotten on reload. The button is there whether or
    // not any map is hidden, so it says nothing about them.
    if (!state.schema.hasHidden) return;
    const hiddenSection = h('section', { class: 'hidden-maps' });
    view.append(hiddenSection);
    const drawHidden = () => {
      if (!state.revealed) {
        hiddenSection.replaceChildren(h('button', { type: 'button', class: 'btn', onclick: () => {
          if (window.confirm('Show hidden maps?')) { state.revealed = true; drawHidden(); }
        } }, 'Hidden maps'));
        return;
      }
      hiddenSection.replaceChildren(
        h('div', { class: 'table-tools' }, h('h2', null, 'Hidden'),
          h('button', { type: 'button', class: 'btn', onclick: () => { state.revealed = false; drawHidden(); } }, 'Hide')),
        totalsEl(o.hiddenTotals),
        mapTable(o.hidden, textMatch));
    };
    drawHidden();
  }

  // ---- map page ----
  function renderMap(view, uid) {
    drawers.length = 0;
    const d = D.mapDetail(state.db, state.schema, uid);
    view.append(h('a', { class: 'back', href: '#' }, 'All maps'));
    if (!d || (d.map.hidden && !state.revealed)) { view.append(h('p', null, '–')); return; }
    const m = d.map, c = d.counts, tm = d.timers;
    view.append(h('div', { class: 'map-head' },
      h('div', null, styled(m.name, 'h1'), styled(m.author, 'p', { class: 'sub' }), m.tags.length ? tagChips(m.tags) : null),
      h('p', { class: 'uid' }, m.uid)));

    // timing board: best known time and the medal ladder
    const gamePb = m.game_pb_at_first_seen > 0 ? m.game_pb_at_first_seen : null;
    const best = c.best > 0 ? c.best : null;
    const known = [best, gamePb].filter(Boolean);
    const shown = known.length ? Math.min(...known) : null;
    const board = h('section', { class: 'board', 'aria-label': 'Best time' },
      h('div', null,
        h('p', { class: 'label' }, best && best === shown ? 'Best recorded finish' : gamePb ? 'Game PB at first visit' : 'Best time'),
        h('p', { class: 'time' }, shown ? race(shown) : '–'),
        h('p', { class: 'note' }, best && gamePb && best !== shown ? `Best recorded finish ${race(best)}` : best && medalFor(m, best) ? medalFor(m, best).name : '')),
      ladder(m, best, gamePb));
    view.append(board);

    const rate = c.started > 0 ? `${Math.round(c.finishes / c.started * 100)}%` : '–';
    const tiles = [
      ['Time on map', dur(tm.wall)],
      ['Driving time', dur(tm.active)],
      ['Race time', dur(c.race)],
      ['Sessions', count(tm.sessions)],
      ['Runs', count(c.runs)],
      ['Finishes', count(c.finishes)],
      ['Resets', count(c.resets)],
      ['Respawns', count(c.respawns)],
      ['Finish rate', rate],
      ['First finish', d.firstFinish ? race(d.firstFinish.finish_ms) : '–', d.firstFinish ? date(d.firstFinish.at) : null],
      ['Last finish', d.finishes.length ? race(d.finishes[d.finishes.length - 1].finish_ms) : '–'],
      ['Average finish', c.avg_finish ? race(c.avg_finish) : '–'],
      ['Best no-respawn', d.bestNoRespawn ? race(d.bestNoRespawn.ms) : '–', d.bestNoRespawn ? date(d.bestNoRespawn.at) : null],
      ['Game PB at first visit', gamePb ? race(gamePb) : '–', gamePb && m.first_seen ? date(m.first_seen) : null],
    ];
    view.append(h('dl', { class: 'tiles' }, tiles.map(([k, v, s]) => h('div', null, h('dt', null, k), h('dd', null, v, s ? h('small', null, s) : null)))));

    // x axis of the PB and rank charts: redraws only those
    xCharts.length = 0;
    const xSel = h('select', { class: 'select', 'aria-label': 'X axis' },
      X_MODES.map(([v, l]) => h('option', { value: v, selected: state.xMode === v }, l)));
    xSel.addEventListener('change', () => { state.xMode = xSel.value; for (const f of xCharts) f(); });
    view.append(h('div', { class: 'charts-tools' }, h('label', null, 'X axis', xSel)));
    const charts = h('div', { class: 'charts' });
    view.append(charts);
    charts.append(pbPanel(d), rankPanel(d), resetsPanel(d), respawnsPanel(d), positionsPanel(d));
    view.append(cpBlock(d), sessionsBlock(d), runsBlock(d));
    requestAnimationFrame(flushCharts);
  }

  function ladder(m, best, gamePb) {
    const medals = MEDALS.filter(([, , k]) => m[k] > 0).map(([cls, name, k]) => ({ cls, name, ms: m[k] }));
    if (!medals.length) return h('div');
    // faster times to the right; the range spans the medals and the marked times
    const vals = medals.map(x => x.ms).concat([best, gamePb].filter(Boolean));
    const lo = Math.min(...vals), hi = Math.max(...vals);
    const pad = (hi - lo) * 0.06 || 1000;
    const pos = ms => `${((hi + pad - ms) / (hi - lo + 2 * pad)) * 100}%`;
    const box = h('div', { class: 'ladder', role: 'img', 'aria-label': `Medal ladder: ${medals.map(x => `${x.name} ${race(x.ms)}`).join(', ')}${best ? `; best recorded ${race(best)}` : ''}` },
      h('div', { class: 'track' }));
    for (const x of medals) box.append(h('div', { class: 'tick', style: `left:${pos(x.ms)};--c:var(--medal-${x.cls})` }, h('span', null, x.name), h('b', null, race(x.ms))));
    if (best) box.append(h('div', { class: 'you', style: `left:${pos(best)}` }, 'You'));
    // the game PB marker is labelled only when it would not collide with "You"
    if (gamePb && gamePb !== best) {
      const close = best && Math.abs(gamePb - best) / (hi - lo + 2 * pad) < 0.12;
      box.append(h('div', { class: 'you game', style: `left:${pos(gamePb)}`, title: `Game PB at first visit ${race(gamePb)}` }, close ? '' : 'Game PB'));
    }
    return box;
  }

  // x of a time-plot point for the chosen x axis (state.xMode), and the chart options it needs
  const xOf = (at, runNo, finNo) => (state.xMode === 'run' ? runNo : state.xMode === 'finish' ? finNo : at);
  const xOpts = () => (state.xMode === 'date' ? {}
    : { xNumeric: true, xTitle: v => `${state.xMode === 'run' ? 'Run' : 'Finish'} ${v}` });
  const ordLabel = (runNo, finNo) => `Run ${runNo ?? '–'}${finNo ? ` · Finish ${finNo}` : ''}`;

  function pbPanel(d) {
    const p = panel('PB progression');
    // finishes with at least one respawn, at their no-respawn time
    const nrFins = d.finishes.filter(f => f.respawns > 0 && f.no_respawn_ms != null);
    if (d.pbSteps.length + d.finishes.length < 2) { p.append(h('p', { class: 'none' }, '–')); return p; }
    const keys = [{ label: 'PB', color: 'var(--series-1)' }, { label: 'Finish', color: 'var(--series-2)', kind: 'dot' }];
    const head = h('div', { class: 'panel-tools' });
    const legendBox = h('div');
    const btn = h('button', { type: 'button', class: 'chip', 'aria-pressed': String(state.noRespawn) }, 'No-respawn times');
    btn.disabled = !nrFins.length;
    head.append(legendBox, btn);
    p.append(head);
    const drawLegend = () => legendBox.replaceChildren(legend(state.noRespawn && nrFins.length
      ? keys.concat([{ label: 'No-respawn', color: 'var(--series-3)', kind: 'up' }]) : keys));
    drawLegend();
    chartBox(p, b => {
      const steps = d.pbSteps.map(s => ({ x: xOf(s.at, s.runNo, s.finNo), y: s.ms, label: s.source === 'game' ? 'game PB at first visit' : 'PB' }));
      const fins = d.finishes.map(f => ({ x: xOf(f.at, f.run_no, f.fin_no), y: f.finish_ms, label: `${f.is_pb ? 'PB · ' : ''}${ordLabel(f.run_no, f.fin_no)}` }));
      const nrs = nrFins.map(f => ({ x: xOf(f.at, f.run_no, f.fin_no), y: f.no_respawn_ms, label: `no-respawn · ${ordLabel(f.run_no, f.fin_no)}` }));
      // the PB line runs to the last finish (date, finish #) or the last run (run #)
      const extendTo = state.xMode === 'run' ? d.nRuns : state.xMode === 'finish' ? d.nFinishes : Math.max(...steps.concat(fins).map(q => q.x));
      C.timeChart(b, [
        { name: 'PB', color: 'var(--series-1)', points: steps, step: true, r: 4 },
        { name: 'Finish', color: 'var(--series-2)', points: fins, line: false, r: 4 },
      ].concat(state.noRespawn && nrs.length ? [{ name: 'No-respawn', color: 'var(--series-3)', points: nrs, line: false, shape: 'up' }] : []),
      { yFormat: v => race(v), extendTo, endLabels: (s, last) => (s.name === 'PB' ? race(last.y) : ''), ...xOpts() });
    });
    const redraw = drawers[drawers.length - 1];
    xCharts.push(redraw);
    btn.addEventListener('click', () => {
      state.noRespawn = !state.noRespawn;
      btn.setAttribute('aria-pressed', String(state.noRespawn));
      drawLegend();
      redraw();
    });
    p.append(dataDetails([
      { label: 'Date', get: r => date(r.at, true) }, { label: 'Time', r: true, get: r => race(r.ms) },
      { label: 'Source', get: r => (r.source === 'game' ? 'Game PB at first visit' : ordLabel(r.runNo, r.finNo)) },
    ], d.pbSteps));
    return p;
  }

  function rankPanel(d) {
    const p = panel('Leaderboard position');
    if (!d.ranks.length) { p.append(h('p', { class: 'none' }, '–')); return p; }
    const zones = [];
    for (const r of d.ranks) if (!zones.includes(r.zone_name)) zones.push(r.zone_name);
    zones.sort((a, b) => (a === 'World' ? -1 : b === 'World' ? 1 : 0));
    // zones differ by orders of magnitude, so one small chart per zone, each on its own scale
    for (const z of zones.slice(0, 4)) {
      const rows = d.ranks.filter(r => r.zone_name === z);
      p.append(h('h3', { class: 'mini-title' }, z || 'Zone'));
      if (rows.length < 2) { p.append(h('p', { class: 'none' }, rows.length ? `#${count(rows[0].position)}` : '–')); continue; }
      chartBox(p, box => {
        const pts = rows.map(r => ({ x: xOf(r.fetched_at, r.run_no, r.fin_no), y: r.position,
          label: `${z || 'Zone'}${r.length > 0 ? ` / ${count(r.length)}` : ''} · ${ordLabel(r.run_no, r.fin_no)}` }));
        C.timeChart(box, [{ name: z, color: 'var(--series-1)', points: pts, r: 3 }],
          { height: 130, invert: true, floor: 1, yFormat: v => `#${Math.round(v).toLocaleString()}`, endLabels: (s, last) => `#${last.y.toLocaleString()}`, ...xOpts() });
      });
      xCharts.push(drawers[drawers.length - 1]);
    }
    p.append(dataDetails([
      { label: 'Fetched', get: r => date(r.fetched_at, true) }, { label: 'Zone', get: r => r.zone_name },
      { label: 'Position', r: true, get: r => (r.length > 0 ? `${count(r.position)} / ${count(r.length)}` : count(r.position)) },
      { label: 'Asked for', r: true, get: r => race(r.requested_score) }, { label: 'Answered for', r: true, get: r => (r.score ? race(r.score) : '–') },
      { label: 'Run', r: true, get: r => r.run_no ?? '–' },
    ], d.ranks.slice().reverse()));
    return p;
  }

  function resetsPanel(d) {
    const p = panel('Resets by highest CP');
    if (!d.resetsByCp.length) { p.append(h('p', { class: 'none' }, '–')); return p; }
    const maxCp = Math.max(...d.resetsByCp.map(r => r.cp));
    const bars = [];
    for (let i = 0; i <= maxCp; i++) bars.push({ x: String(i), y: (d.resetsByCp.find(r => r.cp === i) || { n: 0 }).n });
    chartBox(p, box => C.columnChart(box, bars, { xTitle: 'CP' }));
    p.append(dataDetails([{ label: 'Highest CP', r: true, get: r => r.cp }, { label: 'Resets', r: true, get: r => count(r.n) }], d.resetsByCp));
    return p;
  }

  function respawnsPanel(d) {
    const p = panel('Respawns by CP');
    if (!d.respawnsByCp.length) { p.append(h('p', { class: 'none' }, '–')); return p; }
    const maxCp = Math.max(...d.respawnsByCp.map(r => r.cp));
    const bars = [];
    for (let i = 0; i <= maxCp; i++) bars.push({ x: String(i), y: (d.respawnsByCp.find(r => r.cp === i) || { n: 0 }).n });
    chartBox(p, box => C.columnChart(box, bars, { xTitle: 'CP', color: 'var(--series-2)' }));
    p.append(dataDetails([{ label: 'CP', r: true, get: r => r.cp }, { label: 'Respawns', r: true, get: r => count(r.n) }], d.respawnsByCp));
    return p;
  }

  function positionsPanel(d) {
    const p = panel('Reset and respawn positions', true);
    const path = d.path;
    if (!d.positions.length && !path) { p.append(h('p', { class: 'none' }, '–')); return p; }
    const resets = d.positions.filter(q => q.kind === 'reset');
    const resp = d.positions.filter(q => q.kind === 'respawn');
    const info = q => `Run ${q.run_no ?? '–'} · CP ${q.cp ?? '–'}${q.speed != null ? ` · ${Math.round(q.speed)} km/h` : ''}`;
    const keys = [];
    if (path) {
      const which = path.finished && path.finishMs != null ? `best finish ${race(path.finishMs)}`
        : `furthest run, ${path.maxCp > 0 ? `CP ${path.maxCp}` : 'no CP'}`;
      keys.push({ label: `Driven line (${which})`, color: 'var(--muted-series)', kind: 'line' });
    }
    if (d.marks.length) keys.push({ label: 'CP', color: 'var(--series-4)', kind: 'square' });
    if (path) keys.push({ label: 'Start', color: 'var(--series-3)', kind: 'up' });
    keys.push({ label: `Reset (${resets.length})`, color: 'var(--series-1)', kind: 'dot' }, { label: `Respawn (${resp.length})`, color: 'var(--series-2)', kind: 'diamond' });
    // rotation (degrees), kept across redraws of this page
    const view = { yaw: 0, pitch: 90 };
    const top = h('button', { type: 'button', class: 'chip' }, 'Top view');
    p.append(h('div', { class: 'panel-tools' }, legend(keys), top));
    const marks = d.marks.map(m => ({ cp: m.cp, x: m.x, y: m.y, z: m.z, finish: !!m.is_finish }));
    const pt = q => ({ x: q.x, y: q.y, z: q.z, info: info(q) });
    chartBox(p, box => C.mapScatter(box, [
      { name: 'Reset', color: 'var(--series-1)', shape: 'circle', points: resets.map(pt) },
      { name: 'Respawn', color: 'var(--series-2)', shape: 'diamond', points: resp.map(pt) },
    ], { path: path ? path.segments : [], marks, view }));
    const redraw = drawers[drawers.length - 1];
    top.addEventListener('click', () => { view.yaw = 0; view.pitch = 90; redraw(); });
    p.append(dataDetails([
      { label: 'Type', get: q => q.kind }, { label: 'Run', r: true, get: q => q.run_no ?? '–' }, { label: 'CP', r: true, get: q => q.cp ?? '–' },
      { label: 'x', r: true, get: q => q.x.toFixed(1) }, { label: 'y', r: true, get: q => (q.y != null ? q.y.toFixed(1) : '–') },
      { label: 'z', r: true, get: q => q.z.toFixed(1) },
      { label: 'Speed', r: true, get: q => (q.speed != null ? `${Math.round(q.speed)} km/h` : '–') },
    ], d.positions));
    return p;
  }

  function cpBlock(d) {
    const s = h('section', { class: 'block' }, h('h2', null, 'Checkpoints'));
    if (!d.cpTable.length) { s.append(h('p', { class: 'muted' }, '–')); return s; }
    s.append(tableEl([
      { label: 'CP', get: r => (r.is_finish ? `${r.cp} (finish)` : r.cp) },
      { label: 'Passed', r: true, get: r => count(r.n) },
      { label: 'Best split', r: true, get: r => race(r.best_ms) },
      { label: 'Average split', r: true, get: r => race(r.avg_ms) },
      { label: 'Average speed', r: true, get: r => (r.avg_speed != null ? `${Math.round(r.avg_speed)} km/h` : '–') },
      { label: 'Best speed', r: true, get: r => (r.max_speed != null ? `${Math.round(r.max_speed)} km/h` : '–') },
    ], d.cpTable));
    return s;
  }

  function sessionsBlock(d) {
    const s = h('section', { class: 'block' }, h('h2', null, 'Sessions'));
    s.append(tableEl([
      { label: 'Started', get: r => date(r.started_at, true) },
      { label: 'Mode', get: r => r.mode || '–' },
      { label: 'Game mode', get: r => r.game_mode || '–' },
      { label: 'Server', get: r => (r.server_name ? styled(r.server_name) : '–') },
      { label: 'Time on map', r: true, get: r => dur(r.wall_ms) },
      { label: 'Driving', r: true, get: r => dur(r.active_ms) },
      { label: 'Runs', r: true, get: r => count(r.runs) },
      { label: 'Finishes', r: true, get: r => count(r.finishes) },
      { label: 'Plugin', get: r => r.plugin_version || '–' },
    ], d.sessions));
    return s;
  }

  function runsBlock(d) {
    const s = h('section', { class: 'block' }, h('h2', null, 'Runs'));
    if (!d.runs.length) { s.append(h('p', { class: 'muted' }, '–')); return s; }
    const cols = ['', 'Date', 'Ended', 'Duration', 'Finish', 'No-respawn', 'Max CP', 'Respawns', 'PB', 'Rank', 'Driving', 'Distance'];
    const tbody = h('tbody');
    for (const r of d.runs) {
      const chev = h('span', { class: 'chev', 'aria-hidden': 'true' }, r.events ? '+' : '');
      const tr = h('tr', { class: r.events ? 'clickable' : null, tabindex: r.events ? 0 : null, 'aria-expanded': r.events ? 'false' : null },
        h('td', null, chev),
        h('td', null, date(r.started_at, true)),
        h('td', null, h('span', { class: `tag ${r.end_reason}` }, r.end_reason)),
        h('td', { class: 'r' }, race(r.duration_ms)),
        h('td', { class: 'r' }, r.finish_ms ? race(r.finish_ms) : h('span', { class: 'dim' }, '–')),
        h('td', { class: 'r' }, r.no_respawn_ms != null ? race(r.no_respawn_ms) : h('span', { class: 'dim' }, '–')),
        h('td', { class: 'r' }, r.max_cp),
        h('td', { class: 'r' }, r.respawns),
        h('td', null, r.is_pb ? h('span', { class: 'tag pb' }, 'PB') : ''),
        h('td', { class: 'r' }, r.world_rank ? `#${count(r.world_rank)}` : h('span', { class: 'dim' }, '–')),
        h('td', { class: 'r' }, r.active_ms != null ? dur(r.active_ms) : h('span', { class: 'dim' }, '–')),
        h('td', { class: 'r' }, r.distance != null ? dist(r.distance) : h('span', { class: 'dim' }, '–')));
      tbody.append(tr);
      if (!r.events) continue;
      let open = null;
      const toggle = () => {
        if (open) { open.remove(); open = null; chev.textContent = '+'; tr.setAttribute('aria-expanded', 'false'); return; }
        const ev = D.runEvents(state.db, r.id);
        open = h('tr', { class: 'events-row' }, h('td', { colspan: cols.length }, tableEl([
          { label: '#', r: true, get: e => e.seq }, { label: 'Event', get: e => e.type }, { label: 'CP', r: true, get: e => e.cp ?? '–' },
          { label: 'Lap', r: true, get: e => e.lap ?? '–' }, { label: 'Race time', r: true, get: e => race(e.race_ms) },
          { label: 'Speed', r: true, get: e => (e.speed != null ? `${Math.round(e.speed)} km/h` : '–') },
          { label: 'Position (x, z)', r: true, get: e => (e.x != null ? `${e.x.toFixed(0)}, ${e.z.toFixed(0)}` : '–') },
        ], ev)));
        tr.after(open);
        chev.textContent = '−';
        tr.setAttribute('aria-expanded', 'true');
      };
      tr.addEventListener('click', toggle);
      tr.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); toggle(); } });
    }
    s.append(h('div', { class: 'table-wrap' }, h('table', null,
      h('thead', null, h('tr', null, cols.map((c, i) => h('th', { class: i >= 3 && i !== 8 ? 'r' : null, scope: 'col' }, c)))), tbody)));
    return s;
  }

  // ---- wiring ----
  $('btn-open').addEventListener('click', openPicker);
  $('btn-reopen').addEventListener('click', reopen);
  $('btn-refresh').addEventListener('click', () => state.handle && readHandle(state.handle).catch(e => showError(e.message)));
  $('file-input').addEventListener('change', async ev => {
    const f = ev.target.files[0];
    if (f) { state.handle = null; await loadBytes(await f.arrayBuffer(), f.name); }
    ev.target.value = '';
  });
  let dragDepth = 0;
  window.addEventListener('dragenter', e => { e.preventDefault(); dragDepth++; $('drop-overlay').hidden = false; });
  window.addEventListener('dragover', e => e.preventDefault());
  window.addEventListener('dragleave', () => { if (--dragDepth <= 0) { dragDepth = 0; $('drop-overlay').hidden = true; } });
  window.addEventListener('drop', async e => {
    e.preventDefault();
    dragDepth = 0;
    $('drop-overlay').hidden = true;
    const item = e.dataTransfer.items && e.dataTransfer.items[0];
    if (item && item.getAsFileSystemHandle) {
      try {
        const handle = await item.getAsFileSystemHandle();
        if (handle && handle.kind === 'file') { state.handle = handle; await IDB.set('statsdb', handle); await readHandle(handle); return; }
      } catch (_) { /* fall back to the plain file */ }
    }
    const f = e.dataTransfer.files[0];
    if (f) { state.handle = null; await loadBytes(await f.arrayBuffer(), f.name); }
  });
  window.addEventListener('hashchange', () => { render(); window.scrollTo(0, 0); });

  (async () => {
    sqlReady();
    if (window.TMS_TEST_DB) {  // test hook: the build test injects a database
      const bin = atob(window.TMS_TEST_DB);
      const b = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) b[i] = bin.charCodeAt(i);
      await loadBytes(b.buffer, 'stats.db (test)');
      return;
    }
    try {
      if ('indexedDB' in window && (await IDB.get('statsdb'))) { $('btn-reopen').dataset.available = '1'; $('btn-reopen').hidden = false; }
    } catch (_) { /* no IndexedDB on this origin */ }
  })();
})();
