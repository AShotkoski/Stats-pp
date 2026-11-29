// Query layer: everything the page shows comes from here. Pure functions over a sql.js Database.
const TMSData = (() => {
  // SQLite's header says WAL (bytes 18/19 = 2); sql.js needs rollback-journal mode (1) to open it.
  function patchWalHeader(bytes) {
    const b = new Uint8Array(bytes);
    if (b.length >= 100 && (b[18] === 2 || b[19] === 2)) { b[18] = 1; b[19] = 1; }
    return b;
  }

  function rows(db, sql, params = []) {
    const st = db.prepare(sql);
    try {
      st.bind(params);
      const out = [];
      while (st.step()) out.push(st.getAsObject());
      return out;
    } finally {
      st.free();
    }
  }
  const one = (db, sql, params) => rows(db, sql, params)[0] || null;

  function schema(db) {
    const tables = new Set(rows(db, "SELECT name FROM sqlite_master WHERE type = 'table'").map(r => r.name));
    const runCols = tables.has('runs') ? new Set(rows(db, 'PRAGMA table_info(runs)').map(r => r.name)) : new Set();
    const sesCols = tables.has('sessions') ? new Set(rows(db, 'PRAGMA table_info(sessions)').map(r => r.name)) : new Set();
    const mapCols = tables.has('maps') ? new Set(rows(db, 'PRAGMA table_info(maps)').map(r => r.name)) : new Set();
    const v = tables.has('meta') ? one(db, "SELECT value FROM meta WHERE key = 'schema_version'") : null;
    return {
      version: v ? Number(v.value) : 0,
      valid: ['maps', 'sessions', 'runs', 'events'].every(t => tables.has(t)),
      hasEndedAt: runCols.has('ended_at'),
      hasRanks: tables.has('ranks'),
      hasRunExtra: runCols.has('active_ms') && runCols.has('distance'),           // v3
      hasSessionExtra: sesCols.has('game_mode') && sesCols.has('server_name'),    // v3
      hasHidden: mapCols.has('hidden'),                                          // v4
      hasTags: tables.has('map_tags'),                                           // v4
      hasNoRespawn: runCols.has('no_respawn_ms'),                                // v6
      hasPaths: tables.has('map_paths'),                                         // v7
    };
  }

  // map_paths.points: segments split by '|', points by ';', each "x,y,z" (see the plugin's PathBuf::Encode)
  function parsePath(points) {
    const segments = [];
    for (const seg of String(points || '').split('|')) {
      const pts = [];
      for (const p of seg.split(';')) {
        const c = p.split(',');
        if (c.length < 3) continue;
        const x = Number(c[0]), y = Number(c[1]), z = Number(c[2]);
        if (isFinite(x) && isFinite(z)) pts.push({ x, y: isFinite(y) ? y : null, z });
      }
      if (pts.length >= 2) segments.push(pts);
    }
    return segments;
  }

  // driven line of the best run so far (v7), null when none is stored
  function mapPath(db, s, uid) {
    if (!s.hasPaths) return null;
    const r = one(db, 'SELECT run_id, finished, finish_ms, max_cp, points FROM map_paths WHERE map_uid = ?', [uid]);
    if (!r) return null;
    const segments = parsePath(r.points);
    if (!segments.length) return null;
    return { runId: r.run_id, finished: !!r.finished, finishMs: r.finish_ms, maxCp: r.max_cp, segments };
  }

  // SQL expression for when a run ended (v1 files have no ended_at column).
  const endedExpr = (s, a = 'r') => s.hasEndedAt
    ? `COALESCE(${a}.ended_at, ${a}.started_at + ${a}.duration_ms / 1000)`
    : `(${a}.started_at + ${a}.duration_ms / 1000)`;

  // Medal of the best known time (min of best recorded finish and the game PB at the first visit).
  function bestKnown(best, gamePb) {
    const k = [best, gamePb].filter(v => v > 0);
    return k.length ? Math.min(...k) : null;
  }

  function tagsByMap(db, s) {
    const out = new Map();
    if (!s.hasTags) return out;
    for (const r of rows(db, 'SELECT map_uid, tag FROM map_tags ORDER BY tag COLLATE NOCASE')) {
      if (!out.has(r.map_uid)) out.set(r.map_uid, []);
      out.get(r.map_uid).push(r.tag);
    }
    return out;
  }

  // All maps with their per-map numbers; `hidden` maps are returned separately and are not part of `totals`.
  function overview(db, s) {
    const all = rows(db, `SELECT m.uid, m.name, m.author, m.author_time, m.gold_time, m.silver_time, m.bronze_time,
        m.game_pb_at_first_seen AS game_pb, m.first_seen, m.last_seen, ${s.hasHidden ? 'm.hidden' : '0 AS hidden'},
        COALESCE(se.wall, 0) AS wall, COALESCE(se.active, 0) AS active, COALESCE(se.sessions, 0) AS sessions, se.last_end,
        COALESCE(ru.runs, 0) AS runs, COALESCE(ru.finishes, 0) AS finishes, COALESCE(ru.resets, 0) AS resets,
        COALESCE(ru.respawns, 0) AS respawns, COALESCE(ru.race, 0) AS race, ru.best, ru.last_run
      FROM maps m
      LEFT JOIN (SELECT map_uid, SUM(wall_ms) AS wall, SUM(active_ms) AS active, COUNT(*) AS sessions, MAX(ended_at) AS last_end
                 FROM sessions GROUP BY map_uid) se ON se.map_uid = m.uid
      LEFT JOIN (SELECT r.map_uid, COUNT(*) AS runs, SUM(r.end_reason = 'finish') AS finishes,
                        SUM(r.end_reason = 'reset') AS resets, SUM(r.respawns) AS respawns, SUM(r.duration_ms) AS race,
                        MIN(r.finish_ms) AS best, MAX(${endedExpr(s)}) AS last_run
                 FROM runs r GROUP BY r.map_uid) ru ON ru.map_uid = m.uid`);
    const tags = tagsByMap(db, s);
    for (const m of all) {
      m.last_played = Math.max(m.last_seen || 0, m.last_end || 0, m.last_run || 0) || null;
      m.known = bestKnown(m.best, m.game_pb);
      m.tags = tags.get(m.uid) || [];
    }
    const sum = list => ({
      maps: list.length,
      wall: list.reduce((a, m) => a + m.wall, 0), active: list.reduce((a, m) => a + m.active, 0),
      sessions: list.reduce((a, m) => a + m.sessions, 0), race: list.reduce((a, m) => a + m.race, 0),
      runs: list.reduce((a, m) => a + m.runs, 0), finishes: list.reduce((a, m) => a + m.finishes, 0),
      resets: list.reduce((a, m) => a + m.resets, 0), respawns: list.reduce((a, m) => a + m.respawns, 0),
    });
    const maps = all.filter(m => !m.hidden);
    const hidden = all.filter(m => m.hidden);
    return { totals: sum(maps), maps, hidden, hiddenTotals: sum(hidden) };
  }

  // tag names of a list of maps, case-insensitive, first spelling wins
  function tagList(maps) {
    const seen = new Map();
    for (const m of maps) for (const t of m.tags) if (!seen.has(t.toLowerCase())) seen.set(t.toLowerCase(), t);
    return [...seen.values()].sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()));
  }

  // No-respawn time of one finished run from its events (seq order), the same rule as the plugin's
  // RunTracker::NoRespawnMs and migration v6: finish - SUM over CPs c with a respawn of
  // ((c >= 1 ? 1000 : 0) + max(0, R_c - T_c)); R_c = largest respawn race time at c, T_c = split of the
  // last 'cp' event of c (0 for c = 0). null when the finish or a needed split is unknown.
  function noRespawn(finish, events) {
    if (finish == null) return null;
    const split = new Map([[0, 0]]), resp = new Map();
    for (const e of events) {
      if (e.cp == null || e.cp < 0) continue;
      if (e.type === 'cp') { if (e.cp > 0) split.set(e.cp, e.race_ms); }
      else if (e.type === 'respawn') {
        const r = resp.has(e.cp) ? resp.get(e.cp) : null;
        resp.set(e.cp, e.race_ms != null && (r == null || e.race_ms > r) ? e.race_ms : r);
      }
    }
    let lost = 0;
    for (const [c, r] of resp) {
      const t = split.has(c) ? split.get(c) : null;
      if (r == null || t == null) return null;
      lost += (c >= 1 ? 1000 : 0) + Math.max(0, r - t);
    }
    return finish - lost;
  }

  // run id -> no-respawn time for the finished runs of a map (stored column from v6, else computed)
  function noRespawnByRun(db, s, uid) {
    const out = new Map();
    if (s.hasNoRespawn) {
      for (const r of rows(db, `SELECT id, no_respawn_ms FROM runs WHERE map_uid = ? AND end_reason = 'finish'`, [uid])) out.set(r.id, r.no_respawn_ms);
      return out;
    }
    const evs = new Map();
    for (const e of rows(db, `SELECT e.run_id, e.type, e.cp, e.race_ms FROM events e JOIN runs r ON r.id = e.run_id
        WHERE r.map_uid = ? AND r.end_reason = 'finish' ORDER BY e.run_id, e.seq`, [uid])) {
      if (!evs.has(e.run_id)) evs.set(e.run_id, []);
      evs.get(e.run_id).push(e);
    }
    for (const r of rows(db, `SELECT id, finish_ms FROM runs WHERE map_uid = ? AND end_reason = 'finish'`, [uid])) {
      out.set(r.id, noRespawn(r.finish_ms, evs.get(r.id) || []));
    }
    return out;
  }

  function mapDetail(db, s, uid) {
    const map = one(db, 'SELECT * FROM maps WHERE uid = ?', [uid]);
    if (!map) return null;
    map.hidden = s.hasHidden ? !!map.hidden : false;
    map.tags = tagsByMap(db, s).get(uid) || [];
    const p = [uid];
    const timers = one(db, `SELECT COALESCE(SUM(wall_ms), 0) AS wall, COALESCE(SUM(active_ms), 0) AS active,
        COUNT(*) AS sessions FROM sessions WHERE map_uid = ?`, p);
    const counts = one(db, `SELECT COUNT(*) AS runs, COALESCE(SUM(end_reason = 'finish'), 0) AS finishes,
        COALESCE(SUM(end_reason = 'reset'), 0) AS resets, COALESCE(SUM(end_reason = 'leave'), 0) AS leaves,
        COALESCE(SUM(respawns), 0) AS respawns, COALESCE(SUM(duration_ms), 0) AS race,
        COALESCE(SUM(duration_ms > 0), 0) AS started, MIN(finish_ms) AS best, AVG(finish_ms) AS avg_finish
      FROM runs WHERE map_uid = ?`, p);
    // run # (all runs of the map by id) and finish # (finished runs), one ordered pass
    const ord = new Map();
    let nRuns = 0, nFinishes = 0;
    for (const r of rows(db, 'SELECT id, finish_ms IS NOT NULL AS f FROM runs WHERE map_uid = ? ORDER BY id', p)) {
      nRuns++;
      if (r.f) nFinishes++;
      ord.set(r.id, { run: nRuns, fin: r.f ? nFinishes : null });
    }
    const runNo = id => (ord.has(id) ? ord.get(id).run : null);
    const finNo = id => (ord.has(id) ? ord.get(id).fin : null);
    const finishes = rows(db, `SELECT r.id, r.finish_ms, r.is_pb, r.respawns, ${endedExpr(s)} AS at FROM runs r
        WHERE r.map_uid = ? AND r.finish_ms IS NOT NULL ORDER BY r.id`, p);
    const nr = noRespawnByRun(db, s, uid);
    let bestNoRespawn = null;
    for (const f of finishes) {
      f.no_respawn_ms = nr.has(f.id) ? nr.get(f.id) : null;
      f.run_no = runNo(f.id);
      f.fin_no = finNo(f.id);
      if (f.no_respawn_ms != null && (!bestNoRespawn || f.no_respawn_ms < bestNoRespawn.ms)) bestNoRespawn = { ms: f.no_respawn_ms, at: f.at };
    }

    // PB progression: game PB at first visit, then the running best of recorded finishes.
    const pbSteps = [];
    let best = Infinity;
    if (map.game_pb_at_first_seen > 0) {
      best = map.game_pb_at_first_seen;
      pbSteps.push({ at: map.first_seen, ms: best, source: 'game', runNo: 0, finNo: 0 });
    }
    for (const f of finishes) {
      if (f.finish_ms < best) { best = f.finish_ms; pbSteps.push({ at: f.at, ms: best, source: 'run', runId: f.id, runNo: f.run_no, finNo: f.fin_no }); }
    }

    const ranks = s.hasRanks ? rows(db, `SELECT run_id, fetched_at, requested_score, score, zone_id, zone_name,
        position, length FROM ranks WHERE map_uid = ? ORDER BY fetched_at, rowid`, p) : [];
    for (const r of ranks) { r.run_no = runNo(r.run_id); r.fin_no = finNo(r.run_id); }

    const resetsByCp = rows(db, `SELECT max_cp AS cp, COUNT(*) AS n FROM runs
        WHERE map_uid = ? AND end_reason = 'reset' GROUP BY max_cp ORDER BY max_cp`, p);
    const respawnsByCp = rows(db, `SELECT e.cp AS cp, COUNT(*) AS n FROM events e JOIN runs r ON r.id = e.run_id
        WHERE r.map_uid = ? AND e.type = 'respawn' GROUP BY e.cp ORDER BY e.cp`, p);
    const cpTable = rows(db, `SELECT e.cp AS cp, MAX(e.type = 'finish') AS is_finish, COUNT(*) AS n,
        MIN(e.race_ms) AS best_ms, AVG(e.race_ms) AS avg_ms, AVG(e.speed) AS avg_speed, MAX(e.speed) AS max_speed
      FROM events e JOIN runs r ON r.id = e.run_id
      WHERE r.map_uid = ? AND e.type IN ('cp', 'finish') AND e.race_ms IS NOT NULL
      GROUP BY e.cp ORDER BY e.cp`, p);
    const positions = rows(db, `SELECT 'reset' AS kind, r.id AS run_id, r.end_x AS x, r.end_y AS y, r.end_z AS z, r.max_cp AS cp,
          r.end_speed AS speed FROM runs r
        WHERE r.map_uid = ? AND r.end_reason = 'reset' AND r.end_x IS NOT NULL AND r.end_z IS NOT NULL
      UNION ALL
      SELECT 'respawn', e.run_id, e.x, e.y, e.z, e.cp, e.speed FROM events e JOIN runs r ON r.id = e.run_id
        WHERE r.map_uid = ? AND e.type = 'respawn' AND e.x IS NOT NULL AND e.z IS NOT NULL`, [uid, uid]);
    for (const q of positions) q.run_no = runNo(q.run_id);
    const path = mapPath(db, s, uid);
    // mean CP / finish positions on lap 1 (files before v7 have no CP positions: no rows)
    const marks = rows(db, `SELECT e.cp AS cp, MAX(e.type = 'finish') AS is_finish, AVG(e.x) AS x, AVG(e.y) AS y, AVG(e.z) AS z
      FROM events e JOIN runs r ON r.id = e.run_id
      WHERE r.map_uid = ? AND e.type IN ('cp', 'finish') AND e.x IS NOT NULL AND e.z IS NOT NULL AND (e.lap IS NULL OR e.lap = 1)
      GROUP BY e.cp ORDER BY e.cp`, p);
    const sesExtra = s.hasSessionExtra ? 's.game_mode, s.server_name,' : 'NULL AS game_mode, NULL AS server_name,';
    const sessions = rows(db, `SELECT s.id, s.started_at, s.ended_at, s.wall_ms, s.active_ms, s.plugin_version, s.mode, ${sesExtra}
        (SELECT COUNT(*) FROM runs r WHERE r.session_id = s.id) AS runs,
        (SELECT COUNT(*) FROM runs r WHERE r.session_id = s.id AND r.end_reason = 'finish') AS finishes
      FROM sessions s WHERE s.map_uid = ? ORDER BY s.started_at DESC, s.id DESC`, p);
    const worldRank = s.hasRanks
      ? `(SELECT k.position FROM ranks k WHERE k.run_id = r.id ORDER BY (k.zone_name = 'World') DESC, k.fetched_at DESC, k.rowid DESC LIMIT 1)`
      : 'NULL';
    const runs = rows(db, `SELECT r.id, r.session_id, r.started_at, ${endedExpr(s)} AS ended_at, r.end_reason,
        r.duration_ms, r.finish_ms, r.max_cp, r.respawns, r.is_pb, r.end_speed, ${worldRank} AS world_rank,
        ${s.hasRunExtra ? 'r.active_ms, r.distance,' : 'NULL AS active_ms, NULL AS distance,'}
        (SELECT COUNT(*) FROM events e WHERE e.run_id = r.id) AS events
      FROM runs r WHERE r.map_uid = ? ORDER BY r.id DESC`, p);
    for (const r of runs) { r.no_respawn_ms = nr.has(r.id) ? nr.get(r.id) : null; r.run_no = runNo(r.id); }

    const firstFinish = finishes.length ? finishes[0] : null;
    return { map, timers, counts, finishes, pbSteps, firstFinish, bestNoRespawn, ranks, resetsByCp, respawnsByCp,
             cpTable, positions, path, marks, sessions, runs, nRuns, nFinishes };
  }

  function runEvents(db, runId) {
    return rows(db, `SELECT seq, type, cp, lap, race_ms, speed, front_speed, x, y, z FROM events
        WHERE run_id = ? ORDER BY seq`, [runId]);
  }

  // Trackmania $ codes -> styled segments [{text, color, bold, italic}].
  // $rgb colour, $g colour reset, $z reset all, $o bold, $i italic, $$ literal $, $l/$h/$p links (text kept);
  // wide/narrow/shadow/uppercase and the rest are ignored.
  function parseFormat(raw) {
    const segs = [];
    if (raw == null) return segs;
    const s = String(raw);
    let style = { color: null, bold: false, italic: false };
    let buf = '';
    const flush = () => { if (buf) { segs.push({ text: buf, ...style }); buf = ''; } };
    for (let i = 0; i < s.length; i++) {
      const ch = s[i];
      if (ch !== '$') { buf += ch; continue; }
      const n = s[i + 1];
      if (n === undefined) break;
      if (n === '$') { buf += '$'; i++; continue; }
      const hex = s.slice(i + 1, i + 4);
      if (/^[0-9a-fA-F]{3}$/.test(hex)) { flush(); style = { ...style, color: '#' + hex.toLowerCase() }; i += 3; continue; }
      const c = n.toLowerCase();
      i++;
      if (c === 'l' || c === 'h' || c === 'p') {
        if (s[i + 1] === '[') { const end = s.indexOf(']', i + 1); if (end >= 0) i = end; }
        continue;
      }
      if (/[0-9a-f]/.test(c)) { // incomplete colour code: skip its hex digits
        if (i + 1 < s.length && /[0-9a-fA-F]/.test(s[i + 1])) i++;
        continue;
      }
      flush();
      if (c === 'g') style = { ...style, color: null };
      else if (c === 'z') style = { color: null, bold: false, italic: false };
      else if (c === 'o') style = { ...style, bold: true };
      else if (c === 'i') style = { ...style, italic: true };
    }
    flush();
    return segs;
  }

  // Trackmania $ codes: $$ is a literal $, $l/$h/$p may carry [link], colours are $rgb, the rest one char.
  function stripFormat(s) {
    if (s == null) return '';
    return String(s).replace(/\$(\$|[0-9a-fA-F]{3}|[lhpLHP](\[[^\]]*\])?|.)/g, (m, c) => (c === '$' ? '$' : ''));
  }

  // Race time: m:ss.mmm (hours when needed)
  function fmtRace(ms) {
    if (ms == null || !isFinite(ms)) return '–';
    ms = Math.round(ms);
    const neg = ms < 0; ms = Math.abs(ms);
    const h = Math.floor(ms / 3600000), m = Math.floor(ms / 60000) % 60, sec = Math.floor(ms / 1000) % 60, f = ms % 1000;
    const core = (h ? `${h}:${String(m).padStart(2, '0')}` : `${m}`) + `:${String(sec).padStart(2, '0')}.${String(f).padStart(3, '0')}`;
    return (neg ? '-' : '') + core;
  }
  // Duration: h:mm:ss
  function fmtDuration(ms) {
    if (ms == null || !isFinite(ms)) return '–';
    const t = Math.max(0, Math.floor(ms / 1000));
    return `${Math.floor(t / 3600)}:${String(Math.floor(t / 60) % 60).padStart(2, '0')}:${String(t % 60).padStart(2, '0')}`;
  }
  function fmtDate(stamp, withTime = false) {
    if (!stamp) return '–';
    const d = new Date(stamp * 1000);
    const p = n => String(n).padStart(2, '0');
    const date = `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
    return withTime ? `${date} ${p(d.getHours())}:${p(d.getMinutes())}` : date;
  }

  return { patchWalHeader, schema, noRespawn, parsePath, overview, tagList, bestKnown, mapDetail, runEvents, parseFormat, stripFormat, fmtRace, fmtDuration, fmtDate };
})();

// Hand-rolled SVG charts: thin marks, hairline grid, one y-axis, hover tooltips.
const TMSCharts = (() => {
  const NS = 'http://www.w3.org/2000/svg';
  const M = { top: 14, right: 18, bottom: 30, left: 62 };

  function el(name, attrs = {}, parent) {
    const e = document.createElementNS(NS, name);
    for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
    if (parent) parent.appendChild(e);
    return e;
  }

  // ---- shared tooltip (values lead, labels follow; textContent only) ----
  let tip;
  function tooltip() {
    if (!tip) {
      tip = document.createElement('div');
      tip.className = 'viz-tip';
      tip.setAttribute('role', 'status');
      document.body.appendChild(tip);
    }
    return tip;
  }
  function showTip(clientX, clientY, lines) {
    const t = tooltip();
    t.replaceChildren();
    for (const l of lines) {
      const row = document.createElement('div');
      row.className = 'viz-tip-row';
      if (l.color) {
        const key = document.createElement('span');
        key.className = 'viz-tip-key';
        key.style.background = l.color;
        row.appendChild(key);
      }
      const v = document.createElement('strong');
      v.textContent = l.value;
      row.appendChild(v);
      if (l.label) {
        const s = document.createElement('span');
        s.textContent = l.label;
        row.appendChild(s);
      }
      t.appendChild(row);
    }
    t.style.display = 'block';
    const r = t.getBoundingClientRect();
    let x = clientX + 14, y = clientY + 14;
    if (x + r.width > window.innerWidth - 8) x = clientX - r.width - 14;
    if (y + r.height > window.innerHeight - 8) y = clientY - r.height - 14;
    t.style.left = `${x}px`;
    t.style.top = `${y}px`;
  }
  function hideTip() { if (tip) tip.style.display = 'none'; }

  // ---- scales & ticks ----
  function niceStep(range, target) {
    const raw = range / Math.max(1, target);
    const p = Math.pow(10, Math.floor(Math.log10(raw)));
    const n = raw / p;
    return (n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10) * p;
  }
  function niceTicks(min, max, target = 5) {
    if (min === max) { min -= 1; max += 1; }
    const step = niceStep(max - min, target);
    const lo = Math.floor(min / step) * step, hi = Math.ceil(max / step) * step;
    const ticks = [];
    for (let v = lo; v <= hi + step * 1e-9; v += step) ticks.push(+v.toFixed(10));
    return { lo, hi, ticks, step };
  }
  const TIME_STEPS = [60, 120, 300, 600, 900, 1800, 3600, 2 * 3600, 3 * 3600, 6 * 3600, 12 * 3600, 86400, 2 * 86400, 3 * 86400, 4 * 86400, 7 * 86400, 14 * 86400, 30 * 86400, 61 * 86400, 91 * 86400, 182 * 86400, 365 * 86400];
  function timeTicks(min, max, target = 5) {
    if (min === max) { min -= 1800; max += 1800; }
    const step = TIME_STEPS.find(s => (max - min) / s <= target) || TIME_STEPS[TIME_STEPS.length - 1];
    const offset = new Date().getTimezoneOffset() * 60;  // align day ticks to local midnight
    const lo = Math.floor((min - offset) / step) * step + offset;
    const ticks = [];
    for (let v = lo; v <= max; v += step) if (v >= min) ticks.push(v);
    if (!ticks.length) ticks.push(min);
    const p = n => String(n).padStart(2, '0');
    const fmt = v => {
      const d = new Date(v * 1000);
      return step < 86400 && max - min < 2 * 86400 ? `${p(d.getHours())}:${p(d.getMinutes())}` : `${d.getFullYear() !== new Date().getFullYear() ? d.getFullYear() + '-' : ''}${p(d.getMonth() + 1)}-${p(d.getDate())}`;
    };
    return { lo: min, hi: max, ticks, fmt };
  }

  // integer axis (run # / finish #)
  function intTicks(min, max, target = 5) {
    const step = Math.max(1, Math.ceil(niceStep(max - min, target)));
    const ticks = [];
    for (let v = Math.ceil(min / step) * step; v <= max; v += step) ticks.push(v);
    return { lo: min, hi: max, ticks, fmt: v => String(v) };
  }

  function frame(container, height) {
    container.replaceChildren();
    const W = Math.max(280, Math.floor(container.clientWidth || 600));
    const svg = el('svg', { width: W, height, viewBox: `0 0 ${W} ${height}`, class: 'viz' }, container);
    return { svg, W, H: height, iw: W - M.left - M.right, ih: height - M.top - M.bottom };
  }

  function yAxis(g, f, ticks, sy, fmt) {
    for (const t of ticks) {
      const y = sy(t);
      el('line', { x1: M.left, x2: M.left + f.iw, y1: y, y2: y, class: 'viz-grid' }, g);
      const tx = el('text', { x: M.left - 8, y: y + 4, 'text-anchor': 'end', class: 'viz-tick' }, g);
      tx.textContent = fmt(t);
    }
  }
  function xAxisLabels(g, f, ticks, sx, fmt) {
    el('line', { x1: M.left, x2: M.left + f.iw, y1: M.top + f.ih, y2: M.top + f.ih, class: 'viz-axis' }, g);
    for (const t of ticks) {
      const tx = el('text', { x: sx(t), y: M.top + f.ih + 18, 'text-anchor': 'middle', class: 'viz-tick' }, g);
      tx.textContent = fmt(t);
    }
  }

  /**
   * Time-series chart. series: [{name, color, points:[{x (unix s), y, label}], step, line, markers}]
   * opts: {height, yFormat, invert (smaller = higher on screen), yLabel}
   */
  function timeChart(container, series, opts = {}) {
    const f = frame(container, opts.height || 260);
    const all = series.flatMap(s => s.points);
    if (!all.length) return;
    const now = opts.extendTo || null;
    let xmin = Math.min(...all.map(p => p.x)), xmax = Math.max(...all.map(p => p.x), now ?? -Infinity);
    // opts.xNumeric: run # / finish # on x (integer ticks), else unix seconds
    const num = !!opts.xNumeric;
    const pad = num ? Math.max(0.5, (xmax - xmin) * 0.04) : (xmax - xmin) * 0.04 || 1800;
    xmin -= pad; xmax += pad;
    const xt = num ? intTicks(xmin, xmax, Math.max(4, Math.floor(f.iw / 70))) : timeTicks(xmin, xmax, Math.max(4, Math.floor(f.iw / 90)));
    let ymin = Math.min(...all.map(p => p.y)), ymax = Math.max(...all.map(p => p.y));
    const ypad = (ymax - ymin) * 0.08 || Math.max(1, Math.abs(ymax) * 0.02);
    const yt = niceTicks(ymin - ypad, ymax + ypad, Math.max(2, Math.floor(f.ih / 45)));
    if (opts.floor != null && yt.lo < opts.floor) { yt.lo = opts.floor; yt.ticks = yt.ticks.filter(t => t >= opts.floor); }
    const sx = x => M.left + (x - xmin) / (xmax - xmin) * f.iw;
    const sy = opts.invert
      ? y => M.top + (y - yt.lo) / (yt.hi - yt.lo) * f.ih
      : y => M.top + f.ih - (y - yt.lo) / (yt.hi - yt.lo) * f.ih;
    const g = el('g', {}, f.svg);
    yAxis(g, f, yt.ticks, sy, opts.yFormat || String);
    xAxisLabels(g, f, xt.ticks, sx, xt.fmt);

    for (const s of series) {
      const pts = s.points.slice().sort((a, b) => a.x - b.x);
      if (s.line !== false && pts.length > 1) {
        let d = `M${sx(pts[0].x)},${sy(pts[0].y)}`;
        for (let i = 1; i < pts.length; i++) {
          d += s.step ? `H${sx(pts[i].x)}V${sy(pts[i].y)}` : `L${sx(pts[i].x)},${sy(pts[i].y)}`;
        }
        if (s.step && now) d += `H${sx(now)}`;
        el('path', { d, fill: 'none', stroke: s.color, 'stroke-width': 2, 'stroke-linejoin': 'round', 'stroke-linecap': 'round' }, g);
      }
      if (s.markers !== false) {
        for (const p of pts) {
          if (s.shape === 'up') {
            const X = sx(p.x), Y = sy(p.y);
            el('path', { d: `M${X},${Y - 6}L${X + 6},${Y + 4.5}L${X - 6},${Y + 4.5}Z`, fill: s.color, class: 'viz-dot' }, g);
          } else {
            el('circle', { cx: sx(p.x), cy: sy(p.y), r: s.r || 4, fill: s.color, class: 'viz-dot' }, g);
          }
        }
      }
    }
    // Direct label on the last point of each series (selective, not every point)
    if (opts.endLabels) {
      for (const s of series) {
        if (!s.points.length) continue;
        const last = s.points.reduce((a, b) => (b.x > a.x ? b : a));
        const t = el('text', { x: Math.min(sx(last.x) + 8, f.W - 4), y: sy(last.y) - 8, class: 'viz-label', 'text-anchor': sx(last.x) > f.W - 80 ? 'end' : 'start' }, g);
        t.textContent = opts.endLabels(s, last);
      }
    }

    // Crosshair snapping to the nearest point in x; readout lists every series.
    const xs = [...new Set(all.map(p => p.x))].sort((a, b) => a - b);
    const cross = el('line', { y1: M.top, y2: M.top + f.ih, class: 'viz-cross', visibility: 'hidden' }, g);
    const hit = el('rect', { x: M.left, y: M.top, width: f.iw, height: f.ih, fill: 'transparent' }, f.svg);
    hit.addEventListener('pointermove', ev => {
      const r = f.svg.getBoundingClientRect();
      const px = ev.clientX - r.left;
      let best = xs[0];
      for (const x of xs) if (Math.abs(sx(x) - px) < Math.abs(sx(best) - px)) best = x;
      cross.setAttribute('x1', sx(best)); cross.setAttribute('x2', sx(best));
      cross.setAttribute('visibility', 'visible');
      const lines = [{ value: num ? (opts.xTitle || String)(best) : TMSData.fmtDate(best, true) }];
      for (const s of series) {
        // value of the series at that x (step: last value at or before x)
        const pts = s.points.filter(p => (s.step ? p.x <= best : p.x === best));
        if (!pts.length) continue;
        const p = s.step ? pts.reduce((a, b) => (b.x > a.x ? b : a)) : pts[0];
        lines.push({ color: s.color, value: (opts.yFormat || String)(p.y), label: p.label || s.name });
      }
      showTip(ev.clientX, ev.clientY, lines);
    });
    hit.addEventListener('pointerleave', () => { cross.setAttribute('visibility', 'hidden'); hideTip(); });
  }

  /** Column chart. bars: [{x (label), y}], opts: {height, xTitle, color, valueLabel} */
  function columnChart(container, bars, opts = {}) {
    const f = frame(container, opts.height || 220);
    if (!bars.length) return;
    const yt = niceTicks(0, Math.max(...bars.map(b => b.y)), Math.max(2, Math.min(5, Math.floor(f.ih / 40))));
    const ticks = yt.ticks.filter(t => Number.isInteger(t));
    const sy = y => M.top + f.ih - y / yt.hi * f.ih;
    const g = el('g', {}, f.svg);
    yAxis(g, f, ticks, sy, v => v.toLocaleString());
    const band = f.iw / bars.length;
    const bw = Math.min(24, band * 0.6);
    el('line', { x1: M.left, x2: M.left + f.iw, y1: M.top + f.ih, y2: M.top + f.ih, class: 'viz-axis' }, g);
    bars.forEach((b, i) => {
      const cx = M.left + band * (i + 0.5);
      const y0 = M.top + f.ih, y1 = sy(b.y), h = y0 - y1;
      const r = Math.min(4, h, bw / 2);
      // 4px rounded data end, square at the baseline
      const d = h <= 0 ? '' : `M${cx - bw / 2},${y0}V${y1 + r}Q${cx - bw / 2},${y1} ${cx - bw / 2 + r},${y1}H${cx + bw / 2 - r}Q${cx + bw / 2},${y1} ${cx + bw / 2},${y1 + r}V${y0}Z`;
      const bar = el('path', { d, fill: opts.color || 'var(--series-1)', class: 'viz-bar' }, g);
      const lab = el('text', { x: cx, y: y0 + 18, 'text-anchor': 'middle', class: 'viz-tick' }, g);
      lab.textContent = b.x;
      if (h > 0) {
        const v = el('text', { x: cx, y: y1 - 6, 'text-anchor': 'middle', class: 'viz-label' }, g);
        v.textContent = b.y.toLocaleString();
      }
      const hit = el('rect', { x: cx - band / 2, y: M.top, width: band, height: f.ih, fill: 'transparent', tabindex: 0 }, g);
      const show = ev => {
        bar.classList.add('is-hover');
        const r = hit.getBoundingClientRect();
        showTip(ev.clientX ?? r.left + r.width / 2, ev.clientY ?? r.top, [{ value: b.y.toLocaleString(), label: `${opts.xTitle || ''} ${b.x}`.trim() }]);
      };
      hit.addEventListener('pointermove', show);
      hit.addEventListener('focus', show);
      const hide = () => { bar.classList.remove('is-hover'); hideTip(); };
      hit.addEventListener('pointerleave', hide);
      hit.addEventListener('blur', hide);
    });
    if (opts.xTitle) {
      const t = el('text', { x: M.left + f.iw, y: f.H - 2, 'text-anchor': 'end', class: 'viz-tick' }, g);
      t.textContent = opts.xTitle;
    }
  }

  /**
   * Map positions in 3D, orthographic: with d = point - centre of the 3D bounds, yaw psi about the vertical
   * axis and pitch theta, x1 = dx cos psi - dz sin psi, z1 = dx sin psi + dz cos psi; screen x = x1,
   * screen y (down) = z1 sin theta - dy cos theta. psi = 0, theta = 90 is the top view (z down).
   * Fills the container's width; the height follows the top-view aspect ratio (clamped) and stays fixed
   * while rotating. Every layout fits and centres the projected bounds (dots, marks, line, grid), so the
   * scale changes with the view. Pointer drag rotates.
   * series: dots [{name, color, shape, points:[{x, y (altitude), z, info}]}]
   * opts: {path: [[{x, y, z}]] (driven line segments), marks: [{cp, x, y, z, finish}], view: {yaw, pitch}
   *        (degrees, updated while dragging), minHeight, maxHeight}
   */
  const MM = { top: 12, right: 12, bottom: 26, left: 12 };
  const DRAG_DEG_PER_PX = 0.5;
  function mapScatter(container, series, opts = {}) {
    const path = opts.path || [], marks = opts.marks || [];
    const view = opts.view || { yaw: 0, pitch: 90 };
    let x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity, z0 = Infinity, z1 = -Infinity;
    const grow = p => {
      if (p.x < x0) x0 = p.x; if (p.x > x1) x1 = p.x; if (p.z < z0) z0 = p.z; if (p.z > z1) z1 = p.z;
      if (p.y != null) { if (p.y < y0) y0 = p.y; if (p.y > y1) y1 = p.y; }
    };
    for (const s of series) for (const p of s.points) grow(p);
    for (const seg of path) for (const p of seg) grow(p);
    for (const m of marks) grow(m);
    if (x0 > x1) { container.replaceChildren(); return; }
    if (y0 > y1) { y0 = 0; y1 = 0; }
    const alt = p => (p.y != null ? p.y : y0);   // missing altitude: on the ground

    // ground grid at the lowest altitude, on multiples of 32 m (step 32 k, at most ~12 lines per direction)
    const step = 32 * Math.max(1, Math.ceil(Math.max(x1 - x0, z1 - z0) / (32 * 9)));
    const gx0 = Math.floor(x0 / step) * step, gz0 = Math.floor(z0 / step) * step;
    const gx1 = Math.max(gx0 + step, Math.ceil(x1 / step) * step), gz1 = Math.max(gz0 + step, Math.ceil(z1 / step) * step);
    const c = { x: (gx0 + gx1) / 2, y: (y0 + y1) / 2, z: (gz0 + gz1) / 2 };
    const wx = gx1 - gx0, wz = gz1 - gz0;

    const W = Math.max(280, Math.floor(container.clientWidth || 600));
    const iw = W - MM.left - MM.right;
    const H = Math.round(Math.min(opts.maxHeight || 640, Math.max(opts.minHeight || 300, iw * wz / wx + MM.top + MM.bottom)));
    const f = frame(container, H);
    f.svg.classList.add('viz-map');
    const ih = H - MM.top - MM.bottom;
    const ox = MM.left + iw / 2, oy = MM.top + ih / 2;
    const g = el('g', {}, f.svg);
    const note = el('text', { x: MM.left + iw, y: H - 8, 'text-anchor': 'end', class: 'viz-tick' }, g);
    note.textContent = `${step} m`;

    // projection for the current view
    let ca = 1, sa = 0, cb = 0, sb = 1;
    const setView = () => {
      const a = view.yaw * Math.PI / 180, b = view.pitch * Math.PI / 180;
      ca = Math.cos(a); sa = Math.sin(a);
      cb = view.pitch >= 90 ? 0 : Math.cos(b); sb = view.pitch >= 90 ? 1 : Math.sin(b);
    };
    // projected (metres, unscaled): [screen x, screen y down]
    const proj = p => {
      const dx = p[0] - c.x, dy = p[1] - c.y, dz = p[2] - c.z;
      return [dx * ca - dz * sa, (dx * sa + dz * ca) * sb - dy * cb];
    };

    // elements are created once; layout() moves them for the current view
    const gridX = [], gridZ = [];   // one boustrophedon polyline per direction
    for (let i = 0, x = gx0; x <= gx1 + 1e-6; i++, x += step) gridX.push([x, y0, i % 2 ? gz1 : gz0], [x, y0, i % 2 ? gz0 : gz1]);
    for (let i = 0, z = gz0; z <= gz1 + 1e-6; i++, z += step) gridZ.push([i % 2 ? gx1 : gx0, y0, z], [i % 2 ? gx0 : gx1, y0, z]);
    const gridEls = [el('path', { class: 'viz-grid' }, g), el('path', { class: 'viz-grid' }, g)];
    const pathEls = path.map(seg => ({ el: el('path', { class: 'viz-path' }, g), pts: seg.map(p => [p.x, alt(p), p.z]) }));
    const hover = [];   // {w: [x, y, z], X, Y, m, place(X, Y), color, value, label}
    for (const mk of marks) {
      const m = el('rect', { width: 8, height: 8, class: 'viz-mark' }, g);
      const t = el('text', { class: 'viz-mark-label' }, g);
      t.textContent = mk.finish ? 'Finish' : String(mk.cp);
      hover.push({ w: [mk.x, alt(mk), mk.z], m, value: mk.finish ? 'Finish' : `CP ${mk.cp}`,
        place: (X, Y) => { m.setAttribute('x', X - 4); m.setAttribute('y', Y - 4); t.setAttribute('x', X + 7); t.setAttribute('y', Y - 6); } });
    }
    if (path.length && path[0].length) {
      const s0 = path[0][0];
      const m = el('path', { class: 'viz-start' }, g);
      hover.push({ w: [s0.x, alt(s0), s0.z], m, value: 'Start', place: (X, Y) => m.setAttribute('d', `M${X},${Y - 7}L${X + 6},${Y + 4}L${X - 6},${Y + 4}Z`) });
    }
    for (const s of series) {
      for (const p of s.points) {
        const diamond = s.shape === 'diamond';
        const m = diamond ? el('path', { fill: s.color, class: 'viz-dot' }, g) : el('circle', { r: 5, fill: s.color, class: 'viz-dot' }, g);
        hover.push({ w: [p.x, alt(p), p.z], m, color: s.color, value: p.info, label: s.name,
          place: diamond ? (X, Y) => m.setAttribute('d', `M${X},${Y - 6}L${X + 6},${Y}L${X},${Y + 6}L${X - 6},${Y}Z`)
            : (X, Y) => { m.setAttribute('cx', X); m.setAttribute('cy', Y); } });
      }
    }
    // project everything, then fit and centre the projected bounds (spans at least 64 m) in the inner area
    const layout = () => {
      setView();
      const gx = gridX.map(proj), gz = gridZ.map(proj);
      const lines = pathEls.map(pe => pe.pts.map(proj));
      const pts = hover.map(h => proj(h.w));
      let u0 = Infinity, u1 = -Infinity, v0 = Infinity, v1 = -Infinity;
      const fit = q => { if (q[0] < u0) u0 = q[0]; if (q[0] > u1) u1 = q[0]; if (q[1] < v0) v0 = q[1]; if (q[1] > v1) v1 = q[1]; };
      gx.forEach(fit); gz.forEach(fit); pts.forEach(fit);
      for (const l of lines) l.forEach(fit);
      const scale = Math.min(iw / Math.max(u1 - u0, 64), ih / Math.max(v1 - v0, 64)) / 1.06;
      const cu = (u0 + u1) / 2, cv = (v0 + v1) / 2;
      const S = q => [ox + (q[0] - cu) * scale, oy + (q[1] - cv) * scale];
      const poly = qs => qs.map((q, i) => { const [X, Y] = S(q); return `${i ? 'L' : 'M'}${X.toFixed(1)},${Y.toFixed(1)}`; }).join('');
      gridEls[0].setAttribute('d', poly(gx));
      gridEls[1].setAttribute('d', poly(gz));
      pathEls.forEach((pe, i) => pe.el.setAttribute('d', poly(lines[i])));
      hover.forEach((h, i) => { [h.X, h.Y] = S(pts[i]); h.place(h.X, h.Y); });
    };
    layout();

    // drag rotates (yaw from horizontal, pitch from vertical movement); otherwise nearest-point hover
    const hit = el('rect', { x: MM.left, y: MM.top, width: iw, height: ih, fill: 'transparent', class: 'viz-map-hit' }, f.svg);
    let cur = null, drag = null;
    const unhover = () => { if (cur) cur.m.classList.remove('is-hover'); cur = null; hideTip(); };
    hit.addEventListener('pointerdown', ev => {
      drag = { x: ev.clientX, y: ev.clientY, yaw: view.yaw, pitch: view.pitch };
      try { hit.setPointerCapture(ev.pointerId); } catch (_) { /* pointer already gone */ }
      hit.classList.add('is-drag');
      unhover();
    });
    const endDrag = ev => {
      if (!drag) return;
      drag = null;
      hit.classList.remove('is-drag');
      if (hit.hasPointerCapture(ev.pointerId)) hit.releasePointerCapture(ev.pointerId);
    };
    hit.addEventListener('pointerup', endDrag);
    hit.addEventListener('pointercancel', endDrag);
    hit.addEventListener('pointermove', ev => {
      if (drag) {
        // grab: the near side (lower half) follows the cursor. d(screen x)/d(yaw) = -dz there, so yaw falls
        // when dragging right; dragging up (dy < 0) lowers the pitch toward the horizon (same as the plugin)
        view.yaw = drag.yaw - (ev.clientX - drag.x) * DRAG_DEG_PER_PX;
        view.pitch = Math.min(90, Math.max(0, drag.pitch + (ev.clientY - drag.y) * DRAG_DEG_PER_PX));
        layout();
        return;
      }
      const rc = f.svg.getBoundingClientRect();
      const px = ev.clientX - rc.left, py = ev.clientY - rc.top;
      let best = null, bd = 24 * 24;
      for (const d of hover) { const dd = (d.X - px) ** 2 + (d.Y - py) ** 2; if (dd <= bd) { bd = dd; best = d; } }
      if (cur && cur !== best) cur.m.classList.remove('is-hover');
      cur = best;
      if (!best) { hideTip(); return; }
      best.m.classList.add('is-hover');
      showTip(ev.clientX, ev.clientY, [{ color: best.color, value: best.value, label: best.label }]);
    });
    hit.addEventListener('pointerleave', () => { if (!drag) unhover(); });
  }

  return { timeChart, columnChart, mapScatter, hideTip };
})();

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
