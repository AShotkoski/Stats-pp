namespace Fmt
{
    // Reset formatting so map colors do not carry into the next label.
    const string RESET = "\\$z";

    string Name(const string &in mapName)
    {
        return Text::OpenplanetFormatCodes(mapName) + RESET;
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

    string Timer(int64 ms, int decimals = 0, bool forceHours = false)
    {
        if (ms < 0)
            ms = 0;

        int64 totalSeconds = ms / 1000;
        int64 hours = totalSeconds / 3600;
        int minutes = int((totalSeconds / 60) % 60);
        int seconds = int(totalSeconds % 60);

        string formattedTime;
        if (hours > 0 || forceHours)
            formattedTime = "" + hours + ":" + Text::Format("%02d", minutes) + ":" + Text::Format("%02d", seconds);
        else
            formattedTime = "" + minutes + ":" + Text::Format("%02d", seconds);

        return formattedTime + Frac(ms, decimals);
    }

    // Race time: m:ss.mmm (h:mm:ss.mmm past an hour), "-" when unknown.
    string Race(int64 ms, int decimals = 3)
    {
        if (ms < 0)
            return "-";

        return Timer(ms, decimals);
    }
}

// Rows cache their display text between changes to the value or its format.
class StatRow
{
    string label;
    string text;

    StatRow(const string &in rowLabel)
    {
        label = rowLabel;
    }

    e_StatVis Vis()
    {
        return e_StatVis::Hidden;
    }

    void Invalidate()
    { }

    void Refresh()
    { }
}

class TotalRow : StatRow
{
    bool isTime;
    int64 shownTotal = -1;
    int64 shownSession = -1;
    bool shownWithSession = false;
    int shownDecimals = -1;
    bool shownHours = false;

    TotalRow(const string &in rowLabel, bool isTimer)
    {
        super(rowLabel);
        isTime = isTimer;
    }

    int64 Total()
    {
        return 0;
    }

    int64 Session()
    {
        return 0;
    }

    void Invalidate() override
    {
        shownTotal = -1;
    }

    void Refresh() override
    {
        int64 totalValue = Total();
        int64 sessionValue = Session();
        int decimals = isTime ? Math::Clamp(S_TimerDecimals, 0, 3) : 0;

        if (isTime) {
            // compare at the displayed resolution only
            int64 displayUnitMs = 1;
            if (decimals == 0)
                displayUnitMs = 1000;
            else if (decimals == 1)
                displayUnitMs = 100;
            else if (decimals == 2)
                displayUnitMs = 10;

            totalValue = totalValue / displayUnitMs * displayUnitMs;
            sessionValue = sessionValue / displayUnitMs * displayUnitMs;
        }

        if (totalValue == shownTotal && sessionValue == shownSession
            && shownWithSession == S_ShowSession && decimals == shownDecimals && shownHours == S_TimerHours)
            return;

        shownTotal = totalValue;
        shownSession = sessionValue;
        shownWithSession = S_ShowSession;
        shownDecimals = decimals;
        shownHours = S_TimerHours;
        text = isTime ? Fmt::Timer(totalValue, decimals, S_TimerHours) : ("" + totalValue);
        if (S_ShowSession)
            text += "  (" + (isTime ? Fmt::Timer(sessionValue, decimals, S_TimerHours) : ("" + sessionValue)) + ")";
    }
}

// A single race time (m:ss.mmm with the configured decimals), or "-" when unknown.
class RaceTimeRow : StatRow
{
    // -1 is a valid cached result (no finish yet). -2 forces the next refresh.
    int64 shownTimeMs = -2;
    int shownDecimals = -1;

    RaceTimeRow(const string &in rowLabel)
    {
        super(rowLabel);
    }

    int64 Value()
    {
        return -1;
    }

    void Invalidate() override
    {
        shownTimeMs = -2;
    }

    void Refresh() override
    {
        int64 timeMs = Value();
        if (timeMs == shownTimeMs && shownDecimals == S_FinishDecimals)
            return;

        shownTimeMs = timeMs;
        shownDecimals = S_FinishDecimals;
        text = timeMs > 0 ? Fmt::Race(timeMs, S_FinishDecimals) : "-";
    }
}

class WallRow : TotalRow
{
    WallRow()
    {
        super("Time on map", true);
    }

    e_StatVis Vis() override
    {
        return S_VisWall;
    }

    int64 Session() override
    {
        return g_map.timers.WallMs(Time::Now);
    }

    int64 Total() override
    {
        return g_map.stored.wallMs + Session();
    }
}

class ActiveRow : TotalRow
{
    ActiveRow()
    {
        super("Driving time", true);
    }

    e_StatVis Vis() override
    {
        return S_VisActive;
    }

    int64 Session() override
    {
        return g_map.timers.activeMs;
    }

    int64 Total() override
    {
        return g_map.stored.activeMs + Session();
    }
}

class RaceRow : TotalRow
{
    RaceRow()
    {
        super("Race time", true);
    }

    e_StatVis Vis() override
    {
        return S_VisRace;
    }

    int64 Session() override
    {
        // LiveRaceMs includes the current run, which only enters the session total when it ends.
        return g_map.LiveRaceMs() - g_map.stored.raceMs;
    }

    int64 Total() override
    {
        return g_map.LiveRaceMs();
    }
}

class RunsRow : TotalRow
{
    RunsRow()
    {
        super("Runs", false);
    }

    e_StatVis Vis() override
    {
        return S_VisRuns;
    }

    int64 Session() override
    {
        return g_map.sess.runs;
    }

    int64 Total() override
    {
        return g_map.stored.runs + Session();
    }
}

class FinishesRow : TotalRow
{
    FinishesRow()
    {
        super("Finishes", false);
    }

    e_StatVis Vis() override
    {
        return S_VisFinishes;
    }

    int64 Session() override
    {
        return g_map.sess.finishes;
    }

    int64 Total() override
    {
        return g_map.stored.finishes + Session();
    }
}

class ResetsRow : TotalRow
{
    ResetsRow()
    {
        super("Resets", false);
    }

    e_StatVis Vis() override
    {
        return S_VisResets;
    }

    int64 Session() override
    {
        return g_map.sess.resets;
    }

    int64 Total() override
    {
        return g_map.stored.resets + Session();
    }
}

class RespawnsRow : TotalRow
{
    RespawnsRow()
    {
        super("Respawns", false);
    }

    e_StatVis Vis() override
    {
        return S_VisRespawns;
    }

    int64 Session() override
    {
        return g_map.sess.respawns;
    }

    int64 Total() override
    {
        return g_map.stored.respawns + Session();
    }
}

class PbRow : RaceTimeRow
{
    PbRow()
    {
        super("PB");
    }

    e_StatVis Vis() override
    {
        return S_VisPb;
    }

    int64 Value() override
    {
        return g_map.best;
    }
}

class NoRespRow : RaceTimeRow
{
    NoRespRow()
    {
        super("Best no-respawn");
    }

    e_StatVis Vis() override
    {
        return S_VisNoResp;
    }

    int64 Value() override
    {
        return g_map.hist.bestNoRespMs;
    }
}

class LastFinishRow : RaceTimeRow
{
    LastFinishRow()
    {
        super("Last finish");
    }

    e_StatVis Vis() override
    {
        return S_VisLastFinish;
    }

    int64 Value() override
    {
        return g_map.hist.lastFinishMs;
    }
}

class AvgFinishRow : RaceTimeRow
{
    AvgFinishRow()
    {
        super("Avg finish");
    }

    e_StatVis Vis() override
    {
        return S_VisAvgFinish;
    }

    int64 Value() override
    {
        return g_map.hist.AvgFinishMs();
    }
}

class FirstFinishRow : StatRow
{
    int64 shownTimeMs = -2;
    int shownDecimals = -1;
    bool shownWithDate = false;

    FirstFinishRow()
    {
        super("First finish");
    }

    e_StatVis Vis() override
    {
        return S_VisFirstFinish;
    }

    void Invalidate() override
    {
        shownTimeMs = -2;
    }

    void Refresh() override
    {
        int64 timeMs = g_map.hist.firstFinishMs;
        if (timeMs == shownTimeMs && shownDecimals == S_FinishDecimals && shownWithDate == S_FirstFinishDate)
            return;

        shownTimeMs = timeMs;
        shownDecimals = S_FinishDecimals;
        shownWithDate = S_FirstFinishDate;
        if (timeMs <= 0) {
            text = "-";
            return;
        }
        text = Fmt::Race(timeMs, S_FinishDecimals);
        if (S_FirstFinishDate)
            text += "  " + g_map.hist.firstFinishDate;
    }
}

namespace Overlay
{
    // OverlaySettings::Render uses these indices to pair each label with its visibility setting.
    array<StatRow@> rows = {
        WallRow(), ActiveRow(), RaceRow(), RunsRow(), FinishesRow(), ResetsRow(), RespawnsRow(),
        PbRow(), NoRespRow(), FirstFinishRow(), LastFinishRow(), AvgFinishRow()
    };

    void Invalidate()
    {
        for (uint i = 0; i < rows.Length; i++)
            rows[i].Invalidate();
    }

    bool IsShown(e_StatVis visibility, bool overlayOpen)
    {
        return visibility == e_StatVis::Always || (visibility == e_StatVis::OpenplanetOverlayOnly && overlayOpen);
    }

    int WindowFlags(bool overlayOpen)
    {
        int windowFlags = UI::WindowFlags::NoTitleBar | UI::WindowFlags::NoCollapse
                        | UI::WindowFlags::AlwaysAutoResize | UI::WindowFlags::NoDocking;
        if (S_LockWindow)
            windowFlags |= UI::WindowFlags::NoMove;
        if (!overlayOpen)
            windowFlags |= UI::WindowFlags::NoInputs;
        return windowFlags;
    }

    void Render()
    {
        if (!S_WindowVisible || !S_Enabled)
            return;
        if (S_HideWithGameUI && !UI::IsGameUIVisible())
            return;

        bool overlayOpen = UI::IsOverlayShown();
        int windowFlags = WindowFlags(overlayOpen);

        if (!g_map.active) {
            // only when online tracking is switched off
            if (!g_map.onlineUntracked || !overlayOpen)
                return;

            UI::SetNextWindowPos(200, 200, UI::Cond::FirstUseEver);
            UI::SetNextWindowBgAlpha(S_BgOpacity);
            if (UI::Begin("Stats++", windowFlags))
                UI::TextDisabled("Online - not tracked");
            UI::End();
            return;
        }

        bool hasVisibleRow = false;
        for (uint i = 0; i < rows.Length; i++) {
            if (IsShown(rows[i].Vis(), overlayOpen)) {
                hasVisibleRow = true;
                break;
            }
        }
        if (!hasVisibleRow)
            return;

        UI::SetNextWindowPos(200, 200, UI::Cond::FirstUseEver);
        UI::SetNextWindowBgAlpha(S_BgOpacity);
        vec4 outlineColor = vec4(S_OutlineColor.x, S_OutlineColor.y, S_OutlineColor.z, S_OutlineOpacity);
        bool windowOutline = S_OutlineMode == OutlineMode::Window;
        bool rowOutline = S_OutlineMode == OutlineMode::EachRow;
        if (windowOutline) {
            // the window border is drawn inside Begin(), so the style only needs to cover that call
            UI::PushStyleVar(UI::StyleVar::WindowBorderSize, S_OutlineWidth);
            UI::PushStyleColor(UI::Col::Border, outlineColor);
        }
        bool visible = UI::Begin("Stats++", windowFlags);
        if (windowOutline) {
            UI::PopStyleColor();
            UI::PopStyleVar();
        }
        if (visible) {
            UI::PushFontSize(S_FontSize);
            if (S_ShowMapName)
                UI::Text(g_map.mapNameUi);

            int columnCount = S_ShowLabels ? 2 : 1;
            int tableFlags = UI::TableFlags::SizingFixedFit;
            if (rowOutline) {
                // table borders are always 1 px wide
                tableFlags |= UI::TableFlags::BordersH | UI::TableFlags::BordersOuterV;
                UI::PushStyleColor(UI::Col::TableBorderLight, outlineColor);
                UI::PushStyleColor(UI::Col::TableBorderStrong, outlineColor);
            }
            if (UI::BeginTable("tms_stats", columnCount, tableFlags)) {
                for (uint i = 0; i < rows.Length; i++) {
                    StatRow@ row = rows[i];
                    if (!IsShown(row.Vis(), overlayOpen))
                        continue;
                    row.Refresh();
                    UI::TableNextRow();
                    if (S_ShowLabels) {
                        UI::TableNextColumn();
                        UI::PushStyleColor(UI::Col::Text, S_LabelColor);
                        UI::Text(row.label);
                        UI::PopStyleColor();
                    }
                    UI::TableNextColumn();
                    UI::PushStyleColor(UI::Col::Text, S_ValueColor);
                    UI::Text(row.text);
                    UI::PopStyleColor();
                }
                UI::EndTable();
            }
            if (rowOutline)
                UI::PopStyleColor(2);
            UI::PopFontSize();
        }
        UI::End();
    }
}


[SettingsTab name="Overlay" icon="Eye"]
void RenderOverlaySettingsTab()
{
    OverlaySettings::Render();
}

namespace OverlaySettings
{
    array<string> alwaysButtonLabels;
    array<string> f3ButtonLabels;
    array<string> hiddenButtonLabels;

    vec4 ACTIVE = vec4(0.16f, 0.45f, 0.82f, 1.0f);
    vec4 ACTIVE_HOVER = vec4(0.22f, 0.53f, 0.90f, 1.0f);
    const float BUTTON_WIDTH = 90.0f;

    // button labels with unique ids
    void Init()
    {
        if (alwaysButtonLabels.Length == Overlay::rows.Length)
            return;

        for (uint rowIndex = 0; rowIndex < Overlay::rows.Length; rowIndex++) {
            alwaysButtonLabels.InsertLast("Always##a" + rowIndex);
            f3ButtonLabels.InsertLast("F3 only##f" + rowIndex);
            hiddenButtonLabels.InsertLast("Hidden##h" + rowIndex);
        }
    }

    bool Choice(const string &in label, bool active)
    {
        if (active) {
            UI::PushStyleColor(UI::Col::Button, ACTIVE);
            UI::PushStyleColor(UI::Col::ButtonHovered, ACTIVE_HOVER);
            UI::PushStyleColor(UI::Col::ButtonActive, ACTIVE_HOVER);
        }
        bool clicked = UI::Button(label, vec2(BUTTON_WIDTH, 0));
        if (active)
            UI::PopStyleColor(3);
        return clicked;
    }

    e_StatVis Row(uint rowIndex, e_StatVis visibility)
    {
        UI::TableNextRow();
        UI::TableNextColumn();
        UI::AlignTextToFramePadding();
        UI::Text(Overlay::rows[rowIndex].label);
        UI::TableNextColumn();
        if (Choice(alwaysButtonLabels[rowIndex], visibility == e_StatVis::Always))
            visibility = e_StatVis::Always;
        UI::TableNextColumn();
        if (Choice(f3ButtonLabels[rowIndex], visibility == e_StatVis::OpenplanetOverlayOnly))
            visibility = e_StatVis::OpenplanetOverlayOnly;
        UI::TableNextColumn();
        if (Choice(hiddenButtonLabels[rowIndex], visibility == e_StatVis::Hidden))
            visibility = e_StatVis::Hidden;
        return visibility;
    }

    void Render()
    {
        Init();
        if (!UI::BeginTable("statspp_overlay_rows", 4, UI::TableFlags::SizingFixedFit | UI::TableFlags::RowBg))
            return;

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
