void Main() {
    NadeoServices::AddAudience("NadeoLiveServices");
    Db::Open();
}

uint g_updateErrors = 0;

void Update(float dt) {
    int64 t0 = S_PerfMonitor ? Perf::Now() : int64(0);
    try {
        g_map.Update();
    } catch {
        // never let an exception escape the frame path; log only the first few
        g_updateErrors++;
        if (g_updateErrors <= 5) error("[Stats++] Update: " + getExceptionInfo());
    }
    if (S_PerfMonitor) Perf::update.Add(Perf::Now() - t0);
}

void Render() {
    int64 t0 = S_PerfMonitor ? Perf::Now() : int64(0);
    Overlay::Render();
    if (S_PerfMonitor) Perf::hud.Add(Perf::Now() - t0);
}

void RenderInterface() {
    if (!S_StatsWindowOpen) { StatsWindow::OnClosed(); return; }
    int64 t0 = S_PerfMonitor ? Perf::Now() : int64(0);
    StatsWindow::Render();
    if (S_PerfMonitor) Perf::window.Add(Perf::Now() - t0);
}

// Plugins menu: one "Stats++" submenu (icon idiom from the Dashboard plugin, submenu from MLHook)
const string MENU_ROOT = "\\$3af" + Icons::BarChart + "\\$z Stats++";
const string MENU_HUD = "HUD";
const string MENU_WINDOW = "Stats window";
const string MENU_HIDE = "Hide current map";

void RenderMenu() {
    if (!UI::BeginMenu(MENU_ROOT)) return;
    if (UI::MenuItem(MENU_HUD, "", S_WindowVisible)) {
        S_WindowVisible = !S_WindowVisible;
    }
    if (UI::MenuItem(MENU_WINDOW, "", S_StatsWindowOpen)) {
        S_StatsWindowOpen = !S_StatsWindowOpen;
    }
    // hides the loaded map in the stats window and the viewer (tracking and the HUD are unchanged)
    bool loaded = g_map.active;
    if (UI::MenuItem(MENU_HIDE, "", loaded && g_map.meta.hidden, loaded)) {
        StatsWindow::SetHidden(g_map.meta.uid, !g_map.meta.hidden);
    }
    UI::EndMenu();
}

void OnDisabled() {
    g_map.Leave(Time::Now);
}

void OnDestroyed() {
    g_map.Leave(Time::Now);
    Db::Close();
}
