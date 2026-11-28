// Leaderboard position after a finish. Everything here runs in a coroutine, never in the frame path.
class RankResult {
    int64 runId = -1;
    string mapUid;
    int64 fetchedAt = 0;
    int requestedScore = 0;
    int score = NULL_INT;           // what the API echoed back
    array<string> zoneIds;
    array<string> zoneNames;
    array<int> positions;
    array<int> lengths;
    int worldIdx = -1;              // zone named "World", else the first zone
}

namespace Ranks {
    const string AUDIENCE = "NadeoLiveServices";

    bool busy = false;              // a worker coroutine is running (at most one request in flight)
    bool queued = false;            // only the latest finish is kept while busy
    int64 qRunId = -1;
    string qMapUid;
    int qScore = 0;

    bool ShouldFetch(bool isPb) {
        if (S_RankFetch == RankFetchMode::EveryFinish) return true;
        if (S_RankFetch == RankFetchMode::PBsOnly) return isPb;
        return false;
    }

    void Request(int64 runId, const string &in mapUid, int finishMs) {
        if (runId < 0 || finishMs < 1) return;
        qRunId = runId;
        qMapUid = mapUid;
        qScore = finishMs;
        queued = true;
        if (!busy) {
            busy = true;
            startnew(Worker);
        }
    }

    void Worker() {
        while (queued) {
            queued = false;
            RankResult@ res = RankResult();
            res.runId = qRunId;
            res.mapUid = qMapUid;
            res.requestedScore = qScore;
            try {
                if (Fetch(res) && Db::WriteRanks(res)) g_map.OnRankResult(res);
            } catch {
                if (S_Debug) trace("[Stats++] rank fetch failed: " + getExceptionInfo());
            }
        }
        busy = false;
    }

    bool Fetch(RankResult@ res) {
        uint64 authDeadline = Time::Now + 10000;
        while (!NadeoServices::IsAuthenticated(AUDIENCE)) {
            if (Time::Now > authDeadline) {
                if (S_Debug) trace("[Stats++] rank fetch: not authenticated, giving up");
                return false;
            }
            yield();
        }
        string url = NadeoServices::BaseURLLive() + "/api/token/leaderboard/group/map?scores[" + res.mapUid + "]=" + res.requestedScore;
        string body = "{\"maps\":[{\"mapUid\":\"" + res.mapUid + "\",\"groupUid\":\"Personal_Best\"}]}";
        if (S_Debug) trace("[Stats++] rank fetch POST " + url);
        auto req = NadeoServices::Post(AUDIENCE, url, body);
        req.Start();
        uint64 deadline = Time::Now + 15000;
        while (!req.Finished()) {
            if (Time::Now > deadline) {
                req.Cancel();
                if (S_Debug) trace("[Stats++] rank fetch timed out");
                return false;
            }
            yield();
        }
        int code = req.ResponseCode();
        string text = req.String();
        if (S_Debug) trace("[Stats++] rank fetch response " + code + ": " + text);
        if (code != 200) return false;
        return Parse(text, res);
    }

    // Response: [{groupUid, mapUid, score, zones: [{zoneId, zoneName, ranking: {position, length}}]}]
    bool Parse(const string &in text, RankResult@ res) {
        Json::Value@ root = Json::Parse(text);
        if (root is null || root.GetType() != Json::Type::Array || root.Length == 0) return false;
        Json::Value@ item = root[0];
        if (item is null || item.GetType() != Json::Type::Object) return false;
        if (item.HasKey("score") && item["score"].GetType() == Json::Type::Number) {
            int sc = item["score"];
            res.score = sc;
        }
        if (!item.HasKey("zones")) return false;
        Json::Value@ zones = item["zones"];
        if (zones.GetType() != Json::Type::Array) return false;
        for (uint i = 0; i < zones.Length; i++) {
            Json::Value@ z = zones[i];
            if (z.GetType() != Json::Type::Object || !z.HasKey("ranking")) continue;
            Json::Value@ rk = z["ranking"];
            if (rk.GetType() != Json::Type::Object || !rk.HasKey("position")) continue;
            if (rk["position"].GetType() != Json::Type::Number) continue;
            string zid = "";
            if (z.HasKey("zoneId") && z["zoneId"].GetType() == Json::Type::String) zid = z["zoneId"];
            string zname = "";
            if (z.HasKey("zoneName") && z["zoneName"].GetType() == Json::Type::String) zname = z["zoneName"];
            int pos = rk["position"];
            int len = 0;
            if (rk.HasKey("length") && rk["length"].GetType() == Json::Type::Number) len = rk["length"];
            if (zname == "World" && res.worldIdx < 0) res.worldIdx = int(res.zoneIds.Length);
            res.zoneIds.InsertLast(zid);
            res.zoneNames.InsertLast(zname);
            res.positions.InsertLast(pos);
            res.lengths.InsertLast(len);
            if (S_Debug) trace("[Stats++] zone " + zname + " (" + zid + "): " + pos + " / " + len);
        }
        if (res.zoneIds.Length == 0) return false;
        if (res.worldIdx < 0) res.worldIdx = 0;
        res.fetchedAt = Time::Stamp;
        return true;
    }
}
