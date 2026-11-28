// Data for the stats window. Loaded on demand in coroutines (yielding between queries); every
// display string and plot array is built here, so rendering only draws cached data.

class TextRow {
    array<string> c;
}

// Map-list columns (ids are stored in settings: keep the numbers stable).
const int COL_NAME = 0;
const int COL_AUTHOR = 1;
const int COL_MEDAL = 2;
const int COL_WALL = 3;
const int COL_ACTIVE = 4;
const int COL_RACE = 5;
const int COL_RUNS = 6;
const int COL_FIN = 7;
const int COL_RESETS = 8;
const int COL_RESPAWNS = 9;
const int COL_BEST = 10;
const int COL_AVG = 11;
const int COL_RATE = 12;
const int COL_RANK = 13;
const int COL_FIRST = 14;
const int COL_LAST = 15;
const int COL_TAGS = 16;
const int COL_NORESP = 17;  // ids are saved (sort column): new columns go at the end
const int NB_COLS = 18;

class MapListRow {
    string uid;
    bool hidden = false;
    string selId;           // "##m<i>": id of the row's selectable
    string ctxId;           // "##c<i>": id of its context menu
    string nameKey;         // plain lower-case name / author / tags, for filter and sort
    string authorKey;
    string tagsKey;
    array<string> cells;    // display text per column id
    array<int64> keys;      // numeric sort key per column id
    array<string> tags;     // display (as typed)
    array<string> tagKeys;  // lower case
    string medalUi;         // coloured icon, also used on the map page

    MapListRow() {
        cells.Resize(NB_COLS);
        keys.Resize(NB_COLS);
    }

    bool HasTag(const string &in key) { return tagKeys.Find(key) >= 0; }
}

class MapsData {
    bool hidden = false;
    array<string> totLabels = {"Maps", "Time on map", "Driving time", "Race time", "Runs", "Finishes", "Resets", "Respawns"};
    array<string> totValues;
    array<MapListRow@> rows;
    array<string> tagNames;     // every tag used by these maps (display, first spelling seen)
    array<string> tagKeys;      // lower case
    array<string> tagBtnIds;    // filter-button labels "tag##ft<i>"
    array<string> tagMenuIds;   // context-menu labels "tag##mt<i>"
}

// X axis modes of the PB and rank plots (S_PlotXMode)
const uint XMODE_DATE = 0;
const uint XMODE_RUN = 1;     // run # among all runs of the map, by id
const uint XMODE_FINISH = 2;  // finish # among finished runs
const uint NB_XMODES = 3;

// One series per x mode (same ys, x by mode) and a tooltip per point.
class ModeSeries {
    array<PlotSeries@> m;
    array<string> tips;

    ModeSeries() {
        for (uint i = 0; i < NB_XMODES; i++) m.InsertLast(PlotSeries());
    }

    void Add(float xDate, float xRun, float xFin, float y) {
        m[XMODE_DATE].xs.InsertLast(xDate);
        m[XMODE_RUN].xs.InsertLast(xRun);
        m[XMODE_FINISH].xs.InsertLast(xFin);
        for (uint i = 0; i < NB_XMODES; i++) m[i].ys.InsertLast(y);
    }
}

class ModeAxes {
    array<PlotAxis@> m;

    ModeAxes() {
        for (uint i = 0; i < NB_XMODES; i++) m.InsertLast(PlotAxis());
    }
}

class RankPlot {
    string zone;
    ModeSeries@ s = ModeSeries();
    ModeAxes@ x = ModeAxes();
    PlotAxis@ y = PlotAxis();
}

// World points of the 3D positions plot and their projection (same length, projected in place).
class PosSeries {
    array<float> x;
    array<float> y;
    array<float> z;
    PlotSeries@ p = PlotSeries();
    array<string> tips;

    void Add(float px, float py, float pz) {
        x.InsertLast(px);
        y.InsertLast(py);
        z.InsertLast(pz);
        p.xs.InsertLast(0);
        p.ys.InsertLast(0);
    }

    // screen x = x1, screen y (down) = z1 sin(pitch) - dy cos(pitch), x1/z1 = d rotated by yaw about y;
    // grows pb by every projected point
    void Project(float cx, float cy, float cz, float cosY, float sinY, float cosP, float sinP, ProjBounds@ pb) {
        for (uint i = 0; i < x.Length; i++) {
            float dx = x[i] - cx;
            float dy = y[i] - cy;
            float dz = z[i] - cz;
            float sx = dx * cosY - dz * sinY;
            float sy = (dx * sinY + dz * cosY) * sinP - dy * cosP;
            p.xs[i] = sx;
            p.ys[i] = sy;
            pb.Add(sx, sy);
        }
    }
}

// 2D bounds of the projected positions (reset before each projection)
class ProjBounds {
    bool any = false;
    float x0 = 0;
    float x1 = 0;
    float y0 = 0;
    float y1 = 0;

    void Reset() { any = false; x0 = 0; x1 = 0; y0 = 0; y1 = 0; }

    void Add(float x, float y) {
        if (!any || x < x0) x0 = x;
        if (!any || x > x1) x1 = x;
        if (!any || y < y0) y0 = y;
        if (!any || y > y1) y1 = y;
        any = true;
    }
}

// x/y/z bounds of the positions plot's points
class PosBounds {
    uint n = 0;
    float x0 = 0;
    float x1 = 0;
    float y0 = 0;
    float y1 = 0;
    float z0 = 0;
    float z1 = 0;

    void Add(float x, float y, float z) {
        if (n == 0 || x < x0) x0 = x;
        if (n == 0 || x > x1) x1 = x;
        if (n == 0 || y < y0) y0 = y;
        if (n == 0 || y > y1) y1 = y;
        if (n == 0 || z < z0) z0 = z;
        if (n == 0 || z > z1) z1 = z;
        n++;
    }
}

class MapData {
    string uid;
    string titleUi;
    string authorUi;
    bool hidden = false;
    array<string> tags;         // display
    array<string> tagKeys;      // lower case
    array<string> tagRemoveIds; // "tag  x##rt<i>"
    array<string> sumLabels;
    array<string> sumValues;

    array<TextRow@> runs;
    array<int64> runIds;
    array<string> runSel;           // selectable label: date + "##" + id
    int selRun = -1;
    array<TextRow@> events;
    bool eventsLoading = false;

    array<TextRow@> cps;
    array<TextRow@> sessions;

    // graphs (ok = at least 2 points); PB and rank plots carry one x array / axis per x mode
    bool pbOk = false;
    ModeSeries@ pbLine = ModeSeries();
    ModeSeries@ pbFinishes = ModeSeries();
    ModeAxes@ pbX = ModeAxes();
    PlotAxis@ pbY = PlotAxis();
    ModeSeries@ pbNoResp = ModeSeries();    // finishes with respawns, at their no-respawn time
    PlotAxis@ pbYNoResp = PlotAxis();       // Y axis covering pbNoResp as well
    array<RankPlot@> rankPlots;
    bool resetsOk = false;
    PlotSeries@ resets = PlotSeries();
    array<string> resetsTips;
    PlotAxis@ resetsX = PlotAxis();
    PlotAxis@ resetsY = PlotAxis();
    bool respawnsOk = false;
    PlotSeries@ respawns = PlotSeries();
    array<string> respawnsTips;
    PlotAxis@ respawnsX = PlotAxis();
    PlotAxis@ respawnsY = PlotAxis();
    // positions: world x/y/z, projected by yaw / pitch (degrees) around the centre; projB = projected bounds
    bool posOk = false;
    PosSeries@ posResets = PosSeries();
    PosSeries@ posRespawns = PosSeries();
    array<PosSeries@> posPath;              // driven line, one series per segment
    PosSeries@ posCps = PosSeries();        // mean CP / finish positions, lap 1
    PosSeries@ posStart = PosSeries();      // first point of the driven line
    PosSeries@ posGridX = PosSeries();      // ground grid at the lowest altitude: lines of constant x,
    PosSeries@ posGridZ = PosSeries();      // then of constant z, each one boustrophedon polyline
    string posCaption;                      // which run the line is from ("" = no line)
    float posCx = 0;
    float posCy = 0;
    float posCz = 0;
    ProjBounds@ projB = ProjBounds();
    float projYaw = 0;                     // view the projected arrays were built for
    float projPitch = 90;

    void Sum(const string &in label, const string &in value) {
        sumLabels.InsertLast(label);
        sumValues.InsertLast(value);
    }
}

namespace StatsData {
    const string SQL_W_MAPS = "SELECT m.uid AS uid, COALESCE(m.name, '') AS name, COALESCE(m.author, '') AS author, COALESCE(m.author_time, -1) AS at, COALESCE(m.gold_time, -1) AS gt, COALESCE(m.silver_time, -1) AS st, COALESCE(m.bronze_time, -1) AS bt, COALESCE(m.game_pb_at_first_seen, -1) AS gpb, COALESCE(m.first_seen, 0) AS first, COALESCE(se.wall, 0) AS wall, COALESCE(se.active, 0) AS active, COALESCE(ru.runs, 0) AS runs, COALESCE(ru.fin, 0) AS fin, COALESCE(ru.rst, 0) AS rst, COALESCE(ru.resp, 0) AS resp, COALESCE(ru.race, 0) AS race, COALESCE(ru.started, 0) AS started, COALESCE(ru.best, -1) AS best, COALESCE(ru.avg, -1) AS avg, COALESCE(ru.nr, -1) AS nr, COALESCE((SELECT k.position FROM ranks k WHERE k.map_uid = m.uid AND k.zone_name = 'World' ORDER BY k.fetched_at DESC, k.rowid DESC LIMIT 1), -1) AS wr, MAX(COALESCE(m.last_seen, 0), COALESCE(se.last_end, 0), COALESCE(ru.last_run, 0)) AS last FROM maps m LEFT JOIN (SELECT map_uid, SUM(wall_ms) AS wall, SUM(active_ms) AS active, MAX(ended_at) AS last_end FROM sessions GROUP BY map_uid) se ON se.map_uid = m.uid LEFT JOIN (SELECT map_uid, COUNT(*) AS runs, SUM(end_reason = 'finish') AS fin, SUM(end_reason = 'reset') AS rst, SUM(respawns) AS resp, SUM(duration_ms) AS race, SUM(duration_ms > 0) AS started, MIN(finish_ms) AS best, CAST(AVG(finish_ms) AS INTEGER) AS avg, MIN(no_respawn_ms) AS nr, MAX(COALESCE(ended_at, started_at)) AS last_run FROM runs GROUP BY map_uid) ru ON ru.map_uid = m.uid WHERE m.hidden = ? ORDER BY last DESC";
    const string SQL_W_TAGS = "SELECT t.map_uid AS uid, t.tag AS tag FROM map_tags t JOIN maps m ON m.uid = t.map_uid WHERE m.hidden = ? ORDER BY t.tag";
    const string SQL_W_MAP_TAGS = "SELECT tag FROM map_tags WHERE map_uid = ? ORDER BY tag";
    const string SQL_W_MAP = "SELECT COALESCE(name, '') AS name, COALESCE(author, '') AS author, COALESCE(author_time, -1) AS at, COALESCE(gold_time, -1) AS gt, COALESCE(silver_time, -1) AS st, COALESCE(bronze_time, -1) AS bt, COALESCE(game_pb_at_first_seen, -1) AS gpb, COALESCE(first_seen, 0) AS fs, hidden FROM maps WHERE uid = ?";
    const string SQL_W_MAP_TIMERS = "SELECT COALESCE(SUM(wall_ms), 0) AS wall, COALESCE(SUM(active_ms), 0) AS active FROM sessions WHERE map_uid = ?";
    const string SQL_W_MAP_COUNTS = "SELECT COUNT(*) AS runs, COALESCE(SUM(end_reason = 'finish'), 0) AS fin, COALESCE(SUM(end_reason = 'reset'), 0) AS rst, COALESCE(SUM(respawns), 0) AS resp, COALESCE(SUM(duration_ms), 0) AS race, COALESCE(SUM(duration_ms > 0), 0) AS started, COALESCE(MIN(finish_ms), -1) AS best, COALESCE(CAST(AVG(finish_ms) AS INTEGER), -1) AS avg FROM runs WHERE map_uid = ?";
    const string SQL_W_FINISHES = "SELECT id, finish_ms, COALESCE(ended_at, started_at) AS at, COALESCE(no_respawn_ms, -1) AS nr, respawns FROM runs WHERE map_uid = ? AND finish_ms IS NOT NULL ORDER BY id";
    const string SQL_W_BEST_NORESP = "SELECT no_respawn_ms AS nr, COALESCE(ended_at, started_at) AS at FROM runs WHERE map_uid = ? AND no_respawn_ms IS NOT NULL ORDER BY no_respawn_ms, id LIMIT 1";
    const string SQL_W_RANKS = "SELECT run_id, fetched_at, COALESCE(zone_name, '') AS zone, position, COALESCE(score, requested_score, -1) AS sc FROM ranks WHERE map_uid = ? ORDER BY fetched_at, rowid";
    const string SQL_W_RUNS = "SELECT r.id AS id, r.started_at AS started_at, r.end_reason AS end_reason, r.duration_ms AS duration_ms, COALESCE(r.finish_ms, -1) AS fin, COALESCE(r.no_respawn_ms, -1) AS nr, r.max_cp AS max_cp, r.respawns AS respawns, r.is_pb AS is_pb, COALESCE(r.active_ms, -1) AS act, COALESCE(r.distance, -1.0) AS dist, COALESCE((SELECT k.position FROM ranks k WHERE k.run_id = r.id ORDER BY (k.zone_name = 'World') DESC, k.fetched_at DESC, k.rowid DESC LIMIT 1), -1) AS wr FROM runs r WHERE r.map_uid = ? AND r.id < ? ORDER BY r.id DESC LIMIT 500";
    const string SQL_W_EVENTS = "SELECT type, COALESCE(cp, -1) AS cp, COALESCE(lap, -1) AS lap, COALESCE(race_ms, -1) AS race, COALESCE(speed, -1.0) AS spd, COALESCE(front_speed, -1.0) AS fspd, COALESCE(x, -9999999.0) AS x, COALESCE(y, -9999999.0) AS y, COALESCE(z, -9999999.0) AS z FROM events WHERE run_id = ? ORDER BY seq";
    const string SQL_W_CPS = "SELECT e.cp AS cp, MAX(e.type = 'finish') AS is_fin, COUNT(*) AS n, MIN(e.race_ms) AS best, CAST(AVG(e.race_ms) AS INTEGER) AS avg, COALESCE(AVG(e.speed), -1.0) AS aspd, COALESCE(MAX(e.speed), -1.0) AS mspd FROM events e JOIN runs r ON r.id = e.run_id WHERE r.map_uid = ? AND e.type IN ('cp', 'finish') AND e.race_ms IS NOT NULL AND e.cp IS NOT NULL GROUP BY e.cp ORDER BY e.cp";
    const string SQL_W_RESETS_BY_CP = "SELECT max_cp AS cp, COUNT(*) AS n FROM runs WHERE map_uid = ? AND end_reason = 'reset' GROUP BY max_cp ORDER BY max_cp";
    const string SQL_W_RESPAWNS_BY_CP = "SELECT e.cp AS cp, COUNT(*) AS n FROM events e JOIN runs r ON r.id = e.run_id WHERE r.map_uid = ? AND e.type = 'respawn' AND e.cp IS NOT NULL GROUP BY e.cp ORDER BY e.cp";
    const string SQL_W_POSITIONS = "SELECT r.id AS run_id, r.end_x AS x, COALESCE(r.end_y, 0.0) AS y, r.end_z AS z, COALESCE(r.max_cp, -1) AS cp, COALESCE(r.end_speed, -1.0) AS spd, 0 AS kind FROM runs r WHERE r.map_uid = ? AND r.end_reason = 'reset' AND r.end_x IS NOT NULL AND r.end_z IS NOT NULL UNION ALL SELECT e.run_id, e.x, COALESCE(e.y, 0.0), e.z, COALESCE(e.cp, -1), COALESCE(e.speed, -1.0), 1 FROM events e JOIN runs r ON r.id = e.run_id WHERE r.map_uid = ? AND e.type = 'respawn' AND e.x IS NOT NULL AND e.z IS NOT NULL";
    const string SQL_W_PATH = "SELECT finished, COALESCE(finish_ms, -1) AS fin, COALESCE(max_cp, 0) AS cp, points FROM map_paths WHERE map_uid = ?";
    const string SQL_W_CP_POS = "SELECT e.cp AS cp, MAX(e.type = 'finish') AS is_fin, AVG(e.x) AS x, COALESCE(AVG(e.y), 0.0) AS y, AVG(e.z) AS z FROM events e JOIN runs r ON r.id = e.run_id WHERE r.map_uid = ? AND e.type IN ('cp','finish') AND e.x IS NOT NULL AND e.z IS NOT NULL AND (e.lap IS NULL OR e.lap = 1) GROUP BY e.cp ORDER BY e.cp";
    // every run of the map in id order: run # and finish # ordinals
    const string SQL_W_RUN_ORDER = "SELECT id, finish_ms IS NOT NULL AS f FROM runs WHERE map_uid = ? ORDER BY id";
    const string SQL_W_SESSIONS = "SELECT s.started_at AS started_at, COALESCE(s.mode, '') AS mode, COALESCE(s.game_mode, '') AS gm, COALESCE(s.server_name, '') AS srv, COALESCE(s.wall_ms, 0) AS wall, COALESCE(s.active_ms, 0) AS active, COALESCE(c.runs, 0) AS runs, COALESCE(c.fin, 0) AS fin FROM sessions s LEFT JOIN (SELECT session_id, COUNT(*) AS runs, SUM(end_reason = 'finish') AS fin FROM runs WHERE map_uid = ? GROUP BY session_id) c ON c.session_id = s.id WHERE s.map_uid = ? ORDER BY s.started_at DESC, s.id DESC";

    const uint ROWS_PER_YIELD = 200;
    const int64 NO_VALUE = int64(1) << 62;     // sorts after every real value

    // ---- map lists (index 0 = shown maps, 1 = hidden maps) ----
    array<uint> listToken = {0, 0};

    void LoadMaps(bool hidden) {
        listToken[hidden ? 1 : 0]++;
        if (hidden) startnew(LoadHiddenCoro);
        else startnew(LoadShownCoro);
    }

    void LoadShownCoro() { LoadList(false); }
    void LoadHiddenCoro() { LoadList(true); }

    // Medal of the best known time: 4 author, 3 gold, 2 silver, 1 bronze, 0 none.
    int MedalTier(int64 t, int64 at, int64 gt, int64 st, int64 bt) {
        if (t <= 0) return 0;
        if (at > 0 && t <= at) return 4;
        if (gt > 0 && t <= gt) return 3;
        if (st > 0 && t <= st) return 2;
        if (bt > 0 && t <= bt) return 1;
        return 0;
    }

    string MedalIcon(int tier) {
        if (tier == 4) return "\\$1c7" + Icons::Circle + Fmt::RESET;
        if (tier == 3) return "\\$fc3" + Icons::Circle + Fmt::RESET;
        if (tier == 2) return "\\$bbc" + Icons::Circle + Fmt::RESET;
        if (tier == 1) return "\\$c84" + Icons::Circle + Fmt::RESET;
        return "";
    }

    string MedalName(int tier) {
        if (tier == 4) return "Author";
        if (tier == 3) return "Gold";
        if (tier == 2) return "Silver";
        if (tier == 1) return "Bronze";
        return "";
    }

    // Load-time timing: the work between two yields is one frame's worth.
    int64 segStart = 0;
    int64 loadStart = 0;

    void PerfBegin() {
        if (!S_PerfMonitor) return;
        loadStart = Perf::Now();
        segStart = loadStart;
    }

    void PerfYield() {
        if (S_PerfMonitor) Perf::windowChunk.Add(Perf::Now() - segStart);
        yield();
        if (S_PerfMonitor) segStart = Perf::Now();
    }

    void PerfEnd() {
        if (!S_PerfMonitor || loadStart == 0) return;
        Perf::windowChunk.Add(Perf::Now() - segStart);
        Perf::windowLoad.Add(Perf::Now() - loadStart);
    }

    void LoadList(bool hidden) {
        uint li = hidden ? 1 : 0;
        uint token = listToken[li];
        if (!Db::ok) return;
        PerfBegin();
        MapsData@ d = MapsData();
        d.hidden = hidden;
        try {
            array<MapListRow@> rows;
            dictionary index;
            {
                auto st = Db::db.Prepare(SQL_W_MAPS);
                st.Bind(1, int64(hidden ? 1 : 0));
                while (st.NextRow()) {
                    MapListRow@ r = MapListRow();
                    r.uid = st.GetColumnString("uid");
                    r.hidden = hidden;
                    string name = st.GetColumnString("name");
                    string author = st.GetColumnString("author");
                    r.nameKey = Fmt::Key(name);
                    r.authorKey = Fmt::Key(author);
                    r.cells[COL_NAME] = Fmt::Name(name);
                    r.cells[COL_AUTHOR] = Fmt::Name(author);
                    int64 gpb = st.GetColumnInt64("gpb");
                    int64 best = st.GetColumnInt64("best");
                    int64 known = best;
                    if (gpb > 0 && (known <= 0 || gpb < known)) known = gpb;
                    int tier = MedalTier(known, st.GetColumnInt64("at"), st.GetColumnInt64("gt"), st.GetColumnInt64("st"), st.GetColumnInt64("bt"));
                    r.medalUi = MedalIcon(tier);
                    r.cells[COL_MEDAL] = r.medalUi;
                    r.keys[COL_MEDAL] = tier;
                    int64 wall = st.GetColumnInt64("wall");
                    int64 active = st.GetColumnInt64("active");
                    int64 race = st.GetColumnInt64("race");
                    int64 runs = st.GetColumnInt64("runs");
                    int64 fin = st.GetColumnInt64("fin");
                    int64 rst = st.GetColumnInt64("rst");
                    int64 resp = st.GetColumnInt64("resp");
                    int64 started = st.GetColumnInt64("started");
                    int64 avg = st.GetColumnInt64("avg");
                    int64 wr = st.GetColumnInt64("wr");
                    int64 first = st.GetColumnInt64("first");
                    int64 last = st.GetColumnInt64("last");
                    r.keys[COL_WALL] = wall;     r.cells[COL_WALL] = Fmt::Timer(wall);
                    r.keys[COL_ACTIVE] = active; r.cells[COL_ACTIVE] = Fmt::Timer(active);
                    r.keys[COL_RACE] = race;     r.cells[COL_RACE] = Fmt::Timer(race);
                    r.keys[COL_RUNS] = runs;     r.cells[COL_RUNS] = Fmt::Count(runs);
                    r.keys[COL_FIN] = fin;       r.cells[COL_FIN] = Fmt::Count(fin);
                    r.keys[COL_RESETS] = rst;    r.cells[COL_RESETS] = Fmt::Count(rst);
                    r.keys[COL_RESPAWNS] = resp; r.cells[COL_RESPAWNS] = Fmt::Count(resp);
                    r.keys[COL_BEST] = best > 0 ? best : NO_VALUE;
                    r.cells[COL_BEST] = Fmt::Race(best);
                    r.keys[COL_AVG] = avg > 0 ? avg : NO_VALUE;
                    r.cells[COL_AVG] = Fmt::Race(avg);
                    int64 nr = st.GetColumnInt64("nr");
                    r.keys[COL_NORESP] = nr > 0 ? nr : NO_VALUE;
                    r.cells[COL_NORESP] = Fmt::Race(nr);
                    r.keys[COL_RATE] = started > 0 ? fin * 1000 / started : int64(-1);
                    r.cells[COL_RATE] = Fmt::Percent(fin, started);
                    r.keys[COL_RANK] = wr > 0 ? wr : NO_VALUE;
                    r.cells[COL_RANK] = wr > 0 ? "#" + wr : "-";
                    r.keys[COL_FIRST] = first;   r.cells[COL_FIRST] = Fmt::Stamp(first);
                    r.keys[COL_LAST] = last;     r.cells[COL_LAST] = Fmt::Stamp(last);
                    index.Set(r.uid, int64(rows.Length));
                    rows.InsertLast(r);
                }
            }
            PerfYield();
            if (token != listToken[li]) return;
            {
                auto st = Db::db.Prepare(SQL_W_TAGS);
                st.Bind(1, int64(hidden ? 1 : 0));
                while (st.NextRow()) {
                    int64 ri;
                    if (!index.Get(st.GetColumnString("uid"), ri)) continue;
                    string tag = st.GetColumnString("tag");
                    string key = tag.ToLower();
                    MapListRow@ r = rows[uint(ri)];
                    r.tags.InsertLast(tag);
                    r.tagKeys.InsertLast(key);
                    if (d.tagKeys.Find(key) < 0) {
                        d.tagKeys.InsertLast(key);
                        d.tagNames.InsertLast(tag);
                    }
                }
            }
            for (uint t = 0; t < d.tagNames.Length; t++) {
                d.tagBtnIds.InsertLast(d.tagNames[t] + "##ft" + t);
                d.tagMenuIds.InsertLast(d.tagNames[t] + "##mt" + t);
            }
            int64 tWall = 0, tActive = 0, tRace = 0, tRuns = 0, tFin = 0, tRst = 0, tResp = 0;
            for (uint i = 0; i < rows.Length; i++) {
                MapListRow@ r = rows[i];
                r.selId = "##m" + i;
                r.ctxId = "##c" + i;
                r.tagsKey = Text::Join(r.tagKeys, ", ");
                r.cells[COL_TAGS] = Text::Join(r.tags, ", ");
                tWall += r.keys[COL_WALL];
                tActive += r.keys[COL_ACTIVE];
                tRace += r.keys[COL_RACE];
                tRuns += r.keys[COL_RUNS];
                tFin += r.keys[COL_FIN];
                tRst += r.keys[COL_RESETS];
                tResp += r.keys[COL_RESPAWNS];
                if (i % ROWS_PER_YIELD == ROWS_PER_YIELD - 1) {
                    PerfYield();
                    if (token != listToken[li]) return;
                }
            }
            d.totValues.InsertLast(Fmt::Count(rows.Length));
            d.totValues.InsertLast(Fmt::Timer(tWall));
            d.totValues.InsertLast(Fmt::Timer(tActive));
            d.totValues.InsertLast(Fmt::Timer(tRace));
            d.totValues.InsertLast(Fmt::Count(tRuns));
            d.totValues.InsertLast(Fmt::Count(tFin));
            d.totValues.InsertLast(Fmt::Count(tRst));
            d.totValues.InsertLast(Fmt::Count(tResp));
            d.rows = rows;
        } catch {
            Db::Fail("LoadMaps", getExceptionInfo());
            return;
        }
        if (token != listToken[li]) return;
        PerfEnd();
        StatsWindow::OnMapsLoaded(d);
    }

    // ---- one map ----
    uint mapToken = 0;
    string mapUid;

    void LoadMap(const string &in uid) {
        mapToken++;
        mapUid = uid;
        startnew(LoadMapCoro);
    }

    void LoadMapCoro() {
        uint token = mapToken;
        string uid = mapUid;
        if (!Db::ok) return;
        MapData@ d = MapData();
        d.uid = uid;
        PerfBegin();
        try {
            int64 at = -1, gt = -1, stm = -1, bt = -1, gpb = -1, firstSeen = 0;
            {
                auto st = Db::db.Prepare(SQL_W_MAP);
                st.Bind(1, uid);
                if (!st.NextRow()) return;
                d.titleUi = Fmt::Name(st.GetColumnString("name"));
                d.authorUi = Fmt::Name(st.GetColumnString("author"));
                at = st.GetColumnInt64("at");
                gt = st.GetColumnInt64("gt");
                stm = st.GetColumnInt64("st");
                bt = st.GetColumnInt64("bt");
                gpb = st.GetColumnInt64("gpb");
                firstSeen = st.GetColumnInt64("fs");
                d.hidden = st.GetColumnInt64("hidden") != 0;
            }
            {
                auto st = Db::db.Prepare(SQL_W_MAP_TAGS);
                st.Bind(1, uid);
                while (st.NextRow()) {
                    string tag = st.GetColumnString("tag");
                    d.tagRemoveIds.InsertLast(tag + "  x##rt" + d.tags.Length);
                    d.tags.InsertLast(tag);
                    d.tagKeys.InsertLast(tag.ToLower());
                }
            }
            int64 wall = 0, active = 0;
            {
                auto st = Db::db.Prepare(SQL_W_MAP_TIMERS);
                st.Bind(1, uid);
                if (st.NextRow()) {
                    wall = st.GetColumnInt64("wall");
                    active = st.GetColumnInt64("active");
                }
            }
            int64 runs = 0, fin = 0, rst = 0, resp = 0, race = 0, started = 0, bestRec = -1, avg = -1;
            {
                auto st = Db::db.Prepare(SQL_W_MAP_COUNTS);
                st.Bind(1, uid);
                if (st.NextRow()) {
                    runs = st.GetColumnInt64("runs");
                    fin = st.GetColumnInt64("fin");
                    rst = st.GetColumnInt64("rst");
                    resp = st.GetColumnInt64("resp");
                    race = st.GetColumnInt64("race");
                    started = st.GetColumnInt64("started");
                    bestRec = st.GetColumnInt64("best");
                    avg = st.GetColumnInt64("avg");
                }
            }
            PerfYield();
            if (token != mapToken) return;

            // run # / finish # of every run: one ordered pass over the ids
            array<int64> ordIds;    // run ids ascending; run # = index + 1
            array<int64> ordFin;    // finish # of that run, 0 when it has no finish
            int64 nbFin = 0;
            {
                auto st = Db::db.Prepare(SQL_W_RUN_ORDER);
                st.Bind(1, uid);
                while (st.NextRow()) {
                    ordIds.InsertLast(st.GetColumnInt64("id"));
                    if (st.GetColumnInt64("f") != 0) {
                        nbFin++;
                        ordFin.InsertLast(nbFin);
                    } else {
                        ordFin.InsertLast(0);
                    }
                }
            }
            int64 nbRuns = int64(ordIds.Length);
            PerfYield();
            if (token != mapToken) return;

            // finishes: first / last and the PB progression
            array<int64> finMs;
            array<int64> finAt;
            array<int64> finNr;     // no-respawn time, -1 when the run had no respawn or it is unknown
            array<int64> finRun;    // run #
            array<int64> finNo;     // finish #
            {
                auto st = Db::db.Prepare(SQL_W_FINISHES);
                st.Bind(1, uid);
                while (st.NextRow()) {
                    finMs.InsertLast(st.GetColumnInt64("finish_ms"));
                    finAt.InsertLast(st.GetColumnInt64("at"));
                    int64 nr = st.GetColumnInt64("nr");
                    finNr.InsertLast(st.GetColumnInt64("respawns") > 0 && nr > 0 ? nr : int64(-1));
                    int oi = RunIndex(ordIds, st.GetColumnInt64("id"));
                    finRun.InsertLast(oi >= 0 ? int64(oi + 1) : int64(0));
                    finNo.InsertLast(oi >= 0 ? ordFin[uint(oi)] : int64(0));
                }
            }
            int64 bestNr = -1, bestNrAt = 0;
            {
                auto st = Db::db.Prepare(SQL_W_BEST_NORESP);
                st.Bind(1, uid);
                if (st.NextRow()) {
                    bestNr = st.GetColumnInt64("nr");
                    bestNrAt = st.GetColumnInt64("at");
                }
            }
            int64 best = bestRec;
            if (gpb > 0 && (best < 0 || gpb < best)) best = gpb;

            // summary
            d.Sum("Time on map", Fmt::Timer(wall));
            d.Sum("Driving time", Fmt::Timer(active));
            d.Sum("Race time", Fmt::Timer(race));
            d.Sum("Runs", Fmt::Count(runs));
            d.Sum("Finishes", Fmt::Count(fin));
            d.Sum("Resets", Fmt::Count(rst));
            d.Sum("Respawns", Fmt::Count(resp));
            int tier = MedalTier(best, at, gt, stm, bt);
            d.Sum("PB", Fmt::Race(best) + (tier > 0 ? "  " + MedalIcon(tier) + " " + MedalName(tier) : ""));
            d.Sum("Best no-respawn", bestNr > 0 ? Fmt::Race(bestNr) + "  " + Fmt::Date(bestNrAt) : "-");
            d.Sum("Author", Fmt::Race(at));
            d.Sum("Gold", Fmt::Race(gt));
            d.Sum("Silver", Fmt::Race(stm));
            d.Sum("Bronze", Fmt::Race(bt));
            d.Sum("First finish", finMs.Length > 0 ? Fmt::Race(finMs[0]) + "  " + Fmt::Date(finAt[0]) : "-");
            d.Sum("Last finish", finMs.Length > 0 ? Fmt::Race(finMs[finMs.Length - 1]) : "-");
            d.Sum("Average finish", Fmt::Race(avg));
            d.Sum("Finish rate", Fmt::Percent(fin, started));
            d.Sum("Game PB at first visit", Fmt::Race(gpb));

            // PB progression: running best from the game PB at first visit, every finish as a point.
            // x by mode: seconds since t0, run #, finish # (the game PB sits at run / finish # 0).
            {
                int64 runBest = -1;
                int64 t0 = 0;
                int64 tmin = 0, tmax = 0;
                bool any = false;
                bool hasGpb = gpb > 0 && firstSeen > 0;
                double ymin = 0, ymax = 0;
                double nrMin = 0;
                bool anyNr = false;
                if (hasGpb) {
                    runBest = gpb;
                    t0 = firstSeen; tmin = firstSeen; tmax = firstSeen; any = true;
                    ymin = double(gpb); ymax = double(gpb);
                    d.pbLine.Add(0.0f, 0.0f, 0.0f, float(gpb));
                }
                for (uint i = 0; i < finMs.Length; i++) {
                    if (!any) { t0 = finAt[i]; tmin = finAt[i]; tmax = finAt[i]; ymin = double(finMs[i]); ymax = ymin; any = true; }
                    if (finAt[i] < tmin) tmin = finAt[i];
                    if (finAt[i] > tmax) tmax = finAt[i];
                    if (double(finMs[i]) < ymin) ymin = double(finMs[i]);
                    if (double(finMs[i]) > ymax) ymax = double(finMs[i]);
                    float x = float(finAt[i] - t0);
                    float xr = float(finRun[i]);
                    float xf = float(finNo[i]);
                    string where = "\n" + Fmt::Stamp(finAt[i]) + "\nRun " + finRun[i] + "  Finish " + finNo[i];
                    d.pbFinishes.Add(x, xr, xf, float(finMs[i]));
                    d.pbFinishes.tips.InsertLast(Fmt::Race(finMs[i]) + where);
                    if (finNr[i] > 0) {
                        d.pbNoResp.Add(x, xr, xf, float(finNr[i]));
                        d.pbNoResp.tips.InsertLast(Fmt::Race(finNr[i]) + " no-respawn\n" + Fmt::Race(finMs[i]) + where);
                        if (!anyNr || double(finNr[i]) < nrMin) nrMin = double(finNr[i]);
                        anyNr = true;
                    }
                    if (runBest < 0 || finMs[i] < runBest) {
                        runBest = finMs[i];
                        d.pbLine.Add(x, xr, xf, float(runBest));
                    }
                }
                // carry the current best to the last finish (date), the last run (run #), the last finish (finish #)
                uint nf = finMs.Length;
                if (nf > 0 && d.pbLine.m[XMODE_DATE].xs.Length > 0) {
                    CarryLine(d.pbLine.m[XMODE_DATE], d.pbFinishes.m[XMODE_DATE].xs[nf - 1]);
                    CarryLine(d.pbLine.m[XMODE_RUN], float(nbRuns));
                    CarryLine(d.pbLine.m[XMODE_FINISH], float(nbFin));
                }
                uint points = nf;
                if (hasGpb) points++;
                d.pbOk = points >= 2;
                if (d.pbOk) {
                    Ticks::Date(t0, tmin, tmax, d.pbX.m[XMODE_DATE]);
                    double firstRun = hasGpb ? 0.0 : double(finRun[0]);
                    double firstFin = hasGpb ? 0.0 : double(finNo[0]);
                    OrdinalAxis(firstRun, double(nbRuns), d.pbX.m[XMODE_RUN]);
                    OrdinalAxis(firstFin, double(nbFin), d.pbX.m[XMODE_FINISH]);
                    Ticks::Race(ymin, ymax, d.pbY);
                    // no-respawn times are never above their finish, so only the minimum can grow the axis
                    Ticks::Race(anyNr && nrMin < ymin ? nrMin : ymin, ymax, d.pbYNoResp);
                }
            }
            PerfYield();
            if (token != mapToken) return;

            // leaderboard: latest position per zone for the summary, one plot per zone
            {
                array<string> zones;
                array<RankPlot@> plots;
                array<int64> t0s;
                array<int64> tmins;
                array<int64> tmaxs;
                array<int64> pmins;
                array<int64> pmaxs;
                array<int64> rmins;     // run # range
                array<int64> rmaxs;
                array<int64> fmins;     // finish # range
                array<int64> fmaxs;
                array<string> latestPos;
                auto st = Db::db.Prepare(SQL_W_RANKS);
                st.Bind(1, uid);
                while (st.NextRow()) {
                    string zone = st.GetColumnString("zone");
                    int64 when = st.GetColumnInt64("fetched_at");
                    int64 pos = st.GetColumnInt64("position");
                    int64 sc = st.GetColumnInt64("sc");
                    int oi = RunIndex(ordIds, st.GetColumnInt64("run_id"));
                    int64 rn = oi >= 0 ? int64(oi + 1) : int64(0);
                    int64 fn = oi >= 0 ? ordFin[uint(oi)] : int64(0);
                    int zi = zones.Find(zone);
                    if (zi < 0) {
                        zi = int(zones.Length);
                        zones.InsertLast(zone);
                        RankPlot@ p = RankPlot();
                        p.zone = zone;
                        plots.InsertLast(p);
                        t0s.InsertLast(when); tmins.InsertLast(when); tmaxs.InsertLast(when);
                        pmins.InsertLast(pos); pmaxs.InsertLast(pos);
                        rmins.InsertLast(rn); rmaxs.InsertLast(rn);
                        fmins.InsertLast(fn); fmaxs.InsertLast(fn);
                        latestPos.InsertLast("");
                    }
                    uint z = uint(zi);
                    RankPlot@ p = plots[z];
                    p.s.Add(float(when - t0s[z]), float(rn), float(fn), float(pos));
                    p.s.tips.InsertLast("#" + pos + (sc > 0 ? "\n" + Fmt::Race(sc) : "") + "\n" + Fmt::Stamp(when) + "\nRun " + rn + "  Finish " + fn);
                    if (when < tmins[z]) tmins[z] = when;
                    if (when > tmaxs[z]) tmaxs[z] = when;
                    if (pos < pmins[z]) pmins[z] = pos;
                    if (pos > pmaxs[z]) pmaxs[z] = pos;
                    if (rn < rmins[z]) rmins[z] = rn;
                    if (rn > rmaxs[z]) rmaxs[z] = rn;
                    if (fn < fmins[z]) fmins[z] = fn;
                    if (fn > fmaxs[z]) fmaxs[z] = fn;
                    latestPos[z] = "#" + pos + (sc > 0 ? "  (" + Fmt::Race(sc) + ")" : "");
                }
                for (uint z = 0; z < zones.Length; z++) {
                    d.Sum(zones[z].Length > 0 ? zones[z] : "Zone", latestPos[z]);
                    RankPlot@ p = plots[z];
                    if (p.s.tips.Length < 2) continue;
                    Ticks::Date(t0s[z], tmins[z], tmaxs[z], p.x.m[XMODE_DATE]);
                    OrdinalAxis(double(rmins[z]), double(rmaxs[z]), p.x.m[XMODE_RUN]);
                    OrdinalAxis(double(fmins[z]), double(fmaxs[z]), p.x.m[XMODE_FINISH]);
                    double pad = double(pmaxs[z] - pmins[z]) * 0.1;
                    if (pad < 1) pad = 1;
                    double lo = double(pmins[z]) - pad;
                    if (lo < 1) lo = 1;
                    Ticks::Int(lo, double(pmaxs[z]) + pad, p.y);
                    d.rankPlots.InsertLast(p);
                }
            }
            PerfYield();
            if (token != mapToken) return;

            // runs, newest first, in pages of 500 so no statement stays open across a yield
            int64 beforeId = int64(1) << 62;
            while (true) {
                uint got = 0;
                {
                auto st = Db::db.Prepare(SQL_W_RUNS);
                st.Bind(1, uid);
                st.Bind(2, beforeId);
                while (st.NextRow()) {
                    got++;
                    int64 id = st.GetColumnInt64("id");
                    beforeId = id;
                    TextRow@ r = TextRow();
                    string date = Fmt::Stamp(st.GetColumnInt64("started_at"));
                    r.c.InsertLast(date);
                    r.c.InsertLast(st.GetColumnString("end_reason"));
                    r.c.InsertLast(Fmt::Race(st.GetColumnInt64("duration_ms")));
                    r.c.InsertLast(Fmt::Race(st.GetColumnInt64("fin")));
                    r.c.InsertLast(Fmt::Race(st.GetColumnInt64("nr")));
                    r.c.InsertLast(Fmt::Count(st.GetColumnInt64("max_cp")));
                    r.c.InsertLast(Fmt::Count(st.GetColumnInt64("respawns")));
                    r.c.InsertLast(st.GetColumnInt64("is_pb") != 0 ? "PB" : "");
                    int64 wr = st.GetColumnInt64("wr");
                    r.c.InsertLast(wr > 0 ? "#" + wr : "-");
                    int64 act = st.GetColumnInt64("act");
                    r.c.InsertLast(act >= 0 ? Fmt::Timer(act) : "-");
                    r.c.InsertLast(Fmt::Distance(st.GetColumnDouble("dist")));
                    d.runs.InsertLast(r);
                    d.runIds.InsertLast(id);
                    d.runSel.InsertLast(date + "##r" + id);
                }
                }
                PerfYield();
                if (token != mapToken) return;
                if (got < 500) break;
            }

            // checkpoints: passes, resets by highest CP, respawns by CP
            {
                array<int64> rstBy;
                array<int64> respBy;
                {
                    auto st = Db::db.Prepare(SQL_W_RESETS_BY_CP);
                    st.Bind(1, uid);
                    while (st.NextRow()) {
                        int64 cp = st.GetColumnInt64("cp");
                        if (cp < 0 || cp > 10000) continue;
                        while (rstBy.Length <= uint(cp)) rstBy.InsertLast(0);
                        rstBy[uint(cp)] = st.GetColumnInt64("n");
                    }
                }
                {
                    auto st = Db::db.Prepare(SQL_W_RESPAWNS_BY_CP);
                    st.Bind(1, uid);
                    while (st.NextRow()) {
                        int64 cp = st.GetColumnInt64("cp");
                        if (cp < 0 || cp > 10000) continue;
                        while (respBy.Length <= uint(cp)) respBy.InsertLast(0);
                        respBy[uint(cp)] = st.GetColumnInt64("n");
                    }
                }
                array<TextRow@> passRows;
                array<int64> passCp;
                {
                    auto st = Db::db.Prepare(SQL_W_CPS);
                    st.Bind(1, uid);
                    while (st.NextRow()) {
                        int64 cp = st.GetColumnInt64("cp");
                        TextRow@ r = TextRow();
                        r.c.InsertLast(st.GetColumnInt64("is_fin") != 0 ? cp + " (finish)" : "" + cp);
                        r.c.InsertLast(Fmt::Count(st.GetColumnInt64("n")));
                        r.c.InsertLast(Fmt::Race(st.GetColumnInt64("best")));
                        r.c.InsertLast(Fmt::Race(st.GetColumnInt64("avg")));
                        r.c.InsertLast(Fmt::Speed(st.GetColumnDouble("aspd")));
                        r.c.InsertLast(Fmt::Speed(st.GetColumnDouble("mspd")));
                        passRows.InsertLast(r);
                        passCp.InsertLast(cp);
                    }
                }
                int64 maxCp = int64(rstBy.Length) - 1;
                if (int64(respBy.Length) - 1 > maxCp) maxCp = int64(respBy.Length) - 1;
                for (uint i = 0; i < passCp.Length; i++) if (passCp[i] > maxCp) maxCp = passCp[i];
                for (int64 cp = 0; cp <= maxCp; cp++) {
                    int pi = passCp.Find(cp);
                    int64 nr = 0;
                    int64 np = 0;
                    if (uint(cp) < rstBy.Length) nr = rstBy[uint(cp)];
                    if (uint(cp) < respBy.Length) np = respBy[uint(cp)];
                    if (pi < 0 && nr == 0 && np == 0) continue;
                    TextRow@ r;
                    if (pi >= 0) {
                        @r = passRows[uint(pi)];
                    } else {
                        @r = TextRow();
                        r.c.InsertLast("" + cp);
                        for (uint k = 0; k < 5; k++) r.c.InsertLast("-");
                    }
                    r.c.InsertLast(Fmt::Count(nr));
                    r.c.InsertLast(Fmt::Count(np));
                    d.cps.InsertLast(r);
                }
                // bars (CP 0 = start)
                BuildBars(rstBy, d.resets, d.resetsTips, d.resetsX, d.resetsY, d.resetsOk);
                BuildBars(respBy, d.respawns, d.respawnsTips, d.respawnsX, d.respawnsY, d.respawnsOk);
            }
            PerfYield();
            if (token != mapToken) return;

            // 3D positions: reset / respawn dots, the stored driven line, the CP markers and a ground grid
            {
                PosBounds@ b = PosBounds();
                uint dots = 0;
                {
                    auto st = Db::db.Prepare(SQL_W_POSITIONS);
                    st.Bind(1, uid);
                    st.Bind(2, uid);
                    while (st.NextRow()) {
                        float x = float(st.GetColumnDouble("x"));
                        float y = float(st.GetColumnDouble("y"));
                        float z = float(st.GetColumnDouble("z"));
                        bool isReset = st.GetColumnInt64("kind") == 0;
                        PosSeries@ ser = d.posRespawns;
                        if (isReset) @ser = d.posResets;
                        ser.Add(x, y, z);
                        int64 cp = st.GetColumnInt64("cp");
                        int oi = RunIndex(ordIds, st.GetColumnInt64("run_id"));
                        ser.tips.InsertLast((isReset ? "Reset" : "Respawn") + (cp >= 0 ? "\nCP " + cp : "") + "\n" + Fmt::Speed(st.GetColumnDouble("spd")) + (oi >= 0 ? "\nRun " + (oi + 1) : ""));
                        b.Add(x, y, z);
                        dots++;
                    }
                }
                {
                    auto st = Db::db.Prepare(SQL_W_CP_POS);
                    st.Bind(1, uid);
                    while (st.NextRow()) {
                        float x = float(st.GetColumnDouble("x"));
                        float y = float(st.GetColumnDouble("y"));
                        float z = float(st.GetColumnDouble("z"));
                        d.posCps.Add(x, y, z);
                        d.posCps.tips.InsertLast(st.GetColumnInt64("is_fin") != 0 ? "Finish" : "CP " + st.GetColumnInt64("cp"));
                        b.Add(x, y, z);
                    }
                }
                string points;
                string caption;
                {
                    auto st = Db::db.Prepare(SQL_W_PATH);
                    st.Bind(1, uid);
                    if (st.NextRow()) {
                        points = st.GetColumnString("points");
                        if (st.GetColumnInt64("finished") != 0) caption = "Line: best finish " + Fmt::Race(st.GetColumnInt64("fin"));
                        else {
                            int64 cp = st.GetColumnInt64("cp");
                            caption = "Line: furthest run (" + (cp > 0 ? "CP " + cp : "no CP") + ")";
                        }
                    }
                }
                PerfYield();
                if (token != mapToken) return;
                // "x,y,z;x,y,z|x,y,z;..." (see PathBuf::Encode)
                if (points.Length > 0) {
                    auto segs = points.Split("|");
                    uint parsed = 0;
                    for (uint s = 0; s < segs.Length; s++) {
                        auto pts = segs[s].Split(";");
                        PosSeries@ line = PosSeries();
                        for (uint k = 0; k < pts.Length; k++) {
                            auto c = pts[k].Split(",");
                            if (c.Length < 3) continue;
                            float x = Text::ParseFloat(c[0]);
                            float y = Text::ParseFloat(c[1]);
                            float z = Text::ParseFloat(c[2]);
                            line.Add(x, y, z);
                            b.Add(x, y, z);
                            parsed++;
                            if (parsed % 512 == 0) {
                                PerfYield();
                                if (token != mapToken) return;
                            }
                        }
                        if (line.x.Length >= 2) d.posPath.InsertLast(line);
                    }
                }
                if (d.posPath.Length > 0) {
                    PosSeries@ first = d.posPath[0];
                    d.posStart.Add(first.x[0], first.y[0], first.z[0]);
                    d.posStart.tips.InsertLast("Start");
                    d.posCaption = caption;
                }
                d.posOk = d.posPath.Length > 0 || dots >= 2;
                if (d.posOk) BuildGround(d, b);
            }
            PerfYield();
            if (token != mapToken) return;

            // sessions
            {
                auto st = Db::db.Prepare(SQL_W_SESSIONS);
                st.Bind(1, uid);
                st.Bind(2, uid);
                while (st.NextRow()) {
                    TextRow@ r = TextRow();
                    r.c.InsertLast(Fmt::Stamp(st.GetColumnInt64("started_at")));
                    r.c.InsertLast(st.GetColumnString("mode"));
                    r.c.InsertLast(st.GetColumnString("gm"));
                    r.c.InsertLast(Fmt::Name(st.GetColumnString("srv")));
                    r.c.InsertLast(Fmt::Timer(st.GetColumnInt64("wall")));
                    r.c.InsertLast(Fmt::Timer(st.GetColumnInt64("active")));
                    r.c.InsertLast(Fmt::Count(st.GetColumnInt64("runs")));
                    r.c.InsertLast(Fmt::Count(st.GetColumnInt64("fin")));
                    d.sessions.InsertLast(r);
                }
            }
        } catch {
            Db::Fail("LoadMap", getExceptionInfo());
            return;
        }
        if (token != mapToken) return;
        PerfEnd();
        StatsWindow::OnMapLoaded(d);
    }

    // index of id in ids (ascending), -1 when absent
    int RunIndex(array<int64>@ ids, int64 id) {
        int lo = 0;
        int hi = int(ids.Length) - 1;
        while (lo <= hi) {
            int mid = (lo + hi) / 2;
            int64 v = ids[uint(mid)];
            if (v == id) return mid;
            if (v < id) lo = mid + 1;
            else hi = mid - 1;
        }
        return -1;
    }

    // Ground grid at the lowest altitude on multiples of 32 m (step 32 k, at most ~12 lines per direction),
    // and the view centre (centre of the 3D bounds of points and grid); then the top view.
    void BuildGround(MapData@ d, PosBounds@ b) {
        float span = Math::Max(b.x1 - b.x0, b.z1 - b.z0);
        float step = 32.0f * Math::Max(1.0f, Math::Ceil(span / (32.0f * 9.0f)));
        float gx0 = Math::Floor(b.x0 / step) * step;
        float gx1 = Math::Ceil(b.x1 / step) * step;
        float gz0 = Math::Floor(b.z0 / step) * step;
        float gz1 = Math::Ceil(b.z1 / step) * step;
        if (gx1 <= gx0) gx1 = gx0 + step;
        if (gz1 <= gz0) gz1 = gz0 + step;
        float gy = b.y0;
        // one polyline per direction, alternating so the connectors run along the border lines
        uint nx = uint(Math::Round((gx1 - gx0) / step)) + 1;
        for (uint i = 0; i < nx; i++) {
            float x = gx0 + float(i) * step;
            bool fwd = i % 2 == 0;
            d.posGridX.Add(x, gy, fwd ? gz0 : gz1);
            d.posGridX.Add(x, gy, fwd ? gz1 : gz0);
        }
        uint nz = uint(Math::Round((gz1 - gz0) / step)) + 1;
        for (uint i = 0; i < nz; i++) {
            float z = gz0 + float(i) * step;
            bool fwd = i % 2 == 0;
            d.posGridZ.Add(fwd ? gx0 : gx1, gy, z);
            d.posGridZ.Add(fwd ? gx1 : gx0, gy, z);
        }
        d.posCx = (gx0 + gx1) / 2;
        d.posCy = (b.y0 + b.y1) / 2;
        d.posCz = (gz0 + gz1) / 2;
        Project(d, 0.0f, 90.0f);
    }

    // Re-projects every positions series in place for yaw / pitch in degrees (pitch 90 = top view) and records
    // the projected bounds. O(n); called on load and when the view changes, never per frame otherwise.
    void Project(MapData@ d, float yaw, float pitch) {
        float cosY = Math::Cos(Math::ToRad(yaw));
        float sinY = Math::Sin(Math::ToRad(yaw));
        float cosP = 0.0f;
        float sinP = 1.0f;
        if (pitch < 90.0f) {
            cosP = Math::Cos(Math::ToRad(pitch));
            sinP = Math::Sin(Math::ToRad(pitch));
        }
        d.projB.Reset();
        d.posGridX.Project(d.posCx, d.posCy, d.posCz, cosY, sinY, cosP, sinP, d.projB);
        d.posGridZ.Project(d.posCx, d.posCy, d.posCz, cosY, sinY, cosP, sinP, d.projB);
        for (uint i = 0; i < d.posPath.Length; i++) d.posPath[i].Project(d.posCx, d.posCy, d.posCz, cosY, sinY, cosP, sinP, d.projB);
        d.posCps.Project(d.posCx, d.posCy, d.posCz, cosY, sinY, cosP, sinP, d.projB);
        d.posStart.Project(d.posCx, d.posCy, d.posCz, cosY, sinY, cosP, sinP, d.projB);
        d.posResets.Project(d.posCx, d.posCy, d.posCz, cosY, sinY, cosP, sinP, d.projB);
        d.posRespawns.Project(d.posCx, d.posCy, d.posCz, cosY, sinY, cosP, sinP, d.projB);
        d.projYaw = yaw;
        d.projPitch = pitch;
    }

    // integer axis over run # / finish # values, padded
    void OrdinalAxis(double lo, double hi, PlotAxis@ ax) {
        double pad = (hi - lo) * 0.04;
        if (pad < 0.5) pad = 0.5;
        Ticks::Int(lo - pad, hi + pad, ax);
    }

    // extends a stairs line to lastX at its last value
    void CarryLine(PlotSeries@ s, float lastX) {
        uint n = s.xs.Length;
        if (n == 0 || lastX <= s.xs[n - 1]) return;
        s.xs.InsertLast(lastX);
        s.ys.InsertLast(s.ys[n - 1]);
    }

    void BuildBars(array<int64>@ counts, PlotSeries@ s, array<string>@ tips, PlotAxis@ ax, PlotAxis@ ay, bool &out ok) {
        int64 total = 0;
        int64 top = 0;
        for (uint i = 0; i < counts.Length; i++) {
            s.xs.InsertLast(float(i));
            s.ys.InsertLast(float(counts[i]));
            tips.InsertLast("CP " + i + "\n" + counts[i]);
            total += counts[i];
            if (counts[i] > top) top = counts[i];
        }
        ok = total > 0;
        if (!ok) return;
        double last = double(counts.Length) - 1;
        Ticks::Int(-0.5, last + 0.5, ax);
        if (last <= 15) {
            // one tick per CP
            ax.v.Resize(0);
            ax.l.Resize(0);
            for (uint i = 0; i < counts.Length; i++) {
                ax.v.InsertLast(double(i));
                ax.l.InsertLast("" + i);
            }
        }
        Ticks::Int(0, double(top) * 1.15 + 0.5, ay);
    }

    // ---- events of one run ----
    uint eventsToken = 0;
    int64 eventsRun = -1;

    void LoadEvents(int64 runId) {
        eventsToken++;
        eventsRun = runId;
        startnew(LoadEventsCoro);
    }

    void LoadEventsCoro() {
        uint token = eventsToken;
        int64 runId = eventsRun;
        if (!Db::ok) return;
        array<TextRow@> rows;
        try {
            auto st = Db::db.Prepare(SQL_W_EVENTS);
            st.Bind(1, runId);
            while (st.NextRow()) {
                TextRow@ r = TextRow();
                r.c.InsertLast(st.GetColumnString("type"));
                int64 cp = st.GetColumnInt64("cp");
                int64 lap = st.GetColumnInt64("lap");
                r.c.InsertLast(cp >= 0 ? "" + cp : "-");
                r.c.InsertLast(lap >= 0 ? "" + lap : "-");
                r.c.InsertLast(Fmt::Race(st.GetColumnInt64("race")));
                r.c.InsertLast(Fmt::Speed(st.GetColumnDouble("spd")));
                r.c.InsertLast(Fmt::Speed(st.GetColumnDouble("fspd")));
                double x = st.GetColumnDouble("x");
                if (x > NULL_REAL + 1) {
                    r.c.InsertLast(Text::Format("%.0f", x) + ", " + Text::Format("%.0f", st.GetColumnDouble("y")) + ", " + Text::Format("%.0f", st.GetColumnDouble("z")));
                } else {
                    r.c.InsertLast("-");
                }
                rows.InsertLast(r);
            }
        } catch {
            Db::Fail("LoadEvents", getExceptionInfo());
            return;
        }
        if (token != eventsToken) return;
        StatsWindow::OnEventsLoaded(runId, rows);
    }
}
