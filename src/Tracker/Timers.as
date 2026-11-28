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
