const int EV_CP = 0;
const int EV_RESPAWN = 1;
const int EV_FINISH = 2;

const int END_FINISH = 0;
const int END_RESET = 1;
const int END_LEAVE = 2;

const uint MAX_EVENTS = 4096;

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

// Finish history of the current map, all-time including this session.
class MapHistory {
    int64 finCount = 0;
    int64 finSum = 0;
    int64 firstFinishMs = -1;
    int64 firstFinishAt = 0;
    string firstFinishDate;
    int64 lastFinishMs = -1;
    int64 bestNoRespMs = -1;    // best no-respawn time (-1 = none)

    void Clear() {
        finCount = 0; finSum = 0;
        firstFinishMs = -1; firstFinishAt = 0; firstFinishDate = "";
        lastFinishMs = -1;
        bestNoRespMs = -1;
    }

    int64 AvgFinishMs() { return finCount > 0 ? finSum / finCount : int64(-1); }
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
    Telemetry@ source = Telemetry();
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
        meta.online = app.PlaygroundScript is null;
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
        if (S_Debug) trace("[Stats++] map leave " + meta.uid);
    }

    void WriteSession(uint64 now) {
        int64 wall = timers.WallMs(now);
        if (wall == writtenWall && timers.activeMs == writtenActive) return;
        if (Db::UpdateSession(sessionId, wall, timers.activeMs, Time::Stamp)) {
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
        int64 runId = Db::WriteRun(sessionId, meta.uid, r, wall, timers.activeMs, Time::Stamp, cpl, laps);
        if (runId >= 0) {
            writtenWall = wall;
            writtenActive = timers.activeMs;
        }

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
        }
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
            if (g_map.best < 0 || pb < g_map.best) g_map.best = pb;
            if (firstVisit) Db::SetFirstSeenPb(uid, pb);
            return;
        }
    }
    if (S_Debug) trace("[Stats++] no game PB found for " + uid);
}

// Time on map (wall, exact from the session start stamp) and driving time (Grinding Stats rules).
class Timers {
    uint64 startNow = 0;
    uint64 lastNow = 0;
    uint64 idleSince = 0;
    int64 activeMs = 0;
    // UI::CurrentActionMap() returns a new string, so it is read at most 10 times per second.
    bool notVehicleMap = false;
    uint64 nextActionMapCheck = 0;
    // terminal's UI sequence is Playing (read once per frame in IsDriving; used by the run tracker in solo)
    bool playing = false;

    void Begin(uint64 now) {
        startNow = now;
        lastNow = now;
        idleSince = 0;
        activeMs = 0;
    }

    int64 WallMs(uint64 now) { return int64(now - startNow); }

    // Returns the driving time (ms) counted this frame, so the active run can add it too.
    int64 Step(CGameCtnApp@ app, uint64 now, bool online) {
        uint64 d = now - lastNow;
        lastNow = now;
        if (d > 1000) d = 1000;  // a long hitch must not inject driving time
        if (!IsDriving(app, now, online)) return 0;
        activeMs += int64(d);
        return int64(d);
    }

    // Same conditions as Grinding Stats' Timer::isRunning (TMNEXT); the pause check is solo only.
    bool IsDriving(CGameCtnApp@ app, uint64 now, bool online) {
        playing = false;
        auto pg = app.CurrentPlayground;
        if (pg is null || pg.GameTerminals.Length == 0) return false;
        auto terminal = pg.GameTerminals[0];
        if (terminal is null) return false;
        playing = terminal.UISequence_Current == CGamePlaygroundUIConfig::EUISequence::Playing;
        auto net = app.Network;
        if (net is null) return false;
        auto api = net.PlaygroundClientScriptAPI;
        if (api is null) return false;
        auto player = cast<CSmPlayer>(terminal.GUIPlayer);
        if (player is null) return false;
        auto script = cast<CSmScriptPlayer>(player.ScriptAPI);
        if (script is null) return false;

        bool paused = false;
        if (!online) {
            if (now >= nextActionMapCheck) {
                nextActionMapCheck = now + 100;
                notVehicleMap = UI::CurrentActionMap() != "Vehicle";
            }
            paused = api.IsInGameMenuDisplayed || notVehicleMap || !playing;  // e.g. the end-of-race screen
        }
        bool countdown = api.GameTime - script.StartTime < 0;
        bool spectating = api.IsSpectator;
        bool focused = app.InputPort !is null && app.InputPort.IsFocused;

        bool idle = false;
        if (Math::Abs(script.Speed) < S_IdleSpeed) {
            if (idleSince == 0) idleSince = now;
            if (now - idleSince > uint64(S_IdleDelay) * 1000) idle = true;
        } else {
            idleSince = 0;
        }
        return !idle && !paused && !countdown && !spectating && focused;
    }
}

// Keeps last frame's vehicle sample and the last sample taken right before a teleport
// (respawn / reset), since MLFeed reports those after the car has already moved.
class VehicleSampler {
    bool prevValid = false;
    vec3 prevPos;
    float prevSpeed = 0;        // km/h, |WorldVel|
    float prevFront = 0;        // km/h, FrontSpeed
    uint64 prevAt = 0;

    bool tpValid = false;
    vec3 tpPos;
    float tpSpeed = 0;
    uint64 tpAt = 0;

    float lastNonZeroSpeed = 0;
    float lastNonZeroFront = 0;
    float lastMove = 0;         // metres moved since the previous frame; 0 on teleports and gaps

    // Output of Pick()
    bool pickValid = false;
    vec3 pickPos;
    float pickSpeed = 0;

    void Reset() {
        prevValid = false;
        tpValid = false;
        pickValid = false;
        lastMove = 0;
        lastNonZeroSpeed = 0;
        lastNonZeroFront = 0;
    }

    void Sample(uint64 now) {
        auto vis = VehicleState::ViewingPlayerState();
        lastMove = 0;
        if (vis is null) {
            if (prevValid) MarkTeleport(now);
            prevValid = false;
            return;
        }
        vec3 pos = vis.Position;
        float speed = vis.WorldVel.Length() * 3.6f;
        float front = vis.FrontSpeed * 3.6f;
        if (prevValid) {
            float dt = float(now - prevAt) * 0.001f;
            float maxMove = (prevSpeed / 3.6f) * dt * 3.0f + 2.0f;
            float moved = Math::Distance(pos, prevPos);
            if (moved > maxMove) MarkTeleport(now);
            else lastMove = moved;
        }
        prevValid = true;
        prevPos = pos;
        prevSpeed = speed;
        prevFront = front;
        prevAt = now;
        if (speed != 0) lastNonZeroSpeed = speed;
        if (front != 0) lastNonZeroFront = front;
    }

    void MarkTeleport(uint64 now) {
        tpValid = true;
        tpPos = prevPos;
        tpSpeed = prevSpeed;
        tpAt = now;
    }

    // Position/speed to attribute to a respawn, reset or leave.
    void Pick(uint64 now) {
        if (tpValid && now - tpAt < 1000) {
            pickValid = true;
            pickPos = tpPos;
            pickSpeed = tpSpeed;
        } else if (prevValid) {
            pickValid = true;
            pickPos = prevPos;
            pickSpeed = prevSpeed;
        } else {
            pickValid = false;
        }
    }

    // Speeds at a CP, with Split Speeds' fix for a speed reading exactly 0.
    float CpSpeed() { return (prevValid && prevSpeed != 0) ? prevSpeed : lastNonZeroSpeed; }
    float CpFront() { return (prevValid && prevFront != 0) ? prevFront : lastNonZeroFront; }
}

// Preallocated event buffer for one run (struct of arrays, never reallocated).
class EventBuf {
    uint count = 0;
    uint overflow = 0;
    array<int> kind;
    array<int> cp;
    array<int> lap;
    array<int> raceMs;
    array<float> speed;
    array<float> front;
    array<float> x;
    array<float> y;
    array<float> z;

    EventBuf() {
        kind.Resize(MAX_EVENTS); cp.Resize(MAX_EVENTS); lap.Resize(MAX_EVENTS); raceMs.Resize(MAX_EVENTS);
        speed.Resize(MAX_EVENTS); front.Resize(MAX_EVENTS);
        x.Resize(MAX_EVENTS); y.Resize(MAX_EVENTS); z.Resize(MAX_EVENTS);
    }

    void Clear() { count = 0; overflow = 0; }

    void Add(int t, int c, int l, int r, float s, float fs, float px, float py, float pz) {
        if (count >= MAX_EVENTS) { overflow++; return; }
        kind[count] = t; cp[count] = c; lap[count] = l; raceMs[count] = r;
        speed[count] = s; front[count] = fs;
        x[count] = px; y[count] = py; z[count] = pz;
        count++;
    }
}

// Run state machine: turns MLFeed counter changes into buffered events; hands the
// finished run to g_map.OnRunEnded (which writes it).
class RunTracker {
    bool adopted = false;
    bool runActive = false;
    bool pendingStart = false;  // adopted before the first run was spawned
    uint trackedStart = 0;
    int trackedCp = 0;
    uint trackedResp = 0;
    int lastRaceTime = 0;   // previous frame's race time of the active run

    // Current / just-ended run
    int64 startedAt = 0;
    int64 endedAt = 0;
    int maxCp = 0;
    int respawns = 0;
    int endReason = END_RESET;
    int durationMs = 0;
    int finishMs = NULL_INT;
    int noRespawnMs = NULL_INT; // finish minus the time lost to respawns (see NoRespawnMs)
    bool isPb = false;
    bool hasEnd = false;
    float endX = 0;
    float endY = 0;
    float endZ = 0;
    float endSpeed = 0;
    int64 runActiveMs = 0;      // driving time (Grinding Stats rules) while this run was active
    float distance = 0;         // metres driven, teleports excluded
    EventBuf@ ev = EventBuf();
    // NoRespawnMs scratch, per CP index; grown only when a run has more CPs than any before
    array<int> nrSplit;
    array<int> nrResp;
    array<bool> nrHas;

    bool online = false;        // set on map enter; enables the ONLINE rules below

    void Reset() {
        adopted = false;
        runActive = false;
        pendingStart = false;
        ev.Clear();
    }

    void BeginRun() {
        runActive = true;
        pendingStart = false;
        startedAt = Time::Stamp;
        maxCp = 0;
        respawns = 0;
        finishMs = NULL_INT;
        noRespawnMs = NULL_INT;
        isPb = false;
        hasEnd = false;
        runActiveMs = 0;
        distance = 0;
        ev.Clear();
        if (S_Debug) trace("[Stats++] run begin, UISequence=" + DebugUISequence());
    }

    // Per frame, O(1): driving time counted this frame and metres moved.
    void AddFrame(int64 activeDelta, float moved) {
        if (!runActive) return;
        runActiveMs += activeDelta;
        distance += moved;
    }

    // playing: the terminal's UI sequence is Playing. SOLO: a run only begins while it is (the game sets
    // a new StartTime on the end-of-race screen); the start stays pending until then.
    void Step(RaceSnapshot@ s, Telemetry@ src, VehicleSampler@ vs, uint64 now, bool playing) {
        if (!adopted) {
            // First frame on the map: adopt state, no events for what already happened.
            adopted = true;
            trackedStart = s.startTime;
            trackedCp = s.cpCount;
            trackedResp = s.nbRespawns;
            lastRaceTime = s.raceTime;
            if (s.racing && !s.isFinished && (online || playing)) BeginRun();
            else if (!s.isFinished) pendingStart = true;
            return;
        }

        if (pendingStart && !runActive && s.startTime == trackedStart) {
            if (!s.racing || s.isFinished) return;
            if (online && s.warmup) return;  // ONLINE: no runs during warm-up
            if (!online && !playing) return;  // SOLO: wait for Playing
            if (S_Debug) trace("[Stats++] pending run start: StartTime=" + s.startTime + ", cp=" + s.cpCount + ", resp=" + s.nbRespawns);
            trackedStart = s.startTime;
            trackedCp = s.cpCount;
            trackedResp = s.nbRespawns;
            lastRaceTime = s.raceTime;
            BeginRun();
            return;
        }

        if (s.startTime != trackedStart) {
            if (!s.racing) return;  // wait until the new run is actually spawned
            if (S_Debug) trace("[Stats++] run start: StartTime " + trackedStart + " -> " + s.startTime + ", cp=" + s.cpCount + ", resp=" + s.nbRespawns + ", lastRaceTime=" + lastRaceTime);
            if (runActive) EndRun(END_RESET, vs, now);
            trackedStart = s.startTime;
            trackedCp = s.cpCount;
            trackedResp = s.nbRespawns;
            lastRaceTime = s.raceTime;
            if (online && s.warmup) return;  // ONLINE: no runs during warm-up
            if (!online && !playing) {
                // SOLO: new StartTime outside Playing (end-of-race screen): begin once Playing
                pendingStart = true;
                if (S_Debug) trace("[Stats++] start pending, UISequence=" + DebugUISequence());
                return;
            }
            BeginRun();
            return;
        }

        // Counters going backwards (map restart etc.): resync silently.
        if (s.cpCount < trackedCp) {
            if (S_Debug) trace("[Stats++] cp count went back " + trackedCp + " -> " + s.cpCount);
            trackedCp = s.cpCount;
        }
        if (s.nbRespawns < trackedResp) {
            if (S_Debug) trace("[Stats++] respawn count went back " + trackedResp + " -> " + s.nbRespawns);
            trackedResp = s.nbRespawns;
        }

        if (!runActive) {
            trackedCp = s.cpCount;
            trackedResp = s.nbRespawns;
            return;
        }
        lastRaceTime = s.raceTime;

        while (trackedCp < s.cpCount) {
            trackedCp++;
            if (trackedCp > maxCp) maxCp = trackedCp;
            int t = trackedCp == s.cpCount ? s.lastCpTime : src.CpTime(uint(trackedCp));
            int lap = s.cpsPerLap > 0 ? (trackedCp - 1) / int(s.cpsPerLap + 1) + 1 : NULL_INT;
            bool fin = uint(trackedCp) == s.cpsToFinish;
            if (S_Debug) trace("[Stats++] " + (fin ? "finish" : "cp") + " idx=" + trackedCp + " t=" + t + " lap=" + lap + " CpCount=" + s.cpCount + " CPsToFinish=" + s.cpsToFinish + " IsFinished=" + s.isFinished + " CurrentLap=" + s.currentLap + " speed=" + vs.CpSpeed());
            if (fin) {
                if (vs.prevValid) ev.Add(EV_FINISH, trackedCp, lap, t, vs.CpSpeed(), vs.CpFront(), vs.prevPos.x, vs.prevPos.y, vs.prevPos.z);
                else ev.Add(EV_FINISH, trackedCp, lap, t, vs.CpSpeed(), vs.CpFront(), NULL_REAL, NULL_REAL, NULL_REAL);
                finishMs = t;
                noRespawnMs = NoRespawnMs();
                if (S_Debug) trace("[Stats++] no-respawn " + noRespawnMs + " (finish " + finishMs + "); MLFeed: " + src.DebugNoRespawn());
                trackedCp = s.cpCount;
                trackedResp = s.nbRespawns;
                EndRun(END_FINISH, vs, now);
                return;
            }
            if (vs.prevValid) ev.Add(EV_CP, trackedCp, lap, t, vs.CpSpeed(), vs.CpFront(), vs.prevPos.x, vs.prevPos.y, vs.prevPos.z);
            else ev.Add(EV_CP, trackedCp, lap, t, vs.CpSpeed(), vs.CpFront(), NULL_REAL, NULL_REAL, NULL_REAL);
        }

        if (s.nbRespawns > trackedResp) {
            int n = int(s.nbRespawns - trackedResp);
            trackedResp = s.nbRespawns;
            respawns += n;
            g_map.sess.respawns += n;
            vs.Pick(now);
            if (S_Debug) trace("[Stats++] respawn n=" + n + " NbRespawnsRequested=" + s.nbRespawns + " LastRespawnCheckpoint=" + s.lastRespawnCp + " LastRespawnRaceTime=" + s.lastRespawnRaceTime + " raceTime=" + s.raceTime + " StartTime=" + s.startTime + " sampleValid=" + vs.pickValid);
            if (vs.pickValid) {
                ev.Add(EV_RESPAWN, int(s.lastRespawnCp), NULL_INT, int(s.lastRespawnRaceTime), vs.pickSpeed, NULL_REAL, vs.pickPos.x, vs.pickPos.y, vs.pickPos.z);
            } else {
                ev.Add(EV_RESPAWN, int(s.lastRespawnCp), NULL_INT, int(s.lastRespawnRaceTime), NULL_REAL, NULL_REAL, NULL_REAL, NULL_REAL, NULL_REAL);
            }
        }

        // ONLINE: eliminated, gave up in rounds or went spectator: the run ends at its last race time.
        // Checked after this frame's CPs, so a finish reported in the same frame still counts.
        if (online && runActive && !s.racing) {
            if (S_Debug) trace("[Stats++] online: player stopped racing, ending run as reset");
            EndRun(END_RESET, vs, now);
        }
    }

    // No-respawn time of the buffered run (same rule as MLFeed's TimeLostToRespawns):
    //   finish - SUM over CPs c with a respawn of ( (c >= 1 ? 1000 : 0) + max(0, R_c - T_c) )
    //   R_c = largest race time of a respawn at c, T_c = split of the last 'cp' event of c (0 for c = 0).
    // NULL_INT when the finish time or a needed split is unknown. Runs once, on the finish frame.
    int NoRespawnMs() {
        if (finishMs == NULL_INT) return NULL_INT;
        int n = 0;
        for (uint i = 0; i < ev.count; i++) {
            if (ev.cp[i] != NULL_INT && ev.cp[i] > n) n = ev.cp[i];
        }
        uint len = uint(n + 1);
        if (nrSplit.Length < len) {
            nrSplit.Resize(len);
            nrResp.Resize(len);
            nrHas.Resize(len);
        }
        for (uint c = 0; c < len; c++) {
            nrSplit[c] = NULL_INT;
            nrResp[c] = NULL_INT;
            nrHas[c] = false;
        }
        nrSplit[0] = 0;
        for (uint i = 0; i < ev.count; i++) {
            int c = ev.cp[i];
            if (c == NULL_INT || c < 0) continue;
            if (ev.kind[i] == EV_CP) {
                if (c > 0) nrSplit[uint(c)] = ev.raceMs[i];
            } else if (ev.kind[i] == EV_RESPAWN) {
                nrHas[uint(c)] = true;
                int r = ev.raceMs[i];
                if (r != NULL_INT && (nrResp[uint(c)] == NULL_INT || r > nrResp[uint(c)])) nrResp[uint(c)] = r;
            }
        }
        int lost = 0;
        for (uint c = 0; c < len; c++) {
            if (!nrHas[c]) continue;
            if (nrResp[c] == NULL_INT || nrSplit[c] == NULL_INT) return NULL_INT;
            lost += (c >= 1 ? 1000 : 0) + Math::Max(0, nrResp[c] - nrSplit[c]);
        }
        return finishMs - lost;
    }

    // Ends the active run (finish / reset / leave) and hands it over for writing.
    void EndRun(int reason, VehicleSampler@ vs, uint64 now) {
        if (!runActive) return;
        runActive = false;
        // Not a run: left the map without passing a CP and without the clock running or the car moving.
        if (reason == END_LEAVE && ev.count == 0 && maxCp == 0 && (lastRaceTime <= 0 || distance < 20.0f)) {
            if (S_Debug) trace("[Stats++] dropping idle leave run: raceTime=" + lastRaceTime + " distance=" + distance);
            ev.Clear();
            return;
        }
        endReason = reason;
        endedAt = Time::Stamp;
        if (reason == END_FINISH) {
            durationMs = finishMs == NULL_INT ? Math::Max(0, lastRaceTime) : finishMs;
            hasEnd = false;
        } else {
            // idle reset/leave (under 20 m driven): kept, but adds no race time
            durationMs = distance < 20.0f ? 0 : Math::Max(0, lastRaceTime);
            vs.Pick(now);
            hasEnd = vs.pickValid;
            if (hasEnd) {
                endX = vs.pickPos.x; endY = vs.pickPos.y; endZ = vs.pickPos.z;
                endSpeed = vs.pickSpeed;
            }
        }
        if (S_Debug) trace("[Stats++] run end reason=" + reason + " duration=" + durationMs + " maxCp=" + maxCp + " respawns=" + respawns + " events=" + ev.count + " active=" + runActiveMs + " distance=" + distance + " UISequence=" + DebugUISequence());
        g_map.OnRunEnded(this);
        ev.Clear();
    }
}

// Debug logging only: the terminal's UI sequence (see CGamePlaygroundUIConfig::EUISequence).
int DebugUISequence() {
    auto pg = GetApp().CurrentPlayground;
    if (pg is null || pg.GameTerminals.Length == 0) return -1;
    auto terminal = pg.GameTerminals[0];
    if (terminal is null) return -1;
    return int(terminal.UISequence_Current);
}
