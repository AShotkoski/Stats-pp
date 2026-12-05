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

namespace Overlay
{
    // The Overlay settings tab uses the same labels.
    const string LABEL_WALL = "Time on map";
    const string LABEL_ACTIVE = "Driving time";
    const string LABEL_RACE = "Race time";
    const string LABEL_RUNS = "Runs";
    const string LABEL_FINISHES = "Finishes";
    const string LABEL_RESETS = "Resets";
    const string LABEL_RESPAWNS = "Respawns";
    const string LABEL_PB = "PB";
    const string LABEL_NO_RESPAWN = "Best no-respawn";
    const string LABEL_FIRST_FINISH = "First finish";
    const string LABEL_LAST_FINISH = "Last finish";
    const string LABEL_AVG_FINISH = "Avg finish";

    bool IsShown(e_StatVis visibility, bool overlayOpen)
    {
        return visibility == e_StatVis::Always || (visibility == e_StatVis::OpenplanetOverlayOnly && overlayOpen);
    }

    bool AnyRowShown(bool overlayOpen)
    {
        return IsShown(S_VisWall, overlayOpen) || IsShown(S_VisActive, overlayOpen)
            || IsShown(S_VisRace, overlayOpen) || IsShown(S_VisRuns, overlayOpen)
            || IsShown(S_VisFinishes, overlayOpen) || IsShown(S_VisResets, overlayOpen)
            || IsShown(S_VisRespawns, overlayOpen) || IsShown(S_VisPb, overlayOpen)
            || IsShown(S_VisNoResp, overlayOpen) || IsShown(S_VisFirstFinish, overlayOpen)
            || IsShown(S_VisLastFinish, overlayOpen) || IsShown(S_VisAvgFinish, overlayOpen);
    }

    // All-time total, with this session's value in brackets if that setting is on.
    string TimeTotal(int64 totalMs, int64 sessionMs)
    {
        string text = Fmt::Timer(totalMs, S_TimerDecimals, S_TimerHours);
        if (S_ShowSession)
            text += "  (" + Fmt::Timer(sessionMs, S_TimerDecimals, S_TimerHours) + ")";
        return text;
    }

    string CountTotal(int64 total, int64 session)
    {
        string text = "" + total;
        if (S_ShowSession)
            text += "  (" + session + ")";
        return text;
    }

    string FinishTime(int64 ms)
    {
        return ms > 0 ? Fmt::Race(ms, S_FinishDecimals) : "-";
    }

    string FirstFinish()
    {
        string text = FinishTime(g_map.hist.firstFinishMs);
        if (S_FirstFinishDate && g_map.hist.firstFinishMs > 0)
            text += "  " + g_map.hist.firstFinishDate;
        return text;
    }

    void Row(const string &in label, e_StatVis visibility, bool overlayOpen, const string &in value)
    {
        if (!IsShown(visibility, overlayOpen))
            return;
        UI::TableNextRow();
        if (S_ShowLabels) {
            UI::TableNextColumn();
            UI::PushStyleColor(UI::Col::Text, S_LabelColor);
            UI::Text(label);
            UI::PopStyleColor();
        }
        UI::TableNextColumn();
        UI::PushStyleColor(UI::Col::Text, S_ValueColor);
        UI::Text(value);
        UI::PopStyleColor();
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

        if (!AnyRowShown(overlayOpen))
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
                int64 wallMs = g_map.timers.WallMs(Time::Now);
                int64 activeMs = g_map.timers.activeMs;
                int64 raceMs = g_map.LiveRaceMs();

                Row(LABEL_WALL, S_VisWall, overlayOpen, TimeTotal(g_map.stored.wallMs + wallMs, wallMs));
                Row(LABEL_ACTIVE, S_VisActive, overlayOpen, TimeTotal(g_map.stored.activeMs + activeMs, activeMs));
                Row(LABEL_RACE, S_VisRace, overlayOpen, TimeTotal(raceMs, raceMs - g_map.stored.raceMs));
                Row(LABEL_RUNS, S_VisRuns, overlayOpen,
                    CountTotal(g_map.stored.runs + g_map.sess.runs, g_map.sess.runs));
                Row(LABEL_FINISHES, S_VisFinishes, overlayOpen,
                    CountTotal(g_map.stored.finishes + g_map.sess.finishes, g_map.sess.finishes));
                Row(LABEL_RESETS, S_VisResets, overlayOpen,
                    CountTotal(g_map.stored.resets + g_map.sess.resets, g_map.sess.resets));
                Row(LABEL_RESPAWNS, S_VisRespawns, overlayOpen,
                    CountTotal(g_map.stored.respawns + g_map.sess.respawns, g_map.sess.respawns));
                Row(LABEL_PB, S_VisPb, overlayOpen, FinishTime(g_map.best));
                Row(LABEL_NO_RESPAWN, S_VisNoResp, overlayOpen, FinishTime(g_map.hist.bestNoRespMs));
                Row(LABEL_FIRST_FINISH, S_VisFirstFinish, overlayOpen, FirstFinish());
                Row(LABEL_LAST_FINISH, S_VisLastFinish, overlayOpen, FinishTime(g_map.hist.lastFinishMs));
                Row(LABEL_AVG_FINISH, S_VisAvgFinish, overlayOpen, FinishTime(g_map.hist.AvgFinishMs()));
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
    vec4 ACTIVE = vec4(0.16f, 0.45f, 0.82f, 1.0f);
    vec4 ACTIVE_HOVER = vec4(0.22f, 0.53f, 0.90f, 1.0f);
    const float BUTTON_WIDTH = 90.0f;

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

    // "##" + label gives each row's buttons their own ImGui ID.
    e_StatVis Row(const string &in label, e_StatVis visibility)
    {
        UI::TableNextRow();
        UI::TableNextColumn();
        UI::AlignTextToFramePadding();
        UI::Text(label);
        UI::TableNextColumn();
        if (Choice("Always##" + label, visibility == e_StatVis::Always))
            visibility = e_StatVis::Always;
        UI::TableNextColumn();
        if (Choice("F3 only##" + label, visibility == e_StatVis::OpenplanetOverlayOnly))
            visibility = e_StatVis::OpenplanetOverlayOnly;
        UI::TableNextColumn();
        if (Choice("Hidden##" + label, visibility == e_StatVis::Hidden))
            visibility = e_StatVis::Hidden;
        return visibility;
    }

    void Render()
    {
        if (!UI::BeginTable("statspp_overlay_rows", 4, UI::TableFlags::SizingFixedFit | UI::TableFlags::RowBg))
            return;

        UI::TableSetupColumn("HUD row");
        UI::TableSetupColumn("Always");
        UI::TableSetupColumn("F3 only");
        UI::TableSetupColumn("Hidden");
        UI::TableHeadersRow();
        S_VisWall = Row(Overlay::LABEL_WALL, S_VisWall);
        S_VisActive = Row(Overlay::LABEL_ACTIVE, S_VisActive);
        S_VisRace = Row(Overlay::LABEL_RACE, S_VisRace);
        S_VisRuns = Row(Overlay::LABEL_RUNS, S_VisRuns);
        S_VisFinishes = Row(Overlay::LABEL_FINISHES, S_VisFinishes);
        S_VisResets = Row(Overlay::LABEL_RESETS, S_VisResets);
        S_VisRespawns = Row(Overlay::LABEL_RESPAWNS, S_VisRespawns);
        S_VisPb = Row(Overlay::LABEL_PB, S_VisPb);
        S_VisNoResp = Row(Overlay::LABEL_NO_RESPAWN, S_VisNoResp);
        S_VisFirstFinish = Row(Overlay::LABEL_FIRST_FINISH, S_VisFirstFinish);
        S_VisLastFinish = Row(Overlay::LABEL_LAST_FINISH, S_VisLastFinish);
        S_VisAvgFinish = Row(Overlay::LABEL_AVG_FINISH, S_VisAvgFinish);
        UI::EndTable();
    }
}
