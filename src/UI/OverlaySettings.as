// Settings > Stats++ > Overlay: one line per HUD row with Always / F3 only / Hidden buttons.
[SettingsTab name="Overlay" icon="Eye"]
void RenderOverlaySettingsTab() {
    OverlaySettings::Render();
}

namespace OverlaySettings {
    array<string> NAMES = {"Time on map", "Driving time", "Race time", "Runs", "Finishes", "Resets",
                           "Respawns", "PB", "Best no-respawn", "First finish", "Last finish", "Avg finish", "Rank"};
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

    StatVisibility Row(uint i, StatVisibility v) {
        UI::TableNextRow();
        UI::TableNextColumn();
        UI::AlignTextToFramePadding();
        UI::Text(NAMES[i]);
        UI::TableNextColumn();
        if (Choice(btnAlways[i], v == StatVisibility::Always)) v = StatVisibility::Always;
        UI::TableNextColumn();
        if (Choice(btnF3[i], v == StatVisibility::OpenplanetOverlayOnly)) v = StatVisibility::OpenplanetOverlayOnly;
        UI::TableNextColumn();
        if (Choice(btnHidden[i], v == StatVisibility::Hidden)) v = StatVisibility::Hidden;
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
        S_VisWorldRank = Row(12, S_VisWorldRank);
        UI::EndTable();
    }
}
