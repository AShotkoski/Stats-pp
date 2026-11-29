// HUD string formatting. Called when a value is changed

namespace Fmt 
{
    // "\$z" stops name leaking into the next str
    const string RESET = "\\$z";

    // Map name with retained formatting
    string Name(const string &in raw) {
        return Text::OpenplanetFormatCodes(raw) + RESET;
    }

    // Fraction digits of a millisecond value, truncated 
    string Frac(int64 ms, int decimals) 
    {
        if (decimals <= 0)
            return "";
        if (decimals > 3)
            decimals = 3;
        return "." + Text::Format("%03d", int(ms % 1000)).SubStr(0, decimals);
    }

    // Timer: H:MM:SS(.d);
    string Timer(int64 ms, int decimals = 0, bool forceHours = false) 
    {
        if (ms < 0)
            ms = 0;

        int64 sec = ms / 1000;
        int64 h = sec / 3600;
        int m = int((sec / 60) % 60);
        int s = int(sec % 60);

        string r;
        if (h > 0 || forceHours) r = "" + h + ":" + Text::Format("%02d", m) + ":" + Text::Format("%02d", s);
        else r = "" + m + ":" + Text::Format("%02d", s);

        return r + Frac(ms, decimals);
    }

    // Race time: m:ss.mmm (h:mm:ss.mmm past an hour), "-" when unknown.
    string Race(int64 ms, int decimals = 3) 
    {
        if (ms < 0)
            return "-";

        int64 sec = ms / 1000;
        int64 h = sec / 3600;

        int m = int((sec / 60) % 60);
        int s = int(sec % 60);

        string r;
        if (h > 0) r = "" + h + ":" + Text::Format("%02d", m) + ":" + Text::Format("%02d", s);
        else r = "" + m + ":" + Text::Format("%02d", s);
        
        return r + Frac(ms, decimals);
    }
}

// represents a single overlay row
// Refresh() rebuilds the cached `text` only when the shown value (or a format setting) changes.
class StatRow
{
    StatRow(const string &in l) { label = l; }

    e_StatVis Vis() { return e_StatVis::Hidden; }
    void Invalidate() {}
    void Refresh() {}

    string label;
    string text;
}

// Total is a stat row
class TotalRow : StatRow 
{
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

    void Refresh() override 
    {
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
    e_StatVis Vis() override { return S_VisWall; }
    int64 Session() override { return g_map.timers.WallMs(Time::Now); }
    int64 Total() override { return g_map.stored.wallMs + Session(); }
}

class ActiveRow : TotalRow {
    ActiveRow() { super("Driving time", true); }
    e_StatVis Vis() override { return S_VisActive; }
    int64 Session() override { return g_map.timers.activeMs; }
    int64 Total() override { return g_map.stored.activeMs + Session(); }
}

class RaceRow : TotalRow {
    RaceRow() { super("Race time", true); }
    e_StatVis Vis() override { return S_VisRace; }
    int64 Session() override { return g_map.LiveRaceMs() - g_map.stored.raceMs; }
    int64 Total() override { return g_map.LiveRaceMs(); }
}

class RunsRow : TotalRow {
    RunsRow() { super("Runs", false); }
    e_StatVis Vis() override { return S_VisRuns; }
    int64 Session() override { return g_map.sess.runs; }
    int64 Total() override { return g_map.stored.runs + Session(); }
}

class FinishesRow : TotalRow {
    FinishesRow() { super("Finishes", false); }
    e_StatVis Vis() override { return S_VisFinishes; }
    int64 Session() override { return g_map.sess.finishes; }
    int64 Total() override { return g_map.stored.finishes + Session(); }
}

class ResetsRow : TotalRow {
    ResetsRow() { super("Resets", false); }
    e_StatVis Vis() override { return S_VisResets; }
    int64 Session() override { return g_map.sess.resets; }
    int64 Total() override { return g_map.stored.resets + Session(); }
}

class RespawnsRow : TotalRow {
    RespawnsRow() { super("Respawns", false); }
    e_StatVis Vis() override { return S_VisRespawns; }
    int64 Session() override { return g_map.sess.respawns; }
    int64 Total() override { return g_map.stored.respawns + Session(); }
}

class PbRow : RaceTimeRow {
    PbRow() { super("PB"); }
    e_StatVis Vis() override { return S_VisPb; }
    int64 Value() override { return g_map.best; }
}

class NoRespRow : RaceTimeRow {
    NoRespRow() { super("Best no-respawn"); }
    e_StatVis Vis() override { return S_VisNoResp; }
    int64 Value() override { return g_map.hist.bestNoRespMs; }
}

class LastFinishRow : RaceTimeRow {
    LastFinishRow() { super("Last finish"); }
    e_StatVis Vis() override { return S_VisLastFinish; }
    int64 Value() override { return g_map.hist.lastFinishMs; }
}

class AvgFinishRow : RaceTimeRow {
    AvgFinishRow() { super("Avg finish"); }
    e_StatVis Vis() override { return S_VisAvgFinish; }
    int64 Value() override { return g_map.hist.AvgFinishMs(); }
}

class FirstFinishRow : StatRow {
    int64 shown = -2;
    int shownDec = -1;
    bool shownDate = false;
    FirstFinishRow() { super("First finish"); }
    e_StatVis Vis() override { return S_VisFirstFinish; }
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

namespace Overlay {
    array<StatRow@> rows = {
        WallRow(), ActiveRow(), RaceRow(), RunsRow(), FinishesRow(), ResetsRow(), RespawnsRow(),
        PbRow(), NoRespRow(), FirstFinishRow(), LastFinishRow(), AvgFinishRow()
    };

    void Invalidate() {
        for (uint i = 0; i < rows.Length; i++) rows[i].Invalidate();
    }

    bool IsShown(e_StatVis v, bool overlay) {
        return v == e_StatVis::Always || (v == e_StatVis::OpenplanetOverlayOnly && overlay);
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

// Settings > Stats++ > Overlay: one line per HUD row with Always / F3 only / Hidden buttons.
[SettingsTab name="Overlay" icon="Eye"]
void RenderOverlaySettingsTab() {
    OverlaySettings::Render();
}

namespace OverlaySettings {
    array<string> NAMES = {"Time on map", "Driving time", "Race time", "Runs", "Finishes", "Resets",
                           "Respawns", "PB", "Best no-respawn", "First finish", "Last finish", "Avg finish"};
    array<string> btnAlways;
    array<string> btnF3;
    array<string> btnHidden;

    vec4 ACTIVE = vec4(0.16f, 0.45f, 0.82f, 1.0f);
    vec4 ACTIVE_HOVER = vec4(0.22f, 0.53f, 0.90f, 1.0f);
    const float BTN_W = 90.0f;

    // button labels with unique ids, built once
    void Init() {
        if (btnAlways.Length == NAMES.Length) return;
        for (uint i = 0; i < NAMES.Length; i++) {
            btnAlways.InsertLast("Always##a" + i);
            btnF3.InsertLast("F3 only##f" + i);
            btnHidden.InsertLast("Hidden##h" + i);
        }
    }

    bool Choice(const string &in label, bool active) {
        if (active) {
            UI::PushStyleColor(UI::Col::Button, ACTIVE);
            UI::PushStyleColor(UI::Col::ButtonHovered, ACTIVE_HOVER);
            UI::PushStyleColor(UI::Col::ButtonActive, ACTIVE_HOVER);
        }
        bool clicked = UI::Button(label, vec2(BTN_W, 0));
        if (active) UI::PopStyleColor(3);
        return clicked;
    }

    e_StatVis Row(uint i, e_StatVis v) {
        UI::TableNextRow();
        UI::TableNextColumn();
        UI::AlignTextToFramePadding();
        UI::Text(NAMES[i]);
        UI::TableNextColumn();
        if (Choice(btnAlways[i], v == e_StatVis::Always)) v = e_StatVis::Always;
        UI::TableNextColumn();
        if (Choice(btnF3[i], v == e_StatVis::OpenplanetOverlayOnly)) v = e_StatVis::OpenplanetOverlayOnly;
        UI::TableNextColumn();
        if (Choice(btnHidden[i], v == e_StatVis::Hidden)) v = e_StatVis::Hidden;
        return v;
    }

    void Render() {
        Init();
        if (!UI::BeginTable("statspp_overlay_rows", 4, UI::TableFlags::SizingFixedFit | UI::TableFlags::RowBg)) return;
        UI::TableSetupColumn("HUD row");
        UI::TableSetupColumn("Always");
        UI::TableSetupColumn("F3 only");
        UI::TableSetupColumn("Hidden");
        UI::TableHeadersRow();
        S_VisWall = Row(0, S_VisWall);
        S_VisActive = Row(1, S_VisActive);
        S_VisRace = Row(2, S_VisRace);
        S_VisRuns = Row(3, S_VisRuns);
        S_VisFinishes = Row(4, S_VisFinishes);
        S_VisResets = Row(5, S_VisResets);
        S_VisRespawns = Row(6, S_VisRespawns);
        S_VisPb = Row(7, S_VisPb);
        S_VisNoResp = Row(8, S_VisNoResp);
        S_VisFirstFinish = Row(9, S_VisFirstFinish);
        S_VisLastFinish = Row(10, S_VisLastFinish);
        S_VisAvgFinish = Row(11, S_VisAvgFinish);
        UI::EndTable();
    }
}
