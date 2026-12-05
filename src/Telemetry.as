// Plain per-frame view of the local player's race state. One instance is reused every frame.
class RaceSnapshot
{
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
class Telemetry
{
    string localName;
    uint64 nextNameLookup = 0;

    void OnMapEnter()
    {
        localName = "";
        nextNameLookup = 0;
    }

    bool Poll(RaceSnapshot@ snapshot, uint64 now)
    {
        snapshot.available = false;
        if (localName.Length == 0) {
            // MLFeed::LocalPlayersName walks a pointer chain and returns a new string: throttle it
            if (now < nextNameLookup)
                return false;
            nextNameLookup = now + 250;
            localName = MLFeed::LocalPlayersName;
            if (localName.Length == 0)
                return false;
        }
        const MLFeed::HookRaceStatsEventsBase_V4@ raceData = MLFeed::GetRaceData_V4();
        if (raceData is null)
            return false;
        const MLFeed::PlayerCpInfo_V4@ player = raceData.GetPlayer_V4(localName);
        if (player is null)
            return false;

        snapshot.racing = player.PlayerIsRacing;
        snapshot.startTime = player.StartTime;
        snapshot.cpCount = player.CpCount;
        snapshot.lastCpTime = player.LastCpTime;
        snapshot.nbRespawns = player.NbRespawnsRequested;
        snapshot.lastRespawnCp = player.LastRespawnCheckpoint;

        // MLFeed includes a one-second penalty from CP1 onward. Store the time before the penalty.
        uint respawnTimeMs = player.LastRespawnRaceTime;
        if (player.LastRespawnCheckpoint > 0)
            respawnTimeMs = respawnTimeMs > 1000 ? respawnTimeMs - 1000 : uint(0);
        snapshot.lastRespawnRaceTime = respawnTimeMs;

        snapshot.raceTime = player.CurrentRaceTimeRaw;
        snapshot.isFinished = player.IsFinished;
        snapshot.currentLap = player.CurrentLap;
        snapshot.cpsToFinish = raceData.CPsToFinish;
        snapshot.cpsPerLap = raceData.CpCount;
        snapshot.laps = raceData.LapCount_Accurate;
        snapshot.warmup = raceData.WarmupActive;
        snapshot.available = true;
        return true;
    }

    // MLFeed numbers checkpoint splits from 1.
    int CpTime(uint checkpoint)
    {
        if (localName.Length == 0)
            return NULL_INT;
        const MLFeed::HookRaceStatsEventsBase_V4@ raceData = MLFeed::GetRaceData_V4();
        if (raceData is null)
            return NULL_INT;
        const MLFeed::PlayerCpInfo_V4@ player = raceData.GetPlayer_V4(localName);
        if (player is null)
            return NULL_INT;
        const int[]@ checkpointTimes = player.CpTimes;
        if (checkpointTimes is null || checkpoint >= checkpointTimes.Length)
            return NULL_INT;
        return checkpointTimes[checkpoint];
    }

    // Debug logging only (called on a finish with debug logging on)
    string DebugNoRespawn()
    {
        if (localName.Length == 0)
            return "n/a";
        const MLFeed::HookRaceStatsEventsBase_V4@ raceData = MLFeed::GetRaceData_V4();
        if (raceData is null)
            return "n/a";
        const MLFeed::PlayerCpInfo_V4@ player = raceData.GetPlayer_V4(localName);
        if (player is null)
            return "n/a";
        return "TheoreticalRaceTime=" + player.TheoreticalRaceTime + " TimeLostToRespawns=" + player.TimeLostToRespawns
             + " LastTheoreticalCpTime=" + player.LastTheoreticalCpTime + " LastCpTime=" + player.LastCpTime;
    }
}
