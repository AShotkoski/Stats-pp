// "No value" sentinels; turned into SQL NULL with NULLIF(?, sentinel) (there is no NULL bind).
const int NULL_INT = -2147483647;
const float NULL_REAL = -9999999.0f;

namespace Db
{
    const string SQL_LAST_ID = "SELECT last_insert_rowid() AS id";

    const string SQL_MAP_EXISTS = "SELECT first_seen FROM maps WHERE uid = ?";
    const string SQL_MAP_INSERT = """
        INSERT INTO maps (uid, name, author, author_time, gold_time, silver_time, bronze_time, first_seen, last_seen)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""";
    const string SQL_MAP_UPDATE = """
        UPDATE maps
        SET name = ?, author = ?, author_time = ?, gold_time = ?, silver_time = ?, bronze_time = ?, last_seen = ?
        WHERE uid = ?""";
    const string SQL_MAP_LAYOUT = "UPDATE maps SET cps_per_lap = ?, laps = ? WHERE uid = ?";
    const string SQL_MAP_FIRST_PB = "UPDATE maps SET game_pb_at_first_seen = ? WHERE uid = ? AND game_pb_at_first_seen IS NULL";

    const string SQL_SESSION_INSERT = """
        INSERT INTO sessions (map_uid, mode, started_at, ended_at, plugin_version, game_mode, server_name, server_login)
        VALUES (?, ?, ?, ?, ?, NULLIF(?, ''), NULLIF(?, ''), NULLIF(?, ''))""";
    const string SQL_SESSION_UPDATE = "UPDATE sessions SET wall_ms = ?, active_ms = ?, ended_at = ? WHERE id = ?";

    const string SQL_TOTALS_SESSIONS = """
        SELECT COALESCE(SUM(wall_ms), 0) AS wall,
               COALESCE(SUM(active_ms), 0) AS active
        FROM sessions
        WHERE map_uid = ? AND id <> ?""";
    const string SQL_TOTALS_RUNS = """
        SELECT COUNT(*) AS n,
               COALESCE(SUM(end_reason = 'finish'), 0) AS fin,
               COALESCE(SUM(end_reason = 'reset'), 0) AS rst,
               COALESCE(SUM(respawns), 0) AS resp,
               COALESCE(SUM(duration_ms), 0) AS race,
               COALESCE(MIN(CASE WHEN finish_ms > 0 THEN finish_ms END), -1) AS best
        FROM runs
        WHERE map_uid = ?""";

    const string SQL_RUN_INSERT = """
        INSERT INTO runs (
            session_id, map_uid, started_at, end_reason, duration_ms, finish_ms, max_cp, respawns, is_pb,
            end_x, end_y, end_z, end_speed, ended_at, active_ms, distance, no_respawn_ms
        ) VALUES (
            ?, ?, ?, ?, ?, NULLIF(?, -2147483647), ?, ?, ?,
            NULLIF(?, -9999999.0), NULLIF(?, -9999999.0), NULLIF(?, -9999999.0), NULLIF(?, -9999999.0),
            ?, ?, ?, NULLIF(?, -2147483647)
        )""";

    // map history for the HUD (loaded on map enter)
    const string SQL_FINISH_AGG = "SELECT COUNT(finish_ms) AS n, COALESCE(SUM(finish_ms), 0) AS total FROM runs WHERE map_uid = ? AND finish_ms IS NOT NULL";
    const string SQL_FIRST_FINISH = """
        SELECT finish_ms, ended_at
        FROM runs WHERE map_uid = ? AND finish_ms IS NOT NULL
        ORDER BY id ASC LIMIT 1""";
    const string SQL_BEST_NORESP = "SELECT COALESCE(MIN(no_respawn_ms), -1) AS b FROM runs WHERE map_uid = ? AND no_respawn_ms > 0";
    const string SQL_LAST_FINISH = """
        SELECT finish_ms
        FROM runs WHERE map_uid = ? AND finish_ms IS NOT NULL
        ORDER BY id DESC LIMIT 1""";

    // map overview charts (loaded on demand when the overview window is open)
    const string SQL_OVERVIEW_MAP = "SELECT first_seen, game_pb_at_first_seen FROM maps WHERE uid = ?";
    const string SQL_OVERVIEW_RUNS = """
        SELECT finish_ms, no_respawn_ms, respawns, is_pb, COALESCE(ended_at, started_at) AS at
        FROM runs
        WHERE map_uid = ?
        ORDER BY id ASC""";
    const string SQL_OVERVIEW_RESETS = """
        SELECT max_cp AS cp, COUNT(*) AS n
        FROM runs
        WHERE map_uid = ? AND end_reason = 'reset' AND max_cp IS NOT NULL
        GROUP BY max_cp
        ORDER BY max_cp ASC""";
    const string SQL_OVERVIEW_RESPAWNS = """
        SELECT e.cp AS cp, COUNT(*) AS n
        FROM events e
        JOIN runs r ON r.id = e.run_id
        WHERE r.map_uid = ? AND e.type = 'respawn' AND e.cp IS NOT NULL
        GROUP BY e.cp
        ORDER BY e.cp ASC""";

    const string SQL_EVENTS_HEAD = "INSERT INTO events (run_id, seq, type, cp, lap, race_ms, speed, front_speed, x, y, z) VALUES ";
    const string SQL_EVENT_ROW = """
        (?, ?, ?,
         NULLIF(?, -2147483647), NULLIF(?, -2147483647), NULLIF(?, -2147483647),
         NULLIF(?, -9999999.0), NULLIF(?, -9999999.0),
         NULLIF(?, -9999999.0), NULLIF(?, -9999999.0), NULLIF(?, -9999999.0))""";
    const int EV_COLS = 11;
    const uint EV_CHUNK = 90;   // 90 * 11 = 990 bound variables, under SQLite's 999 limit

    SQLite::Database@ db = null;
    bool ok = false;
    uint failures = 0;
    string fullChunkSql;

    void Fail(const string &in where, const string &in info)
    {
        failures++;
        if (failures <= 20)
            error("[Stats++] DB error in " + where + ": " + info);
    }

    void Rollback()
    {
        try {
            db.Execute("ROLLBACK");
        } catch {
            // Keep the original database error if the transaction has already closed.
        }
    }

    int64 LastId()
    {
        auto statement = db.Prepare(SQL_LAST_ID);
        if (statement.NextRow())
            return statement.GetColumnInt64("id");
        return -1;
    }

    bool Open()
    {
        try {
            @db = SQLite::Database(IO::FromStorageFolder("stats.db"));
            db.Execute("PRAGMA journal_mode=WAL");
            db.Execute("PRAGMA synchronous=NORMAL");
            // Defer WAL checkpoints until map leave or plugin shutdown.
            db.Execute("PRAGMA wal_autocheckpoint=0");
            db.Execute("""
                CREATE TABLE IF NOT EXISTS maps (uid TEXT PRIMARY KEY, name TEXT, author TEXT,
                    cps_per_lap INT, laps INT,
                    author_time INT, gold_time INT, silver_time INT, bronze_time INT,
                    first_seen INT, last_seen INT, game_pb_at_first_seen INT)""");
            db.Execute("""
                CREATE TABLE IF NOT EXISTS sessions (id INTEGER PRIMARY KEY, map_uid TEXT NOT NULL, mode TEXT,
                    started_at INT, ended_at INT,
                    wall_ms INT DEFAULT 0, active_ms INT DEFAULT 0,
                    plugin_version TEXT, game_mode TEXT, server_name TEXT, server_login TEXT)""");
            db.Execute("""
                CREATE TABLE IF NOT EXISTS runs (id INTEGER PRIMARY KEY, session_id INT NOT NULL, map_uid TEXT NOT NULL,
                    started_at INT, ended_at INT, end_reason TEXT,
                    duration_ms INT, finish_ms INT, no_respawn_ms INT,
                    max_cp INT, respawns INT, is_pb INT DEFAULT 0,
                    end_x REAL, end_y REAL, end_z REAL, end_speed REAL,
                    active_ms INT, distance REAL)""");
            db.Execute("""
                CREATE TABLE IF NOT EXISTS events (run_id INT NOT NULL, seq INT NOT NULL,
                    type TEXT NOT NULL,
                    cp INT, lap INT, race_ms INT,
                    speed REAL, front_speed REAL,
                    x REAL, y REAL, z REAL)""");
            db.Execute("CREATE INDEX IF NOT EXISTS sessions_map ON sessions(map_uid)");
            db.Execute("CREATE INDEX IF NOT EXISTS runs_map ON runs(map_uid, started_at)");
            db.Execute("CREATE INDEX IF NOT EXISTS events_run ON events(run_id, seq)");
            ok = true;
            Checkpoint();
        } catch {
            Fail("Open", getExceptionInfo());
            @db = null;
            ok = false;
            UI::ShowNotification("Stats++", "Could not open the stats database. Tracking is disabled.", 10000);
        }
        return ok;
    }

    void Checkpoint()
    {
        if (!ok)
            return;
        try {
            db.Execute("PRAGMA wal_checkpoint(TRUNCATE)");
        } catch {
            Fail("Checkpoint", getExceptionInfo());
        }
    }

    void Close()
    {
        Checkpoint();
        @db = null;
        ok = false;
    }

    // Map enter: upsert map, insert session, load stored totals. Returns the session id or -1.
    int64 BeginSession(MapMeta@ map, int64 stamp, Totals@ stored, MapHistory@ hist, bool &out firstVisit)
    {
        firstVisit = false;
        if (!ok)
            return -1;
        bool transactionStarted = false;
        try {
            db.Execute("BEGIN");
            transactionStarted = true;
            {
                auto statement = db.Prepare(SQL_MAP_EXISTS);
                statement.Bind(1, map.uid);
                firstVisit = !statement.NextRow();
            }
            if (firstVisit) {
                auto statement = db.Prepare(SQL_MAP_INSERT);
                statement.Bind(1, map.uid);
                statement.Bind(2, map.name);
                statement.Bind(3, map.author);
                statement.Bind(4, int64(map.authorTime));
                statement.Bind(5, int64(map.goldTime));
                statement.Bind(6, int64(map.silverTime));
                statement.Bind(7, int64(map.bronzeTime));
                statement.Bind(8, stamp);
                statement.Bind(9, stamp);
                statement.Execute();
            } else {
                auto statement = db.Prepare(SQL_MAP_UPDATE);
                statement.Bind(1, map.name);
                statement.Bind(2, map.author);
                statement.Bind(3, int64(map.authorTime));
                statement.Bind(4, int64(map.goldTime));
                statement.Bind(5, int64(map.silverTime));
                statement.Bind(6, int64(map.bronzeTime));
                statement.Bind(7, stamp);
                statement.Bind(8, map.uid);
                statement.Execute();
            }
            {
                auto statement = db.Prepare(SQL_SESSION_INSERT);
                statement.Bind(1, map.uid);
                statement.Bind(2, map.online ? "online" : "solo");
                statement.Bind(3, stamp);
                statement.Bind(4, stamp);
                statement.Bind(5, Meta::ExecutingPlugin().Version);
                statement.Bind(6, map.gameMode);
                statement.Bind(7, map.serverName);
                statement.Bind(8, map.serverLogin);
                statement.Execute();
            }
            int64 sessionId = LastId();
            stored.Clear();
            {
                auto statement = db.Prepare(SQL_TOTALS_SESSIONS);
                statement.Bind(1, map.uid);
                statement.Bind(2, sessionId);
                if (statement.NextRow()) {
                    stored.wallMs = statement.GetColumnInt64("wall");
                    stored.activeMs = statement.GetColumnInt64("active");
                }
            }
            {
                auto statement = db.Prepare(SQL_TOTALS_RUNS);
                statement.Bind(1, map.uid);
                if (statement.NextRow()) {
                    stored.runs = statement.GetColumnInt64("n");
                    stored.finishes = statement.GetColumnInt64("fin");
                    stored.resets = statement.GetColumnInt64("rst");
                    stored.respawns = statement.GetColumnInt64("resp");
                    stored.raceMs = statement.GetColumnInt64("race");
                    stored.bestMs = statement.GetColumnInt64("best");
                }
            }
            LoadHistory(map.uid, hist);
            db.Execute("COMMIT");
            return sessionId;
        } catch {
            Fail("BeginSession", getExceptionInfo());
            if (transactionStarted)
                Rollback();
            return -1;
        }
    }

    void BindSessionUpdate(SQLite::Statement@ statement, int64 sessionId, int64 wallMs, int64 activeMs, int64 stamp)
    {
        statement.Bind(1, wallMs);
        statement.Bind(2, activeMs);
        statement.Bind(3, stamp);
        statement.Bind(4, sessionId);
    }

    bool UpdateSession(int64 sessionId, int64 wallMs, int64 activeMs, int64 stamp)
    {
        if (!ok || sessionId < 0)
            return false;
        try {
            auto statement = db.Prepare(SQL_SESSION_UPDATE);
            BindSessionUpdate(statement, sessionId, wallMs, activeMs, stamp);
            statement.Execute();
            return true;
        } catch {
            Fail("UpdateSession", getExceptionInfo());
            return false;
        }
    }

    bool SetFirstSeenPb(const string &in uid, int64 pb)
    {
        if (!ok)
            return false;
        try {
            auto statement = db.Prepare(SQL_MAP_FIRST_PB);
            statement.Bind(1, pb);
            statement.Bind(2, uid);
            statement.Execute();
            return true;
        } catch {
            Fail("SetFirstSeenPb", getExceptionInfo());
            return false;
        }
    }

    string EndReasonName(int reason)
    {
        if (reason == END_FINISH)
            return "finish";
        if (reason == END_RESET)
            return "reset";
        return "leave";
    }

    string EventTypeName(int eventType)
    {
        if (eventType == EV_CP)
            return "cp";
        if (eventType == EV_RESPAWN)
            return "respawn";
        return "finish";
    }

    string EventsSql(uint rows)
    {
        if (rows == EV_CHUNK && fullChunkSql.Length > 0)
            return fullChunkSql;
        string sql = SQL_EVENTS_HEAD;
        for (uint k = 0; k < rows; k++) {
            if (k > 0)
                sql += ", ";
            sql += SQL_EVENT_ROW;
        }
        if (rows == EV_CHUNK)
            fullChunkSql = sql;
        return sql;
    }

    // Run end: one transaction with the run, its events, the session timers
    // and the map's CP/lap layout.
    int64 WriteRun(int64 sessionId, const string &in uid, RunTracker@ run, int64 wallMs, int64 activeMs,
                   int64 stamp, int cpsPerLap, int laps)
    {
        if (!ok || sessionId < 0)
            return -1;
        bool transactionStarted = false;
        try {
            db.Execute("BEGIN");
            transactionStarted = true;
            {
                auto statement = db.Prepare(SQL_RUN_INSERT);
                statement.Bind(1, sessionId);
                statement.Bind(2, uid);
                statement.Bind(3, run.startedAt);
                statement.Bind(4, EndReasonName(run.endReason));
                statement.Bind(5, int64(run.durationMs));
                statement.Bind(6, int64(run.endReason == END_FINISH ? run.finishMs : NULL_INT));
                statement.Bind(7, int64(run.maxCp));
                statement.Bind(8, int64(run.respawns));
                statement.Bind(9, int64(run.isPb ? 1 : 0));
                statement.Bind(10, double(run.hasEnd ? run.endX : NULL_REAL));
                statement.Bind(11, double(run.hasEnd ? run.endY : NULL_REAL));
                statement.Bind(12, double(run.hasEnd ? run.endZ : NULL_REAL));
                statement.Bind(13, double(run.hasEnd ? run.endSpeed : NULL_REAL));
                statement.Bind(14, run.endedAt);
                statement.Bind(15, run.runActiveMs);
                statement.Bind(16, double(run.distance));
                statement.Bind(17, int64(run.endReason == END_FINISH ? run.noRespawnMs : NULL_INT));
                statement.Execute();
            }
            int64 runId = LastId();

            EventBuf@ events = @run.ev;
            uint chunkStart = 0;
            while (chunkStart < events.count) {
                uint rows = events.count - chunkStart;
                if (rows > EV_CHUNK)
                    rows = EV_CHUNK;
                auto statement = db.Prepare(EventsSql(rows));
                for (uint row = 0; row < rows; row++) {
                    uint eventIndex = chunkStart + row;
                    // Bind positions restart for each chunk. Event sequence numbers span the whole run.
                    int bindOffset = int(row) * EV_COLS;
                    statement.Bind(bindOffset + 1, runId);
                    statement.Bind(bindOffset + 2, int64(eventIndex + 1));
                    statement.Bind(bindOffset + 3, EventTypeName(events.kind[eventIndex]));
                    statement.Bind(bindOffset + 4, int64(events.cp[eventIndex]));
                    statement.Bind(bindOffset + 5, int64(events.lap[eventIndex]));
                    statement.Bind(bindOffset + 6, int64(events.raceMs[eventIndex]));
                    statement.Bind(bindOffset + 7, double(events.speed[eventIndex]));
                    statement.Bind(bindOffset + 8, double(events.front[eventIndex]));
                    statement.Bind(bindOffset + 9, double(events.x[eventIndex]));
                    statement.Bind(bindOffset + 10, double(events.y[eventIndex]));
                    statement.Bind(bindOffset + 11, double(events.z[eventIndex]));
                }
                statement.Execute();
                chunkStart += rows;
            }
            if (events.overflow > 0)
                warn("[Stats++] run had " + events.overflow + " events over the " + MAX_EVENTS + " cap; they were dropped");

            {
                auto statement = db.Prepare(SQL_SESSION_UPDATE);
                BindSessionUpdate(statement, sessionId, wallMs, activeMs, stamp);
                statement.Execute();
            }
            if (laps > 0) {
                auto statement = db.Prepare(SQL_MAP_LAYOUT);
                statement.Bind(1, int64(cpsPerLap));
                statement.Bind(2, int64(laps));
                statement.Bind(3, uid);
                statement.Execute();
            }
            db.Execute("COMMIT");
            return runId;
        } catch {
            Fail("WriteRun", getExceptionInfo());
            if (transactionStarted)
                Rollback();
            return -1;
        }
    }

    // Called inside BeginSession's transaction.
    void LoadHistory(const string &in uid, MapHistory@ history)
    {
        history.Clear();
        {
            auto statement = db.Prepare(SQL_FINISH_AGG);
            statement.Bind(1, uid);
            if (statement.NextRow()) {
                history.finCount = statement.GetColumnInt64("n");
                history.finSum = statement.GetColumnInt64("total");
            }
        }
        {
            auto statement = db.Prepare(SQL_FIRST_FINISH);
            statement.Bind(1, uid);
            if (statement.NextRow()) {
                history.firstFinishMs = statement.GetColumnInt64("finish_ms");
                history.firstFinishAt = statement.GetColumnInt64("ended_at");
            }
        }
        {
            auto statement = db.Prepare(SQL_LAST_FINISH);
            statement.Bind(1, uid);
            if (statement.NextRow())
                history.lastFinishMs = statement.GetColumnInt64("finish_ms");
        }
        {
            auto statement = db.Prepare(SQL_BEST_NORESP);
            statement.Bind(1, uid);
            if (statement.NextRow())
                history.bestNoRespMs = statement.GetColumnInt64("b");
        }
    }

    void LoadCpCounts(const string &in sql, const string &in uid, array<int64>@ counts)
    {
        auto statement = db.Prepare(sql);
        statement.Bind(1, uid);
        while (statement.NextRow()) {
            int64 cp = statement.GetColumnInt64("cp");
            int64 n = statement.GetColumnInt64("n");
            if (cp < 0 || cp > 10000)
                continue;
            if (uint(cp) >= counts.Length) {
                uint oldLen = counts.Length;
                counts.Resize(uint(cp) + 1);
                for (uint i = oldLen; i < counts.Length; i++)
                    counts[i] = 0;
            }
            counts[uint(cp)] = n;
        }
    }

    bool LoadOverview(const string &in uid, OverviewData@ data)
    {
        data.Clear();
        if (!ok)
            return false;
        try {
            {
                auto statement = db.Prepare(SQL_OVERVIEW_MAP);
                statement.Bind(1, uid);
                if (statement.NextRow()) {
                    data.firstSeen = statement.GetColumnInt64("first_seen");
                    int64 pb = statement.GetColumnInt64("game_pb_at_first_seen");
                    data.gamePb = pb > 0 ? pb : -1;
                }
            }
            {
                auto statement = db.Prepare(SQL_OVERVIEW_RUNS);
                statement.Bind(1, uid);
                while (statement.NextRow()) {
                    data.totalRuns++;
                    int64 finishMs = statement.GetColumnInt64("finish_ms");
                    if (finishMs <= 0)
                        continue;
                    data.totalFinishes++;
                    FinishPoint@ f = FinishPoint();
                    f.runNo = data.totalRuns;
                    f.finNo = data.totalFinishes;
                    f.at = statement.GetColumnInt64("at");
                    f.finishMs = finishMs;
                    int64 nr = statement.GetColumnInt64("no_respawn_ms");
                    f.noRespawnMs = nr > 0 ? nr : -1;
                    f.respawns = int(statement.GetColumnInt64("respawns"));
                    f.isPb = statement.GetColumnInt64("is_pb") != 0;
                    data.finishes.InsertLast(f);
                }
            }

            // PB progression: game PB at first visit, then running best across finishes.
            int64 best = -1;
            if (data.gamePb > 0) {
                best = data.gamePb;
                PbStep@ step = PbStep();
                step.at = data.firstSeen > 0 ? data.firstSeen : (data.finishes.Length > 0 ? data.finishes[0].at : 0);
                step.ms = best;
                step.fromGame = true;
                data.pbSteps.InsertLast(step);
            }
            for (uint i = 0; i < data.finishes.Length; i++) {
                FinishPoint@ f = data.finishes[i];
                if (best < 0 || f.finishMs < best) {
                    best = f.finishMs;
                    PbStep@ step = PbStep();
                    step.runNo = f.runNo;
                    step.finNo = f.finNo;
                    step.at = f.at;
                    step.ms = best;
                    data.pbSteps.InsertLast(step);
                }
            }

            LoadCpCounts(SQL_OVERVIEW_RESETS, uid, data.resetsByCp);
            LoadCpCounts(SQL_OVERVIEW_RESPAWNS, uid, data.respawnsByCp);
            data.uid = uid;
            return true;
        } catch {
            Fail("LoadOverview", getExceptionInfo());
            return false;
        }
    }
}
