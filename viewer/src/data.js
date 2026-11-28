// Query layer: everything the page shows comes from here. Pure functions over a sql.js Database,
// so the same code is exercised by the node test.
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

if (typeof module !== 'undefined') module.exports = TMSData;
