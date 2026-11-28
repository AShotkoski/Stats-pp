const int EV_CP = 0;
const int EV_RESPAWN = 1;
const int EV_FINISH = 2;

const int END_FINISH = 0;
const int END_RESET = 1;
const int END_LEAVE = 2;

const uint MAX_EVENTS = 4096;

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
    PathBuf@ path = PathBuf();
    bool pathFromStart = false; // false for a run adopted with its clock already running (path starts mid-map)
    bool pathOn = false;        // this run records a path: recording on and the track length known at BeginRun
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
        path.Clear();
        pathOn = false;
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
        // driven line: step = track length / points per track, fixed for the run (settings apply per run)
        float len = g_map.hist.TrackLength();
        pathOn = S_RecordPath && len > 0;
        if (pathOn) {
            int ppt = Math::Clamp(S_PathPoints, 50, 2000);
            int extra = Math::Clamp(S_PathExtra, 0, 2000);
            path.Begin(Math::Max(len / float(ppt), PATH_MIN_STEP), uint(ppt + extra));
        } else {
            path.Clear();
        }
        pathFromStart = true;
        if (S_Debug) trace("[Stats++] run begin, UISequence=" + DebugUISequence());
    }

    // Per frame, O(1): driving time counted this frame and metres moved.
    void AddFrame(int64 activeDelta, float moved) {
        if (!runActive) return;
        runActiveMs += activeDelta;
        distance += moved;
    }

    // Per frame, O(1), after Step. Points are stored only while the run's clock runs: the new StartTime
    // can arrive before the teleport back to the start, so the countdown frames would otherwise store
    // the previous run's last position as the first point. No track length or recording off at BeginRun:
    // one test. Recording switched off mid-run: that run is never stored (BeginRun sets pathFromStart again).
    void FeedPath(VehicleSampler@ vs) {
        if (!pathOn) return;
        if (!S_RecordPath) {
            pathFromStart = false;
            return;
        }
        path.Feed(vs, runActive && lastRaceTime > 0);
    }

    // playing: the terminal's UI sequence is Playing. SOLO: a run only begins while it is (the game sets
    // a new StartTime on the end-of-race screen); the start stays pending until then.
    void Step(RaceSnapshot@ s, IRaceSource@ src, VehicleSampler@ vs, uint64 now, bool playing) {
        if (!adopted) {
            // First frame on the map: adopt state, no events for what already happened.
            adopted = true;
            trackedStart = s.startTime;
            trackedCp = s.cpCount;
            trackedResp = s.nbRespawns;
            lastRaceTime = s.raceTime;
            if (s.racing && !s.isFinished && (online || playing)) {
                BeginRun();
                pathFromStart = s.raceTime <= 0;
            } else if (!s.isFinished) pendingStart = true;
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

    // No-respawn time of the buffered run (same rule as MLFeed's TimeLostToRespawns; the migration v6
    // SQL computes the same from the stored events):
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
            path.AddFinal(vs);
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
