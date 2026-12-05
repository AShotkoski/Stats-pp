// Finds the local player in MLFeed's race data.
class Telemetry
{
    string localName;
    uint64 nextNameLookup = 0;

    void OnMapEnter()
    {
        localName = "";
        nextNameLookup = 0;
    }

    const MLFeed::PlayerCpInfo_V4@ LocalPlayer(const MLFeed::HookRaceStatsEventsBase_V4@ raceData, uint64 now)
    {
        if (localName.Length == 0) {
            // MLFeed::LocalPlayersName walks a pointer chain and returns a new string: throttle it
            if (now < nextNameLookup)
                return null;
            nextNameLookup = now + 250;
            localName = MLFeed::LocalPlayersName;
            if (localName.Length == 0)
                return null;
        }
        if (raceData is null)
            return null;
        return raceData.GetPlayer_V4(localName);
    }
}
