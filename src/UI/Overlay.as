// One HUD row. Adding a stat = one small subclass + one entry in Overlay::rows.
// Refresh() rebuilds the cached `text` only when the shown value (or a format setting) changes.
class StatRow {
    string label;
    string text;

    StatRow(const string &in l) { label = l; }

    StatVisibility Vis() { return StatVisibility::Hidden; }
    void Invalidate() {}
    void Refresh() {}
}

// Total (+ optional session) value; times shown as H:MM:SS(.d).
class TotalRow : StatRow {
    bool isTime;
    int64 shownTotal = -1;
    int64 shownSess = -1;
    bool shownWithSess = false;
    int shownDec = -1;
    bool shownHours = false;

    TotalRow(const string &in l, bool time) {
        super(l);
        isTime = time;
    }

    int64 Total() { return 0; }
    int64 Session() { return 0; }

    void Invalidate() override { shownTotal = -1; }

    void Refresh() override {
        int64 t = Total();
        int64 s = Session();
        int dec = isTime ? Math::Clamp(S_TimerDecimals, 0, 3) : 0;
        if (isTime) {
            // compare at the displayed resolution only
            int64 unit = dec == 0 ? 1000 : dec == 1 ? 100 : dec == 2 ? 10 : 1;
            t = t / unit * unit;
            s = s / unit * unit;
        }
        if (t == shownTotal && s == shownSess && shownWithSess == S_ShowSession
            && dec == shownDec && shownHours == S_TimerHours) return;
        shownTotal = t;
        shownSess = s;
        shownWithSess = S_ShowSession;
        shownDec = dec;
        shownHours = S_TimerHours;
        text = isTime ? Fmt::Timer(t, dec, S_TimerHours) : ("" + t);
        if (S_ShowSession) text += "  (" + (isTime ? Fmt::Timer(s, dec, S_TimerHours) : ("" + s)) + ")";
    }
}

// A single race time (m:ss.mmm with the configured decimals), or "-" when unknown.
class RaceTimeRow : StatRow {
    int64 shown = -2;
    int shownDec = -1;

    RaceTimeRow(const string &in l) { super(l); }

    int64 Value() { return -1; }

    void Invalidate() override { shown = -2; }

    void Refresh() override {
        int64 v = Value();
        if (v == shown && shownDec == S_FinishDecimals) return;
        shown = v;
        shownDec = S_FinishDecimals;
        text = v > 0 ? Fmt::Race(v, S_FinishDecimals) : "-";
    }
}

class WallRow : TotalRow {
    WallRow() { super("Time on map", true); }
    StatVisibility Vis() override { return S_VisWall; }
    int64 Session() override { return g_map.timers.WallMs(Time::Now); }
    int64 Total() override { return g_map.stored.wallMs + Session(); }
}

class ActiveRow : TotalRow {
    ActiveRow() { super("Driving time", true); }
    StatVisibility Vis() override { return S_VisActive; }
    int64 Session() override { return g_map.timers.activeMs; }
    int64 Total() override { return g_map.stored.activeMs + Session(); }
}

class RaceRow : TotalRow {
    RaceRow() { super("Race time", true); }
    StatVisibility Vis() override { return S_VisRace; }
    int64 Session() override { return g_map.LiveRaceMs() - g_map.stored.raceMs; }
    int64 Total() override { return g_map.LiveRaceMs(); }
}

class RunsRow : TotalRow {
    RunsRow() { super("Runs", false); }
    StatVisibility Vis() override { return S_VisRuns; }
    int64 Session() override { return g_map.sess.runs; }
    int64 Total() override { return g_map.stored.runs + Session(); }
}

class FinishesRow : TotalRow {
    FinishesRow() { super("Finishes", false); }
    StatVisibility Vis() override { return S_VisFinishes; }
    int64 Session() override { return g_map.sess.finishes; }
    int64 Total() override { return g_map.stored.finishes + Session(); }
}

class ResetsRow : TotalRow {
    ResetsRow() { super("Resets", false); }
    StatVisibility Vis() override { return S_VisResets; }
    int64 Session() override { return g_map.sess.resets; }
    int64 Total() override { return g_map.stored.resets + Session(); }
}

class RespawnsRow : TotalRow {
    RespawnsRow() { super("Respawns", false); }
    StatVisibility Vis() override { return S_VisRespawns; }
    int64 Session() override { return g_map.sess.respawns; }
    int64 Total() override { return g_map.stored.respawns + Session(); }
}

class PbRow : RaceTimeRow {
    PbRow() { super("PB"); }
    StatVisibility Vis() override { return S_VisPb; }
    int64 Value() override { return g_map.best; }
}

class NoRespRow : RaceTimeRow {
    NoRespRow() { super("Best no-respawn"); }
    StatVisibility Vis() override { return S_VisNoResp; }
    int64 Value() override { return g_map.hist.bestNoRespMs; }
}

class LastFinishRow : RaceTimeRow {
    LastFinishRow() { super("Last finish"); }
    StatVisibility Vis() override { return S_VisLastFinish; }
    int64 Value() override { return g_map.hist.lastFinishMs; }
}

class AvgFinishRow : RaceTimeRow {
    AvgFinishRow() { super("Avg finish"); }
    StatVisibility Vis() override { return S_VisAvgFinish; }
    int64 Value() override { return g_map.hist.AvgFinishMs(); }
}

class FirstFinishRow : StatRow {
    int64 shown = -2;
    int shownDec = -1;
    bool shownDate = false;
    FirstFinishRow() { super("First finish"); }
    StatVisibility Vis() override { return S_VisFirstFinish; }
    void Invalidate() override { shown = -2; }
    void Refresh() override {
        int64 v = g_map.hist.firstFinishMs;
        if (v == shown && shownDec == S_FinishDecimals && shownDate == S_FirstFinishDate) return;
        shown = v;
        shownDec = S_FinishDecimals;
        shownDate = S_FirstFinishDate;
        if (v <= 0) { text = "-"; return; }
        text = Fmt::Race(v, S_FinishDecimals);
        if (S_FirstFinishDate) text += "  " + g_map.hist.firstFinishDate;
    }
}

// Latest known position in the zone chosen in the settings, and the time it belongs to.
class RankRow : StatRow {
    uint shownNonce = 0;
    int shownZone = -1;
    int shownDec = -1;
    RankRow() { super("Rank"); }
    StatVisibility Vis() override { return S_VisWorldRank; }
    void Invalidate() override { shownZone = -1; }
    void Refresh() override {
        MapHistory@ h = g_map.hist;
        int zone = int(S_RankZone);
        if (shownZone == zone && shownNonce == h.rankNonce && shownDec == S_FinishDecimals) return;
        shownZone = zone;
        shownNonce = h.rankNonce;
        shownDec = S_FinishDecimals;
        uint z = uint(Math::Clamp(zone, 0, int(NB_ZONES) - 1));
        if (h.zonePos[z] < 1) { text = "-"; return; }
        text = "#" + h.zonePos[z];
        if (h.zoneScore[z] > 0) text += "  (" + Fmt::Race(h.zoneScore[z], S_FinishDecimals) + ")";
    }
}

namespace Overlay {
    array<StatRow@> rows = {
        WallRow(), ActiveRow(), RaceRow(), RunsRow(), FinishesRow(), ResetsRow(), RespawnsRow(),
        PbRow(), NoRespRow(), FirstFinishRow(), LastFinishRow(), AvgFinishRow(), RankRow()
    };

    void Invalidate() {
        for (uint i = 0; i < rows.Length; i++) rows[i].Invalidate();
    }

    bool IsShown(StatVisibility v, bool overlay) {
        return v == StatVisibility::Always || (v == StatVisibility::OpenplanetOverlayOnly && overlay);
    }

    int WindowFlags(bool overlay) {
        int flags = UI::WindowFlags::NoTitleBar | UI::WindowFlags::NoCollapse
                  | UI::WindowFlags::AlwaysAutoResize | UI::WindowFlags::NoDocking;
        if (S_LockWindow) flags |= UI::WindowFlags::NoMove;
        if (!overlay) flags |= UI::WindowFlags::NoInputs;
        return flags;
    }

    void Render() {
        if (!S_WindowVisible || !S_Enabled) return;
        if (S_HideWithGameUI && !UI::IsGameUIVisible()) return;
        bool overlay = UI::IsOverlayShown();
        int flags = WindowFlags(overlay);

        if (!g_map.active) {
            // only when online tracking is switched off
            if (!g_map.onlineUntracked || !overlay) return;
            UI::SetNextWindowPos(200, 200, UI::Cond::FirstUseEver);
            UI::SetNextWindowBgAlpha(S_BgOpacity);
            if (UI::Begin("Stats++", flags)) {
                UI::TextDisabled("Online - not tracked");
            }
            UI::End();
            return;
        }

        bool any = false;
        for (uint i = 0; i < rows.Length; i++) {
            if (IsShown(rows[i].Vis(), overlay)) { any = true; break; }
        }
        if (!any) return;

        UI::SetNextWindowPos(200, 200, UI::Cond::FirstUseEver);
        UI::SetNextWindowBgAlpha(S_BgOpacity);
        vec4 outline = vec4(S_OutlineColor.x, S_OutlineColor.y, S_OutlineColor.z, S_OutlineOpacity);
        bool winOutline = S_OutlineMode == OutlineMode::Window;
        bool rowOutline = S_OutlineMode == OutlineMode::EachRow;
        if (winOutline) {
            // the window border is drawn inside Begin(), so the style only needs to cover that call
            UI::PushStyleVar(UI::StyleVar::WindowBorderSize, S_OutlineWidth);
            UI::PushStyleColor(UI::Col::Border, outline);
        }
        bool visible = UI::Begin("Stats++", flags);
        if (winOutline) {
            UI::PopStyleColor();
            UI::PopStyleVar();
        }
        if (visible) {
            UI::PushFontSize(S_FontSize);
            if (S_ShowMapName) UI::Text(g_map.mapNameUi);
            int cols = S_ShowLabels ? 2 : 1;
            int tflags = UI::TableFlags::SizingFixedFit;
            if (rowOutline) {
                // table borders are always 1 px wide
                tflags |= UI::TableFlags::BordersH | UI::TableFlags::BordersOuterV;
                UI::PushStyleColor(UI::Col::TableBorderLight, outline);
                UI::PushStyleColor(UI::Col::TableBorderStrong, outline);
            }
            if (UI::BeginTable("tms_stats", cols, tflags)) {
                for (uint i = 0; i < rows.Length; i++) {
                    StatRow@ r = rows[i];
                    if (!IsShown(r.Vis(), overlay)) continue;
                    r.Refresh();
                    UI::TableNextRow();
                    if (S_ShowLabels) {
                        UI::TableNextColumn();
                        UI::PushStyleColor(UI::Col::Text, S_LabelColor);
                        UI::Text(r.label);
                        UI::PopStyleColor();
                    }
                    UI::TableNextColumn();
                    UI::PushStyleColor(UI::Col::Text, S_ValueColor);
                    UI::Text(r.text);
                    UI::PopStyleColor();
                }
                UI::EndTable();
            }
            if (rowOutline) UI::PopStyleColor(2);
            UI::PopFontSize();
        }
        UI::End();
    }
}
