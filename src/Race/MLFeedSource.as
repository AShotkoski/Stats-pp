class MLFeedSource : IRaceSource {
    string localName;
    uint64 nextNameTry = 0;

    void OnMapEnter() {
        localName = "";
        nextNameTry = 0;
    }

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
