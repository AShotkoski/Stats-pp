// The single tracking gate. Solo = a local PlaygroundScript; online (no PlaygroundScript, same test as
// Grinding Stats' is_multiplayer) only when the setting allows it. Never in the editor.
bool ShouldTrack(CGameCtnApp@ app) {
    if (app.Editor !is null) return false;
    if (app.PlaygroundScript !is null) return true;
    return S_TrackOnline;  // ONLINE
}

// ONLINE: server name and login.
void ReadServer(CGameCtnApp@ app, MapMeta@ m) {
    auto net = app.Network;
    if (net is null) return;
    auto si = cast<CGameCtnNetServerInfo>(net.ServerInfo);
    if (si is null) return;
    m.serverName = string(si.ServerName);
    m.serverLogin = si.ServerLogin;
}

bool IsOnline(CGameCtnApp@ app) {
    return app.PlaygroundScript is null;
}

// Game mode script name, e.g. "TM_TimeAttack_Online"; "" if unknown.
string ReadGameMode(CGameCtnApp@ app) {
    auto net = app.Network;
    if (net is null) return "";
    auto si = cast<CTrackManiaNetworkServerInfo>(net.ServerInfo);
    if (si is null) return "";
    return string(si.CurGameModeStr);
}

class Totals {
    int64 wallMs = 0;
    int64 activeMs = 0;
    int64 raceMs = 0;
    int64 runs = 0;
    int64 finishes = 0;
    int64 resets = 0;
    int64 respawns = 0;
    int64 bestMs = -1;

    void Clear() {
        wallMs = 0; activeMs = 0; raceMs = 0;
        runs = 0; finishes = 0; resets = 0; respawns = 0;
        bestMs = -1;
    }
}

const uint NB_ZONES = 4;  // World, continent, country, region (API order)

// Finish / rank history of the current map, all-time including this session.
class MapHistory {
    int64 finCount = 0;
    int64 finSum = 0;
    int64 firstFinishMs = -1;
    int64 firstFinishAt = 0;
    string firstFinishDate;
    int64 lastFinishMs = -1;
    int64 bestNoRespMs = -1;    // best no-respawn time (-1 = none)
    array<int64> zonePos;       // latest known position per zone
    array<int64> zoneScore;     // the time that position belongs to
    uint rankNonce = 0;         // bumped on every rank update (overlay change detection)
    // run of the stored driven line (map_paths; 0.6/0.7 also stored unfinished runs)
    bool hasPath = false;
    bool pathFinished = false;
    int64 pathFinishMs = -1;
    // track length = shortest distance of a finished run, all / without respawns (-1 = none yet)
    double minFinDist = -1;
    double minCleanDist = -1;

    MapHistory() { Clear(); }

    void Clear() {
        finCount = 0; finSum = 0;
        firstFinishMs = -1; firstFinishAt = 0; firstFinishDate = "";
        lastFinishMs = -1;
        bestNoRespMs = -1;
        zonePos.Resize(NB_ZONES);
        zoneScore.Resize(NB_ZONES);
        for (uint i = 0; i < NB_ZONES; i++) { zonePos[i] = -1; zoneScore[i] = -1; }
        rankNonce++;
        hasPath = false; pathFinished = false; pathFinishMs = -1;
        minFinDist = -1; minCleanDist = -1;
    }

    int64 AvgFinishMs() { return finCount > 0 ? finSum / finCount : int64(-1); }

    // Track length for the driven line (setting: no-respawn finishes only), 0 when unknown.
    float TrackLength() {
        double v = S_PathCleanLength ? minCleanDist : minFinDist;
        return v > 0 ? float(v) : 0.0f;
    }

    // After a finish (in memory; loaded on map enter).
    void AddFinishDistance(RunTracker@ r) {
        if (r.endReason != END_FINISH || r.distance <= 0) return;
        double d = r.distance;
        if (minFinDist < 0 || d < minFinDist) minFinDist = d;
        if (r.respawns == 0 && (minCleanDist < 0 || d < minCleanDist)) minCleanDist = d;
    }

    // The ended run's path replaces the stored one: only a finish recorded from the start that did not
    // overflow, and it beats no line, a line from an unfinished run (0.6/0.7 data) or a slower finish.
    bool PathBeats(RunTracker@ r) {
        if (!S_RecordPath || !r.pathFromStart || r.path.overflow || r.path.count < 2) return false;
        if (r.endReason != END_FINISH || r.finishMs == NULL_INT) return false;
        if (!hasPath || !pathFinished) return true;
        return pathFinishMs < 0 || int64(r.finishMs) < pathFinishMs;
    }

    void SetPath(RunTracker@ r) {
        hasPath = true;
        pathFinished = true;
        pathFinishMs = r.finishMs;
    }
}

class MapMeta {
    string uid;
    string name;
    string author;
    uint authorTime = 0;
    uint goldTime = 0;
    uint silverTime = 0;
    uint bronzeTime = 0;
    bool online = false;
    bool hidden = false;    // stats window / viewer only
    string gameMode;
    string serverName;      // ONLINE only
    string serverLogin;     // ONLINE only
}

class MapSession {
    bool active = false;
    bool onlineUntracked = false;   // on a map that is not tracked (online)
    uint token = 0;                 // changes on every enter/leave; lets coroutines detect staleness
    int64 sessionId = -1;
    bool firstVisit = false;
    MapMeta@ meta = MapMeta();
    string mapNameUi;

    Totals@ stored = Totals();      // all-time, excluding this session
    Totals@ sess = Totals();        // this session
    MapHistory@ hist = MapHistory();
    int64 best = -1;                // min(game PB, our best finish)

    Timers@ timers = Timers();
    VehicleSampler@ sampler = VehicleSampler();
    RunTracker@ tracker = RunTracker();
    IRaceSource@ source = MLFeedSource();
    RaceSnapshot@ snap = RaceSnapshot();

    uint64 nextEnterTry = 0;
    uint64 nextUidCheck = 0;
    uint64 lastDiskSave = 0;
    int64 writtenWall = -1;
    int64 writtenActive = -1;

    void Update() {
        uint64 now = Time::Now;
        auto app = GetApp();
        bool present = S_Enabled && Db::ok && app.RootMap !is null && app.CurrentPlayground !is null && app.Editor is null;
        bool track = present && ShouldTrack(app);
        onlineUntracked = present && !track;

        if (active) {
            if (!track) { Leave(now); return; }
            if (now >= nextUidCheck) {
                // map switched without RootMap going null; 1 Hz string compare
                nextUidCheck = now + 1000;
                auto mi = app.RootMap.MapInfo;
                if (mi is null || mi.MapUid != meta.uid) { Leave(now); return; }
            }
        } else {
            if (!track || now < nextEnterTry) return;
            if (!Enter(app, now)) return;
        }

        int64 activeDelta = timers.Step(app, now, meta.online);
        sampler.Sample(now);
        tracker.AddFrame(activeDelta, sampler.lastMove);
        if (source.Poll(snap, now)) tracker.Step(snap, source, sampler, now, timers.playing);
        tracker.FeedPath(sampler);  // after Step: a run begun this frame starts from an empty path

        if (S_DiskSaveSec > 0 && now - lastDiskSave >= uint64(S_DiskSaveSec) * 1000) {
            lastDiskSave = now;
            WriteSession(now);
        }
    }

    bool Enter(CGameCtnApp@ app, uint64 now) {
        nextEnterTry = now + 250;
        auto map = app.RootMap;
        auto mi = map.MapInfo;
        if (mi is null) return false;
        meta.uid = mi.MapUid;
        if (meta.uid.Length == 0) return false;
        meta.name = string(map.MapName);
        meta.author = string(mi.AuthorNickName);
        meta.authorTime = map.TMObjective_AuthorTime;
        meta.goldTime = map.TMObjective_GoldTime;
        meta.silverTime = map.TMObjective_SilverTime;
        meta.bronzeTime = map.TMObjective_BronzeTime;
        meta.online = IsOnline(app);
        meta.gameMode = ReadGameMode(app);
        meta.serverName = "";
        meta.serverLogin = "";
        if (meta.online) ReadServer(app, meta);  // ONLINE

        bool fv;
        sessionId = Db::BeginSession(meta, Time::Stamp, stored, hist, fv);
        if (sessionId < 0) {
            nextEnterTry = now + 30000;
            return false;
        }
        firstVisit = fv;
        mapNameUi = Fmt::Name(meta.name);
        sess.Clear();
        best = stored.bestMs;
        if (hist.firstFinishMs > 0) hist.firstFinishDate = Time::FormatString("%Y-%m-%d", hist.firstFinishAt);
        timers.Begin(now);
        sampler.Reset();
        tracker.Reset();
        tracker.online = meta.online;
        source.OnMapEnter();
        nextUidCheck = now + 1000;
        lastDiskSave = now;
        writtenWall = -1;
        writtenActive = -1;
        active = true;
        token++;
        Overlay::Invalidate();
        startnew(PbLookupCoro);
        StatsWindow::OnMapChanged();
        if (S_Debug) trace("[Stats++] map enter " + meta.uid + " session=" + sessionId + " firstVisit=" + firstVisit + " online=" + meta.online + " mode=" + meta.gameMode + " server=" + meta.serverName);
        return true;
    }

    void Leave(uint64 now) {
        if (!active) return;
        if (tracker.runActive) tracker.EndRun(END_LEAVE, sampler, now);
        WriteSession(now);
        Db::Checkpoint();
        active = false;
        token++;
        StatsWindow::OnMapChanged();
        if (S_Debug) trace("[Stats++] map leave " + meta.uid);
    }

    void WriteSession(uint64 now) {
        int64 wall = timers.WallMs(now);
        if (wall == writtenWall && timers.activeMs == writtenActive) return;
        int64 t0 = S_PerfMonitor ? Perf::Now() : int64(0);
        bool ok = Db::UpdateSession(sessionId, wall, timers.activeMs, Time::Stamp);
        if (S_PerfMonitor) Perf::sessionSave.Add(Perf::Now() - t0);
        if (ok) {
            writtenWall = wall;
            writtenActive = timers.activeMs;
        }
    }

    void OnRunEnded(RunTracker@ r) {
        if (r.endReason == END_FINISH) {
            sess.finishes++;
            r.isPb = r.finishMs != NULL_INT && (best < 0 || int64(r.finishMs) < best);
            if (r.isPb) best = r.finishMs;
            if (r.finishMs != NULL_INT && (sess.bestMs < 0 || int64(r.finishMs) < sess.bestMs)) sess.bestMs = r.finishMs;
        } else if (r.endReason == END_RESET) {
            sess.resets++;
        }
        sess.runs++;
        sess.raceMs += r.durationMs;

        uint64 now = Time::Now;
        int64 wall = timers.WallMs(now);
        int cpl = snap.available ? int(snap.cpsPerLap) : 0;
        int laps = snap.available ? int(snap.laps) : 0;
        int64 t0 = S_PerfMonitor ? Perf::Now() : int64(0);
        bool withPath = hist.PathBeats(r);
        bool pathWritten = false;
        int64 runId = Db::WriteRun(sessionId, meta.uid, r, wall, timers.activeMs, Time::Stamp, cpl, laps, withPath, pathWritten);
        if (S_PerfMonitor) Perf::runWrite.Add(Perf::Now() - t0);
        if (runId >= 0) {
            writtenWall = wall;
            writtenActive = timers.activeMs;
        }
        if (pathWritten) hist.SetPath(r);
        hist.AddFinishDistance(r);  // after the path decision: the next run's step uses it

        if (r.endReason == END_FINISH && r.finishMs != NULL_INT) {
            hist.finCount++;
            hist.finSum += r.finishMs;
            hist.lastFinishMs = r.finishMs;
            if (r.noRespawnMs != NULL_INT && (hist.bestNoRespMs < 0 || int64(r.noRespawnMs) < hist.bestNoRespMs)) hist.bestNoRespMs = r.noRespawnMs;
            if (hist.firstFinishMs < 0) {
                hist.firstFinishMs = r.finishMs;
                hist.firstFinishAt = r.endedAt;
                hist.firstFinishDate = Time::FormatString("%Y-%m-%d", r.endedAt);
            }
            if (runId >= 0 && Ranks::ShouldFetch(r.isPb)) Ranks::Request(runId, meta.uid, r.finishMs);
        }
        if (runId >= 0) StatsWindow::OnDataWritten(meta.uid);
    }

    void OnGamePb(int64 pb) {
        if (best < 0 || pb < best) best = pb;
    }

    void OnRankResult(RankResult@ res) {
        StatsWindow::OnDataWritten(res.mapUid);
        if (!active || res.mapUid != meta.uid) return;
        int64 sc = res.score != NULL_INT ? res.score : res.requestedScore;
        for (uint i = 0; i < NB_ZONES && i < res.positions.Length; i++) {
            hist.zonePos[i] = res.positions[i];
            hist.zoneScore[i] = sc;
        }
        hist.rankNonce++;
    }

    // Race time shown live: stored + session + the active run's current race time.
    int64 LiveRaceMs() {
        int64 v = stored.raceMs + sess.raceMs;
        if (tracker.runActive && tracker.lastRaceTime > 0) v += tracker.lastRaceTime;
        return v;
    }
}

MapSession g_map;

// Game PB via ScoreMgr (Grinding Stats pattern); -1 if not available.
int64 ReadGamePb(const string &in uid) {
    auto app = GetApp();
    auto net = app.Network;
    if (net is null) return -1;
    auto mapp = net.ClientManiaAppPlayground;
    if (mapp is null) return -1;
    auto userMgr = mapp.UserMgr;
    auto scoreMgr = mapp.ScoreMgr;
    if (userMgr is null || scoreMgr is null) return -1;
    MwId userId;
    if (userMgr.Users.Length > 0) {
        userId = userMgr.Users[0].Id;
    } else {
        userId.Value = uint(-1);
    }
    uint t = scoreMgr.Map_GetRecord_v2(userId, uid, "PersonalBest", "", "TimeAttack", "");
    if (t == 0 || t == uint(-1)) return -1;
    return int64(t);
}

// Started on map enter; the PB may not be ready at load, so retry a few times.
void PbLookupCoro() {
    uint token = g_map.token;
    string uid = g_map.meta.uid;
    bool firstVisit = g_map.firstVisit;
    for (int i = 0; i < 10; i++) {
        if (i > 0) sleep(1000);
        if (!g_map.active || g_map.token != token) return;
        int64 pb = -1;
        try {
            pb = ReadGamePb(uid);
        } catch {
            if (S_Debug) trace("[Stats++] PB lookup failed: " + getExceptionInfo());
        }
        if (pb > 0) {
            if (S_Debug) trace("[Stats++] game PB " + pb + " (attempt " + (i + 1) + ")");
            g_map.OnGamePb(pb);
            if (firstVisit) Db::SetFirstSeenPb(uid, pb);
            return;
        }
    }
    if (S_Debug) trace("[Stats++] no game PB found for " + uid);
}
