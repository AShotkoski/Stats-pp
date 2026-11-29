// Plain per-frame view of the local player's race state. One instance is reused every frame.
class RaceSnapshot {
    bool available = false;
    bool racing = false;            // spawned (or spawning) and StartTime > 0
    uint startTime = 0;             // GameTime the current run started at
    int cpCount = 0;                // waypoints passed in this run (incl. finish / lap lines)
    int lastCpTime = 0;             // race time of waypoint #cpCount
    uint nbRespawns = 0;
    uint lastRespawnCp = 0;         // 0 = before CP1
    uint lastRespawnRaceTime = 0;
    int raceTime = 0;               // current race time (no latency correction); negative during countdown
    bool isFinished = false;
    uint cpsToFinish = 0;           // waypoints needed to finish, all laps
    uint currentLap = 0;
    uint cpsPerLap = 0;             // CPs per lap, excluding the finish / lap line
    uint laps = 0;
    bool warmup = false;            // MLFeed's WarmupActive (online rounds modes)
}

// Reads the local player's race data from MLFeed.
class Telemetry {
    string localName;
    uint64 nextNameTry = 0;

    void OnMapEnter() {
        localName = "";
        nextNameTry = 0;
    }

    // Fills s (no allocation). Returns s.available.
    bool Poll(RaceSnapshot@ s, uint64 now) {
        s.available = false;
        if (localName.Length == 0) {
            // MLFeed::LocalPlayersName walks a pointer chain and returns a new string: throttle it
            if (now < nextNameTry) return false;
            nextNameTry = now + 250;
            localName = MLFeed::LocalPlayersName;
            if (localName.Length == 0) return false;
        }
        const MLFeed::HookRaceStatsEventsBase_V4@ rd = MLFeed::GetRaceData_V4();
        if (rd is null) return false;
        const MLFeed::PlayerCpInfo_V4@ p = rd.GetPlayer_V4(localName);
        if (p is null) return false;

        s.racing = p.PlayerIsRacing;
        s.startTime = p.StartTime;
        s.cpCount = p.CpCount;
        s.lastCpTime = p.LastCpTime;
        s.nbRespawns = p.NbRespawnsRequested;
        s.lastRespawnCp = p.LastRespawnCheckpoint;
        // MLFeed adds 1000 ms respawn overhead to LastRespawnRaceTime when respawning at CP >= 1; store the actual time
        uint rrt = p.LastRespawnRaceTime;
        s.lastRespawnRaceTime = (p.LastRespawnCheckpoint > 0) ? (rrt > 1000 ? rrt - 1000 : uint(0)) : rrt;
        s.raceTime = p.CurrentRaceTimeRaw;
        s.isFinished = p.IsFinished;
        s.currentLap = p.CurrentLap;
        s.cpsToFinish = rd.CPsToFinish;
        s.cpsPerLap = rd.CpCount;
        s.laps = rd.LapCount_Accurate;
        s.warmup = rd.WarmupActive;
        s.available = true;
        return true;
    }

    // Race time of waypoint idx (1-based) of the current run, or NULL_INT if unknown.
    int CpTime(uint idx) {
        if (localName.Length == 0) return NULL_INT;
        const MLFeed::HookRaceStatsEventsBase_V4@ rd = MLFeed::GetRaceData_V4();
        if (rd is null) return NULL_INT;
        const MLFeed::PlayerCpInfo_V4@ p = rd.GetPlayer_V4(localName);
        if (p is null) return NULL_INT;
        const int[]@ times = p.CpTimes;
        if (times is null || idx >= times.Length) return NULL_INT;
        return times[idx];
    }

    // Debug logging only (called on a finish with debug logging on)
    string DebugNoRespawn() {
        if (localName.Length == 0) return "n/a";
        const MLFeed::HookRaceStatsEventsBase_V4@ rd = MLFeed::GetRaceData_V4();
        if (rd is null) return "n/a";
        const MLFeed::PlayerCpInfo_V4@ p = rd.GetPlayer_V4(localName);
        if (p is null) return "n/a";
        return "TheoreticalRaceTime=" + p.TheoreticalRaceTime + " TimeLostToRespawns=" + p.TimeLostToRespawns
             + " LastTheoreticalCpTime=" + p.LastTheoreticalCpTime + " LastCpTime=" + p.LastCpTime;
    }
}
