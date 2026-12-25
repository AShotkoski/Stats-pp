const int EV_CP = 0;
const int EV_RESPAWN = 1;
const int EV_FINISH = 2;

const int END_FINISH = 0;
const int END_RESET = 1;
const int END_LEAVE = 2;

const uint MAX_EVENTS = 4096;

// ----------------------------------------
// Map sessions
// ----------------------------------------

// Solo maps have a local PlaygroundScript.
bool ShouldTrack(CGameCtnApp@ app)
{
    if (app.Editor !is null)
        return false;
    if (app.PlaygroundScript !is null)
        return true;
    return S_TrackOnline;
}

bool PlaygroundReady(CGameCtnApp@ app)
{
    auto playground = app.CurrentPlayground;
    if (playground is null || playground.GameTerminals.Length == 0)
        return false;
    auto terminal = playground.GameTerminals[0];
    return terminal !is null && terminal.UISequence_Current != CGamePlaygroundUIConfig::EUISequence::None;
}

uint MedalTime(uint timeMs)
{
    return timeMs == uint(-1) ? 0 : timeMs;
}

void ReadServer(CGameCtnApp@ app, MapMeta@ map)
{
    auto network = app.Network;
    if (network is null)
        return;
    auto serverInfo = cast<CGameCtnNetServerInfo>(network.ServerInfo);
    if (serverInfo is null)
        return;
    map.serverName = string(serverInfo.ServerName);
    map.serverLogin = serverInfo.ServerLogin;
}

// Returns the script name, like "TM_TimeAttack_Online", or an empty string.
string ReadGameMode(CGameCtnApp@ app)
{
    auto network = app.Network;
    if (network is null)
        return "";
    auto serverInfo = cast<CTrackManiaNetworkServerInfo>(network.ServerInfo);
    if (serverInfo is null)
        return "";
    return string(serverInfo.CurGameModeStr);
}

class Totals
{
    int64 wallMs = 0;
    int64 activeMs = 0;
    int64 raceMs = 0;
    int64 runs = 0;
    int64 finishes = 0;
    int64 resets = 0;
    int64 respawns = 0;
    int64 bestMs = -1;

    void Clear()
    {
        wallMs = 0;
        activeMs = 0;
        raceMs = 0;
        runs = 0;
        finishes = 0;
        resets = 0;
        respawns = 0;
        bestMs = -1;
    }
}

// Includes finishes from earlier visits to this map.
class MapHistory
{
    int64 finCount = 0;
    int64 finSum = 0;
    int64 firstFinishMs = -1;
    int64 firstFinishAt = 0;
    string firstFinishDate;
    int64 lastFinishMs = -1;
    int64 bestNoRespMs = -1;    // -1 until the first known no-respawn time

    void Clear()
    {
        finCount = 0;
        finSum = 0;
        firstFinishMs = -1;
        firstFinishAt = 0;
        firstFinishDate = "";
        lastFinishMs = -1;
        bestNoRespMs = -1;
    }

    void RecordFinish(RunTracker@ run)
    {
        finCount++;
        finSum += run.finishMs;
        lastFinishMs = run.finishMs;

        if (run.noRespawnMs != NULL_INT && (bestNoRespMs < 0 || int64(run.noRespawnMs) < bestNoRespMs))
            bestNoRespMs = run.noRespawnMs;

        if (firstFinishMs < 0) {
            firstFinishMs = run.finishMs;
            firstFinishAt = run.endedAt;
            firstFinishDate = Time::FormatString("%Y-%m-%d", run.endedAt);
        }
    }

    int64 AvgFinishMs()
    {
        return finCount > 0 ? finSum / finCount : int64(-1);
    }
}

class MapMeta
{
    string uid;
    string name;
    string author;
    uint authorTime = 0;
    uint goldTime = 0;
    uint silverTime = 0;
    uint bronzeTime = 0;
    bool online = false;
    string gameMode;
    string serverName;
    string serverLogin;
}

class MapSession
{
    bool active = false;
    bool onlineUntracked = false;   // Online map with tracking turned off
    uint token = 0;                 // changes on every enter/leave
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

    uint64 nextEnterTry = 0;
    uint64 nextUidCheck = 0;
    uint64 lastDiskSave = 0;
    int64 writtenWall = -1;
    int64 writtenActive = -1;

    void Update()
    {
        uint64 now = Time::Now;
        auto app = GetApp();
        bool present = S_Enabled && Db::ok && app.RootMap !is null
            && app.CurrentPlayground !is null && app.Editor is null
            && (active || PlaygroundReady(app));
        bool track = present && ShouldTrack(app);
        onlineUntracked = present && !track;

        if (active) {
            if (!track) {
                Leave(now);
                return;
            }
            if (now >= nextUidCheck) {
                // RootMap can stay valid across a map switch.
                nextUidCheck = now + 1500;
                auto mapInfo = app.RootMap.MapInfo;
                if (mapInfo is null || mapInfo.MapUid != meta.uid) {
                    Leave(now);
                    return;
                }
            }
        } else {
            if (!track || now < nextEnterTry)
                return;
            if (!Enter(app, now))
                return;
        }

        int64 activeDelta = timers.Step(app, now, meta.online);
        sampler.Sample(now);
        tracker.AddFrame(activeDelta, sampler.lastMove);
        const MLFeed::HookRaceStatsEventsBase_V4@ raceData = MLFeed::GetRaceData_V4();
        const MLFeed::PlayerCpInfo_V4@ player = source.LocalPlayer(raceData, now);
        if (player !is null)
            tracker.Step(raceData, player, sampler, now, timers.playing);

        if (S_DiskSaveSec > 0 && now - lastDiskSave >= uint64(S_DiskSaveSec) * 1000) {
            lastDiskSave = now;
            WriteSession(now);
        }
    }

    bool ReadMapInfo(CGameCtnApp@ app)
    {
        auto map = app.RootMap;
        auto mapInfo = map.MapInfo;
        if (mapInfo is null)
            return false;
        meta.uid = mapInfo.MapUid;
        if (meta.uid.Length == 0)
            return false;

        meta.name = string(map.MapName);
        meta.author = string(mapInfo.AuthorNickName);
        meta.authorTime = MedalTime(map.TMObjective_AuthorTime);
        meta.goldTime = MedalTime(map.TMObjective_GoldTime);
        meta.silverTime = MedalTime(map.TMObjective_SilverTime);
        meta.bronzeTime = MedalTime(map.TMObjective_BronzeTime);
        meta.online = app.PlaygroundScript is null;
        meta.gameMode = ReadGameMode(app);
        meta.serverName = "";
        meta.serverLogin = "";

        if (meta.online)
            ReadServer(app, meta);
        return true;
    }

    bool Enter(CGameCtnApp@ app, uint64 now)
    {
        nextEnterTry = now + 250;
        if (!ReadMapInfo(app))
            return false;

        bool isFirstVisit;
        sessionId = Db::BeginSession(meta, Time::Stamp, stored, hist, isFirstVisit);

        if (sessionId < 0) {
            nextEnterTry = now + 30000;
            return false;
        }
        firstVisit = isFirstVisit;

        mapNameUi = Fmt::Name(meta.name);
        sess.Clear();
        best = stored.bestMs;
        if (hist.firstFinishMs > 0)
            hist.firstFinishDate = Time::FormatString("%Y-%m-%d", hist.firstFinishAt);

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
        Overview::MarkDirty();

        startnew(PbLookupCoro);
        DebugLog("map enter " + meta.uid + ", session " + sessionId + (meta.online ? ", online" : ", solo"));
        return true;
    }

    void Leave(uint64 now)
    {
        if (!active)
            return;
        if (tracker.runActive)
            tracker.EndRun(END_LEAVE, sampler, now);
        WriteSession(now);
        Db::Checkpoint();
        active = false;
        token++;
        Overview::OnMapLeave();
        DebugLog("map leave " + meta.uid);
    }

    void WriteSession(uint64 now)
    {
        int64 wall = timers.WallMs(now);
        if (wall == writtenWall && timers.activeMs == writtenActive)
            return;
        if (Db::UpdateSession(sessionId, wall, timers.activeMs, Time::Stamp)) {
            writtenWall = wall;
            writtenActive = timers.activeMs;
        }
    }

    void OnRunEnded(RunTracker@ run)
    {
        if (run.endReason == END_FINISH) {
            sess.finishes++;
            run.isPb = run.finishMs != NULL_INT && (best < 0 || int64(run.finishMs) < best);
            if (run.isPb)
                best = run.finishMs;
            if (run.finishMs != NULL_INT && (sess.bestMs < 0 || int64(run.finishMs) < sess.bestMs))
                sess.bestMs = run.finishMs;
        } else if (run.endReason == END_RESET)
            sess.resets++;

        sess.runs++;
        sess.raceMs += run.durationMs;

        uint64 now = Time::Now;
        int64 wallMs = timers.WallMs(now);
        int64 runId = Db::WriteRun(sessionId, meta.uid, run, wallMs, timers.activeMs,
            Time::Stamp, int(run.cpsPerLap), int(run.laps));
        if (runId >= 0) {
            writtenWall = wallMs;
            writtenActive = timers.activeMs;
        }

        if (run.endReason == END_FINISH && run.finishMs != NULL_INT)
            hist.RecordFinish(run);
        Overview::MarkDirty();
    }

    int64 LiveRaceMs()
    {
        int64 raceTimeMs = stored.raceMs + sess.raceMs;
        if (tracker.runActive && tracker.lastRaceTime > 0)
            raceTimeMs += tracker.lastRaceTime;
        return raceTimeMs;
    }
}

MapSession g_map;

// ----------------------------------------
// Personal best lookup
// ----------------------------------------

int64 ReadGamePb(const string &in uid)
{
    auto app = GetApp();
    auto network = app.Network;
    if (network is null)
        return -1;
    auto playgroundApp = network.ClientManiaAppPlayground;
    if (playgroundApp is null)
        return -1;
    auto userMgr = playgroundApp.UserMgr;
    auto scoreMgr = playgroundApp.ScoreMgr;
    if (userMgr is null || scoreMgr is null)
        return -1;

    if (userMgr.Users.Length == 0)
        return -1;
    MwId userId = userMgr.Users[0].Id;

    uint recordTimeMs = scoreMgr.Map_GetRecord_v2(userId, uid, "PersonalBest", "", "TimeAttack", "");
    if (recordTimeMs == 0 || recordTimeMs == uint(-1))
        return -1;
    return int64(recordTimeMs);
}

// ScoreMgr can take a few seconds to return the PB after a map loads.
void PbLookupCoro()
{
    uint sessionToken = g_map.token;
    string uid = g_map.meta.uid;
    bool firstVisit = g_map.firstVisit;

    for (int attempt = 0; attempt < 10; attempt++) {
        if (attempt > 0)
            sleep(1000);
        // Stop retrying if map switched during waiting period
        if (!g_map.active || g_map.token != sessionToken)
            return;

        int64 pb = -1;
        try {
            pb = ReadGamePb(uid);
        } catch {
            DebugLog("PB lookup failed: " + getExceptionInfo());
        }

        if (pb > 0) {
            if (g_map.best < 0 || pb < g_map.best)
                g_map.best = pb;
            if (firstVisit && g_map.sess.finishes == 0) {
                Db::SetFirstSeenPb(uid, pb);
                Overview::MarkDirty();
            }
            return;
        }
    }
    DebugLog("no game PB found for " + uid);
}

// ----------------------------------------
// Session timers
// ----------------------------------------

class Timers
{
    uint64 startNow = 0;
    uint64 lastNow = 0;
    uint64 idleSince = 0;
    int64 activeMs = 0;
    bool notVehicleMap = false;
    uint64 nextActionMapCheck = 0;
    bool playing = false;

    void Begin(uint64 now)
    {
        startNow = now;
        lastNow = now;
        idleSince = 0;
        activeMs = 0;
        notVehicleMap = false;
        nextActionMapCheck = 0;
        playing = false;
    }

    int64 WallMs(uint64 now)
    {
        return int64(now - startNow);
    }

    // The session and the current run both use this frame's driving time.
    int64 Step(CGameCtnApp@ app, uint64 now, bool online)
    {
        uint64 elapsedMs = now - lastNow;
        lastNow = now;
        if (elapsedMs > 1000)
            elapsedMs = 1000;  // Count at most a second of driving after a frame stall.
        if (!IsDriving(app, now, online))
            return 0;
        activeMs += int64(elapsedMs);
        return int64(elapsedMs);
    }

    // Same as the Grinding Stats driving timer. Only solo play pauses in the menu.
    bool IsDriving(CGameCtnApp@ app, uint64 now, bool online)
    {
        playing = false;
        auto playground = app.CurrentPlayground;
        if (playground is null || playground.GameTerminals.Length == 0)
            return false;
        auto terminal = playground.GameTerminals[0];
        if (terminal is null)
            return false;
        playing = terminal.UISequence_Current == CGamePlaygroundUIConfig::EUISequence::Playing;

        auto network = app.Network;
        if (network is null)
            return false;
        auto api = network.PlaygroundClientScriptAPI;
        if (api is null)
            return false;

        auto player = cast<CSmPlayer>(terminal.GUIPlayer);
        if (player is null)
            return false;
        auto script = cast<CSmScriptPlayer>(player.ScriptAPI);
        if (script is null)
            return false;

        bool paused = false;
        if (!online) {
            if (now >= nextActionMapCheck) {
                nextActionMapCheck = now + 100;
                notVehicleMap = UI::CurrentActionMap() != "Vehicle";
            }
            paused = api.IsInGameMenuDisplayed || notVehicleMap || !playing;
        }

        bool countdown = api.GameTime - script.StartTime < 0;
        bool spectating = api.IsSpectator;
        bool focused = app.InputPort !is null && app.InputPort.IsFocused;

        bool idle = false;
        if (Math::Abs(script.Speed) < S_IdleSpeed) {
            if (idleSince == 0)
                idleSince = now;
            if (now - idleSince > uint64(S_IdleDelay) * 1000)
                idle = true;
        } else
            idleSince = 0;

        return !idle && !paused && !countdown && !spectating && focused;
    }
}

// ----------------------------------------
// Vehicle samples
// ----------------------------------------

// MLFeed reports a respawn after the car has moved. Stoire the sample from before the teleport.
class VehicleSampler
{
    bool prevValid = false;
    vec3 prevPos;
    float prevSpeed = 0;        // km/h, |WorldVel|
    float prevFront = 0;        // km/h, FrontSpeed
    uint64 prevAt = 0;

    bool hasTeleportSample = false;
    vec3 preTeleportPos;
    float preTeleportSpeed = 0;
    uint64 teleportAt = 0;

    float lastNonZeroSpeed = 0;
    float lastNonZeroFront = 0;
    float lastMove = 0;         // Meters since the last frame. Zero after a teleport or a missing sample.

    bool pickValid = false;
    vec3 pickPos;
    float pickSpeed = 0;

    void Reset()
    {
        prevValid = false;
        hasTeleportSample = false;
        pickValid = false;
        lastMove = 0;
        lastNonZeroSpeed = 0;
        lastNonZeroFront = 0;
    }

    void OnRunStart()
    {
        lastNonZeroSpeed = 0;
        lastNonZeroFront = 0;
    }

    void Sample(uint64 now)
    {
        auto vehicleState = VehicleState::ViewingPlayerState();
        lastMove = 0;
        if (vehicleState is null) {
            if (prevValid)
                MarkTeleport(now);
            prevValid = false;
            return;
        }

        vec3 pos = vehicleState.Position;
        float speed = vehicleState.WorldVel.Length() * 3.6f;
        float front = vehicleState.FrontSpeed * 3.6f;

        if (prevValid) {
            float elapsedSeconds = float(now - prevAt) * 0.001f;
            // Allow for acceleration and small position jumps before counting a move as a teleport.
            float maxTravelMeters = (prevSpeed / 3.6f) * elapsedSeconds * 3.0f + 2.0f;
            float moved = Math::Distance(pos, prevPos);
            if (moved > maxTravelMeters)
                MarkTeleport(now);
            else
                lastMove = moved;
        }

        prevValid = true;
        prevPos = pos;
        prevSpeed = speed;
        prevFront = front;
        prevAt = now;

        if (speed != 0)
            lastNonZeroSpeed = speed;
        if (front != 0)
            lastNonZeroFront = front;
    }

    void MarkTeleport(uint64 now)
    {
        hasTeleportSample = true;
        preTeleportPos = prevPos;
        preTeleportSpeed = prevSpeed;
        teleportAt = now;
    }

    // Pick the pre-teleport sample when recording a respawn, reset or map exit.
    void Pick(uint64 now)
    {
        if (hasTeleportSample && now - teleportAt < 1000) {
            hasTeleportSample = false;
            pickValid = true;
            pickPos = preTeleportPos;
            pickSpeed = preTeleportSpeed;
        } else if (prevValid) {
            pickValid = true;
            pickPos = prevPos;
            pickSpeed = prevSpeed;
        } else
            pickValid = false;
    }

    // Like Split Speeds, use the last nonzero speed if the checkpoint reading is zero.
    float CpSpeed()
    {
        return (prevValid && prevSpeed != 0) ? prevSpeed : lastNonZeroSpeed;
    }

    float CpFront()
    {
        return (prevValid && prevFront != 0) ? prevFront : lastNonZeroFront;
    }
}

// ----------------------------------------
// Run events
// ----------------------------------------

// Use a single buffer for the map session since allocating dynamically would be slow
class EventBuf
{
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

    EventBuf()
    {
        kind.Resize(MAX_EVENTS);
        cp.Resize(MAX_EVENTS);
        lap.Resize(MAX_EVENTS);
        raceMs.Resize(MAX_EVENTS);

        speed.Resize(MAX_EVENTS);
        front.Resize(MAX_EVENTS);
        x.Resize(MAX_EVENTS);
        y.Resize(MAX_EVENTS);
        z.Resize(MAX_EVENTS);
    }

    void Clear()
    {
        count = 0;
        overflow = 0;
    }

    void Add(int eventType, int checkpoint, int lapNumber, int raceTimeMs,
             float speedKmh, float frontSpeedKmh, float posX, float posY, float posZ)
    {
        if (count >= MAX_EVENTS) {
            overflow++;
            return;
        }

        kind[count] = eventType;
        cp[count] = checkpoint;
        lap[count] = lapNumber;
        raceMs[count] = raceTimeMs;

        speed[count] = speedKmh;
        front[count] = frontSpeedKmh;
        x[count] = posX;
        y[count] = posY;
        z[count] = posZ;
        count++;
    }
}

// ----------------------------------------
// Run tracking
// ----------------------------------------

class RunTracker
{
    bool adopted = false;
    bool runActive = false;
    bool pendingStart = false;
    uint trackedStart = 0;
    int trackedCp = 0;
    uint trackedResp = 0;
    int lastRaceTime = 0;   // previous frames race time of the active run

    int64 startedAt = 0;
    int64 endedAt = 0;
    int maxCp = 0;
    int respawns = 0;
    int endReason = END_RESET;
    int durationMs = 0;
    int finishMs = NULL_INT;
    int noRespawnMs = NULL_INT; // finish minus the time lost to respawns
    int respawnLostMs = 0;      // time lost to respawns so far in this run
    int lastRespawnCp = -1;
    int lastRespawnMs = 0;      // race time of the last respawn that moved the car's release
    bool isPb = false;
    bool hasEnd = false;
    float endX = 0;
    float endY = 0;
    float endZ = 0;
    float endSpeed = 0;
    int64 runActiveMs = 0;      // grinding stats driving time for this session
    float distance = 0;         // meters driven without teleports
    EventBuf@ ev = EventBuf();

    bool online = false;
    uint cpsPerLap = 0;         // MLFeed's CPs per lap, excluding the finish / lap line
    uint laps = 0;

    void Reset()
    {
        adopted = false;
        runActive = false;
        pendingStart = false;
        cpsPerLap = 0;
        laps = 0;
        ev.Clear();
    }

    void BeginRun(VehicleSampler@ vehicle)
    {
        runActive = true;
        pendingStart = false;
        startedAt = Time::Stamp;

        maxCp = 0;
        respawns = 0;
        finishMs = NULL_INT;
        noRespawnMs = NULL_INT;
        respawnLostMs = 0;
        lastRespawnCp = -1;
        lastRespawnMs = 0;
        isPb = false;
        hasEnd = false;

        runActiveMs = 0;
        distance = 0;
        ev.Clear();
        vehicle.OnRunStart();
        DebugLog("run start");
    }

    void AddFrame(int64 activeDelta, float moved)
    {
        if (!runActive)
            return;
        runActiveMs += activeDelta;
        distance += moved;
    }

    void Step(const MLFeed::HookRaceStatsEventsBase_V4@ race, const MLFeed::PlayerCpInfo_V4@ player,
              VehicleSampler@ vehicle, uint64 now, bool playing)
    {
        cpsPerLap = race.CpCount;
        laps = race.LapCount_Accurate;

        if (!adopted) {
            // Joining mid-run can give us checkpoints the plugin wont have seen
            adopted = true;
            SyncRunCounters(player);

            if (player.PlayerIsRacing && !player.IsFinished && (online || playing))
                BeginRun(vehicle);
            else if (!player.IsFinished)
                pendingStart = true;
            return;
        }

        if (player.StartTime != trackedStart || (pendingStart && !runActive)) {
            CheckRunStart(race, player, vehicle, now, playing);
            return;
        }

        // A map restart can reset either counter.
        if (player.CpCount < trackedCp)
            trackedCp = player.CpCount;
        if (player.NbRespawnsRequested < trackedResp)
            trackedResp = player.NbRespawnsRequested;

        if (!runActive) {
            trackedCp = player.CpCount;
            trackedResp = player.NbRespawnsRequested;
            return;
        }

        // CurrentRaceTimeRaw is negative during the countdown.
        lastRaceTime = player.CurrentRaceTimeRaw;
        if (trackedCp < player.CpCount) {
            RecordCheckpoints(race, player, vehicle, now);
            if (!runActive)
                return;
        }

        if (player.NbRespawnsRequested > trackedResp)
            RecordRespawns(player, vehicle, now);

        // Going spectator or being eliminated ends an online run. A finish on the same frame takes priority.
        if (online && !player.PlayerIsRacing)
            EndRun(END_RESET, vehicle, now);
    }

    void SyncRunCounters(const MLFeed::PlayerCpInfo_V4@ player)
    {
        trackedStart = player.StartTime;
        trackedCp = player.CpCount;
        trackedResp = player.NbRespawnsRequested;
        lastRaceTime = player.CurrentRaceTimeRaw;
    }

    void CheckRunStart(const MLFeed::HookRaceStatsEventsBase_V4@ race, const MLFeed::PlayerCpInfo_V4@ player,
                       VehicleSampler@ vehicle, uint64 now, bool playing)
    {
        if (player.StartTime == trackedStart) {
            if (!player.PlayerIsRacing || player.IsFinished)
                return;
            if (online && race.WarmupActive)
                return;
            if (!online && !playing)
                return;

            SyncRunCounters(player);
            BeginRun(vehicle);
            return;
        }

        if (!player.PlayerIsRacing) {
            if (runActive)
                EndRun(END_RESET, vehicle, now);
            return;
        }

        if (runActive)
            EndRun(END_RESET, vehicle, now);
        SyncRunCounters(player);

        if (online && race.WarmupActive)
            return;
        if (!online && !playing) {
            // Solo can report the next start time while the results screen is still open.
            pendingStart = true;
            return;
        }

        BeginRun(vehicle);
    }

    void RecordCheckpoints(const MLFeed::HookRaceStatsEventsBase_V4@ race, const MLFeed::PlayerCpInfo_V4@ player,
                           VehicleSampler@ vehicle, uint64 now)
    {
        while (trackedCp < player.CpCount) {
            trackedCp++;
            if (trackedCp > maxCp)
                maxCp = trackedCp;

            // Several CPs can pass in one frame. MLFeed numbers the splits in CpTimes from 1.
            int splitMs = player.LastCpTime;
            if (trackedCp < player.CpCount) {
                const int[]@ cpTimes = player.CpTimes;
                splitMs = cpTimes !is null && uint(trackedCp) < cpTimes.Length ? cpTimes[trackedCp] : NULL_INT;
            }
            // MLFeed counts the lap line as a waypoint but leaves it out of cpsPerLap.
            int lap = laps > 0 ? (trackedCp - 1) / int(cpsPerLap + 1) + 1 : NULL_INT;
            bool isFinish = (race.CPsToFinish > 0 && uint(trackedCp) == race.CPsToFinish)
                || (trackedCp == player.CpCount && player.IsFinished);

            int eventType = isFinish ? EV_FINISH : EV_CP;
            if (vehicle.prevValid)
                ev.Add(eventType, trackedCp, lap, splitMs, vehicle.CpSpeed(), vehicle.CpFront(),
                    vehicle.prevPos.x, vehicle.prevPos.y, vehicle.prevPos.z);
            else
                ev.Add(eventType, trackedCp, lap, splitMs, vehicle.CpSpeed(), vehicle.CpFront(),
                    NULL_REAL, NULL_REAL, NULL_REAL);

            if (isFinish) {
                finishMs = splitMs;
                // The counts differ if we joined mid-run or MLFeed missed a reset. Leave the time unknown then.
                if (respawns == int(player.NbRespawnsRequested) && respawnLostMs < finishMs)
                    noRespawnMs = finishMs - respawnLostMs;
                trackedCp = player.CpCount;
                trackedResp = player.NbRespawnsRequested;
                EndRun(END_FINISH, vehicle, now);
                return;
            }
        }
    }

    void RecordRespawns(const MLFeed::PlayerCpInfo_V4@ player, VehicleSampler@ vehicle, uint64 now)
    {
        int newRespawns = int(player.NbRespawnsRequested - trackedResp);
        trackedResp = player.NbRespawnsRequested;
        respawns += newRespawns;
        g_map.sess.respawns += newRespawns;

        // MLFeed includes a one-second penalty from CP1 onward. Store the time before the penalty.
        int respawnCp = int(player.LastRespawnCheckpoint);
        int respawnTimeMs = int(player.LastRespawnRaceTime);
        if (respawnCp > 0)
            respawnTimeMs = Math::Max(0, respawnTimeMs - 1000);
        AddRespawnLoss(respawnCp, respawnTimeMs, player.LastCpTime);

        vehicle.Pick(now);
        if (vehicle.pickValid)
            ev.Add(EV_RESPAWN, respawnCp, NULL_INT, respawnTimeMs,
                vehicle.pickSpeed, NULL_REAL, vehicle.pickPos.x, vehicle.pickPos.y, vehicle.pickPos.z);
        else
            ev.Add(EV_RESPAWN, respawnCp, NULL_INT, respawnTimeMs,
                NULL_REAL, NULL_REAL, NULL_REAL, NULL_REAL, NULL_REAL);
    }

    // Time lost at a checkpoint runs from its split to the last respawn there, plus the one second freeze from CP1 onward.
    void AddRespawnLoss(int respawnCp, int respawnTimeMs, int cpTimeMs)
    {
        respawnTimeMs = Math::Max(cpTimeMs, respawnTimeMs);
        bool sameCp = respawnCp == lastRespawnCp;
        // A second press during the freeze gives a standing respawn, but the car is still released at the same time.
        if (sameCp && respawnCp > 0 && respawnTimeMs - lastRespawnMs < 1000)
            return;

        if (sameCp)
            respawnLostMs += respawnTimeMs - lastRespawnMs;
        else
            respawnLostMs += respawnTimeMs - cpTimeMs + (respawnCp > 0 ? 1000 : 0);

        lastRespawnCp = respawnCp;
        lastRespawnMs = respawnTimeMs;
    }

    void EndRun(int reason, VehicleSampler@ vehicle, uint64 now)
    {
        if (!runActive)
            return;
        runActive = false;

        // Ignore a map exit at the start if the clock never got going or the car barely moved.
        if (reason == END_LEAVE && ev.count == 0 && maxCp == 0 && (lastRaceTime <= 0 || distance < 20.0f)) {
            ev.Clear();
            return;
        }

        endReason = reason;
        endedAt = Time::Stamp;
        if (reason == END_FINISH) {
            durationMs = finishMs == NULL_INT ? Math::Max(0, lastRaceTime) : finishMs;
            hasEnd = false;
        } else {
            // Keep short resets and exits in the run count with zero race time.
            durationMs = (maxCp == 0 && distance < 20.0f) ? 0 : Math::Max(0, lastRaceTime);
            vehicle.Pick(now);
            hasEnd = vehicle.pickValid;
            if (hasEnd) {
                endX = vehicle.pickPos.x;
                endY = vehicle.pickPos.y;
                endZ = vehicle.pickPos.z;
                endSpeed = vehicle.pickSpeed;
            }
        }

        DebugLog("run end: " + Db::EndReasonName(reason) + ", " + durationMs + " ms, CP " + maxCp
            + ", " + respawns + " respawns");

        g_map.OnRunEnded(this);
        ev.Clear();
    }
}
