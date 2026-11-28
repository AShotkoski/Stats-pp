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

// Source of race events. MLFeedSource is the only implementation for now; a direct
// game-state source can replace it later.
interface IRaceSource {
    void OnMapEnter();
    // Fills s (no allocation). Returns s.available.
    bool Poll(RaceSnapshot@ s, uint64 now);
    // Race time of waypoint idx (1-based) of the current run, or NULL_INT if unknown.
    int CpTime(uint idx);
    // Debug logging only: the source's own no-respawn figures for the current run.
    string DebugNoRespawn();
}
