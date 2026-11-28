// "No value" sentinels; turned into SQL NULL with NULLIF(?, sentinel) (there is no NULL bind).
const int NULL_INT = -2147483647;
const float NULL_REAL = -9999999.0f;

namespace Db {
    const string SQL_GET_VERSION = "SELECT value FROM meta WHERE key = 'schema_version'";
    const string SQL_SET_VERSION = "INSERT OR REPLACE INTO meta (key, value) VALUES ('schema_version', ?)";
    const string SQL_LAST_ID = "SELECT last_insert_rowid() AS id";

    const string SQL_MAP_EXISTS = "SELECT first_seen, hidden FROM maps WHERE uid = ?";
    const string SQL_MAP_INSERT = "INSERT INTO maps (uid, name, author, author_time, gold_time, silver_time, bronze_time, first_seen, last_seen, hidden) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)";
    const string SQL_SET_HIDDEN = "UPDATE maps SET hidden = ? WHERE uid = ?";
    const string SQL_TAG_ADD = "INSERT OR IGNORE INTO map_tags (map_uid, tag) VALUES (?, ?)";
    const string SQL_TAG_REMOVE = "DELETE FROM map_tags WHERE map_uid = ? AND tag = ?";
    const string SQL_MAP_UPDATE = "UPDATE maps SET name = ?, author = ?, author_time = ?, gold_time = ?, silver_time = ?, bronze_time = ?, last_seen = ? WHERE uid = ?";
    const string SQL_MAP_LAYOUT = "UPDATE maps SET cps_per_lap = ?, laps = ? WHERE uid = ?";
    const string SQL_MAP_FIRST_PB = "UPDATE maps SET game_pb_at_first_seen = ? WHERE uid = ? AND game_pb_at_first_seen IS NULL";

    const string SQL_SESSION_INSERT = "INSERT INTO sessions (map_uid, mode, started_at, ended_at, plugin_version, game_mode, server_name, server_login) VALUES (?, ?, ?, ?, ?, NULLIF(?, ''), NULLIF(?, ''), NULLIF(?, ''))";
    const string SQL_SESSION_UPDATE = "UPDATE sessions SET wall_ms = ?, active_ms = ?, ended_at = ? WHERE id = ?";

    const string SQL_TOTALS_SESSIONS = "SELECT COALESCE(SUM(wall_ms), 0) AS wall, COALESCE(SUM(active_ms), 0) AS active FROM sessions WHERE map_uid = ? AND id <> ?";
    const string SQL_TOTALS_RUNS = "SELECT COUNT(*) AS n, COALESCE(SUM(end_reason = 'finish'), 0) AS fin, COALESCE(SUM(end_reason = 'reset'), 0) AS rst, COALESCE(SUM(respawns), 0) AS resp, COALESCE(SUM(duration_ms), 0) AS race, COALESCE(MIN(finish_ms), -1) AS best FROM runs WHERE map_uid = ?";

    const string SQL_RUN_INSERT = "INSERT INTO runs (session_id, map_uid, started_at, end_reason, duration_ms, finish_ms, max_cp, respawns, is_pb, end_x, end_y, end_z, end_speed, ended_at, active_ms, distance, no_respawn_ms) VALUES (?, ?, ?, ?, ?, NULLIF(?, -2147483647), ?, ?, ?, NULLIF(?, -9999999.0), NULLIF(?, -9999999.0), NULLIF(?, -9999999.0), NULLIF(?, -9999999.0), ?, ?, ?, NULLIF(?, -2147483647))";

    // map history for the HUD (loaded on map enter)
    const string SQL_FINISH_AGG = "SELECT COUNT(finish_ms) AS n, COALESCE(SUM(finish_ms), 0) AS total FROM runs WHERE map_uid = ? AND finish_ms IS NOT NULL";
    const string SQL_FIRST_FINISH = "SELECT finish_ms, COALESCE(ended_at, started_at) AS at FROM runs WHERE map_uid = ? AND finish_ms IS NOT NULL ORDER BY id ASC LIMIT 1";
    const string SQL_BEST_NORESP = "SELECT COALESCE(MIN(no_respawn_ms), -1) AS b FROM runs WHERE map_uid = ?";
    const string SQL_LAST_FINISH = "SELECT finish_ms, COALESCE(ended_at, started_at) AS at FROM runs WHERE map_uid = ? AND finish_ms IS NOT NULL ORDER BY id DESC LIMIT 1";
    // all zones of the most recent fetch, in API order (World, continent, country, region)
    const string SQL_LATEST_RANKS = "SELECT position, COALESCE(score, requested_score, -1) AS sc FROM ranks WHERE map_uid = ? AND fetched_at = (SELECT MAX(fetched_at) FROM ranks WHERE map_uid = ?) AND run_id = (SELECT run_id FROM ranks WHERE map_uid = ? ORDER BY fetched_at DESC, run_id DESC LIMIT 1) ORDER BY rowid";
    const string SQL_PATH_GET = "SELECT finished, COALESCE(finish_ms, -1) AS fin FROM map_paths WHERE map_uid = ?";
    // track length for the driven line: shortest finished run, all / without respawns
    const string SQL_TRACK_LENGTH = "SELECT COALESCE(MIN(distance), -1.0) AS d, COALESCE(MIN(CASE WHEN respawns = 0 THEN distance END), -1.0) AS dc FROM runs WHERE map_uid = ? AND end_reason = 'finish' AND distance > 0";
    const string SQL_PATH_PUT = "INSERT OR REPLACE INTO map_paths (map_uid, run_id, finished, finish_ms, max_cp, distance, step, n, updated_at, points) VALUES (?, ?, ?, NULLIF(?, -2147483647), ?, ?, ?, ?, ?, ?)";
    const string SQL_RANK_INSERT = "INSERT INTO ranks (run_id, map_uid, fetched_at, requested_score, score, zone_id, zone_name, position, length) VALUES (?, ?, ?, ?, NULLIF(?, -2147483647), ?, ?, ?, ?)";

    const string SQL_EVENTS_HEAD = "INSERT INTO events (run_id, seq, type, cp, lap, race_ms, speed, front_speed, x, y, z) VALUES ";
    const string SQL_EVENT_ROW = "(?, ?, ?, NULLIF(?, -2147483647), NULLIF(?, -2147483647), NULLIF(?, -2147483647), NULLIF(?, -9999999.0), NULLIF(?, -9999999.0), NULLIF(?, -9999999.0), NULLIF(?, -9999999.0), NULLIF(?, -9999999.0))";
    const int EV_COLS = 11;
    const uint EV_CHUNK = 90;   // 90 * 11 = 990 bound variables, under SQLite's 999 limit

    SQLite::Database@ db = null;
    bool ok = false;
    uint failures = 0;
    string evChunkSql;

    void Fail(const string &in where, const string &in info) {
        failures++;
        if (failures <= 20) error("[Stats++] DB error in " + where + ": " + info);
    }

    void Rollback() {
        try { db.Execute("ROLLBACK"); } catch {}
    }

    int64 LastId() {
        auto st = db.Prepare(SQL_LAST_ID);
        if (st.NextRow()) return st.GetColumnInt64("id");
        return -1;
    }

    bool Open() {
        try {
            @db = SQLite::Database(IO::FromStorageFolder("stats.db"));
            db.Execute("PRAGMA journal_mode=WAL");
            db.Execute("PRAGMA synchronous=NORMAL");
            db.Execute("PRAGMA wal_autocheckpoint=0");
            Migrate();
            ok = true;
        } catch {
            Fail("Open", getExceptionInfo());
            if (db !is null) Rollback();
            @db = null;
            ok = false;
            UI::ShowNotification("Stats++", "Could not open the stats database. Tracking is disabled.", 10000);
        }
        return ok;
    }

    void Migrate() {
        db.Execute("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)");
        uint version = 0;
        {
            auto st = db.Prepare(SQL_GET_VERSION);
            if (st.NextRow()) version = Text::ParseUInt(st.GetColumnString("value"));
        }
        if (version > MIGRATIONS.Length) warn("[Stats++] database schema v" + version + " is newer than this plugin (v" + MIGRATIONS.Length + ")");
        for (uint i = version; i < MIGRATIONS.Length; i++) {
            db.Execute("BEGIN");
            auto parts = MIGRATIONS[i].Split(";");
            for (uint k = 0; k < parts.Length; k++) {
                string q = parts[k].Trim();
                if (q.Length > 0) db.Execute(q);
            }
            auto st = db.Prepare(SQL_SET_VERSION);
            st.Bind(1, "" + (i + 1));
            st.Execute();
            db.Execute("COMMIT");
            trace("[Stats++] database migrated to schema v" + (i + 1));
        }
    }

    void Checkpoint() {
        if (!ok) return;
        try {
            db.Execute("PRAGMA wal_checkpoint(TRUNCATE)");
        } catch {
            Fail("Checkpoint", getExceptionInfo());
        }
    }

    void Close() {
        Checkpoint();
        @db = null;
        ok = false;
    }

    // Map enter: upsert map, insert session, load stored totals. Returns the session id or -1.
    int64 BeginSession(MapMeta@ m, int64 stamp, Totals@ stored, MapHistory@ hist, bool &out firstVisit) {
        firstVisit = false;
        if (!ok) return -1;
        bool inTx = false;
        try {
            db.Execute("BEGIN");
            inTx = true;
            {
                auto st = db.Prepare(SQL_MAP_EXISTS);
                st.Bind(1, m.uid);
                firstVisit = !st.NextRow();
                m.hidden = firstVisit ? S_HideNewMaps : st.GetColumnInt64("hidden") != 0;
            }
            if (firstVisit) {
                auto st = db.Prepare(SQL_MAP_INSERT);
                st.Bind(1, m.uid);
                st.Bind(2, m.name);
                st.Bind(3, m.author);
                st.Bind(4, int64(m.authorTime));
                st.Bind(5, int64(m.goldTime));
                st.Bind(6, int64(m.silverTime));
                st.Bind(7, int64(m.bronzeTime));
                st.Bind(8, stamp);
                st.Bind(9, stamp);
                st.Bind(10, int64(S_HideNewMaps ? 1 : 0));
                st.Execute();
            } else {
                auto st = db.Prepare(SQL_MAP_UPDATE);
                st.Bind(1, m.name);
                st.Bind(2, m.author);
                st.Bind(3, int64(m.authorTime));
                st.Bind(4, int64(m.goldTime));
                st.Bind(5, int64(m.silverTime));
                st.Bind(6, int64(m.bronzeTime));
                st.Bind(7, stamp);
                st.Bind(8, m.uid);
                st.Execute();
            }
            {
                auto st = db.Prepare(SQL_SESSION_INSERT);
                st.Bind(1, m.uid);
                st.Bind(2, m.online ? "online" : "solo");
                st.Bind(3, stamp);
                st.Bind(4, stamp);
                st.Bind(5, Meta::ExecutingPlugin().Version);
                st.Bind(6, m.gameMode);
                st.Bind(7, m.serverName);
                st.Bind(8, m.serverLogin);
                st.Execute();
            }
            int64 sid = LastId();
            stored.Clear();
            {
                auto st = db.Prepare(SQL_TOTALS_SESSIONS);
                st.Bind(1, m.uid);
                st.Bind(2, sid);
                if (st.NextRow()) {
                    stored.wallMs = st.GetColumnInt64("wall");
                    stored.activeMs = st.GetColumnInt64("active");
                }
            }
            {
                auto st = db.Prepare(SQL_TOTALS_RUNS);
                st.Bind(1, m.uid);
                if (st.NextRow()) {
                    stored.runs = st.GetColumnInt64("n");
                    stored.finishes = st.GetColumnInt64("fin");
                    stored.resets = st.GetColumnInt64("rst");
                    stored.respawns = st.GetColumnInt64("resp");
                    stored.raceMs = st.GetColumnInt64("race");
                    stored.bestMs = st.GetColumnInt64("best");
                }
            }
            LoadHistory(m.uid, hist);
            db.Execute("COMMIT");
            return sid;
        } catch {
            Fail("BeginSession", getExceptionInfo());
            if (inTx) Rollback();
            return -1;
        }
    }

    void BindSessionUpdate(SQLite::Statement@ st, int64 sid, int64 wallMs, int64 activeMs, int64 stamp) {
        st.Bind(1, wallMs);
        st.Bind(2, activeMs);
        st.Bind(3, stamp);
        st.Bind(4, sid);
    }

    bool UpdateSession(int64 sid, int64 wallMs, int64 activeMs, int64 stamp) {
        if (!ok || sid < 0) return false;
        try {
            auto st = db.Prepare(SQL_SESSION_UPDATE);
            BindSessionUpdate(st, sid, wallMs, activeMs, stamp);
            st.Execute();
            return true;
        } catch {
            Fail("UpdateSession", getExceptionInfo());
            return false;
        }
    }

    bool SetFirstSeenPb(const string &in uid, int64 pb) {
        if (!ok) return false;
        try {
            auto st = db.Prepare(SQL_MAP_FIRST_PB);
            st.Bind(1, pb);
            st.Bind(2, uid);
            st.Execute();
            return true;
        } catch {
            Fail("SetFirstSeenPb", getExceptionInfo());
            return false;
        }
    }

    string EndReasonName(int r) {
        if (r == END_FINISH) return "finish";
        if (r == END_RESET) return "reset";
        return "leave";
    }

    string EventTypeName(int t) {
        if (t == EV_CP) return "cp";
        if (t == EV_RESPAWN) return "respawn";
        return "finish";
    }

    string EventsSql(uint rows) {
        if (rows == EV_CHUNK && evChunkSql.Length > 0) return evChunkSql;
        string s = SQL_EVENTS_HEAD;
        for (uint k = 0; k < rows; k++) {
            if (k > 0) s += ", ";
            s += SQL_EVENT_ROW;
        }
        if (rows == EV_CHUNK) evChunkSql = s;
        return s;
    }

    // Run end: one transaction with the run, its events, the session timers,
    // the map's CP/lap layout (once MLFeed knows it) and, when withPath, the run's driven line.
    int64 WriteRun(int64 sid, const string &in uid, RunTracker@ r, int64 wallMs, int64 activeMs, int64 stamp, int cpsPerLap, int laps, bool withPath, bool &out pathWritten) {
        pathWritten = false;
        if (!ok || sid < 0) return -1;
        bool inTx = false;
        try {
            uint pathN = 0;
            string pathPoints;
            if (withPath) pathPoints = r.path.Encode(pathN);
            bool putPath = withPath && pathN >= 2;
            db.Execute("BEGIN");
            inTx = true;
            {
                auto st = db.Prepare(SQL_RUN_INSERT);
                st.Bind(1, sid);
                st.Bind(2, uid);
                st.Bind(3, r.startedAt);
                st.Bind(4, EndReasonName(r.endReason));
                st.Bind(5, int64(r.durationMs));
                st.Bind(6, int64(r.endReason == END_FINISH ? r.finishMs : NULL_INT));
                st.Bind(7, int64(r.maxCp));
                st.Bind(8, int64(r.respawns));
                st.Bind(9, int64(r.isPb ? 1 : 0));
                st.Bind(10, double(r.hasEnd ? r.endX : NULL_REAL));
                st.Bind(11, double(r.hasEnd ? r.endY : NULL_REAL));
                st.Bind(12, double(r.hasEnd ? r.endZ : NULL_REAL));
                st.Bind(13, double(r.hasEnd ? r.endSpeed : NULL_REAL));
                st.Bind(14, r.endedAt);
                st.Bind(15, r.runActiveMs);
                st.Bind(16, double(r.distance));
                st.Bind(17, int64(r.endReason == END_FINISH ? r.noRespawnMs : NULL_INT));
                st.Execute();
            }
            int64 runId = LastId();

            EventBuf@ ev = @r.ev;
            uint i = 0;
            while (i < ev.count) {
                uint rows = ev.count - i;
                if (rows > EV_CHUNK) rows = EV_CHUNK;
                auto st = db.Prepare(EventsSql(rows));
                for (uint k = 0; k < rows; k++) {
                    uint e = i + k;
                    int b = int(k) * EV_COLS;
                    st.Bind(b + 1, runId);
                    st.Bind(b + 2, int64(e + 1));
                    st.Bind(b + 3, EventTypeName(ev.kind[e]));
                    st.Bind(b + 4, int64(ev.cp[e]));
                    st.Bind(b + 5, int64(ev.lap[e]));
                    st.Bind(b + 6, int64(ev.raceMs[e]));
                    st.Bind(b + 7, double(ev.speed[e]));
                    st.Bind(b + 8, double(ev.front[e]));
                    st.Bind(b + 9, double(ev.x[e]));
                    st.Bind(b + 10, double(ev.y[e]));
                    st.Bind(b + 11, double(ev.z[e]));
                }
                st.Execute();
                i += rows;
            }
            if (ev.overflow > 0) warn("[Stats++] run had " + ev.overflow + " events over the " + MAX_EVENTS + " cap; they were dropped");

            {
                auto st = db.Prepare(SQL_SESSION_UPDATE);
                BindSessionUpdate(st, sid, wallMs, activeMs, stamp);
                st.Execute();
            }
            if (cpsPerLap > 0) {
                auto st = db.Prepare(SQL_MAP_LAYOUT);
                st.Bind(1, int64(cpsPerLap));
                st.Bind(2, int64(laps));
                st.Bind(3, uid);
                st.Execute();
            }
            if (putPath) {
                bool fin = r.endReason == END_FINISH && r.finishMs != NULL_INT;
                auto st = db.Prepare(SQL_PATH_PUT);
                st.Bind(1, uid);
                st.Bind(2, runId);
                st.Bind(3, int64(fin ? 1 : 0));
                st.Bind(4, int64(fin ? r.finishMs : NULL_INT));
                st.Bind(5, int64(r.maxCp));
                st.Bind(6, double(r.distance));
                st.Bind(7, double(r.path.step));
                st.Bind(8, int64(pathN));
                st.Bind(9, stamp);
                st.Bind(10, pathPoints);
                st.Execute();
            }
            db.Execute("COMMIT");
            pathWritten = putPath;
            return runId;
        } catch {
            Fail("WriteRun", getExceptionInfo());
            if (inTx) Rollback();
            return -1;
        }
    }

    // Called inside BeginSession's transaction.
    void LoadHistory(const string &in uid, MapHistory@ h) {
        h.Clear();
        {
            auto st = db.Prepare(SQL_FINISH_AGG);
            st.Bind(1, uid);
            if (st.NextRow()) {
                h.finCount = st.GetColumnInt64("n");
                h.finSum = st.GetColumnInt64("total");
            }
        }
        {
            auto st = db.Prepare(SQL_FIRST_FINISH);
            st.Bind(1, uid);
            if (st.NextRow()) {
                h.firstFinishMs = st.GetColumnInt64("finish_ms");
                h.firstFinishAt = st.GetColumnInt64("at");
            }
        }
        {
            auto st = db.Prepare(SQL_LAST_FINISH);
            st.Bind(1, uid);
            if (st.NextRow()) h.lastFinishMs = st.GetColumnInt64("finish_ms");
        }
        {
            auto st = db.Prepare(SQL_BEST_NORESP);
            st.Bind(1, uid);
            if (st.NextRow()) h.bestNoRespMs = st.GetColumnInt64("b");
        }
        {
            auto st = db.Prepare(SQL_PATH_GET);
            st.Bind(1, uid);
            if (st.NextRow()) {
                h.hasPath = true;
                h.pathFinished = st.GetColumnInt64("finished") != 0;
                h.pathFinishMs = st.GetColumnInt64("fin");
            }
        }
        {
            auto st = db.Prepare(SQL_TRACK_LENGTH);
            st.Bind(1, uid);
            if (st.NextRow()) {
                h.minFinDist = st.GetColumnDouble("d");
                h.minCleanDist = st.GetColumnDouble("dc");
            }
        }
        {
            auto st = db.Prepare(SQL_LATEST_RANKS);
            st.Bind(1, uid);
            st.Bind(2, uid);
            st.Bind(3, uid);
            uint i = 0;
            while (i < NB_ZONES && st.NextRow()) {
                h.zonePos[i] = st.GetColumnInt64("position");
                h.zoneScore[i] = st.GetColumnInt64("sc");
                i++;
            }
        }
    }

    // One small transaction per fetch (called from the rank coroutine).
    bool WriteRanks(RankResult@ res) {
        if (!ok || res.zoneIds.Length == 0) return false;
        bool inTx = false;
        try {
            db.Execute("BEGIN");
            inTx = true;
            for (uint i = 0; i < res.zoneIds.Length; i++) {
                auto st = db.Prepare(SQL_RANK_INSERT);
                st.Bind(1, res.runId);
                st.Bind(2, res.mapUid);
                st.Bind(3, res.fetchedAt);
                st.Bind(4, int64(res.requestedScore));
                st.Bind(5, int64(res.score));
                st.Bind(6, res.zoneIds[i]);
                st.Bind(7, res.zoneNames[i]);
                st.Bind(8, int64(res.positions[i]));
                st.Bind(9, int64(res.lengths[i]));
                st.Execute();
            }
            db.Execute("COMMIT");
            return true;
        } catch {
            Fail("WriteRanks", getExceptionInfo());
            if (inTx) Rollback();
            return false;
        }
    }

    // ---- stats-window edits: one small statement each, run on the click ----
    bool Exec2(const string &in sql, const string &in where, int64 a, const string &in b) {
        if (!ok) return false;
        try {
            auto st = db.Prepare(sql);
            st.Bind(1, a);
            st.Bind(2, b);
            st.Execute();
            return true;
        } catch {
            Fail(where, getExceptionInfo());
            return false;
        }
    }

    bool Exec2s(const string &in sql, const string &in where, const string &in a, const string &in b) {
        if (!ok) return false;
        try {
            auto st = db.Prepare(sql);
            st.Bind(1, a);
            st.Bind(2, b);
            st.Execute();
            return true;
        } catch {
            Fail(where, getExceptionInfo());
            return false;
        }
    }

    bool SetHidden(const string &in uid, bool hidden) {
        return Exec2(SQL_SET_HIDDEN, "SetHidden", hidden ? 1 : 0, uid);
    }

    bool AddTag(const string &in uid, const string &in tag) {
        return Exec2s(SQL_TAG_ADD, "AddTag", uid, tag);
    }

    bool RemoveTag(const string &in uid, const string &in tag) {
        return Exec2s(SQL_TAG_REMOVE, "RemoveTag", uid, tag);
    }
}
